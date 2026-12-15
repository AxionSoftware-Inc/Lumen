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
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * Interior-only procedural material detail synthesizer.
 *
 * Activates exclusively when entering an interior scene (`!isExterior`) so exterior
 * overviews stay lightweight. Automatically classifies interior materials/nodes using
 * semantic tokens, PBR properties, base-color chroma, and geometry-measured UV density,
 * then binds shared 512x512 seamless C2-Perlin normal + micro-roughness textures at
 * true real-world millimeter scale (`normalUvMatrix` / `metallicRoughnessUvMatrix`).
 */
internal class VisualizationInteriorDetail(private val engine: Engine) {
  enum class Category(
    val tileMeters: Float,
    val normalScale: Float,
  ) {
    FABRIC(0.08f, 0.56f),
    LEATHER(0.09f, 0.44f),
    BRUSHED_METAL(0.14f, 0.22f),
    POLISHED_METAL(0.16f, 0.08f),
    POWDER_COAT(0.18f, 0.20f),
    WOOD(0.28f, 0.26f),
    PLASTER(0.36f, 0.26f),
    STONE_TILE(0.26f, 0.24f),
  }

  private data class MapPair(val normal: Texture, val roughness: Texture)

  private val cache = mutableMapOf<Category, MapPair>()
  private val wordRegex = Regex("[\\p{L}0-9]+")
  private val sampler = TextureSampler(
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

        // Skip degenerate zero-area UVs (constant UV coordinate across mesh).
        val uvDensity = primitive?.uvDensity
        if (uvDensity != null && (uvDensity.uvPerMeterU < 0.002f || uvDensity.uvPerMeterV < 0.002f)) continue

        val category = classify(entityName, names[pIndex], source) ?: continue
        val maps = mapsFor(category)
        val (scaleU, scaleV) = computeUvScale(category, uvDensity, worldScale)
        var modified = false

        if (!source.hasNormalMap && hasTangents && mat.hasParameter("normalMap")) {
          inst.setParameter("normalMap", maps.normal, sampler)
          if (mat.hasParameter("normalIndex")) inst.setParameter("normalIndex", 0)
          if (mat.hasParameter("normalScale")) inst.setParameter("normalScale", category.normalScale)
          if (mat.hasParameter("normalUvMatrix")) {
            inst.setParameter(
              "normalUvMatrix",
              MaterialInstance.FloatElement.MAT3,
              floatArrayOf(scaleU, 0f, 0f, 0f, scaleV, 0f, 0f, 0f, 1f),
              0,
              1,
            )
          }
          modified = true
        }

        if (!source.hasMetallicRoughnessMap && mat.hasParameter("metallicRoughnessMap")) {
          inst.setParameter("metallicRoughnessMap", maps.roughness, sampler)
          if (mat.hasParameter("metallicRoughnessIndex")) inst.setParameter("metallicRoughnessIndex", 0)
          if (mat.hasParameter("metallicRoughnessUvMatrix")) {
            inst.setParameter(
              "metallicRoughnessUvMatrix",
              MaterialInstance.FloatElement.MAT3,
              floatArrayOf(scaleU, 0f, 0f, 0f, scaleV, 0f, 0f, 0f, 1f),
              0,
              1,
            )
          }
          if (mat.hasParameter("roughnessFactor")) {
            val rawR = source.roughnessFactor
            val targetR = when (category) {
              Category.POLISHED_METAL -> rawR.coerceIn(0.06f, 0.16f)
              Category.BRUSHED_METAL -> rawR.coerceIn(0.18f, 0.38f)
              Category.POWDER_COAT -> rawR.coerceIn(0.46f, 0.78f)
              Category.FABRIC -> rawR.coerceIn(0.76f, 0.94f)
              Category.LEATHER -> rawR.coerceIn(0.36f, 0.56f)
              Category.WOOD -> rawR.coerceIn(0.34f, 0.62f)
              Category.STONE_TILE -> rawR.coerceIn(0.22f, 0.48f)
              Category.PLASTER -> rawR.coerceIn(0.74f, 0.92f)
            }
            inst.setParameter("roughnessFactor", targetR)
          }
          modified = true
        }

        if (category == Category.FABRIC && mat.hasParameter("sheenColorFactor")) {
          inst.setParameter("sheenColorFactor", 0.22f, 0.21f, 0.20f)
          if (mat.hasParameter("sheenRoughnessFactor")) {
            inst.setParameter("sheenRoughnessFactor", 0.64f)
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
    val scaleU = (desiredRepeatsPerMeter / rateU).coerceIn(0.45f, 88.0f)
    val scaleV = (desiredRepeatsPerMeter / rateV).coerceIn(0.45f, 88.0f)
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

    // Preserve glossy porcelain, ceramics, glass-like lacquer, and painted automotive gloss without matte grain.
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
      return if (source.hasColorMap || isWarmWoodHue) Category.WOOD else Category.POWDER_COAT
    }
    if (tokens.any { it in stoneWords }) return Category.STONE_TILE
    if (tokens.any { it in plasterWords }) return Category.PLASTER

    // Smart PBR + chroma fallback for untextured unnamed GLB materials (`Material.0xx`).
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
            // Fine 2/2 twill & linen weave (24 threads/tile) + C2 gradient fiber fuzz.
            val threads = 24f
            val phU = u * threads * 2f * PI.toFloat()
            val phV = v * threads * 2f * PI.toFloat()
            val iu = floor(u * threads).toInt()
            val iv = floor(v * threads).toInt()
            val twill = ((iu + iv) and 3) < 2
            val warp = 0.5f + 0.5f * cos(phU)
            val weft = 0.5f + 0.5f * cos(phV)
            val microThread = 0.5f + 0.5f * sin((u * 72f + v * 24f) * 2f * PI.toFloat()) * 0.15f
            val fuzz = perlinPeriodic(u * 32f, v * 32f, 32)
            val weave = if (twill) warp * 0.72f + weft * 0.28f else weft * 0.72f + warp * 0.28f
            height[idx] = weave * 0.74f + fuzz * 0.18f + microThread * 0.08f
            rough[idx] = (0.78f + 0.20f * (1f - weave) + 0.06f * (fuzz - 0.5f)).coerceIn(0.70f, 1.0f)
          }
          Category.LEATHER -> {
            // 20x20 periodic Voronoi pebble grain + subtle Perlin hide creases.
            val cell = leatherCell(u * 20f, v * 20f, 20)
            val crease = perlinPeriodic(u * 8f, v * 8f, 8)
            val pores = perlinPeriodic(u * 40f, v * 40f, 40)
            height[idx] = cell * 0.70f + crease * 0.18f + pores * 0.12f
            rough[idx] = (0.64f + 0.34f * (1f - cell)).coerceIn(0.56f, 1.0f)
          }
          Category.BRUSHED_METAL -> {
            // Fine anisotropic hairline brushed grain (tight Y frequency, soft X continuity).
            val h1 = perlinPeriodic(u * 3f, v * 96f, 3, 96)
            val h2 = perlinPeriodic(u * 6f, v * 192f, 6, 192)
            val streak = h1 * 0.58f + h2 * 0.42f
            height[idx] = streak
            rough[idx] = (0.72f + 0.26f * streak).coerceIn(0.64f, 1.0f)
          }
          Category.POLISHED_METAL -> {
            // Ultra-fine subtle polish variation (preserves mirror reflections).
            val h1 = perlinPeriodic(u * 6f, v * 6f, 6)
            val h2 = perlinPeriodic(u * 24f, v * 24f, 24)
            val micro = h1 * 0.6f + h2 * 0.4f
            height[idx] = micro
            rough[idx] = (0.86f + 0.14f * micro).coerceIn(0.78f, 1.0f)
          }
          Category.POWDER_COAT -> {
            // Homogeneous fine powder-coated / matte laminate micro-stipple (zero banding).
            val n1 = perlinPeriodic(u * 16f, v * 16f, 16)
            val n2 = perlinPeriodic(u * 48f, v * 48f, 48)
            val n3 = perlinPeriodic(u * 96f, v * 96f, 96)
            val p = n1 * 0.30f + n2 * 0.44f + n3 * 0.26f
            height[idx] = p
            rough[idx] = (0.74f + 0.24f * p).coerceIn(0.66f, 1.0f)
          }
          Category.WOOD -> {
            // Fine longitudinal wood pores & gentle cathedral fiber (zero exaggerated zebra rings).
            val grainWarp = (perlinPeriodic(u * 3f, v * 6f, 3, 6) - 0.5f) * 0.35f
            val subtleCathedral = 0.5f + 0.5f * sin((u * 6f + grainWarp * 2.2f) * 2f * PI.toFloat())
            val fineFibers = perlinPeriodic(u * 10f, v * 84f, 10, 84)
            val microPores = perlinPeriodic(u * 24f, v * 128f, 24, 128)
            height[idx] = fineFibers * 0.56f + microPores * 0.28f + subtleCathedral * 0.16f
            rough[idx] = (0.68f + 0.28f * (1f - height[idx])).coerceIn(0.60f, 1.0f)
          }
          Category.PLASTER -> {
            // Smooth multi-octave architectural lime/gypsum trowel plaster.
            val n1 = perlinPeriodic(u * 6f, v * 6f, 6)
            val n2 = perlinPeriodic(u * 18f, v * 18f, 18)
            val n3 = perlinPeriodic(u * 52f, v * 52f, 52)
            val p = n1 * 0.42f + n2 * 0.36f + n3 * 0.22f
            height[idx] = p
            rough[idx] = (0.76f + 0.24f * p).coerceIn(0.70f, 1.0f)
          }
          Category.STONE_TILE -> {
            // Honed limestone / matte porcelain micro-mineral texture.
            val n1 = perlinPeriodic(u * 8f, v * 8f, 8)
            val n2 = perlinPeriodic(u * 28f, v * 28f, 28)
            val n3 = perlinPeriodic(u * 72f, v * 72f, 72)
            val s = n1 * 0.44f + n2 * 0.36f + n3 * 0.20f
            height[idx] = s
            rough[idx] = (0.64f + 0.32f * s).coerceIn(0.56f, 1.0f)
          }
        }
      }
    }

    val normBuf = ByteBuffer.allocateDirect(size * size * 4)
    val roughBuf = ByteBuffer.allocateDirect(size * size * 4)
    val strength = when (category) {
      Category.FABRIC -> 2.8f
      Category.LEATHER -> 2.4f
      Category.WOOD -> 1.8f
      Category.BRUSHED_METAL -> 1.6f
      Category.POLISHED_METAL -> 0.8f
      Category.POWDER_COAT -> 1.6f
      Category.PLASTER -> 1.8f
      Category.STONE_TILE -> 1.5f
    }

    for (y in 0 until size) {
      val ym = (y - 1 + size) % size
      val yp = (y + 1) % size
      for (x in 0 until size) {
        val xm = (x - 1 + size) % size
        val xp = (x + 1) % size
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
      }
    }
    normBuf.flip()
    roughBuf.flip()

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

    return MapPair(upload(normBuf), upload(roughBuf))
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

  /** C2-continuous periodic 2D gradient noise (quintic fade) — eliminates lattice grid artifacts in normals. */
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

  companion object {
    private const val D = 0.70710677f
    private val GRAD_X = floatArrayOf(1f, D, 0f, -D, -1f, -D, 0f, D)
    private val GRAD_Y = floatArrayOf(0f, D, 1f, D, 0f, -D, -1f, -D)
  }

  fun destroy() {
    for (pair in cache.values) {
      engine.destroyTexture(pair.normal)
      engine.destroyTexture(pair.roughness)
    }
    cache.clear()
  }
}
