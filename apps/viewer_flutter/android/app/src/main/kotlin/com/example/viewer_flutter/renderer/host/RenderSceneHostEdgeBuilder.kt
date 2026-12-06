package com.example.viewer_flutter

import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.max
import kotlin.math.min

/**
 * Extracts and optimizes geometric contour and feature edges for native BIM
 * cache chunks and individual live scene objects.
 */
internal object RenderSceneHostEdgeBuilder {

  const val IMPORTED_MESH_EDGE_SEGMENT_BUDGET = 48_000
  const val IMPORTED_MESH_EDGE_SEGMENT_LIMIT_SMALL_SCENE = 384
  const val IMPORTED_MESH_EDGE_SEGMENT_LIMIT_LARGE_SCENE = 128

  fun capGenericMeshEdges(
    objectData: SceneObject,
    edges: List<NativeVisualEdge>,
    sceneObjectCount: Int,
    importedMeshEdgeBudgetRemaining: Int,
    onBudgetConsumed: (Int) -> Unit = {},
  ): List<NativeVisualEdge> {
    if (normalizeKind(objectData.kind) != "proxy") return edges
    val perObjectLimit = if (sceneObjectCount > 600) {
      IMPORTED_MESH_EDGE_SEGMENT_LIMIT_LARGE_SCENE
    } else {
      IMPORTED_MESH_EDGE_SEGMENT_LIMIT_SMALL_SCENE
    }
    val allowed = min(perObjectLimit, importedMeshEdgeBudgetRemaining)
    if (allowed <= 0) return emptyList()
    val capped = RenderSceneEdgeTopology.capEdges(edges, allowed)
    onBudgetConsumed(capped.size)
    return capped
  }

  fun capNativeCacheEdges(
    edges: List<NativeVisualEdge>,
    nativeCacheEdgeBudgetRemaining: Int,
    onBudgetConsumed: (Int) -> Unit = {},
  ): List<NativeVisualEdge> {
    // A cache primitive can contain many imported detail triangles. Keep a
    // balanced contour subset per semantic object so all objects receive
    // readable architectural contours without exhausting the global segment budget.
    val allowed = min(384, nativeCacheEdgeBudgetRemaining)
    if (allowed <= 0) return emptyList()
    val capped = RenderSceneEdgeTopology.capEdges(edges, allowed)
    onBudgetConsumed(capped.size)
    return capped
  }

  fun keepIsometricColumnEdges(
    points: List<ScenePoint>,
    edges: List<NativeVisualEdge>,
    projectionMode: String,
  ): List<NativeVisualEdge> {
    if (projectionMode != "isometric") return edges
    return edges.filter { edge ->
      val first = points.getOrNull(edge.first) ?: return@filter false
      val second = points.getOrNull(edge.second) ?: return@filter false
      val dx = kotlin.math.abs(second.x - first.x)
      val dy = kotlin.math.abs(second.y - first.y)
      val dz = kotlin.math.abs(second.z - first.z)
      // A box column's vertical edges are the useful 3D linework. Horizontal
      // top/bottom edges overlap slabs and make the column read too heavy.
      dy > 0.05 && dy > max(dx, dz) * 3.0
    }
  }

  fun keepIsometricFloorEdges(
    points: List<ScenePoint>,
    edges: List<NativeVisualEdge>,
    projectionMode: String,
  ): List<NativeVisualEdge> {
    if (projectionMode != "isometric" && projectionMode != "topDown") return edges
    val bounds = RenderSceneGeometryUtils.boundsForPoints(points)
    val maxY = bounds.max.y
    return edges.filter { edge ->
      val first = points.getOrNull(edge.first) ?: return@filter false
      val second = points.getOrNull(edge.second) ?: return@filter false
      val dy = kotlin.math.abs(second.y - first.y)
      val dxz = kotlin.math.sqrt(
        (second.x - first.x) * (second.x - first.x) +
          (second.z - first.z) * (second.z - first.z),
      )
      // A floor's horizontal perimeter is the useful architectural linework.
      // Vertical thickness edges and duplicate bottom contours overlap adjacent
      // structures and create heavy distorted corner clusters.
      if (dy > 0.02 && dy >= dxz * 0.25) return@filter false
      val avgY = (first.y + second.y) * 0.5
      val isPerimeter = kotlin.math.abs(avgY - maxY) <= 0.08 ||
        kotlin.math.abs(avgY - bounds.min.y) <= 0.08 ||
        (bounds.max.y - bounds.min.y) <= 0.25
      isPerimeter
    }
  }

