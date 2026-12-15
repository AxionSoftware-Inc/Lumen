package com.example.viewer_flutter

import android.util.Log
import com.google.android.filament.Engine
import com.google.android.filament.Material
import com.google.android.filament.MaterialInstance
import com.google.android.filament.Texture
import com.google.android.filament.TextureSampler
import com.google.android.filament.VertexBuffer
import com.google.android.filament.gltfio.FilamentAsset
import java.nio.ByteBuffer
import java.util.Locale
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * Interior-only procedural material detail synthesizer.
 *
 * Activates exclusively when entering an interior scene (`!isExterior`) so exterior
 * environments stay untouched and lightweight. Automatically classifies interior materials
 * via semantic tokens, PBR factors, base-color chroma, embedded color-texture pixel
 * frequency/anisotropy analysis, and mesh UV density, then binds shared 512x512 seamless
 * C2-Perlin normal + micro-roughness + micro-cavity AO maps tiled in physical millimeters.
 */
internal class VisualizationInteriorDetail(private val engine: Engine) {
  enum class Category(
    val tileMeters: Float,
    val normalScale: Float,
    val aoStrength: Float,
  ) {
    FABRIC(0.085f, 0.56f, 0.54f),
    LEATHER(0.095f, 0.46f, 0.52f),
    BRUSHED_METAL(0.14f, 0.22f, 0.20f),
    POLISHED_METAL(0.16f, 0.04f, 0.04f),
    POWDER_COAT(0.18f, 0.16f, 0.24f),
    WOOD(0.26f, 0.30f, 0.52f),
    PLASTER(0.34f, 0.24f, 0.34f),
    STONE_TILE(0.25f, 0.24f, 0.38f),
  }

  private data class MapPair(
    val normal: Texture,
    val roughness: Texture,
    val occlusion: Texture,
  )

  private val cache = mutableMapOf<Category, MapPair>()
  private val wordRegex = Regex("[\\p{L}0-9]+")
  private val sampler = TextureSampler(
    TextureSampler.MinFilter.LINEAR_MIPMAP_LINEAR,
    TextureSampler.MagFilter.LINEAR,
    TextureSampler.WrapMode.REPEAT,
  ).apply { anisotropy = 2f }
  private val trilinearSampler = TextureSampler(
    TextureSampler.MinFilter.LINEAR_MIPMAP_LINEAR,
    TextureSampler.MagFilter.LINEAR,
    TextureSampler.WrapMode.REPEAT,
  )

  private val skipWords = setOf(
    "glass", "glazing", "mirror", "window", "shisha", "oyna", "water", "suv",
    "bulb", "led", "sconce", "chandelier", "emissive", "glow", "chiroq", "pendant", "lamp", "bra",
    "screen", "display", "monitor", "tv", "sign", "poster", "menu", "label", "logo",
    "chips", "lays", "walkers", "starbucks", "nescafe", "bottle", "drink", "juice", "soju",
    "milk", "bread", "food", "baguette", "croissant", "leaf", "ivy", "fern", "flower",
    "plant", "grass", "driedflower", "adora",
  )
  private val fabricWords = setOf(
    "fabric", "cloth", "linen", "velvet", "cotton", "wool", "curtain", "drape",
    "carpet", "rug", "sofa", "couch", "cushion", "pillow", "textile", "upholstery",
    "tulle", "sheer", "towel", "napkin", "tissue", "blanket", "boucle", "tweed",
    "seat", "bench", "mattress", "headboard", "lounge", "ottoman", "pouf",
    "mato", "parda", "gilam", "divan", "kreslo", "voile",
  )
  private val leatherWords = setOf("leather", "hide", "suede", "charm", "koja", "deri", "saddle")
  private val metalWords = setOf(
    "metal", "steel", "stainless", "aluminum", "aluminium", "chrome", "brass",
    "bronze", "copper", "iron", "nickel", "kettle", "teapot", "espresso",
    "purifier", "sharp", "vending", "dispenser", "faucet", "tap", "handle",
    "sink", "pipe", "duct", "po‘lat", "polat", "temir", "xrom", "metall",
  )
  private val strictWoodWords = setOf(
    "wood", "wooden", "oak", "walnut", "pine", "timber", "plank", "parquet",
    "laminate", "veneer", "slat", "slats", "barrel", "yog‘och", "yogoch",
  )
  private val furnitureWoodCandidateWords = setOf(
    "counter", "table", "shelf", "cabinet", "desk", "stool", "chair",
    "door", "frame", "basket", "mebel", "stul", "stol", "eshik", "tokcha",
  )
  private val stoneWords = setOf(
    "floor", "tile", "ceramic", "marble", "stone", "granite", "porcelain",
    "terrazzo", "slate", "travertine", "pol", "kafel", "marmar", "tosh", "keramika",
  )
  private val plasterWords = setOf(
    "wall", "plaster", "stucco", "concrete", "cement", "gypsum", "ceiling",
    "main", "room", "devor", "shift", "beton", "suvoq",
  )

