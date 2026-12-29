package com.example.viewer_flutter.renderer.materials.detail

import android.util.Log
import com.google.android.filament.Engine
import com.google.android.filament.Material
import com.google.android.filament.Texture
import com.google.android.filament.TextureSampler
import com.google.android.filament.VertexBuffer
import com.google.android.filament.gltfio.FilamentAsset
import java.nio.ByteBuffer
import java.util.Locale
import kotlin.math.floor
import kotlin.math.max
import com.example.viewer_flutter.renderer.materials.VisualizationGlbMaterials

/**
 * Standalone universal PBR Albedo & Roughness Micro-Variation Calibrator.
 *
 * Enforces real-world PBR light transport physics on any imported GLB:
 *  1. Albedo Energy Conservation:
 *     - Clamps untextured opaque albedos into [0.038 .. 0.85] linear so blacks
 *       retain realistic charcoal light response and whites never blow out.
 *     - Caps bright textured diffuse multipliers at 0.88 linear.
 *  2. Organic Roughness Variation (0.25 .. 0.65):
 *     - Generates a shared seamless 256x256 procedural `metallicRoughnessMap`
 *       (G = multi-octave micro-roughness in [0.55..1.0], B = 1.0 preserving metallic).
 *     - Binds it to opaque surfaces lacking an authored roughness texture so
 *       lights reflect softly and organically across tables, floors, and wood
 *       instead of harsh unbroken synthetic streaks.
 */
internal class VisualizationPbrCalibrator(private val engine: Engine) {
  private val glassOrLampWords = setOf(
    "glass", "glazing", "mirror", "windowglass", "shisha", "oyna", "water", "suv",
    "bulb", "led", "sconce", "chandelier", "emissive", "glow", "chiroq", "pendant", "lamp", "bra",
  )
  private val matteArchWords = setOf(
    "wall", "devor", "plaster", "stucco", "gypsum", "drywall", "suvoq", "concrete", "cement",
    "beton", "brick", "masonry", "gisht", "stone", "granite", "travertine", "limestone",
    "asphalt", "asfalt", "paving", "paver", "sidewalk", "gravel", "sand", "soil", "grass",
    "roof", "membrane", "insulation", "carpet", "rug", "gilam", "fur", "furry", "shag", "shaggy",
    "fleece", "plush", "pile", "palas", "fabric", "cloth", "linen", "velvet", "sofa", "couch",
    "cushion", "pillow", "curtain", "drape", "ceiling", "shift", "matte", "flat", "paint", "painted",
  )
  private val woodArchWords = setOf(
    "wood", "oak", "walnut", "pine", "timber", "plywood", "laminate", "veneer", "parquet", "yogoch",
    "floor", "flooring", "pol", "hardwood", "plank",
  )
  private val dielectricFinishWords = setOf(
    "paint", "painted", "coat", "coated", "coating", "powder", "enamel", "primer",
    "stud", "lath", "board", "backing", "sheathing", "boyoq", "краска",
    "clad", "cladding", "panel", "panels", "parapet", "fascia", "soffit", "siding",
    "brindle", "white", "orange", "brown", "beige", "tan", "cream",
  )
  private val wordRegex = Regex("[\\p{L}]+")
  private var matteRoughnessTexture: Texture? = null
  private var satinRoughnessTexture: Texture? = null
  private val sampler = TextureSampler(
    TextureSampler.MinFilter.LINEAR_MIPMAP_LINEAR,
    TextureSampler.MagFilter.LINEAR,
    TextureSampler.WrapMode.REPEAT,
  ).apply { anisotropy = 2f }

