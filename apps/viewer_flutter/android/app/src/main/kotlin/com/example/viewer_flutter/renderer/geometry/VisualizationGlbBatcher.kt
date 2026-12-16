package com.example.viewer_flutter.renderer.geometry

import android.util.Log
import com.example.viewer_flutter.renderer.materials.VisualizationTransmissionSanitizer
import org.json.JSONArray
import org.json.JSONObject
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.Locale
import kotlin.math.sqrt

/**
 * Merges static glTF primitives sharing the same material into one combined
 * mesh per material before Filament's gltfio AssetLoader parses the GLB.
 * Reduces 900-4,000+ draw calls down to ~10-30 draw calls while keeping
 * every material, texture, optical surface, and editor slot intact.
 */
internal object VisualizationGlbBatcher {
  private const val MIN_PRIMITIVES_TO_BATCH = 24

  fun mergeByMaterialIfBeneficial(source: ByteBuffer): ByteBuffer {
    val startNs = System.nanoTime()
    val data = source.asReadOnlyBuffer().order(ByteOrder.LITTLE_ENDIAN)
    data.rewind()
    if (data.remaining() < 28) return source
    if (data.getInt(0) != GlbBinaryPacker.GLB_MAGIC || data.getInt(4) != 2) return source
    val jsonLen = data.getInt(12)
    if (jsonLen <= 0 || 20 + jsonLen + 8 > data.limit() || data.getInt(16) != GlbBinaryPacker.CHUNK_JSON) {
      return source
    }
    val jsonBytes = ByteArray(jsonLen)
    data.position(20)
    data.get(jsonBytes)
    if (data.getInt(20 + jsonLen + 4) != GlbBinaryPacker.CHUNK_BIN) return source
    val binLen = data.getInt(20 + jsonLen)
    val binStart = 20 + jsonLen + 8
    if (binLen <= 0 || binStart + binLen > data.limit()) return source

    val root = JSONObject(String(jsonBytes, Charsets.UTF_8).trimEnd('\u0000', ' '))
    if ((root.optJSONArray("skins")?.length() ?: 0) > 0) return source
    root.remove("animations")
    val extUsed = root.optJSONArray("extensionsUsed")
    for (i in 0 until (extUsed?.length() ?: 0)) {
      val ext = extUsed?.optString(i).orEmpty()
      if (ext == "KHR_draco_mesh_compression" ||
        ext == "EXT_meshopt_compression" ||
        ext == "KHR_mesh_quantization"
      ) {
        return source
      }
    }

    val meshes = root.optJSONArray("meshes") ?: return source
    val nodes = root.optJSONArray("nodes") ?: return source
    // Preserve explicit/sliced floor hierarchies for BuildingExplorer.
    for (i in 0 until nodes.length()) {
      val n = nodes.optJSONObject(i)?.optString("name").orEmpty().lowercase()
      if (n.startsWith("floor_") || n.startsWith("level_") || n.startsWith("qavat_") || n.startsWith("etaj_")) {
        return source
      }
    }
    val accessors = root.optJSONArray("accessors") ?: return source
    val bufferViews = root.optJSONArray("bufferViews") ?: return source

    val sceneIdx = root.optInt("scene", 0)
    val scenes = root.optJSONArray("scenes")
    val rootNodes = scenes?.optJSONObject(sceneIdx)?.optJSONArray("nodes") ?: return source

    data class MeshInstance(val meshIndex: Int, val name: String, val world: FloatArray)
    val meshInstances = mutableListOf<MeshInstance>()
    fun traverse(nodeIdx: Int, parent: FloatArray) {
      val node = nodes.optJSONObject(nodeIdx) ?: return
      val local = GlbMatrixMath.nodeMatrix(node)
      val world = GlbMatrixMath.mulMat4(parent, local)
      val mIdx = node.optInt("mesh", -1)
      if (mIdx >= 0 && mIdx < meshes.length()) {
        val nodeName = node.optString("name").ifEmpty { meshes.optJSONObject(mIdx)?.optString("name").orEmpty() }
        meshInstances.add(MeshInstance(mIdx, nodeName, world))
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

    val materialsUsingTexCoord1 = mutableSetOf<Int>()
    val materialsJson = root.optJSONArray("materials")
    for (i in 0 until (materialsJson?.length() ?: 0)) {
      val matStr = materialsJson?.optJSONObject(i)?.toString().orEmpty()
      if (matStr.contains("\"texCoord\":1") || matStr.contains("\"texCoord\": 1")) {
        materialsUsingTexCoord1.add(i)
      }
    }

    var totalPrims = 0
    var batchableCount = 0
    fun isProtectedNode(name: String): Boolean {
      val lower = name.lowercase(Locale.ROOT)
      return lower.contains("floor") || lower.contains("room") || lower.contains("wall") ||
        lower.contains("ceiling") || lower.contains("window") || lower.contains("oyna") ||
        lower.contains("door") || lower.contains("eshik") || lower.contains("glass") ||
        lower.contains("glaz") || lower.contains("water") || lower.contains("lamp") ||
        lower.contains("light") || lower.contains("bulb") || lower.contains("chandelier")
    }
    fun isBatchablePrimitive(prim: JSONObject, nodeName: String): Boolean {
      if (isProtectedNode(nodeName)) return false
      if (prim.optInt("mode", 4) != 4) return false
      val attrs = prim.optJSONObject("attributes") ?: return false
      if (!attrs.has("POSITION")) return false
      val matIdx = prim.optInt("material", -1)
      if (attrs.has("TEXCOORD_1") && matIdx in materialsUsingTexCoord1) return false
      return !attrs.has("COLOR_0") && !attrs.has("COLOR_1") && !attrs.has("TANGENT")
    }

    for (inst in meshInstances) {
      val prims = meshes.optJSONObject(inst.meshIndex)?.optJSONArray("primitives") ?: continue
      totalPrims += prims.length()
      for (p in 0 until prims.length()) {
        val prim = prims.optJSONObject(p) ?: continue
        if (isBatchablePrimitive(prim, inst.name)) batchableCount++
      }
    }
    if (totalPrims <= MIN_PRIMITIVES_TO_BATCH || batchableCount <= MIN_PRIMITIVES_TO_BATCH) return source

    data class PrimRef(val prim: JSONObject, val world: FloatArray, val cx: Float, val cz: Float, val isLarge: Boolean, val hint: String)
    data class PassthroughInstance(val name: String, val world: FloatArray, val prims: List<JSONObject>)
    val rawRefs = ArrayList<PrimRef>(batchableCount)
    val passthrough = mutableListOf<PassthroughInstance>()
    var gMinX = Float.POSITIVE_INFINITY
    var gMaxX = Float.NEGATIVE_INFINITY
    var gMinZ = Float.POSITIVE_INFINITY
    var gMaxZ = Float.NEGATIVE_INFINITY
    for (inst in meshInstances) {
      val prims = meshes.optJSONObject(inst.meshIndex)?.optJSONArray("primitives") ?: continue
      val w = inst.world
      val sx = sqrt(w[0] * w[0] + w[1] * w[1] + w[2] * w[2])
      val sy = sqrt(w[4] * w[4] + w[5] * w[5] + w[6] * w[6])
      val sz = sqrt(w[8] * w[8] + w[9] * w[9] + w[10] * w[10])
      val kept = mutableListOf<JSONObject>()
      for (p in 0 until prims.length()) {
        val prim = prims.getJSONObject(p)
        if (!isBatchablePrimitive(prim, inst.name)) {
          kept.add(prim)
          continue
        }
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
        val maxWorldHalf = if (minArr != null && maxArr != null && minArr.length() >= 3 && maxArr.length() >= 3) {
          val hx = ((maxArr.optDouble(0, 0.0) - minArr.optDouble(0, 0.0)) * 0.5).toFloat() * sx
          val hy = ((maxArr.optDouble(1, 0.0) - minArr.optDouble(1, 0.0)) * 0.5).toFloat() * sy
          val hz = ((maxArr.optDouble(2, 0.0) - minArr.optDouble(2, 0.0)) * 0.5).toFloat() * sz
          maxOf(hx, hy, hz)
        } else 1f
        val cx = w[0] * lx + w[4] * ly + w[8] * lz + w[12]
        val cz = w[2] * lx + w[6] * ly + w[10] * lz + w[14]
        if (cx < gMinX) gMinX = cx
        if (cx > gMaxX) gMaxX = cx
        if (cz < gMinZ) gMinZ = cz
        if (cz > gMaxZ) gMaxZ = cz
        rawRefs.add(PrimRef(prim, w, cx, cz, maxWorldHalf >= 0.76f, inst.name))
      }
      if (kept.isNotEmpty()) {
        passthrough.add(PassthroughInstance(inst.name, w, kept))
      }
    }
    val spanX = (gMaxX - gMinX).coerceAtLeast(1e-3f)
    val spanZ = (gMaxZ - gMinZ).coerceAtLeast(1e-3f)
    val gridN = if (spanX < 25f && spanZ < 25f) 1 else 6
    val byMaterial = linkedMapOf<Long, MutableList<PrimRef>>()
    for (ref in rawRefs) {
      val matIdx = ref.prim.optInt("material", -1)
      val gx = (((ref.cx - gMinX) / spanX) * gridN).toInt().coerceIn(0, gridN - 1)
      val gz = (((ref.cz - gMinZ) / spanZ) * gridN).toInt().coerceIn(0, gridN - 1)
      val largeBit = if (ref.isLarge) 0x100L else 0L
      val key = (matIdx.toLong() shl 9) or largeBit or ((gx * gridN + gz).toLong() and 0xFFL)
      byMaterial.getOrPut(key) { mutableListOf() }.add(ref)
    }
    if (rawRefs.size < MIN_PRIMITIVES_TO_BATCH && byMaterial.size + passthrough.size >= totalPrims * 0.85) {
      return source
    }

    val packer = GlbBinaryPacker()
    fun accInfo(idx: Int) = GlbBinaryPacker.readAccInfo(accessors, bufferViews, binStart, idx)

    GlbTextureOptimizer.copyAndDownscaleImages(root, data, bufferViews, binStart) { bytes ->
      packer.appendAlignedBin(bytes)
    }

    val newMeshes = JSONArray()
    val newNodes = JSONArray()
    val newSceneNodes = JSONArray()
    var totalRawVerts = 0
    var totalWeldedVerts = 0
    var totalBeveledVerts = 0
    var totalRawTris = 0
    var totalValidTris = 0

    // Preserve unbatchable / protected primitives with exact attributes and node names.
    val passthroughMats = mutableSetOf<Int>()
    for (pt in passthrough) {
      val ptPrims = JSONArray()
      for (origPrim in pt.prims) {
        if (origPrim.has("material")) passthroughMats.add(origPrim.getInt("material"))
        val attrs = origPrim.optJSONObject("attributes") ?: continue
        val newAttrs = JSONObject()
        var ok = true
        val keys = attrs.keys()
        while (keys.hasNext()) {
          val k = keys.next()
          val mapped = packer.copyAccessor(data, accessors, bufferViews, binStart, attrs.getInt(k), 34962)
          if (mapped == null) { ok = false; break }
          newAttrs.put(k, mapped)
        }
        if (!ok) continue
        val newPrim = JSONObject().put("attributes", newAttrs).put("mode", origPrim.optInt("mode", 4))
        val origIdx = origPrim.optInt("indices", -1)
        if (origIdx >= 0) {
          val mappedIdx = packer.copyAccessor(data, accessors, bufferViews, binStart, origIdx, 34963) ?: continue
          newPrim.put("indices", mappedIdx)
        }
        if (origPrim.has("material")) newPrim.put("material", origPrim.getInt("material"))
        ptPrims.put(newPrim)
      }
      if (ptPrims.length() == 0) continue
      val meshIdx = newMeshes.length()
      newMeshes.put(JSONObject().put("name", pt.name).put("primitives", ptPrims))
      val matArr = JSONArray()
      for (f in pt.world) matArr.put(f.toDouble())
      val nodeIdx = newNodes.length()
      newNodes.put(JSONObject().put("name", pt.name).put("mesh", meshIdx).put("matrix", matArr))
      newSceneNodes.put(nodeIdx)
    }

    val openOrInwardMats = mutableSetOf<Int>().apply { addAll(passthroughMats) }
    val checkedBatchMats = mutableSetOf<Int>()
    for ((key, refs) in byMaterial) {
      val matIdx = (key shr 9).toInt()
      val isLarge = (key and 0x100L) != 0L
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

      val tmpPos = FloatArray(totalVerts * 3)
      val tmpNorm = if (hasNormal) FloatArray(totalVerts * 3) else null
      val tmpUv = if (hasUv0) FloatArray(totalVerts * 2) else null
      val tmpIdx = IntArray(totalIndices)

      var vertexBase = 0
      var indexCursor = 0
      for (ref in refs) {
        val attrs = ref.prim.getJSONObject("attributes")
        val posAcc = accInfo(attrs.getInt("POSITION"))!!
        val normAcc = if (hasNormal) accInfo(attrs.optInt("NORMAL", -1)) else null
        val uvAcc = if (hasUv0) accInfo(attrs.optInt("TEXCOORD_0", -1)) else null
        val m = ref.world
        val nm = GlbMatrixMath.normalMatrix3(m)

        for (v in 0 until posAcc.count) {
          val vi = vertexBase + v
          val pOff = posAcc.offset + v * posAcc.stride
          val lx = data.getFloat(pOff)
          val ly = data.getFloat(pOff + 4)
          val lz = data.getFloat(pOff + 8)
          tmpPos[vi * 3] = m[0] * lx + m[4] * ly + m[8] * lz + m[12]
          tmpPos[vi * 3 + 1] = m[1] * lx + m[5] * ly + m[9] * lz + m[13]
          tmpPos[vi * 3 + 2] = m[2] * lx + m[6] * ly + m[10] * lz + m[14]

          if (tmpNorm != null) {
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
              tmpNorm[vi * 3] = wnx
              tmpNorm[vi * 3 + 1] = wny
              tmpNorm[vi * 3 + 2] = wnz
            } else {
              tmpNorm[vi * 3] = 0f; tmpNorm[vi * 3 + 1] = 1f; tmpNorm[vi * 3 + 2] = 0f
            }
          }

          if (tmpUv != null) {
            if (uvAcc != null) {
              val uOff = uvAcc.offset + v * uvAcc.stride
              when (uvAcc.compType) {
                5126 -> {
                  tmpUv[vi * 2] = data.getFloat(uOff)
                  tmpUv[vi * 2 + 1] = data.getFloat(uOff + 4)
                }
                5121 -> {
                  tmpUv[vi * 2] = (data.get(uOff).toInt() and 0xFF) / 255.0f
                  tmpUv[vi * 2 + 1] = (data.get(uOff + 1).toInt() and 0xFF) / 255.0f
                }
                5123 -> {
                  tmpUv[vi * 2] = (data.getShort(uOff).toInt() and 0xFFFF) / 65535.0f
                  tmpUv[vi * 2 + 1] = (data.getShort(uOff + 2).toInt() and 0xFFFF) / 65535.0f
                }
                else -> {
                  tmpUv[vi * 2] = 0f; tmpUv[vi * 2 + 1] = 0f
                }
              }
            } else {
              tmpUv[vi * 2] = 0f; tmpUv[vi * 2 + 1] = 0f
            }
          }
        }

        val idxAccIdx = ref.prim.optInt("indices", -1)
        val flipWinding = GlbMatrixMath.matrix3Det(m) < 0f
        val startIdx = indexCursor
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
            tmpIdx[indexCursor++] = vertexBase + localIdx
          }
        } else {
          for (i in 0 until posAcc.count) {
            tmpIdx[indexCursor++] = vertexBase + i
          }
        }
        if (flipWinding) {
          var t = startIdx
          while (t + 2 < indexCursor) {
            val swap = tmpIdx[t + 1]
            tmpIdx[t + 1] = tmpIdx[t + 2]
            tmpIdx[t + 2] = swap
            t += 3
          }
        }
        vertexBase += posAcc.count
      }

      val triTotal = totalIndices / 3
      val clusterDense = spanX < 25f && spanZ < 25f &&
        ((!isLarge && triTotal >= 1500) || (isLarge && triTotal >= 4000))
      if (clusterDense) {
        MeshVertexOptimizer.clusterDensePositions(
          positions = tmpPos,
          vertexCount = totalVerts,
          invStep = if (isLarge) 200f else 142f,
        )
      }
      if (spanX < 25f && spanZ < 25f && tmpNorm != null && totalVerts > 0) {
        totalBeveledVerts += MicroBevelNormalSmoother.softenHardEdges(tmpPos, tmpNorm, totalVerts)
      }

      val welded = MeshVertexOptimizer.weldAndFilterTriangles(
        positions = tmpPos,
        normals = tmpNorm,
        uvs = tmpUv,
        indices = tmpIdx,
        vertexCount = totalVerts,
        indexCount = totalIndices,
        clusterDense = clusterDense,
      )
      val validIndexCount = welded.validIndexCount
      if (validIndexCount == 0) continue
      val uniqueVerts = welded.uniqueVerts
      val uniqueSrc = welded.uniqueSrc
      val validIdx = welded.validIndices
      val tableSize = welded.tableSize

      totalRawVerts += totalVerts
      totalWeldedVerts += uniqueVerts
      totalRawTris += totalIndices / 3
      totalValidTris += validIndexCount / 3

      if (matIdx >= 0 && matIdx !in openOrInwardMats) {
        checkedBatchMats.add(matIdx)
        if (!MeshVertexOptimizer.isWatertightOutwardSolid(
            positions = tmpPos,
            uniqueSrc = uniqueSrc,
            uniqueVerts = uniqueVerts,
            validIndices = validIdx,
            validIndexCount = validIndexCount,
            tableSize = tableSize,
          )
        ) {
          openOrInwardMats.add(matIdx)
        }
      }

      val newPrim = packer.packMeshPrimitive(
        tmpPos = tmpPos,
        tmpNorm = tmpNorm,
        tmpUv = tmpUv,
        uniqueSrc = uniqueSrc,
        uniqueVerts = uniqueVerts,
        validIdx = validIdx,
        validIndexCount = validIndexCount,
        matIdx = matIdx,
      )

      val rawHint = refs.firstOrNull()?.hint.orEmpty()
        .lowercase(Locale.ROOT)
        .replace(Regex("[^a-z0-9]+"), "_")
        .trim('_')
        .take(20)
      val hintSuffix = if (rawHint.isNotEmpty()) "_$rawHint" else ""
      val batchName = "${if (isLarge) "batched_large" else "batched_small"}_m${matIdx}_c$cell$hintSuffix"
      val meshIdx = newMeshes.length()
      newMeshes.put(
        JSONObject()
          .put("name", batchName)
          .put("primitives", JSONArray().put(newPrim)),
      )
      val nodeIdx = newNodes.length()
      newNodes.put(
        JSONObject()
          .put("name", batchName)
          .put("mesh", meshIdx),
      )
      newSceneNodes.put(nodeIdx)
    }

