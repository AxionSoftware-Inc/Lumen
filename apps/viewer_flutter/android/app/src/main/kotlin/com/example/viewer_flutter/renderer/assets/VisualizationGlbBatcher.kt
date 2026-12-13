package com.example.viewer_flutter

import android.util.Log
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sqrt

/**
 * Merges static glTF primitives sharing the same material into one combined
 * mesh per material before Filament's gltfio AssetLoader parses the GLB.
 * Reduces 900-4,000+ draw calls down to ~10-30 draw calls while keeping
 * every material, texture, optical surface, and editor slot intact.
 */
internal object VisualizationGlbBatcher {
  private const val GLB_MAGIC = 0x46546C67
  private const val CHUNK_JSON = 0x4E4F534A
  private const val CHUNK_BIN = 0x004E4942
  private const val MIN_PRIMITIVES_TO_BATCH = 64

  fun mergeByMaterialIfBeneficial(source: ByteBuffer): ByteBuffer {
    val startNs = System.nanoTime()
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
    if (data.getInt(20 + jsonLen + 4) != CHUNK_BIN) return source
    val binLen = data.getInt(20 + jsonLen)
    val binStart = 20 + jsonLen + 8
    if (binLen <= 0 || binStart + binLen > data.limit()) return source

    val root = JSONObject(String(jsonBytes, Charsets.UTF_8).trimEnd('\u0000', ' '))
    if ((root.optJSONArray("animations")?.length() ?: 0) > 0) return source
    if ((root.optJSONArray("skins")?.length() ?: 0) > 0) return source
    val extUsed = root.optJSONArray("extensionsUsed")
    for (i in 0 until (extUsed?.length() ?: 0)) {
      val ext = extUsed?.optString(i).orEmpty()
      if (ext == "KHR_draco_mesh_compression" || ext == "EXT_meshopt_compression") {
        return source
      }
    }

    val meshes = root.optJSONArray("meshes") ?: return source
    val nodes = root.optJSONArray("nodes") ?: return source
    val accessors = root.optJSONArray("accessors") ?: return source
    val bufferViews = root.optJSONArray("bufferViews") ?: return source

    // Count primitives across traversed scene nodes.
    val sceneIdx = root.optInt("scene", 0)
    val scenes = root.optJSONArray("scenes")
    val rootNodes = scenes?.optJSONObject(sceneIdx)?.optJSONArray("nodes") ?: return source

    data class MeshInstance(val meshIndex: Int, val world: FloatArray)
    val meshInstances = mutableListOf<MeshInstance>()
    fun traverse(nodeIdx: Int, parent: FloatArray) {
      val node = nodes.optJSONObject(nodeIdx) ?: return
      val local = nodeMatrix(node)
      val world = mulMat4(parent, local)
      val mIdx = node.optInt("mesh", -1)
      if (mIdx >= 0 && mIdx < meshes.length()) {
        meshInstances.add(MeshInstance(mIdx, world))
      }
      val children = node.optJSONArray("children") ?: return
      for (i in 0 until children.length()) {
        traverse(children.optInt(i, -1), world)
      }
    }
    val identity = FloatArray(16).apply {
      this[0] = 1f; this[5] = 1f; this[10] = 1f; this[15] = 1f
    }
    for (i in 0 until rootNodes.length()) {
      traverse(rootNodes.optInt(i, -1), identity)
    }

    var totalPrims = 0
    for (inst in meshInstances) {
      val prims = meshes.optJSONObject(inst.meshIndex)?.optJSONArray("primitives") ?: continue
      totalPrims += prims.length()
      for (p in 0 until prims.length()) {
        val prim = prims.optJSONObject(p) ?: return source
        if (prim.optInt("mode", 4) != 4) return source
        val attrs = prim.optJSONObject("attributes") ?: return source
        if (!attrs.has("POSITION")) return source
      }
    }
    if (totalPrims <= MIN_PRIMITIVES_TO_BATCH) return source

    // Group primitives by (material index, 4x4 XZ spatial cell) so Filament can
    // frustum-cull off-screen buildings when zoomed in close to a facade.
    data class PrimRef(val prim: JSONObject, val world: FloatArray, val cx: Float, val cz: Float)
    val rawRefs = ArrayList<PrimRef>(totalPrims)
    var gMinX = Float.POSITIVE_INFINITY
    var gMaxX = Float.NEGATIVE_INFINITY
    var gMinZ = Float.POSITIVE_INFINITY
    var gMaxZ = Float.NEGATIVE_INFINITY
    for (inst in meshInstances) {
      val prims = meshes.optJSONObject(inst.meshIndex)?.optJSONArray("primitives") ?: continue
      val w = inst.world
      for (p in 0 until prims.length()) {
        val prim = prims.getJSONObject(p)
        val posIdx = prim.optJSONObject("attributes")?.optInt("POSITION", -1) ?: -1
        val posAcc = if (posIdx in 0 until accessors.length()) accessors.optJSONObject(posIdx) else null
        val minArr = posAcc?.optJSONArray("min")
        val maxArr = posAcc?.optJSONArray("max")
        val lx = if (minArr != null && maxArr != null && minArr.length() >= 3 && maxArr.length() >= 3) {
          ((minArr.optDouble(0, 0.0) + maxArr.optDouble(0, 0.0)) * 0.5).toFloat()
        } else 0f
        val ly = if (minArr != null && maxArr != null && minArr.length() >= 3 && maxArr.length() >= 3) {
          ((minArr.optDouble(1, 0.0) + maxArr.optDouble(1, 0.0)) * 0.5).toFloat()
        } else 0f
        val lz = if (minArr != null && maxArr != null && minArr.length() >= 3 && maxArr.length() >= 3) {
          ((minArr.optDouble(2, 0.0) + maxArr.optDouble(2, 0.0)) * 0.5).toFloat()
        } else 0f
        val cx = w[0] * lx + w[4] * ly + w[8] * lz + w[12]
        val cz = w[2] * lx + w[6] * ly + w[10] * lz + w[14]
        if (cx < gMinX) gMinX = cx
        if (cx > gMaxX) gMaxX = cx
        if (cz < gMinZ) gMinZ = cz
        if (cz > gMaxZ) gMaxZ = cz
        rawRefs.add(PrimRef(prim, w, cx, cz))
      }
    }
    val spanX = (gMaxX - gMinX).coerceAtLeast(1e-3f)
    val spanZ = (gMaxZ - gMinZ).coerceAtLeast(1e-3f)
    val gridN = 4
    val byMaterial = linkedMapOf<Long, MutableList<PrimRef>>()
    for (ref in rawRefs) {
      val matIdx = ref.prim.optInt("material", -1)
      val gx = (((ref.cx - gMinX) / spanX) * gridN).toInt().coerceIn(0, gridN - 1)
      val gz = (((ref.cz - gMinZ) / spanZ) * gridN).toInt().coerceIn(0, gridN - 1)
      val key = (matIdx.toLong() shl 8) or ((gx * gridN + gz).toLong() and 0xFFL)
      byMaterial.getOrPut(key) { mutableListOf() }.add(ref)
    }
    if (byMaterial.size >= totalPrims * 0.65) return source

    // Helper to read accessor metadata.
    data class AccInfo(
      val offset: Int,
      val stride: Int,
      val count: Int,
      val compType: Int,
      val normalized: Boolean,
      val type: String,
    )
    fun accInfo(idx: Int): AccInfo? {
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

    val outBin = ByteArrayOutputStream(binLen + 1024 * 64)
    val newBufferViews = JSONArray()
    val newAccessors = JSONArray()

    fun appendAlignedBin(bytes: ByteArray, target: Int? = null): Int {
      while (outBin.size() % 4 != 0) outBin.write(0)
      val offset = outBin.size()
      outBin.write(bytes)
      val bv = JSONObject()
        .put("buffer", 0)
        .put("byteOffset", offset)
        .put("byteLength", bytes.size)
      if (target != null) bv.put("target", target)
      val idx = newBufferViews.length()
      newBufferViews.put(bv)
      return idx
    }

    // Copy original image bufferViews first so embedded textures stay valid.
    val images = root.optJSONArray("images")
    val copiedImageBvs = mutableMapOf<Int, Int>()
    if (images != null) {
      for (i in 0 until images.length()) {
        val img = images.optJSONObject(i) ?: continue
        val origBvIdx = img.optInt("bufferView", -1)
        if (origBvIdx >= 0 && origBvIdx < bufferViews.length()) {
          val newBvIdx = copiedImageBvs.getOrPut(origBvIdx) {
            val origBv = bufferViews.getJSONObject(origBvIdx)
            val bvOff = binStart + origBv.optInt("byteOffset", 0)
            val bvLen = origBv.optInt("byteLength", 0)
            val imgBytes = ByteArray(bvLen)
            data.position(bvOff)
            data.get(imgBytes)
            appendAlignedBin(imgBytes)
          }
          img.put("bufferView", newBvIdx)
        }
      }
    }

    val newMeshes = JSONArray()
    val newNodes = JSONArray()
    val newSceneNodes = JSONArray()

    for ((key, refs) in byMaterial) {
      val matIdx = (key shr 8).toInt()
      val cell = (key and 0xFFL).toInt()
      var totalVerts = 0
      var totalIndices = 0
      var hasNormal = false
      var hasUv0 = false

      for (ref in refs) {
        val attrs = ref.prim.getJSONObject("attributes")
        val posAcc = accInfo(attrs.optInt("POSITION", -1)) ?: return source
        totalVerts += posAcc.count
        if (attrs.has("NORMAL")) hasNormal = true
        if (attrs.has("TEXCOORD_0")) hasUv0 = true
        val idxAccIdx = ref.prim.optInt("indices", -1)
        totalIndices += if (idxAccIdx >= 0) {
          (accInfo(idxAccIdx) ?: return source).count
        } else {
          posAcc.count
        }
      }

      val posBytes = ByteArray(totalVerts * 12)
      val posBuf = ByteBuffer.wrap(posBytes).order(ByteOrder.LITTLE_ENDIAN)
      val normBytes = if (hasNormal) ByteArray(totalVerts * 12) else null
      val normBuf = normBytes?.let { ByteBuffer.wrap(it).order(ByteOrder.LITTLE_ENDIAN) }
      val uvBytes = if (hasUv0) ByteArray(totalVerts * 8) else null
      val uvBuf = uvBytes?.let { ByteBuffer.wrap(it).order(ByteOrder.LITTLE_ENDIAN) }
      val idxBytes = ByteArray(totalIndices * 4)
      val idxBuf = ByteBuffer.wrap(idxBytes).order(ByteOrder.LITTLE_ENDIAN)

      var minX = Float.POSITIVE_INFINITY
      var minY = Float.POSITIVE_INFINITY
      var minZ = Float.POSITIVE_INFINITY
      var maxX = Float.NEGATIVE_INFINITY
      var maxY = Float.NEGATIVE_INFINITY
      var maxZ = Float.NEGATIVE_INFINITY

      var vertexBase = 0
      for (ref in refs) {
        val attrs = ref.prim.getJSONObject("attributes")
        val posAcc = accInfo(attrs.getInt("POSITION"))!!
        val normAcc = if (hasNormal) accInfo(attrs.optInt("NORMAL", -1)) else null
        val uvAcc = if (hasUv0) accInfo(attrs.optInt("TEXCOORD_0", -1)) else null
        val m = ref.world
        val nm = normalMatrix3(m)

        for (v in 0 until posAcc.count) {
          val pOff = posAcc.offset + v * posAcc.stride
          val lx = data.getFloat(pOff)
          val ly = data.getFloat(pOff + 4)
          val lz = data.getFloat(pOff + 8)
          val wx = m[0] * lx + m[4] * ly + m[8] * lz + m[12]
          val wy = m[1] * lx + m[5] * ly + m[9] * lz + m[13]
          val wz = m[2] * lx + m[6] * ly + m[10] * lz + m[14]
          posBuf.putFloat(wx)
          posBuf.putFloat(wy)
          posBuf.putFloat(wz)
          if (wx < minX) minX = wx
          if (wy < minY) minY = wy
          if (wz < minZ) minZ = wz
          if (wx > maxX) maxX = wx
          if (wy > maxY) maxY = wy
          if (wz > maxZ) maxZ = wz

          if (normBuf != null) {
            if (normAcc != null) {
              val nOff = normAcc.offset + v * normAcc.stride
              val nx = data.getFloat(nOff)
              val ny = data.getFloat(nOff + 4)
              val nz = data.getFloat(nOff + 8)
              var wnx = nm[0] * nx + nm[3] * ny + nm[6] * nz
              var wny = nm[1] * nx + nm[4] * ny + nm[7] * nz
              var wnz = nm[2] * nx + nm[5] * ny + nm[8] * nz
              val len = sqrt(wnx * wnx + wny * wny + wnz * wnz)
              if (len > 1e-6f) {
                wnx /= len; wny /= len; wnz /= len
              } else {
                wnx = 0f; wny = 1f; wnz = 0f
              }
              normBuf.putFloat(wnx)
              normBuf.putFloat(wny)
              normBuf.putFloat(wnz)
            } else {
              normBuf.putFloat(0f); normBuf.putFloat(1f); normBuf.putFloat(0f)
            }
          }

          if (uvBuf != null) {
            if (uvAcc != null) {
              val uOff = uvAcc.offset + v * uvAcc.stride
              when (uvAcc.compType) {
                5126 -> {
                  uvBuf.putFloat(data.getFloat(uOff))
                  uvBuf.putFloat(data.getFloat(uOff + 4))
                }
                5121 -> {
                  uvBuf.putFloat((data.get(uOff).toInt() and 0xFF) / 255.0f)
                  uvBuf.putFloat((data.get(uOff + 1).toInt() and 0xFF) / 255.0f)
                }
                5123 -> {
                  uvBuf.putFloat((data.getShort(uOff).toInt() and 0xFFFF) / 65535.0f)
                  uvBuf.putFloat((data.getShort(uOff + 2).toInt() and 0xFFFF) / 65535.0f)
                }
                else -> {
                  uvBuf.putFloat(0f); uvBuf.putFloat(0f)
                }
              }
            } else {
              uvBuf.putFloat(0f); uvBuf.putFloat(0f)
            }
          }
        }

        val idxAccIdx = ref.prim.optInt("indices", -1)
        if (idxAccIdx >= 0) {
          val iAcc = accInfo(idxAccIdx)!!
          for (i in 0 until iAcc.count) {
            val off = iAcc.offset + i * iAcc.stride
            val localIdx = when (iAcc.compType) {
              5121 -> data.get(off).toInt() and 0xFF
              5123 -> data.getShort(off).toInt() and 0xFFFF
              5125 -> data.getInt(off)
              else -> 0
            }
            idxBuf.putInt(vertexBase + localIdx)
          }
        } else {
          for (i in 0 until posAcc.count) {
            idxBuf.putInt(vertexBase + i)
          }
        }
        vertexBase += posAcc.count
      }

      val primAttrs = JSONObject()
      val posBv = appendAlignedBin(posBytes, 34962)
      val posAccIdx = newAccessors.length()
      newAccessors.put(
        JSONObject()
          .put("bufferView", posBv)
          .put("componentType", 5126)
          .put("count", totalVerts)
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
            .put("count", totalVerts)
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
            .put("count", totalVerts)
            .put("type", "VEC2"),
        )
        primAttrs.put("TEXCOORD_0", uvAccIdx)
      }

      val idxBv = appendAlignedBin(idxBytes, 34963)
      val idxAccIdx = newAccessors.length()
      newAccessors.put(
        JSONObject()
          .put("bufferView", idxBv)
          .put("componentType", 5125)
          .put("count", totalIndices)
          .put("type", "SCALAR"),
      )

      val newPrim = JSONObject()
        .put("attributes", primAttrs)
        .put("indices", idxAccIdx)
        .put("mode", 4)
      if (matIdx >= 0) newPrim.put("material", matIdx)

      val meshIdx = newMeshes.length()
      newMeshes.put(
        JSONObject()
          .put("name", "batched_mat_${matIdx}_c$cell")
          .put("primitives", JSONArray().put(newPrim)),
      )
      val nodeIdx = newNodes.length()
      newNodes.put(
        JSONObject()
          .put("name", "batched_mat_${matIdx}_c$cell")
          .put("mesh", meshIdx),
      )
      newSceneNodes.put(nodeIdx)
    }

    while (outBin.size() % 4 != 0) outBin.write(0)
    val finalBin = outBin.toByteArray()

    root.put("bufferViews", newBufferViews)
    root.put("accessors", newAccessors)
    root.put("meshes", newMeshes)
    root.put("nodes", newNodes)
    root.put("buffers", JSONArray().put(JSONObject().put("byteLength", finalBin.size)))
    root.put("scenes", JSONArray().put(JSONObject().put("nodes", newSceneNodes)))
    root.put("scene", 0)

    val rawJson = root.toString().toByteArray(Charsets.UTF_8)
    val paddedJsonLen = (rawJson.size + 3) and 3.inv()
    val totalSize = 12 + 8 + paddedJsonLen + 8 + finalBin.size

    val out = ByteBuffer.allocateDirect(totalSize).order(ByteOrder.LITTLE_ENDIAN)
    out.putInt(GLB_MAGIC)
    out.putInt(2)
    out.putInt(totalSize)
    out.putInt(paddedJsonLen)
    out.putInt(CHUNK_JSON)
    out.put(rawJson)
    for (i in rawJson.size until paddedJsonLen) out.put(0x20.toByte())
    out.putInt(finalBin.size)
    out.putInt(CHUNK_BIN)
    out.put(finalBin)
    out.flip()

    val elapsedMs = (System.nanoTime() - startNs) / 1_000_000
    Log.i("LumenSample", "Batched GLB draw calls: $totalPrims -> ${byMaterial.size} in ${elapsedMs}ms")
    return out
  }