  fun applyIfInterior(
    asset: FilamentAsset,
    layout: VisualizationGlbMaterials?,
    isExterior: Boolean,
  ): Set<Long> {
    if (isExterior || layout == null) return emptySet()
    val manager = engine.renderableManager
    val transforms = engine.transformManager
    val matBuf = FloatArray(16)
    val touched = mutableSetOf<Long>()
    val counts = IntArray(Category.entries.size)

    for (entity in asset.renderableEntities) {
      val rInst = manager.getInstance(entity)
      if (rInst == 0) continue
      val primCount = manager.getPrimitiveCount(rInst)
      if (primCount <= 0) continue

      val entityName = asset.getName(entity).orEmpty()
      val names = List(primCount) { manager.getMaterialInstanceAt(rInst, it).name.orEmpty() }
      val slots = layout.primitives(entityName, names)

      val tInst = transforms.getInstance(entity)
      val worldScale = if (tInst != 0) {
        transforms.getWorldTransform(tInst, matBuf)
        val sx = sqrt(matBuf[0] * matBuf[0] + matBuf[1] * matBuf[1] + matBuf[2] * matBuf[2])
        if (sx.isFinite() && sx > 1e-4f) sx else 1f
      } else 1f

      for (pIndex in 0 until primCount) {
        val inst = manager.getMaterialInstanceAt(rInst, pIndex)
        val identity = inst.nativeObject
        if (identity in touched) continue
        val mat = inst.material
        if (mat.blendingMode != Material.BlendingMode.OPAQUE || mat.name.startsWith("Lumen")) continue

        val primitive = slots?.getOrNull(pIndex)
        val source = primitive?.let { layout.description(it.material) }
          ?: layout.description(names[pIndex]) ?: continue
        if (source.transparent || source.masked || source.unlit || source.isArchitecturalLampEmissive) continue

        val attrs = manager.getEnabledAttributesAt(rInst, pIndex)
        val hasUv0 = VertexBuffer.VertexAttribute.UV0 in attrs
        val hasTangents = VertexBuffer.VertexAttribute.TANGENTS in attrs
        if (!hasUv0) continue

        val uvDensity = primitive?.uvDensity
        if (uvDensity != null && (uvDensity.uvPerMeterU < 0.002f || uvDensity.uvPerMeterV < 0.002f)) continue

        val category = classify(entityName, names[pIndex], source) ?: continue
        val maps = mapsFor(category)
        val (scaleU, scaleV) = computeUvScale(category, uvDensity, worldScale)
        val uvMat = floatArrayOf(scaleU, 0f, 0f, 0f, scaleV, 0f, 0f, 0f, 1f)
        var modified = false

        if (!source.hasNormalMap && hasTangents && mat.hasParameter("normalMap")) {
          inst.setParameter("normalMap", maps.normal, sampler)
          if (mat.hasParameter("normalIndex")) inst.setParameter("normalIndex", 0)
          if (mat.hasParameter("normalScale")) inst.setParameter("normalScale", category.normalScale)
          if (mat.hasParameter("normalUvMatrix")) {
            inst.setParameter("normalUvMatrix", MaterialInstance.FloatElement.MAT3, uvMat, 0, 1)
          }
          modified = true
        }

        if (!source.hasMetallicRoughnessMap && mat.hasParameter("metallicRoughnessMap")) {
          inst.setParameter("metallicRoughnessMap", maps.roughness, trilinearSampler)
          if (mat.hasParameter("metallicRoughnessIndex")) inst.setParameter("metallicRoughnessIndex", 0)
          if (mat.hasParameter("metallicRoughnessUvMatrix")) {
            inst.setParameter("metallicRoughnessUvMatrix", MaterialInstance.FloatElement.MAT3, uvMat, 0, 1)
          }
          if (mat.hasParameter("roughnessFactor")) {
            val rawR = source.roughnessFactor
            val targetR = when (category) {
              Category.POLISHED_METAL -> rawR.coerceIn(0.06f, 0.16f)
              Category.BRUSHED_METAL -> rawR.coerceIn(0.22f, 0.40f)
              Category.POWDER_COAT -> rawR.coerceIn(0.46f, 0.78f)
              Category.FABRIC -> rawR.coerceIn(0.76f, 0.94f)
              Category.LEATHER -> rawR.coerceIn(0.36f, 0.56f)
              Category.WOOD -> rawR.coerceIn(0.34f, 0.62f)
              Category.STONE_TILE -> rawR.coerceIn(0.24f, 0.48f)
              Category.PLASTER -> rawR.coerceIn(0.74f, 0.92f)
            }
            inst.setParameter("roughnessFactor", targetR)
          }
          modified = true
        }

        // Bind micro-cavity ambient occlusion when material lacks authored occlusionTexture
        // so woven yarn valleys, leather pores, and wood grain gain tactile crevice depth.
        if (!source.hasOcclusionMap &&
          mat.hasParameter("occlusionMap") &&
          mat.hasParameter("occlusionUvMatrix")
        ) {
          inst.setParameter("occlusionMap", maps.occlusion, sampler)
          if (mat.hasParameter("occlusionIndex")) inst.setParameter("occlusionIndex", 0)
          if (mat.hasParameter("occlusionStrength")) inst.setParameter("occlusionStrength", category.aoStrength)
          inst.setParameter("occlusionUvMatrix", MaterialInstance.FloatElement.MAT3, uvMat, 0, 1)
          modified = true
        }

        if (category == Category.FABRIC && mat.hasParameter("sheenColorFactor")) {
          inst.setParameter("sheenColorFactor", 0.26f, 0.25f, 0.24f)
          if (mat.hasParameter("sheenRoughnessFactor")) {
            inst.setParameter("sheenRoughnessFactor", 0.58f)
          }
          modified = true
        }

        if (modified) {
          touched.add(identity)
          counts[category.ordinal]++
        }
      }
    }

    if (touched.isNotEmpty()) {
      Log.i(
        "LumenSample",
        "InteriorDetail synthesized ${touched.size} surfaces " +
          "(fabric=${counts[Category.FABRIC.ordinal]}, brushed=${counts[Category.BRUSHED_METAL.ordinal]}, " +
          "polished=${counts[Category.POLISHED_METAL.ordinal]}, powder=${counts[Category.POWDER_COAT.ordinal]}, " +
          "leather=${counts[Category.LEATHER.ordinal]}, wood=${counts[Category.WOOD.ordinal]}, " +
          "plaster=${counts[Category.PLASTER.ordinal]}, stone=${counts[Category.STONE_TILE.ordinal]})",
      )
    }
    return touched
  }