  fun calibrate(
    asset: FilamentAsset,
    layout: VisualizationGlbMaterials?,
    skipRoughnessMapFor: Set<Long> = emptySet(),
    isExterior: Boolean = false,
  ): Set<Long> {
    if (layout == null) return emptySet()
    val manager = engine.renderableManager
    val touched = mutableSetOf<Long>()
    var albedosClamped = 0
    var roughnessMapped = 0
    var glareSanitized = 0

    for (entity in asset.renderableEntities) {
      val rInst = manager.getInstance(entity)
      if (rInst == 0) continue
      val primCount = manager.getPrimitiveCount(rInst)
      if (primCount <= 0) continue

      val entityLower = asset.getName(entity).orEmpty()
        .removePrefix("batched_small_")
        .removePrefix("batched_large_")
        .lowercase(Locale.ROOT)
      val entityTokens = wordRegex.findAll(entityLower).map { it.value }.toSet()
      val names = List(primCount) { manager.getMaterialInstanceAt(rInst, it).name.orEmpty() }
      val slots = layout.primitives(asset.getName(entity).orEmpty(), names)

      for (pIndex in 0 until primCount) {
        val inst = manager.getMaterialInstanceAt(rInst, pIndex)
        val identity = inst.nativeObject
        if (identity in touched) continue
        val mat = inst.material
        if (mat.blendingMode != Material.BlendingMode.OPAQUE) continue

        // Skip custom procedural shaders (AutoFacade, LumenWater, LumenGlazing, etc.).
        if (mat.name.startsWith("Lumen")) continue

        val source = slots?.getOrNull(pIndex)?.let { layout.description(it.material) }
          ?: layout.description(names[pIndex]) ?: continue
        if (source.transparent || source.masked || source.unlit || source.isArchitecturalLampEmissive) continue

        val lower = names[pIndex].lowercase(Locale.ROOT)
        val matTokens = wordRegex.findAll(lower).map { it.value }.toSet()
        val tokens = matTokens + entityTokens
        if (tokens.any { it in glassOrLampWords }) continue
        val isBackdropPhoto = lower.contains("istock") || lower.contains("shutter") ||
          tokens.any { it in setOf("istock", "shutter", "backdrop", "background", "house", "skyline") }
        val isMatteArch = tokens.any { it in matteArchWords } || isBackdropPhoto
        val isStoneFinish = tokens.any { it in setOf("marble", "granite", "ceramic", "porcelain", "tile", "terrazzo", "slate", "marmar") }
        val isWood = tokens.any { it in woodArchWords } && !isStoneFinish && !isMatteArch
        val hasMetalToken = tokens.any { it in setOf("metal", "steel", "chrome", "brass", "gold", "copper", "iron", "alum", "alumin", "foil") } &&
          !(isStoneFinish && !source.explicitMetallic)
        // Unnamed neutral white/off-white architectural walls & ceilings (e.g. Material.002 with broken
        // low roughness / trace metallic) should behave as matte plaster instead of shiny grey plastic.
        val lum = 0.2126f * source.baseColorR + 0.7152f * source.baseColorG + 0.0722f * source.baseColorB
        val maxC = maxOf(source.baseColorR, source.baseColorG, source.baseColorB)
        val minC = minOf(source.baseColorR, source.baseColorG, source.baseColorB)
        val sat = if (maxC > 1e-3f) (maxC - minC) / maxC else 0f
        val isNeutralPlaster = !source.hasColorMap && !source.hasSurfaceMaps && !hasMetalToken &&
          !source.explicitMetallic && lum > 0.55f && sat < 0.14f
        val effectiveMatteArch = isMatteArch || isNeutralPlaster
        val isDielectricByName = effectiveMatteArch || isWood || isStoneFinish || tokens.any { it in dielectricFinishWords }
        // In glTF 2.0, omitted metallicFactor defaults to 1.0 in Filament gltfio. Reset to 0.0 for all
        // non-metal materials whose metallicFactor was omitted (e.g. wood, marble, plastic, chair/fabric frames)
        // as well as photo-billboard backdrops mistakenly exported with partial metallic reflectivity.
        val fixOmittedNonMetal = source.metallicOmitted && !hasMetalToken &&
          (!source.hasMetallicRoughnessMap || isWood || effectiveMatteArch || isStoneFinish)
        val fixBogusPartialMetallic = !hasMetalToken && source.explicitMetallic &&
          (isBackdropPhoto || (!source.hasMetallicRoughnessMap && isDielectricByName))
        val falseMetallicFixed = if (mat.hasParameter("metallicFactor") && !hasMetalToken && (
            isNeutralPlaster ||
              fixOmittedNonMetal ||
              fixBogusPartialMetallic ||
              ((isWood || effectiveMatteArch || isStoneFinish) && source.explicitMetallic)
            )
        ) {
          inst.setParameter("metallicFactor", 0f)
          glareSanitized++
          true
        } else {
          false
        }
        val treatAsMetallic = source.explicitMetallic && !falseMetallicFixed

        var modified = false

        // 1. Physical Albedo Clamping (only for untextured materials; leave authored color textures untouched)
        if (mat.hasParameter("baseColorFactor") && !source.hasColorMap && !isBackdropPhoto) {
          val minAlbedo = if (treatAsMetallic) 0.16f else 0.032f
          val maxAlbedo = if (treatAsMetallic) 0.92f else 0.90f
          val r = source.baseColorR.coerceIn(minAlbedo, maxAlbedo)
          val g = source.baseColorG.coerceIn(minAlbedo, maxAlbedo)
          val b = source.baseColorB.coerceIn(minAlbedo, maxAlbedo)
          if (r != source.baseColorR || g != source.baseColorG || b != source.baseColorB) {
            inst.setParameter("baseColorFactor", r, g, b, source.baseColorA)
            albedosClamped++
            modified = true
          }
        }

        // 2. Sanitize false gloss across BOTH untextured and textured architectural dielectrics
        //    unless VisualizationInteriorDetail already tuned this material instance.
        if (!treatAsMetallic && mat.hasParameter("roughnessFactor") && identity !in skipRoughnessMapFor) {
          val rawR = source.roughnessFactor
          if (source.hasMetallicRoughnessMap) {
            if (isMatteArch && rawR < 0.88f) {
              inst.setParameter("roughnessFactor", 0.92f)
              glareSanitized++
              modified = true
            } else if (isWood && rawR < 0.48f) {
              inst.setParameter("roughnessFactor", 0.54f)
              glareSanitized++
              modified = true
            }
          } else if (source.hasColorMap || source.hasNormalMap) {
            val repairedR = when {
              isMatteArch -> rawR.coerceIn(0.88f, 0.98f)
              isWood -> rawR.coerceIn(0.50f, 0.72f)
              isStoneFinish -> rawR.coerceIn(0.28f, 0.56f)
              rawR < 0.12f -> 0.30f
              else -> rawR
            }
            if (kotlin.math.abs(repairedR - rawR) > 0.02f) {
              inst.setParameter("roughnessFactor", repairedR)
              glareSanitized++
              modified = true
            }
          } else {
            val minRough = when {
              isNeutralPlaster -> 0.84f
              effectiveMatteArch -> 0.80f
              isWood -> 0.50f
              isExterior && !source.hasSurfaceMaps && rawR < 0.45f -> 0.72f
              rawR < 0.25f && !source.hasSurfaceMaps -> 0.48f
              else -> 0.28f
            }
            val targetR = if (isNeutralPlaster) {
              rawR.coerceIn(0.84f, 0.90f)
            } else if (rawR >= 0.65f) {
              rawR.coerceIn(minRough.coerceAtLeast(0.70f), 0.96f)
            } else {
              rawR.coerceIn(minRough, if (effectiveMatteArch) 0.96f else 0.72f)
            }

            val hasUv0 = VertexBuffer.VertexAttribute.UV0 in manager.getEnabledAttributesAt(rInst, pIndex)
            if (!isExterior &&
              identity !in skipRoughnessMapFor &&
              hasUv0 &&
              mat.hasParameter("metallicRoughnessMap") &&
              mat.hasParameter("metallicRoughnessIndex")
            ) {
              val tex = if (targetR >= 0.65f) {
                matteRoughnessTexture ?: createRoughnessVariationTexture(minByte = 224).also { matteRoughnessTexture = it }
              } else {
                satinRoughnessTexture ?: createRoughnessVariationTexture(minByte = 194).also { satinRoughnessTexture = it }
              }
              inst.setParameter("metallicRoughnessMap", tex, sampler)
              inst.setParameter("metallicRoughnessIndex", 0)
              inst.setParameter("roughnessFactor", targetR)
              roughnessMapped++
              modified = true
            } else if (kotlin.math.abs(targetR - rawR) > 0.01f) {
              inst.setParameter("roughnessFactor", targetR)
              glareSanitized++
              modified = true
            }
          }
        }

        // 3. Eliminate grazing plastic glare on matte rugs/fabrics/walls while keeping natural
        //    dielectric Fresnel reflections on wood floors, stone countertops, and satin dark furniture.
        if (!isExterior && !treatAsMetallic && identity !in skipRoughnessMapFor) {
          val targetRefl = when {
            effectiveMatteArch -> 0.18f
            isWood -> 0.46f
            isStoneFinish -> 0.52f
            else -> 0.42f
          }
          if (mat.hasParameter("reflectance")) {
            inst.setParameter("reflectance", targetRefl)
            modified = true
          } else if (mat.hasParameter("ior")) {
            val targetIor = when {
              effectiveMatteArch -> 1.22f
              isWood -> 1.48f
              isStoneFinish -> 1.50f
              else -> 1.42f
            }
            inst.setParameter("ior", targetIor)
            modified = true
          }
        }

        if (modified || falseMetallicFixed) touched.add(identity)
      }
    }

    if (albedosClamped > 0 || roughnessMapped > 0 || glareSanitized > 0) {
      Log.i(
        "LumenSample",
        "PbrCalibrator (ext=$isExterior) clamped=$albedosClamped albedos, sanitized=$glareSanitized glossy surfaces, mapped=$roughnessMapped micro-roughness",
      )
    }
    return touched
  }

