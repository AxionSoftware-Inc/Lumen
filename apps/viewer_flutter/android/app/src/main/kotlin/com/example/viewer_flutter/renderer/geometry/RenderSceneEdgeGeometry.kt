package com.example.viewer_flutter

import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.IntBuffer

/**
 * Pure edge-mesh generation for the native viewport.
 *
 * The Filament host owns scene entities and GPU lifetime. This module owns
 * topology classification, offsets, deduplication and ribbon serialization.
 */
internal data class GeometryData(
  val vertexCount: Int,
  val indexCount: Int,
  val vertexData: ByteBuffer,
  val indexData: IntBuffer,
  val bounds: SceneBounds,
  val points: List<ScenePoint> = emptyList(),
  val triangles: List<IntArray> = emptyList(),
  val rawIndexBuffer: ByteBuffer? = null,
  val vertexStrideBytes: Int = 12,
)

internal object RenderSceneEdgeGeometry {
  // 3D architectural edges are geometry, not screen-space strokes. Keep the
  // ribbon narrow and its face lift stable (6-8 mm) so close zoom preserves
  // exact corner intersection while far zoom avoids depth buffer fighting.
  private const val ISOMETRIC_WALL_EDGE_HALF_WIDTH_METERS = 0.003
  // Floors/slabs and columns are compact solids.
  private const val FLOOR_EDGE_HALF_WIDTH_METERS = 0.0025
  private const val COLUMN_EDGE_HALF_WIDTH_METERS = 0.003
  private const val OPENING_EDGE_HALF_WIDTH_METERS = 0.0032
  private const val STRAIGHT_WALL_EDGE_LIFT_METERS = 0.006
  private const val CURVED_WALL_EDGE_LIFT_METERS = 0.008
  private const val FLOOR_EDGE_LIFT_METERS = 0.006
  private const val COLUMN_EDGE_LIFT_METERS = 0.006
  private const val OPENING_EDGE_LIFT_METERS = 0.005
  private const val MIN_STABLE_HALF_WIDTH_PIXELS = 0.85
  // Keep ribbons at physical dimensions up close while allowing adaptive growth
  // at model-fit scale so distant lines never become sub-pixel and shimmer.
  private const val MAX_ADAPTIVE_RADIUS_SCALE = 32.0

  /**
   * Keeps a world-space ribbon above a reliable mobile raster sample at
   * model-fit scale. The returned scale is intentionally per semantic kind:
   * a 3 mm wall edge should not force a generic 10 mm imported edge to become
   * unnecessarily heavy. Rebuilds are throttled by the host, so this remains
   * a cheap pure calculation during streamed edge generation.
   */
  internal fun adaptiveRadiusScale(
    edgeKind: String?,
    radiusScale: Double,
    pixelsPerMeter: Double,
  ): Double {
    if (!pixelsPerMeter.isFinite() || pixelsPerMeter <= 0.0 ||
      !radiusScale.isFinite() || radiusScale <= 0.0
    ) {
      return radiusScale
    }
    val baseHalfWidth = when (edgeKind?.trim()?.lowercase()) {
      "wall" -> ISOMETRIC_WALL_EDGE_HALF_WIDTH_METERS
      "floor", "slab" -> FLOOR_EDGE_HALF_WIDTH_METERS
      "column" -> COLUMN_EDGE_HALF_WIDTH_METERS
      "window", "door", "stair" -> OPENING_EDGE_HALF_WIDTH_METERS
      "roof" -> 0.0035
      else -> 0.0028
    }
    val projectedHalfWidth = baseHalfWidth * radiusScale * pixelsPerMeter
    if (!projectedHalfWidth.isFinite() || projectedHalfWidth <= 0.0) {
      return radiusScale
    }
    val additionalScale = (MIN_STABLE_HALF_WIDTH_PIXELS / projectedHalfWidth)
      .coerceIn(1.0, MAX_ADAPTIVE_RADIUS_SCALE)
    return radiusScale * additionalScale
  }

  private fun stableWallEdgeOffset(
    first: ScenePoint,
    second: ScenePoint,
    axisStart: ScenePoint,
    axisEnd: ScenePoint,
  ): ScenePoint {
    val axisX = axisEnd.x - axisStart.x
    val axisZ = axisEnd.z - axisStart.z
    val axisLength = kotlin.math.sqrt(axisX * axisX + axisZ * axisZ)
    if (!axisLength.isFinite() || axisLength <= 1.0e-9) return ScenePoint(0.0, 0.0, 0.0)

    // The offset must be the wall-face normal. Using the edge tangent made a
    // vertical edge return a zero horizontal normal and put the ribbon exactly
    // on the wall surface, where mobile depth precision makes it shimmer.
    val normalX = -axisZ / axisLength
    val normalZ = axisX / axisLength
    val axisCenterX = (axisStart.x + axisEnd.x) * 0.5
    val axisCenterZ = (axisStart.z + axisEnd.z) * 0.5
    val edgeCenterX = (first.x + second.x) * 0.5
    val edgeCenterZ = (first.z + second.z) * 0.5
    val side = (edgeCenterX - axisCenterX) * normalX +
      (edgeCenterZ - axisCenterZ) * normalZ
    val sideSign = if (side < 0.0) -1.0 else 1.0
    val offset = STRAIGHT_WALL_EDGE_LIFT_METERS * sideSign
    return ScenePoint(normalX * offset, 0.0, normalZ * offset)
  }

