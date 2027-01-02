package com.example.viewer_flutter.renderer.materials.enhancement

import android.util.Log
import com.google.android.filament.Engine
import com.google.android.filament.Box
import com.google.android.filament.Scene
import com.google.android.filament.gltfio.FilamentAsset
import com.example.viewer_flutter.renderer.materials.VisualizationGlbMaterials
import com.example.viewer_flutter.renderer.materials.detail.VisualizationInteriorDetail
import com.example.viewer_flutter.renderer.materials.detail.VisualizationPbrCalibrator

/**
 * The single entry point for automatic imported-material improvement.
 *
 * This library deliberately owns the material taxonomy and enhancement pipeline. Scene
 * loading, lighting, navigation and camera code only receive the set of material
 * instances touched by [enhance]. New material recipes belong here instead of being
 * scattered through the renderer.
 *
 * Glass and water are listed as optical materials because their realism comes from
 * transmission/refraction rather than a fake bump texture. Foliage is listed separately
 * because its realism comes from back-light response and leaf translucency. Their
 * specialized renderers can consume the same taxonomy without changing this library's
 * texture-detail path.
 */
internal class VisualizationMaterialEnhancementLibrary(
  private val engine: Engine,
  scene: Scene,
) {
  enum class MaterialType {
    WOOD,
    PLASTER,
    CONCRETE,
    STONE_TILE,
    FABRIC,
    CARPET,
    LEATHER,
    METAL,
    GLASS,
    WATER,
    FOLIAGE,
  }

  data class MaterialRecipe(
    val type: MaterialType,
    val textureDetail: Boolean,
    val opticalSurface: Boolean,
    val tileMeters: Float,
    val normalStrength: Float,
    val targetRoughness: ClosedFloatingPointRange<Float>,
  )

  /** Public catalog for diagnostics, future material UI and additional render backends. */
  val catalog: List<MaterialRecipe> = listOf(
    MaterialRecipe(MaterialType.WOOD, true, false, 0.26f, 0.24f, 0.46f..0.70f),
    MaterialRecipe(MaterialType.PLASTER, true, false, 0.34f, 0.14f, 0.82f..0.96f),
    MaterialRecipe(MaterialType.CONCRETE, true, false, 0.42f, 0.20f, 0.78f..0.96f),
    MaterialRecipe(MaterialType.STONE_TILE, true, false, 0.25f, 0.18f, 0.34f..0.62f),
    MaterialRecipe(MaterialType.FABRIC, true, false, 0.058f, 0.48f, 0.84f..0.98f),
    MaterialRecipe(MaterialType.CARPET, true, false, 0.115f, 0.56f, 0.88f..1.00f),
    MaterialRecipe(MaterialType.LEATHER, true, false, 0.095f, 0.38f, 0.42f..0.64f),
    MaterialRecipe(MaterialType.METAL, true, false, 0.14f, 0.18f, 0.06f..0.84f),
    MaterialRecipe(MaterialType.GLASS, false, true, 0f, 0f, 0.02f..0.30f),
    MaterialRecipe(MaterialType.WATER, false, true, 0f, 0f, 0.01f..0.18f),
    MaterialRecipe(MaterialType.FOLIAGE, false, true, 0.08f, 0.12f, 0.55f..0.92f),
  )

  private val interiorDetail = VisualizationInteriorDetail(engine)
  private val pbrCalibrator = VisualizationPbrCalibrator(engine)
  private val architecturalBevel = ArchitecturalBevelController(engine, scene)

  /**
   * Enhances imported PBR materials without taking ownership of scene, light or camera
   * state. The original color maps remain authored; generated detail is applied to the
   * normal/ORM response and physically invalid PBR factors are repaired.
   */
  fun enhance(
    asset: FilamentAsset,
    layout: VisualizationGlbMaterials?,
    isExterior: Boolean,
    structuralBounds: Box? = null,
  ): Set<Long> {
    if (layout == null) return emptySet()
    val detailed = interiorDetail.apply(asset, layout)
    val calibrated = pbrCalibrator.calibrate(
      asset = asset,
      layout = layout,
      skipRoughnessMapFor = detailed,
      isExterior = isExterior,
    )
    if (!isExterior && structuralBounds != null) {
      architecturalBevel.apply(asset, layout, structuralBounds)
    }
    Log.i(
      "LumenSample",
      "MaterialEnhancementLibrary types=${catalog.size} detailed=${detailed.size} calibrated=${calibrated.size} ext=$isExterior",
    )
    return detailed + calibrated
  }

  fun destroy() {
    interiorDetail.destroy()
    pbrCalibrator.destroy()
    architecturalBevel.destroy()
  }
}