  private fun computeUvScale(
    category: Category,
    uvDensity: VisualizationGlbMaterials.UvDensity?,
    worldScale: Float,
  ): Pair<Float, Float> {
    if (uvDensity == null) {
      val fallback = (0.30f / category.tileMeters).coerceIn(1.5f, 8.0f)
      return fallback to fallback
    }
    val desiredRepeatsPerMeter = 1f / category.tileMeters
    val rateU = (uvDensity.uvPerMeterU / worldScale).coerceAtLeast(1e-3f)
    val rateV = (uvDensity.uvPerMeterV / worldScale).coerceAtLeast(1e-3f)
    val scaleU = (desiredRepeatsPerMeter / rateU).coerceIn(0.45f, 32.0f)
    val scaleV = (desiredRepeatsPerMeter / rateV).coerceIn(0.45f, 32.0f)
    return scaleU to scaleV
  }

  private fun classify(
    entityName: String,
    materialName: String,
    source: VisualizationGlbMaterials.Description,
  ): Category? {
    val cleanEntity = entityName
      .removePrefix("batched_small_")
      .removePrefix("batched_large_")
    val tokens = wordRegex.findAll("$cleanEntity $materialName".lowercase(Locale.ROOT))
      .map { it.value }
      .toSet()
    if (tokens.any { it in skipWords }) return null

    // Preserve glossy porcelain, ceramics, glass-like lacquer, and glossy printed packaging.
    val isDielectricGloss = !source.explicitMetallic && source.roughnessFactor <= 0.16f
    if (isDielectricGloss) return null

    val isWarmWoodHue = source.baseColorR > 0.12f &&
      source.baseColorR > source.baseColorB * 1.15f &&
      source.baseColorG >= source.baseColorB * 1.05f
    val maxC = max(source.baseColorR, max(source.baseColorG, source.baseColorB))
    val minC = minOf(source.baseColorR, minOf(source.baseColorG, source.baseColorB))
    val saturation = if (maxC > 1e-3f) (maxC - minC) / maxC else 0f

    if (tokens.any { it in fabricWords }) return Category.FABRIC
    if (tokens.any { it in leatherWords }) return Category.LEATHER

    if (source.explicitMetallic || tokens.any { it in metalWords }) {
      return when {
        source.roughnessFactor <= 0.16f -> Category.POLISHED_METAL
        source.roughnessFactor <= 0.56f -> Category.BRUSHED_METAL
        else -> Category.POWDER_COAT
      }
    }

    if (tokens.any { it in strictWoodWords }) return Category.WOOD
    if (tokens.any { it in furnitureWoodCandidateWords }) {
      return if (source.textureClass == VisualizationGlbMaterials.TextureClass.WARM_WOOD || isWarmWoodHue) {
        Category.WOOD
      } else {
        Category.POWDER_COAT
      }
    }
    if (tokens.any { it in stoneWords }) return Category.STONE_TILE
    if (tokens.any { it in plasterWords }) return Category.PLASTER

    // Image-content classification for compressed color textures missing normal maps.
    if (source.hasColorMap && !source.hasNormalMap) {
      return when (source.textureClass) {
        VisualizationGlbMaterials.TextureClass.PRINTED_LABEL -> null
        VisualizationGlbMaterials.TextureClass.WARM_WOOD -> Category.WOOD
        VisualizationGlbMaterials.TextureClass.WOVEN_FABRIC -> Category.FABRIC
        VisualizationGlbMaterials.TextureClass.MINERAL_STONE ->
          if (source.roughnessFactor < 0.65f) Category.STONE_TILE else Category.PLASTER
        VisualizationGlbMaterials.TextureClass.SMOOTH_PAINT ->
          if (source.roughnessFactor >= 0.36f) Category.POWDER_COAT else null
        VisualizationGlbMaterials.TextureClass.NONE -> null
      }
    }

    // Untextured unnamed GLB materials (`Material.0xx`): classify via PBR & chroma cues.
    if (!source.hasColorMap && !source.hasNormalMap) {
      return when {
        source.roughnessFactor >= 0.72f && saturation >= 0.12f && !isWarmWoodHue -> Category.FABRIC
        source.roughnessFactor in 0.42f..0.72f -> Category.POWDER_COAT
        source.roughnessFactor > 0.72f -> Category.PLASTER
        else -> Category.STONE_TILE
      }
    }
    return null
  }

