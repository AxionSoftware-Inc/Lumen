package com.example.viewer_flutter.renderer.optimizer

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import com.example.viewer_flutter.renderer.binary.GlbBinaryPacker
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer

/** Packs compatible opaque glTF materials into aligned 2048 px PBR texture pages. */
internal object GlbTextureAtlas {
  const val PAGE_SIZE = 2048
  const val MIP_LEVELS = 5
  private const val GUTTER = 16
  private const val MAX_TILE_INPUT_SIZE = 1024
  private const val MAX_TILE_SIZE = 512
  private const val MAX_PAGES = 8
  private const val EXTRA = "lumenAtlas"
  private const val CLAMP = 33071
  private const val REPEAT = 10497
  private const val MIRROR = 33648

  data class Region(val x: Int, val y: Int, val width: Int, val height: Int) {
    fun u(value: Float) = (x + value.coerceIn(0f, 1f) * width) / PAGE_SIZE
    fun v(value: Float) = (y + value.coerceIn(0f, 1f) * height) / PAGE_SIZE
  }

  data class Plan(
    val buckets: List<GlbMaterialTierPlanner.OutputBucket>,
    val materialIds: Set<Int>,
    val packedImages: Set<JSONObject>,
  )

  private enum class Slot(val jsonKey: String, val pbr: Boolean) {
    BASE_COLOR("baseColorTexture", true),
    METALLIC_ROUGHNESS("metallicRoughnessTexture", true),
    NORMAL("normalTexture", false),
    OCCLUSION("occlusionTexture", false),
  }

  private data class Image(val start: Int, val size: Int, val width: Int, val height: Int)
  private data class TileMap(val image: Image, val wrapS: Int, val wrapT: Int)
  private data class Entry(
    val id: Int,
    val material: JSONObject,
    val signature: String,
    val maps: Map<Slot, TileMap>,
    val tint: FloatArray,
    val refs: List<GlbMaterialTierPlanner.PrimRef>,
  ) {
    val width get() = maps.values.maxOf { it.image.width }
    val height get() = maps.values.maxOf { it.image.height }
  }

  private val wordSplitRegex = Regex("[\\p{L}]+")
  private val protectedAtlasWords = setOf(
    "window", "windows", "glass", "glazing", "oyna", "shisha", "vitraj", "okno", "deraza",
    "curtain", "curtains", "sheer", "tulle", "parda", "floor", "floors", "ceiling", "ceilings",
    "hidden", "cutter",
  )

  private val excludedAtlasBrickWords = setOf("brick", "glazed", "fiber", "fiberglass", "wool")

  internal fun isProtectedOpeningOrSlab(matName: String): Boolean {
    if (matName.isEmpty()) return false
    val lower = matName.lowercase()
    if (lower.contains("hidden_material") || lower.contains("bool_cutter") || lower.contains("boolean_cutter")) {
      return true
    }
    val words = wordSplitRegex.findAll(lower).map { it.value }.toSet()
    if (words.any { it in excludedAtlasBrickWords }) return false
    return words.any { it in protectedAtlasWords } || ("main" in words && "room" in words)
  }

  fun isAtlasImage(image: JSONObject) = image.optJSONObject("extras")?.optBoolean(EXTRA) == true

  fun usesTexture(material: JSONObject): Boolean = textureInfos(material).isNotEmpty()

