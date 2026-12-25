package com.example.viewer_flutter.renderer.environment

import com.example.viewer_flutter.renderer.contracts.WATER_LAYER
import com.example.viewer_flutter.renderer.contracts.VisualizationWaterPlane
import com.google.android.filament.Box
import com.google.android.filament.Engine
import com.google.android.filament.gltfio.FilamentAsset
import kotlin.math.abs

/**
 * Scans loaded GLB renderables for `LumenWater` surfaces, isolates exterior
 * horizontal water meshes onto [WATER_LAYER], and returns the dominant planar
 * water bounds for planar reflection rendering.
 */
internal object WaterPlaneDetector {
  data class Result(
    val hasAnimatedWater: Boolean,
    val waterPlane: VisualizationWaterPlane?,
  )

  fun refresh(
    engine: Engine,
    asset: FilamentAsset,
    isExterior: Boolean,
    trackedWaterEntities: MutableSet<Int>,
  ): Result {
    val manager = engine.renderableManager
    for (entity in trackedWaterEntities) {
      manager.setLayerMask(manager.getInstance(entity), 1 or WATER_LAYER, 1)
    }
    trackedWaterEntities.clear()
    var hasAnimatedWater = false
    var waterPlane: VisualizationWaterPlane? = null
    for (entity in asset.renderableEntities) {
      val instance = manager.getInstance(entity)
      if (instance == 0) continue
      val primitives = 0 until manager.getPrimitiveCount(instance)
      val water = primitives.count { manager.getMaterialInstanceAt(instance, it).material.name == "LumenWater" }
      if (water == 0) continue
      hasAnimatedWater = true
      if (isExterior && water == primitives.count()) {
        trackedWaterEntities.add(entity)
        manager.setLayerMask(instance, 1 or WATER_LAYER, WATER_LAYER)
        val plane = horizontalWaterPlane(engine, entity, manager.getAxisAlignedBoundingBox(instance, Box()))
        if (plane != null && plane.area > (waterPlane?.area ?: 0f)) waterPlane = plane
      }
    }
    return Result(hasAnimatedWater = hasAnimatedWater, waterPlane = waterPlane)
  }

  private fun horizontalWaterPlane(engine: Engine, entity: Int, box: Box): VisualizationWaterPlane? {
    val transforms = engine.transformManager
    val instance = transforms.getInstance(entity)
    if (instance == 0) return null
    val matrix = transforms.getWorldTransform(instance, FloatArray(16))
    val center = box.center
    val extents = box.halfExtent
    val world = FloatArray(3) { i ->
      matrix[i] * center[0] + matrix[i + 4] * center[1] + matrix[i + 8] * center[2] + matrix[i + 12]
    }
    val half = FloatArray(3) { i ->
      abs(matrix[i]) * extents[0] + abs(matrix[i + 4]) * extents[1] + abs(matrix[i + 8]) * extents[2]
    }
    if (half[1] > minOf(half[0], half[2]) * .03f || minOf(half[0], half[2]) < .1f) return null
    return VisualizationWaterPlane(
      world[1] + half[1],
      world[0] - half[0],
      world[0] + half[0],
      world[2] - half[2],
      world[2] + half[2],
    )
  }
}
