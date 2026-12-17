package com.example.viewer_flutter.renderer.geometry

import android.graphics.BitmapFactory
import android.util.Log
import com.example.viewer_flutter.renderer.materials.VisualizationTransmissionSanitizer
import org.json.JSONArray
import org.json.JSONObject
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.Locale
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.roundToInt
import kotlin.math.sqrt

/**
 * Aggressive universal GLB draw-call consolidator designed for arbitrary
 * unoptimized exports from Revit, 3ds Max, SketchUp, Blender, IFC, and Unreal.
 *
 * Reduces thousands of fragmented nodes/meshes/materials down to a strict target
 * budget of 5-30 GPU draw calls by:
 *   1. Flattening hierarchy transforms and accepting all static triangle primitives
 *      (including Floor/Wall/Window/Door/Furniture nodes, TANGENT/COLOR_0/TEXCOORD_1,
 *      and auto-computing missing face normals).
 *   2. Exact + near-identical PBR material deduplication.
 *   3. Consolidating untextured colors/tints into shared Matte/Satin/Metal/Glass/Emissive
 *      PBR buckets using linear `COLOR_0` vertex attributes (`<= 5` draw calls).
 *   4. Folding excess low-triangle textured materials above [maxDrawCalls] into
 *      average-color vertex-baked buckets so total draw calls never explode.
 */
internal object VisualizationGlbBatcher {
  private const val MIN_PRIMITIVES_TO_BATCH = 4
  const val DEFAULT_MAX_DRAW_CALLS = 30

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

    fun accInfo(idx: Int) = GlbBinaryPacker.readAccInfo(accessors, bufferViews, binStart, idx)

    data class PrimRef(
      val prim: JSONObject,
      val world: FloatArray,
      val hint: String,
      val srcMatIdx: Int,
      val triCount: Int,
    )

    val allRefs = mutableListOf<PrimRef>()
    val passthrough = mutableListOf<Triple<String, FloatArray, JSONObject>>()

    for (inst in meshInstances) {
      val prims = meshes.optJSONObject(inst.meshIndex)?.optJSONArray("primitives") ?: continue
      for (p in 0 until prims.length()) {
        val prim = prims.optJSONObject(p) ?: continue
        val mode = prim.optInt("mode", 4)
        val attrs = prim.optJSONObject("attributes")
        if (mode != 4 || attrs == null || !attrs.has("POSITION")) {
          passthrough.add(Triple(inst.name, inst.world, prim))
          continue
        }
        val posAcc = accInfo(attrs.optInt("POSITION", -1)) ?: continue
        val idxIdx = prim.optInt("indices", -1)
        val idxCount = if (idxIdx >= 0) (accInfo(idxIdx)?.count ?: posAcc.count) else posAcc.count
        if (posAcc.count <= 0 || idxCount < 3) continue
        val srcMatIdx = prim.optInt("material", -1)
        allRefs.add(PrimRef(prim, inst.world, inst.name, srcMatIdx, idxCount / 3))
      }
    }

    val totalRawPrims = allRefs.size + passthrough.size
    if (allRefs.size < MIN_PRIMITIVES_TO_BATCH || totalRawPrims <= maxDrawCalls / 2 && meshInstances.size <= 8) {
      return source
    }

    val origMaterials = root.optJSONArray("materials") ?: JSONArray()
    val imagesArr = root.optJSONArray("images")
    val texturesArr = root.optJSONArray("textures")

    data class ParsedMaterial(
      val index: Int,
      val name: String,
      val r: Float,
      val g: Float,
      val b: Float,
      val a: Float,
      val metallic: Float,
      val roughness: Float,
      val alphaMode: String,
      val doubleSided: Boolean,
      val hasTransmission: Boolean,
      val baseColorTex: Int,
      val baseColorTexCoord: Int,
      val normalTex: Int,
      val mrTex: Int,
      val emissiveTex: Int,
      val emissiveStrength: Float,
      val emissiveR: Float,
      val emissiveG: Float,
      val emissiveB: Float,
      val jsonObj: JSONObject?,
    ) {
      val hasAnyTexture: Boolean
        get() = baseColorTex >= 0 || normalTex >= 0 || mrTex >= 0 || emissiveTex >= 0
      val isGlassOrTransparent: Boolean
        get() = alphaMode == "BLEND" || hasTransmission || a < 0.97f
      val isEmissiveOnly: Boolean
        get() = emissiveStrength > 0.05f && baseColorTex < 0 && !isGlassOrTransparent
    }

