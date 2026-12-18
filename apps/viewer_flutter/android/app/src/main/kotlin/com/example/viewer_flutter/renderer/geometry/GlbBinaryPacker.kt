package com.example.viewer_flutter.renderer.geometry

import org.json.JSONArray
import org.json.JSONObject
import java.nio.ByteBuffer
import java.nio.ByteOrder

/**
 * Reads glTF accessors and repacks deduplicated bufferViews, accessors, and
 * 4-byte aligned GLB binary/JSON chunks into a single direct [ByteBuffer].
 */
internal class GlbBinaryPacker {
  data class AccInfo(
    val offset: Int,
    val stride: Int,
    val count: Int,
    val compType: Int,
    val normalized: Boolean,
    val type: String,
  )

  private val binSegments = mutableListOf<ByteArray>()
  private var binTotalSize = 0
  private val newBufferViews = JSONArray()
  private val newAccessors = JSONArray()
  private val copiedAccessors = mutableMapOf<Int, Int>()

  fun resetAccessorCopyCache() {
    copiedAccessors.clear()
  }

  fun appendAlignedBin(bytes: ByteArray, target: Int? = null): Int {
    val pad = (4 - (binTotalSize and 3)) and 3
    if (pad > 0) {
      binSegments.add(ByteArray(pad))
      binTotalSize += pad
    }
    val offset = binTotalSize
    binSegments.add(bytes)
    binTotalSize += bytes.size
    val bv = JSONObject()
      .put("buffer", 0)
      .put("byteOffset", offset)
      .put("byteLength", bytes.size)
    if (target != null) bv.put("target", target)
    val idx = newBufferViews.length()
    newBufferViews.put(bv)
    return idx
  }

  fun copyAccessor(
    sourceData: ByteBuffer,
    accessors: JSONArray,
    bufferViews: JSONArray,
    binStart: Int,
    origAccIdx: Int,
    target: Int?,
  ): Int? {
    if (origAccIdx < 0 || origAccIdx >= accessors.length()) return null
    copiedAccessors[origAccIdx]?.let { return it }
    val info = readAccInfo(accessors, bufferViews, binStart, origAccIdx) ?: return null
    val origAcc = accessors.getJSONObject(origAccIdx)
    val elemCount = when (info.type) {
      "SCALAR" -> 1; "VEC2" -> 2; "VEC3" -> 3; "VEC4" -> 4; else -> return null
    }
    val compSize = when (info.compType) {
      5120, 5121 -> 1; 5122, 5123 -> 2; 5125, 5126 -> 4; else -> return null
    }
    val elemBytes = elemCount * compSize
    val outBytes = ByteArray(info.count * elemBytes)
    for (i in 0 until info.count) {
      sourceData.position(info.offset + i * info.stride)
      sourceData.get(outBytes, i * elemBytes, elemBytes)
    }
    val newBv = appendAlignedBin(outBytes, target)
    val cloned = JSONObject(origAcc.toString())
      .put("bufferView", newBv)
      .put("byteOffset", 0)
    val idx = newAccessors.length()
    newAccessors.put(cloned)
    copiedAccessors[origAccIdx] = idx
    return idx
  }

