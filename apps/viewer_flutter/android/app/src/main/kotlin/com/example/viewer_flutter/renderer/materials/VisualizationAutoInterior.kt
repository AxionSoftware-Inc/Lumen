package com.example.viewer_flutter.renderer.materials

import android.util.Log
import com.google.android.filament.Box
import com.google.android.filament.Engine
import com.google.android.filament.Material
import com.google.android.filament.MaterialInstance
import com.google.android.filament.gltfio.FilamentAsset
import java.util.Locale

/**
 * Universal, non-destructive interior PBR sanitizer & 2700K–3000K fixture detector.
 *
 * Preserves 100% of authored GLB textures, normal maps, and material finishes.
 * Performs two universal physical corrections:
 *  1. Prevents raw `roughnessFactor = 0.0` mirror-plastic glare on untextured legacy
 *     non-metallic, non-glass opaque surfaces.
 *  2. Detects architectural light fixtures (pendants, sconces, bulbs, or neutral/warm
 *     emissive materials in any GLB), calibrates them to warm 2700K–3000K tungsten,
 *     and records their world-space positions for soft Area-Light-feel fill pools.
 */
internal class VisualizationAutoInterior(private val engine: Engine) {
  private val lampWords = setOf(
    "bulb", "led", "sconce", "chandelier", "emissive", "glow", "chiroq",
    "pendant", "lamp", "bra", "downlight", "spotlight", "lampa", "svet",
  )
  private val glassWords = setOf("glass", "glazing", "mirror", "window", "shisha", "oyna")
  private val wordRegex = Regex("[\\p{L}]+")

  private val lamps = mutableMapOf<MaterialInstance, FloatArray>()
  private val detectedFixtures = mutableListOf<FloatArray>()
  val fixturePositions: List<FloatArray>
    get() = detectedFixtures

  fun applyIfInterior(
    asset: FilamentAsset,
    layout: VisualizationGlbMaterials?,
    isExterior: Boolean,
  ): Set<Long> {
    lamps.clear()
    detectedFixtures.clear()
    if (isExterior || layout == null) return emptySet()
    val manager = engine.renderableManager
    val tm = engine.transformManager
    val touched = mutableSetOf<Long>()
    val box = Box()
    val mat4 = FloatArray(16)
    var lampsLit = 0
    var glareFixed = 0

    for (entity in asset.renderableEntities) {
      val rInst = manager.getInstance(entity)
      if (rInst == 0) continue
      val primCount = manager.getPrimitiveCount(rInst)
      if (primCount <= 0) continue

      val names = List(primCount) { manager.getMaterialInstanceAt(rInst, it).name.orEmpty() }
      val slots = layout.primitives(asset.getName(entity).orEmpty(), names)
      var entityIsLamp = false

      for (pIndex in 0 until primCount) {
        val inst = manager.getMaterialInstanceAt(rInst, pIndex)
        val identity = inst.nativeObject
        val mat = inst.material

        val lower = names[pIndex].lowercase(Locale.ROOT)
        val tokens = wordRegex.findAll(lower).map { it.value }.toSet()
        val source = slots?.getOrNull(pIndex)?.let { layout.description(it.material) }
          ?: layout.description(names[pIndex]) ?: continue

        val isNamedLamp = tokens.any { it in lampWords } && !source.hasColorMap
        val isEmissiveLamp = source.isArchitecturalLampEmissive
        if (isNamedLamp || isEmissiveLamp) {
          entityIsLamp = true
          if (identity !in touched && mat.hasParameter("emissiveFactor")) {
            // Calibrate to rich 2700K–2900K warm architectural tungsten glow.
            lamps[inst] = if (source.transmission || mat.blendingMode != Material.BlendingMode.OPAQUE) {
              floatArrayOf(2.5f, 1.55f, 0.65f)
            } else {
              floatArrayOf(3.4f, 2.15f, 0.95f)
            }
            touched.add(identity)
            lampsLit++
          }
          continue
        }

        if (identity in touched || mat.blendingMode != Material.BlendingMode.OPAQUE) continue

        // Preserve all authored PBR maps and intentional metals/glass.
        if (source.hasSurfaceMaps || source.explicitMetallic || source.transparent || source.unlit) continue
        if (tokens.any { it in glassWords }) continue

        // Only fix broken roughness=0.0 legacy exports that look like wet plastic.
        if (source.mirrorLike && mat.hasParameter("roughnessFactor")) {
          inst.setParameter("roughnessFactor", 0.36f)
          touched.add(identity)
          glareFixed++
        }
      }

      if (entityIsLamp) {
        manager.getAxisAlignedBoundingBox(rInst, box)
        val c = box.center
        val tInst = tm.getInstance(entity)
        if (tInst != 0) {
          tm.getWorldTransform(tInst, mat4)
          val wx = mat4[0] * c[0] + mat4[4] * c[1] + mat4[8] * c[2] + mat4[12]
          val wy = mat4[1] * c[0] + mat4[5] * c[1] + mat4[9] * c[2] + mat4[13]
          val wz = mat4[2] * c[0] + mat4[6] * c[1] + mat4[10] * c[2] + mat4[14]
          detectedFixtures.add(floatArrayOf(wx, wy, wz))
        } else {
          detectedFixtures.add(floatArrayOf(c[0], c[1], c[2]))
        }
      }
    }

    if (touched.isNotEmpty() || detectedFixtures.isNotEmpty()) {
      Log.i(
        "LumenSample",
        "AutoInterior sanitized $glareFixed glare materials, warmed $lampsLit lamps (2800K), detected ${detectedFixtures.size} fixture meshes",
      )
    }
    return touched
  }

  fun setLampIntensity(scale: Float) {
    for ((material, rgb) in lamps) {
      material.setParameter("emissiveFactor", rgb[0] * scale, rgb[1] * scale, rgb[2] * scale)
    }
  }

  fun destroy() {
    lamps.clear()
    detectedFixtures.clear()
  }
}