    fun parseMaterial(idx: Int): ParsedMaterial {
      if (idx !in 0 until origMaterials.length()) {
        return ParsedMaterial(
          index = -1, name = "Lumen_Default",
          r = 0.78f, g = 0.78f, b = 0.76f, a = 1f,
          metallic = 0f, roughness = 0.82f,
          alphaMode = "OPAQUE", doubleSided = false, hasTransmission = false,
          baseColorTex = -1, baseColorTexCoord = 0, normalTex = -1, mrTex = -1, emissiveTex = -1,
          emissiveStrength = 0f, emissiveR = 0f, emissiveG = 0f, emissiveB = 0f,
          jsonObj = null,
        )
      }
      val m = origMaterials.getJSONObject(idx)
      val pbr = m.optJSONObject("pbrMetallicRoughness")
      val cf = pbr?.optJSONArray("baseColorFactor")
      val r = cf?.optDouble(0, 1.0)?.toFloat() ?: 1f
      val g = cf?.optDouble(1, 1.0)?.toFloat() ?: 1f
      val b = cf?.optDouble(2, 1.0)?.toFloat() ?: 1f
      val a = cf?.optDouble(3, 1.0)?.toFloat() ?: 1f
      val metallic = pbr?.optDouble("metallicFactor", 1.0)?.toFloat() ?: 0f
      val roughness = pbr?.optDouble("roughnessFactor", 1.0)?.toFloat() ?: 0.8f
      val alphaMode = m.optString("alphaMode", "OPAQUE")
      val doubleSided = m.optBoolean("doubleSided", false)
      val transExt = m.optJSONObject("extensions")?.optJSONObject("KHR_materials_transmission")
      val hasTransmission = (transExt?.optDouble("transmissionFactor", 0.0) ?: 0.0) > 0.02

      val bcTexObj = pbr?.optJSONObject("baseColorTexture")
      val baseColorTex = bcTexObj?.optInt("index", -1) ?: -1
      val baseColorTexCoord = bcTexObj?.optInt("texCoord", 0) ?: 0
      val normalTex = m.optJSONObject("normalTexture")?.optInt("index", -1) ?: -1
      val mrTex = pbr?.optJSONObject("metallicRoughnessTexture")?.optInt("index", -1) ?: -1
      val emTex = m.optJSONObject("emissiveTexture")?.optInt("index", -1) ?: -1

      val ef = m.optJSONArray("emissiveFactor")
      val er = ef?.optDouble(0, 0.0)?.toFloat() ?: 0f
      val eg = ef?.optDouble(1, 0.0)?.toFloat() ?: 0f
      val eb = ef?.optDouble(2, 0.0)?.toFloat() ?: 0f
      val emStrength = max(er, max(eg, eb))

      return ParsedMaterial(
        index = idx,
        name = m.optString("name", "Mat_$idx"),
        r = r, g = g, b = b, a = a,
        metallic = metallic,
        roughness = roughness,
        alphaMode = alphaMode,
        doubleSided = doubleSided,
        hasTransmission = hasTransmission,
        baseColorTex = baseColorTex,
        baseColorTexCoord = baseColorTexCoord,
        normalTex = normalTex,
        mrTex = mrTex,
        emissiveTex = emTex,
        emissiveStrength = emStrength,
        emissiveR = er,
        emissiveG = eg,
        emissiveB = eb,
        jsonObj = m,
      )
    }

    val usedMatIds = allRefs.map { it.srcMatIdx }.toSet()
    val parsedById = usedMatIds.associateWith { parseMaterial(it) }

    // Count triangles per original material so we preserve hero textures over tiny props.
    val trisByMat = mutableMapOf<Int, Int>()
    for (ref in allRefs) {
      trisByMat[ref.srcMatIdx] = (trisByMat[ref.srcMatIdx] ?: 0) + ref.triCount
    }