  fun packMeshPrimitive(
    tmpPos: FloatArray,
    tmpNorm: FloatArray?,
    tmpUv: FloatArray?,
    uniqueSrc: IntArray,
    uniqueVerts: Int,
    validIdx: IntArray,
    validIndexCount: Int,
    matIdx: Int,
    tmpColor: FloatArray? = null,
  ): JSONObject {
    val posBytes = ByteArray(uniqueVerts * 12)
    val posBuf = ByteBuffer.wrap(posBytes).order(ByteOrder.LITTLE_ENDIAN)
    val normBytes = if (tmpNorm != null) ByteArray(uniqueVerts * 12) else null
    val normBuf = normBytes?.let { ByteBuffer.wrap(it).order(ByteOrder.LITTLE_ENDIAN) }
    val uvBytes = if (tmpUv != null) ByteArray(uniqueVerts * 8) else null
    val uvBuf = uvBytes?.let { ByteBuffer.wrap(it).order(ByteOrder.LITTLE_ENDIAN) }
    val colBytes = if (tmpColor != null) ByteArray(uniqueVerts * 4) else null
    val use16Bit = uniqueVerts <= 65535
    val idxBytes = ByteArray(validIndexCount * (if (use16Bit) 2 else 4))
    val idxBuf = ByteBuffer.wrap(idxBytes).order(ByteOrder.LITTLE_ENDIAN)

    var minX = Float.POSITIVE_INFINITY
    var minY = Float.POSITIVE_INFINITY
    var minZ = Float.POSITIVE_INFINITY
    var maxX = Float.NEGATIVE_INFINITY
    var maxY = Float.NEGATIVE_INFINITY
    var maxZ = Float.NEGATIVE_INFINITY

    for (u in 0 until uniqueVerts) {
      val sv = uniqueSrc[u]
      val wx = tmpPos[sv * 3]
      val wy = tmpPos[sv * 3 + 1]
      val wz = tmpPos[sv * 3 + 2]
      posBuf.putFloat(wx); posBuf.putFloat(wy); posBuf.putFloat(wz)
      if (wx < minX) minX = wx
      if (wy < minY) minY = wy
      if (wz < minZ) minZ = wz
      if (wx > maxX) maxX = wx
      if (wy > maxY) maxY = wy
      if (wz > maxZ) maxZ = wz
      if (normBuf != null && tmpNorm != null) {
        normBuf.putFloat(tmpNorm[sv * 3])
        normBuf.putFloat(tmpNorm[sv * 3 + 1])
        normBuf.putFloat(tmpNorm[sv * 3 + 2])
      }
      if (uvBuf != null && tmpUv != null) {
        uvBuf.putFloat(tmpUv[sv * 2])
        uvBuf.putFloat(tmpUv[sv * 2 + 1])
      }
      if (colBytes != null && tmpColor != null) {
        val cBase = sv * 4
        val oBase = u * 4
        colBytes[oBase] = (tmpColor[cBase].coerceIn(0f, 1f) * 255f + 0.5f).toInt().coerceIn(0, 255).toByte()
        colBytes[oBase + 1] = (tmpColor[cBase + 1].coerceIn(0f, 1f) * 255f + 0.5f).toInt().coerceIn(0, 255).toByte()
        colBytes[oBase + 2] = (tmpColor[cBase + 2].coerceIn(0f, 1f) * 255f + 0.5f).toInt().coerceIn(0, 255).toByte()
        colBytes[oBase + 3] = (tmpColor[cBase + 3].coerceIn(0f, 1f) * 255f + 0.5f).toInt().coerceIn(0, 255).toByte()
      }
    }
    for (i in 0 until validIndexCount) {
      val outIdx = validIdx[i]
      if (use16Bit) idxBuf.putShort(outIdx.toShort()) else idxBuf.putInt(outIdx)
    }

    val primAttrs = JSONObject()
    val posBv = appendAlignedBin(posBytes, 34962)
    val posAccIdx = newAccessors.length()
    newAccessors.put(
      JSONObject()
        .put("bufferView", posBv)
        .put("componentType", 5126)
        .put("count", uniqueVerts)
        .put("type", "VEC3")
        .put("min", JSONArray().put(minX).put(minY).put(minZ))
        .put("max", JSONArray().put(maxX).put(maxY).put(maxZ)),
    )
    primAttrs.put("POSITION", posAccIdx)

    if (normBytes != null) {
      val normBv = appendAlignedBin(normBytes, 34962)
      val normAccIdx = newAccessors.length()
      newAccessors.put(
        JSONObject()
          .put("bufferView", normBv)
          .put("componentType", 5126)
          .put("count", uniqueVerts)
          .put("type", "VEC3"),
      )
      primAttrs.put("NORMAL", normAccIdx)
    }

    if (uvBytes != null) {
      val uvBv = appendAlignedBin(uvBytes, 34962)
      val uvAccIdx = newAccessors.length()
      newAccessors.put(
        JSONObject()
          .put("bufferView", uvBv)
          .put("componentType", 5126)
          .put("count", uniqueVerts)
          .put("type", "VEC2"),
      )
      primAttrs.put("TEXCOORD_0", uvAccIdx)
    }

    if (colBytes != null) {
      val colBv = appendAlignedBin(colBytes, 34962)
      val colAccIdx = newAccessors.length()
      newAccessors.put(
        JSONObject()
          .put("bufferView", colBv)
          .put("componentType", 5121)
          .put("normalized", true)
          .put("count", uniqueVerts)
          .put("type", "VEC4"),
      )
      primAttrs.put("COLOR_0", colAccIdx)
    }

    val idxBv = appendAlignedBin(idxBytes, 34963)
    val idxAccIdx = newAccessors.length()
    newAccessors.put(
      JSONObject()
        .put("bufferView", idxBv)
        .put("componentType", if (use16Bit) 5123 else 5125)
        .put("count", validIndexCount)
        .put("type", "SCALAR"),
    )

    val newPrim = JSONObject()
      .put("attributes", primAttrs)
      .put("indices", idxAccIdx)
      .put("mode", 4)
    if (matIdx >= 0) newPrim.put("material", matIdx)
    return newPrim
  }

