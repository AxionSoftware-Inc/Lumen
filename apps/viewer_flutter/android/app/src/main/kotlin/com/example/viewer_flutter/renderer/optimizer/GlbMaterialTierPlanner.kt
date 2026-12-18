package com.example.viewer_flutter.renderer.optimizer

import android.graphics.BitmapFactory
import org.json.JSONArray
import org.json.JSONObject
import java.nio.ByteBuffer
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.roundToInt

/**
 * Analyzes glTF PBR materials across an arbitrary imported model, deduplicates
 * identical/near-identical materials, allocates hero texture slots within a fixed
 * GPU draw-call cap, and folds remaining untextured or minor materials into shared
 * vertex-colored PBR tiers (`Matte`, `Satin`, `Metal`, `Glass`, `Emissive`).
 */
internal object GlbMaterialTierPlanner {
  data class PrimRef(
    val prim: JSONObject,
    val world: FloatArray,
    val hint: String,
    val srcMatIdx: Int,
    val triCount: Int,
  )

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
      get() = alphaMode == "BLEND" || hasTransmission || a < 0.97f ||
        name.contains("glass", ignoreCase = true) || name.contains("oyna", ignoreCase = true)
    val isWater: Boolean
      get() = name.contains("water", ignoreCase = true) || name.contains("seawater", ignoreCase = true) ||
        name.contains("poolwater", ignoreCase = true) || name.contains("ocean", ignoreCase = true)
    val isEmissiveOnly: Boolean
      get() = emissiveStrength > 0.05f && baseColorTex < 0 && !isGlassOrTransparent && !isWater
  }

  data class OutputBucket(
    val key: String,
    val name: String,
    val matJson: JSONObject,
    val bakeVertexColor: Boolean,
    val texCoordIndex: Int,
    val refs: MutableList<PrimRef> = mutableListOf(),
    val atlasRegions: MutableMap<Int, GlbTextureAtlas.Region> = HashMap(),
    val overrideColorPerRef: MutableMap<PrimRef, FloatArray> = HashMap(),
    var anyDoubleSided: Boolean = false,
    var totalTris: Int = 0,
  )

  fun planBuckets(
    allRefs: List<PrimRef>,
    origMaterials: JSONArray,
    imagesArr: JSONArray?,
    texturesArr: JSONArray?,
    bufferViews: JSONArray,
    data: ByteBuffer,
    binStart: Int,
    maxDrawCalls: Int,
  ): LinkedHashMap<String, OutputBucket> {
    val usedMatIds = allRefs.map { it.srcMatIdx }.toSet()
    val parsedById = usedMatIds.associateWith { parseMaterial(origMaterials, it) }

    val trisByMat = HashMap<Int, Int>(usedMatIds.size)
    for (ref in allRefs) {
      trisByMat[ref.srcMatIdx] = (trisByMat[ref.srcMatIdx] ?: 0) + ref.triCount
    }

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

    val targetCap = maxDrawCalls.coerceIn(5, 64)
    val useAggressiveTierBake = exactSigToBucket.size > targetCap
    val outBuckets = linkedMapOf<String, OutputBucket>()

    if (!useAggressiveTierBake) {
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
      return outBuckets
    }

    val avgTexColorCache = mutableMapOf<Int, FloatArray>()
    fun sampleAvgTex(texIdx: Int): FloatArray =
      avgTexColorCache.getOrPut(texIdx) {
        sampleAverageTextureLinearRgba(texIdx, texturesArr, imagesArr, bufferViews, data, binStart)
      }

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

    // Preserve real PBR textures instead of stripping them to flat solid tiers;
    // even compact LOD1 proxies keep up to 12 textured slots so twin buildings match LOD0.
    val sortedTexKeys = texGroups.keys.sortedByDescending { texGroupTris[it] ?: 0 }
    val maxTexSlots = if (targetCap <= 10) {
      minOf(sortedTexKeys.size, 12)
    } else {
      max(targetCap - 5, minOf(sortedTexKeys.size, 48))
    }
    val keptTexKeys = sortedTexKeys.take(maxTexSlots).toSet()
    val matMapping = mutableMapOf<Int, Pair<String, FloatArray?>>()

    for (gKey in keptTexKeys) {
      val groupMats = texGroups[gKey]!!
      val rep = groupMats.maxByOrNull { trisByMat[it.index] ?: 0 }!!
      val needTintBake = groupMats.size > 1 && groupMats.any {
        abs(it.r - rep.r) > 0.03f || abs(it.g - rep.g) > 0.03f || abs(it.b - rep.b) > 0.03f || abs(it.a - rep.a) > 0.03f
      }
      val matJson = rep.jsonObj?.let { JSONObject(it.toString()) }
        ?: makeTierMaterialJson(rep.name, rep.roughness, rep.metallic, rep.alphaMode, rep.doubleSided)
      if (needTintBake) {
        val pbr = matJson.optJSONObject("pbrMetallicRoughness") ?: JSONObject().also { matJson.put("pbrMetallicRoughness", it) }
        pbr.put("baseColorFactor", JSONArray().put(1.0).put(1.0).put(1.0).put(1.0))
      }
      outBuckets[gKey] = OutputBucket(
        key = gKey,
        name = rep.name,
        matJson = matJson,
        bakeVertexColor = needTintBake,
        texCoordIndex = rep.baseColorTexCoord,
      )
      for (pm in groupMats) {
        matMapping[pm.index] = gKey to (if (needTintBake) floatArrayOf(pm.r, pm.g, pm.b, pm.a) else null)
      }
    }

    fun tierFor(pm: ParsedMaterial, forceFoldedTex: Boolean): Pair<String, FloatArray> {
      val baseRgba = if (forceFoldedTex && pm.baseColorTex >= 0) {
        val avg = sampleAvgTex(pm.baseColorTex)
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
        pm.isWater -> "TIER_WATER" to baseRgba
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
          "TIER_WATER" -> Triple("Lumen_Unified_Water", makeTierMaterialJson("Lumen_Unified_Water", 0.05f, 0.0f, "OPAQUE", false), false)
          "TIER_GLASS" -> Triple("Lumen_Unified_Glass", makeTierMaterialJson("Lumen_Unified_Glass", 0.08f, 0.05f, "BLEND", true), true)
          "TIER_EMISSIVE" -> Triple("Lumen_Unified_Emissive", makeTierMaterialJson("Lumen_Unified_Emissive", 0.35f, 0.0f, "OPAQUE", false, emissive = true), false)
          "TIER_METAL" -> Triple("Lumen_Unified_Metal", makeTierMaterialJson("Lumen_Unified_Metal", 0.26f, 0.88f, "OPAQUE", false), false)
          "TIER_SATIN" -> Triple("Lumen_Unified_Satin", makeTierMaterialJson("Lumen_Unified_Satin", 0.38f, 0.08f, "OPAQUE", false), false)
          else -> Triple("Lumen_Unified_Matte", makeTierMaterialJson("Lumen_Unified_Matte", 0.85f, 0.0f, "OPAQUE", false), false)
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
      if (rgba != null) bucket.overrideColorPerRef[ref] = rgba
      if (parsedById[ref.srcMatIdx]?.doubleSided == true) bucket.anyDoubleSided = true
    }

    return outBuckets
  }

  private fun parseMaterial(origMaterials: JSONArray, idx: Int): ParsedMaterial {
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

  private fun sampleAverageTextureLinearRgba(
    texIdx: Int,
    texturesArr: JSONArray?,
    imagesArr: JSONArray?,
    bufferViews: JSONArray,
    data: ByteBuffer,
    binStart: Int,
  ): FloatArray {
    val fallback = floatArrayOf(0.75f, 0.75f, 0.75f, 1.0f)
    if (texIdx < 0 || texturesArr == null || imagesArr == null || texIdx >= texturesArr.length()) return fallback
    val imgIdx = texturesArr.optJSONObject(texIdx)?.optInt("source", -1) ?: -1
    if (imgIdx < 0 || imgIdx >= imagesArr.length()) return fallback
    val bvIdx = imagesArr.optJSONObject(imgIdx)?.optInt("bufferView", -1) ?: -1
    if (bvIdx !in 0 until bufferViews.length()) return fallback
    return runCatching {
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
  }

  fun makeTierMaterialJson(
    tierName: String,
    rough: Float,
    metal: Float,
    alphaMode: String,
    doubleSided: Boolean,
    emissive: Boolean = false,
  ): JSONObject {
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
}
