package com.example.viewer_flutter.renderer.materials

import android.util.Log
import org.json.JSONArray
import org.json.JSONObject
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.Locale

/**
 * Replaces expensive GLTF `KHR_materials_transmission` (which forces Filament into
 * a full-screen HDR buffer copy + mipmap generation every frame) with fast alpha-blended
 * Fresnel glass for transparent materials and opaque shading for foliage/organic meshes.
 * Preserves the GLB binary chunk byte-for-byte so node names, UVs, and textures stay intact.
 */
internal object VisualizationTransmissionSanitizer {
  private const val GLB_MAGIC = 0x46546C67
  private const val CHUNK_JSON = 0x4E4F534A
  private const val CHUNK_BIN = 0x004E4942
  private val organicKeywords = listOf(
    "leaf", "ivy", "fern", "grass", "plant", "flower", "dried",
    "foliage", "tree", "bush", "bark", "wood", "cloth", "fabric", "paper",
  )

  fun sanitize(source: ByteBuffer): ByteBuffer {
    val data = source.asReadOnlyBuffer().order(ByteOrder.LITTLE_ENDIAN)
    data.rewind()
    if (data.remaining() < 28) return source
    if (data.getInt(0) != GLB_MAGIC || data.getInt(4) != 2) return source
    val jsonLen = data.getInt(12)
    if (jsonLen <= 0 || 20 + jsonLen + 8 > data.limit() || data.getInt(16) != CHUNK_JSON) {
      return source
    }
    val jsonBytes = ByteArray(jsonLen)
    data.position(20)
    data.get(jsonBytes)
    val jsonStr = String(jsonBytes, Charsets.UTF_8).trimEnd('\u0000', ' ')
    if (!jsonStr.contains("KHR_materials_transmission")) return source
    if (data.getInt(20 + jsonLen + 4) != CHUNK_BIN) return source
    val binLen = data.getInt(20 + jsonLen)
    val binStart = 20 + jsonLen + 8
    if (binLen <= 0 || binStart + binLen > data.limit()) return source

    val root = JSONObject(jsonStr)
    val converted = sanitizeJson(root)
    if (converted == 0) return source

    val rawJson = root.toString().replace("\\/", "/").toByteArray(Charsets.UTF_8)
    val paddedJsonLen = (rawJson.size + 3) and 3.inv()
    val paddedBinLen = (binLen + 3) and 3.inv()
    val totalSize = 12 + 8 + paddedJsonLen + 8 + paddedBinLen

    val out = ByteBuffer.allocateDirect(totalSize).order(ByteOrder.LITTLE_ENDIAN)
    out.putInt(GLB_MAGIC)
    out.putInt(2)
    out.putInt(totalSize)
    out.putInt(paddedJsonLen)
    out.putInt(CHUNK_JSON)
    out.put(rawJson)
    for (i in rawJson.size until paddedJsonLen) out.put(0x20.toByte())
    out.putInt(paddedBinLen)
    out.putInt(CHUNK_BIN)
    val binSlice = data.duplicate()
    binSlice.position(binStart)
    binSlice.limit(binStart + binLen)
    out.put(binSlice)
    for (i in binLen until paddedBinLen) out.put(0.toByte())
    out.flip()

    Log.i("LumenSample", "Converted $converted transmissive materials for fast mobile PBR")
    return out
  }

  fun sanitizeJson(root: JSONObject): Int {
    val materials = root.optJSONArray("materials") ?: return 0
    var converted = 0
    for (i in 0 until materials.length()) {
      val mat = materials.optJSONObject(i) ?: continue
      val lower = mat.optString("name").lowercase(Locale.ROOT)
      val isOrganic = organicKeywords.any { lower.contains(it) }
      if (isOrganic && mat.optString("alphaMode", "OPAQUE") == "BLEND" &&
        (lower.contains("fern") || lower.contains("grass") || lower.contains("flower") ||
          lower.contains("dried") || lower.contains("leaf") || lower.contains("ivy") ||
          lower.contains("adora") || lower.contains("ado"))
      ) {
        mat.put("alphaMode", "MASK")
        mat.put("alphaCutoff", 0.42)
      }
      val ext = mat.optJSONObject("extensions") ?: continue
      val transExt = ext.optJSONObject("KHR_materials_transmission") ?: continue
      val transmission = transExt.optDouble("transmissionFactor", 1.0).toFloat().coerceIn(0f, 1f)
      ext.remove("KHR_materials_transmission")
      ext.remove("KHR_materials_volume")
      ext.remove("KHR_materials_ior")
      if (ext.length() == 0) mat.remove("extensions")

      if (!isOrganic && transmission > 0.05f) {
        val alphaMode = mat.optString("alphaMode", "OPAQUE")
        if (alphaMode == "OPAQUE") {
          mat.put("alphaMode", "BLEND")
          val pbr = mat.optJSONObject("pbrMetallicRoughness") ?: JSONObject().also {
            mat.put("pbrMetallicRoughness", it)
          }
          val baseColor = pbr.optJSONArray("baseColorFactor") ?: JSONArray().apply {
            put(1.0); put(1.0); put(1.0); put(1.0)
          }
          val curAlpha = baseColor.optDouble(3, 1.0).toFloat()
          val nextAlpha = (curAlpha * (1f - transmission * 0.74f)).coerceIn(0.18f, 0.62f)
          baseColor.put(3, nextAlpha.toDouble())
          pbr.put("baseColorFactor", baseColor)
        }
      }
      converted++
    }
    if (converted > 0) {
      stripExtensionName(root, "extensionsUsed", "KHR_materials_transmission")
      stripExtensionName(root, "extensionsUsed", "KHR_materials_volume")
      stripExtensionName(root, "extensionsUsed", "KHR_materials_ior")
      stripExtensionName(root, "extensionsRequired", "KHR_materials_transmission")
      stripExtensionName(root, "extensionsRequired", "KHR_materials_volume")
      stripExtensionName(root, "extensionsRequired", "KHR_materials_ior")
    }
    return converted
  }

  private fun stripExtensionName(root: JSONObject, key: String, name: String) {
    val arr = root.optJSONArray(key) ?: return
    val kept = JSONArray()
    for (i in 0 until arr.length()) {
      val value = arr.optString(i)
      if (value != name) kept.put(value)
    }
    if (kept.length() == 0) root.remove(key) else root.put(key, kept)
  }
}
