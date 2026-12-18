package com.example.viewer_flutter.renderer.optimizer

import com.example.viewer_flutter.renderer.geometry.GlbBinaryPacker
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.Locale
import kotlin.math.max
import kotlin.math.roundToInt

/**
 * Copies embedded glTF image bufferViews into the repacked binary chunk,
 * downscaling oversized (>1536px) textures to <=1024px while keeping alpha,
 * normal, roughness, metallic, and mask maps lossless.
 */
internal object GlbTextureOptimizer {
  /**
   * Checks a standalone GLB [source] buffer and downscales any embedded textures
   * wider/taller than 1536px to <= 1024px. Returns [source] untouched in <5ms
   * when all textures are already mobile-sized.
   */
  fun optimizeStandaloneGlb(source: ByteBuffer): ByteBuffer {
    val buf = source.duplicate().order(ByteOrder.LITTLE_ENDIAN)
    if (buf.remaining() < 28) return source
    if (buf.getInt(0) != GlbBinaryPacker.GLB_MAGIC || buf.getInt(4) != 2) return source
    var jsonBytes: ByteArray? = null
    var binStart = -1
    var binLength = 0
    var pos = 12
    val limit = buf.limit()
    while (pos + 8 <= limit) {
      val chunkLen = buf.getInt(pos)
      val chunkType = buf.getInt(pos + 4)
      val dataStart = pos + 8
      if (chunkLen < 0 || dataStart + chunkLen > limit) break
      if (chunkType == GlbBinaryPacker.CHUNK_JSON) {
        jsonBytes = ByteArray(chunkLen)
        buf.position(dataStart)
        buf.get(jsonBytes)
      } else if (chunkType == GlbBinaryPacker.CHUNK_BIN) {
        binStart = dataStart
        binLength = chunkLen
      }
      pos = dataStart + ((chunkLen + 3) and 3.inv())
    }
    if (jsonBytes == null || binStart < 0 || binLength <= 0) return source
    val root = runCatching {
      JSONObject(String(jsonBytes, Charsets.UTF_8).trimEnd('\u0000', ' '))
    }.getOrNull() ?: return source
    val images = root.optJSONArray("images") ?: return source
    val bufferViews = root.optJSONArray("bufferViews") ?: return source
    val boundsOpts = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    var needsDownscale = false
    for (i in 0 until images.length()) {
      val img = images.optJSONObject(i) ?: continue
      if (GlbTextureAtlas.isAtlasImage(img) || img.optString("mimeType").equals("image/ktx2", ignoreCase = true)) continue
      val bvIdx = img.optInt("bufferView", -1)
      if (bvIdx !in 0 until bufferViews.length()) continue
      val bv = bufferViews.getJSONObject(bvIdx)
      val bvOff = binStart + bv.optInt("byteOffset", 0)
      val bvLen = bv.optInt("byteLength", 0)
      if (bvLen <= 0 || bvOff + bvLen > limit) continue
      val raw = ByteArray(bvLen)
      buf.position(bvOff)
      buf.get(raw)
      BitmapFactory.decodeByteArray(raw, 0, raw.size, boundsOpts)
      if (max(boundsOpts.outWidth, boundsOpts.outHeight) > 1536) {
        needsDownscale = true
        break
      }
    }
    if (!needsDownscale) return source

    val packer = GlbBinaryPacker()
    val accessors = root.optJSONArray("accessors") ?: JSONArray()
    for (a in 0 until accessors.length()) {
      val bvIdx = accessors.optJSONObject(a)?.optInt("bufferView", -1) ?: -1
      val target = if (bvIdx in 0 until bufferViews.length()) {
        bufferViews.getJSONObject(bvIdx).optInt("target").takeIf { it == 34962 || it == 34963 }
      } else {
        null
      }
      packer.copyAccessor(buf, accessors, bufferViews, binStart, a, target) ?: return source
    }
    copyAndDownscaleImages(root, buf, bufferViews, binStart) { bytes -> packer.appendAlignedBin(bytes) }
    val meshes = root.optJSONArray("meshes") ?: JSONArray()
    val nodes = root.optJSONArray("nodes") ?: JSONArray()
    val activeScene = root.optInt("scene", 0).coerceAtLeast(0)
    val sceneNodes = root.optJSONArray("scenes")?.optJSONObject(activeScene)?.optJSONArray("nodes")
      ?: JSONArray().apply { for (i in 0 until nodes.length()) put(i) }
    return packer.finalizeGlb(root, meshes, nodes, sceneNodes)
  }