    // Group identical/near-identical exact materials first.
    val exactSigToBucket = linkedMapOf<String, Int>()
    val matToExactBucket = mutableMapOf<Int, Int>()
    for (matId in usedMatIds) {
      val pm = parsedById[matId]!!
      val sig = if (!pm.hasAnyTexture) {
        "U|${pm.alphaMode}|${pm.doubleSided}|" +
          "${(pm.r * 64).roundToInt()}:${(pm.g * 64).roundToInt()}:${(pm.b * 64).roundToInt()}:${(pm.a * 64).roundToInt()}|" +
          "${(pm.roughness * 16).roundToInt()}:${(pm.metallic * 16).roundToInt()}"
      } else {
        "T|${pm.baseColorTex}|${pm.normalTex}|${pm.mrTex}|${pm.emissiveTex}|${pm.alphaMode}|${pm.doubleSided}|" +
          "${(pm.r * 32).roundToInt()}:${(pm.g * 32).roundToInt()}:${(pm.b * 32).roundToInt()}|" +
          "${(pm.roughness * 12).roundToInt()}:${(pm.metallic * 12).roundToInt()}"
      }
      val bucket = exactSigToBucket.getOrPut(sig) { exactSigToBucket.size }
      matToExactBucket[matId] = bucket
    }

    // Determine consolidation strategy:
    // If exact deduplicated draw calls already <= 12, keep original PBR materials verbatim!
    // Otherwise aggressively consolidate untextured colors via COLOR_0 tiers and merge excess textures <= maxDrawCalls.
    val targetCap = maxDrawCalls.coerceIn(5, 64)
    val useAggressiveTierBake = exactSigToBucket.size > 12

    data class OutputBucket(
      val key: String,
      val name: String,
      val matJson: JSONObject,
      val bakeVertexColor: Boolean,
      val texCoordIndex: Int,
      val refs: MutableList<PrimRef> = mutableListOf(),
      val overrideColorPerRef: MutableMap<PrimRef, FloatArray> = HashMap(),
      var anyDoubleSided: Boolean = false,
      var totalTris: Int = 0,
    )

    val outBuckets = linkedMapOf<String, OutputBucket>()
    val avgTexColorCache = mutableMapOf<Int, FloatArray>()

    fun sampleAverageTextureLinearRgba(texIdx: Int): FloatArray {
      avgTexColorCache[texIdx]?.let { return it }
      val fallback = floatArrayOf(0.75f, 0.75f, 0.75f, 1.0f)
      if (texIdx < 0 || texturesArr == null || imagesArr == null || texIdx >= texturesArr.length()) {
        avgTexColorCache[texIdx] = fallback
        return fallback
      }
      val imgIdx = texturesArr.optJSONObject(texIdx)?.optInt("source", -1) ?: -1
      if (imgIdx < 0 || imgIdx >= imagesArr.length()) {
        avgTexColorCache[texIdx] = fallback
        return fallback
      }
      val bvIdx = imagesArr.optJSONObject(imgIdx)?.optInt("bufferView", -1) ?: -1
      if (bvIdx !in 0 until bufferViews.length()) {
        avgTexColorCache[texIdx] = fallback
        return fallback
      }
      val sampled = runCatching {
        val bv = bufferViews.getJSONObject(bvIdx)
        val off = binStart + bv.optInt("byteOffset", 0)
        val len = bv.optInt("byteLength", 0)
        if (len <= 0 || off + len > data.limit()) return@runCatching fallback
        val raw = ByteArray(len)
        val dup = data.duplicate()
        dup.position(off)
        dup.get(raw)
        val opts = BitmapFactory.Options().apply { inSampleSize = 16 }
        val bmp = BitmapFactory.decodeByteArray(raw, 0, len, opts) ?: return@runCatching fallback
        val w = bmp.width
        val h = bmp.height
        if (w <= 0 || h <= 0) {
          bmp.recycle()
          return@runCatching fallback
        }
        var sumR = 0.0; var sumG = 0.0; var sumB = 0.0; var sumA = 0.0
        var count = 0
        val stepX = max(1, w / 8)
        val stepY = max(1, h / 8)
        for (y in 0 until h step stepY) {
          for (x in 0 until w step stepX) {
            val px = bmp.getPixel(x, y)
            sumR += ((px ushr 16) and 0xFF) / 255.0
            sumG += ((px ushr 8) and 0xFF) / 255.0
            sumB += (px and 0xFF) / 255.0
            sumA += ((px ushr 24) and 0xFF) / 255.0
            count++
          }
        }
        bmp.recycle()
        if (count == 0) fallback else floatArrayOf(
          Math.pow(sumR / count, 2.2).toFloat(),
          Math.pow(sumG / count, 2.2).toFloat(),
          Math.pow(sumB / count, 2.2).toFloat(),
          (sumA / count).toFloat(),
        )
      }.getOrElse { fallback }
      avgTexColorCache[texIdx] = sampled
      return sampled
    }