  private fun stableCurvedWallEdgeOffset(
    first: ScenePoint,
    second: ScenePoint,
    arcCenter: ScenePoint,
    arcRadius: Double,
  ): ScenePoint {
    if (!arcRadius.isFinite() || arcRadius <= 1.0e-9) {
      return ScenePoint(0.0, 0.0, 0.0)
    }
    val midpointX = (first.x + second.x) * 0.5
    val midpointZ = (first.z + second.z) * 0.5
    val radialX = midpointX - arcCenter.x
    val radialZ = midpointZ - arcCenter.z
    val radialLength = kotlin.math.sqrt(radialX * radialX + radialZ * radialZ)
    if (!radialLength.isFinite() || radialLength <= 1.0e-9) {
      return ScenePoint(0.0, 0.0, 0.0)
    }

    // Arc edges cannot use the endpoint chord as a wall normal. Offset them
    // along the true radial direction instead: the outer boundary moves out,
    // the inner boundary moves in, and both remain depth-tested. The 3D ribbon
    // is deliberately narrower than this lift, so it stays fully outside the
    // curved source face while preserving the authored edge position.
    val side = if (radialLength >= arcRadius) 1.0 else -1.0
    val offset = CURVED_WALL_EDGE_LIFT_METERS * side
    return ScenePoint(
      radialX / radialLength * offset,
      0.0,
      radialZ / radialLength * offset,
    )
  }

  private fun stableSemanticEdgeOffset(
    edgeKind: String?,
    first: ScenePoint,
    second: ScenePoint,
    bounds: SceneBounds,
  ): ScenePoint? {
    return when (edgeKind?.trim()?.lowercase()) {
      "floor", "slab" -> {
        // Authoritative cache edges do not carry triangle references. Lift a
        // floor border away from whichever horizontal face it belongs to so
        // it remains visible without disabling depth testing.
        val averageY = (first.y + second.y) * 0.5
        val distanceToTop = kotlin.math.abs(averageY - bounds.max.y)
        val distanceToBottom = kotlin.math.abs(averageY - bounds.min.y)
        val direction = if (distanceToTop <= distanceToBottom) 1.0 else -1.0
        ScenePoint(0.0, direction * FLOOR_EDGE_LIFT_METERS, 0.0)
      }
      "column" -> {
        // For a column edge without adjacent-triangle data, use the radial
        // direction from the column centre. This keeps the contour just
        // outside the face instead of leaving it coplanar with the mesh.
        val centerX = (bounds.min.x + bounds.max.x) * 0.5
        val centerZ = (bounds.min.z + bounds.max.z) * 0.5
        val midpointX = (first.x + second.x) * 0.5 - centerX
        val midpointZ = (first.z + second.z) * 0.5 - centerZ
        val length = kotlin.math.sqrt(midpointX * midpointX + midpointZ * midpointZ)
        if (!length.isFinite() || length <= 1.0e-9) {
          null
        } else {
          ScenePoint(
            midpointX / length * COLUMN_EDGE_LIFT_METERS,
            0.0,
            midpointZ / length * COLUMN_EDGE_LIFT_METERS,
          )
        }
      }
      "window", "door" -> {
        val centerX = (bounds.min.x + bounds.max.x) * 0.5
        val centerZ = (bounds.min.z + bounds.max.z) * 0.5
        val depthX = bounds.max.x - bounds.min.x
        val depthZ = bounds.max.z - bounds.min.z
        val (normalX, normalZ) = if (depthX < depthZ) {
          val sign = if ((first.x + second.x) * 0.5 >= centerX) 1.0 else -1.0
          sign to 0.0
        } else {
          val sign = if ((first.z + second.z) * 0.5 >= centerZ) 1.0 else -1.0
          0.0 to sign
        }
        ScenePoint(normalX * OPENING_EDGE_LIFT_METERS, 0.0, normalZ * OPENING_EDGE_LIFT_METERS)
      }
      "stair" -> ScenePoint(0.0, 0.004, 0.0)
      "roof" -> ScenePoint(0.0, 0.006, 0.0)
      else -> null
    }
  }

  internal fun edgeSurfaceOffset(
    projectionMode: String,
    first: ScenePoint,
    second: ScenePoint,
    triangleIndices: IntArray,
    points: List<ScenePoint>,
    triangles: List<IntArray>,
    primitiveCenter: ScenePoint,
    offsetMeters: Double? = null,
  ): ScenePoint {
    if (triangleIndices.isEmpty()) return ScenePoint(0.0, 0.0, 0.0)
    var reference: DoubleArray? = null
    var normalX = 0.0
    var normalY = 0.0
    var normalZ = 0.0
    var count = 0
    for (triangleIndex in triangleIndices) {
      val triangle = triangles.getOrNull(triangleIndex) ?: continue
      if (triangle.size != 3 || triangle.any { it !in points.indices }) continue
      val normal = triangleNormal(points[triangle[0]], points[triangle[1]], points[triangle[2]])
      if (normal.all { kotlin.math.abs(it) <= 1.0e-9 }) continue
      if (reference == null) reference = normal
      val currentReference: DoubleArray? = reference
      val direction = currentReference ?: continue
      val sign = if (normalDot(normal, direction) < 0.0) -1.0 else 1.0
      normalX += normal[0] * sign
      normalY += normal[1] * sign
      normalZ += normal[2] * sign
      count += 1
    }
    if (count == 0) return ScenePoint(0.0, 0.0, 0.0)
    val length = kotlin.math.sqrt(normalX * normalX + normalY * normalY + normalZ * normalZ)
    if (length <= 1.0e-9) return ScenePoint(0.0, 0.0, 0.0)
    // Imported meshes are not guaranteed to have consistent winding. Orient
    // the offset away from the local primitive centre so a front-face edge is
    // lifted out of the source surface instead of being pushed into it and
    // depth-fighting on mobile GPUs.
    val midpoint = ScenePoint(
      (first.x + second.x) * 0.5,
      (first.y + second.y) * 0.5,
      (first.z + second.z) * 0.5,
    )
    val fromCenterX = midpoint.x - primitiveCenter.x
    val fromCenterY = midpoint.y - primitiveCenter.y
    val fromCenterZ = midpoint.z - primitiveCenter.z
    if (normalX * fromCenterX + normalY * fromCenterY + normalZ * fromCenterZ < 0.0) {
      normalX = -normalX
      normalY = -normalY
      normalZ = -normalZ
    }
    val offset = offsetMeters ?: when {
      projectionMode == "topDown" -> 0.002
      projectionMode == "isometric" -> 0.006
      else -> 0.004
    }
    return ScenePoint(
      normalX / length * offset,
      normalY / length * offset,
      normalZ / length * offset,
    )
  }