  fun plan(
    refs: List<GlbMaterialTierPlanner.PrimRef>,
    root: JSONObject,
    data: ByteBuffer,
    accessors: JSONArray,
    bufferViews: JSONArray,
    binStart: Int,
    binLength: Int,
    packer: GlbBinaryPacker,
  ): Plan {
    val empty = Plan(emptyList(), emptySet(), emptySet())
    val materials = root.optJSONArray("materials") ?: return empty
    val textures = root.optJSONArray("textures") ?: return empty
    val images = root.optJSONArray("images") ?: return empty
    val samplers = root.optJSONArray("samplers") ?: JSONArray()
    val imageCache = mutableMapOf<Int, Image?>()
    fun imageFor(index: Int): Image? {
      if (index in imageCache) return imageCache[index]
      val image = images.optJSONObject(index)
      val info = image?.takeIf { it.optString("mimeType") in setOf("image/png", "image/jpeg", "image/webp") }
        ?.let { bufferViews.optJSONObject(it.optInt("bufferView", -1)) }
        ?.takeIf { it.optInt("buffer", -1) == 0 }
        ?.let { view ->
          val offset = view.optInt("byteOffset", 0)
          val size = view.optInt("byteLength")
          if (offset < 0 || size !in 1..4_194_304 || offset.toLong() + size > binLength) return@let null
          val bytes = ByteArray(size)
          data.duplicate().apply { position(binStart + offset) }.get(bytes)
          val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
          options.outWidth = 0
          options.outHeight = 0
          BitmapFactory.decodeByteArray(bytes, 0, size, options)
          if (options.outWidth !in 1..MAX_TILE_INPUT_SIZE || options.outHeight !in 1..MAX_TILE_INPUT_SIZE) return@let null
          val maxIn = maxOf(options.outWidth, options.outHeight)
          val tileScale = if (maxIn > MAX_TILE_SIZE) MAX_TILE_SIZE.toFloat() / maxIn.toFloat() else 1f
          val tw = maxOf(1, (options.outWidth * tileScale).toInt())
          val th = maxOf(1, (options.outHeight * tileScale).toInt())
          Image(binStart + offset, size, tw, th)
        }
      imageCache[index] = info
      return info
    }

    val uvEligibility = mutableMapOf<Pair<Int, Int>, Boolean>()
    fun uvFits(ref: GlbMaterialTierPlanner.PrimRef, uvSet: Int): Boolean {
      val attrs = ref.prim.optJSONObject("attributes") ?: return false
      val uvIndex = attrs.optInt("TEXCOORD_$uvSet", -1)
      val positionIndex = attrs.optInt("POSITION", -1)
      return uvEligibility.getOrPut(uvIndex to positionIndex) {
        val uv = GlbBinaryPacker.readAccInfo(accessors, bufferViews, binStart, uvIndex) ?: return@getOrPut false
        val positions = accessors.optJSONObject(positionIndex) ?: return@getOrPut false
        if (uv.type != "VEC2" || uv.count != positions.optInt("count") ||
          !(uv.compType == 5126 || (uv.normalized && uv.compType in setOf(5121, 5123)))
        ) return@getOrPut false
        val bytes = if (uv.compType == 5126) 8 else if (uv.compType == 5123) 4 else 2
        val view = bufferViews.optJSONObject(accessors.getJSONObject(uvIndex).optInt("bufferView", -1))
          ?: return@getOrPut false
        val start = binStart.toLong() + view.optInt("byteOffset", 0)
        val end = start + view.optInt("byteLength", 0)
        if (end > binStart.toLong() + binLength || uv.count <= 0 || uv.stride < bytes ||
          uv.offset < start || uv.offset + (uv.count - 1L) * uv.stride + bytes > end ||
          accessors.getJSONObject(uvIndex).has("sparse")
        ) return@getOrPut false
        if (uv.compType != 5126) return@getOrPut true
        (0 until uv.count).all { i ->
          val offset = uv.offset + i * uv.stride
          data.getFloat(offset) in -0.00001f..1.00001f && data.getFloat(offset + 4) in -0.00001f..1.00001f
        }
      }
    }

    val entries = refs.groupBy { it.srcMatIdx }.mapNotNull { (id, materialRefs) ->
      val material = materials.optJSONObject(id) ?: return@mapNotNull null
      if (isProtectedOpeningOrSlab(material.optString("name", ""))) return@mapNotNull null
      val pbr = material.optJSONObject("pbrMetallicRoughness") ?: return@mapNotNull null
      if (material.optString("alphaMode", "OPAQUE") != "OPAQUE" ||
        material.optJSONObject("extensions")?.length()?.let { it > 0 } == true ||
        material.has("emissiveTexture") || material.optJSONArray("emissiveFactor").let { factor ->
          (0..2).any { (factor?.optDouble(it, 0.0) ?: 0.0) != 0.0 }
        } || !pbr.has("baseColorTexture")
      ) return@mapNotNull null
      val uvSet = pbr.optJSONObject("baseColorTexture")?.optInt("texCoord", 0) ?: return@mapNotNull null
      if (uvSet !in 0..1) return@mapNotNull null
      val maps = linkedMapOf<Slot, TileMap>()
      val normalScale = material.optJSONObject("normalTexture")?.optDouble("scale", 1.0) ?: 1.0
      val aoStrength = material.optJSONObject("occlusionTexture")?.optDouble("strength", 1.0) ?: 1.0
      for (slot in Slot.entries) {
        val owner = if (slot.pbr) pbr else material
        val info = owner.optJSONObject(slot.jsonKey) ?: continue
        if (info.optInt("texCoord", 0) != uvSet || info.has("extensions")) return@mapNotNull null
        val texture = textures.optJSONObject(info.optInt("index", -1)) ?: return@mapNotNull null
        val extensions = texture.optJSONObject("extensions")
        if (extensions != null && (extensions.length() != 1 || !extensions.has("EXT_texture_webp"))) return@mapNotNull null
        val index = extensions?.optJSONObject("EXT_texture_webp")?.optInt("source", -1) ?: texture.optInt("source", -1)
        val image = imageFor(index) ?: return@mapNotNull null
        val sampler = samplers.optJSONObject(texture.optInt("sampler", -1))
        if (sampler?.optInt("magFilter", 9729) == 9728 ||
          sampler?.optInt("minFilter", 9987) in listOf(9728, 9984, 9986)
        ) return@mapNotNull null
        maps[slot] = TileMap(image, sampler?.optInt("wrapS", REPEAT) ?: REPEAT, sampler?.optInt("wrapT", REPEAT) ?: REPEAT)
      }
      if (!materialRefs.all { ref ->
          uvFits(ref, uvSet) && (Slot.NORMAL !in maps ||
            ref.prim.optJSONObject("attributes")?.has("TANGENT") != true)
        }) return@mapNotNull null
      val tint = pbr.optJSONArray("baseColorFactor")
      Entry(id, material, listOf(
        uvSet, material.optBoolean("doubleSided"), maps.keys.toList(), normalScale, aoStrength,
        pbr.optDouble("metallicFactor", 1.0), pbr.optDouble("roughnessFactor", 1.0),
      ).joinToString("|"), maps,
        FloatArray(4) { (tint?.optDouble(it, 1.0) ?: 1.0).toFloat() }, materialRefs)
    }

    val eligibleGroups = entries.groupBy { it.signature }.values.filter { it.size >= 2 }
      .sortedByDescending { group -> group.sumOf { it.refs.size } }
    val packedImages = mutableSetOf<JSONObject>()
    val ids = mutableSetOf<Int>()
    val buckets = mutableListOf<GlbMaterialTierPlanner.OutputBucket>()
    for (group in eligibleGroups) {
      val pending = group.sortedByDescending { it.height }.toMutableList()
      while (pending.size >= 2 && buckets.size < MAX_PAGES) {
        val regions = packPage(pending)
        if (regions.size < 2) break
        val roleImages = linkedMapOf<Slot, ByteArray>()
        for (slot in regions.keys.first().maps.keys) {
          val page = encodePage(data, regions, slot) ?: break
          roleImages[slot] = page
        }
        if (roleImages.size != regions.keys.first().maps.size) break
        val pageNumber = buckets.size
        val name = "Lumen_TextureAtlas_$pageNumber"
        val material = JSONObject(regions.keys.first().material.toString()).put("name", name)
        material.remove("extras")
        val materialPbr = material.getJSONObject("pbrMetallicRoughness")
        materialPbr.remove("baseColorFactor")
        val samplerIndex = samplers.length()
        samplers.put(JSONObject().put("wrapS", CLAMP).put("wrapT", CLAMP).put("magFilter", 9729).put("minFilter", 9987))
        root.put("samplers", samplers)
        for ((slot, bytes) in roleImages) {
          val image = JSONObject().put("mimeType", "image/png")
            .put("name", "${name}_${slot.name}")
            .put("extras", JSONObject().put(EXTRA, true))
            .put("bufferView", packer.appendAlignedBin(bytes))
          val textureIndex = textures.length()
          textures.put(JSONObject().put("source", images.length()).put("sampler", samplerIndex))
          images.put(image)
          packedImages.add(image)
          val owner = if (slot.pbr) materialPbr else material
          owner.getJSONObject(slot.jsonKey).put("index", textureIndex).remove("texCoord")
        }
        val sourceUv = regions.keys.first().material.getJSONObject("pbrMetallicRoughness")
          .getJSONObject("baseColorTexture").optInt("texCoord", 0)
        val bucket = GlbMaterialTierPlanner.OutputBucket(name, name, material, true, sourceUv)
        for ((entry, region) in regions) {
          bucket.atlasRegions[entry.id] = region
          for (ref in entry.refs) {
            bucket.refs.add(ref)
            bucket.totalTris += ref.triCount
            bucket.overrideColorPerRef[ref] = entry.tint
          }
          ids.add(entry.id)
        }
        buckets.add(bucket)
        pending.removeAll(regions.keys)
      }
    }
    return Plan(buckets, ids, packedImages)
  }