  private fun mapsFor(category: Category): MapPair =
    cache.getOrPut(category) { buildCategoryMaps(category) }

  private fun buildCategoryMaps(category: Category): MapPair {
    val size = 512
    val height = FloatArray(size * size)
    val rough = FloatArray(size * size)

    for (y in 0 until size) {
      val v = y.toFloat() / size
      for (x in 0 until size) {
        val u = x.toFloat() / size
        val idx = y * size + x
        when (category) {
          Category.FABRIC -> {
            // Dual-scale 2/2 twill linen weave + gentle ply ridges (anti-moiré at medium/far distance).
            val threads = 20f
            val phU = u * threads * 2f * PI.toFloat()
            val phV = v * threads * 2f * PI.toFloat()
            val iu = floor(u * threads).toInt()
            val iv = floor(v * threads).toInt()
            val twill = ((iu + iv) and 3) < 2
            val warp = 0.5f + 0.5f * cos(phU)
            val weft = 0.5f + 0.5f * cos(phV)
            val plyRidge = 0.5f + 0.5f * sin((u * 60f + v * 20f) * 2f * PI.toFloat()) * 0.10f
            val slub = perlinPeriodic(u * 20f, v * 20f, 20)
            val weave = if (twill) warp * 0.74f + weft * 0.26f else weft * 0.74f + warp * 0.26f
            height[idx] = weave * 0.74f + slub * 0.18f + plyRidge * 0.08f
            rough[idx] = (0.76f + 0.22f * (1f - weave) + 0.06f * (slub - 0.5f)).coerceIn(0.68f, 1.0f)
          }
          Category.LEATHER -> {
            // 22x22 Voronoi pebble grain + secondary hide fold creases + pore texture.
            val cell = leatherCell(u * 22f, v * 22f, 22)
            val crease = perlinPeriodic(u * 8f, v * 8f, 8)
            val pores = perlinPeriodic(u * 48f, v * 48f, 48)
            height[idx] = cell * 0.72f + crease * 0.16f + pores * 0.12f
            rough[idx] = (0.62f + 0.36f * (1f - cell)).coerceIn(0.54f, 1.0f)
          }
          Category.BRUSHED_METAL -> {
            // Mip-safe anisotropic brushed stainless micro-grooves (shimmer-free specular).
            val h1 = perlinPeriodic(u * 3f, v * 64f, 3, 64)
            val h2 = perlinPeriodic(u * 6f, v * 128f, 6, 128)
            val sheen = perlinPeriodic(u * 10f, v * 10f, 10)
            val streak = h1 * 0.58f + h2 * 0.32f + sheen * 0.10f
            height[idx] = streak
            rough[idx] = (0.72f + 0.26f * streak).coerceIn(0.64f, 1.0f)
          }
          Category.POLISHED_METAL -> {
            val h1 = perlinPeriodic(u * 6f, v * 6f, 6)
            val h2 = perlinPeriodic(u * 24f, v * 24f, 24)
            val micro = h1 * 0.6f + h2 * 0.4f
            height[idx] = micro
            rough[idx] = (0.86f + 0.14f * micro).coerceIn(0.78f, 1.0f)
          }
          Category.POWDER_COAT -> {
            val n1 = perlinPeriodic(u * 16f, v * 16f, 16)
            val n2 = perlinPeriodic(u * 48f, v * 48f, 48)
            val n3 = perlinPeriodic(u * 96f, v * 96f, 96)
            val p = n1 * 0.28f + n2 * 0.46f + n3 * 0.26f
            height[idx] = p
            rough[idx] = (0.74f + 0.24f * p).coerceIn(0.66f, 1.0f)
          }
          Category.WOOD -> {
            // Elongated wood vessels, medullary rays, and fine cathedral grain (no artificial banding).
            val grainWarp = (perlinPeriodic(u * 3f, v * 6f, 3, 6) - 0.5f) * 0.32f
            val subtleCathedral = 0.5f + 0.5f * sin((u * 6f + grainWarp * 2.0f) * 2f * PI.toFloat())
            val vessels = perlinPeriodic(u * 12f, v * 96f, 12, 96)
            val pores = perlinPeriodic(u * 28f, v * 160f, 28, 160)
            height[idx] = vessels * 0.54f + pores * 0.30f + subtleCathedral * 0.16f
            rough[idx] = (0.64f + 0.32f * (1f - height[idx])).coerceIn(0.56f, 1.0f)
          }
          Category.PLASTER -> {
            val n1 = perlinPeriodic(u * 6f, v * 6f, 6)
            val n2 = perlinPeriodic(u * 20f, v * 20f, 20)
            val n3 = perlinPeriodic(u * 56f, v * 56f, 56)
            val p = n1 * 0.40f + n2 * 0.36f + n3 * 0.24f
            height[idx] = p
            rough[idx] = (0.76f + 0.24f * p).coerceIn(0.70f, 1.0f)
          }
          Category.STONE_TILE -> {
            val n1 = perlinPeriodic(u * 8f, v * 8f, 8)
            val n2 = perlinPeriodic(u * 32f, v * 32f, 32)
            val n3 = perlinPeriodic(u * 80f, v * 80f, 80)
            val s = n1 * 0.42f + n2 * 0.38f + n3 * 0.20f
            height[idx] = s
            rough[idx] = (0.64f + 0.32f * s).coerceIn(0.56f, 1.0f)
          }
        }
      }
    }

    val normBuf = ByteBuffer.allocateDirect(size * size * 4)
    val roughBuf = ByteBuffer.allocateDirect(size * size * 4)
    val occBuf = ByteBuffer.allocateDirect(size * size * 4)
    val strength = when (category) {
      Category.FABRIC -> 3.0f
      Category.LEATHER -> 2.6f
      Category.WOOD -> 2.1f
      Category.BRUSHED_METAL -> 1.8f
      Category.POLISHED_METAL -> 0.8f
      Category.POWDER_COAT -> 1.7f
      Category.PLASTER -> 1.9f
      Category.STONE_TILE -> 1.6f
    }

    for (y in 0 until size) {
      val ym = (y - 1 + size) % size
      val yp = (y + 1) % size
      for (x in 0 until size) {
        val xm = (x - 1 + size) % size
        val xp = (x + 1) % size
        val h = height[y * size + x]
        val dx = (height[y * size + xp] - height[y * size + xm]) * strength
        val dy = (height[yp * size + x] - height[ym * size + x]) * strength
        val nx = -dx
        val ny = -dy
        val nz = 1f
        val inv = 1f / sqrt(nx * nx + ny * ny + nz * nz)
        normBuf.put(((nx * inv * 0.5f + 0.5f) * 255f).toInt().coerceIn(0, 255).toByte())
        normBuf.put(((ny * inv * 0.5f + 0.5f) * 255f).toInt().coerceIn(0, 255).toByte())
        normBuf.put(((nz * inv * 0.5f + 0.5f) * 255f).toInt().coerceIn(0, 255).toByte())
        normBuf.put(255.toByte())

        val rByte = (rough[y * size + x] * 255f).toInt().coerceIn(140, 255).toByte()
        roughBuf.put(255.toByte())
        roughBuf.put(rByte)
        roughBuf.put(255.toByte())
        roughBuf.put(255.toByte())

        // Micro-cavity AO darkened subtly in valleys ([0.62..1.0]).
        val occByte = ((0.62f + 0.38f * h) * 255f).toInt().coerceIn(155, 255).toByte()
        occBuf.put(occByte)
        occBuf.put(occByte)
        occBuf.put(occByte)
        occBuf.put(255.toByte())
      }
    }
    normBuf.flip()
    roughBuf.flip()
    occBuf.flip()

    fun upload(buf: ByteBuffer): Texture {
      val tex = Texture.Builder()
        .width(size)
        .height(size)
        .levels(10)
        .sampler(Texture.Sampler.SAMPLER_2D)
        .format(Texture.InternalFormat.RGBA8)
        .usage(Texture.Usage.DEFAULT or Texture.Usage.GEN_MIPMAPPABLE)
        .build(engine)
      tex.setImage(engine, 0, Texture.PixelBufferDescriptor(buf, Texture.Format.RGBA, Texture.Type.UBYTE))
      tex.generateMipmaps(engine)
      return tex
    }

    return MapPair(upload(normBuf), upload(roughBuf), upload(occBuf))
  }

