package com.example.viewer_flutter.renderer.optimizer

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.util.Log
import com.example.viewer_flutter.renderer.geometry.GlbBinaryPacker
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.MessageDigest
import java.util.Locale
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.roundToInt
import kotlin.math.sqrt

/**
 * Optimizes embedded glTF image bufferViews in the repacked binary chunk:
 *  - Downscales oversized (>1024px) textures to <=1024px while keeping atlas pages and KTX2 untouched.
 *  - Renormalizes tangent-space normal maps after downscaling so bump lighting does not flatten.
 *  - Inspects actual alpha pixels instead of Bitmap.hasAlpha() (eliminating fake-alpha 32-bit PNG bloat).
 *  - Collapses degenerate solid-color textures (>=64px) to 4x4 PNGs (99.9%+ VRAM & disk savings).
 *  - Replaces corrupt/unreadable image payloads with safe 1x1 neutral fallback PNGs.
 *  - Content-hash deduplicates identical embedded image bytes across separate bufferViews.
 *  - Never inflates bytes on same-resolution re-encode, and strips dangling EXT_texture_webp metadata.
 */
internal object GlbTextureOptimizer {
  private const val MAX_MOBILE_DIM = 1024
  private const val CONSTANT_COLLAPSE_MIN_DIM = 64
  private const val CONSTANT_TOLERANCE = 2
  private const val CONSTANT_OUT_DIM = 4

  /**
   * Checks a standalone GLB [source] buffer and optimizes embedded textures
   * (oversized, constant, duplicate, corrupt, fake-alpha PNGs). Returns [source]
   * untouched when no image needs optimization.
   */
  fun optimizeStandaloneGlb(source: ByteBuffer, maxDimension: Int = MAX_MOBILE_DIM): ByteBuffer {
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
    val seenHashes = HashSet<String>(images.length())
    var needsOptimization = false
    for (i in 0 until images.length()) {
      val img = images.optJSONObject(i) ?: continue
      if (GlbTextureAtlas.isAtlasImage(img) || img.optString("mimeType").equals("image/ktx2", ignoreCase = true)) continue
      val bvIdx = img.optInt("bufferView", -1)
      if (bvIdx !in 0 until bufferViews.length()) continue
      val bv = bufferViews.getJSONObject(bvIdx)
      val bvOff = binStart + bv.optInt("byteOffset", 0)
      val bvLen = bv.optInt("byteLength", 0)
      if (bvLen <= 0 || bvOff < binStart || bvOff + bvLen > limit) {
        needsOptimization = true
        break
      }
      val raw = ByteArray(bvLen)
      buf.position(bvOff)
      buf.get(raw)
      if (!seenHashes.add(shortSha1(raw))) {
        needsOptimization = true
        break
      }
      boundsOpts.outWidth = 0
      boundsOpts.outHeight = 0
      BitmapFactory.decodeByteArray(raw, 0, raw.size, boundsOpts)
      val outW = boundsOpts.outWidth
      val outH = boundsOpts.outHeight
      if (outW <= 0 || outH <= 0) {
        needsOptimization = true
        break
      }
      val maxDim = max(outW, outH)
      if (maxDim > maxDimension) {
        needsOptimization = true
        break
      }
      // Large uncompressed PNGs (>= 64px, >= 24KB) may be solid-color or fake-alpha 32-bit RGB.
      val mime = img.optString("mimeType").lowercase(Locale.ROOT)
      if (maxDim >= CONSTANT_COLLAPSE_MIN_DIM && mime == "image/png" && bvLen >= 24 * 1024) {
        needsOptimization = true
        break
      }
    }
    if (!needsOptimization) return source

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
    copyAndDownscaleImages(root, buf, bufferViews, binStart, maxDimension = maxDimension) { bytes ->
      packer.appendAlignedBin(bytes)
    }
    val meshes = root.optJSONArray("meshes") ?: JSONArray()
    val nodes = root.optJSONArray("nodes") ?: JSONArray()
    val activeScene = root.optInt("scene", 0).coerceAtLeast(0)
    val sceneNodes = root.optJSONArray("scenes")?.optJSONObject(activeScene)?.optJSONArray("nodes")
      ?: JSONArray().apply { for (i in 0 until nodes.length()) put(i) }
    return packer.finalizeGlb(root, meshes, nodes, sceneNodes)
  }