    fun makeTierMaterialJson(tierName: String, rough: Float, metal: Float, alphaMode: String, doubleSided: Boolean, emissive: Boolean = false): JSONObject {
      val pbr = JSONObject()
        .put("baseColorFactor", JSONArray().put(1.0).put(1.0).put(1.0).put(1.0))
        .put("metallicFactor", metal.toDouble())
        .put("roughnessFactor", rough.toDouble())
      val m = JSONObject()
        .put("name", tierName)
        .put("pbrMetallicRoughness", pbr)
        .put("alphaMode", alphaMode)
        .put("doubleSided", doubleSided)
      if (emissive) {
        m.put("emissiveFactor", JSONArray().put(1.0).put(0.95).put(0.85))
      }
      return m
    }

    if (!useAggressiveTierBake) {
      // Exact dedup already gives <= 12 draw calls: keep exact source material JSON cleanly.
      val repMatForExact = mutableMapOf<Int, ParsedMaterial>()
      for ((matId, eb) in matToExactBucket) {
        repMatForExact.putIfAbsent(eb, parsedById[matId]!!)
      }
      for (ref in allRefs) {
        val eb = matToExactBucket[ref.srcMatIdx]!!
        val rep = repMatForExact[eb]!!
        val key = "EXACT_$eb"
        val bucket = outBuckets.getOrPut(key) {
          val matJson = rep.jsonObj?.let { JSONObject(it.toString()) }
            ?: makeTierMaterialJson(rep.name, rep.roughness, rep.metallic, rep.alphaMode, rep.doubleSided)
          OutputBucket(
            key = key,
            name = rep.name,
            matJson = matJson,
            bakeVertexColor = false,
            texCoordIndex = rep.baseColorTexCoord,
          )
        }
        bucket.refs.add(ref)
        bucket.totalTris += ref.triCount
        if (rep.doubleSided) bucket.anyDoubleSided = true
      }
    } else {
      // Step 1: Identify textured groups deduplicated across (textures, alphaMode, rough/metal tiers)
      val texGroups = linkedMapOf<String, MutableList<ParsedMaterial>>()
      val texGroupTris = linkedMapOf<String, Int>()
      val untexturedIds = mutableListOf<Int>()

      for (matId in usedMatIds) {
        val pm = parsedById[matId]!!
        if (!pm.hasAnyTexture) {
          untexturedIds.add(matId)
        } else {
          val rBucket = (pm.roughness * 4f).roundToInt()
          val mBucket = if (pm.metallic > 0.45f) 1 else 0
          val gKey = "TEX|${pm.baseColorTex}|${pm.normalTex}|${pm.mrTex}|${pm.emissiveTex}|${pm.alphaMode}|$rBucket|$mBucket"
          texGroups.getOrPut(gKey) { mutableListOf() }.add(pm)
          texGroupTris[gKey] = (texGroupTris[gKey] ?: 0) + (trisByMat[matId] ?: 0)
        }
      }

      // Reserve up to 5 slots for untextured consolidated tiers (Matte, Satin, Metal, Glass, Emissive).
      val maxTexSlots = max(2, targetCap - 5)
      val sortedTexKeys = texGroups.keys.sortedByDescending { texGroupTris[it] ?: 0 }
      val keptTexKeys = sortedTexKeys.take(maxTexSlots).toSet()

      val matMapping = mutableMapOf<Int, Pair<String, FloatArray?>>() // matId -> (bucketKey, bakedRgbaOverride?)

      for (gKey in keptTexKeys) {
        val groupMats = texGroups[gKey]!!
        val rep = groupMats.maxByOrNull { trisByMat[it.index] ?: 0 }!!
        val needTintBake = groupMats.size > 1 && groupMats.any {
          abs(it.r - rep.r) > 0.03f || abs(it.g - rep.g) > 0.03f || abs(it.b - rep.b) > 0.03f || abs(it.a - rep.a) > 0.03f
        }
        val bucketKey = gKey
        val matJson = rep.jsonObj?.let { JSONObject(it.toString()) }
          ?: makeTierMaterialJson(rep.name, rep.roughness, rep.metallic, rep.alphaMode, rep.doubleSided)
        if (needTintBake) {
          val pbr = matJson.optJSONObject("pbrMetallicRoughness") ?: JSONObject().also { matJson.put("pbrMetallicRoughness", it) }
          pbr.put("baseColorFactor", JSONArray().put(1.0).put(1.0).put(1.0).put(1.0))
        }
        outBuckets[bucketKey] = OutputBucket(
          key = bucketKey,
          name = rep.name,
          matJson = matJson,
          bakeVertexColor = needTintBake,
          texCoordIndex = rep.baseColorTexCoord,
        )
        for (pm in groupMats) {
          matMapping[pm.index] = bucketKey to (if (needTintBake) floatArrayOf(pm.r, pm.g, pm.b, pm.a) else null)
        }
      }

      // Fold any excess minor textured groups + all untextured materials into <= 5 PBR vertex-color tiers!
      fun tierFor(pm: ParsedMaterial, forceFoldedTex: Boolean): Pair<String, FloatArray> {
        val baseRgba = if (forceFoldedTex && pm.baseColorTex >= 0) {
          val avg = sampleAverageTextureLinearRgba(pm.baseColorTex)
          floatArrayOf(
            (avg[0] * pm.r).coerceIn(0f, 1f),
            (avg[1] * pm.g).coerceIn(0f, 1f),
            (avg[2] * pm.b).coerceIn(0f, 1f),
            (avg[3] * pm.a).coerceIn(0f, 1f),
          )
        } else {
          floatArrayOf(pm.r, pm.g, pm.b, pm.a)
        }

        return when {
          pm.isGlassOrTransparent -> "TIER_GLASS" to baseRgba
          pm.isEmissiveOnly -> "TIER_EMISSIVE" to floatArrayOf(pm.emissiveR, pm.emissiveG, pm.emissiveB, 1f)
          pm.metallic >= 0.45f -> "TIER_METAL" to baseRgba
          pm.roughness <= 0.50f -> "TIER_SATIN" to baseRgba
          else -> "TIER_MATTE" to baseRgba
        }
      }

      fun getOrCreateTierBucket(tierKey: String): OutputBucket {
        return outBuckets.getOrPut(tierKey) {
          val (name, json, ds) = when (tierKey) {
            "TIER_GLASS" -> Triple(
              "Lumen_Unified_Glass",
              makeTierMaterialJson("Lumen_Unified_Glass", 0.08f, 0.05f, "BLEND", true),
              true,
            )
            "TIER_EMISSIVE" -> Triple(
              "Lumen_Unified_Emissive",
              makeTierMaterialJson("Lumen_Unified_Emissive", 0.35f, 0.0f, "OPAQUE", false, emissive = true),
              false,
            )
            "TIER_METAL" -> Triple(
              "Lumen_Unified_Metal",
              makeTierMaterialJson("Lumen_Unified_Metal", 0.26f, 0.88f, "OPAQUE", false),
              false,
            )
            "TIER_SATIN" -> Triple(
              "Lumen_Unified_Satin",
              makeTierMaterialJson("Lumen_Unified_Satin", 0.38f, 0.08f, "OPAQUE", false),
              false,
            )
            else -> Triple(
              "Lumen_Unified_Matte",
              makeTierMaterialJson("Lumen_Unified_Matte", 0.85f, 0.0f, "OPAQUE", false),
              false,
            )
          }
          OutputBucket(
            key = tierKey,
            name = name,
            matJson = json,
            bakeVertexColor = true,
            texCoordIndex = 0,
            anyDoubleSided = ds,
          )
        }
      }

      for (gKey in sortedTexKeys) {
        if (gKey in keptTexKeys) continue
        for (pm in texGroups[gKey]!!) {
          val (tierKey, rgba) = tierFor(pm, forceFoldedTex = true)
          getOrCreateTierBucket(tierKey)
          matMapping[pm.index] = tierKey to rgba
        }
      }

      for (matId in untexturedIds) {
        val pm = parsedById[matId]!!
        val (tierKey, rgba) = tierFor(pm, forceFoldedTex = false)
        getOrCreateTierBucket(tierKey)
        matMapping[matId] = tierKey to rgba
      }

      for (ref in allRefs) {
        val (bKey, rgba) = matMapping[ref.srcMatIdx]!!
        val bucket = outBuckets[bKey]!!
        bucket.refs.add(ref)
        bucket.totalTris += ref.triCount
        if (rgba != null) {
          bucket.overrideColorPerRef[ref] = rgba
        }
        val pm = parsedById[ref.srcMatIdx]
        if (pm?.doubleSided == true) bucket.anyDoubleSided = true
      }
    }