  /**
   * Generates a seamless 256x256 tileable multi-octave roughness variation texture.
   * Channel layout (glTF 2.0 metallicRoughnessMap):
   *   R = 255
   *   G = Roughness multiplier in [minByte/255 .. 1.00] (gentle so matte walls stay matte!)
   *   B = 255 (1.0 metallic multiplier, preserves metallicFactor untouched)
   *   A = 255
   */
  private fun createRoughnessVariationTexture(minByte: Int): Texture {
    val size = 256
    val span = (255 - minByte).coerceAtLeast(1).toFloat()
    val buf = ByteBuffer.allocateDirect(size * size * 4)
    for (y in 0 until size) {
      val v = y.toFloat() / size
      for (x in 0 until size) {
        val u = x.toFloat() / size
        // 3-octave seamless periodic value noise
        val n1 = periodicNoise(u * 4f, v * 4f, 4)
        val n2 = periodicNoise(u * 12f, v * 12f, 12)
        val n3 = periodicNoise(u * 32f, v * 32f, 32)
        val combined = (n1 * 0.52f + n2 * 0.32f + n3 * 0.16f).coerceIn(0f, 1f)
        val roughByte = (minByte + combined * span).toInt().coerceIn(minByte, 255).toByte()
        buf.put(255.toByte())
        buf.put(roughByte)
        buf.put(255.toByte())
        buf.put(255.toByte())
      }
    }
    buf.rewind()
    val texture = Texture.Builder()
      .width(size)
      .height(size)
      .levels(8)
      .sampler(Texture.Sampler.SAMPLER_2D)
      .format(Texture.InternalFormat.RGBA8)
      .usage(Texture.Usage.DEFAULT or Texture.Usage.GEN_MIPMAPPABLE)
      .build(engine)
    texture.setImage(
      engine,
      0,
      Texture.PixelBufferDescriptor(buf, Texture.Format.RGBA, Texture.Type.UBYTE),
    )
    texture.generateMipmaps(engine)
    return texture
  }

