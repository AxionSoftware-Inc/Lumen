package com.example.viewer_flutter.renderer.optimizer

import com.example.viewer_flutter.renderer.geometry.GlbBinaryPacker
import com.example.viewer_flutter.renderer.geometry.GlbMatrixMath
import org.json.JSONArray
import org.json.JSONObject
import java.nio.ByteBuffer
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sqrt

/**
 * Aggressive Hybrid Hardware Instancing selector for repeated architectural assemblies
 * (windows, curtain mullions, balconies, columns, doors, railings, trees, fixtures).
 *
 * Instead of blindly flattening 1,000+ identical assemblies into millions of duplicated
 * world-space vertices, this module identifies high-impact repeated canonical geometries,
 * optimizes each canonical symbol ONCE (tier material consolidation + local weld + QEM),
 * and emits 1 shared glTF `mesh` referenced by `N` lightweight transform-only `nodes`
 * so Filament's automatic instancing batches them into single hardware-instanced draw calls.
 */
internal object GlbHybridInstancingOptimizer {
  data class NodeRef(
    val meshIndex: Int,
    val name: String,
    val world: FloatArray,
  )

  data class CanonicalKey(
    val vertCount: Int,
    val triCount: Int,
    val sxMm: Int,
    val syMm: Int,
    val szMm: Int,
    val geomHash: Long,
    val matSig: String,
  )

  data class InstancedSymbolGroup(
    val key: CanonicalKey,
    val canonicalNode: NodeRef,
    val instances: MutableList<NodeRef>,
    val perInstanceTriCount: Int,
  ) {
    val savedTris: Int get() = (instances.size - 1) * perInstanceTriCount
  }

  data class PartitionResult(
    val instancedGroups: List<InstancedSymbolGroup>,
    val staticNodes: List<NodeRef>,
  )

  private const val MIN_INSTANCES_SMALL = 6
  private const val MIN_INSTANCES_MEDIUM = 4
  private const val MIN_TRIS_FOR_INSTANCING = 96
  private const val MIN_SAVED_TRIS = 2_400
  private const val MAX_INSTANCED_GROUPS = 48
  private const val MAX_TOTAL_INSTANCED_NODES = 1_200