  private fun packPage(entries: List<Entry>): Map<Entry, Region> {
    val regions = linkedMapOf<Entry, Region>()
    var x = 0
    var y = 0
    var shelfHeight = 0
    for (entry in entries) {
      val width = align(entry.width + 2 * GUTTER)
      val height = align(entry.height + 2 * GUTTER)
      if (x + width > PAGE_SIZE) {
        y += shelfHeight
        x = 0
        shelfHeight = 0
      }
      if (y + height > PAGE_SIZE) break
      regions[entry] = Region(x + GUTTER, y + GUTTER, entry.width, entry.height)
      x += width
      shelfHeight = maxOf(shelfHeight, height)
    }
    return regions
  }

  private fun align(value: Int) = (value + GUTTER - 1) / GUTTER * GUTTER

  private fun encodePage(data: ByteBuffer, regions: Map<Entry, Region>, slot: Slot): ByteArray? {
    val bitmap = Bitmap.createBitmap(PAGE_SIZE, PAGE_SIZE, Bitmap.Config.ARGB_8888)
    try {
      bitmap.eraseColor(0xff000000.toInt())
      for ((entry, region) in regions) {
        val map = entry.maps.getValue(slot)
        val bytes = ByteArray(map.image.size)
        data.duplicate().apply { position(map.image.start) }.get(bytes)
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        var sample = 1
        val maxSrc = maxOf(bounds.outWidth, bounds.outHeight)
        val maxDst = maxOf(region.width, region.height)
        if (maxSrc > 0 && maxDst > 0) {
          while ((maxSrc / (sample * 2)) >= maxDst) sample *= 2
        }
        val decoded = BitmapFactory.decodeByteArray(bytes, 0, bytes.size, BitmapFactory.Options().apply { inSampleSize = sample }) ?: return null
        val scaled = if (decoded.width == region.width && decoded.height == region.height) decoded
        else Bitmap.createScaledBitmap(decoded, region.width, region.height, true)
        try {
          val w = region.width
          val h = region.height
          val pixels = IntArray(w * h)
          scaled.getPixels(pixels, 0, w, 0, 0, w, h)
          val paddedWidth = w + 2 * GUTTER
          val paddedHeight = h + 2 * GUTTER
          val padded = IntArray(paddedWidth * paddedHeight)
          val column = IntArray(paddedWidth) { wrap(it - GUTTER, w, map.wrapS) }
          for (row in 0 until paddedHeight) {
            val from = wrap(row - GUTTER, h, map.wrapT) * w
            for (col in column.indices) padded[row * paddedWidth + col] = pixels[from + column[col]] or (0xff shl 24)
          }
          bitmap.setPixels(padded, 0, paddedWidth, region.x - GUTTER, region.y - GUTTER, paddedWidth, paddedHeight)
        } finally {
          if (scaled !== decoded) scaled.recycle()
          decoded.recycle()
        }
      }
      val output = ByteArrayOutputStream()
      return if (bitmap.compress(Bitmap.CompressFormat.PNG, 100, output)) output.toByteArray() else null
    } finally {
      bitmap.recycle()
    }
  }