  private fun periodicNoise(x: Float, y: Float, period: Int): Float {
    val x0 = floor(x).toInt()
    val y0 = floor(y).toInt()
    val fx = x - x0
    val fy = y - y0
    val sx = fx * fx * (3f - 2f * fx)
    val sy = fy * fy * (3f - 2f * fy)
    val ix0 = ((x0 % period) + period) % period
    val iy0 = ((y0 % period) + period) % period
    val ix1 = (ix0 + 1) % period
    val iy1 = (iy0 + 1) % period
    val a = hash2(ix0, iy0)
    val b = hash2(ix1, iy0)
    val c = hash2(ix0, iy1)
    val d = hash2(ix1, iy1)
    val low = a + (b - a) * sx
    val high = c + (d - c) * sx
    return low + (high - low) * sy
  }

  private fun hash2(x: Int, y: Int): Float {
    var h = x * 374761393 + y * 668265263
    h = (h xor (h ushr 13)) * 1274126177
    h = h xor (h ushr 16)
    return (h and 0x7FFFFFFF).toFloat() / 0x7FFFFFFF.toFloat()
  }

  fun destroy() {
    matteRoughnessTexture?.let { engine.destroyTexture(it) }
    matteRoughnessTexture = null
    satinRoughnessTexture?.let { engine.destroyTexture(it) }
    satinRoughnessTexture = null
  }
}
