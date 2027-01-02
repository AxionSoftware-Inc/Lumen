package com.example.viewer_flutter.renderer.optimizer

import android.util.Log
import com.example.viewer_flutter.renderer.binary.GlbBinaryPacker
import com.example.viewer_flutter.renderer.binary.GlbMatrixMath
import com.example.viewer_flutter.renderer.materials.VisualizationTransmissionSanitizer
import org.json.JSONArray
import org.json.JSONObject
import java.nio.ByteBuffer
import java.nio.ByteOrder

/**
 * Universal GLB draw-call and triangle optimizer for arbitrary imported 3D projects
 * (Revit, 3ds Max, SketchUp, Blender, IFC, FBX/OBJ conversions, Unreal).
 *
 * Consolidates thousands of fragmented draw calls down to `5..maxDrawCalls` AND
 * runs spatial welding + edge-preserving QEM triangle decimation even on models
 * that already have few draw calls (e.g., 1-3 massive merged meshes).
 */
internal object GlbDrawCallConsolidator {
  const val DEFAULT_MAX_DRAW_CALLS = 30
  private const val MAX_INDIVIDUAL_TEXTURES = 25
  private const val MIN_DENSE_PRIMITIVE_TRIS = 2500

  fun mergeByMaterialIfBeneficial(
    source: ByteBuffer,
    maxDrawCalls: Int = DEFAULT_MAX_DRAW_CALLS,
    enableHybridInstancing: Boolean = true,
    maxInstancedGroups: Int = 40,
    overrideRatio: Float? = null,
    overrideMaxErr: Float? = null,
    overrideMinIsland: Float? = null,
    nodeNamePrefix: String = "LumenBatch",
  ): ByteBuffer {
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

    val root = runCatching {
      JSONObject(String(jsonBytes, Charsets.UTF_8).trimEnd('\u0000', ' '))
    }.getOrNull() ?: return source
    if ((root.optJSONArray("skins")?.length() ?: 0) > 0) return source
    if ((root.optJSONArray("animations")?.length() ?: 0) > 0) return source

    val extUsed = root.optJSONArray("extensionsUsed")
    for (i in 0 until (extUsed?.length() ?: 0)) {
      val ext = extUsed?.optString(i).orEmpty()
      if (ext == "KHR_draco_mesh_compression" ||
        ext == "EXT_meshopt_compression" ||
        ext == "KHR_mesh_quantization" || ext == "EXT_mesh_gpu_instancing"
      ) {
        return source
      }
    }

    val meshes = root.optJSONArray("meshes") ?: return source
    val nodes = root.optJSONArray("nodes") ?: return source
    val accessors = root.optJSONArray("accessors") ?: return source
    val bufferViews = root.optJSONArray("bufferViews") ?: return source

    val sceneIdx = root.optInt("scene", 0).coerceAtLeast(0)
    val scenes = root.optJSONArray("scenes")
    val rootNodes = scenes?.optJSONObject(sceneIdx)?.optJSONArray("nodes") ?: return source

    val rawNodeRefs = mutableListOf<GlbHybridInstancingOptimizer.NodeRef>()
    val lightNodesToKeep = mutableListOf<Pair<FloatArray, JSONObject>>()
    fun traverse(nodeIdx: Int, parent: FloatArray) {
      val node = nodes.optJSONObject(nodeIdx) ?: return
      val local = GlbMatrixMath.nodeMatrix(node)
      val world = GlbMatrixMath.mulMat4(parent, local)
      val mIdx = node.optInt("mesh", -1)
      if (mIdx >= 0 && mIdx < meshes.length()) {
        val nodeName = node.optString("name").ifEmpty { meshes.optJSONObject(mIdx)?.optString("name").orEmpty() }
        rawNodeRefs.add(GlbHybridInstancingOptimizer.NodeRef(mIdx, nodeName, world))
      }
      val lightExt = node.optJSONObject("extensions")?.optJSONObject("KHR_lights_punctual")
      if (lightExt != null && lightExt.optInt("light", -1) >= 0) {
        lightNodesToKeep.add(world to node)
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

    val partition = if (enableHybridInstancing && rawNodeRefs.size >= 16) {
      GlbHybridInstancingOptimizer.partitionInstancedVsStatic(
        meshInstances = rawNodeRefs,
        meshes = meshes,
        accessors = accessors,
        bufferViews = bufferViews,
        data = data,
        binStart = binStart,
        maxInstancedGroups = maxInstancedGroups,
      )
    } else {
      GlbHybridInstancingOptimizer.PartitionResult(emptyList(), rawNodeRefs)
    }

    val allRefs = mutableListOf<GlbMaterialTierPlanner.PrimRef>()
    val passthrough = mutableListOf<Triple<String, FloatArray, JSONObject>>()

    val origMaterialsForCutters = root.optJSONArray("materials") ?: JSONArray()
    for (inst in partition.staticNodes) {
      val prims = meshes.optJSONObject(inst.meshIndex)?.optJSONArray("primitives") ?: continue
      for (p in 0 until prims.length()) {
        val prim = prims.optJSONObject(p) ?: continue
        val mode = prim.optInt("mode", 4)
        val attrs = prim.optJSONObject("attributes")
        // Keep morph-target primitives and non-triangle primitives intact via passthrough
        // instead of aborting consolidation for the entire imported model.
        if (prim.has("targets") || mode != 4 || attrs == null || !attrs.has("POSITION")) {
          passthrough.add(Triple(inst.name, inst.world, prim))
          continue
        }
        val posAcc = GlbBinaryPacker.readAccInfo(accessors, bufferViews, binStart, attrs.optInt("POSITION", -1)) ?: continue
        val idxIdx = prim.optInt("indices", -1)
        val idxCount = if (idxIdx >= 0) {
          GlbBinaryPacker.readAccInfo(accessors, bufferViews, binStart, idxIdx)?.count ?: posAcc.count
        } else {
          posAcc.count
        }
        if (posAcc.count <= 0 || idxCount < 3) continue
        val matIdx = prim.optInt("material", -1)
        val matNameLower = if (matIdx in 0 until origMaterialsForCutters.length()) {
          origMaterialsForCutters.optJSONObject(matIdx)?.optString("name", "").orEmpty().lowercase()
        } else ""
        if (idxCount / 3 <= 256 &&
          com.example.viewer_flutter.renderer.geometry.TexturedGltfAsset.isBooleanCutterName(
            inst.name.lowercase(),
            listOf(matNameLower),
          )
        ) {
          // Strip invisible CAD/Blender boolean cutter dummies instead of merging them into solids.
          continue
        }
        allRefs.add(GlbMaterialTierPlanner.PrimRef(prim, inst.world, inst.name, matIdx, idxCount / 3))
      }
    }

    if (allRefs.isEmpty() && partition.instancedGroups.isEmpty()) return source
    val totalRawPrims = allRefs.size + passthrough.size
    val hasDensePrimitive = allRefs.any { it.triCount >= MIN_DENSE_PRIMITIVE_TRIS }
    if (!hasDensePrimitive && partition.instancedGroups.isEmpty() && totalRawPrims <= maxDrawCalls / 2 && rawNodeRefs.size <= 8) {
      return source
    }

    val origMaterials = root.optJSONArray("materials") ?: JSONArray()
    val imagesArr = root.optJSONArray("images")
    val texturesArr = root.optJSONArray("textures")
    val packer = GlbBinaryPacker()
    val manyTextures = allRefs.isNotEmpty() && allRefs.asSequence().map { it.srcMatIdx }.distinct().count { id ->
      origMaterials.optJSONObject(id)?.let(GlbTextureAtlas::usesTexture) == true
    } > MAX_INDIVIDUAL_TEXTURES

    val atlas = if (manyTextures) GlbTextureAtlas.plan(
      allRefs, root, data, accessors, bufferViews, binStart, binLen, packer,
    ) else null
    val hasAtlasBuckets = atlas != null && atlas.buckets.isNotEmpty()
    val atlasMatIds = if (hasAtlasBuckets) atlas!!.materialIds else emptySet()
    val batchableRefs = if (atlasMatIds.isEmpty()) allRefs else allRefs.filter { it.srcMatIdx !in atlasMatIds }
    val standardBuckets = if (batchableRefs.isNotEmpty()) {
      GlbMaterialTierPlanner.planBuckets(
        allRefs = batchableRefs,
        origMaterials = origMaterials,
        imagesArr = imagesArr,
        texturesArr = texturesArr,
        bufferViews = bufferViews,
        data = data,
        binStart = binStart,
        maxDrawCalls = (maxDrawCalls - (if (hasAtlasBuckets) atlas!!.buckets.size else 0)).coerceAtLeast(5),
      )
    } else {
      linkedMapOf()
    }
    val outBuckets = (if (hasAtlasBuckets) atlas!!.buckets else emptyList()) + standardBuckets.values

    val newMaterials = JSONArray()
    val newMeshes = JSONArray()
    val newNodes = JSONArray()
    val newSceneNodes = JSONArray()

    val passthroughMaterials = mutableMapOf<Int, Int>()
    for ((ptName, ptWorld, ptPrim) in passthrough) {
      val attrs = ptPrim.optJSONObject("attributes") ?: continue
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
      val cloned = JSONObject().put("attributes", newAttrs).put("mode", ptPrim.optInt("mode", 4))
      val origTargets = ptPrim.optJSONArray("targets")
      if (origTargets != null && origTargets.length() > 0) {
        val newTargets = JSONArray()
        var targetsOk = true
        for (ti in 0 until origTargets.length()) {
          val tObj = origTargets.optJSONObject(ti) ?: continue
          val newTObj = JSONObject()
          val tKeys = tObj.keys()
          while (tKeys.hasNext()) {
            val tk = tKeys.next()
            val mappedT = packer.copyAccessor(data, accessors, bufferViews, binStart, tObj.getInt(tk), 34962)
            if (mappedT == null) { targetsOk = false; break }
            newTObj.put(tk, mappedT)
          }
          if (!targetsOk) break
          newTargets.put(newTObj)
        }
        if (!targetsOk) continue
        cloned.put("targets", newTargets)
      }
      val origIdx = ptPrim.optInt("indices", -1)
      if (origIdx >= 0) {
        val mappedIdx = packer.copyAccessor(data, accessors, bufferViews, binStart, origIdx, 34963) ?: continue
        cloned.put("indices", mappedIdx)
      }
      val origMat = ptPrim.optInt("material", -1)
      if (origMat in 0 until origMaterials.length()) {
        val material = passthroughMaterials.getOrPut(origMat) {
          newMaterials.length().also { newMaterials.put(JSONObject(origMaterials.getJSONObject(origMat).toString())) }
        }
        cloned.put("material", material)
      }
      val meshIdx = newMeshes.length()
      newMeshes.put(JSONObject().put("name", ptName).put("primitives", JSONArray().put(cloned)))
      val matArr = JSONArray().apply { for (f in ptWorld) put(f.toDouble()) }
      val nodeIdx = newNodes.length()
      newNodes.put(JSONObject().put("name", ptName).put("mesh", meshIdx).put("matrix", matArr))
      newSceneNodes.put(nodeIdx)
    }

    var totalRawVerts = 0
    var totalWeldedVerts = 0
    var totalRawTris = 0
    var totalValidTris = 0
    var totalFinalTris = 0
    var subSplits = 0
    var idx16Count = 0
    var idx32Count = 0
    val totalModelTris = allRefs.sumOf { it.triCount }
    val preparedBuckets = mutableListOf<GlbZFightingResolver.ResolvableBucket>()
    val sharedMaterialByKey = HashMap<String, Int>()

    var instancedGroupCount = 0
    var instancedNodeCount = 0
    var instancedSavedTris = 0

    for (group in partition.instancedGroups) {
      val built = GlbHybridInstancingOptimizer.buildCanonicalInstancedMesh(
        group = group,
        meshes = meshes,
        origMaterials = origMaterials,
        imagesArr = imagesArr,
        texturesArr = texturesArr,
        accessors = accessors,
        bufferViews = bufferViews,
        data = data,
        binStart = binStart,
        packer = packer,
        outMaterials = newMaterials,
        sharedMaterialIndexByKey = sharedMaterialByKey,
      ) ?: continue
      val (packedPrims, instNodes) = built
      val safeSym = group.canonicalNode.name.replace(Regex("[^A-Za-z0-9_]+"), "_").take(20)
      val meshIdx = newMeshes.length()
      newMeshes.put(
        JSONObject()
          .put("name", "${nodeNamePrefix}_Inst_${meshIdx}_$safeSym")
          .put("primitives", packedPrims),
      )
      for (i in instNodes.indices) {
        val inst = instNodes[i]
        val matArr = JSONArray().apply { for (f in inst.world) put(f.toDouble()) }
        val nIdx = newNodes.length()
        newNodes.put(
          JSONObject()
            .put("name", "${nodeNamePrefix}_InstNode_${meshIdx}_${i}_$safeSym")
            .put("mesh", meshIdx)
            .put("matrix", matArr),
        )
        newSceneNodes.put(nIdx)
      }
      instancedGroupCount++
      instancedNodeCount += instNodes.size
      instancedSavedTris += group.savedTris
      totalFinalTris += group.perInstanceTriCount
    }

    for (bucket in outBuckets) {
      if (bucket.refs.isEmpty()) continue
      if (bucket.anyDoubleSided) {
        bucket.matJson.put("doubleSided", true)
      }
      if (bucket.texCoordIndex != 0) {
        val pbr = bucket.matJson.optJSONObject("pbrMetallicRoughness")
        pbr?.optJSONObject("baseColorTexture")?.put("texCoord", 0)
        pbr?.optJSONObject("metallicRoughnessTexture")?.put("texCoord", 0)
        bucket.matJson.optJSONObject("normalTexture")?.put("texCoord", 0)
        bucket.matJson.optJSONObject("occlusionTexture")?.put("texCoord", 0)
        bucket.matJson.optJSONObject("emissiveTexture")?.put("texCoord", 0)
      }
      val matKey = canonicalMaterialKey(bucket.key, bucket.matJson)
      val outMatIdx = sharedMaterialByKey.getOrPut(matKey) {
        val idx = newMaterials.length()
        newMaterials.put(bucket.matJson)
        idx
      }

      val hasTex = bucket.key.startsWith("TEX|") || bucket.matJson.optJSONObject("pbrMetallicRoughness")?.has("baseColorTexture") == true
      val prio = GlbZFightingResolver.computeBucketPriority(bucket.name, bucket.matJson, hasTex)
      val prepared = GlbPrimitiveDecimator.prepareBucketGeometry(
        bucket = bucket,
        totalModelTris = totalModelTris,
        data = data,
        accessors = accessors,
        bufferViews = bufferViews,
        binStart = binStart,
        outMatIdx = outMatIdx,
        priority = prio,
        overrideRatio = overrideRatio,
        overrideMaxErr = overrideMaxErr,
        overrideMinIsland = overrideMinIsland,
      ) ?: continue
      preparedBuckets.add(prepared)
    }

    val zfStats = GlbZFightingResolver.resolveIfNeeded(preparedBuckets)

    val maxSpatialChunks = if (nodeNamePrefix.startsWith("HLOD_Proxy_")) 1 else 4
    for (rb in preparedBuckets) {
      if (rb.indexCount < 3) continue
      val slices = MeshVertexOptimizer.splitIntoSpatialSubMeshes(
        positions = rb.positions,
        vertexCount = rb.vertexCount,
        indices = rb.indices,
        indexCount = rb.indexCount,
        maxSpatialChunks = maxSpatialChunks,
      )
      if (slices.isEmpty()) continue
      if (slices.size > 1) subSplits += slices.size - 1

      totalRawVerts += rb.rawVerts
      totalWeldedVerts += rb.weldedVerts
      totalRawTris += rb.rawTris
      totalValidTris += rb.validTris
      val baseSafe = rb.name.replace(Regex("[^A-Za-z0-9_]+"), "_").take(24)

      for (subIdx in slices.indices) {
        val slice = slices[subIdx]
        val opt = MeshVertexOptimizer.optimizeVertexCacheAndFetch(
          indices = slice.indices,
          vertexCount = rb.vertexCount,
          indexCount = slice.indexCount,
        )
        if (opt.uniqueVerts <= 0 || opt.indexCount < 3) continue
        if (opt.uniqueVerts <= 65534) idx16Count++ else idx32Count++

        val primJson = packer.packMeshPrimitive(
          tmpPos = rb.positions,
          tmpNorm = rb.normals,
          tmpUv = rb.uvs,
          uniqueSrc = opt.uniqueSrc,
          uniqueVerts = opt.uniqueVerts,
          validIdx = opt.indices,
          validIndexCount = opt.indexCount,
          matIdx = rb.outMatIdx,
          tmpColor = rb.colors,
        )
        totalFinalTris += opt.indexCount / 3

        val safeName = if (slices.size == 1) {
          "${nodeNamePrefix}_${newMeshes.length()}_$baseSafe"
        } else {
          "${nodeNamePrefix}_${newMeshes.length()}_${baseSafe}_c$subIdx"
        }
        val meshIdx = newMeshes.length()
        newMeshes.put(
          JSONObject()
            .put("name", safeName)
            .put("primitives", JSONArray().put(primJson)),
        )
        val nodeIdx = newNodes.length()
        newNodes.put(JSONObject().put("name", safeName).put("mesh", meshIdx))
        newSceneNodes.put(nodeIdx)
      }
    }

    var prunedMaterials = 0
    if (newMaterials.length() > 0) {
      // Compact out any materials orphaned when weld/QEM/Z-fight resolver emptied a bucket,
      // preventing Filament from skipping them and wasting ETC2 .ltex encoding/binding slots.
      val usedMatIdx = HashSet<Int>()
      for (m in 0 until newMeshes.length()) {
        val prims = newMeshes.optJSONObject(m)?.optJSONArray("primitives") ?: continue
        for (p in 0 until prims.length()) {
          val matIdx = prims.optJSONObject(p)?.optInt("material", -1) ?: -1
          if (matIdx in 0 until newMaterials.length()) usedMatIdx.add(matIdx)
        }
      }
      if (usedMatIdx.size < newMaterials.length()) {
        val compacted = JSONArray()
        val remap = IntArray(newMaterials.length()) { -1 }
        for (i in 0 until newMaterials.length()) {
          if (i in usedMatIdx) {
            remap[i] = compacted.length()
            compacted.put(newMaterials.getJSONObject(i))
          }
        }
        for (m in 0 until newMeshes.length()) {
          val prims = newMeshes.optJSONObject(m)?.optJSONArray("primitives") ?: continue
          for (p in 0 until prims.length()) {
            val prim = prims.optJSONObject(p) ?: continue
            val oldIdx = prim.optInt("material", -1)
            if (oldIdx in remap.indices && remap[oldIdx] >= 0) {
              prim.put("material", remap[oldIdx])
            }
          }
        }
        prunedMaterials = newMaterials.length() - compacted.length()
        root.put("materials", compacted)
        Log.i("LumenSample", "MinimalBatcher: pruned $prunedMaterials orphaned empty material(s)")
      } else {
        root.put("materials", newMaterials)
      }
    }

    val finalMaterials = root.optJSONArray("materials") ?: newMaterials
    if (hasAtlasBuckets || prunedMaterials > 0) {
      GlbTextureAtlas.compactImages(root, finalMaterials)
      if (hasAtlasBuckets) {
        Log.i("LumenSample", "Texture atlas: ${atlas!!.materialIds.size} materials -> ${atlas.buckets.size} batches, ${atlas.packedImages.size} pages")
      }
    }
    GlbTextureOptimizer.copyAndDownscaleImages(
      root, data, bufferViews, binStart,
      if (hasAtlasBuckets) atlas!!.packedImages else emptySet(),
    ) { bytes -> packer.appendAlignedBin(bytes) }
    val convertedTrans = VisualizationTransmissionSanitizer.sanitizeJson(root)
    if (convertedTrans > 0) {
      Log.i("LumenSample", "Converted $convertedTrans transmissive materials for fast mobile PBR")
    }

    for ((world, origLightNode) in lightNodesToKeep) {
      val lightNodeJson = JSONObject()
        .put("name", origLightNode.optString("name").ifBlank { "Light_${newNodes.length()}" })
        .put("matrix", JSONArray().apply { for (v in world) put(v.toDouble()) })
        .put(
          "extensions",
          JSONObject().put(
            "KHR_lights_punctual",
            JSONObject(origLightNode.getJSONObject("extensions").getJSONObject("KHR_lights_punctual").toString()),
          ),
        )
      val lNodeIdx = newNodes.length()
      newNodes.put(lightNodeJson)
      newSceneNodes.put(lNodeIdx)
    }

    val out = packer.finalizeGlb(root, newMeshes, newNodes, newSceneNodes)
    val elapsedMs = (System.nanoTime() - startNs) / 1_000_000
    Log.i(
      "LumenSample",
      "MinimalBatcher: $totalRawPrims static + $instancedNodeCount instanced nodes -> ${newMeshes.length()} unique meshes (instGroups=$instancedGroupCount saved~=${instancedSavedTris}tris, subSplits=$subSplits idx16=$idx16Count idx32=$idx32Count, cap=${maxDrawCalls.coerceIn(5, 64)}), verts $totalRawVerts -> $totalWeldedVerts, tris $totalRawTris -> $totalValidTris -> QEM $totalFinalTris (zFightDupes=${zfStats.removedDuplicates}, zFightShift=${zfStats.shiftedVertices}) in ${elapsedMs}ms",
    )
    return out
  }

  /** Deterministic JSON serialization so HashMap key order never prevents material deduplication. */
  internal fun canonicalMaterialKey(bucketKey: String, matJson: JSONObject): String {
    val sb = StringBuilder(256)
    sb.append(bucketKey).append('|')
    appendCanonicalJson(sb, matJson)
    return sb.toString()
  }

  private fun appendCanonicalJson(sb: StringBuilder, value: Any?) {
    when (value) {
      is JSONObject -> {
        sb.append('{')
        val keys = ArrayList<String>(value.length())
        val it = value.keys()
        while (it.hasNext()) keys.add(it.next())
        keys.sort()
        for (i in keys.indices) {
          if (i > 0) sb.append(',')
          val k = keys[i]
          sb.append('"').append(k).append("\":")
          appendCanonicalJson(sb, value.opt(k))
        }
        sb.append('}')
      }
      is JSONArray -> {
        sb.append('[')
        for (i in 0 until value.length()) {
          if (i > 0) sb.append(',')
          appendCanonicalJson(sb, value.opt(i))
        }
        sb.append(']')
      }
      is String -> sb.append('"').append(value).append('"')
      else -> sb.append(value)
    }
  }
}
