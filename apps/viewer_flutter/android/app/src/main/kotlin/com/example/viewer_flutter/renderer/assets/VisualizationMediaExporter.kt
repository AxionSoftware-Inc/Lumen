package com.example.viewer_flutter

import android.content.ContentValues
import android.content.Context
import android.graphics.Bitmap
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import android.media.MediaMuxer
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.MediaStore
import android.util.Log
import android.view.PixelCopy
import android.view.Surface
import android.view.SurfaceView
import com.google.android.filament.Engine
import com.google.android.filament.Renderer
import com.google.android.filament.SwapChain
import com.google.android.filament.View
import com.google.android.filament.Viewport
import java.io.File
import java.io.FileOutputStream
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * Clean viewport photo capture (`PixelCopy` -> Gallery PNG) and frame-by-frame
 * offline MP4 video exporter (`Filament SwapChain` -> `MediaCodec` H.264 -> `MediaMuxer` -> Gallery MP4).
 */
internal class VisualizationMediaExporter(
  private val context: Context,
  private val engine: Engine,
  private val renderer: Renderer,
  private val view: View,
) {
  private val mainHandler = Handler(Looper.getMainLooper())
  private var exportCancelled = false
  var isExporting = false
    private set

  fun cancelExport() {
    exportCancelled = true
  }

  /** Captures the raw Filament [SurfaceView] without Flutter overlays into Pictures/Lumen. */
  fun capturePhoto(
    surface: SurfaceView,
    width: Int,
    height: Int,
    onComplete: (Result<Map<String, Any>>) -> Unit,
  ) {
    if (width <= 1 || height <= 1 || !surface.holder.surface.isValid) {
      onComplete(Result.failure(IllegalStateException("Viewport tayyor emas")))
      return
    }
    val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
    try {
      PixelCopy.request(
        surface,
        bitmap,
        { copyResult ->
          if (copyResult != PixelCopy.SUCCESS) {
            bitmap.recycle()
            onComplete(Result.failure(IllegalStateException("Rasm olishda xato: $copyResult")))
            return@request
          }
          Thread({
            try {
              val savedPath = saveBitmapToGallery(bitmap)
              bitmap.recycle()
              mainHandler.post {
                onComplete(
                  Result.success(
                    mapOf(
                      "path" to savedPath,
                      "width" to width,
                      "height" to height,
                    ),
                  ),
                )
              }
            } catch (error: Throwable) {
              bitmap.recycle()
              mainHandler.post { onComplete(Result.failure(error)) }
            }
          }, "lumen-photo-save").start()
        },
        mainHandler,
      )
    } catch (error: Throwable) {
      bitmap.recycle()
      onComplete(Result.failure(error))
    }
  }

  /**
   * Exports an offline frame-by-frame MP4 video at [targetWidth]x[targetHeight] @ 30fps.
   * Calls [stepFrame] on the Filament/main thread for each frame `0 until totalFrames`.
   */
  fun exportVideo(
    targetWidth: Int,
    targetHeight: Int,
    durationSeconds: Int,
    restoreWidth: Int,
    restoreHeight: Int,
    stepFrame: (frameIndex: Int, totalFrames: Int, width: Int, height: Int) -> Unit,
    onProgress: (Double) -> Unit,
    onComplete: (Result<Map<String, Any>>) -> Unit,
  ) {
    if (isExporting) {
      onComplete(Result.failure(IllegalStateException("Video eksport allaqachon ketmoqda")))
      return
    }
    isExporting = true
    exportCancelled = false

    val fps = 30
    val totalFrames = (durationSeconds.coerceIn(3, 30) * fps)
    // Align to 16-pixel macroblock boundaries required by most Android H.264 encoders.
    val (encW, encH) = resolveEncoderSize(targetWidth, targetHeight)
    val bitRate = when {
      encW >= 3840 -> 28_000_000
      encW >= 2560 -> 16_000_000
      else -> 10_000_000
    }

    val stamp = SimpleDateFormat("yyyyMMdd_HHmmss", Locale.US).format(Date())
    val outFile = File(context.cacheDir, "Lumen_${encW}x${encH}_$stamp.mp4")

    var codec: MediaCodec? = null
    var muxer: MediaMuxer? = null
    var encoderSurface: Surface? = null
    var exportSwapChain: SwapChain? = null
    var trackIndex = -1
    var muxerStarted = false

    val prevDynamicRes = view.dynamicResolutionOptions

    fun cleanup(deleteFile: Boolean) {
      isExporting = false
      runCatching { exportSwapChain?.let { engine.destroySwapChain(it) } }
      exportSwapChain = null
      view.viewport = Viewport(0, 0, restoreWidth.coerceAtLeast(1), restoreHeight.coerceAtLeast(1))
      view.dynamicResolutionOptions = prevDynamicRes
      runCatching {
        if (muxerStarted) muxer?.stop()
        muxer?.release()
      }
      runCatching {
        codec?.stop()
        codec?.release()
      }
      runCatching { encoderSurface?.release() }
      if (deleteFile) outFile.delete()
    }

    fun drainEncoder(endOfStream: Boolean) {
      val mc = codec ?: return
      val mx = muxer ?: return
      if (endOfStream) {
        mc.signalEndOfInputStream()
      }
      val info = MediaCodec.BufferInfo()
      while (true) {
        val status = mc.dequeueOutputBuffer(info, if (endOfStream) 10_000L else 0L)
        if (status == MediaCodec.INFO_TRY_AGAIN_LATER) {
          if (!endOfStream) break
        } else if (status == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
          if (!muxerStarted) {
            trackIndex = mx.addTrack(mc.outputFormat)
            mx.start()
            muxerStarted = true
          }
        } else if (status >= 0) {
          val encoded = mc.getOutputBuffer(status)
          if (encoded != null && (info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) == 0 &&
            info.size > 0 && muxerStarted
          ) {
            encoded.position(info.offset)
            encoded.limit(info.offset + info.size)
            mx.writeSampleData(trackIndex, encoded, info)
          }
          mc.releaseOutputBuffer(status, false)
          if ((info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) break
        }
      }
    }

    try {
      val format = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, encW, encH).apply {
        setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface)
        setInteger(MediaFormat.KEY_BIT_RATE, bitRate)
        setInteger(MediaFormat.KEY_FRAME_RATE, fps)
        setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 1)
      }
      val mc = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
      mc.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
      val surf = mc.createInputSurface()
      mc.start()
      codec = mc
      encoderSurface = surf
      muxer = MediaMuxer(outFile.absolutePath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
      exportSwapChain = engine.createSwapChain(surf)

      view.dynamicResolutionOptions = View.DynamicResolutionOptions().apply {
        enabled = false
      }
      view.viewport = Viewport(0, 0, encW, encH)
    } catch (error: Throwable) {
      Log.e("LumenSample", "Failed to initialize video export", error)
      cleanup(deleteFile = true)
      onComplete(Result.failure(error))
      return
    }

    val powerManager = context.getSystemService(Context.POWER_SERVICE) as? PowerManager
    var frameIndex = 0
    val frameStepNs = 1_000_000_000L / fps
    val baseTimeNs = System.nanoTime()

    val renderNext = object : Runnable {
      override fun run() {
        if (exportCancelled) {
          cleanup(deleteFile = true)
          onComplete(Result.failure(IllegalStateException("Bekor qilindi")))
          return
        }
        val chain = exportSwapChain
        if (chain == null) {
          cleanup(deleteFile = true)
          onComplete(Result.failure(IllegalStateException("SwapChain uzildi")))
          return
        }
        if (frameIndex >= totalFrames) {
          try {
            engine.flushAndWait()
            drainEncoder(endOfStream = true)
            cleanup(deleteFile = false)
            val savedPath = saveVideoToGallery(outFile)
            outFile.delete()
            onComplete(
              Result.success(
                mapOf(
                  "path" to savedPath,
                  "width" to encW,
                  "height" to encH,
                  "frames" to totalFrames,
                ),
              ),
            )
          } catch (error: Throwable) {
            cleanup(deleteFile = true)
            onComplete(Result.failure(error))
          }
          return
        }

        try {
          stepFrame(frameIndex, totalFrames, encW, encH)
          if (!renderer.beginFrame(chain, System.nanoTime())) {
            mainHandler.postDelayed(this, 8L)
            return
          }
          renderer.render(view)
          renderer.endFrame()
          drainEncoder(endOfStream = false)
          frameIndex++
          onProgress(frameIndex.toDouble() / totalFrames.toDouble())

          // Thermal protection on mid-range tablets: brief cooldown if device gets warm.
          var delayMs = 4L
          if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && powerManager != null) {
            val status = powerManager.currentThermalStatus
            if (status >= PowerManager.THERMAL_STATUS_SEVERE) {
              delayMs = 24L
            } else if (status >= PowerManager.THERMAL_STATUS_MODERATE) {
              delayMs = 12L
            }
          }
          mainHandler.postDelayed(this, delayMs)
        } catch (error: Throwable) {
          cleanup(deleteFile = true)
          onComplete(Result.failure(error))
        }
      }
    }
    mainHandler.post(renderNext)
  }

  private fun resolveEncoderSize(requestedW: Int, requestedH: Int): Pair<Int, Int> {
    var w = (requestedW / 16) * 16
    var h = (requestedH / 16) * 16
    try {
      val mc = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
      val caps = mc.codecInfo.getCapabilitiesForType(MediaFormat.MIMETYPE_VIDEO_AVC).videoCapabilities
      mc.release()
      if (caps != null && !caps.isSizeSupported(w, h)) {
        if (caps.isSizeSupported(2560, 1440)) {
          w = 2560; h = 1440
        } else {
          w = 1920; h = 1088
        }
      }
    } catch (_: Throwable) {
      // Fallback safely if capability query fails.
    }
    return w.coerceAtLeast(640) to h.coerceAtLeast(480)
  }

  private fun saveBitmapToGallery(bitmap: Bitmap): String {
    val name = "Lumen_${SimpleDateFormat("yyyyMMdd_HHmmss", Locale.US).format(Date())}.png"
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
      val values = ContentValues().apply {
        put(MediaStore.Images.Media.DISPLAY_NAME, name)
        put(MediaStore.Images.Media.MIME_TYPE, "image/png")
        put(MediaStore.Images.Media.RELATIVE_PATH, "${Environment.DIRECTORY_PICTURES}/Lumen")
        put(MediaStore.Images.Media.IS_PENDING, 1)
      }
      val resolver = context.contentResolver
      val uri = resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
        ?: throw IllegalStateException("MediaStore rasm yaratib bo‘lmadi")
      resolver.openOutputStream(uri)?.use { out ->
        bitmap.compress(Bitmap.CompressFormat.PNG, 100, out)
      } ?: throw IllegalStateException("Rasm oqimi ochilmadi")
      values.clear()
      values.put(MediaStore.Images.Media.IS_PENDING, 0)
      resolver.update(uri, values, null, null)
      return "Pictures/Lumen/$name"
    }
    val dir = File(context.getExternalFilesDir(Environment.DIRECTORY_PICTURES), "Lumen").apply { mkdirs() }
    val file = File(dir, name)
    FileOutputStream(file).use { out -> bitmap.compress(Bitmap.CompressFormat.PNG, 100, out) }
    return file.absolutePath
  }

  private fun saveVideoToGallery(source: File): String {
    val name = source.name
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
      val values = ContentValues().apply {
        put(MediaStore.Video.Media.DISPLAY_NAME, name)
        put(MediaStore.Video.Media.MIME_TYPE, "video/mp4")
        put(MediaStore.Video.Media.RELATIVE_PATH, "${Environment.DIRECTORY_MOVIES}/Lumen")
        put(MediaStore.Video.Media.IS_PENDING, 1)
      }
      val resolver = context.contentResolver
      val uri = resolver.insert(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, values)
        ?: throw IllegalStateException("MediaStore video yaratib bo‘lmadi")
      resolver.openOutputStream(uri)?.use { out ->
        source.inputStream().use { input -> input.copyTo(out) }
      } ?: throw IllegalStateException("Video oqimi ochilmadi")
      values.clear()
      values.put(MediaStore.Video.Media.IS_PENDING, 0)
      resolver.update(uri, values, null, null)
      return "Movies/Lumen/$name"
    }
    val dir = File(context.getExternalFilesDir(Environment.DIRECTORY_MOVIES), "Lumen").apply { mkdirs() }
    val dest = File(dir, name)
    source.copyTo(dest, overwrite = true)
    return dest.absolutePath
  }
}
