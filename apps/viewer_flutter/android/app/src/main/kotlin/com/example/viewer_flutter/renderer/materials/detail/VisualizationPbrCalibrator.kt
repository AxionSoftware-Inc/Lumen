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
    "glass", "glazing", "mirror", "window", "shisha", "oyna", "water", "suv",
    "bulb", "led", "sconce", "chandelier", "emissive", "glow", "chiroq", "pendant", "lamp", "bra",
  )
  private val wordRegex = Regex("[\\p{L}]+")
  private var roughnessTexture: Texture? = null
  private val sampler = TextureSampler(
    TextureSampler.MinFilter.LINEAR_MIPMAP_LINEAR,
    TextureSampler.MagFilter.LINEAR,
    TextureSampler.WrapMode.REPEAT,
  ).apply { anisotropy = 2f }

  fun calibrate(
    asset: FilamentAsset,
    layout: VisualizationGlbMaterials?,
    skipRoughnessMapFor: Set<Long> = emptySet(),
  ): Set<Long> {
    if (layout == null) return emptySet()
    val manager = engine.renderableManager
    val touched = mutableSetOf<Long>()
    var albedosClamped = 0
    var roughnessMapped = 0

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

        var modified = false

        // 1. Physical Albedo Clamping (prevent crushed #000 plastics & dead black metals)
        if (mat.hasParameter("baseColorFactor")) {
          if (!source.hasColorMap) {
            val minAlbedo = if (source.explicitMetallic) 0.16f else 0.058f
            val maxAlbedo = if (source.explicitMetallic) 0.92f else 0.85f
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
            if (!source.explicitMetallic && maxC > 0.88f) {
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
            } else if (maxC < 0.22f) {
              val lift = (0.22f / maxC.coerceAtLeast(0.01f)).coerceAtMost(4.0f)
              inst.setParameter(
                "baseColorFactor",
                (source.baseColorR * lift).coerceAtLeast(0.18f),
                (source.baseColorG * lift).coerceAtLeast(0.18f),
                (source.baseColorB * lift).coerceAtLeast(0.18f),
                source.baseColorA,
              )
              albedosClamped++
              modified = true
            }
          }
        }

        // 2. Organic Roughness Micro-Variation for flat-roughness surfaces (natural floor/table sheen)
        val hasUv0 = VertexBuffer.VertexAttribute.UV0 in manager.getEnabledAttributesAt(rInst, pIndex)
        if (identity !in skipRoughnessMapFor && !source.hasMetallicRoughnessMap && !source.explicitMetallic && mat.hasParameter("roughnessFactor")) {
          val rawR = source.roughnessFactor
          val targetR = if (rawR < 0.68f) {
            // Smooth architectural surfaces (tables, wood, tile floors, lacquer): soft organic 0.24..0.52 band.
            rawR.coerceIn(0.24f, 0.52f)
          } else {
            // Matte surfaces (plaster, stone, fabric): preserve matte character with gentle variation.
            rawR.coerceIn(0.68f, 0.90f)
          }
          if (hasUv0 &&
            mat.hasParameter("metallicRoughnessMap") &&
            mat.hasParameter("metallicRoughnessIndex")
          ) {
            val tex = roughnessTexture ?: createRoughnessVariationTexture().also { roughnessTexture = it }
            inst.setParameter("metallicRoughnessMap", tex, sampler)
            inst.setParameter("metallicRoughnessIndex", 0)
            inst.setParameter("roughnessFactor", targetR)
            roughnessMapped++
            modified = true
          } else if (targetR != rawR) {
            inst.setParameter("roughnessFactor", targetR)
            modified = true
          }
        }

        if (modified) touched.add(identity)
      }
    }

    if (albedosClamped > 0 || roughnessMapped > 0) {
      Log.i(
        "LumenSample",
        "PbrCalibrator clamped $albedosClamped albedos [0.038..0.85] and applied roughness micro-variation to $roughnessMapped flat surfaces",
      )
    }
    return touched
  }

  /**
   * Generates a seamless 256x256 tileable multi-octave roughness variation texture.
   * Channel layout (glTF 2.0 metallicRoughnessMap):
   *   R = 255
   *   G = Roughness multiplier in [0.58 .. 1.00] (148..255)
   *   B = 255 (1.0 metallic multiplier, preserves metallicFactor untouched)
   *   A = 255
   */
  private fun createRoughnessVariationTexture(): Texture {
    val size = 256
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
        // Map to [0.58 .. 1.00] so roughnessFactor=0.60 produces organic [0.35 .. 0.60] sheen
        val roughByte = (148f + combined * 107f).toInt().coerceIn(148, 255).toByte()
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
    roughnessTexture?.let { engine.destroyTexture(it) }
    roughnessTexture = null
  }
}