  /**
   * Returns true if [bitmap] is effectively constant (every sampled pixel within
   * [CONSTANT_TOLERANCE] of the first pixel across R, G, B, A).
   */
  internal fun detectConstantColor(bitmap: Bitmap, tolerance: Int = CONSTANT_TOLERANCE): Int? {
    val w = bitmap.width
    val h = bitmap.height
    if (w <= 0 || h <= 0) return null
    val rowBuf = IntArray(w)
    var refR = 0; var refG = 0; var refB = 0; var refA = 0
    var sumR = 0L; var sumG = 0L; var sumB = 0L; var sumA = 0L
    var count = 0
    val stepY = max(1, h / 64)
    val stepX = max(1, w / 64)
    for (y in 0 until h step stepY) {
      bitmap.getPixels(rowBuf, 0, w, 0, y, w, 1)
      for (x in 0 until w step stepX) {
        val px = rowBuf[x]
        val a = (px ushr 24) and 0xFF
        val r = (px ushr 16) and 0xFF
        val g = (px ushr 8) and 0xFF
        val b = px and 0xFF
        if (count == 0) {
          refR = r; refG = g; refB = b; refA = a
        } else if (
          abs(r - refR) > tolerance ||
          abs(g - refG) > tolerance ||
          abs(b - refB) > tolerance ||
          abs(a - refA) > tolerance
        ) {
          return null
        }
        sumR += r; sumG += g; sumB += b; sumA += a
        count++
      }
    }
    if (count == 0) return null
    val avgA = (sumA / count).toInt().coerceIn(0, 255)
    val avgR = (sumR / count).toInt().coerceIn(0, 255)
    val avgG = (sumG / count).toInt().coerceIn(0, 255)
    val avgB = (sumB / count).toInt().coerceIn(0, 255)
    return (avgA shl 24) or (avgR shl 16) or (avgG shl 8) or avgB
  }

  /** Inspects actual pixel alpha instead of trusting `Bitmap.hasAlpha()` (which is true for opaque 32-bit PNGs). */
  internal fun hasMeaningfulAlpha(bitmap: Bitmap): Boolean {
    if (!bitmap.hasAlpha()) return false
    val w = bitmap.width
    val h = bitmap.height
    if (w <= 0 || h <= 0) return false
    val rowBuf = IntArray(w)
    val stepY = max(1, h / 96)
    val stepX = max(1, w / 96)
    for (y in 0 until h step stepY) {
      bitmap.getPixels(rowBuf, 0, w, 0, y, w, 1)
      for (x in 0 until w step stepX) {
        if (((rowBuf[x] ushr 24) and 0xFF) < 252) return true
      }
    }
    return false
  }

  /** Renormalizes tangent-space RGB normals in-place after bilinear downscaling. */
  private fun renormalizeNormalMapInPlace(bitmap: Bitmap): Bitmap {
    val mutable = if (bitmap.isMutable && bitmap.config == Bitmap.Config.ARGB_8888) {
      bitmap
    } else {
      bitmap.copy(Bitmap.Config.ARGB_8888, true).also { bitmap.recycle() }
    }
    val w = mutable.width
    val h = mutable.height
    val row = IntArray(w)
    for (y in 0 until h) {
      mutable.getPixels(row, 0, w, 0, y, w, 1)
      for (x in 0 until w) {
        val px = row[x]
        val nx = ((px ushr 16) and 0xFF) / 127.5f - 1f
        val ny = ((px ushr 8) and 0xFF) / 127.5f - 1f
        val nz = (px and 0xFF) / 127.5f - 1f
        val len = sqrt(nx * nx + ny * ny + nz * nz)
        if (len > 1e-4f && abs(len - 1f) > 0.01f) {
          val inv = 1f / len
          val r = ((nx * inv * 0.5f + 0.5f) * 255f).roundToInt().coerceIn(0, 255)
          val g = ((ny * inv * 0.5f + 0.5f) * 255f).roundToInt().coerceIn(0, 255)
          val b = ((nz * inv * 0.5f + 0.5f) * 255f).roundToInt().coerceIn(0, 255)
          row[x] = (0xFF shl 24) or (r shl 16) or (g shl 8) or b
        }
      }
      mutable.setPixels(row, 0, w, 0, y, w, 1)
    }
    return mutable
  }

  private fun encodeSolidPng(argb: Int, dim: Int): ByteArray {
    val bmp = Bitmap.createBitmap(dim, dim, Bitmap.Config.ARGB_8888)
    return try {
      bmp.eraseColor(argb)
      val out = ByteArrayOutputStream(256)
      bmp.compress(Bitmap.CompressFormat.PNG, 100, out)
      out.toByteArray()
    } finally {
      bmp.recycle()
    }
  }