  /**
   * Builds a small edge-only view of a streamed cache chunk. The face chunk
   * keeps its direct native buffers and its cache transform; this temporary
   * CPU view only decodes the triangles needed for linework and uploads a
   * separate, already-transformed edge mesh.
   */
  fun nativeCacheEdgeGeometry(
    chunk: NativeBimCacheChunk,
    projectionMode: String,
    edgeGeometryPixelsPerMeter: Double,
    nativeCacheEdgeBudgetRemaining: Int,
    onBudgetConsumed: (Int) -> Unit = {},
  ): GeometryData? {
    val kind = normalizeKind(chunk.kind)
    if (kind == "ceiling") return null
    val isCoreArchitectural = kind in setOf(
      "wall", "roof", "floor", "slab", "column", "beam", "stair", "door", "window", "curtainwall",
    )
    if (!isCoreArchitectural && nativeCacheEdgeBudgetRemaining <= 0) return null

    val vertexCount = chunk.positions.capacity() / 12
    val indexCount = chunk.indices.capacity()
    if (vertexCount <= 0 || indexCount < 3) return null

    var remainingBudget = if (isCoreArchitectural) {
      max(nativeCacheEdgeBudgetRemaining, 4096)
    } else {
      nativeCacheEdgeBudgetRemaining
    }
    fun consume(amount: Int) {
      remainingBudget -= amount
      onBudgetConsumed(amount)
    }

    val positionBuffer = chunk.positions.duplicate()
      .order(ByteOrder.nativeOrder())
      .apply { rewind() }
    val indexBuffer = chunk.indices.duplicate().apply { rewind() }
    fun readPoint(sourceIndex: Int): ScenePoint? {
      if (sourceIndex !in 0 until vertexCount) return null
      val byteOffset = sourceIndex * 12
      val point = ScenePoint(
        positionBuffer.getFloat(byteOffset).toDouble(),
        positionBuffer.getFloat(byteOffset + 4).toDouble(),
        positionBuffer.getFloat(byteOffset + 8).toDouble(),
      )
      if (!point.x.isFinite() || !point.y.isFinite() || !point.z.isFinite()) return null
      return RenderSceneGeometryUtils.toFilamentPoint(point)
    }

    val edgePoints = mutableListOf<ScenePoint>()
    val edgeTriangles = mutableListOf<IntArray>()
    val edges = mutableListOf<NativeVisualEdge>()
    val ranges = chunk.primitiveRanges.ifEmpty {
      listOf(NativeBimCachePrimitiveRange(0, indexCount, chunk.kind))
    }

    fun appendPrimitiveRange(range: NativeBimCachePrimitiveRange) {
      if (remainingBudget <= 0) return
      val rangeKind = normalizeKind(range.kind)
      if ((rangeKind == "wall" || rangeKind == "roof" || rangeKind == "floor" || rangeKind == "slab" || rangeKind == "door" || rangeKind == "window" || rangeKind == "stair") && range.featureEdges.isNotEmpty()) {
        val points = range.featureEdges.flatMap { edge ->
          listOf(RenderSceneGeometryUtils.toFilamentPoint(edge.start), RenderSceneGeometryUtils.toFilamentPoint(edge.end))
        }
        val axis = if (rangeKind == "wall") RenderSceneGeometryUtils.wallAxisEndpoints(range.metadata) else null
        val directEdges = range.featureEdges.indices.map { edgeIndex ->
          NativeVisualEdge(
            first = edgeIndex * 2,
            second = edgeIndex * 2 + 1,
            triangleIndices = intArrayOf(),
            sharp = true,
            wallAxis = axis,
          )
        }
        val boundedEdges = capNativeCacheEdges(directEdges, remainingBudget, ::consume)
        if (boundedEdges.isEmpty()) return
        val pointBase = edgePoints.size
        edgePoints.addAll(points)
        boundedEdges.forEach { edge ->
          edges.add(edge.copy(first = edge.first + pointBase, second = edge.second + pointBase))
        }
        return
      }
      val firstIndex = range.firstIndex.coerceAtLeast(0)
      if (firstIndex >= indexCount) return
      val requestedEnd = range.firstIndex.toLong() + range.indexCount.toLong()
      val endIndex = min(indexCount.toLong(), requestedEnd).toInt()
      val triangleEnd = endIndex - ((endIndex - firstIndex) % 3)
      if (triangleEnd - firstIndex < 3) return

      // Build a private local topology for this semantic primitive. The cache
      // intentionally batches many objects into one GPU chunk, but adjacency
      // must never join the last triangle of one object to the first triangle
      // of another object. Local points also keep this pass linear instead of
      // re-welding the entire large chunk once per primitive.
      val points = mutableListOf<ScenePoint>()
      val localBySourceIndex = hashMapOf<Int, Int>()
      val localByPointKey = hashMapOf<EdgePointKey, Int>()
      fun readLocalPoint(sourceIndex: Int): Int? {
        if (sourceIndex !in 0 until vertexCount) return null
        val existing = localBySourceIndex[sourceIndex]
        if (existing != null) return existing
        val point = readPoint(sourceIndex) ?: return null
        val key = EdgePointKey(
          kotlin.math.round(point.x * 1000.0).toLong(),
          kotlin.math.round(point.y * 1000.0).toLong(),
          kotlin.math.round(point.z * 1000.0).toLong(),
        )
        val welded = localByPointKey[key]
        if (welded != null) {
          localBySourceIndex[sourceIndex] = welded
          return welded
        }
        val localIndex = points.size
        points.add(point)
        localBySourceIndex[sourceIndex] = localIndex
        localByPointKey[key] = localIndex
        return localIndex
      }
      val triangles = mutableListOf<IntArray>()
      var offset = firstIndex
      while (offset + 2 < triangleEnd) {
        val first = readLocalPoint(indexBuffer.get(offset))
        val second = readLocalPoint(indexBuffer.get(offset + 1))
        val third = readLocalPoint(indexBuffer.get(offset + 2))
        if (first != null && second != null && third != null) {
          val a = points[first]
          val b = points[second]
          val c = points[third]
          val normal = RenderSceneGeometryUtils.triangleNormal(a, b, c)
          if (normal.any { kotlin.math.abs(it) > 1.0e-9 }) {
            triangles.add(intArrayOf(first, second, third))
          }
        }
        offset += 3
      }
      if (points.isEmpty() || triangles.isEmpty()) return

      val isMepPrimitive = chunk.materialCategory.startsWith("detail:#", ignoreCase = true) ||
        range.metadata["discipline"]?.equals("mep", ignoreCase = true) == true
      val minimumLength = when {
        isMepPrimitive -> 0.015
        rangeKind == "wall" -> 0.18
        rangeKind == "window" || rangeKind == "door" -> 0.02
        rangeKind == "column" || rangeKind == "beam" -> 0.10
        rangeKind == "stair" -> 0.08
        else -> 0.12
      }
      val creaseDotThreshold = when {
        rangeKind == "roof" -> 0.995
        isMepPrimitive -> 0.75
        else -> 0.90
      }
      val localEdges = RenderSceneEdgeTopology.featureEdges(
        points,
        triangles,
        creaseDotThreshold = creaseDotThreshold,
        includeBoundaryEdges = true,
      ).filter { edge ->
        val first = points.getOrNull(edge.first) ?: return@filter false
        val second = points.getOrNull(edge.second) ?: return@filter false
        val dx = second.x - first.x
        val dy = second.y - first.y
        val dz = second.z - first.z
        val lengthSquared = dx * dx + dy * dy + dz * dz
        if (lengthSquared < minimumLength * minimumLength) return@filter false
        val boundary = edge.triangleIndices.size == 1
        val minBoundary = when {
          isMepPrimitive -> 0.02
          rangeKind == "window" || rangeKind == "door" -> 0.03
          rangeKind == "wall" || rangeKind == "roof" -> 0.08
          else -> 0.12
        }
        val longBoundary = boundary && lengthSquared >= (minBoundary * minBoundary)
        val isFeature = (!boundary && edge.sharp) || longBoundary
        isFeature
      }
      val rangeWallAxis = if (rangeKind == "wall" && projectionMode != "section") {
        RenderSceneGeometryUtils.wallAxisEndpoints(range.metadata)
      } else {
        null
      }
      val wallFaceEdges = if (rangeKind == "wall" && rangeWallAxis != null) {
        RenderSceneEdgeTopology.wallFaceEdges(
          points,
          localEdges,
          rangeWallAxis.start,
          rangeWallAxis.end,
        ).map { edge -> edge.copy(wallAxis = rangeWallAxis) }
      } else {
        localEdges
      }
      val localBounds = RenderSceneGeometryUtils.boundsForPoints(points)
      val stableEdges = if (rangeKind == "column") {
        keepIsometricColumnEdges(points, wallFaceEdges, projectionMode)
      } else if (rangeKind == "floor" || rangeKind == "slab") {
        keepIsometricFloorEdges(points, wallFaceEdges, projectionMode)
      } else {
        wallFaceEdges
      }
      val boundedEdges = capNativeCacheEdges(stableEdges, remainingBudget, ::consume)
      if (boundedEdges.isEmpty()) return
      val localCenter = ScenePoint(
        (localBounds.min.x + localBounds.max.x) * 0.5,
        (localBounds.min.y + localBounds.max.y) * 0.5,
        (localBounds.min.z + localBounds.max.z) * 0.5,
      )
      val pointBase = edgePoints.size
      val triangleBase = edgeTriangles.size
      edgePoints.addAll(points)
      triangles.forEach { triangle ->
        edgeTriangles.add(intArrayOf(
          triangle[0] + pointBase,
          triangle[1] + pointBase,
          triangle[2] + pointBase,
        ))
      }
      boundedEdges.forEach { edge ->
        edges.add(
          NativeVisualEdge(
            first = edge.first + pointBase,
            second = edge.second + pointBase,
            triangleIndices = edge.triangleIndices.map { it + triangleBase }.toIntArray(),
            sharp = edge.sharp,
            primitiveCenter = localCenter,
            wallAxis = edge.wallAxis,
          ),
        )
      }
    }

    for (range in ranges) {
      if (remainingBudget <= 0) break
      appendPrimitiveRange(range)
    }
    if (edgePoints.isEmpty() || edges.isEmpty()) return null
    val edgeKind = normalizeKind(chunk.kind)
    val baseRadiusScale = 1.0
    return RenderSceneEdgeGeometry.build(
      projectionMode,
      edgePoints,
      edges,
      edgeTriangles,
      wallEdgePass = edgeKind == "wall",
      // Cache edges used a visibility multiplier for imported geometry. Keep
      // that behavior for other kinds, but use semantic widths for compact
      // floor/slab and column contours.
      radiusScale = RenderSceneEdgeGeometry.adaptiveRadiusScale(
        edgeKind,
        baseRadiusScale,
        edgeGeometryPixelsPerMeter,
      ),
      edgeKind = edgeKind,
    )
  }