  fun partitionInstancedVsStatic(
    meshInstances: List<NodeRef>,
    meshes: JSONArray,
    accessors: JSONArray,
    bufferViews: JSONArray,
    data: ByteBuffer,
    binStart: Int,
    maxInstancedGroups: Int = MAX_INSTANCED_GROUPS,
  ): PartitionResult {
    if (meshInstances.size < 16) {
      return PartitionResult(emptyList(), meshInstances)
    }

    val meshSigCache = HashMap<Int, CanonicalKey?>(meshes.length())
    val meshCenterCache = HashMap<Int, FloatArray>(meshes.length())
    val meshTriCache = IntArray(meshes.length()) { -1 }

    fun getMeshTris(mIdx: Int): Int {
      if (mIdx !in 0 until meshes.length()) return 0
      val cached = meshTriCache[mIdx]
      if (cached >= 0) return cached
      val prims = meshes.optJSONObject(mIdx)?.optJSONArray("primitives") ?: return 0
      var total = 0
      for (p in 0 until prims.length()) {
        val prim = prims.optJSONObject(p) ?: continue
        if (prim.optInt("mode", 4) != 4) continue
        val attrs = prim.optJSONObject("attributes") ?: continue
        val posAcc = GlbBinaryPacker.readAccInfo(accessors, bufferViews, binStart, attrs.optInt("POSITION", -1)) ?: continue
        val idxIdx = prim.optInt("indices", -1)
        val idxCnt = if (idxIdx >= 0) {
          GlbBinaryPacker.readAccInfo(accessors, bufferViews, binStart, idxIdx)?.count ?: posAcc.count
        } else {
          posAcc.count
        }
        total += idxCnt / 3
      }
      meshTriCache[mIdx] = total
      return total
    }

    fun computeCanonicalKey(mIdx: Int): CanonicalKey? {
      if (mIdx in meshSigCache) return meshSigCache[mIdx]
      val meshObj = meshes.optJSONObject(mIdx) ?: return null
      val prims = meshObj.optJSONArray("primitives") ?: return null
      var totalV = 0
      var totalT = 0
      var mnX = Float.POSITIVE_INFINITY; var mnY = Float.POSITIVE_INFINITY; var mnZ = Float.POSITIVE_INFINITY
      var mxX = Float.NEGATIVE_INFINITY; var mxY = Float.NEGATIVE_INFINITY; var mxZ = Float.NEGATIVE_INFINITY
      val matParts = StringBuilder()

      data class PrimAcc(
        val prim: JSONObject,
        val posAcc: GlbBinaryPacker.AccInfo,
        val idxAcc: GlbBinaryPacker.AccInfo?,
      )
      val validPrims = ArrayList<PrimAcc>(prims.length())

      // Pass 1: compute unified multi-primitive local AABB bounds FIRST so canonical
      // hashing and meshCenterCache use the exact same local midpoint.
      for (p in 0 until prims.length()) {
        val prim = prims.optJSONObject(p) ?: continue
        if (prim.has("targets") || prim.optInt("mode", 4) != 4) {
          meshSigCache[mIdx] = null
          return null
        }
        val attrs = prim.optJSONObject("attributes") ?: continue
        val posAcc = GlbBinaryPacker.readAccInfo(accessors, bufferViews, binStart, attrs.optInt("POSITION", -1)) ?: continue
        if (posAcc.type != "VEC3" || posAcc.compType != 5126 || posAcc.count <= 0) continue
        val idxIdx = prim.optInt("indices", -1)
        val idxAcc = if (idxIdx >= 0) GlbBinaryPacker.readAccInfo(accessors, bufferViews, binStart, idxIdx) else null
        val idxCnt = idxAcc?.count ?: posAcc.count
        if (idxCnt < 3) continue
        totalV += posAcc.count
        totalT += idxCnt / 3
        matParts.append(prim.optInt("material", -1)).append(',')
        validPrims.add(PrimAcc(prim, posAcc, idxAcc))
        for (v in 0 until posAcc.count) {
          val off = posAcc.offset + v * posAcc.stride
          val x = data.getFloat(off)
          val y = data.getFloat(off + 4)
          val z = data.getFloat(off + 8)
          if (x < mnX) mnX = x; if (x > mxX) mxX = x
          if (y < mnY) mnY = y; if (y > mxY) mxY = y
          if (z < mnZ) mnZ = z; if (z > mxZ) mxZ = z
        }
      }

      if (totalT < 12 || totalT > 50000 || !mnX.isFinite() || validPrims.isEmpty()) {
        meshSigCache[mIdx] = null
        return null
      }

      val midX = (mnX + mxX) * 0.5f
      val midY = (mnY + mxY) * 0.5f
      val midZ = (mnZ + mxZ) * 0.5f
      meshCenterCache[mIdx] = floatArrayOf(midX, midY, midZ)

      // Pass 2: hash strided centered positions, index topology, normals, UVs, and vertex colors.
      var hash = 14695981039346656037UL
      fun mixLong(v: Long) {
        hash = (hash xor v.toULong()) * 1099511628211UL
      }
      mixLong(validPrims.size.toLong())

      for (vp in validPrims) {
        val posAcc = vp.posAcc
        val attrs = vp.prim.getJSONObject("attributes")
        mixLong(posAcc.count.toLong())

        val posStep = max(1, posAcc.count / 48)
        var v = 0
        while (v < posAcc.count) {
          val off = posAcc.offset + v * posAcc.stride
          mixLong(((data.getFloat(off) - midX) * 500f).roundToInt().toLong())
          mixLong(((data.getFloat(off + 4) - midY) * 500f).roundToInt().toLong())
          mixLong(((data.getFloat(off + 8) - midZ) * 500f).roundToInt().toLong())
          v += posStep
        }

        val normAcc = GlbBinaryPacker.readAccInfo(accessors, bufferViews, binStart, attrs.optInt("NORMAL", -1))
        if (normAcc != null && normAcc.type == "VEC3" && normAcc.compType == 5126) {
          mixLong(1L)
          val nStep = max(1, normAcc.count / 32)
          var n = 0
          while (n < normAcc.count) {
            val off = normAcc.offset + n * normAcc.stride
            mixLong((data.getFloat(off) * 250f).roundToInt().toLong())
            mixLong((data.getFloat(off + 4) * 250f).roundToInt().toLong())
            mixLong((data.getFloat(off + 8) * 250f).roundToInt().toLong())
            n += nStep
          }
        } else {
          mixLong(0L)
        }

        val uvAcc = GlbBinaryPacker.readAccInfo(accessors, bufferViews, binStart, attrs.optInt("TEXCOORD_0", -1))
        if (uvAcc != null && uvAcc.type == "VEC2" && uvAcc.compType == 5126) {
          mixLong(1L)
          val uStep = max(1, uvAcc.count / 32)
          var u = 0
          while (u < uvAcc.count) {
            val off = uvAcc.offset + u * uvAcc.stride
            mixLong((data.getFloat(off) * 500f).roundToInt().toLong())
            mixLong((data.getFloat(off + 4) * 500f).roundToInt().toLong())
            u += uStep
          }
        } else {
          mixLong(0L)
        }

        val colAcc = GlbBinaryPacker.readAccInfo(accessors, bufferViews, binStart, attrs.optInt("COLOR_0", -1))
        if (colAcc != null && (colAcc.type == "VEC3" || colAcc.type == "VEC4")) {
          val comps = if (colAcc.type == "VEC4") 4 else 3
          mixLong(comps.toLong())
          val cStep = max(1, colAcc.count / 24)
          var c = 0
          while (c < colAcc.count) {
            val off = colAcc.offset + c * colAcc.stride
            for (k in 0 until comps) {
              val q = when (colAcc.compType) {
                5126 -> (data.getFloat(off + k * 4) * 255f).roundToInt()
                5121 -> data.get(off + k).toInt() and 0xFF
                5123 -> (((data.getShort(off + k * 2).toInt() and 0xFFFF) / 65535f) * 255f).roundToInt()
                else -> 0
              }
              mixLong(q.toLong())
            }
            c += cStep
          }
        } else {
          mixLong(0L)
        }

        val idxAcc = vp.idxAcc
        if (idxAcc != null && idxAcc.type == "SCALAR") {
          mixLong(idxAcc.count.toLong())
          val triTotal = idxAcc.count / 3
          val tStep = max(1, triTotal / 32)
          var t = 0
          while (t < triTotal) {
            for (corner in 0 until 3) {
              val iOff = idxAcc.offset + (t * 3 + corner) * idxAcc.stride
              val idxVal = when (idxAcc.compType) {
                5121 -> data.get(iOff).toInt() and 0xFF
                5123 -> data.getShort(iOff).toInt() and 0xFFFF
                5125 -> data.getInt(iOff)
                else -> 0
              }
              mixLong(idxVal.toLong())
            }
            t += tStep
          }
        } else {
          mixLong(-1L)
        }
      }

      val key = CanonicalKey(
        vertCount = totalV,
        triCount = totalT,
        sxMm = ((mxX - mnX) * 500f).roundToInt(),
        syMm = ((mxY - mnY) * 500f).roundToInt(),
        szMm = ((mxZ - mnZ) * 500f).roundToInt(),
        geomHash = hash.toLong(),
        matSig = matParts.toString(),
      )
      meshSigCache[mIdx] = key
      return key
    }

    // Group positive-determinant and negative-determinant instances separately so Filament
    // never renders inside-out mirrored hardware instances.
    data class GroupBucketKey(val canonical: CanonicalKey, val mirrored: Boolean)

    val byGroup = linkedMapOf<GroupBucketKey, MutableList<NodeRef>>()
    val ineligibleStatic = mutableListOf<NodeRef>()

    for (node in meshInstances) {
      val cKey = computeCanonicalKey(node.meshIndex)
      if (cKey == null) {
        ineligibleStatic.add(node)
        continue
      }
      val mirrored = GlbMatrixMath.matrix3Det(node.world) < 0f
      // Keep mirrored instances static if sparse, or share a mirrored canonical symbol if abundant.
      byGroup.getOrPut(GroupBucketKey(cKey, mirrored)) { mutableListOf() }.add(node)
    }

    val candidates = mutableListOf<InstancedSymbolGroup>()
    val remainingStatic = ArrayList<NodeRef>(ineligibleStatic)

    for ((gk, list) in byGroup) {
      val tris = getMeshTris(list[0].meshIndex)
      val minInst = if (tris >= 240) MIN_INSTANCES_MEDIUM else MIN_INSTANCES_SMALL
      val saved = (list.size - 1) * tris
      if (!gk.mirrored && tris >= MIN_TRIS_FOR_INSTANCING && list.size >= minInst && saved >= MIN_SAVED_TRIS) {
        candidates.add(
          InstancedSymbolGroup(
            key = gk.canonical,
            canonicalNode = list[0],
            instances = list,
            perInstanceTriCount = tris,
          ),
        )
      } else {
        remainingStatic.addAll(list)
      }
    }

    // Prioritize highest triangle savings per Filament entity added, staying under CPU entity budget
    candidates.sortByDescending { it.savedTris.toFloat() / it.instances.size.coerceAtLeast(1) }
    val cap = maxInstancedGroups.coerceIn(0, MAX_INSTANCED_GROUPS)
    val chosen = mutableListOf<InstancedSymbolGroup>()
    var totalInstancedNodes = 0
    for (g in candidates) {
      val fitsBudget = chosen.size < cap &&
        (chosen.isEmpty() || totalInstancedNodes + g.instances.size <= MAX_TOTAL_INSTANCED_NODES)
      if (fitsBudget) {
        chosen.add(g)
        totalInstancedNodes += g.instances.size
      } else {
        remainingStatic.addAll(g.instances)
      }
    }

    // Compensate any centroid translation delta on merged identical meshes so all instances share canonical meshIndex cleanly.
    val identity = FloatArray(16).apply { this[0] = 1f; this[5] = 1f; this[10] = 1f; this[15] = 1f }
    for (g in chosen) {
      val canC = meshCenterCache[g.canonicalNode.meshIndex] ?: continue
      for (i in g.instances.indices) {
        val inst = g.instances[i]
        if (inst.meshIndex == g.canonicalNode.meshIndex) continue
        val ic = meshCenterCache[inst.meshIndex] ?: continue
        val dx = ic[0] - canC[0]; val dy = ic[1] - canC[1]; val dz = ic[2] - canC[2]
        if (abs(dx) > 1e-4f || abs(dy) > 1e-4f || abs(dz) > 1e-4f) {
          val offset = identity.copyOf().apply { this[12] = dx; this[13] = dy; this[14] = dz }
          g.instances[i] = inst.copy(world = GlbMatrixMath.mulMat4(inst.world, offset))
        }
      }
    }

    return PartitionResult(instancedGroups = chosen, staticNodes = remainingStatic)
  }