  private fun leatherCell(x: Float, y: Float, period: Int): Float {
    val ix = floor(x).toInt()
    val iy = floor(y).toInt()
    val fx = x - ix
    val fy = y - iy
    var minD2 = 9f
    var secD2 = 9f
    for (oy in -1..1) {
      for (ox in -1..1) {
        val cx = ((ix + ox) % period + period) % period
        val cy = ((iy + oy) % period + period) % period
        val px = ox + 0.18f + 0.64f * hash2(cx * 3 + 7, cy * 5 + 11)
        val py = oy + 0.18f + 0.64f * hash2(cx * 11 + 3, cy * 7 + 19)
        val dx = px - fx
        val dy = py - fy
        val d2 = dx * dx + dy * dy
        if (d2 < minD2) {
          secD2 = minD2
          minD2 = d2
        } else if (d2 < secD2) {
          secD2 = d2
        }
      }
    }
    val edge = (sqrt(secD2) - sqrt(minD2)).coerceIn(0f, 0.52f) / 0.52f
    return sqrt(edge)
  }

  private fun perlinPeriodic(x: Float, y: Float, periodX: Int, periodY: Int = periodX): Float {
    val x0 = floor(x).toInt()
    val y0 = floor(y).toInt()
    val fx = x - x0
    val fy = y - y0
    val u = fx * fx * fx * (fx * (fx * 6f - 15f) + 10f)
    val v = fy * fy * fy * (fy * (fy * 6f - 15f) + 10f)
    val ix0 = ((x0 % periodX) + periodX) % periodX
    val iy0 = ((y0 % periodY) + periodY) % periodY
    val ix1 = (ix0 + 1) % periodX
    val iy1 = (iy0 + 1) % periodY
    val n00 = gradDot(ix0, iy0, fx, fy)
    val n10 = gradDot(ix1, iy0, fx - 1f, fy)
    val n01 = gradDot(ix0, iy1, fx, fy - 1f)
    val n11 = gradDot(ix1, iy1, fx - 1f, fy - 1f)
    val nx0 = n00 + (n10 - n00) * u
    val nx1 = n01 + (n11 - n01) * u
    return (0.5f + 0.707f * (nx0 + (nx1 - nx0) * v)).coerceIn(0f, 1f)
  }

  private fun gradDot(ix: Int, iy: Int, dx: Float, dy: Float): Float {
    var h = ix * 374761393 + iy * 668265263
    h = (h xor (h ushr 13)) * 1274126177
    val dir = (h xor (h ushr 16)) and 7
    return GRAD_X[dir] * dx + GRAD_Y[dir] * dy
  }

  private fun hash2(x: Int, y: Int): Float {
    var h = x * 374761393 + y * 668265263
    h = (h xor (h ushr 13)) * 1274126177
    h = h xor (h ushr 16)
    return (h and 0x7FFFFFFF).toFloat() / 0x7FFFFFFF.toFloat()
  }

  fun destroy() {
    for (pair in cache.values) {
      engine.destroyTexture(pair.normal)
      engine.destroyTexture(pair.roughness)
      engine.destroyTexture(pair.occlusion)
    }
    cache.clear()
  }

  companion object {
    private const val D = 0.70710677f
    private val GRAD_X = floatArrayOf(1f, D, 0f, -D, -1f, -D, 0f, D)
    private val GRAD_Y = floatArrayOf(0f, D, 1f, D, 0f, -D, -1f, -D)
  }
}