  fun build(
    projectionMode: String,
    points: List<ScenePoint>,
    edges: List<NativeVisualEdge>,
    triangles: List<IntArray>,
    wallEdgePass: Boolean = false,
    wallJunctionEdges: Boolean = false,
    wallJunctionElevations: List<Double> = emptyList(),
    wallAxisStart: ScenePoint? = null,
    wallAxisEnd: ScenePoint? = null,
    wallArcCenter: ScenePoint? = null,
    wallArcRadius: Double? = null,
    radiusScale: Double = 1.0,
    edgeKind: String? = null,
  ): GeometryData? {
    val validEdges = edges.filter { it.first in points.indices && it.second in points.indices }
    val isFloorPlan = projectionMode == "topDown"
    // Ribbon width is selected below. Keeping it independent of the source
    // wall thickness prevents close-up wall edges from turning into bars.
    val sourceBounds = boundsForPoints(points)
    val sourceCenter = ScenePoint(
      (sourceBounds.min.x + sourceBounds.max.x) * 0.5,
      (sourceBounds.min.y + sourceBounds.max.y) * 0.5,
      (sourceBounds.min.z + sourceBounds.max.z) * 0.5,
    )
    data class EdgeKey(val first: Int, val second: Int)
    fun edgeKey(first: Int, second: Int) = if (first < second) {
      EdgeKey(first, second)
    } else {
      EdgeKey(second, first)
    }
    data class PointKey(val x: Long, val y: Long, val z: Long) : Comparable<PointKey> {
      override fun compareTo(other: PointKey): Int {
        if (x != other.x) return x.compareTo(other.x)
        if (y != other.y) return y.compareTo(other.y)
        return z.compareTo(other.z)
      }
    }
    data class RenderEdgeKey(val first: PointKey, val second: PointKey)
    fun pointKey(point: ScenePoint) = PointKey(
      kotlin.math.round(point.x * 100000.0).toLong(),
      kotlin.math.round(point.y * 100000.0).toLong(),
      kotlin.math.round(point.z * 100000.0).toLong(),
    )
    fun geometricEdgeKey(first: ScenePoint, second: ScenePoint): RenderEdgeKey {
      val firstKey = pointKey(first)
      val secondKey = pointKey(second)
      return if (firstKey <= secondKey) RenderEdgeKey(firstKey, secondKey) else RenderEdgeKey(secondKey, firstKey)
    }
    val junctionKeys = linkedSetOf<EdgeKey>()
    if (wallJunctionEdges) {
      // Do not depend solely on normal/crease classification here. A ceiling
      // or floor can make an otherwise valid wall edge look coplanar after
      // mesh welding. Extract the top/bottom triangle boundary segments
      // directly, then draw them in the dedicated junction pass below.
      val minimumY = sourceBounds.min.y
      val maximumY = sourceBounds.max.y
      val planEdgeUseCounts = linkedMapOf<RenderEdgeKey, Int>()
      val planEdgeCandidates = mutableListOf<Pair<Int, Int>>()
      fun isJunctionPoint(point: ScenePoint) =
        kotlin.math.abs(point.y - minimumY) <= 1e-5 ||
          kotlin.math.abs(point.y - maximumY) <= 1e-5
      for (triangle in triangles) {
        if (triangle.size != 3 || triangle.any { it !in points.indices }) continue
        for ((firstIndex, secondIndex) in arrayOf(
          triangle[0] to triangle[1],
          triangle[1] to triangle[2],
          triangle[2] to triangle[0],
        )) {
          val first = points[firstIndex]
          val second = points[secondIndex]
          if (kotlin.math.abs(first.y - second.y) <= 1e-6 &&
            isJunctionPoint(first) && isJunctionPoint(second)) {
            if (isFloorPlan) {
              planEdgeCandidates.add(firstIndex to secondIndex)
              val key = geometricEdgeKey(first, second)
              planEdgeUseCounts[key] = (planEdgeUseCounts[key] ?: 0) + 1
            } else {
              junctionKeys.add(edgeKey(firstIndex, secondIndex))
            }
          }
        }
      }
      if (isFloorPlan) {
        // A diagonal shared by the two triangles of one coplanar face is an
        // internal tessellation seam, not a wall boundary. Keep only physical
        // perimeter edges in top-down view.
        for ((firstIndex, secondIndex) in planEdgeCandidates) {
          val key = geometricEdgeKey(points[firstIndex], points[secondIndex])
          if (planEdgeUseCounts[key] == 1) {
            junctionKeys.add(edgeKey(firstIndex, secondIndex))
          }
        }
      }
    }
    data class RenderEdge(
      val first: ScenePoint,
      val second: ScenePoint,
      val junction: Boolean = false,
      val triangleIndices: IntArray = IntArray(0),
      val primitiveCenter: ScenePoint? = null,
      val wallAxis: WallAxis? = null,
    )
    val edgeTriangleIndices = validEdges.associateBy(
      keySelector = { edgeKey(it.first, it.second) },
      valueTransform = { it.triangleIndices },
    )
    val allEdges = validEdges.toMutableList()
    val existingEdgeKeys = HashSet<EdgeKey>(validEdges.size * 2)
    for (edge in validEdges) {
      existingEdgeKeys.add(edgeKey(edge.first, edge.second))
    }
    for (key in junctionKeys) {
      if (existingEdgeKeys.add(key)) {
        allEdges.add(
          NativeVisualEdge(
            first = key.first,
            second = key.second,
            triangleIndices = intArrayOf(),
            sharp = true,
          ),
        )
      }
    }
    val rawRenderEdges = allEdges.map { edge ->
      val key = edgeKey(edge.first, edge.second)
      RenderEdge(
        points[edge.first],
        points[edge.second],
        wallJunctionEdges && junctionKeys.contains(key),
        edgeTriangleIndices[key] ?: IntArray(0),
        edge.primitiveCenter,
        edge.wallAxis,
      )
    }.toMutableList()
    if (wallJunctionEdges && !isFloorPlan) {
      // A joined wall can legitimately have no (or incomplete) feature-edge
      // list after vertex welding. Its physical outline must not disappear
      // from Solid in that case: reconstruct the bottom/top sections and
      // every vertical envelope corner directly from the engine mesh.
      rawRenderEdges.addAll(
        wallIntersectionSegments(
          points,
          triangles,
          wallJunctionElevations + listOf(sourceBounds.min.y, sourceBounds.max.y),
          sourceBounds,
        )
          .map { (first, second) -> RenderEdge(first, second, junction = true) },
      )
      rawRenderEdges.addAll(
        wallVerticalEnvelopeSegments(points, sourceBounds)
          .map { (first, second) -> RenderEdge(first, second, junction = true) },
      )
    }
    fun renderEdgeKey(edge: RenderEdge): RenderEdgeKey =
      geometricEdgeKey(edge.first, edge.second)
    // A plane can cross both triangles of one face. Draw one physical border,
    // not two coincident dark prisms.
    val renderEdges = linkedMapOf<RenderEdgeKey, RenderEdge>()
    for (edge in rawRenderEdges) {
      val key = renderEdgeKey(edge)
      val previous = renderEdges[key]
      renderEdges[key] = if (previous == null || edge.junction) edge else previous
    }
    if (renderEdges.isEmpty()) return null
    // Each edge is serialized as an individual ribbon. At a shared source
    // vertex, square caps can therefore leave a tiny wedge between the two
    // ribbons when their face offsets or directions differ. Count shared
    // endpoints so only real corners receive a small tangent extension.
    val endpointUseCounts = linkedMapOf<PointKey, Int>()
    data class ConnectedEdge(
      val edgeKey: RenderEdgeKey,
      val tangentOutward: ScenePoint,
    )
    val endpointConnections = linkedMapOf<PointKey, MutableList<ConnectedEdge>>()
    for ((key, edge) in renderEdges) {
      val firstKey = pointKey(edge.first)
      val secondKey = pointKey(edge.second)
      endpointUseCounts[firstKey] = (endpointUseCounts[firstKey] ?: 0) + 1
      endpointUseCounts[secondKey] = (endpointUseCounts[secondKey] ?: 0) + 1

      val dx = edge.second.x - edge.first.x
      val dy = edge.second.y - edge.first.y
      val dz = edge.second.z - edge.first.z
      val len = kotlin.math.sqrt(dx * dx + dy * dy + dz * dz)
      if (len > 1e-8) {
        val unit = ScenePoint(dx / len, dy / len, dz / len)
        endpointConnections.getOrPut(firstKey) { mutableListOf() }
          .add(ConnectedEdge(key, unit))
        endpointConnections.getOrPut(secondKey) { mutableListOf() }
          .add(ConnectedEdge(key, ScenePoint(-unit.x, -unit.y, -unit.z)))
      }
    }
    // A thin planar ribbon is one physical line. A square prism creates two
    // visible side contours at corners and can cross the near plane while
    // zooming, which is the source of the doubled lines and large artifacts
    // seen on the tablet.
    val useScreenSpaceEdges = !isFloorPlan
    val vertexStrideBytes = if (useScreenSpaceEdges) 28 else 12
    val verticesPerEdge = 4
    val indicesPerEdge = 6
    val vertexData = ByteBuffer.allocateDirect(renderEdges.size * verticesPerEdge * vertexStrideBytes)
      .order(ByteOrder.nativeOrder())
    val indexData = ByteBuffer.allocateDirect(renderEdges.size * indicesPerEdge * Int.SIZE_BYTES)
      .order(ByteOrder.nativeOrder()).asIntBuffer()
    var vertexOffset = 0
    var generatedMinX = Double.POSITIVE_INFINITY
    var generatedMinY = Double.POSITIVE_INFINITY
    var generatedMinZ = Double.POSITIVE_INFINITY
    var generatedMaxX = Double.NEGATIVE_INFINITY
    var generatedMaxY = Double.NEGATIVE_INFINITY
    var generatedMaxZ = Double.NEGATIVE_INFINITY

    fun includeGeneratedPoint(point: ScenePoint) {
      generatedMinX = kotlin.math.min(generatedMinX, point.x)
      generatedMinY = kotlin.math.min(generatedMinY, point.y)
      generatedMinZ = kotlin.math.min(generatedMinZ, point.z)
      generatedMaxX = kotlin.math.max(generatedMaxX, point.x)
      generatedMaxY = kotlin.math.max(generatedMaxY, point.y)
      generatedMaxZ = kotlin.math.max(generatedMaxZ, point.z)
    }

    for (edge in renderEdges.values) {
      val sourceFirst = edge.first
      val sourceSecond = edge.second
      // At a wall/floor or wall/ceiling contact the border ribbon can be
      // coplanar with the adjacent system and lose the depth test. Move only
      // those horizontal wall edges onto the visible wall face: it preserves
      // hidden-edge behavior while making an interior room read as bounded
      // after an exterior wall is removed.
      val averageY = (sourceFirst.y + sourceSecond.y) * 0.5
      val isHorizontalWallBoundary = edge.junction
      val junctionOffset = if (isHorizontalWallBoundary && !isFloorPlan) {
        -0.006
      } else {
        when {
          isHorizontalWallBoundary && kotlin.math.abs(averageY - sourceBounds.min.y) <= 1e-5 -> 0.006
          isHorizontalWallBoundary && kotlin.math.abs(averageY - sourceBounds.max.y) <= 1e-5 -> -0.006
          isHorizontalWallBoundary -> -0.006
          else -> 0.0
        }
      }
      val isHorizontalJunction = isHorizontalWallBoundary &&
        kotlin.math.abs(sourceFirst.y - sourceSecond.y) <= 1e-5
      // The generated ribbon has no thickness, but on mobile depth precision
      // can still place its centre behind the wall face. Push a horizontal wall
      // junction just outside its nearest face. Depth testing remains on, so
      // an actually occluding wall still hides the border (unlike Wire).
      val faceOffset = if (isHorizontalJunction && !isFloorPlan) {
        wallFaceOffset(
          ScenePoint(
            (sourceFirst.x + sourceSecond.x) * 0.5,
            averageY,
            (sourceFirst.z + sourceSecond.z) * 0.5,
          ),
          sourceBounds,
        )
      } else {
        ScenePoint(0.0, 0.0, 0.0)
      }
      // The edge ribbon otherwise sits exactly on the imported face. That is
      // enough to trigger depth-buffer fighting on tablet GPUs, which appears
      // as disappearing/dotted lines while orbiting. Move it along a stable
      // face normal; it remains depth-tested and is still hidden by genuinely
      // occluding geometry.
      // A curved wall's chord is only its authored endpoint reference. It is
      // never a valid face normal for edge lifting; use the radial arc offset
      // below and deliberately ignore any chord axis attached to the edge.
      val edgeWallAxis = if (wallArcCenter != null) {
        null
      } else edge.wallAxis ?: if (wallAxisStart != null && wallAxisEnd != null) {
        WallAxis(wallAxisStart, wallAxisEnd)
      } else {
        null
      }
      val isFloorOrSlab = edgeKind?.trim()?.lowercase() in setOf("floor", "slab")
      val isRoof = edgeKind?.trim()?.lowercase() == "roof"
      val semanticSurfaceOffset = stableSemanticEdgeOffset(
        edgeKind,
        sourceFirst,
        sourceSecond,
        sourceBounds,
      )
      val surfaceOffset = if (isFloorOrSlab) {
        val averageY = (sourceFirst.y + sourceSecond.y) * 0.5
        val distanceToTop = kotlin.math.abs(averageY - sourceBounds.max.y)
        val distanceToBottom = kotlin.math.abs(averageY - sourceBounds.min.y)
        val direction = if (distanceToTop <= distanceToBottom) 1.0 else -1.0
        ScenePoint(0.0, direction * FLOOR_EDGE_LIFT_METERS, 0.0)
      } else if (wallEdgePass && projectionMode != "section" &&
        wallArcCenter != null && wallArcRadius != null
      ) {
        stableCurvedWallEdgeOffset(
          sourceFirst,
          sourceSecond,
          wallArcCenter,
          wallArcRadius,
        )
      } else if (wallEdgePass && projectionMode != "section" && edgeWallAxis != null) {
        stableWallEdgeOffset(sourceFirst, sourceSecond, edgeWallAxis.start, edgeWallAxis.end)
      } else if (edge.triangleIndices.isNotEmpty()) {
        edgeSurfaceOffset(
          projectionMode,
          edge.first,
          edge.second,
          edge.triangleIndices,
          points,
          triangles,
          edge.primitiveCenter ?: sourceCenter,
        )
      } else if (semanticSurfaceOffset != null) {
        semanticSurfaceOffset
      } else {
        edgeSurfaceOffset(
          projectionMode,
          edge.first,
          edge.second,
          edge.triangleIndices,
          points,
          triangles,
          edge.primitiveCenter ?: sourceCenter,
        )
      }
      val first = sourceFirst.copy(
        x = sourceFirst.x + faceOffset.x + surfaceOffset.x,
        y = sourceFirst.y + junctionOffset + surfaceOffset.y,
        z = sourceFirst.z + faceOffset.z + surfaceOffset.z,
      )
      val second = sourceSecond.copy(
        x = sourceSecond.x + faceOffset.x + surfaceOffset.x,
        y = sourceSecond.y + junctionOffset + surfaceOffset.y,
        z = sourceSecond.z + faceOffset.z + surfaceOffset.z,
      )
      val dx = second.x - first.x
      val dy = second.y - first.y
      val dz = second.z - first.z
      val length = kotlin.math.sqrt(dx * dx + dy * dy + dz * dz)
      if (length <= 1e-8) continue
      val tangent = ScenePoint(dx / length, dy / length, dz / length)
      val offsetNormal = ScenePoint(
        faceOffset.x + surfaceOffset.x,
        junctionOffset + faceOffset.y + surfaceOffset.y,
        faceOffset.z + surfaceOffset.z,
      )
      val normalLength = kotlin.math.sqrt(
        offsetNormal.x * offsetNormal.x +
          offsetNormal.y * offsetNormal.y +
          offsetNormal.z * offsetNormal.z,
      )
      val normal = if (isFloorOrSlab) {
        val averageY = (sourceFirst.y + sourceSecond.y) * 0.5
        val distanceToTop = kotlin.math.abs(averageY - sourceBounds.max.y)
        val distanceToBottom = kotlin.math.abs(averageY - sourceBounds.min.y)
        val direction = if (distanceToTop <= distanceToBottom) 1.0 else -1.0
        ScenePoint(0.0, direction, 0.0)
      } else if (normalLength > 1e-8) {
        ScenePoint(
          offsetNormal.x / normalLength,
          offsetNormal.y / normalLength,
          offsetNormal.z / normalLength,
        )
      } else {
        // Synthetic wall boundary edges do not have triangle normals. Choose
        // a world axis that is not parallel to the edge.
        if (kotlin.math.abs(tangent.y) < 0.80) {
          ScenePoint(0.0, 1.0, 0.0)
        } else {
          ScenePoint(1.0, 0.0, 0.0)
        }
      }
      var width = ScenePoint(
        tangent.y * normal.z - tangent.z * normal.y,
        tangent.z * normal.x - tangent.x * normal.z,
        tangent.x * normal.y - tangent.y * normal.x,
      )
      var widthLength = kotlin.math.sqrt(width.x * width.x + width.y * width.y + width.z * width.z)
      if (widthLength <= 1e-8) {
        width = ScenePoint(tangent.y, -tangent.x, 0.0)
        widthLength = kotlin.math.sqrt(width.x * width.x + width.y * width.y + width.z * width.z)
      }
      if (widthLength <= 1e-8) continue
      val semanticHalfWidth = when (edgeKind?.trim()?.lowercase()) {
        "floor", "slab" -> FLOOR_EDGE_HALF_WIDTH_METERS
        "column" -> COLUMN_EDGE_HALF_WIDTH_METERS
        "window", "door", "stair" -> OPENING_EDGE_HALF_WIDTH_METERS
        "roof" -> 0.0035
        else -> null
      }
      val halfWidth = when {
        semanticHalfWidth != null -> semanticHalfWidth
        isFloorPlan -> 0.004
        wallEdgePass && projectionMode == "isometric" -> ISOMETRIC_WALL_EDGE_HALF_WIDTH_METERS
        else -> 0.003
      } * radiusScale
      val widthVector = ScenePoint(
        width.x / widthLength * halfWidth,
        width.y / widthLength * halfWidth,
        width.z / widthLength * halfWidth,
      )

      // Computes a miter join vector for a shared endpoint using the ribbon's
      // width vector as the reference half-plane normal. Works for any edge
      // orientation (horizontal, vertical, or diagonal) because it projects
      // onto the ribbon's own width direction rather than the world XZ plane.
      // The miter clamp uses 4.0 instead of 2.5 so that angles as sharp as
      // ~76° (sin ≈ 0.25) still produce a clean join without bevel fallback.
      fun computeMiterVector(
        conns: List<ConnectedEdge>,
        thisKey: RenderEdgeKey,
        edgeHalfWidth: Double,
        ribbonWidth: ScenePoint,
      ): ScenePoint? {
        val thisConn = conns.firstOrNull { it.edgeKey == thisKey } ?: return null
        val otherConn = conns.firstOrNull { it.edgeKey != thisKey } ?: return null
        val dA = thisConn.tangentOutward
        val dB = otherConn.tangentOutward
        // Bisector of the two outward tangents in 3D space.
        val bisectorX = dA.x + dB.x
        val bisectorY = dA.y + dB.y
        val bisectorZ = dA.z + dB.z
        val bLen = kotlin.math.sqrt(bisectorX * bisectorX + bisectorY * bisectorY + bisectorZ * bisectorZ)
        if (bLen <= 1e-4) return null
        val uBx = bisectorX / bLen
        val uBy = bisectorY / bLen
        val uBz = bisectorZ / bLen
        // Project the bisector onto the ribbon width direction to get the
        // miter scale.  wA is the width direction of this ribbon end.
        val wLen = kotlin.math.sqrt(ribbonWidth.x * ribbonWidth.x + ribbonWidth.y * ribbonWidth.y + ribbonWidth.z * ribbonWidth.z)
        if (wLen <= 1e-8) return null
        val wNx = ribbonWidth.x / wLen
        val wNy = ribbonWidth.y / wLen
        val wNz = ribbonWidth.z / wLen
        val cosHalfA = uBx * wNx + uBy * wNy + uBz * wNz
        if (kotlin.math.abs(cosHalfA) <= 0.05) return null
        // Clamp to 4.0 (≈ sin 14° minimum half-angle) to handle acute wall
        // joins without producing excessively long spikes.
        val scaleA = (1.0 / cosHalfA).coerceIn(-4.0, 4.0)
        return ScenePoint(
          uBx * scaleA * edgeHalfWidth,
          uBy * scaleA * edgeHalfWidth,
          uBz * scaleA * edgeHalfWidth,
        )
      }

      val currentEdgeKey = renderEdgeKey(edge)
      val firstKey = pointKey(sourceFirst)
      val secondKey = pointKey(sourceSecond)
      val connsFirst = endpointConnections[firstKey]
      val connsSecond = endpointConnections[secondKey]
      // Apply miter joins to all edge types (walls, floors, columns, etc.)
      // whenever exactly two ribbons share a vertex.  The old code restricted
      // miters to floors only and used a "half-width cap-extension" fallback
      // for walls, which left a visible gap at non-90° joins and a small
      // wedge even at 90°.
      val miterFirst = if (connsFirst != null && connsFirst.size == 2) {
        computeMiterVector(connsFirst, currentEdgeKey, halfWidth, widthVector)
      } else {
        null
      }
      val miterSecond = if (connsSecond != null && connsSecond.size == 2) {
        computeMiterVector(connsSecond, currentEdgeKey, halfWidth, widthVector)
      } else {
        null
      }

      // Cap extension is only used as a last-resort fallback when miter
      // computation fails (e.g. three or more ribbons meeting at a vertex or
      // the bisector is too short to be reliable).
      val firstJoinExtension = if (miterFirst == null && (endpointUseCounts[firstKey] ?: 0) > 1) {
        halfWidth * 0.5
      } else {
        0.0
      }
      val secondJoinExtension = if (miterSecond == null && (endpointUseCounts[secondKey] ?: 0) > 1) {
        halfWidth * 0.5
      } else {
        0.0
      }
      // Overlap the flat caps by one line half-width at shared vertices. This
      // closes the corner without increasing the ribbon width or affecting
      // free endpoints, so the visual line weight stays unchanged.
      val joinedFirst = ScenePoint(
        first.x - tangent.x * firstJoinExtension,
        first.y - tangent.y * firstJoinExtension,
        first.z - tangent.z * firstJoinExtension,
      )
      val joinedSecond = ScenePoint(
        second.x + tangent.x * secondJoinExtension,
        second.y + tangent.y * secondJoinExtension,
        second.z + tangent.z * secondJoinExtension,
      )
      // The miter vector already encodes all three components (x, y, z) so
      // apply it fully instead of only the XZ components.  The old code wrote
      // first.y / second.y without the miter y-offset, which left a vertical
      // gap at non-horizontal joins.
      val p0 = if (miterFirst != null) {
        ScenePoint(first.x + miterFirst.x, first.y + miterFirst.y, first.z + miterFirst.z)
      } else {
        ScenePoint(joinedFirst.x + widthVector.x, joinedFirst.y + widthVector.y, joinedFirst.z + widthVector.z)
      }
      val p1 = if (miterFirst != null) {
        ScenePoint(first.x - miterFirst.x, first.y - miterFirst.y, first.z - miterFirst.z)
      } else {
        ScenePoint(joinedFirst.x - widthVector.x, joinedFirst.y - widthVector.y, joinedFirst.z - widthVector.z)
      }
      val p2 = if (miterSecond != null) {
        ScenePoint(second.x - miterSecond.x, second.y - miterSecond.y, second.z - miterSecond.z)
      } else {
        ScenePoint(joinedSecond.x + widthVector.x, joinedSecond.y + widthVector.y, joinedSecond.z + widthVector.z)
      }
      val p3 = if (miterSecond != null) {
        ScenePoint(second.x + miterSecond.x, second.y + miterSecond.y, second.z + miterSecond.z)
      } else {
        ScenePoint(joinedSecond.x - widthVector.x, joinedSecond.y - widthVector.y, joinedSecond.z - widthVector.z)
      }
      if (useScreenSpaceEdges) {
        // Keep the edge glued to the corner (tiny 0.8 mm normal lift + clip-space depth pull in shader)
        // and let the vertex shader expand it to a crisp ~1.35 px screen-space stroke.
        val tinyLiftScale = 0.12
        val edgeA = ScenePoint(
          sourceFirst.x + (faceOffset.x + surfaceOffset.x) * tinyLiftScale,
          sourceFirst.y + (junctionOffset + faceOffset.y + surfaceOffset.y) * tinyLiftScale,
          sourceFirst.z + (faceOffset.z + surfaceOffset.z) * tinyLiftScale,
        )
        val edgeB = ScenePoint(
          sourceSecond.x + (faceOffset.x + surfaceOffset.x) * tinyLiftScale,
          sourceSecond.y + (junctionOffset + faceOffset.y + surfaceOffset.y) * tinyLiftScale,
          sourceSecond.z + (faceOffset.z + surfaceOffset.z) * tinyLiftScale,
        )
        includeGeneratedPoint(edgeA)
        includeGeneratedPoint(edgeB)
        fun putScreenVertex(pos: ScenePoint, other: ScenePoint, sideSign: Float) {
          vertexData.putFloat(pos.x.toFloat())
          vertexData.putFloat(pos.y.toFloat())
          vertexData.putFloat(pos.z.toFloat())
          vertexData.putFloat(other.x.toFloat())
          vertexData.putFloat(other.y.toFloat())
          vertexData.putFloat(other.z.toFloat())
          vertexData.putFloat(sideSign)
        }
        putScreenVertex(edgeA, edgeB, 1.0f)
        putScreenVertex(edgeA, edgeB, -1.0f)
        putScreenVertex(edgeB, edgeA, 1.0f)
        putScreenVertex(edgeB, edgeA, -1.0f)
        indexData.put(vertexOffset)
        indexData.put(vertexOffset + 1)
        indexData.put(vertexOffset + 2)
        indexData.put(vertexOffset + 2)
        indexData.put(vertexOffset + 1)
        indexData.put(vertexOffset + 3)
        vertexOffset += 4
        continue
      }
      val ribbonPoints = listOf(p0, p1, p2, p3)
      for (point in ribbonPoints) {
        includeGeneratedPoint(point)
        vertexData.putFloat(point.x.toFloat())
        vertexData.putFloat(point.y.toFloat())
        vertexData.putFloat(point.z.toFloat())
      }
      indexData.put(vertexOffset)
      indexData.put(vertexOffset + 1)
      indexData.put(vertexOffset + 2)
      indexData.put(vertexOffset + 2)
      indexData.put(vertexOffset + 1)
      indexData.put(vertexOffset + 3)
      vertexOffset += 4
    }
    if (vertexOffset == 0) return null
    vertexData.flip()
    indexData.flip()

    // IMPORTANT: culling bounds must describe the generated ribbon, not the
    // source face. Isometric edges can be lifted up to 40-50 mm from the source
    // and junctions can move another 35-50 mm. The previous fixed +/-20 mm
    // source margin excluded real edge vertices, so Filament could cull and
    // re-admit the same batch on adjacent close-zoom frames. That presents as
    // viewport flicker even when the depth buffer itself is stable.
    val bounds = SceneBounds(
      ScenePoint(generatedMinX, generatedMinY, generatedMinZ),
      ScenePoint(generatedMaxX, generatedMaxY, generatedMaxZ),
    )
    return GeometryData(
      vertexOffset,
      (vertexOffset / 4) * indicesPerEdge,
      vertexData,
      indexData,
      bounds,
      vertexStrideBytes = vertexStrideBytes,
    )
  }

