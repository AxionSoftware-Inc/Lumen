package com.example.viewer_flutter.renderer.materials

import android.graphics.Bitmap
import android.util.Log
import com.google.android.filament.Engine
import com.google.android.filament.Texture
import java.io.File
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.channels.FileChannel
import kotlin.math.max
import kotlin.math.roundToInt

/**
 * Native C++ NDK hardware ETC2 texture compressor & Filament compressed-mipmap uploader.
 *
 * Encodes decoded RGB/RGBA Bitmaps into hardware-compressed ETC2 (`0.5 B/px` RGB,
 * `1.0 B/px` RGBA with EAC alpha) with full mipmap chains stored in `.ltex` cache
 * files so GPU VRAM consumption drops 4x-8x on large Revit/Unreal/Blender models.
 */
internal object LumenTexCompressor {
  private val loaded: Boolean = runCatching {
    System.loadLibrary("lumen_texcomp")
    true
  }.onFailure { err ->
    Log.w("LumenSample", "lumen_texcomp native library unavailable; falling back to uncompressed textures", err)
  }.getOrDefault(false)

  val isAvailable: Boolean get() = loaded

  @JvmStatic
  private external fun nativeEncodeEtc2Ltex(
    rgba: ByteArray,
    width: Int,
    height: Int,
    isSrgb: Boolean,
    hasAlpha: Boolean,
  ): ByteArray?

  /** Checks whether the active GPU backend supports hardware ETC2 textures. */
  fun supportsEtc2(engine: Engine): Boolean =
    Texture.isTextureFormatSupported(engine, Texture.InternalFormat.ETC2_SRGB8) &&
      Texture.isTextureFormatSupported(engine, Texture.InternalFormat.ETC2_RGB8) &&
      Texture.isTextureFormatSupported(engine, Texture.InternalFormat.ETC2_EAC_SRGBA8) &&
      Texture.isTextureFormatSupported(engine, Texture.InternalFormat.ETC2_EAC_RGBA8)

  /**
   * Encodes [bitmap] (downscaling if wider/taller than [maxDimension]) into an `.ltex`
   * mipmapped ETC2 byte array suitable for disk caching and zero-CPU GPU upload.
   */
  fun encodeBitmapToLtex(
    bitmap: Bitmap,
    isSrgb: Boolean,
    preserveAlpha: Boolean,
    maxDimension: Int = 1024,
  ): ByteArray? {
    if (!loaded) return null
    val curMax = max(bitmap.width, bitmap.height)
    val working = if (curMax > maxDimension) {
      val ratio = maxDimension.toFloat() / curMax.toFloat()
      val nw = max(4, (bitmap.width * ratio).roundToInt())
      val nh = max(4, (bitmap.height * ratio).roundToInt())
      Bitmap.createScaledBitmap(bitmap, nw, nh, true)
    } else {
      bitmap
    }
    val argb = if (working.config != Bitmap.Config.ARGB_8888) {
      working.copy(Bitmap.Config.ARGB_8888, false).also {
        if (working !== bitmap) working.recycle()
      }
    } else {
      working
    }
    try {
      val w = argb.width
      val h = argb.height
      if (w <= 0 || h <= 0) return null
      val pixels = IntArray(w * h)
      argb.getPixels(pixels, 0, w, 0, 0, w, h)
      val rgba = ByteArray(w * h * 4)
      var detectedAlpha = false
      var outIdx = 0
      for (p in pixels) {
        val a = (p ushr 24) and 0xFF
        if (preserveAlpha && a < 252) detectedAlpha = true
        rgba[outIdx++] = ((p ushr 16) and 0xFF).toByte()
        rgba[outIdx++] = ((p ushr 8) and 0xFF).toByte()
        rgba[outIdx++] = (p and 0xFF).toByte()
        rgba[outIdx++] = a.toByte()
      }
      return nativeEncodeEtc2Ltex(rgba, w, h, isSrgb, preserveAlpha && detectedAlpha)
    } finally {
      if (argb !== bitmap) argb.recycle()
    }
  }

  /**
   * Maps a cached `.ltex` file directly and uploads all hardware-compressed ETC2
   * mip levels to Filament VRAM. Returns the created [Texture] + estimated VRAM bytes.
   */
  fun loadTextureFromLtex(engine: Engine, file: File, maxMipLevels: Int = Int.MAX_VALUE): Pair<Texture, Int>? {
    if (!file.isFile || file.length() < 28L) return null
    val mapped = RandomAccessFile(file, "r").use { raf ->
      raf.channel.map(FileChannel.MapMode.READ_ONLY, 0, raf.length())
    }.order(ByteOrder.LITTLE_ENDIAN)
    if (mapped.remaining() < 24) return null
    if (mapped.get(0) != 'L'.code.toByte() ||
      mapped.get(1) != 'T'.code.toByte() ||
      mapped.get(2) != 'E'.code.toByte() ||
      mapped.get(3) != 'X'.code.toByte()
    ) {
      return null
    }
    val version = mapped.getInt(4)
    if (version != 1) return null
    val width = mapped.getInt(8)
    val height = mapped.getInt(12)
    val flags = mapped.getInt(16)
    val mipCount = mapped.getInt(20)
    if (width <= 0 || height <= 0 || mipCount !in 1..16) return null
    val headerBytes = 24 + mipCount * 4
    val uploadLevels = mipCount.coerceAtMost(maxMipLevels.coerceAtLeast(1))
    if (mapped.remaining() < headerBytes) return null

    val isSrgb = (flags and 1) != 0
    val hasAlpha = (flags and 2) != 0
    val internalFmt = when {
      isSrgb && hasAlpha -> Texture.InternalFormat.ETC2_EAC_SRGBA8
      hasAlpha -> Texture.InternalFormat.ETC2_EAC_RGBA8
      isSrgb -> Texture.InternalFormat.ETC2_SRGB8
      else -> Texture.InternalFormat.ETC2_RGB8
    }
    val compressedFmt = when {
      isSrgb && hasAlpha -> Texture.CompressedFormat.ETC2_EAC_SRGBA8
      hasAlpha -> Texture.CompressedFormat.ETC2_EAC_RGBA8
      isSrgb -> Texture.CompressedFormat.ETC2_SRGB8
      else -> Texture.CompressedFormat.ETC2_RGB8
    }
    if (!Texture.isTextureFormatSupported(engine, internalFmt)) return null

    val levelSizes = IntArray(mipCount) { idx -> mapped.getInt(24 + idx * 4) }
    var cursor = headerBytes
    var totalVramBytes = 0
    val texture = Texture.Builder()
      .width(width)
      .height(height)
      .levels(uploadLevels)
      .sampler(Texture.Sampler.SAMPLER_2D)
      .format(internalFmt)
      .build(engine)

    for (level in 0 until uploadLevels) {
      val sz = levelSizes[level]
      if (sz <= 0 || cursor + sz > mapped.limit()) {
        engine.destroyTexture(texture)
        return null
      }
      val slice = ByteBuffer.allocateDirect(sz)
      val dup = mapped.duplicate()
      dup.position(cursor)
      dup.limit(cursor + sz)
      slice.put(dup)
      slice.flip()
      texture.setImage(
        engine,
        level,
        Texture.PixelBufferDescriptor(slice, compressedFmt, sz),
      )
      cursor += sz
      totalVramBytes += sz
    }
    return texture to totalVramBytes
  }
}