  fun copyAndDownscaleImages(
    root: JSONObject,
    sourceData: ByteBuffer,
    sourceBufferViews: JSONArray,
    binStart: Int,
    alreadyPacked: Set<JSONObject> = emptySet(),
    appendBin: (ByteArray) -> Int,
  ) {
    val images = root.optJSONArray("images") ?: return
    val textures = root.optJSONArray("textures")
    val materials = root.optJSONArray("materials")
    val losslessImageIndices = HashSet<Int>()
    if (textures != null && materials != null) {
      fun resolveTexImage(texIdx: Int): Int {
        val tex = textures.optJSONObject(texIdx) ?: return -1
        val webpSrc = tex.optJSONObject("extensions")?.optJSONObject("EXT_texture_webp")?.optInt("source", -1) ?: -1
        if (webpSrc >= 0) return webpSrc
        return tex.optInt("source", -1)
      }
      for (m in 0 until materials.length()) {
        val mat = materials.optJSONObject(m) ?: continue
        val pbr = mat.optJSONObject("pbrMetallicRoughness")
        mat.optJSONObject("normalTexture")?.optInt("index", -1)?.takeIf { it >= 0 }?.let {
          val imgIdx = resolveTexImage(it)
          if (imgIdx >= 0) losslessImageIndices.add(imgIdx)
        }
        pbr?.optJSONObject("metallicRoughnessTexture")?.optInt("index", -1)?.takeIf { it >= 0 }?.let {
          val imgIdx = resolveTexImage(it)
          if (imgIdx >= 0) losslessImageIndices.add(imgIdx)
        }
        mat.optJSONObject("occlusionTexture")?.optInt("index", -1)?.takeIf { it >= 0 }?.let {
          val imgIdx = resolveTexImage(it)
          if (imgIdx >= 0) losslessImageIndices.add(imgIdx)
        }
        val alphaMode = mat.optString("alphaMode")
        if (alphaMode == "MASK" || alphaMode == "BLEND") {
          pbr?.optJSONObject("baseColorTexture")?.optInt("index", -1)?.takeIf { it >= 0 }?.let {
            val imgIdx = resolveTexImage(it)
            if (imgIdx >= 0) losslessImageIndices.add(imgIdx)
          }
        }
      }
    }

    val copiedImageBvs = mutableMapOf<Int, Pair<Int, String?>>()
    val boundsOpts = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    for (i in 0 until images.length()) {
      val img = images.optJSONObject(i) ?: continue
      if (img in alreadyPacked) continue
      val origBvIdx = img.optInt("bufferView", -1)
      if (origBvIdx >= 0 && origBvIdx < sourceBufferViews.length()) {
        val imgName = img.optString("name").lowercase(Locale.ROOT)
        val origMime = img.optString("mimeType").ifBlank { null }
        val forceLosslessByRole = i in losslessImageIndices
        val (newBvIdx, newMime) = copiedImageBvs.getOrPut(origBvIdx) {
          val origBv = sourceBufferViews.getJSONObject(origBvIdx)
          val bvOff = binStart + origBv.optInt("byteOffset", 0)
          val bvLen = origBv.optInt("byteLength", 0)
          val rawBytes = ByteArray(bvLen)
          sourceData.position(bvOff)
          sourceData.get(rawBytes)
          if (GlbTextureAtlas.isAtlasImage(img) || origMime.equals("image/ktx2", ignoreCase = true)) {
            appendBin(rawBytes) to origMime
          } else {
            BitmapFactory.decodeByteArray(rawBytes, 0, rawBytes.size, boundsOpts)
            val maxDim = max(boundsOpts.outWidth, boundsOpts.outHeight)
            if (maxDim > 1536) {
              var sample = 1
              while ((maxDim / (sample * 2)) >= 1024) sample *= 2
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
                val keepLossless = forceLosslessByRole || scaled.hasAlpha() || imgName.contains("normal") ||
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
        }
        img.put("bufferView", newBvIdx)
        if (newMime != null) img.put("mimeType", newMime)
      }
    }
  }
}