  /**
   * Optimizes and packs ONE canonical [InstancedSymbolGroup] in local canonical mesh coordinates,
   * consolidating its sub-primitives + running QEM once, and returning `(packedPrimitives, instanceNodes)`.
   */
  fun buildCanonicalInstancedMesh(
    group: InstancedSymbolGroup,
    meshes: JSONArray,
    origMaterials: JSONArray,
    imagesArr: JSONArray?,
    texturesArr: JSONArray?,
    accessors: JSONArray,
    bufferViews: JSONArray,
    data: ByteBuffer,
    binStart: Int,
    packer: GlbBinaryPacker,
    outMaterials: JSONArray,
    sharedMaterialIndexByKey: MutableMap<String, Int>,
  ): Pair<JSONArray, List<NodeRef>>? {
    val canIdx = group.canonicalNode.meshIndex
    val prims = meshes.optJSONObject(canIdx)?.optJSONArray("primitives") ?: return null
    val identity = FloatArray(16).apply { this[0] = 1f; this[5] = 1f; this[10] = 1f; this[15] = 1f }
    val refs = mutableListOf<GlbMaterialTierPlanner.PrimRef>()

    for (p in 0 until prims.length()) {
      val prim = prims.optJSONObject(p) ?: continue
      if (prim.optInt("mode", 4) != 4) continue
      val attrs = prim.optJSONObject("attributes") ?: continue
      val posAcc = GlbBinaryPacker.readAccInfo(accessors, bufferViews, binStart, attrs.optInt("POSITION", -1)) ?: continue
      val idxIdx = prim.optInt("indices", -1)
      val idxCnt = if (idxIdx >= 0) {
        GlbBinaryPacker.readAccInfo(accessors, bufferViews, binStart, idxIdx)?.count ?: posAcc.count
      } else posAcc.count
      if (posAcc.count <= 0 || idxCnt < 3) continue
      refs.add(GlbMaterialTierPlanner.PrimRef(prim, identity, group.canonicalNode.name, prim.optInt("material", -1), idxCnt / 3))
    }
    if (refs.isEmpty()) return null

    val groupCap = if (group.instances.size >= 10) 4 else 3
    val buckets = GlbMaterialTierPlanner.planBuckets(
      allRefs = refs,
      origMaterials = origMaterials,
      imagesArr = imagesArr,
      texturesArr = texturesArr,
      bufferViews = bufferViews,
      data = data,
      binStart = binStart,
      maxDrawCalls = groupCap,
    )

    val preparedBuckets = ArrayList<GlbZFightingResolver.ResolvableBucket>(buckets.size)
    for (bucket in buckets.values) {
      if (bucket.refs.isEmpty()) continue
      if (bucket.anyDoubleSided) bucket.matJson.put("doubleSided", true)
      if (bucket.texCoordIndex != 0) {
        val pbr = bucket.matJson.optJSONObject("pbrMetallicRoughness")
        pbr?.optJSONObject("baseColorTexture")?.put("texCoord", 0)
        pbr?.optJSONObject("metallicRoughnessTexture")?.put("texCoord", 0)
        bucket.matJson.optJSONObject("normalTexture")?.put("texCoord", 0)
        bucket.matJson.optJSONObject("occlusionTexture")?.put("texCoord", 0)
        bucket.matJson.optJSONObject("emissiveTexture")?.put("texCoord", 0)
      }
      val matLookupKey = GlbDrawCallConsolidator.canonicalMaterialKey(bucket.key, bucket.matJson)
      val outMatIdx = sharedMaterialIndexByKey.getOrPut(matLookupKey) {
        val idx = outMaterials.length()
        outMaterials.put(bucket.matJson)
        idx
      }

      val hasTex = bucket.key.startsWith("TEX|") || bucket.matJson.optJSONObject("pbrMetallicRoughness")?.has("baseColorTexture") == true
      val prio = GlbZFightingResolver.computeBucketPriority(bucket.name, bucket.matJson, hasTex)
      val prepared = GlbPrimitiveDecimator.prepareBucketGeometry(
        bucket = bucket,
        totalModelTris = group.perInstanceTriCount * group.instances.size,
        data = data,
        accessors = accessors,
        bufferViews = bufferViews,
        binStart = binStart,
        outMatIdx = outMatIdx,
        priority = prio,
      ) ?: continue
      if (prepared.indexCount < 3) continue
      preparedBuckets.add(prepared)
    }

    if (preparedBuckets.isEmpty()) return null
    GlbZFightingResolver.resolveIfNeeded(preparedBuckets)

    val packedPrims = JSONArray()
    for (prepared in preparedBuckets) {
      if (prepared.indexCount < 3) continue
      val opt = MeshVertexOptimizer.optimizeVertexCacheAndFetch(
        indices = prepared.indices,
        vertexCount = prepared.vertexCount,
        indexCount = prepared.indexCount,
      )
      if (opt.uniqueVerts <= 0 || opt.indexCount < 3) continue
      packedPrims.put(
        packer.packMeshPrimitive(
          tmpPos = prepared.positions,
          tmpNorm = prepared.normals,
          tmpUv = prepared.uvs,
          uniqueSrc = opt.uniqueSrc,
          uniqueVerts = opt.uniqueVerts,
          validIdx = opt.indices,
          validIndexCount = opt.indexCount,
          matIdx = prepared.outMatIdx,
          tmpColor = prepared.colors,
        ),
      )
    }

    if (packedPrims.length() == 0) return null
    return packedPrims to group.instances
  }
}
