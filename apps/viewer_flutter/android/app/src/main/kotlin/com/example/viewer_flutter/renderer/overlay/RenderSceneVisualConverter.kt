package com.example.viewer_flutter

/**
 * Converts high-level SceneObject representations into NativeVisualObject instances
 * for the fast Canvas 2D/3D selection and linework overlay.
 */
internal object RenderSceneVisualConverter {

  fun toVisualObject(
    objectData: SceneObject,
    projectionMode: String,
    totalSceneObjectCount: Int,
    visualObjectCache: MutableMap<Long, CachedVisualObject>,
    isFamilyPlanSymbol: Boolean,
    isImportedMesh: Boolean,
    overlayBudget: Int?,
    meshGeometry: Pair<List<ScenePoint>, List<IntArray>>?,
    wallAxis: WallAxis?,
  ): NativeVisualObject {
    val elementId = objectData.elementId
    val isSection = projectionMode == "section"
    val largeIfcProxy = normalizeKind(objectData.kind) == "proxy" &&
      !isImportedMesh &&
      totalSceneObjectCount >= 256
    if (elementId != null) {
      val cached = visualObjectCache[elementId]
      if (cached != null &&
        cached.revision == objectData.revision &&
        cached.isSection == isSection &&
        cached.isFamilyPlanSymbol == isFamilyPlanSymbol &&
        cached.largeIfcProxy == largeIfcProxy &&
        cached.positionCount == objectData.mesh.vertexCount &&
        cached.indexCount == objectData.mesh.indexCount &&
        cached.featureEdgeCount == objectData.featureEdges.size
      ) {
        return cached.visualObject
      }
    }
    val sourcePoints = meshGeometry?.first
      ?: RenderSceneGeometryUtils.boxCorners(objectData.bounds).map(RenderSceneGeometryUtils::toFilamentPoint)
    val sourceTriangles = meshGeometry?.second ?: listOf(
      intArrayOf(0, 1, 2), intArrayOf(0, 2, 3), intArrayOf(4, 6, 5), intArrayOf(4, 7, 6),
      intArrayOf(0, 4, 5), intArrayOf(0, 5, 1), intArrayOf(1, 5, 6), intArrayOf(1, 6, 2),
      intArrayOf(2, 6, 7), intArrayOf(2, 7, 4), intArrayOf(3, 7, 4), intArrayOf(3, 4, 0),
    )
    if (objectData.featureEdges.isNotEmpty()) {
      val edgePointBase = sourcePoints.size
      val edgePoints = objectData.featureEdges.flatMap { edge ->
        listOf(RenderSceneGeometryUtils.toFilamentPoint(edge.start), RenderSceneGeometryUtils.toFilamentPoint(edge.end))
      }
      val points = sourcePoints + edgePoints
      val visual = NativeVisualObject(
        elementId = objectData.elementId,
        kind = resolveVisualKind(objectData.kind, objectData.metadata),
        selectable = objectData.selectable,
        bounds = RenderSceneGeometryUtils.boundsForPoints(sourcePoints),
        metadata = if (objectData.levelId != null && !objectData.metadata.containsKey("level_id")) {
          objectData.metadata + ("level_id" to objectData.levelId.toString())
        } else {
          objectData.metadata
        },
        points = points,
        triangles = sourceTriangles,
        featureEdges = objectData.featureEdges.indices.map { index ->
          NativeVisualEdge(
            first = edgePointBase + index * 2,
            second = edgePointBase + index * 2 + 1,
            triangleIndices = intArrayOf(),
            sharp = true,
            wallAxis = wallAxis,
          )
        },
        levelId = objectData.levelId,
      )
      if (elementId != null) {
        visualObjectCache[elementId] = CachedVisualObject(
          revision = objectData.revision,
          isSection = isSection,
          isFamilyPlanSymbol = isFamilyPlanSymbol,
          largeIfcProxy = largeIfcProxy,
          positionCount = objectData.mesh.vertexCount,
          indexCount = objectData.mesh.indexCount,
          featureEdgeCount = objectData.featureEdges.size,
          visualObject = visual,
        )
      }
      return visual
    }
    var points = sourcePoints
    val triangles = sourceTriangles
    var featureEdges = if (totalSceneObjectCount >= 500 && !isSection) {
      emptyList()
    } else {
      RenderSceneEdgeTopology.featureEdges(
        sourcePoints,
        sourceTriangles,
        creaseDotThreshold = if (normalizeKind(objectData.kind) == "roof") 0.995 else 0.90,
        includeBoundaryEdges = true,
      )
    }
    if (isImportedMesh) {
      featureEdges = RenderSceneEdgeTopology.cleanImportedEdges(sourcePoints, featureEdges)
    }
    if (isImportedMesh && featureEdges.isEmpty() && meshGeometry != null) {
      val envelopePoints = RenderSceneGeometryUtils.boxCorners(objectData.bounds).map(RenderSceneGeometryUtils::toFilamentPoint)
      val offset = points.size
      points = points + envelopePoints
      val envelopeEdges = listOf(
        0 to 1, 1 to 2, 2 to 3, 3 to 0,
        4 to 5, 5 to 6, 6 to 7, 7 to 4,
        0 to 4, 1 to 5, 2 to 6, 3 to 7,
      ).map { (first, second) ->
        NativeVisualEdge(
          first = offset + first,
          second = offset + second,
          triangleIndices = intArrayOf(),
          sharp = true,
        )
      }
      featureEdges = envelopeEdges
    }
    if (wallAxis != null) {
      featureEdges = RenderSceneEdgeTopology.wallFaceEdges(
        points,
        featureEdges,
        wallAxis.start,
        wallAxis.end,
      )
    }
    val overlayEdges = if (isImportedMesh) {
      (featureEdges.filter { it.sharp } + featureEdges.filterNot { it.sharp })
        .take(384)
    } else {
      featureEdges
    }
    val visual = NativeVisualObject(
      elementId = objectData.elementId,
      kind = resolveVisualKind(objectData.kind, objectData.metadata),
      selectable = objectData.selectable,
      bounds = RenderSceneGeometryUtils.boundsForPoints(points),
      metadata = buildMap {
        putAll(objectData.metadata)
        if (objectData.levelId != null && !containsKey("level_id")) {
          put("level_id", objectData.levelId.toString())
        }
        if (isImportedMesh) put("external_mesh", "true")
      },
      points = points,
      triangles = triangles,
      featureEdges = overlayEdges,
      levelId = objectData.levelId,
    )
    if (elementId != null) {
      visualObjectCache[elementId] = CachedVisualObject(
        revision = objectData.revision,
        isSection = isSection,
        isFamilyPlanSymbol = isFamilyPlanSymbol,
        largeIfcProxy = largeIfcProxy,
        positionCount = objectData.mesh.vertexCount,
        indexCount = objectData.mesh.indexCount,
        featureEdgeCount = objectData.featureEdges.size,
        visualObject = visual,
      )
    }
    return visual
  }
}
