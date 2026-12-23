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
    "roof", "membrane", "insulation", "carpet", "rug", "fabric", "cloth", "linen", "ceiling",
    "shift", "matte", "flat", "paint", "painted",
  )
  private val woodArchWords = setOf(
    "wood", "oak", "walnut", "pine", "timber", "plywood", "laminate", "veneer", "parquet", "yogoch",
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
        val tokens = wordRegex.findAll(lower).map { it.value }.toSet()
        if (tokens.any { it in glassOrLampWords }) continue
        val isMatteArch = tokens.any { it in matteArchWords }
        val isWood = tokens.any { it in woodArchWords }
        val isDielectricByName = isMatteArch || isWood || tokens.any { it in dielectricFinishWords }
        // Repair broken exports where plain walls/plaster/concrete/wood/painted surfaces were mistakenly marked metallic.
        val falseMetallicFixed = if (source.explicitMetallic && isDielectricByName &&
          !source.hasMetallicRoughnessMap && mat.hasParameter("metallicFactor")
        ) {
          inst.setParameter("metallicFactor", 0f)
          glareSanitized++
          true
        } else {
          false
        }
        val treatAsMetallic = source.explicitMetallic && !falseMetallicFixed

        var modified = false

        // 1. Physical Albedo Clamping (prevent crushed #000 plastics & dead black metals without washing out hues)
        if (mat.hasParameter("baseColorFactor")) {
          if (!source.hasColorMap) {
            val minAlbedo = if (treatAsMetallic) 0.16f else 0.068f
            val maxAlbedo = if (treatAsMetallic) 0.92f else 0.85f
            val r = source.baseColorR.coerceIn(minAlbedo, maxAlbedo)
            val g = source.baseColorG.coerceIn(minAlbedo, maxAlbedo)
            val b = source.baseColorB.coerceIn(minAlbedo, maxAlbedo)
            if (r != source.baseColorR || g != source.baseColorG || b != source.baseColorB) {
              inst.setParameter("baseColorFactor", r, g, b, source.baseColorA)
              albedosClamped++
              modified = true
            }
          } else {
            val maxC = max(source.baseColorR, max(source.baseColorG, source.baseColorB))
            if (!treatAsMetallic && maxC > 0.88f) {
              val scale = 0.88f / maxC
              inst.setParameter(
                "baseColorFactor",
                source.baseColorR * scale,
                source.baseColorG * scale,
                source.baseColorB * scale,
                source.baseColorA,
              )
              albedosClamped++
              modified = true
            } else if (maxC in 1e-4f..0.10f) {
              // Proportional lift preserves dark wood/leather/fabric hue instead of crushing to black.
              val lift = (0.10f / maxC).coerceAtMost(4.5f)
              inst.setParameter(
                "baseColorFactor",
                source.baseColorR * lift,
                source.baseColorG * lift,
                source.baseColorB * lift,
                source.baseColorA,
              )
              albedosClamped++
              modified = true
            }
          }
        }

        // 2. Sanitize false gloss & metallic reflectance on plain architectural dielectric surfaces.
        if (!source.hasMetallicRoughnessMap && !treatAsMetallic && mat.hasParameter("roughnessFactor")) {
          val rawR = source.roughnessFactor
          val minRough = when {
            isMatteArch -> 0.80f
            isWood -> 0.50f
            isExterior && !source.hasSurfaceMaps && rawR < 0.45f -> 0.72f
            rawR < 0.25f && !source.hasSurfaceMaps -> 0.48f
            else -> 0.28f
          }
          val targetR = if (rawR >= 0.65f) {
            rawR.coerceIn(minRough.coerceAtLeast(0.70f), 0.96f)
          } else {
            rawR.coerceIn(minRough, if (isMatteArch) 0.96f else 0.72f)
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