  private fun wallFaceOffset(point: ScenePoint, bounds: SceneBounds): ScenePoint {
    val offset = 0.006
    val candidates = listOf(
      kotlin.math.abs(point.x - bounds.min.x) to ScenePoint(-offset, 0.0, 0.0),
      kotlin.math.abs(point.x - bounds.max.x) to ScenePoint(offset, 0.0, 0.0),
      kotlin.math.abs(point.z - bounds.min.z) to ScenePoint(0.0, 0.0, -offset),
      kotlin.math.abs(point.z - bounds.max.z) to ScenePoint(0.0, 0.0, offset),
    )
    return candidates.minByOrNull { it.first }?.second ?: ScenePoint(0.0, 0.0, 0.0)
  }

  private fun wallVerticalEnvelopeSegments(
    points: List<ScenePoint>,
    bounds: SceneBounds,
  ): List<Pair<ScenePoint, ScenePoint>> {
    val epsilon = 1e-5
    data class HorizontalKey(val x: Long, val z: Long)
    fun key(point: ScenePoint) = HorizontalKey(
      kotlin.math.round(point.x * 100000.0).toLong(),
      kotlin.math.round(point.z * 100000.0).toLong(),
    )
    val lower = linkedMapOf<HorizontalKey, ScenePoint>()
    val upper = linkedMapOf<HorizontalKey, ScenePoint>()
    for (point in points) {
      if (kotlin.math.abs(point.y - bounds.min.y) <= epsilon) lower.putIfAbsent(key(point), point)
      if (kotlin.math.abs(point.y - bounds.max.y) <= epsilon) upper.putIfAbsent(key(point), point)
    }
    return lower.mapNotNull { (horizontal, first) ->
      upper[horizontal]?.let { second -> first to second }
    }
  }