    val packer = GlbBinaryPacker()
    GlbTextureOptimizer.copyAndDownscaleImages(root, data, bufferViews, binStart) { bytes ->
      packer.appendAlignedBin(bytes)
    }

    val newMaterials = JSONArray()
    val newMeshes = JSONArray()
    val newNodes = JSONArray()
    val newSceneNodes = JSONArray()

    // Emit any non-triangle passthrough (lines/points) cleanly.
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
        val mIdx = newMaterials.length()
        newMaterials.put(JSONObject(origMaterials.getJSONObject(origMat).toString()))
        cloned.put("material", mIdx)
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

    for (bucket in outBuckets.values) {
      if (bucket.refs.isEmpty()) continue

      var totalVerts = 0
      var totalIndices = 0
      var anyHasUv = false
      var anyHasColor = bucket.bakeVertexColor
      val uvAttrName = if (bucket.texCoordIndex == 1) "TEXCOORD_1" else "TEXCOORD_0"

      for (ref in bucket.refs) {
        val attrs = ref.prim.getJSONObject("attributes")
        val posAcc = accInfo(attrs.optInt("POSITION", -1)) ?: return source
        totalVerts += posAcc.count
        if (attrs.has(uvAttrName) || attrs.has("TEXCOORD_0")) anyHasUv = true
        if (attrs.has("COLOR_0")) anyHasColor = true
        val idxAccIdx = ref.prim.optInt("indices", -1)
        totalIndices += if (idxAccIdx >= 0) {
          (accInfo(idxAccIdx) ?: return source).count
        } else {
          posAcc.count
        }
      }
      if (totalVerts == 0 || totalIndices < 3) continue

      val tmpPos = FloatArray(totalVerts * 3)
      val tmpNorm = FloatArray(totalVerts * 3)
      val tmpUv = if (anyHasUv) FloatArray(totalVerts * 2) else null
      val tmpColor = if (anyHasColor) FloatArray(totalVerts * 4) else null
      val tmpIdx = IntArray(totalIndices)

      var vertexBase = 0
      var indexCursor = 0

      for (ref in bucket.refs) {
        val attrs = ref.prim.getJSONObject("attributes")
        val posAcc = accInfo(attrs.getInt("POSITION"))!!
        val normAcc = accInfo(attrs.optInt("NORMAL", -1))
        val uvAcc = if (tmpUv != null) {
          accInfo(attrs.optInt(uvAttrName, -1)) ?: accInfo(attrs.optInt("TEXCOORD_0", -1))
        } else null
        val colAcc = if (tmpColor != null) accInfo(attrs.optInt("COLOR_0", -1)) else null

        val m = ref.world
        val nm = GlbMatrixMath.normalMatrix3(m)
        val tintRgba = bucket.overrideColorPerRef[ref] ?: floatArrayOf(1f, 1f, 1f, 1f)

        for (v in 0 until posAcc.count) {
          val vi = vertexBase + v
          val pOff = posAcc.offset + v * posAcc.stride
          val lx = data.getFloat(pOff)
          val ly = data.getFloat(pOff + 4)
          val lz = data.getFloat(pOff + 8)
          tmpPos[vi * 3] = m[0] * lx + m[4] * ly + m[8] * lz + m[12]
          tmpPos[vi * 3 + 1] = m[1] * lx + m[5] * ly + m[9] * lz + m[13]
          tmpPos[vi * 3 + 2] = m[2] * lx + m[6] * ly + m[10] * lz + m[14]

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

          if (tmpColor != null) {
            if (colAcc != null) {
              val cOff = colAcc.offset + v * colAcc.stride
              val has4 = colAcc.type == "VEC4"
              var cr = 1f; var cg = 1f; var cb = 1f; var ca = 1f
              when (colAcc.compType) {
                5126 -> {
                  cr = data.getFloat(cOff); cg = data.getFloat(cOff + 4); cb = data.getFloat(cOff + 8)
                  if (has4) ca = data.getFloat(cOff + 12)
                }
                5121 -> {
                  cr = (data.get(cOff).toInt() and 0xFF) / 255f
                  cg = (data.get(cOff + 1).toInt() and 0xFF) / 255f
                  cb = (data.get(cOff + 2).toInt() and 0xFF) / 255f
                  if (has4) ca = (data.get(cOff + 3).toInt() and 0xFF) / 255f
                }
                5123 -> {
                  cr = (data.getShort(cOff).toInt() and 0xFFFF) / 65535f
                  cg = (data.getShort(cOff + 2).toInt() and 0xFFFF) / 65535f
                  cb = (data.getShort(cOff + 4).toInt() and 0xFFFF) / 65535f
                  if (has4) ca = (data.getShort(cOff + 6).toInt() and 0xFFFF) / 65535f
                }
              }
              tmpColor[vi * 4] = (cr * tintRgba[0]).coerceIn(0f, 1f)
              tmpColor[vi * 4 + 1] = (cg * tintRgba[1]).coerceIn(0f, 1f)
              tmpColor[vi * 4 + 2] = (cb * tintRgba[2]).coerceIn(0f, 1f)
              tmpColor[vi * 4 + 3] = (ca * tintRgba[3]).coerceIn(0f, 1f)
            } else {
              tmpColor[vi * 4] = tintRgba[0]
              tmpColor[vi * 4 + 1] = tintRgba[1]
              tmpColor[vi * 4 + 2] = tintRgba[2]
              tmpColor[vi * 4 + 3] = tintRgba[3]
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

        // Compute weighted vertex normals for any primitive exported without NORMAL.
        if (normAcc == null) {
          var t = startIdx
          while (t + 2 < indexCursor) {
            val i0 = tmpIdx[t] * 3
            val i1 = tmpIdx[t + 1] * 3
            val i2 = tmpIdx[t + 2] * 3
            val ax = tmpPos[i1] - tmpPos[i0]
            val ay = tmpPos[i1 + 1] - tmpPos[i0 + 1]
            val az = tmpPos[i1 + 2] - tmpPos[i0 + 2]
            val bx = tmpPos[i2] - tmpPos[i0]
            val by = tmpPos[i2 + 1] - tmpPos[i0 + 1]
            val bz = tmpPos[i2 + 2] - tmpPos[i0 + 2]
            val nx = ay * bz - az * by
            val ny = az * bx - ax * bz
            val nz = ax * by - ay * bx
            tmpNorm[i0] += nx; tmpNorm[i0 + 1] += ny; tmpNorm[i0 + 2] += nz
            tmpNorm[i1] += nx; tmpNorm[i1 + 1] += ny; tmpNorm[i1 + 2] += nz
            tmpNorm[i2] += nx; tmpNorm[i2 + 1] += ny; tmpNorm[i2 + 2] += nz
            t += 3
          }
          for (v in 0 until posAcc.count) {
            val off = (vertexBase + v) * 3
            val nx = tmpNorm[off]; val ny = tmpNorm[off + 1]; val nz = tmpNorm[off + 2]
            val len = sqrt(nx * nx + ny * ny + nz * nz)
            if (len > 1e-6f) {
              tmpNorm[off] = nx / len; tmpNorm[off + 1] = ny / len; tmpNorm[off + 2] = nz / len
            } else {
              tmpNorm[off] = 0f; tmpNorm[off + 1] = 1f; tmpNorm[off + 2] = 0f
            }
          }
        }

        vertexBase += posAcc.count
      }

      val welded = MeshVertexOptimizer.weldAndFilterTriangles(
        positions = tmpPos,
        normals = tmpNorm,
        uvs = tmpUv,
        indices = tmpIdx,
        vertexCount = totalVerts,
        indexCount = totalIndices,
        clusterDense = false,
        colors = tmpColor,
      )
      val validIndexCount = welded.validIndexCount
      if (validIndexCount == 0) continue

      totalRawVerts += totalVerts
      totalWeldedVerts += welded.uniqueVerts
      totalRawTris += totalIndices / 3
      val preQemTris = validIndexCount / 3
      totalValidTris += preQemTris

      val outMatIdx = newMaterials.length()
      if (bucket.anyDoubleSided) {
        bucket.matJson.put("doubleSided", true)
      }
      // Update texCoord references to 0 because all kept diffuse UVs were packed into TEXCOORD_0.
      if (bucket.texCoordIndex != 0) {
        bucket.matJson.optJSONObject("pbrMetallicRoughness")?.optJSONObject("baseColorTexture")?.put("texCoord", 0)
      }
      newMaterials.put(bucket.matJson)

      var finalPos = tmpPos
      var finalNorm = tmpNorm
      var finalUv = tmpUv
      var finalColor = tmpColor
      var finalUniqueSrc = welded.uniqueSrc
      var finalUniqueVerts = welded.uniqueVerts
      var finalIndices = welded.validIndices
      var finalIndexCount = validIndexCount

      // Run native C++ Edge-Preserving QEM Decimation & Tiny-Island Cleanup when beneficial.
      if (LumenMeshOptimizer.isAvailable && preQemTris >= 2500) {
        val uvCount = welded.uniqueVerts
        val compactPos = FloatArray(uvCount * 3)
        val compactNorm = FloatArray(uvCount * 3)
        val compactUv = if (tmpUv != null) FloatArray(uvCount * 2) else null
        val compactCol = if (tmpColor != null) FloatArray(uvCount * 4) else null
        for (u in 0 until uvCount) {
          val sv = welded.uniqueSrc[u]
          compactPos[u * 3] = tmpPos[sv * 3]
          compactPos[u * 3 + 1] = tmpPos[sv * 3 + 1]
          compactPos[u * 3 + 2] = tmpPos[sv * 3 + 2]
          compactNorm[u * 3] = tmpNorm[sv * 3]
          compactNorm[u * 3 + 1] = tmpNorm[sv * 3 + 1]
          compactNorm[u * 3 + 2] = tmpNorm[sv * 3 + 2]
          if (compactUv != null && tmpUv != null) {
            compactUv[u * 2] = tmpUv[sv * 2]
            compactUv[u * 2 + 1] = tmpUv[sv * 2 + 1]
          }
          if (compactCol != null && tmpColor != null) {
            compactCol[u * 4] = tmpColor[sv * 4]
            compactCol[u * 4 + 1] = tmpColor[sv * 4 + 1]
            compactCol[u * 4 + 2] = tmpColor[sv * 4 + 2]
            compactCol[u * 4 + 3] = tmpColor[sv * 4 + 3]
          }
        }
        val (targetRatio, maxErr, minIsland) = when {
          totalModelTris >= 2_500_000 -> Triple(0.28f, 0.010f, 0.045f)
          totalModelTris >= 700_000 -> Triple(0.35f, 0.006f, 0.030f)
          totalModelTris >= 180_000 -> Triple(0.58f, 0.004f, 0.0f)
          else -> Triple(0.78f, 0.0015f, 0.0f)
        }
        val dec = LumenMeshOptimizer.decimateIfBeneficial(
          positions = compactPos,
          normals = compactNorm,
          uvs = compactUv,
          colors = compactCol,
          indices = welded.validIndices,
          vertexCount = uvCount,
          indexCount = validIndexCount,
          targetRatio = targetRatio,
          maxErrorMeters = maxErr,
          minIslandMeters = minIsland,
        )
        if (dec != null) {
          finalPos = dec.positions
          finalNorm = dec.normals
          finalUv = dec.uvs
          finalColor = dec.colors
          finalUniqueVerts = dec.vertexCount
          finalUniqueSrc = IntArray(dec.vertexCount) { it }
          finalIndices = dec.indices
          finalIndexCount = dec.indexCount
        }
      }
      totalFinalTris += finalIndexCount / 3

      val newPrim = packer.packMeshPrimitive(
        tmpPos = finalPos,
        tmpNorm = finalNorm,
        tmpUv = finalUv,
        uniqueSrc = finalUniqueSrc,
        uniqueVerts = finalUniqueVerts,
        validIdx = finalIndices,
        validIndexCount = finalIndexCount,
        matIdx = outMatIdx,
        tmpColor = finalColor,
      )

      val safeName = "LumenBatch_${newMeshes.length()}_${bucket.name.replace(Regex("[^A-Za-z0-9_]+"), "_").take(24)}"
      val meshIdx = newMeshes.length()
      newMeshes.put(
        JSONObject()
          .put("name", safeName)
          .put("primitives", JSONArray().put(newPrim)),
      )
      val nodeIdx = newNodes.length()
      newNodes.put(
        JSONObject()
          .put("name", safeName)
          .put("mesh", meshIdx),
      )
      newSceneNodes.put(nodeIdx)
    }

    if (newMaterials.length() > 0) {
      root.put("materials", newMaterials)
    }

    val convertedTrans = VisualizationTransmissionSanitizer.sanitizeJson(root)
    if (convertedTrans > 0) {
      Log.i("LumenSample", "Converted $convertedTrans transmissive materials for fast mobile PBR")
    }

    val out = packer.finalizeGlb(root, newMeshes, newNodes, newSceneNodes)
    val elapsedMs = (System.nanoTime() - startNs) / 1_000_000
    Log.i(
      "LumenSample",
      "MinimalBatcher: $totalRawPrims draw calls -> ${newMeshes.length()} draw calls (cap=$targetCap), verts $totalRawVerts -> $totalWeldedVerts, tris $totalRawTris -> $totalValidTris -> QEM $totalFinalTris in ${elapsedMs}ms",
    )
    return out
  }
}