  fun copyAndDownscaleImages(
    root: JSONObject,
    sourceData: ByteBuffer,
    sourceBufferViews: JSONArray,
    binStart: Int,
    alreadyPacked: Set<JSONObject> = emptySet(),
    maxDimension: Int = MAX_MOBILE_DIM,
    appendBin: (ByteArray) -> Int,
  ) {
    val images = root.optJSONArray("images") ?: return
    val textures = root.optJSONArray("textures")
    val materials = root.optJSONArray("materials")
    val losslessImageIndices = HashSet<Int>()
    val normalImageIndices = HashSet<Int>()
    val alphaImageIndices = HashSet<Int>()
    val occlusionImageIndices = HashSet<Int>()

    if (textures != null && materials != null) {
      fun resolveTexImage(texIdx: Int): Int {
        val tex = textures.optJSONObject(texIdx) ?: return -1
        val ext = tex.optJSONObject("extensions")
        val webpSrc = ext?.optJSONObject("EXT_texture_webp")?.optInt("source", -1) ?: -1
        if (webpSrc >= 0) return webpSrc
        return tex.optInt("source", -1)
      }
      for (m in 0 until materials.length()) {
        val mat = materials.optJSONObject(m) ?: continue
        val pbr = mat.optJSONObject("pbrMetallicRoughness")
        val ext = mat.optJSONObject("extensions")
        mat.optJSONObject("normalTexture")?.optInt("index", -1)?.takeIf { it >= 0 }?.let {
          val imgIdx = resolveTexImage(it)
          if (imgIdx >= 0) {
            normalImageIndices.add(imgIdx)
            losslessImageIndices.add(imgIdx)
          }
        }
        ext?.optJSONObject("KHR_materials_clearcoat")?.optJSONObject("clearcoatNormalTexture")
          ?.optInt("index", -1)?.takeIf { it >= 0 }?.let {
            val imgIdx = resolveTexImage(it)
            if (imgIdx >= 0) {
              normalImageIndices.add(imgIdx)
              losslessImageIndices.add(imgIdx)
            }
          }
        pbr?.optJSONObject("metallicRoughnessTexture")?.optInt("index", -1)?.takeIf { it >= 0 }?.let {
          val imgIdx = resolveTexImage(it)
          if (imgIdx >= 0) losslessImageIndices.add(imgIdx)
        }
        mat.optJSONObject("occlusionTexture")?.optInt("index", -1)?.takeIf { it >= 0 }?.let {
          val imgIdx = resolveTexImage(it)
          if (imgIdx >= 0) {
            occlusionImageIndices.add(imgIdx)
            losslessImageIndices.add(imgIdx)
          }
        }
        mat.optJSONObject("emissiveTexture")?.optInt("index", -1)?.takeIf { it >= 0 }?.let {
          val imgIdx = resolveTexImage(it)
          if (imgIdx >= 0) losslessImageIndices.add(imgIdx)
        }
        ext?.optJSONObject("KHR_materials_anisotropy")?.optJSONObject("anisotropyTexture")
          ?.optInt("index", -1)?.takeIf { it >= 0 }?.let {
            val imgIdx = resolveTexImage(it)
            if (imgIdx >= 0) losslessImageIndices.add(imgIdx)
          }
        ext?.optJSONObject("KHR_materials_transmission")?.optJSONObject("transmissionTexture")
          ?.optInt("index", -1)?.takeIf { it >= 0 }?.let {
            val imgIdx = resolveTexImage(it)
            if (imgIdx >= 0) losslessImageIndices.add(imgIdx)
          }
        val alphaMode = mat.optString("alphaMode")
        if (alphaMode == "MASK" || alphaMode == "BLEND") {
          pbr?.optJSONObject("baseColorTexture")?.optInt("index", -1)?.takeIf { it >= 0 }?.let {
            val imgIdx = resolveTexImage(it)
            if (imgIdx >= 0) {
              alphaImageIndices.add(imgIdx)
              losslessImageIndices.add(imgIdx)
            }
          }
        }
      }
    }

    data class PackKey(val contentKey: String, val isNormal: Boolean, val forceLossless: Boolean)

    val packedByKey = HashMap<PackKey, Pair<Int, String?>>()
    val changedFromWebp = HashSet<Int>()
    val boundsOpts = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    val limit = sourceData.limit()

    var downscaledCount = 0
    var collapsedConstCount = 0
    var sanitizedCorruptCount = 0
    var dedupedCount = 0
    var renormCount = 0
    var bytesBefore = 0L
    var bytesAfter = 0L

    for (i in 0 until images.length()) {
      val img = images.optJSONObject(i) ?: continue
      if (img in alreadyPacked) continue
      val origBvIdx = img.optInt("bufferView", -1)
      if (origBvIdx !in 0 until sourceBufferViews.length()) continue

      val origBv = sourceBufferViews.getJSONObject(origBvIdx)
      val bvOff = binStart + origBv.optInt("byteOffset", 0)
      val bvLen = origBv.optInt("byteLength", 0)
      val imgName = img.optString("name").lowercase(Locale.ROOT)
      val origMime = img.optString("mimeType").ifBlank { null }
      val isNormal = i in normalImageIndices || imgName.contains("normal") || imgName.endsWith("_nrm")
      val forceLosslessByRole = i in losslessImageIndices || isNormal ||
        imgName.contains("rough") || imgName.contains("metal") || imgName.contains("mask") || imgName.contains("ao")

      if (bvLen <= 0 || bvOff < binStart || bvOff + bvLen > limit) {
        val fallbackArgb = when {
          isNormal -> 0xFF8080FF.toInt()
          i in occlusionImageIndices -> 0xFFFFFFFF.toInt()
          else -> 0xFFB8B8B8.toInt()
        }
        val fallbackBytes = encodeSolidPng(fallbackArgb, 1)
        val newBvIdx = appendBin(fallbackBytes)
        img.put("bufferView", newBvIdx)
        img.put("mimeType", "image/png")
        if (origMime.equals("image/webp", ignoreCase = true)) changedFromWebp.add(i)
        sanitizedCorruptCount++
        bytesAfter += fallbackBytes.size
        continue
      }

      val rawBytes = ByteArray(bvLen)
      sourceData.position(bvOff)
      sourceData.get(rawBytes)
      bytesBefore += rawBytes.size

      if (GlbTextureAtlas.isAtlasImage(img) || origMime.equals("image/ktx2", ignoreCase = true)) {
        val newBvIdx = appendBin(rawBytes)
        img.put("bufferView", newBvIdx)
        if (origMime != null) img.put("mimeType", origMime)
        bytesAfter += rawBytes.size
        continue
      }

      val hashKey = shortSha1(rawBytes)
      val packKey = PackKey(hashKey, isNormal, forceLosslessByRole)
      val cached = packedByKey[packKey]
      if (cached != null) {
        img.put("bufferView", cached.first)
        if (cached.second != null) img.put("mimeType", cached.second)
        if (origMime.equals("image/webp", ignoreCase = true) && !cached.second.equals("image/webp", ignoreCase = true)) {
          changedFromWebp.add(i)
        }
        dedupedCount++
        continue
      }

      boundsOpts.outWidth = 0
      boundsOpts.outHeight = 0
      BitmapFactory.decodeByteArray(rawBytes, 0, rawBytes.size, boundsOpts)
      val origW = boundsOpts.outWidth
      val origH = boundsOpts.outHeight

      val result: Pair<Int, String?> = if (origW <= 0 || origH <= 0) {
        val fallbackArgb = when {
          isNormal -> 0xFF8080FF.toInt()
          i in occlusionImageIndices -> 0xFFFFFFFF.toInt()
          else -> 0xFFB8B8B8.toInt()
        }
        val fallbackBytes = encodeSolidPng(fallbackArgb, 1)
        sanitizedCorruptCount++
        bytesAfter += fallbackBytes.size
        appendBin(fallbackBytes) to "image/png"
      } else {
        val maxDim = max(origW, origH)
        val shouldCheckConstantOrFakeAlpha =
          maxDim >= CONSTANT_COLLAPSE_MIN_DIM &&
            origMime.equals("image/png", ignoreCase = true) &&
            rawBytes.size >= 24 * 1024
        if (maxDim > maxDimension || shouldCheckConstantOrFakeAlpha) {
          var sample = 1
          if (maxDim > maxDimension) {
            while ((maxDim / (sample * 2)) >= maxDimension) sample *= 2
          }
          val decOpts = BitmapFactory.Options().apply { inSampleSize = sample }
          val decoded = BitmapFactory.decodeByteArray(rawBytes, 0, rawBytes.size, decOpts)
          if (decoded == null) {
            val fallbackArgb = when {
              isNormal -> 0xFF8080FF.toInt()
              i in occlusionImageIndices -> 0xFFFFFFFF.toInt()
              else -> 0xFFB8B8B8.toInt()
            }
            val fallbackBytes = encodeSolidPng(fallbackArgb, 1)
            sanitizedCorruptCount++
            bytesAfter += fallbackBytes.size
            appendBin(fallbackBytes) to "image/png"
          } else {
            val constantArgb = if (maxDim >= CONSTANT_COLLAPSE_MIN_DIM) detectConstantColor(decoded) else null
            if (constantArgb != null) {
              decoded.recycle()
              val tinyBytes = encodeSolidPng(constantArgb, CONSTANT_OUT_DIM)
              collapsedConstCount++
              bytesAfter += tinyBytes.size
              appendBin(tinyBytes) to "image/png"
            } else {
              val curMax = max(decoded.width, decoded.height)
              val wasDownscaled = maxDim > maxDimension
              var working = if (curMax > maxDimension) {
                val ratio = maxDimension.toFloat() / curMax.toFloat()
                Bitmap.createScaledBitmap(
                  decoded,
                  max(1, (decoded.width * ratio).roundToInt()),
                  max(1, (decoded.height * ratio).roundToInt()),
                  true,
                ).also { if (it !== decoded) decoded.recycle() }
              } else {
                decoded
              }
              if (wasDownscaled && isNormal) {
                working = renormalizeNormalMapInPlace(working)
                renormCount++
              }
              val realAlpha = (i in alphaImageIndices || !forceLosslessByRole) && hasMeaningfulAlpha(working)
              val keepLossless = forceLosslessByRole || realAlpha
              val encOut = ByteArrayOutputStream(128 * 1024)
              val fmt = if (keepLossless) Bitmap.CompressFormat.PNG else Bitmap.CompressFormat.JPEG
              working.compress(fmt, if (keepLossless) 100 else 90, encOut)
              working.recycle()
              val encodedBytes = encOut.toByteArray()
              val encodedMime = if (keepLossless) "image/png" else "image/jpeg"
              // Only replace same-resolution images when the re-encode actually saves bytes.
              if (!wasDownscaled && encodedBytes.size >= rawBytes.size) {
                bytesAfter += rawBytes.size
                appendBin(rawBytes) to origMime
              } else {
                if (wasDownscaled) downscaledCount++
                bytesAfter += encodedBytes.size
                appendBin(encodedBytes) to encodedMime
              }
            }
          }
        } else {
          bytesAfter += rawBytes.size
          appendBin(rawBytes) to origMime
        }
      }

      packedByKey[packKey] = result
      img.put("bufferView", result.first)
      if (result.second != null) img.put("mimeType", result.second)
      if (origMime.equals("image/webp", ignoreCase = true) && !result.second.equals("image/webp", ignoreCase = true)) {
        changedFromWebp.add(i)
      }
    }

    // Remove dangling EXT_texture_webp extensions for images that were re-encoded to PNG/JPEG.
    if (changedFromWebp.isNotEmpty() && textures != null) {
      var anyWebpLeft = false
      for (t in 0 until textures.length()) {
        val tex = textures.optJSONObject(t) ?: continue
        val ext = tex.optJSONObject("extensions") ?: continue
        val webp = ext.optJSONObject("EXT_texture_webp") ?: continue
        val src = webp.optInt("source", -1)
        if (src in changedFromWebp) {
          tex.put("source", src)
          ext.remove("EXT_texture_webp")
          if (ext.length() == 0) tex.remove("extensions")
        } else {
          anyWebpLeft = true
        }
      }
      if (!anyWebpLeft) {
        stripExtension(root, "extensionsUsed", "EXT_texture_webp")
        stripExtension(root, "extensionsRequired", "EXT_texture_webp")
      }
    }

    val savedKb = ((bytesBefore - bytesAfter) / 1024L).coerceAtLeast(0L)
    if (downscaledCount > 0 || collapsedConstCount > 0 || sanitizedCorruptCount > 0 || dedupedCount > 0 || savedKb >= 64L) {
      Log.i(
        "LumenSample",
        "TexOpt: downscaled=$downscaledCount renormNormals=$renormCount collapsedConst=$collapsedConstCount corruptFixed=$sanitizedCorruptCount deduped=$dedupedCount (${bytesBefore / 1024}KB -> ${bytesAfter / 1024}KB, saved ${savedKb}KB)",
      )
    }
  }

  private fun stripExtension(root: JSONObject, key: String, name: String) {
    val arr = root.optJSONArray(key) ?: return
    val kept = JSONArray()
    for (i in 0 until arr.length()) {
      val v = arr.optString(i)
      if (v != name) kept.put(v)
    }
    if (kept.length() == 0) root.remove(key) else root.put(key, kept)
  }

  private fun shortSha1(bytes: ByteArray): String =
    MessageDigest.getInstance("SHA-1")
      .digest(bytes)
      .joinToString("") { "%02x".format(it) }
      .take(18)
}
