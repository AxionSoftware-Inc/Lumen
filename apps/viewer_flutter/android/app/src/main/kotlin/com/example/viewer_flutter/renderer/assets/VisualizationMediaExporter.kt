package com.example.viewer_flutter

import android.content.ContentValues
import android.content.Context
import android.graphics.Bitmap
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.provider.MediaStore
import android.view.PixelCopy
import android.view.Surface
import android.view.SurfaceView
import com.google.android.filament.Engine
import com.google.android.filament.Fence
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
  private var activeExport: VideoExport? = null
  val isExporting get() = activeExport != null

  fun cancelExport() {
    activeExport?.cancelByUser()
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


  /** Keeps the GPU on the render thread while the encoder and gallery run independently. */
  fun exportVideo(
    targetWidth: Int,
    targetHeight: Int,
    durationSeconds: Int,
    stepFrame: (frameIndex: Int, totalFrames: Int, width: Int, height: Int) -> Unit,
    onProgress: (Double) -> Unit,
    onCooling: (Boolean) -> Unit,
    onComplete: (Result<Map<String, Any>>) -> Unit,
  ) {
    if (isExporting) {
      onComplete(Result.failure(IllegalStateException("Video eksport allaqachon ketmoqda")))
      return
    }
    val totalFrames = durationSeconds.coerceIn(3, 30) * VisualizationVideoExportPolicy.FPS
    activeExport = VideoExport(totalFrames, stepFrame, onProgress, onCooling, onComplete)
      .also { it.start(targetWidth, targetHeight) }
  }

  private inner class VideoExport(
    private val totalFrames: Int,
    private val stepFrame: (Int, Int, Int, Int) -> Unit,
    private val onProgress: (Double) -> Unit,
    private val onCooling: (Boolean) -> Unit,
    private val onComplete: (Result<Map<String, Any>>) -> Unit,
  ) {
    private var chain: SwapChain? = null
    private var lastFrameFence: Fence? = null
    private var format: VisualizationVideoEncoder.Format? = null
    private var quality: ExportQuality? = null
    private var submitted = 0
    private var prepared = -1
    private var encoded = 0
    private var stopped = false
    private var cancellation: Throwable? = null
    private var nextFrameAt = 0L
    private var lastProgressAt = 0L
    private var thermalCheckAt = 0L
    private var thermalStatus = PowerManager.THERMAL_STATUS_NONE
    private var coolingSince = 0L
    private var resumeAt = 0L
    private val power = context.getSystemService(PowerManager::class.java)
    private var presentationStart = 0L
    private val draw = Runnable { renderFrame() }
    private val finishRendering = object : Runnable {
      override fun run() {
        val fence = lastFrameFence ?: return
        when (fence.wait(Fence.Mode.DONT_FLUSH, 0L)) {
          Fence.FenceStatus.CONDITION_SATISFIED -> {
            stopRendering()
            encoder.finish()
          }
          Fence.FenceStatus.TIMEOUT_EXPIRED -> mainHandler.postDelayed(this, 16L)
          else -> cancel(IllegalStateException("Video renderini yakunlab bo‘lmadi"))
        }
      }
    }
    private val watchdog = Runnable { cancel(IllegalStateException("Video kadri vaqtida tayyor bo‘lmadi")) }
    private val encoder = VisualizationVideoEncoder(
      context.applicationContext, mainHandler, totalFrames, ::startRendering, ::receiveFrame,
      ::cancel, ::complete,
    )

    fun start(width: Int, height: Int) {
      mainHandler.postDelayed(watchdog, 20_000L)
      encoder.start(width, height)
    }

    private fun startRendering(surface: Surface, format: VisualizationVideoEncoder.Format) {
      mainHandler.removeCallbacks(watchdog)
      if (stopped) return
      try {
        this.format = format
        chain = engine.createSwapChain(surface)
        quality = ExportQuality(engine, view)
        quality?.apply(format.width, format.height)
        presentationStart = System.nanoTime()
        schedule()
      } catch (error: Exception) {
        cancel(error)
      }
    }

    private fun schedule(delay: Long = (nextFrameAt - SystemClock.uptimeMillis()).coerceAtLeast(0L)) {
      mainHandler.removeCallbacks(draw)
      mainHandler.postDelayed(draw, delay)
    }

    private fun renderFrame() {
      val swapChain = chain ?: return
      val output = format ?: return
      val now = SystemClock.uptimeMillis()
      if (now >= thermalCheckAt) {
        thermalCheckAt = now + 750L
        thermalStatus = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
          power?.currentThermalStatus ?: PowerManager.THERMAL_STATUS_NONE
        } else PowerManager.THERMAL_STATUS_NONE
      }
      if (VisualizationVideoExportPolicy.shouldAbort(thermalStatus)) {
        cancel(IllegalStateException("Qurilma haddan tashqari qizidi"))
        return
      }
      if (VisualizationVideoExportPolicy.shouldPause(thermalStatus)) {
        if (coolingSince == 0L) {
          coolingSince = now
          onCooling(true)
        }
        resumeAt = now + 3_000L
      }
      if (now < resumeAt) {
        if (now - coolingSince >= VisualizationVideoExportPolicy.MAX_COOLING_MS) {
          cancel(IllegalStateException("Qurilma sovishini kutish vaqti tugadi"))
        } else {
          schedule(750L)
        }
        return
      }
      if (coolingSince != 0L) {
        coolingSince = 0L
        onCooling(false)
      }
      if (submitted - encoded >= VisualizationVideoExportPolicy.MAX_PENDING_FRAMES) return

      try {
        if (prepared != submitted) {
          stepFrame(submitted, totalFrames, output.width, output.height)
          prepared = submitted
        }
        if (!renderer.beginFrame(swapChain, System.nanoTime())) {
          schedule(12L)
          return
        }
        try {
          renderer.setPresentationTime(presentationStart + VisualizationVideoExportPolicy.timestampNs(submitted))
          renderer.render(view)
        } finally {
          renderer.endFrame()
        }
        if (submitted == encoded) {
          mainHandler.removeCallbacks(watchdog)
          mainHandler.postDelayed(watchdog, 15_000L)
        }
        submitted++
        nextFrameAt = now + VisualizationVideoExportPolicy.cadenceMs(output.width, output.hardware, thermalStatus)
        if (submitted == totalFrames) {
          lastFrameFence = engine.createFence()
          engine.flush()
          mainHandler.post(finishRendering)
        } else if (submitted - encoded < VisualizationVideoExportPolicy.MAX_PENDING_FRAMES) {
          schedule()
        }
      } catch (error: Exception) {
        cancel(error)
      }
    }

    private fun receiveFrame(count: Int) {
      if (cancellation != null) return
      encoded = count
      mainHandler.removeCallbacks(watchdog)
      val now = SystemClock.uptimeMillis()
      if (now - lastProgressAt >= 250L || count == totalFrames) {
        lastProgressAt = now
        onProgress(count.toDouble() / totalFrames)
      }
      if (!stopped) {
        if (submitted == totalFrames || encoded < submitted) {
          mainHandler.postDelayed(watchdog, 15_000L)
        }
        if (submitted < totalFrames && coolingSince == 0L) schedule()
      }
    }

    private fun stopRendering() {
      if (stopped) return
      stopped = true
      mainHandler.removeCallbacks(draw)
      mainHandler.removeCallbacks(finishRendering)
      mainHandler.removeCallbacks(watchdog)
      if (coolingSince != 0L) onCooling(false)
      lastFrameFence?.let(engine::destroyFence)
      lastFrameFence = null
      chain?.let(engine::destroySwapChain)
      chain = null
      quality?.restore()
      quality = null
    }

    fun cancel(error: Throwable) {
      if (cancellation != null) return
      cancellation = error
      val wasRendering = chain != null
      stopRendering()
      if (wasRendering) engine.flushAndWait(1_000_000_000L)
      encoder.abort(error)
    }

    fun cancelByUser() {
      if (!stopped) cancel(IllegalStateException("Bekor qilindi"))
    }

    private fun complete(outcome: Result<String>) {
      activeExport = null
      val result = cancellation?.let { Result.failure(it) } ?: outcome.map { path ->
        val output = checkNotNull(format)
        mapOf("path" to path, "width" to output.width, "height" to output.height, "frames" to totalFrames)
      }
      onComplete(result)
    }
  }

  /** The preview is restored from the same options even when encoding is cancelled. */
  private class ExportQuality(private val engine: Engine, private val view: View) {
    private val viewport = view.viewport
    private val dynamic = view.dynamicResolutionOptions
    private val msaa = view.multiSampleAntiAliasingOptions
    private val taa = view.temporalAntiAliasingOptions
    private val antialiasing = view.antiAliasing
    private val ssr = view.screenSpaceReflectionsOptions
    private val ao = view.ambientOcclusionOptions

    fun apply(width: Int, height: Int) {
      view.viewport = Viewport(0, 0, width, height)
      view.clearFrameHistory(engine)
      view.dynamicResolutionOptions = View.DynamicResolutionOptions().apply { enabled = false }
      view.multiSampleAntiAliasingOptions = View.MultiSampleAntiAliasingOptions().apply { enabled = false }
      view.temporalAntiAliasingOptions = View.TemporalAntiAliasingOptions().apply { enabled = false }
      view.antiAliasing = View.AntiAliasing.FXAA
      view.screenSpaceReflectionsOptions = View.ScreenSpaceReflectionsOptions().apply { enabled = false }
      view.ambientOcclusionOptions = View.AmbientOcclusionOptions().apply {
        enabled = ao.enabled
        radius = ao.radius
        intensity = ao.intensity
        resolution = 0.5f
        quality = View.QualityLevel.LOW
        upsampling = View.QualityLevel.LOW
      }
    }

    fun restore() {
      view.viewport = viewport
      view.dynamicResolutionOptions = dynamic
      view.multiSampleAntiAliasingOptions = msaa
      view.temporalAntiAliasingOptions = taa
      view.antiAliasing = antialiasing
      view.screenSpaceReflectionsOptions = ssr
      view.ambientOcclusionOptions = ao
      view.clearFrameHistory(engine)
    }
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
}
