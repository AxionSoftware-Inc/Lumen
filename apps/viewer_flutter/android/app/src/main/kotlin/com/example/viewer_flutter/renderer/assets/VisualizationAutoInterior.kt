package com.example.viewer_flutter

import android.util.Log
import com.google.android.filament.Engine
import com.google.android.filament.Material
import com.google.android.filament.gltfio.FilamentAsset
import java.util.Locale

/**
 * Lightweight, non-destructive interior PBR sanitizer.
 *
 * Preserves 100% of authored GLB textures, normal maps, and material finishes.
 * Only performs two safe physical corrections:
 *  1. Prevents raw `roughnessFactor = 0.0` mirror-plastic glare on untextured/legacy
 *     non-metallic, non-glass opaque surfaces.
 *  2. Adds warm emissive glow to explicitly named lamp bulbs (`bulb`, `led`, `chiroq`, `emissive`).
 */
internal class VisualizationAutoInterior(private val engine: Engine) {
  private val lampWords = setOf("bulb", "led", "sconce", "chandelier", "emissive", "glow", "chiroq")
  private val glassWords = setOf("glass", "glazing", "mirror", "window", "shisha", "oyna")
  private val wordRegex = Regex("[\\p{L}]+")

  fun applyIfInterior(
    asset: FilamentAsset,
    layout: VisualizationGlbMaterials?,
    isExterior: Boolean,
  ): Set<Long> {
    if (isExterior || layout == null) return emptySet()
    val manager = engine.renderableManager
    val touched = mutableSetOf<Long>()
    var lampsLit = 0
    var glareFixed = 0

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

        val lower = names[pIndex].lowercase(Locale.ROOT)
        val tokens = wordRegex.findAll(lower).map { it.value }.toSet()
        val source = slots?.getOrNull(pIndex)?.let { layout.description(it.material) }
          ?: layout.description(names[pIndex]) ?: continue

        if (tokens.any { it in lampWords }) {
          if (mat.hasParameter("emissiveFactor")) {
            inst.setParameter("emissiveFactor", 3.2f, 2.3f, 1.3f)
            touched.add(identity)
            lampsLit++
          }
          continue
        }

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
    }

    if (touched.isNotEmpty()) {
      Log.i("LumenSample", "AutoInterior sanitized $glareFixed glare materials and lit $lampsLit lamps")
    }
    return touched
  }

  fun destroy() {}
}
