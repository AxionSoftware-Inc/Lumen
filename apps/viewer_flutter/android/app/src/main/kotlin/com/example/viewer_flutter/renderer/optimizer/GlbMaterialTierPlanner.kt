package com.example.viewer_flutter.renderer.optimizer

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import com.example.viewer_flutter.renderer.materials.ViewportMaterial
import org.json.JSONArray
import org.json.JSONObject
import java.nio.ByteBuffer
import java.util.Locale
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
    val occlusionTex: Int,
    val emissiveTex: Int,
    val alphaCutoff: Float,
    val uvTransformTag: String,
    val emissiveStrength: Float,
    val emissiveR: Float,
    val emissiveG: Float,
    val emissiveB: Float,
    val jsonObj: JSONObject?,
  ) {
    val hasAnyTexture: Boolean
      get() = baseColorTex >= 0 || normalTex >= 0 || mrTex >= 0 || occlusionTex >= 0 || emissiveTex >= 0
    val isGlassOrTransparent: Boolean
      get() {
        if (alphaMode == "BLEND" || hasTransmission || a < 0.97f) return true
        val words = wordRegex.findAll(name.lowercase(Locale.ROOT)).map { it.value }.toSet()
        if (words.any { it in glassExcludeWords }) return false
        return words.any { it in glassWords }
      }
    val isAlphaMask: Boolean
      get() = alphaMode == "MASK"
    val isWater: Boolean
      get() {
        val words = wordRegex.findAll(name.lowercase(Locale.ROOT)).map { it.value }.toSet()
        if (words.any { it in waterExcludeWords }) return false
        return words.any { it in waterWords }
      }
    val isEmissiveOnly: Boolean
      get() = emissiveStrength > 0.05f && baseColorTex < 0 && emissiveTex < 0 && !isGlassOrTransparent && !isWater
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
    val avgMrCache = mutableMapOf<Int, FloatArray?>()
    fun sampleAvgMr(texIdx: Int): FloatArray? =
      avgMrCache.getOrPut(texIdx) {
        sampleAverageMrFactors(texIdx, texturesArr, imagesArr, bufferViews, data, binStart)
      }

    val usedMatIds = allRefs.mapTo(sortedSetOf()) { it.srcMatIdx }
    val parsedById = usedMatIds.associateWith { parseMaterial(origMaterials, it, ::sampleAvgMr) }

    val trisByMat = HashMap<Int, Int>(usedMatIds.size)
    for (ref in allRefs) {
      trisByMat[ref.srcMatIdx] = (trisByMat[ref.srcMatIdx] ?: 0) + ref.triCount
    }

    val exactSigToBucket = linkedMapOf<String, Int>()
    val matToExactBucket = mutableMapOf<Int, Int>()
    for (matId in usedMatIds) {
      val pm = parsedById[matId]!!
      val emissiveTag = if (pm.emissiveStrength > 0.01f) {
        "${(pm.emissiveR * 16).roundToInt()}:${(pm.emissiveG * 16).roundToInt()}:${(pm.emissiveB * 16).roundToInt()}"
      } else {
        "0"
      }
      val cutoffTag = if (pm.isAlphaMask) "${(pm.alphaCutoff * 100f).roundToInt()}" else "0"
      val sig = if (!pm.hasAnyTexture) {
        val sem = semanticSurfaceTag(pm)
        "U|$sem|${pm.alphaMode}|ac$cutoffTag|${pm.doubleSided}|" +
          "${(pm.r * 64).roundToInt()}:${(pm.g * 64).roundToInt()}:${(pm.b * 64).roundToInt()}:${(pm.a * 64).roundToInt()}|" +
          "${(pm.roughness * 16).roundToInt()}:${(pm.metallic * 16).roundToInt()}|E:$emissiveTag"
      } else {
        "T|${pm.baseColorTex}|${pm.baseColorTexCoord}|${pm.normalTex}|${pm.mrTex}|${pm.occlusionTex}|${pm.emissiveTex}|" +
          "${pm.alphaMode}|ac$cutoffTag|${pm.doubleSided}|${pm.isWater}|${pm.isGlassOrTransparent}|" +
          "xform:${pm.uvTransformTag}|" +
          "${(pm.r * 32).roundToInt()}:${(pm.g * 32).roundToInt()}:${(pm.b * 32).roundToInt()}|" +
          "${(pm.roughness * 12).roundToInt()}:${(pm.metallic * 12).roundToInt()}|E:$emissiveTag"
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
        val rBucket = (pm.roughness * 5f).roundToInt()
        val mBucket = when {
          pm.metallic < 0.15f -> 0
          pm.metallic < 0.55f -> 1
          else -> 2
        }
        val dsTag = if (pm.doubleSided) 1 else 0
        val cutoffTag = if (pm.isAlphaMask) "|ac${(pm.alphaCutoff * 100f).roundToInt()}" else ""
        val gKey = "TEX|${pm.baseColorTex}|uv${pm.baseColorTexCoord}|${pm.normalTex}|${pm.mrTex}|o${pm.occlusionTex}|${pm.emissiveTex}|${pm.alphaMode}$cutoffTag|$rBucket|$mBucket|ds$dsTag|xf${pm.uvTransformTag}"
        texGroups.getOrPut(gKey) { mutableListOf() }.add(pm)
        texGroupTris[gKey] = (texGroupTris[gKey] ?: 0) + (trisByMat[matId] ?: 0)
      }
    }

    fun tierFor(pm: ParsedMaterial, forceFoldedTex: Boolean, allowSatin: Boolean = true): Pair<String, FloatArray> {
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
        pm.isAlphaMask -> "TIER_MASK" to baseRgba
        pm.isGlassOrTransparent -> "TIER_GLASS" to baseRgba
        pm.isEmissiveOnly || pm.emissiveTex >= 0 -> "TIER_EMISSIVE" to floatArrayOf(pm.emissiveR.coerceAtLeast(if (pm.emissiveTex >= 0) baseRgba[0] else 0f), pm.emissiveG.coerceAtLeast(if (pm.emissiveTex >= 0) baseRgba[1] else 0f), pm.emissiveB.coerceAtLeast(if (pm.emissiveTex >= 0) baseRgba[2] else 0f), 1f)
        pm.metallic >= 0.45f -> "TIER_METAL" to baseRgba
        allowSatin && pm.roughness <= 0.50f -> "TIER_SATIN" to baseRgba
        else -> "TIER_MATTE" to baseRgba
      }
    }

    fun getOrCreateTierBucket(tierKey: String): OutputBucket {
      return outBuckets.getOrPut(tierKey) {
        val isDs = tierKey.endsWith("_DS")
        val baseKey = if (isDs) tierKey.removeSuffix("_DS") else tierKey
        val (name, json, ds) = when (baseKey) {
          "TIER_WATER" -> Triple("Lumen_Unified_Water", makeTierMaterialJson("Lumen_Unified_Water", 0.05f, 0.0f, "OPAQUE", false), false)
          "TIER_MASK" -> Triple("Lumen_Unified_Mask", makeTierMaterialJson("Lumen_Unified_Mask", 0.85f, 0.0f, "MASK", true), true)
          "TIER_GLASS" -> Triple("Lumen_Unified_Glass", makeTierMaterialJson("Lumen_Unified_Glass", 0.08f, 0.05f, "BLEND", true), true)
          "TIER_EMISSIVE" -> Triple("Lumen_Unified_Emissive", makeTierMaterialJson("Lumen_Unified_Emissive", 0.35f, 0.0f, "OPAQUE", isDs, emissive = true), isDs)
          "TIER_METAL" -> Triple(if (isDs) "Lumen_Unified_Metal_DS" else "Lumen_Unified_Metal", makeTierMaterialJson(if (isDs) "Lumen_Unified_Metal_DS" else "Lumen_Unified_Metal", 0.28f, 0.88f, "OPAQUE", isDs), isDs)
          "TIER_SATIN" -> Triple(if (isDs) "Lumen_Unified_Satin_DS" else "Lumen_Unified_Satin", makeTierMaterialJson(if (isDs) "Lumen_Unified_Satin_DS" else "Lumen_Unified_Satin", 0.44f, 0.0f, "OPAQUE", isDs), isDs)
          else -> Triple(if (isDs) "Lumen_Unified_Matte_DS" else "Lumen_Unified_Matte", makeTierMaterialJson(if (isDs) "Lumen_Unified_Matte_DS" else "Lumen_Unified_Matte", 0.86f, 0.0f, "OPAQUE", isDs), isDs)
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

    // Preserve as many highest-triangle PBR texture slots as possible while strictly
    // honoring targetCap (reserving slots for all active fallback PBR tiers).
    // Prioritize texture slots by visual importance (alpha cutouts, textured decals/glass,
    // emissive screens/signs, full PBR maps, and architectural hero surfaces) rather than raw triangle count alone.
    val heroFloor = max(1_000L, allRefs.sumOf { it.triCount.toLong() } / 20L)
    fun textureGroupPriority(gKey: String): Long {
      val gm = texGroups[gKey] ?: return 0L
      var score = (texGroupTris[gKey] ?: 0).toLong()
      if (gm.any { it.isAlphaMask }) score += heroFloor * 8L
      if (gm.any { it.alphaMode == "BLEND" && it.baseColorTex >= 0 && !it.isWater }) score += heroFloor * 6L
      if (gm.any { it.emissiveTex >= 0 }) score += heroFloor * 5L
      if (gm.any { it.normalTex >= 0 && it.mrTex >= 0 }) score += heroFloor * 2L
      else if (gm.any { it.normalTex >= 0 || it.mrTex >= 0 }) score += heroFloor
      if (gm.any { isHeroTexturedName(it.name) }) score += heroFloor * 3L
      return score
    }
    val sortedTexKeys = texGroups.keys.sortedByDescending { textureGroupPriority(it) }
    val untexturedTiers = untexturedIds.mapTo(mutableSetOf()) { tierFor(parsedById[it]!!, false).first }
    val foldedTierByGroup = HashMap<String, Set<String>>(sortedTexKeys.size)
    for (gKey in sortedTexKeys) {
      val gm = texGroups[gKey]!!
      val tiers = HashSet<String>(2)
      for (pm in gm) {
        tiers.add(
          when {
            pm.isWater -> "TIER_WATER"
            pm.isAlphaMask -> "TIER_MASK"
            pm.isGlassOrTransparent -> "TIER_GLASS"
            pm.isEmissiveOnly || pm.emissiveTex >= 0 -> "TIER_EMISSIVE"
            pm.metallic >= 0.45f -> "TIER_METAL"
            pm.roughness <= 0.50f -> "TIER_SATIN"
            else -> "TIER_MATTE"
          },
        )
      }
      foldedTierByGroup[gKey] = tiers
    }
    var maxTexSlots = if (sortedTexKeys.size + untexturedTiers.size <= targetCap) {
      sortedTexKeys.size
    } else {
      val reserved = max(untexturedTiers.size, 1).coerceAtMost(minOf(6, targetCap - 1))
      (targetCap - reserved).coerceIn(0, sortedTexKeys.size)
    }
    while (maxTexSlots > 0) {
      val activeTiers = HashSet<String>(untexturedTiers)
      for (i in maxTexSlots until sortedTexKeys.size) {
        activeTiers.addAll(foldedTierByGroup[sortedTexKeys[i]]!!)
      }
      if (maxTexSlots + activeTiers.size <= targetCap) break
      maxTexSlots = (targetCap - activeTiers.size).coerceIn(0, maxTexSlots - 1)
    }
    val allowSatinTier = run {
      val activeTiers = HashSet<String>(untexturedTiers)
      for (i in maxTexSlots until sortedTexKeys.size) {
        activeTiers.addAll(foldedTierByGroup[sortedTexKeys[i]]!!)
      }
      maxTexSlots + activeTiers.size <= targetCap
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
        anyDoubleSided = rep.doubleSided,
      )
      for (pm in groupMats) {
        matMapping[pm.index] = gKey to (if (needTintBake) floatArrayOf(pm.r, pm.g, pm.b, pm.a) else null)
      }
    }

    val pendingTierRows = mutableListOf<Triple<ParsedMaterial, String, FloatArray>>()
    for (gKey in sortedTexKeys) {
      if (gKey in keptTexKeys) continue
      for (pm in texGroups[gKey]!!) {
        val (tierKey, rgba) = tierFor(pm, forceFoldedTex = true, allowSatin = allowSatinTier)
        pendingTierRows.add(Triple(pm, tierKey, rgba))
      }
    }

    for (matId in untexturedIds) {
      val pm = parsedById[matId]!!
      val (tierKey, rgba) = tierFor(pm, forceFoldedTex = false, allowSatin = allowSatinTier)
      pendingTierRows.add(Triple(pm, tierKey, rgba))
    }

    // Separate opaque doubleSided vs single-sided fallback tiers whenever targetCap has room
    // so one double-sided trim never disables backface culling / Early-Z for an entire tier.
    val baseTierKeys = pendingTierRows.mapTo(linkedSetOf()) { it.second }
    val splitCandidates = listOf("TIER_MATTE", "TIER_SATIN", "TIER_METAL").filter { tk ->
      val hasSingle = pendingTierRows.any { it.second == tk && !it.first.doubleSided }
      val hasDouble = pendingTierRows.any { it.second == tk && it.first.doubleSided }
      hasSingle && hasDouble
    }
    var remainingSlack = (targetCap - (keptTexKeys.size + baseTierKeys.size)).coerceAtLeast(0)
    val splitDsTiers = mutableSetOf<String>()
    for (tk in splitCandidates) {
      if (remainingSlack <= 0) break
      splitDsTiers.add(tk)
      remainingSlack--
    }

    for ((pm, baseTierKey, rgba) in pendingTierRows) {
      val resolvedKey = if (baseTierKey in splitDsTiers && pm.doubleSided) "${baseTierKey}_DS" else baseTierKey
      getOrCreateTierBucket(resolvedKey)
      matMapping[pm.index] = resolvedKey to rgba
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

  private val camelWordRegex = Regex("[\\p{Lu}]?[\\p{Ll}]+|[\\p{Lu}]+(?=[\\p{Lu}][\\p{Ll}]|[^\\p{L}]|$)")
  private val wordRegex = Regex("[\\p{L}]+")
  private val glassWords = setOf("glass", "glazing", "windowglass", "shisha", "oyna", "стекло")
  private val glassExcludeWords = setOf("fiber", "fibre", "fiberglass", "wool", "brick", "tile", "block", "concrete", "gfrc", "glazed", "ceramic", "frame", "mullion", "sill", "trim")
  private val waterWords = setOf("water", "seawater", "poolwater", "oceanwater", "riverwater", "lakewater", "ocean", "suv", "вода")
  private val waterExcludeWords = setOf("waterproof", "waterproofing", "heater", "closet", "drain", "tank", "pipe", "supply", "waste", "vent", "sprinkler", "plumbing")
  private val grassWords = setOf("grass", "grasss", "lawn", "turf", "foliage", "leaf", "leaves", "tree", "hedge", "shrub")
  private val sandWords = setOf("sand", "soil", "dirt", "earth", "gravel")
  private val metalSemanticWords = setOf("steel", "stainless", "chrome", "aluminum", "aluminium", "brass", "copper", "bronze", "iron")
  private val bldgWords = setOf("bldg", "bldgs", "building", "facade")

  private fun semanticSurfaceTag(pm: ParsedMaterial): String {
    if (pm.isWater) return "WATER"
    if (pm.isGlassOrTransparent) return "GLASS"
    if (pm.isEmissiveOnly) return "EMISSIVE"
    ViewportMaterial.forUntexturedSurface(pm.name)?.let { return "SURF_${it.id}" }
    val words = wordRegex.findAll(pm.name.lowercase(Locale.ROOT)).map { it.value }.toSet()
    return when {
      words.any { it in grassWords } -> "GRASS"
      words.any { it in sandWords } -> "SAND"
      words.any { it in metalSemanticWords } -> "METAL_SEM"
      words.any { it in bldgWords } || ("light" in words && ("grey" in words || "gray" in words)) -> "BLDG"
      else -> ""
    }
  }

  private val nonMetalArchWords = setOf("wall", "floor", "ceiling", "plaster", "wood", "timber", "concrete", "brick", "glass", "window", "fabric", "cloth", "carpet", "rug")

  private fun extractLowerWords(name: String): Set<String> {
    if (name.isEmpty()) return emptySet()
    val out = HashSet<String>()
    for (m in camelWordRegex.findAll(name)) {
      out.add(m.value.lowercase(Locale.ROOT))
    }
    return out
  }

  private fun hasMetallicSemanticName(name: String): Boolean {
    val words = extractLowerWords(name)
    if (words.isEmpty() || words.any { it in nonMetalArchWords }) return false
    return words.any { it in metalSemanticWords || it == "metal" || it == "metallic" || it == "gold" || it == "silver" }
  }

  private fun parseMaterial(
    origMaterials: JSONArray,
    idx: Int,
    resolveOmittedMr: (Int) -> FloatArray? = { null },
  ): ParsedMaterial {
    if (idx !in 0 until origMaterials.length()) {
      return ParsedMaterial(
        index = -1, name = "Lumen_Default",
        r = 0.78f, g = 0.78f, b = 0.76f, a = 1f,
        metallic = 0f, roughness = 0.82f,
        alphaMode = "OPAQUE", doubleSided = false, hasTransmission = false,
        baseColorTex = -1, baseColorTexCoord = 0, normalTex = -1, mrTex = -1, occlusionTex = -1, emissiveTex = -1,
        alphaCutoff = 0.5f, uvTransformTag = "",
        emissiveStrength = 0f, emissiveR = 0f, emissiveG = 0f, emissiveB = 0f,
        jsonObj = null,
      )
    }
    val m = origMaterials.getJSONObject(idx)
    val matName = m.optString("name", "Mat_$idx")
    val pbr = m.optJSONObject("pbrMetallicRoughness")
    val cf = pbr?.optJSONArray("baseColorFactor")
    val r = cf?.optDouble(0, 1.0)?.toFloat() ?: 1f
    val g = cf?.optDouble(1, 1.0)?.toFloat() ?: 1f
    val b = cf?.optDouble(2, 1.0)?.toFloat() ?: 1f
    val a = cf?.optDouble(3, 1.0)?.toFloat() ?: 1f
    val bcTexObj = pbr?.optJSONObject("baseColorTexture")
    val baseColorTex = bcTexObj?.optInt("index", -1) ?: -1
    val baseColorTexCoord = bcTexObj?.optInt("texCoord", 0) ?: 0
    val normTexObj = m.optJSONObject("normalTexture")
    val normalTex = normTexObj?.optInt("index", -1) ?: -1
    val mrTexObj = pbr?.optJSONObject("metallicRoughnessTexture")
    val mrTex = mrTexObj?.optInt("index", -1) ?: -1
    // Per glTF spec metallicFactor defaults to 1.0, which breaks Blender/CAD exports with MR maps
    // when omitted by turning wood, plaster walls, and floors into chrome when folded to a tier.
    // Sample the MR texture's linear B/G channels when available, otherwise infer from metal keywords or 0.0.
    val sampledMr = if (pbr != null && mrTex >= 0 && (!pbr.has("metallicFactor") || !pbr.has("roughnessFactor"))) {
      resolveOmittedMr(mrTex)
    } else {
      null
    }
    val metallic = when {
      pbr == null -> 0f
      pbr.has("metallicFactor") -> pbr.optDouble("metallicFactor", 0.0).toFloat().coerceIn(0f, 1f)
      sampledMr != null -> sampledMr[1]
      hasMetallicSemanticName(matName) -> 0.9f
      else -> 0f
    }
    val roughness = when {
      pbr == null -> 0.85f
      pbr.has("roughnessFactor") -> pbr.optDouble("roughnessFactor", 0.85).toFloat().coerceIn(0f, 1f)
      sampledMr != null -> sampledMr[0]
      else -> 0.85f
    }
    val alphaMode = m.optString("alphaMode", "OPAQUE")
    val doubleSided = m.optBoolean("doubleSided", false)
    val transExt = m.optJSONObject("extensions")?.optJSONObject("KHR_materials_transmission")
    val hasTransmission = (transExt?.optDouble("transmissionFactor", 0.0) ?: 0.0) > 0.02
    val occTexObj = m.optJSONObject("occlusionTexture")
    val occlusionTex = occTexObj?.optInt("index", -1) ?: -1
    val emTexObj = m.optJSONObject("emissiveTexture")
    val emTex = emTexObj?.optInt("index", -1) ?: -1
    val alphaCutoff = m.optDouble("alphaCutoff", 0.5).toFloat().coerceIn(0f, 1f)

    // Preserve distinct KHR_texture_transform tiling/offset/rotation and mismatched UV channels.
    val uvParts = StringBuilder()
    fun appendTexInfo(tag: String, obj: JSONObject?) {
      if (obj == null) return
      val tc = obj.optInt("texCoord", 0)
      if (tc != baseColorTexCoord) uvParts.append(tag).append("uv").append(tc).append(';')
      val tr = obj.optJSONObject("extensions")?.optJSONObject("KHR_texture_transform") ?: return
      val off = tr.optJSONArray("offset")
      val sc = tr.optJSONArray("scale")
      val rot = tr.optDouble("rotation", 0.0)
      uvParts.append(tag).append('(')
        .append(((off?.optDouble(0, 0.0) ?: 0.0) * 100.0).roundToInt()).append(',')
        .append(((off?.optDouble(1, 0.0) ?: 0.0) * 100.0).roundToInt()).append(',')
        .append(((sc?.optDouble(0, 1.0) ?: 1.0) * 100.0).roundToInt()).append(',')
        .append(((sc?.optDouble(1, 1.0) ?: 1.0) * 100.0).roundToInt()).append(',')
        .append((rot * 100.0).roundToInt()).append(')')
    }
    appendTexInfo("b", bcTexObj)
    appendTexInfo("n", normTexObj)
    appendTexInfo("m", mrTexObj)
    appendTexInfo("o", occTexObj)
    appendTexInfo("e", emTexObj)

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
      occlusionTex = occlusionTex,
      emissiveTex = emTex,
      alphaCutoff = alphaCutoff,
      uvTransformTag = uvParts.toString(),
      emissiveStrength = emStrength,
      emissiveR = er,
      emissiveG = eg,
      emissiveB = eb,
      jsonObj = m,
    )
  }

  private val heroTexWords = setOf(
    "wall", "walls", "floor", "floors", "ceiling", "ceilings", "room", "slab", "door", "window", "windows", "glazing", "glass",
    "oyna", "shisha", "vitraj", "okno", "deraza",
    "facade", "roof", "ground", "plaza", "road", "paving", "pave",
    "brick", "wood", "timber", "stone", "marble", "granite", "concrete", "plaster",
    "tile", "carpet", "sign", "screen", "logo", "banner", "poster", "art", "painting",
    "foliage", "leaf", "leaves", "bark", "grass", "lawn", "fence", "curtain", "curtains",
  )

  private fun isHeroTexturedName(name: String): Boolean {
    if (name.isEmpty()) return false
    val words = extractLowerWords(name)
    return words.any { it in heroTexWords } || wordRegex.findAll(name.lowercase(Locale.ROOT)).any { it.value in heroTexWords }
  }

  private val srgbToLinearLut = FloatArray(256) { i ->
    val s = i / 255.0
    (if (s <= 0.04045) s / 12.92 else Math.pow((s + 0.055) / 1.055, 2.4)).toFloat()
  }

  private fun decodeSampledTextureBitmap(
    texIdx: Int,
    texturesArr: JSONArray?,
    imagesArr: JSONArray?,
    bufferViews: JSONArray,
    data: ByteBuffer,
    binStart: Int,
  ) = run {
    if (texIdx < 0 || texturesArr == null || imagesArr == null || texIdx >= texturesArr.length()) return@run null
    val texObj = texturesArr.optJSONObject(texIdx) ?: return@run null
    val webpSrc = texObj.optJSONObject("extensions")?.optJSONObject("EXT_texture_webp")?.optInt("source", -1) ?: -1
    val imgIdx = if (webpSrc >= 0) webpSrc else texObj.optInt("source", -1)
    if (imgIdx < 0 || imgIdx >= imagesArr.length()) return@run null
    val bvIdx = imagesArr.optJSONObject(imgIdx)?.optInt("bufferView", -1) ?: -1
    if (bvIdx !in 0 until bufferViews.length()) return@run null
    val bv = bufferViews.getJSONObject(bvIdx)
    val off = binStart + bv.optInt("byteOffset", 0)
    val len = bv.optInt("byteLength", 0)
    if (len <= 0 || off + len > data.limit()) return@run null
    val raw = ByteArray(len)
    val dup = data.duplicate()
    dup.position(off)
    dup.get(raw)
    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    BitmapFactory.decodeByteArray(raw, 0, len, bounds)
    val maxDim = max(bounds.outWidth, bounds.outHeight)
    if (maxDim <= 0) return@run null
    var sample = 1
    while ((maxDim / (sample * 2)) >= 32) sample *= 2
    val opts = BitmapFactory.Options().apply { inSampleSize = sample }
    BitmapFactory.decodeByteArray(raw, 0, len, opts)
  }

  private fun sampleAverageMrFactors(
    texIdx: Int,
    texturesArr: JSONArray?,
    imagesArr: JSONArray?,
    bufferViews: JSONArray,
    data: ByteBuffer,
    binStart: Int,
  ): FloatArray? = runCatching {
    val bmp = decodeSampledTextureBitmap(texIdx, texturesArr, imagesArr, bufferViews, data, binStart) ?: return@runCatching null
    try {
      val w = bmp.width
      val h = bmp.height
      if (w <= 0 || h <= 0) return@runCatching null
      var sumRough = 0.0
      var sumMetal = 0.0
      var count = 0
      val stepX = max(1, w / 16)
      val stepY = max(1, h / 16)
      for (y in 0 until h step stepY) {
        for (x in 0 until w step stepX) {
          val px = bmp.getPixel(x, y)
          sumRough += ((px ushr 8) and 0xFF) / 255.0
          sumMetal += (px and 0xFF) / 255.0
          count++
        }
      }
      if (count == 0) null else floatArrayOf(
        (sumRough / count).toFloat().coerceIn(0f, 1f),
        (sumMetal / count).toFloat().coerceIn(0f, 1f),
      )
    } finally {
      bmp.recycle()
    }
  }.getOrNull()

  private fun sampleAverageTextureLinearRgba(
    texIdx: Int,
    texturesArr: JSONArray?,
    imagesArr: JSONArray?,
    bufferViews: JSONArray,
    data: ByteBuffer,
    binStart: Int,
  ): FloatArray {
    val fallback = floatArrayOf(0.75f, 0.75f, 0.75f, 1.0f)
    return runCatching {
      val bmp = decodeSampledTextureBitmap(texIdx, texturesArr, imagesArr, bufferViews, data, binStart)
        ?: return@runCatching fallback
      try {
        val w = bmp.width
        val h = bmp.height
        if (w <= 0 || h <= 0) return@runCatching fallback
        var sumR = 0.0; var sumG = 0.0; var sumB = 0.0; var sumA = 0.0
        var alphaWeightSum = 0.0
        var count = 0
        val stepX = max(1, w / 16)
        val stepY = max(1, h / 16)
        for (y in 0 until h step stepY) {
          for (x in 0 until w step stepX) {
            val px = bmp.getPixel(x, y)
            val a = ((px ushr 24) and 0xFF) / 255.0
            sumA += a
            // Weight RGB by alpha so alpha-cutout foliage averages leaf color instead of black background.
            val wRgb = if (a > 0.05) a else 0.0
            sumR += srgbToLinearLut[(px ushr 16) and 0xFF] * wRgb
            sumG += srgbToLinearLut[(px ushr 8) and 0xFF] * wRgb
            sumB += srgbToLinearLut[px and 0xFF] * wRgb
            alphaWeightSum += wRgb
            count++
          }
        }
        if (count == 0) fallback else {
          val denom = if (alphaWeightSum > 1e-4) alphaWeightSum else 1.0
          floatArrayOf(
            (sumR / denom).toFloat().coerceIn(0f, 1f),
            (sumG / denom).toFloat().coerceIn(0f, 1f),
            (sumB / denom).toFloat().coerceIn(0f, 1f),
            (sumA / count).toFloat().coerceIn(0f, 1f),
          )
        }
      } finally {
        bmp.recycle()
      }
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