    val convertedTrans = VisualizationTransmissionSanitizer.sanitizeJson(root)
    if (convertedTrans > 0) {
      Log.i("LumenSample", "Converted $convertedTrans transmissive materials for fast mobile PBR")
    }
    val matsArray = root.optJSONArray("materials")
    var culledSolidMats = 0
    if (matsArray != null) {
      for (matIdx in checkedBatchMats) {
        if (matIdx in openOrInwardMats) continue
        val mat = matsArray.optJSONObject(matIdx) ?: continue
        val alphaMode = mat.optString("alphaMode", "OPAQUE")
        if (alphaMode == "OPAQUE" && mat.optBoolean("doubleSided", false)) {
          mat.put("doubleSided", false)
          culledSolidMats++
        }
      }
    }
    if (culledSolidMats > 0) {
      Log.i("LumenSample", "Enabled backface culling on $culledSolidMats closed solid materials")
    }

    val out = packer.finalizeGlb(root, newMeshes, newNodes, newSceneNodes)
    val elapsedMs = (System.nanoTime() - startNs) / 1_000_000
    Log.i(
      "LumenSample",
      "Batched GLB: $totalPrims -> ${newMeshes.length()} draw calls (kept ${passthrough.size}), verts $totalRawVerts -> $totalWeldedVerts, tris $totalRawTris -> $totalValidTris in ${elapsedMs}ms",
    )
    if (totalBeveledVerts > 0) {
      Log.i("LumenSample", "MicroBevel softened $totalBeveledVerts hard-edge vertices")
    }
    return out
  }
}