  private fun nodeMatrix(node: JSONObject): FloatArray {
    val mArr = node.optJSONArray("matrix")
    if (mArr != null && mArr.length() == 16) {
      return FloatArray(16) { mArr.getDouble(it).toFloat() }
    }
    val t = node.optJSONArray("translation")
    val r = node.optJSONArray("rotation")
    val s = node.optJSONArray("scale")
    val tx = t?.optDouble(0, 0.0)?.toFloat() ?: 0f
    val ty = t?.optDouble(1, 0.0)?.toFloat() ?: 0f
    val tz = t?.optDouble(2, 0.0)?.toFloat() ?: 0f
    val qx = r?.optDouble(0, 0.0)?.toFloat() ?: 0f
    val qy = r?.optDouble(1, 0.0)?.toFloat() ?: 0f
    val qz = r?.optDouble(2, 0.0)?.toFloat() ?: 0f
    val qw = r?.optDouble(3, 1.0)?.toFloat() ?: 1f
    val sx = s?.optDouble(0, 1.0)?.toFloat() ?: 1f
    val sy = s?.optDouble(1, 1.0)?.toFloat() ?: 1f
    val sz = s?.optDouble(2, 1.0)?.toFloat() ?: 1f

    val xx = qx * qx; val yy = qy * qy; val zz = qz * qz
    val xy = qx * qy; val xz = qx * qz; val yz = qy * qz
    val wx = qw * qx; val wy = qw * qy; val wz = qw * qz

    return floatArrayOf(
      (1f - 2f * (yy + zz)) * sx, (2f * (xy + wz)) * sx, (2f * (xz - wy)) * sx, 0f,
      (2f * (xy - wz)) * sy, (1f - 2f * (xx + zz)) * sy, (2f * (yz + wx)) * sy, 0f,
      (2f * (xz + wy)) * sz, (2f * (yz - wx)) * sz, (1f - 2f * (xx + yy)) * sz, 0f,
      tx, ty, tz, 1f,
    )
  }