  fun edgeGeometryFor(
    objectData: SceneObject,
    geometry: GeometryData?,
    wallJunctionElevations: List<Double>,
    projectionMode: String,
    clipVolumeActive: Boolean,
    clipPlanes: List<ClipPlane>,
    edgeGeometryPixelsPerMeter: Double,
    sceneObjectCount: Int,
    importedMeshEdgeBudgetRemaining: Int,
    onImportedBudgetConsumed: (Int) -> Unit,
    edgeGeometryCache: MutableMap<Long, CachedEdgeGeometry>,
    visualObjectProvider: (SceneObject) -> NativeVisualObject,
  ): GeometryData? {
    val kind = normalizeKind(objectData.kind)
    // In orbit view ceilings remain surfaces rather than architectural
    // linework, because their borders become repeated heavy storey bands.
    // Floors/slabs are different: their perimeter is the useful level
    // boundary, so keep it with a thin, lifted semantic edge pass.
    if ((projectionMode == "isometric" || projectionMode == "section") &&
      kind == "ceiling"
    ) {
      return null
    }
    val wallEdges = kind == "wall"
    val isSectionLike = projectionMode != "topDown" && projectionMode != "isometric"
    val relevantJunctions = if (wallEdges && isSectionLike && wallJunctionElevations.isNotEmpty()) {
      val bounds = geometry?.bounds ?: visualObjectProvider(objectData).bounds
      wallJunctionElevations.filter { elevation ->
        elevation >= bounds.min.y - 1.0e-5 &&
          elevation <= bounds.max.y + 1.0e-5
      }
    } else {
      emptyList()
    }
    val junctionSignature = (relevantJunctions.hashCode() * 31) + if (isSectionLike) 1 else 0
    val elementId = objectData.elementId
    if (!clipVolumeActive && elementId != null) {
      val cached = edgeGeometryCache[elementId]
      if (cached != null && cached.revision == objectData.revision &&
        cached.junctionSignature == junctionSignature) {
        return cached.geometry
      }
    }
    val visual = visualObjectProvider(objectData)
    val hasAuthoritativeFeatureEdges =
      !clipVolumeActive && objectData.featureEdges.isNotEmpty()
    val points = if (clipVolumeActive) (geometry?.points ?: visual.points) else visual.points
    val triangles = if (clipVolumeActive) (geometry?.triangles ?: visual.triangles) else visual.triangles
    val edges = if (clipVolumeActive) {
      RenderSceneGeometryUtils.clippedFeatureEdges(points, triangles, clipPlanes)
    } else {
      visual.featureEdges
    }
    // A clipped triangle soup contains many one-triangle seams. They are
    // valid topology boundaries, but not architectural linework; at section
    // zoom they sit almost coplanar with the faces and shimmer during motion.
    val stableSectionEdges = if (projectionMode == "section" && clipVolumeActive) {
      edges.filter { it.sharp }
    } else {
      edges
    }
    val stableColumnEdges = if (kind == "column") {
      keepIsometricColumnEdges(points, stableSectionEdges, projectionMode)
    } else stableSectionEdges
    val stableFloorEdges = if (kind == "floor" || kind == "slab") {
      keepIsometricFloorEdges(points, stableColumnEdges, projectionMode)
    } else stableColumnEdges
    val architecturalWallEdges = stableFloorEdges
    val wallAxis = if (wallEdges) RenderSceneGeometryUtils.wallAxisEndpoints(objectData) else null
    val isCurvedWall = wallEdges && objectData.metadata["curve_kind"] == "arc"
    val wallArcCenter = if (isCurvedWall) {
      val centerX = objectData.metadata["curve_center_x"]?.toDoubleOrNull()
      val centerY = objectData.metadata["curve_center_y"]?.toDoubleOrNull()
      if (centerX != null && centerY != null && centerX.isFinite() && centerY.isFinite()) {
        ScenePoint(centerX, 0.0, -centerY)
      } else {
        null
      }
    } else {
      null
    }
    val wallArcRadius = if (isCurvedWall) {
      objectData.metadata["curve_radius_meters"]?.toDoubleOrNull()
        ?.takeIf { it.isFinite() && it > 1.0e-9 }
    } else {
      null
    }
    val renderWallAxis = if (isCurvedWall) null else wallAxis
    val wallFaceEdges = if (wallEdges && projectionMode != "section" && !hasAuthoritativeFeatureEdges) {
      renderWallAxis?.let { (axisStart, axisEnd) ->
        RenderSceneEdgeTopology.wallFaceEdges(
          points,
          architecturalWallEdges,
          axisStart,
          axisEnd,
        )
      } ?: architecturalWallEdges
    } else {
      architecturalWallEdges
    }
    val importedEdges = if (RenderSceneStyle.isImportedMeshObject(objectData)) {
      RenderSceneEdgeTopology.cleanImportedEdges(points, wallFaceEdges)
    } else {
      wallFaceEdges
    }
    val boundedEdges = capGenericMeshEdges(
      objectData = objectData,
      edges = importedEdges,
      sceneObjectCount = sceneObjectCount,
      importedMeshEdgeBudgetRemaining = importedMeshEdgeBudgetRemaining,
      onBudgetConsumed = onImportedBudgetConsumed,
    )
    // Bounds-only stress scenes are viewed at city/model-fit scale. Their
    // otherwise-correct 10 mm edge ribbon falls below one reliable tablet
    // raster sample, so keep the same depth-tested pass but give only this
    // proxy representation a readable line weight.
    val edgeRadiusScale = 1.0
    val adaptiveEdgeRadiusScale = RenderSceneEdgeGeometry.adaptiveRadiusScale(
      kind,
      edgeRadiusScale,
      edgeGeometryPixelsPerMeter,
    )
    val generated = RenderSceneEdgeGeometry.build(
      projectionMode,
      points,
      boundedEdges,
      triangles,
      wallEdgePass = wallEdges,
      wallJunctionEdges = wallEdges && isSectionLike,
      wallJunctionElevations = relevantJunctions,
      wallAxisStart = renderWallAxis?.start,
      wallAxisEnd = renderWallAxis?.end,
      wallArcCenter = wallArcCenter,
      wallArcRadius = wallArcRadius,
      radiusScale = adaptiveEdgeRadiusScale,
      edgeKind = kind,
    ) ?: return null
    if (!clipVolumeActive && elementId != null) {
      edgeGeometryCache[elementId] = CachedEdgeGeometry(
        revision = objectData.revision,
        junctionSignature = junctionSignature,
        geometry = generated,
      )
    }
    return generated
  }
}
