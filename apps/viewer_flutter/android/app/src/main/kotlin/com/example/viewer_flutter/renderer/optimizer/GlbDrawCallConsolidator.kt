package com.example.viewer_flutter.renderer.optimizer

import android.util.Log
import com.example.viewer_flutter.renderer.geometry.GlbBinaryPacker
import com.example.viewer_flutter.renderer.geometry.GlbMatrixMath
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

    val allRefs = mutableListOf<GlbMaterialTierPlanner.PrimRef>()
    val passthrough = mutableListOf<Triple<String, FloatArray, JSONObject>>()

    for (inst in meshInstances) {
      val prims = meshes.optJSONObject(inst.meshIndex)?.optJSONArray("primitives") ?: continue
      for (p in 0 until prims.length()) {
        val prim = prims.optJSONObject(p) ?: continue
        if (prim.has("targets")) return source
        val mode = prim.optInt("mode", 4)
        val attrs = prim.optJSONObject("attributes")
        if (mode != 4 || attrs == null || !attrs.has("POSITION")) {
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
        allRefs.add(GlbMaterialTierPlanner.PrimRef(prim, inst.world, inst.name, prim.optInt("material", -1), idxCount / 3))
      }
    }

    if (allRefs.isEmpty()) return source
    val totalRawPrims = allRefs.size + passthrough.size
    val hasDensePrimitive = allRefs.any { it.triCount >= MIN_DENSE_PRIMITIVE_TRIS }
    if (!hasDensePrimitive && totalRawPrims <= maxDrawCalls / 2 && meshInstances.size <= 8) {
      return source
    }

    val origMaterials = root.optJSONArray("materials") ?: JSONArray()
    val manyTextures = allRefs.asSequence().map { it.srcMatIdx }.distinct().count { id ->
      origMaterials.optJSONObject(id)?.let(GlbTextureAtlas::usesTexture) == true
    } > MAX_INDIVIDUAL_TEXTURES

    val packer = GlbBinaryPacker()
    val atlas = if (manyTextures) GlbTextureAtlas.plan(
      allRefs, root, data, accessors, bufferViews, binStart, binLen, packer,
    ) else null
    val batchableRefs = if (atlas == null) allRefs else allRefs.filter { ref ->
      if (ref.srcMatIdx in atlas.materialIds) return@filter false
      val material = origMaterials.optJSONObject(ref.srcMatIdx)
      // Keep authored texture sets, transforms and shader settings on unsupported materials.
      if (material != null && (GlbTextureAtlas.usesTexture(material) ||
          material.has("extensions") || material.optString("alphaMode", "OPAQUE") != "OPAQUE")) {
        passthrough.add(Triple(ref.hint, ref.world, ref.prim))
        false
      } else true
    }
    val standardBuckets = GlbMaterialTierPlanner.planBuckets(
      allRefs = batchableRefs,
      origMaterials = origMaterials,
      imagesArr = root.optJSONArray("images"),
      texturesArr = root.optJSONArray("textures"),
      bufferViews = bufferViews,
      data = data,
      binStart = binStart,
      maxDrawCalls = (maxDrawCalls - (atlas?.buckets?.size ?: 0)).coerceAtLeast(5),
    )
    val outBuckets = (atlas?.buckets ?: emptyList()) + standardBuckets.values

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
    val totalModelTris = allRefs.sumOf { it.triCount }
    val preparedBuckets = mutableListOf<GlbZFightingResolver.ResolvableBucket>()

    for (bucket in outBuckets) {
      if (bucket.refs.isEmpty()) continue
      val outMatIdx = newMaterials.length()
      if (bucket.anyDoubleSided) {
        bucket.matJson.put("doubleSided", true)
      }
      if (bucket.texCoordIndex != 0) {
        bucket.matJson.optJSONObject("pbrMetallicRoughness")?.optJSONObject("baseColorTexture")?.put("texCoord", 0)
      }
      newMaterials.put(bucket.matJson)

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
      ) ?: continue
      preparedBuckets.add(prepared)
    }

    val zfStats = GlbZFightingResolver.resolveIfNeeded(preparedBuckets)

    for (rb in preparedBuckets) {
      if (rb.indexCount < 3) continue
      val uniqueIdentity = IntArray(rb.vertexCount) { it }
      val primJson = packer.packMeshPrimitive(
        tmpPos = rb.positions,
        tmpNorm = rb.normals,
        tmpUv = rb.uvs,
        uniqueSrc = uniqueIdentity,
        uniqueVerts = rb.vertexCount,
        validIdx = rb.indices,
        validIndexCount = rb.indexCount,
        matIdx = rb.outMatIdx,
        tmpColor = rb.colors,
      )

      totalRawVerts += rb.rawVerts
      totalWeldedVerts += rb.weldedVerts
      totalRawTris += rb.rawTris
      totalValidTris += rb.validTris
      totalFinalTris += rb.indexCount / 3

      val safeName = "LumenBatch_${newMeshes.length()}_${rb.name.replace(Regex("[^A-Za-z0-9_]+"), "_").take(24)}"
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

    if (newMaterials.length() > 0) {
      root.put("materials", newMaterials)
    }

    if (atlas != null) {
      GlbTextureAtlas.compactImages(root, newMaterials)
      if (atlas.buckets.isNotEmpty()) {
        Log.i("LumenSample", "Texture atlas: ${atlas.materialIds.size} materials -> ${atlas.buckets.size} batches, ${atlas.packedImages.size} pages")
      }
    }
    GlbTextureOptimizer.copyAndDownscaleImages(root, data, bufferViews, binStart, atlas?.packedImages.orEmpty()) {
      bytes -> packer.appendAlignedBin(bytes)
    }
    val convertedTrans = if (atlas == null) VisualizationTransmissionSanitizer.sanitizeJson(root) else 0
    if (convertedTrans > 0) {
      Log.i("LumenSample", "Converted $convertedTrans transmissive materials for fast mobile PBR")
    }

    val out = packer.finalizeGlb(root, newMeshes, newNodes, newSceneNodes)
    val elapsedMs = (System.nanoTime() - startNs) / 1_000_000
    Log.i(
      "LumenSample",
      "MinimalBatcher: $totalRawPrims draw calls -> ${newMeshes.length()} draw calls (cap=${maxDrawCalls.coerceIn(5, 64)}), verts $totalRawVerts -> $totalWeldedVerts, tris $totalRawTris -> $totalValidTris -> QEM $totalFinalTris (zFightDupes=${zfStats.removedDuplicates}, zFightShift=${zfStats.shiftedVertices}) in ${elapsedMs}ms",
    )
    return out
  }
}