  private fun wrap(pixel: Int, size: Int, mode: Int): Int = when (mode) {
    REPEAT -> Math.floorMod(pixel, size)
    MIRROR -> Math.floorMod(pixel, 2 * size).let { minOf(it, 2 * size - 1 - it) }
    else -> pixel.coerceIn(0, size - 1)
  }

  /** Retains the images still referenced by output materials, including extension maps. */
  fun compactImages(root: JSONObject, materials: JSONArray) {
    val textures = root.optJSONArray("textures") ?: return
    val images = root.optJSONArray("images") ?: return
    val usedTextures = linkedMapOf<Int, Int>()
    val usedImages = linkedMapOf<Int, Int>()
    val outTextures = JSONArray()
    val outImages = JSONArray()
    fun remapImage(owner: JSONObject) {
      val id = owner.optInt("source", -1)
      val original = images.optJSONObject(id) ?: return
      owner.put("source", usedImages.getOrPut(id) { outImages.length().also { outImages.put(original) } })
    }
    for (i in 0 until materials.length()) {
      val material = materials.getJSONObject(i)
      for (info in textureInfos(material)) {
        val id = info.optInt("index", -1)
        val source = textures.optJSONObject(id) ?: continue
        info.put("index", usedTextures.getOrPut(id) {
          val output = JSONObject(source.toString())
          remapImage(output)
          output.optJSONObject("extensions")?.let { ext ->
            for (key in ext.keys()) ext.optJSONObject(key)?.let(::remapImage)
          }
          outTextures.length().also { outTextures.put(output) }
        })
      }
    }
    root.put("textures", outTextures).put("images", outImages)
  }

  private fun textureInfos(material: JSONObject): List<JSONObject> {
    val results = mutableListOf<JSONObject>()
    fun visit(obj: JSONObject) {
      for (key in obj.keys()) {
        if (key == "extras") continue
        val value = obj.optJSONObject(key) ?: continue
        if (key.endsWith("Texture") && value.has("index")) results.add(value) else visit(value)
      }
    }
    visit(material)
    return results
  }
}