  private fun wallIntersectionSegments(
    points: List<ScenePoint>,
    triangles: List<IntArray>,
    elevations: List<Double>,
    bounds: SceneBounds,
  ): List<Pair<ScenePoint, ScenePoint>> {
    data class PointKey(val x: Long, val y: Long, val z: Long) : Comparable<PointKey> {
      override fun compareTo(other: PointKey): Int {
        if (x != other.x) return x.compareTo(other.x)
        if (y != other.y) return y.compareTo(other.y)
        return z.compareTo(other.z)
      }
    }
    data class SegmentKey(val first: PointKey, val second: PointKey)
    fun key(point: ScenePoint) = PointKey(
      kotlin.math.round(point.x * 100000.0).toLong(),
      kotlin.math.round(point.y * 100000.0).toLong(),
      kotlin.math.round(point.z * 100000.0).toLong(),
    )
    val result = linkedMapOf<SegmentKey, Pair<ScenePoint, ScenePoint>>()
    val epsilon = 1e-5
    for (elevation in elevations.distinct()) {
      if (elevation < bounds.min.y - epsilon || elevation > bounds.max.y + epsilon) continue
      for (triangle in triangles) {
        if (triangle.size != 3 || triangle.any { it !in points.indices }) continue
        val p0 = points[triangle[0]]
        val p1 = points[triangle[1]]
        val p2 = points[triangle[2]]
        val hits = mutableListOf<ScenePoint>()
        for ((first, second) in arrayOf(p0 to p1, p1 to p2, p2 to p0)) {
          val firstDelta = first.y - elevation
          val secondDelta = second.y - elevation
          if (kotlin.math.abs(firstDelta) <= epsilon && kotlin.math.abs(secondDelta) <= epsilon) continue
          if ((firstDelta < -epsilon && secondDelta < -epsilon) ||
            (firstDelta > epsilon && secondDelta > epsilon)) continue
          val denominator = second.y - first.y
          if (kotlin.math.abs(denominator) <= epsilon) continue
          val t = ((elevation - first.y) / denominator).coerceIn(0.0, 1.0)
          val hit = ScenePoint(
            first.x + (second.x - first.x) * t,
            elevation,
            first.z + (second.z - first.z) * t,
          )
          if (hits.none { kotlin.math.abs(it.x - hit.x) <= epsilon && kotlin.math.abs(it.z - hit.z) <= epsilon }) {
            hits.add(hit)
          }
        }
        if (hits.size >= 2 && kotlin.math.abs(hits[0].x - hits[1].x) + kotlin.math.abs(hits[0].z - hits[1].z) > epsilon) {
          val first = hits[0]
          val second = hits[1]
          val firstKey = key(first)
          val secondKey = key(second)
          val segmentKey = if (firstKey <= secondKey) SegmentKey(firstKey, secondKey) else SegmentKey(secondKey, firstKey)
          result.putIfAbsent(segmentKey, first to second)
        }
      }
    }
    return result.values.toList()
  }

  private fun triangleNormal(a: ScenePoint, b: ScenePoint, c: ScenePoint): DoubleArray {
    val abX = b.x - a.x
    val abY = b.y - a.y
    val abZ = b.z - a.z
    val acX = c.x - a.x
    val acY = c.y - a.y
    val acZ = c.z - a.z
    val x = abY * acZ - abZ * acY
    val y = abZ * acX - abX * acZ
    val z = abX * acY - abY * acX
    val length = kotlin.math.sqrt(x * x + y * y + z * z)
    return if (length <= 1.0e-9) {
      doubleArrayOf(0.0, 0.0, 0.0)
    } else {
      doubleArrayOf(x / length, y / length, z / length)
    }
  }

  private fun normalDot(first: DoubleArray, second: DoubleArray): Double =
    first[0] * second[0] + first[1] * second[1] + first[2] * second[2]

  private fun boundsForPoints(points: List<ScenePoint>): SceneBounds =
    boundsFromPoints(points)
}
