package com.example.viewer_flutter.renderer.geometry

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.util.Locale
import kotlin.math.max
import kotlin.math.roundToInt

/**
 * Copies embedded glTF image bufferViews into the repacked binary chunk,
 * downscaling oversized (>1536px) textures to <=1024px while keeping alpha,
 * normal, roughness, metallic, and mask maps lossless.
 */
internal object GlbTextureOptimizer {
  fun copyAndDownscaleImages(
    root: JSONObject,
    sourceData: ByteBuffer,
    sourceBufferViews: JSONArray,
    binStart: Int,
    appendBin: (ByteArray) -> Int,
  ) {
    val images = root.optJSONArray("images") ?: return
    val copiedImageBvs = mutableMapOf<Int, Pair<Int, String?>>()
    val boundsOpts = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    for (i in 0 until images.length()) {
      val img = images.optJSONObject(i) ?: continue
      val origBvIdx = img.optInt("bufferView", -1)
      if (origBvIdx >= 0 && origBvIdx < sourceBufferViews.length()) {
        val imgName = img.optString("name").lowercase(Locale.ROOT)
        val origMime = img.optString("mimeType").ifBlank { null }
        val (newBvIdx, newMime) = copiedImageBvs.getOrPut(origBvIdx) {
          val origBv = sourceBufferViews.getJSONObject(origBvIdx)
          val bvOff = binStart + origBv.optInt("byteOffset", 0)
          val bvLen = origBv.optInt("byteLength", 0)
          val rawBytes = ByteArray(bvLen)
          sourceData.position(bvOff)
          sourceData.get(rawBytes)
          BitmapFactory.decodeByteArray(rawBytes, 0, rawBytes.size, boundsOpts)
          val maxDim = max(boundsOpts.outWidth, boundsOpts.outHeight)
          if (maxDim > 1536) {
            var sample = 1
            while ((maxDim / sample) > 1024) sample *= 2
            val decOpts = BitmapFactory.Options().apply { inSampleSize = sample }
            val decoded = BitmapFactory.decodeByteArray(rawBytes, 0, rawBytes.size, decOpts)
            if (decoded != null) {
              val curMax = max(decoded.width, decoded.height)
              val scaled = if (curMax > 1024) {
                val ratio = 1024f / curMax
                Bitmap.createScaledBitmap(
                  decoded,
                  max(1, (decoded.width * ratio).roundToInt()),
                  max(1, (decoded.height * ratio).roundToInt()),
                  true,
                ).also { if (it !== decoded) decoded.recycle() }
              } else {
                decoded
              }
              val keepLossless = scaled.hasAlpha() || imgName.contains("normal") ||
                imgName.contains("rough") || imgName.contains("metal") || imgName.contains("mask")
              val encOut = ByteArrayOutputStream(256 * 1024)
              val fmt = if (keepLossless) Bitmap.CompressFormat.PNG else Bitmap.CompressFormat.JPEG
              scaled.compress(fmt, if (keepLossless) 100 else 92, encOut)
              scaled.recycle()
              appendBin(encOut.toByteArray()) to (if (keepLossless) "image/png" else "image/jpeg")
            } else {
              appendBin(rawBytes) to origMime
            }
          } else {
            appendBin(rawBytes) to origMime
          }
        }
        img.put("bufferView", newBvIdx)
        if (newMime != null) img.put("mimeType", newMime)
      }
    }
  }
}
