package com.example.viewer_flutter

import com.google.android.filament.Engine

/**
 * Spatial calculations, coordinate transformations, and semantic resolution for native BIM cache streaming.
 */
internal object RenderSceneStreamingMath {

  fun nativeCacheChunkDistanceSquared(
    bounds: SceneBounds,
    orbitCenter: ScenePoint,
  ): Double {
    val centerX = (bounds.min.x + bounds.max.x) * 0.5
    val centerY = (bounds.min.y + bounds.max.y) * 0.5
    val centerZ = (bounds.min.z + bounds.max.z) * 0.5
    val dx = centerX - orbitCenter.x
    val dy = centerY - orbitCenter.y
    val dz = centerZ - orbitCenter.z
    return dx * dx + dy * dy + dz * dz
  }

  fun nativeCacheRepresentative(
    chunk: NativeBimCacheChunk,
    objects: List<SceneObject>,
  ): SceneObject? {
    val chunkKind = normalizeKind(chunk.kind)
    val chunkCenterX = (chunk.sourceBounds.min.x + chunk.sourceBounds.max.x) * 0.5
    val chunkCenterY = (chunk.sourceBounds.min.y + chunk.sourceBounds.max.y) * 0.5
    val chunkCenterZ = (chunk.sourceBounds.min.z + chunk.sourceBounds.max.z) * 0.5
    return objects.asSequence()
      .filter { objectData ->
        if (normalizeKind(objectData.kind) != chunkKind || objectData.levelId != chunk.levelId) return@filter false
        val chunkIsGlass = chunk.materialCategory.contains("glass", ignoreCase = true) ||
          chunk.materialCategory.contains("shisha", ignoreCase = true)
        val objectIsGlass = objectData.materialCategory.contains("glass", ignoreCase = true) ||
          objectData.materialCategory.contains("shisha", ignoreCase = true) ||
          (normalizeKind(objectData.kind) == "wall" && RenderSceneStyle.wallSurfaceVariant(objectData) == "glass")
        chunkIsGlass == objectIsGlass
      }
      .minByOrNull { objectData ->
        val centerX = (objectData.bounds.min.x + objectData.bounds.max.x) * 0.5
        val centerY = (objectData.bounds.min.y + objectData.bounds.max.y) * 0.5
        val centerZ = (objectData.bounds.min.z + objectData.bounds.max.z) * 0.5
        val dx = centerX - chunkCenterX
        val dy = centerY - chunkCenterY
        val dz = centerZ - chunkCenterZ
        dx * dx + dy * dy + dz * dz
      }
  }

  fun buildFallbackRepresentative(chunk: NativeBimCacheChunk, index: Int): SceneObject {
    val firstRange = chunk.primitiveRanges.firstOrNull()
    return SceneObject(
      elementId = -(chunk.levelId * 100000L + index + 1L),
      kind = chunk.kind,
      levelId = chunk.levelId,
      selectable = true,
      visibleByDefault = true,
      revision = 1,
      bounds = chunk.sourceBounds,
      mesh = SceneMesh(emptyList(), emptyList()),
      featureEdges = firstRange?.featureEdges ?: emptyList(),
      materialCategory = chunk.materialCategory,
      metadata = firstRange?.metadata ?: emptyMap(),
    )
  }

  fun nativeCacheStreamingCamera(
    orbitCenter: ScenePoint,
    projectionMode: String,
    orbitDistance: Double,
    topDownZoom: Double,
    orbitPitchRadians: Double,
    orbitYawRadians: Double,
  ): NativeSpatialStreamingPolicy.Camera {
    val center = orbitCenter
    val eye = if (projectionMode == "topDown") {
      ScenePoint(center.x, center.y + maxOf(orbitDistance, topDownZoom * 2.5), center.z)
    } else {
      val cosPitch = kotlin.math.cos(orbitPitchRadians)
      ScenePoint(
        center.x + orbitDistance * cosPitch * kotlin.math.cos(orbitYawRadians),
        center.y + orbitDistance * kotlin.math.sin(orbitPitchRadians),
        center.z + orbitDistance * cosPitch * kotlin.math.sin(orbitYawRadians),
      )
    }
    val forward = ScenePoint(center.x - eye.x, center.y - eye.y, center.z - eye.z)
    return NativeSpatialStreamingPolicy.Camera(
      position = ScenePoint(eye.x, -eye.z, eye.y),
      forward = ScenePoint(forward.x, -forward.z, forward.y),
    )
  }

  fun nativeCacheKindMaskVisible(mask: Long, visibleKinds: Set<String>): Boolean {
    if (visibleKinds.isEmpty() || mask == 0L) return true
    return visibleKinds.any { kind ->
      val ordinal = when (normalizeKind(kind)) {
        "wall" -> 2
        "door" -> 3
        "window" -> 4
        "room" -> 5
        "slab" -> 6
        "floor" -> 7
        "ceiling" -> 8
        "roof" -> 9
        "column" -> 10
        "beam" -> 11
        "stair" -> 12
        "proxy" -> 13
        else -> -1
      }
      ordinal >= 0 && (mask and (1L shl ordinal)) != 0L
    }
  }

  fun calculateNativeCacheEdgeBudget(chunkCount: Int): Int {
    return maxOf(
      NATIVE_CACHE_EDGE_SEGMENT_BUDGET,
      chunkCount * 400,
    ).coerceAtMost(350_000)
  }

  fun applyCacheCoordinateTransform(engine: Engine, entity: Int) {
    var transformInstance = engine.transformManager.getInstance(entity)
    if (transformInstance == 0) transformInstance = engine.transformManager.create(entity)
    // Engine: (X, Y plan, Z up). Filament: (X, Y up, -Z plan).
    engine.transformManager.setTransform(
      transformInstance,
      floatArrayOf(
        1f, 0f, 0f, 0f,
        0f, 0f, -1f, 0f,
        0f, 1f, 0f, 0f,
        0f, 0f, 0f, 1f,
      ),
    )
  }
}
