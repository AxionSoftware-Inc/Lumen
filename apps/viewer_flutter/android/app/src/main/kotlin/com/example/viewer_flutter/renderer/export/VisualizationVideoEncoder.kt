package com.example.viewer_flutter.renderer.export

import android.content.ContentValues
import android.content.Context
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaCodecList
import android.media.MediaFormat
import android.media.MediaMuxer
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.HandlerThread
import android.provider.MediaStore
import android.util.Log
import android.view.Surface
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/** Owns MediaCodec and the destination on a single background looper. */
internal class VisualizationVideoEncoder(
  private val context: Context,
  private val callbackHandler: Handler,
  private val totalFrames: Int,
  private val onReady: (Surface, Format) -> Unit,
  private val onEncoded: (Int) -> Unit,
  private val onError: (Throwable) -> Unit,
  private val onClosed: (Result<String>) -> Unit,
) {
  data class Format(val width: Int, val height: Int, val hardware: Boolean)

  private val thread = HandlerThread("lumen-video-encoder", android.os.Process.THREAD_PRIORITY_BACKGROUND)
    .apply { start() }
  private val worker = Handler(thread.looper)
  private var codec: MediaCodec? = null
  private var surface: Surface? = null
  private var output: MediaMuxer? = null
  private var track = -1
  private var uri: Uri? = null
  private var file: File? = null
  private var path: String? = null
  private var encoded = 0
  private var closing = false
  private var closingForError = false
  private val eosTimeout = Runnable { reportError(IllegalStateException("Enkoder videoni yakunlay olmadi")) }

  fun start(width: Int, height: Int) {
    worker.post {
      try {
        val (mc, input, format) = openEncoder(width, height)
        codec = mc
        surface = input
        output = openOutput(format)
        mc.start()
        callbackHandler.post { onReady(input, format) }
      } catch (error: Exception) {
        reportError(error)
      }
    }
  }

  fun finish() {
    worker.post {
      try {
        checkNotNull(codec).signalEndOfInputStream()
        worker.postDelayed(eosTimeout, 12_000L)
      } catch (error: Exception) {
        reportError(error)
      }
    }
  }

  fun abort(error: Throwable) {
    worker.post { close(error) }
  }

  private val callbacks = object : MediaCodec.Callback() {
    override fun onInputBufferAvailable(codec: MediaCodec, index: Int) = Unit

    override fun onOutputFormatChanged(codec: MediaCodec, format: MediaFormat) {
      if (codec !== this@VisualizationVideoEncoder.codec || closing || closingForError) return
      try {
        check(track < 0) { "Video format changed after recording started" }
        val muxer = checkNotNull(output)
        track = muxer.addTrack(format)
        muxer.start()
      } catch (error: Exception) {
        track = -1
        reportError(error)
      }
    }

    override fun onOutputBufferAvailable(codec: MediaCodec, index: Int, info: MediaCodec.BufferInfo) {
      if (codec !== this@VisualizationVideoEncoder.codec || closing) return
      try {
        try {
          if (!closingForError && info.size > 0 && (info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) == 0) {
            check(track >= 0 && encoded < totalFrames) { "Unexpected video sample" }
            val data = checkNotNull(codec.getOutputBuffer(index))
            // AVC baseline / no B-frames: buffer order is the export frame order.
            info.presentationTimeUs = VisualizationVideoExportPolicy.timestampNs(encoded) / 1000
            checkNotNull(output).writeSampleData(track, data, info)
            val count = ++encoded
            callbackHandler.post { onEncoded(count) }
          }
        } finally {
          codec.releaseOutputBuffer(index, false)
        }
        if (!closingForError && (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) {
          check(encoded == totalFrames) { "Video kadrlari yetishmayapti: $encoded/$totalFrames" }
          close(null)
        }
      } catch (error: Exception) {
        reportError(error)
      }
    }

    override fun onError(codec: MediaCodec, error: MediaCodec.CodecException) {
      if (codec === this@VisualizationVideoEncoder.codec) reportError(error)
    }
  }

  private fun openEncoder(requestedWidth: Int, requestedHeight: Int): Triple<MediaCodec, Surface, Format> {
    val mime = MediaFormat.MIMETYPE_VIDEO_AVC
    val fps = VisualizationVideoExportPolicy.FPS
    val sizes = listOf(requestedWidth to requestedHeight, 2560 to 1440, 1920 to 1080, 1280 to 720)
      .distinct().filter { (width, height) -> width <= requestedWidth && height <= requestedHeight }
    val encoders = MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos.filter { info ->
      info.isEncoder && info.supportedTypes.any { it.equals(mime, ignoreCase = true) }
    }
    var lastError: Exception? = null
    for (hardware in listOf(true, false)) {
      for ((width, height) in sizes) {
        if (!hardware && width > 1920) continue
        for (info in encoders) {
          if (isHardware(info) != hardware) continue
          val caps = info.getCapabilitiesForType(mime)
          val video = caps.videoCapabilities ?: continue
          if (MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface !in caps.colorFormats ||
            !video.areSizeAndRateSupported(width, height, fps.toDouble())
          ) continue
          val format = MediaFormat.createVideoFormat(mime, width, height).apply {
            setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface)
            setInteger(MediaFormat.KEY_BIT_RATE, video.bitrateRange.clamp(when {
              width >= 3840 -> 24_000_000
              width >= 2560 -> 13_000_000
              else -> 8_000_000
            }))
            setInteger(MediaFormat.KEY_FRAME_RATE, fps)
            setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 2)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
              setInteger(MediaFormat.KEY_MAX_B_FRAMES, 0)
            } else {
              setInteger(MediaFormat.KEY_PROFILE, MediaCodecInfo.CodecProfileLevel.AVCProfileBaseline)
            }
          }
          var candidate: MediaCodec? = null
          try {
            val mc = MediaCodec.createByCodecName(info.name)
            candidate = mc
            mc.setCallback(callbacks, worker)
            mc.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            return Triple(mc, mc.createInputSurface(), Format(width, height, hardware))
          } catch (error: Exception) {
            lastError = error
            runCatching { candidate?.release() }
          }
        }
      }
    }
    throw IllegalStateException("Mos MP4 enkoder topilmadi", lastError)
  }

  private fun isHardware(info: MediaCodecInfo): Boolean {
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) return info.isHardwareAccelerated
    val name = info.name.lowercase(Locale.ROOT)
    return !name.startsWith("omx.google.") && !name.startsWith("c2.android.") && !name.startsWith("c2.google.")
  }

  private fun openOutput(format: Format): MediaMuxer {
    val stamp = SimpleDateFormat("yyyyMMdd_HHmmss_SSS", Locale.US).format(Date())
    val name = "Lumen_${format.width}x${format.height}_$stamp.mp4"
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
      val relativePath = "${Environment.DIRECTORY_MOVIES}/Lumen"
      val values = ContentValues().apply {
        put(MediaStore.Video.Media.DISPLAY_NAME, name)
        put(MediaStore.Video.Media.MIME_TYPE, "video/mp4")
        put(MediaStore.Video.Media.RELATIVE_PATH, relativePath)
        put(MediaStore.Video.Media.IS_PENDING, 1)
      }
      val resolver = context.contentResolver
      val pending = checkNotNull(resolver.insert(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, values))
      uri = pending
      path = "$relativePath/$name"
      return checkNotNull(resolver.openFileDescriptor(pending, "rw")).use {
        MediaMuxer(it.fileDescriptor, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
      }
    }
    val directory = File(context.getExternalFilesDir(Environment.DIRECTORY_MOVIES), "Lumen").apply { mkdirs() }
    val destination = File(directory, name)
    file = destination
    path = destination.absolutePath
    return MediaMuxer(destination.absolutePath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
  }

  private fun reportError(error: Throwable) {
    if (closing || closingForError) return
    closingForError = true
    callbackHandler.post { onError(error) }
  }

  private fun close(error: Throwable?) {
    if (closing) return
    closing = true
    worker.removeCallbacks(eosTimeout)
    var failure = error
    if (track >= 0) {
      runCatching { output?.stop() }.onFailure { if (failure == null) failure = it }
    }
    runCatching { output?.release() }.onFailure { if (failure == null) failure = it }
    runCatching { codec?.release() }
    runCatching { surface?.release() }
    val pending = uri
    if (pending != null && failure == null) {
      runCatching {
        val published = ContentValues().apply { put(MediaStore.Video.Media.IS_PENDING, 0) }
        check(context.contentResolver.update(pending, published, null, null) > 0)
      }.onFailure { failure = it }
    }
    if (failure != null) {
      runCatching {
        if (pending != null) context.contentResolver.delete(pending, null, null) else file?.delete()
      }.onFailure { Log.w("LumenSample", "Could not remove incomplete video", it) }
    }
    val result = failure?.let { Result.failure<String>(it) } ?: Result.success(checkNotNull(path))
    callbackHandler.post { onClosed(result) }
    thread.quitSafely()
  }
}