  fun finalizeGlb(
    root: JSONObject,
    newMeshes: JSONArray,
    newNodes: JSONArray,
    newSceneNodes: JSONArray,
  ): ByteBuffer {
    val endPad = (4 - (binTotalSize and 3)) and 3
    if (endPad > 0) {
      binSegments.add(ByteArray(endPad))
      binTotalSize += endPad
    }
    root.put("bufferViews", newBufferViews)
    root.put("accessors", newAccessors)
    root.put("meshes", newMeshes)
    root.put("nodes", newNodes)
    root.put("buffers", JSONArray().put(JSONObject().put("byteLength", binTotalSize)))
    root.put("scenes", JSONArray().put(JSONObject().put("nodes", newSceneNodes)))
    root.put("scene", 0)

    val rawJson = root.toString().replace("\\/", "/").toByteArray(Charsets.UTF_8)
    val paddedJsonLen = (rawJson.size + 3) and 3.inv()
    val totalSize = 12 + 8 + paddedJsonLen + 8 + binTotalSize

    val out = ByteBuffer.allocateDirect(totalSize).order(ByteOrder.LITTLE_ENDIAN)
    out.putInt(GLB_MAGIC)
    out.putInt(2)
    out.putInt(totalSize)
    out.putInt(paddedJsonLen)
    out.putInt(CHUNK_JSON)
    out.put(rawJson)
    for (i in rawJson.size until paddedJsonLen) out.put(0x20.toByte())
    out.putInt(binTotalSize)
    out.putInt(CHUNK_BIN)
    for (seg in binSegments) out.put(seg)
    out.flip()
    return out
  }

  companion object {
    const val GLB_MAGIC = 0x46546C67
    const val CHUNK_JSON = 0x4E4F534A
    const val CHUNK_BIN = 0x004E4942

    fun readAccInfo(
      accessors: JSONArray,
      bufferViews: JSONArray,
      binStart: Int,
      idx: Int,
    ): AccInfo? {
      if (idx < 0 || idx >= accessors.length()) return null
      val acc = accessors.getJSONObject(idx)
      if (acc.has("sparse")) return null
      val bvIdx = acc.optInt("bufferView", -1)
      if (bvIdx < 0 || bvIdx >= bufferViews.length()) return null
      val bv = bufferViews.getJSONObject(bvIdx)
      if (bv.optInt("buffer", 0) != 0) return null
      val compType = acc.optInt("componentType")
      val type = acc.optString("type")
      val elemCount = when (type) {
        "SCALAR" -> 1; "VEC2" -> 2; "VEC3" -> 3; "VEC4" -> 4; else -> return null
      }
      val compSize = when (compType) {
        5120, 5121 -> 1; 5122, 5123 -> 2; 5125, 5126 -> 4; else -> return null
      }
      val packedStride = elemCount * compSize
      val stride = bv.optInt("byteStride", packedStride)
      val bvOffset = bv.optInt("byteOffset", 0)
      val accOffset = acc.optInt("byteOffset", 0)
      val count = acc.optInt("count", 0)
      if (count <= 0 || stride < packedStride) return null
      return AccInfo(
        offset = binStart + bvOffset + accOffset,
        stride = stride,
        count = count,
        compType = compType,
        normalized = acc.optBoolean("normalized", false),
        type = type,
      )
    }
  }
}