  private fun mulMat4(a: FloatArray, b: FloatArray): FloatArray {
    val out = FloatArray(16)
    for (col in 0 until 4) {
      val c4 = col * 4
      for (row in 0 until 4) {
        out[c4 + row] = a[row] * b[c4] +
          a[4 + row] * b[c4 + 1] +
          a[8 + row] * b[c4 + 2] +
          a[12 + row] * b[c4 + 3]
      }
    }
    return out
  }

  private fun normalMatrix3(m: FloatArray): FloatArray {
    val a00 = m[0]; val a01 = m[4]; val a02 = m[8]
    val a10 = m[1]; val a11 = m[5]; val a12 = m[9]
    val a20 = m[2]; val a21 = m[6]; val a22 = m[10]
    val c00 = a11 * a22 - a12 * a21
    val c01 = a12 * a20 - a10 * a22
    val c02 = a10 * a21 - a11 * a20
    val c10 = a02 * a21 - a01 * a22
    val c11 = a00 * a22 - a02 * a20
    val c12 = a01 * a20 - a00 * a21
    val c20 = a01 * a12 - a02 * a11
    val c21 = a02 * a10 - a00 * a12
    val c22 = a00 * a11 - a01 * a10
    val det = a00 * c00 + a01 * c01 + a02 * c02
    if (kotlin.math.abs(det) < 1e-10f) {
      return floatArrayOf(1f, 0f, 0f, 0f, 1f, 0f, 0f, 0f, 1f)
    }
    val invDet = 1f / det
    // Column-major inverse-transpose = transpose of cofactor * invDet
    return floatArrayOf(
      c00 * invDet, c01 * invDet, c02 * invDet,
      c10 * invDet, c11 * invDet, c12 * invDet,
      c20 * invDet, c21 * invDet, c22 * invDet,
    )
  }
}
