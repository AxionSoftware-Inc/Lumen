package com.example.viewer_flutter

import com.google.android.filament.Box
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.IntBuffer
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.round
import kotlin.math.sqrt

/**
 * Geometric, bounding, and buffer-assembly utility functions for the Filament renderer.
 *
 * Keeps pure geometric math and buffer manipulations separate from host view lifecycle.
 */
internal object RenderSceneGeometryUtils {

  fun boxCorners(bounds: SceneBounds): List<ScenePoint> = listOf(
    ScenePoint(bounds.min.x, bounds.min.y, bounds.min.z),
    ScenePoint(bounds.max.x, bounds.min.y, bounds.min.z),
    ScenePoint(bounds.max.x, bounds.max.y, bounds.min.z),
    ScenePoint(bounds.min.x, bounds.max.y, bounds.min.z),
    ScenePoint(bounds.min.x, bounds.min.y, bounds.max.z),
    ScenePoint(bounds.max.x, bounds.min.y, bounds.max.z),
    ScenePoint(bounds.max.x, bounds.max.y, bounds.max.z),
    ScenePoint(bounds.min.x, bounds.max.y, bounds.max.z),
  )

  fun toFilamentPoint(point: ScenePoint): ScenePoint =
    ScenePoint(point.x, point.z, -point.y)

  fun fromFilamentPoint(point: ScenePoint): ScenePoint =
    ScenePoint(point.x, -point.z, point.y)

  fun boundsForPoints(points: List<ScenePoint>): SceneBounds {
    if (points.isEmpty()) {
      return SceneBounds(ScenePoint(0.0, 0.0, 0.0), ScenePoint(0.0, 0.0, 0.0))
    }
    val first = points[0]
    var minX = first.x
    var minY = first.y
    var minZ = first.z
    var maxX = first.x
    var maxY = first.y
    var maxZ = first.z
    for (i in 1 until points.size) {
      val point = points[i]
      minX = min(minX, point.x)
      minY = min(minY, point.y)
      minZ = min(minZ, point.z)
      maxX = max(maxX, point.x)
      maxY = max(maxY, point.y)
      maxZ = max(maxZ, point.z)
    }
    return SceneBounds(
      min = ScenePoint(minX, minY, minZ),
      max = ScenePoint(maxX, maxY, maxZ),
    )
  }

  fun transformBounds(bounds: SceneBounds): SceneBounds =
    boundsForPoints(boxCorners(bounds).map(::toFilamentPoint))

  fun filamentBox(bounds: SceneBounds): Box {
    val centerX = (bounds.min.x + bounds.max.x) * 0.5
    val centerY = (bounds.min.y + bounds.max.y) * 0.5
    val centerZ = (bounds.min.z + bounds.max.z) * 0.5
    val halfX = max((bounds.max.x - bounds.min.x) * 0.5, 0.001)
    val halfY = max((bounds.max.y - bounds.min.y) * 0.5, 0.001)
    val halfZ = max((bounds.max.z - bounds.min.z) * 0.5, 0.001)
    return Box(
      centerX.toFloat(), centerY.toFloat(), centerZ.toFloat(),
      halfX.toFloat(), halfY.toFloat(), halfZ.toFloat(),
    )
  }

  fun dotScenePoints(first: ScenePoint, second: ScenePoint): Double =
    first.x * second.x + first.y * second.y + first.z * second.z

  fun normalizeScenePoint(value: ScenePoint): ScenePoint {
    val length = sqrt(dotScenePoints(value, value))
    return if (length <= 1.0e-9) ScenePoint(0.0, 0.0, 0.0) else {
      ScenePoint(value.x / length, value.y / length, value.z / length)
    }
  }

  fun triangleNormal(a: ScenePoint, b: ScenePoint, c: ScenePoint): DoubleArray {
    val abX = b.x - a.x; val abY = b.y - a.y; val abZ = b.z - a.z
    val acX = c.x - a.x; val acY = c.y - a.y; val acZ = c.z - a.z
    val x = abY * acZ - abZ * acY
    val y = abZ * acX - abX * acZ
    val z = abX * acY - abY * acX
    val length = sqrt(x * x + y * y + z * z)
    return if (length <= 1e-9) doubleArrayOf(0.0, 0.0, 0.0) else doubleArrayOf(x / length, y / length, z / length)
  }

  fun normalDot(first: DoubleArray, second: DoubleArray): Double =
    first[0] * second[0] + first[1] * second[1] + first[2] * second[2]

  fun unionBounds(first: SceneBounds, second: SceneBounds): SceneBounds = SceneBounds(
    min = ScenePoint(
      min(first.min.x, second.min.x),
      min(first.min.y, second.min.y),
      min(first.min.z, second.min.z),
    ),
    max = ScenePoint(
      max(first.max.x, second.max.x),
      max(first.max.y, second.max.y),
      max(first.max.z, second.max.z),
    ),
  )

  fun combineGeometry(geometries: List<GeometryData>): GeometryData? {
    if (geometries.isEmpty()) return null
    val vertexCount = geometries.sumOf { it.vertexCount }
    val indexCount = geometries.sumOf { it.indexCount }
    if (vertexCount == 0 || indexCount == 0) return null
    val vertexData = ByteBuffer.allocateDirect(vertexCount * 12).order(ByteOrder.nativeOrder())
    val indexData = ByteBuffer.allocateDirect(indexCount * Int.SIZE_BYTES)
      .order(ByteOrder.nativeOrder()).asIntBuffer()
    var vertexOffset = 0
    for (geometry in geometries) {
      val vertices = geometry.vertexData.duplicate().apply { rewind() }
      vertexData.put(vertices)
      val indices = geometry.indexData.duplicate().apply { rewind() }
      while (indices.hasRemaining()) indexData.put(indices.get() + vertexOffset)
      vertexOffset += geometry.vertexCount
    }
    vertexData.flip()
    indexData.flip()
    val bounds = geometries.map { it.bounds }.reduce(::unionBounds)
    return GeometryData(vertexCount, indexCount, vertexData, indexData, bounds)
  }

  fun combineEdgeGeometry(
    geometries: List<GeometryData>,
    emittedSegments: MutableSet<EdgeSegmentKey>,
  ): GeometryData? {
    if (geometries.isEmpty()) return null
    if (geometries.any { it.vertexCount % 4 != 0 || it.indexCount != (it.vertexCount / 4) * 6 }) {
      return combineGeometry(geometries)
    }

    fun pointKey(x: Double, y: Double, z: Double) = EdgePointKey(
      round(x * 10000.0).toLong(),
      round(y * 10000.0).toLong(),
      round(z * 10000.0).toLong(),
    )

    fun comesBefore(first: EdgePointKey, second: EdgePointKey): Boolean = when {
      first.x != second.x -> first.x < second.x
      first.y != second.y -> first.y < second.y
      else -> first.z < second.z
    }

    val screenSpace = geometries.all { it.vertexStrideBytes == 28 }
    val floatsPerVertex = if (screenSpace) 7 else 3
    val floatsPerRibbon = floatsPerVertex * 4
    val ribbons = linkedMapOf<EdgeSegmentKey, FloatArray>()
    for (geometry in geometries) {
      if (geometry.vertexStrideBytes != (if (screenSpace) 28 else 12)) continue
      val source = geometry.vertexData.duplicate()
        .order(ByteOrder.nativeOrder())
        .apply { rewind() }
        .asFloatBuffer()
      repeat(geometry.vertexCount / 4) {
        val ribbon = FloatArray(floatsPerRibbon)
        source.get(ribbon)
        val first = if (screenSpace) {
          pointKey(ribbon[0].toDouble(), ribbon[1].toDouble(), ribbon[2].toDouble())
        } else {
          pointKey(
            (ribbon[0] + ribbon[3]) * 0.5,
            (ribbon[1] + ribbon[4]) * 0.5,
            (ribbon[2] + ribbon[5]) * 0.5,
          )
        }
        val second = if (screenSpace) {
          pointKey(ribbon[14].toDouble(), ribbon[15].toDouble(), ribbon[16].toDouble())
        } else {
          pointKey(
            (ribbon[6] + ribbon[9]) * 0.5,
            (ribbon[7] + ribbon[10]) * 0.5,
            (ribbon[8] + ribbon[11]) * 0.5,
          )
        }
        if (first == second) return@repeat
        val key = if (comesBefore(first, second)) {
          EdgeSegmentKey(first, second)
        } else {
          EdgeSegmentKey(second, first)
        }
        if (key !in emittedSegments) {
          ribbons.putIfAbsent(key, ribbon)
        }
      }
    }
    if (ribbons.isEmpty()) return null
    emittedSegments += ribbons.keys

    val strideBytes = floatsPerVertex * Float.SIZE_BYTES
    val vertexCount = ribbons.size * 4
    val indexCount = ribbons.size * 6
    val vertexData = ByteBuffer.allocateDirect(vertexCount * strideBytes)
      .order(ByteOrder.nativeOrder())
    val rawIndexData = ByteBuffer.allocateDirect(indexCount * Int.SIZE_BYTES)
      .order(ByteOrder.nativeOrder())
    val indexData = rawIndexData.asIntBuffer()
    var vertexOffset = 0
    for (ribbon in ribbons.values) {
      for (value in ribbon) vertexData.putFloat(value)
      indexData.put(vertexOffset)
      indexData.put(vertexOffset + 1)
      indexData.put(vertexOffset + 2)
      indexData.put(vertexOffset + 2)
      indexData.put(vertexOffset + 1)
      indexData.put(vertexOffset + 3)
      vertexOffset += 4
    }
    vertexData.flip()
    indexData.flip()
    val bounds = geometries.map { it.bounds }.reduce(::unionBounds)
    return GeometryData(
      vertexCount,
      indexCount,
      vertexData,
      indexData,
      bounds,
      rawIndexBuffer = rawIndexData,
      vertexStrideBytes = strideBytes,
    )
  }

  fun vertexDataWithTangents(geometry: GeometryData): ByteBuffer {
    val rawIdx = geometry.rawIndexBuffer
    if (rawIdx != null && geometry.vertexData.isDirect && rawIdx.isDirect && geometry.indexCount >= 3) {
      val result = ByteBuffer.allocateDirect(geometry.vertexCount * 28).order(ByteOrder.nativeOrder())
      val ok = try {
        NativeBimCacheBridge.nativeComputeVertexDataWithTangents(
          geometry.vertexData,
          geometry.vertexCount,
          rawIdx,
          geometry.indexCount,
          result,
        )
      } catch (_: Throwable) {
        false
      }
      if (ok) {
        result.position(0)
        result.limit(geometry.vertexCount * 28)
        return result
      }
    }
    val positions = FloatArray(geometry.vertexCount * 3)
    val source = geometry.vertexData.duplicate().order(ByteOrder.nativeOrder()).apply { rewind() }
      .asFloatBuffer()
    source.get(positions)
    val normals = DoubleArray(geometry.vertexCount * 3)
    val indices = geometry.indexData.duplicate().apply { rewind() }
    while (indices.remaining() >= 3) {
      val first = indices.get()
      val second = indices.get()
      val third = indices.get()
      if (first !in 0 until geometry.vertexCount ||
        second !in 0 until geometry.vertexCount ||
        third !in 0 until geometry.vertexCount
      ) continue
      val ax = positions[second * 3] - positions[first * 3]
      val ay = positions[second * 3 + 1] - positions[first * 3 + 1]
      val az = positions[second * 3 + 2] - positions[first * 3 + 2]
      val bx = positions[third * 3] - positions[first * 3]
      val by = positions[third * 3 + 1] - positions[first * 3 + 1]
      val bz = positions[third * 3 + 2] - positions[first * 3 + 2]
      val nx = ay * bz - az * by
      val ny = az * bx - ax * bz
      val nz = ax * by - ay * bx
      for (index in intArrayOf(first, second, third)) {
        normals[index * 3] += nx
        normals[index * 3 + 1] += ny
        normals[index * 3 + 2] += nz
      }
    }
    val result = ByteBuffer.allocateDirect(geometry.vertexCount * 28).order(ByteOrder.nativeOrder())
    repeat(geometry.vertexCount) { index ->
      result.putFloat(positions[index * 3])
      result.putFloat(positions[index * 3 + 1])
      result.putFloat(positions[index * 3 + 2])
      var nx = normals[index * 3]
      var ny = normals[index * 3 + 1]
      var nz = normals[index * 3 + 2]
      val length = sqrt(nx * nx + ny * ny + nz * nz)
      if (length <= 1.0e-12) {
        nx = 0.0
        ny = 1.0
        nz = 0.0
      } else {
        nx /= length
        ny /= length
        nz /= length
      }
      val dot = nz.coerceIn(-1.0, 1.0)
      if (dot < -0.9999) {
        result.putFloat(0.0f)
        result.putFloat(1.0f)
        result.putFloat(0.0f)
        result.putFloat(0.0f)
      } else {
        val denominator = sqrt(2.0 * (1.0 + dot)).coerceAtLeast(1.0e-8)
        result.putFloat((-ny / denominator).toFloat())
        result.putFloat((nx / denominator).toFloat())
        result.putFloat(0.0f)
        result.putFloat(sqrt((1.0 + dot) * 0.5).toFloat())
      }
    }
    result.flip()
    return result
  }

  fun wallAxisEndpoints(metadata: Map<String, String>): WallAxis? {
    fun coordinate(key: String): Double? = metadata[key]
      ?.toDoubleOrNull()
      ?.takeIf { it.isFinite() }
    val startX = coordinate("start_x") ?: return null
    val startZ = coordinate("start_y") ?: return null
    val endX = coordinate("end_x") ?: return null
    val endZ = coordinate("end_y") ?: return null
    return WallAxis(
      ScenePoint(startX, 0.0, -startZ),
      ScenePoint(endX, 0.0, -endZ),
    )
  }

  fun wallAxisEndpoints(objectData: SceneObject): WallAxis? =
    wallAxisEndpoints(objectData.metadata)

  fun wallFaceOffset(point: ScenePoint, bounds: SceneBounds): ScenePoint {
    val offset = 0.006
    val candidates = listOf(
      abs(point.x - bounds.min.x) to ScenePoint(-offset, 0.0, 0.0),
      abs(point.x - bounds.max.x) to ScenePoint(offset, 0.0, 0.0),
      abs(point.z - bounds.min.z) to ScenePoint(0.0, 0.0, -offset),
      abs(point.z - bounds.max.z) to ScenePoint(0.0, 0.0, offset),
    )
    return candidates.minByOrNull { it.first }?.second ?: ScenePoint(0.0, 0.0, 0.0)
  }

  fun wallVerticalEnvelopeSegments(
    points: List<ScenePoint>,
    bounds: SceneBounds,
  ): List<Pair<ScenePoint, ScenePoint>> {
    val epsilon = 1e-5
    data class HorizontalKey(val x: Long, val z: Long)
    fun key(point: ScenePoint) = HorizontalKey(
      round(point.x * 100000.0).toLong(),
      round(point.z * 100000.0).toLong(),
    )
    val lower = linkedMapOf<HorizontalKey, ScenePoint>()
    val upper = linkedMapOf<HorizontalKey, ScenePoint>()
    for (point in points) {
      if (abs(point.y - bounds.min.y) <= epsilon) lower.putIfAbsent(key(point), point)
      if (abs(point.y - bounds.max.y) <= epsilon) upper.putIfAbsent(key(point), point)
    }
    return lower.mapNotNull { (horizontal, first) ->
      upper[horizontal]?.let { second -> first to second }
    }
  }

  fun wallIntersectionSegments(
    points: List<ScenePoint>,
    triangles: List<IntArray>,
    elevations: List<Double>,
    bounds: SceneBounds,
  ): List<Pair<ScenePoint, ScenePoint>> {
    val result = linkedMapOf<String, Pair<ScenePoint, ScenePoint>>()
    val epsilon = 1e-5
    for (elevation in elevations.distinct()) {
      if (elevation < bounds.min.y - epsilon || elevation > bounds.max.y + epsilon) continue
      for (triangle in triangles) {
        if (triangle.size != 3 || triangle.any { it !in points.indices }) continue
        val trianglePoints = triangle.map { points[it] }
        val hits = mutableListOf<ScenePoint>()
        for ((first, second) in arrayOf(
          trianglePoints[0] to trianglePoints[1],
          trianglePoints[1] to trianglePoints[2],
          trianglePoints[2] to trianglePoints[0],
        )) {
          val firstDelta = first.y - elevation
          val secondDelta = second.y - elevation
          if (abs(firstDelta) <= epsilon && abs(secondDelta) <= epsilon) continue
          if ((firstDelta < -epsilon && secondDelta < -epsilon) ||
            (firstDelta > epsilon && secondDelta > epsilon)) continue
          val denominator = second.y - first.y
          if (abs(denominator) <= epsilon) continue
          val t = ((elevation - first.y) / denominator).coerceIn(0.0, 1.0)
          val hit = ScenePoint(
            first.x + (second.x - first.x) * t,
            elevation,
            first.z + (second.z - first.z) * t,
          )
          if (hits.none { abs(it.x - hit.x) <= epsilon && abs(it.z - hit.z) <= epsilon }) {
            hits.add(hit)
          }
        }
        if (hits.size >= 2 && abs(hits[0].x - hits[1].x) + abs(hits[0].z - hits[1].z) > epsilon) {
          val first = hits[0]
          val second = hits[1]
          fun key(point: ScenePoint) = "${round(point.x * 100000.0)}:${round(point.y * 100000.0)}:${round(point.z * 100000.0)}"
          val firstKey = key(first)
          val secondKey = key(second)
          val segmentKey = if (firstKey <= secondKey) "$firstKey|$secondKey" else "$secondKey|$firstKey"
          result.putIfAbsent(segmentKey, first to second)
        }
      }
    }
    return result.values.toList()
  }

  fun clippedFeatureEdges(
    points: List<ScenePoint>,
    triangles: List<IntArray>,
    clipPlanes: List<ClipPlane>,
  ): List<NativeVisualEdge> {
    data class PointKey(val x: Long, val y: Long, val z: Long)
    data class EdgeUse(
      val first: Int,
      val second: Int,
      val triangleIndices: MutableList<Int> = mutableListOf(),
      val normals: MutableList<DoubleArray> = mutableListOf(),
    )
    fun pointKey(point: ScenePoint) = PointKey(
      round(point.x * 100000.0).toLong(),
      round(point.y * 100000.0).toLong(),
      round(point.z * 100000.0).toLong(),
    )
    fun orderedKey(first: PointKey, second: PointKey): String {
      val a = "${first.x}:${first.y}:${first.z}"
      val b = "${second.x}:${second.y}:${second.z}"
      return if (a <= b) "$a|$b" else "$b|$a"
    }
    val uses = linkedMapOf<String, EdgeUse>()
    for ((triangleIndex, triangle) in triangles.withIndex()) {
      if (triangle.size != 3 || triangle.any { it !in points.indices }) continue
      val normal = triangleNormal(
        points[triangle[0]], points[triangle[1]], points[triangle[2]],
      )
      for ((first, second) in arrayOf(
        triangle[0] to triangle[1],
        triangle[1] to triangle[2],
        triangle[2] to triangle[0],
      )) {
        val key = orderedKey(pointKey(points[first]), pointKey(points[second]))
        val use = uses.getOrPut(key) { EdgeUse(first, second) }
        use.triangleIndices.add(triangleIndex)
        use.normals.add(normal)
      }
    }
    return uses.values.mapNotNull { use ->
      val first = points[use.first]
      val second = points[use.second]
      val onCutPlane = clipPlanes.any { plane ->
        abs(plane.distance(first)) <= 1.0e-5 &&
          abs(plane.distance(second)) <= 1.0e-5
      }
      val sharp = use.normals.indices.any { left ->
        (left + 1 until use.normals.size).any { right ->
          abs(normalDot(use.normals[left], use.normals[right])) < 0.82
        }
      }
      if (onCutPlane || sharp) {
        NativeVisualEdge(
          first = use.first,
          second = use.second,
          triangleIndices = use.triangleIndices.toIntArray(),
          sharp = sharp || onCutPlane,
        )
      } else {
        null
      }
    }
  }

  fun nativeCacheFilamentPositions(chunk: NativeBimCacheChunk): ByteBuffer {
    val source = chunk.positions.duplicate()
      .order(ByteOrder.nativeOrder())
      .apply { rewind() }
    val vertexCount = source.capacity() / 12
    val converted = ByteBuffer.allocateDirect(vertexCount * 12)
      .order(ByteOrder.nativeOrder())
    for (vertexIndex in 0 until vertexCount) {
      val offset = vertexIndex * 12
      val sourceX = source.getFloat(offset)
      val sourceY = source.getFloat(offset + 4)
      val sourceZ = source.getFloat(offset + 8)
      converted.putFloat(sourceX)
      converted.putFloat(sourceZ)
      converted.putFloat(-sourceY)
    }
    converted.flip()
    return converted
  }

  fun nativeCacheFilamentVertexDataWithTangents(
    chunk: NativeBimCacheChunk,
    filamentPositions: ByteBuffer,
  ): ByteBuffer {
    val vertexCount = filamentPositions.capacity() / 12
    val result = ByteBuffer.allocateDirect(vertexCount * 28).order(ByteOrder.nativeOrder())
    val rawIndices = chunk.rawIndices
    val indexCount = rawIndices.capacity() / Int.SIZE_BYTES
    if (filamentPositions.isDirect && rawIndices.isDirect && indexCount >= 3) {
      val ok = try {
        NativeBimCacheBridge.nativeComputeVertexDataWithTangents(
          filamentPositions,
          vertexCount,
          rawIndices,
          indexCount,
          result,
        )
      } catch (_: Throwable) {
        false
      }
      if (ok) {
        result.position(0)
        result.limit(vertexCount * 28)
        return result
      }
    }
    val positions = FloatArray(vertexCount * 3)
    val posBuf = filamentPositions.duplicate().order(ByteOrder.nativeOrder()).apply { rewind() }
      .asFloatBuffer()
    posBuf.get(positions)
    val normals = DoubleArray(vertexCount * 3)
    val indices = chunk.indices.duplicate().apply { rewind() }
    while (indices.remaining() >= 3) {
      val first = indices.get()
      val second = indices.get()
      val third = indices.get()
      if (first !in 0 until vertexCount ||
        second !in 0 until vertexCount ||
        third !in 0 until vertexCount
      ) continue
      val ax = positions[second * 3] - positions[first * 3]
      val ay = positions[second * 3 + 1] - positions[first * 3 + 1]
      val az = positions[second * 3 + 2] - positions[first * 3 + 2]
      val bx = positions[third * 3] - positions[first * 3]
      val by = positions[third * 3 + 1] - positions[first * 3 + 1]
      val bz = positions[third * 3 + 2] - positions[first * 3 + 2]
      val nx = ay * bz - az * by
      val ny = az * bx - ax * bz
      val nz = ax * by - ay * bx
      for (index in intArrayOf(first, second, third)) {
        normals[index * 3] += nx
        normals[index * 3 + 1] += ny
        normals[index * 3 + 2] += nz
      }
    }
    val fallbackResult = ByteBuffer.allocateDirect(vertexCount * 28).order(ByteOrder.nativeOrder())
    repeat(vertexCount) { index ->
      fallbackResult.putFloat(positions[index * 3])
      fallbackResult.putFloat(positions[index * 3 + 1])
      fallbackResult.putFloat(positions[index * 3 + 2])
      var nx = normals[index * 3]
      var ny = normals[index * 3 + 1]
      var nz = normals[index * 3 + 2]
      val length = kotlin.math.sqrt(nx * nx + ny * ny + nz * nz)
      if (length <= 1.0e-12) {
        nx = 0.0
        ny = 1.0
        nz = 0.0
      } else {
        nx /= length
        ny /= length
        nz /= length
      }
      val dot = nz.coerceIn(-1.0, 1.0)
      if (dot < -0.9999) {
        fallbackResult.putFloat(0.0f)
        fallbackResult.putFloat(1.0f)
        fallbackResult.putFloat(0.0f)
        fallbackResult.putFloat(0.0f)
      } else {
        val s = kotlin.math.sqrt((1.0 + dot) * 2.0)
        val invS = 1.0 / s
        fallbackResult.putFloat((-ny * invS).toFloat())
        fallbackResult.putFloat((nx * invS).toFloat())
        fallbackResult.putFloat(0.0f)
        fallbackResult.putFloat((s * 0.5).toFloat())
      }
    }
    fallbackResult.flip()
    return fallbackResult
  }

  fun planeThrough(point: ScenePoint, normal: ScenePoint, allowance: Double = 0.0): ClipPlane =
    ClipPlane(normal, -(normal.x * point.x + normal.y * point.y + normal.z * point.z) + allowance)

  fun boxClipPlanes(minPoint: ScenePoint, maxPoint: ScenePoint): List<ClipPlane> = listOf(
    ClipPlane(ScenePoint(1.0, 0.0, 0.0), -minPoint.x),
    ClipPlane(ScenePoint(-1.0, 0.0, 0.0), maxPoint.x),
    ClipPlane(ScenePoint(0.0, 1.0, 0.0), -minPoint.y),
    ClipPlane(ScenePoint(0.0, -1.0, 0.0), maxPoint.y),
    ClipPlane(ScenePoint(0.0, 0.0, 1.0), -minPoint.z),
    ClipPlane(ScenePoint(0.0, 0.0, -1.0), maxPoint.z),
  )

  fun updateSectionBounds(
    handle: String,
    delta: Double,
    minPoint: ScenePoint,
    maxPoint: ScenePoint,
    minimumSpan: Double = 0.02,
  ): Pair<ScenePoint, ScenePoint> {
    var min = minPoint
    var max = maxPoint
    when (handle) {
      "xMin" -> min = min.copy(x = (min.x + delta).coerceAtMost(max.x - minimumSpan))
      "xMax" -> max = max.copy(x = (max.x + delta).coerceAtLeast(min.x + minimumSpan))
      "yMin" -> min = min.copy(y = (min.y + delta).coerceAtMost(max.y - minimumSpan))
      "yMax" -> max = max.copy(y = (max.y + delta).coerceAtLeast(min.y + minimumSpan))
      "zMin" -> min = min.copy(z = (min.z + delta).coerceAtMost(max.z - minimumSpan))
      "zMax" -> max = max.copy(z = (max.z + delta).coerceAtLeast(min.z + minimumSpan))
    }
    return min to max
  }

  fun meshGeometryFor(
    objectData: SceneObject,
    triangleBudget: Int? = null,
    onInvalidFacesSkipped: ((Int) -> Unit)? = null,
  ): Pair<List<ScenePoint>, List<IntArray>>? {
    val mesh = objectData.mesh
    val flatPositions = mesh.flatPositions
    val intIndices = mesh.intIndices

    if (flatPositions != null && intIndices != null) {
      if (flatPositions.isEmpty() || intIndices.size < 3) return null
      val vertexCount = flatPositions.size / 3
      val points = ArrayList<ScenePoint>(vertexCount)
      var i = 0
      while (i <= flatPositions.size - 3) {
        val px = flatPositions[i].toDouble()
        val py = flatPositions[i + 1].toDouble()
        val pz = flatPositions[i + 2].toDouble()
        if (!px.isFinite() || !py.isFinite() || !pz.isFinite()) return null
        points.add(ScenePoint(px, pz, -py))
        i += 3
      }
      var rejectedFaces = 0
      val sourceTriangleCount = intIndices.size / 3
      val stride = triangleBudget
        ?.takeIf { it > 0 && sourceTriangleCount > it }
        ?.let { max(1, (sourceTriangleCount + it - 1) / it) }
        ?: 1
      val triangles = ArrayList<IntArray>(sourceTriangleCount / stride)
      for (triangleIndex in 0 until sourceTriangleCount) {
        if (stride > 1 && triangleIndex % stride != 0 && triangleIndex != sourceTriangleCount - 1) {
          continue
        }
        val offset = triangleIndex * 3
        val i0 = intIndices[offset]
        val i1 = intIndices[offset + 1]
        val i2 = intIndices[offset + 2]
        if (i0 !in 0 until vertexCount || i1 !in 0 until vertexCount || i2 !in 0 until vertexCount) {
          rejectedFaces += 1
          continue
        }
        val first = points[i0]
        val second = points[i1]
        val third = points[i2]
        val abX = second.x - first.x
        val abY = second.y - first.y
        val abZ = second.z - first.z
        val acX = third.x - first.x
        val acY = third.y - first.y
        val acZ = third.z - first.z
        val crossX = abY * acZ - abZ * acY
        val crossY = abZ * acX - abX * acZ
        val crossZ = abX * acY - abY * acX
        val areaSquared = crossX * crossX + crossY * crossY + crossZ * crossZ
        if (!areaSquared.isFinite() || areaSquared <= 1.0e-16) {
          rejectedFaces += 1
        } else {
          triangles.add(intArrayOf(i0, i1, i2))
        }
      }
      if (rejectedFaces > 0) {
        onInvalidFacesSkipped?.invoke(rejectedFaces)
      }
      return if (triangles.isNotEmpty()) points to triangles else null
    }

    if (mesh.positions.isEmpty() || mesh.indices.size < 3) return null
    val points = mesh.positions.map(::toFilamentPoint)
    if (points.isEmpty() || points.any { point ->
        !point.x.isFinite() || !point.y.isFinite() || !point.z.isFinite()
      }) {
      return null
    }
    var rejectedFaces = 0
    val sourceTriangleCount = mesh.indices.size / 3
    val stride = triangleBudget
      ?.takeIf { it > 0 && sourceTriangleCount > it }
      ?.let { max(1, (sourceTriangleCount + it - 1) / it) }
      ?: 1
    val triangles = (0 until sourceTriangleCount).mapNotNull { triangleIndex ->
      if (stride > 1 && triangleIndex % stride != 0 && triangleIndex != sourceTriangleCount - 1) {
        return@mapNotNull null
      }
      val offset = triangleIndex * 3
      val group = mesh.indices.subList(offset, offset + 3)
      if (group.size != 3 || group.any { it !in points.indices }) {
        rejectedFaces += 1
        return@mapNotNull null
      }
      val first = points[group[0]]
      val second = points[group[1]]
      val third = points[group[2]]
      val abX = second.x - first.x
      val abY = second.y - first.y
      val abZ = second.z - first.z
      val acX = third.x - first.x
      val acY = third.y - first.y
      val acZ = third.z - first.z
      val crossX = abY * acZ - abZ * acY
      val crossY = abZ * acX - abX * acZ
      val crossZ = abX * acY - abY * acX
      val areaSquared = crossX * crossX + crossY * crossY + crossZ * crossZ
      if (!areaSquared.isFinite() || areaSquared <= 1.0e-16) {
        rejectedFaces += 1
        null
      } else {
        intArrayOf(group[0], group[1], group[2])
      }
    }
    if (rejectedFaces > 0) {
      onInvalidFacesSkipped?.invoke(rejectedFaces)
    }
    return triangles.takeIf { it.isNotEmpty() }?.let { points to it }
  }

  private fun isMepFitting(objectData: SceneObject): Boolean {
    val cat = (objectData.metadata["revit_category"]
      ?: objectData.metadata["category"]
      ?: objectData.metadata["family_category"]
      ?: objectData.metadata["family_name"]
      ?: "").lowercase()
    if (cat.isEmpty()) return false
    // Exclude valves/dampers/accessories from normal inflation so handwheels and stems stay crisp.
    if (cat.contains("valve") || cat.contains("damper") || cat.contains("accessory")) {
      return false
    }
    return cat.contains("fitting") ||
      cat.contains("elbow") ||
      cat.contains("tee") ||
      cat.contains("transition") ||
      cat.contains("coupling") ||
      cat.contains("union")
  }

  private fun computeWeldedVertexNormalsFilament(
    flatPositions: FloatArray,
    intIndices: IntArray,
  ): FloatArray {
    val vertexCount = flatPositions.size / 3
    val normalsByKey = HashMap<Long, MutableList<FloatArray>>(vertexCount)
    val vertexKeys = LongArray(vertexCount)
    for (i in 0 until vertexCount) {
      val b = i * 3
      val qx = kotlin.math.round(flatPositions[b] * 1000.0).toLong() + 1048576L
      val qy = kotlin.math.round(flatPositions[b + 2] * 1000.0).toLong() + 1048576L
      val qz = kotlin.math.round(-flatPositions[b + 1] * 1000.0).toLong() + 1048576L
      vertexKeys[i] = (qx shl 42) or ((qy and 0x1FFFFFL) shl 21) or (qz and 0x1FFFFFL)
    }
    val triCount = intIndices.size / 3
    for (t in 0 until triCount) {
      val base = t * 3
      val i0 = intIndices[base]
      val i1 = intIndices[base + 1]
      val i2 = intIndices[base + 2]
      if (i0 !in 0 until vertexCount || i1 !in 0 until vertexCount || i2 !in 0 until vertexCount) continue
      val b0 = i0 * 3; val b1 = i1 * 3; val b2 = i2 * 3
      val p0x = flatPositions[b0]; val p0y = flatPositions[b0 + 2]; val p0z = -flatPositions[b0 + 1]
      val p1x = flatPositions[b1]; val p1y = flatPositions[b1 + 2]; val p1z = -flatPositions[b1 + 1]
      val p2x = flatPositions[b2]; val p2y = flatPositions[b2 + 2]; val p2z = -flatPositions[b2 + 1]
      val abX = p1x - p0x; val abY = p1y - p0y; val abZ = p1z - p0z
      val acX = p2x - p0x; val acY = p2y - p0y; val acZ = p2z - p0z
      val cx = abY * acZ - abZ * acY
      val cy = abZ * acX - abX * acZ
      val cz = abX * acY - abY * acX
      val len = kotlin.math.sqrt((cx * cx + cy * cy + cz * cz).toDouble()).toFloat()
      if (!len.isFinite() || len <= 1.0e-7f) continue
      val nx = cx / len; val ny = cy / len; val nz = cz / len
      for (idx in intArrayOf(i0, i1, i2)) {
        val key = vertexKeys[idx]
        val list = normalsByKey.getOrPut(key) { ArrayList(3) }
        var duplicate = false
        for (existing in list) {
          if (existing[0] * nx + existing[1] * ny + existing[2] * nz > 0.985f) {
            duplicate = true
            break
          }
        }
        if (!duplicate && list.size < 6) {
          list.add(floatArrayOf(nx, ny, nz))
        }
      }
    }
    val out = FloatArray(vertexCount * 3)
    for (i in 0 until vertexCount) {
      val list = normalsByKey[vertexKeys[i]] ?: continue
      var sx = 0f; var sy = 0f; var sz = 0f
      for (n in list) {
        sx += n[0]; sy += n[1]; sz += n[2]
      }
      val len = kotlin.math.sqrt((sx * sx + sy * sy + sz * sz).toDouble()).toFloat()
      if (len > 1.0e-6f) {
        val ob = i * 3
        out[ob] = sx / len
        out[ob + 1] = sy / len
        out[ob + 2] = sz / len
      }
    }
    return out
  }

  fun objectGeometryDirect(
    objectData: SceneObject,
    onInvalidFacesSkipped: ((Int) -> Unit)? = null,
  ): GeometryData? {
    val mesh = objectData.mesh
    val flatPositions = mesh.flatPositions ?: return null
    val intIndices = mesh.intIndices ?: return null
    if (flatPositions.isEmpty() || intIndices.size < 3) return null
    val vertexCount = flatPositions.size / 3
    val sourceTriangleCount = intIndices.size / 3

    val inflateNormals = if (isMepFitting(objectData)) {
      computeWeldedVertexNormalsFilament(flatPositions, intIndices)
    } else null
    val inflateMeters = if (inflateNormals != null) {
      var rMinX = Float.POSITIVE_INFINITY
      var rMinY = Float.POSITIVE_INFINITY
      var rMinZ = Float.POSITIVE_INFINITY
      var rMaxX = Float.NEGATIVE_INFINITY
      var rMaxY = Float.NEGATIVE_INFINITY
      var rMaxZ = Float.NEGATIVE_INFINITY
      for (i in 0 until vertexCount) {
        val b = i * 3
        val x = flatPositions[b]
        val y = flatPositions[b + 1]
        val z = flatPositions[b + 2]
        if (x < rMinX) rMinX = x
        if (y < rMinY) rMinY = y
        if (z < rMinZ) rMinZ = z
        if (x > rMaxX) rMaxX = x
        if (y > rMaxY) rMaxY = y
        if (z > rMaxZ) rMaxZ = z
      }
      val minSpan = minOf(rMaxX - rMinX, rMaxY - rMinY, rMaxZ - rMinZ)
      (minSpan * 0.055f).coerceIn(0.002f, 0.010f)
    } else 0f

    val vertexData = ByteBuffer.allocateDirect(vertexCount * 12).order(ByteOrder.nativeOrder())
    val floatBuf = vertexData.asFloatBuffer()
    var minX = Float.POSITIVE_INFINITY
    var minY = Float.POSITIVE_INFINITY
    var minZ = Float.POSITIVE_INFINITY
    var maxX = Float.NEGATIVE_INFINITY
    var maxY = Float.NEGATIVE_INFINITY
    var maxZ = Float.NEGATIVE_INFINITY

    for (i in 0 until vertexCount) {
      val base = i * 3
      val px = flatPositions[base]
      val py = flatPositions[base + 1]
      val pz = flatPositions[base + 2]
      if (!px.isFinite() || !py.isFinite() || !pz.isFinite()) return null
      var fx = px
      var fy = pz
      var fz = -py
      if (inflateNormals != null) {
        fx += inflateNormals[base] * inflateMeters
        fy += inflateNormals[base + 1] * inflateMeters
        fz += inflateNormals[base + 2] * inflateMeters
      }
      floatBuf.put(fx)
      floatBuf.put(fy)
      floatBuf.put(fz)

      if (fx < minX) minX = fx
      if (fy < minY) minY = fy
      if (fz < minZ) minZ = fz
      if (fx > maxX) maxX = fx
      if (fy > maxY) maxY = fy
      if (fz > maxZ) maxZ = fz
    }
    floatBuf.flip()
    vertexData.position(0)
    vertexData.limit(vertexCount * 12)

    val rawIndexData = ByteBuffer.allocateDirect(intIndices.size * Int.SIZE_BYTES).order(ByteOrder.nativeOrder())
    val indexBuf = rawIndexData.asIntBuffer()
    var validIndexCount = 0
    var rejectedFaces = 0

    for (t in 0 until sourceTriangleCount) {
      val base = t * 3
      val i0 = intIndices[base]
      val i1 = intIndices[base + 1]
      val i2 = intIndices[base + 2]
      if (i0 !in 0 until vertexCount || i1 !in 0 until vertexCount || i2 !in 0 until vertexCount) {
        rejectedFaces += 1
        continue
      }
      val b0 = i0 * 3
      val b1 = i1 * 3
      val b2 = i2 * 3
      val p0x = flatPositions[b0]; val p0y = flatPositions[b0 + 2]; val p0z = -flatPositions[b0 + 1]
      val p1x = flatPositions[b1]; val p1y = flatPositions[b1 + 2]; val p1z = -flatPositions[b1 + 1]
      val p2x = flatPositions[b2]; val p2y = flatPositions[b2 + 2]; val p2z = -flatPositions[b2 + 1]

      val abX = p1x - p0x; val abY = p1y - p0y; val abZ = p1z - p0z
      val acX = p2x - p0x; val acY = p2y - p0y; val acZ = p2z - p0z
      val crossX = abY * acZ - abZ * acY
      val crossY = abZ * acX - abX * acZ
      val crossZ = abX * acY - abY * acX
      val areaSquared = crossX * crossX + crossY * crossY + crossZ * crossZ
      if (!areaSquared.isFinite() || areaSquared <= 1.0e-16f) {
        rejectedFaces += 1
      } else {
        indexBuf.put(i0)
        indexBuf.put(i1)
        indexBuf.put(i2)
        validIndexCount += 3
      }
    }
    if (rejectedFaces > 0) {
      onInvalidFacesSkipped?.invoke(rejectedFaces)
    }
    if (validIndexCount == 0) return null
    rawIndexData.position(0)
    rawIndexData.limit(validIndexCount * Int.SIZE_BYTES)
    indexBuf.position(0)
    indexBuf.limit(validIndexCount)

    val bounds = SceneBounds(
      min = ScenePoint(minX.toDouble(), minY.toDouble(), minZ.toDouble()),
      max = ScenePoint(maxX.toDouble(), maxY.toDouble(), maxZ.toDouble()),
    )

    return GeometryData(
      vertexCount = vertexCount,
      indexCount = validIndexCount,
      vertexData = vertexData,
      indexData = indexBuf,
      rawIndexBuffer = rawIndexData,
      bounds = bounds,
    )
  }

  fun objectGeometry(
    objectData: SceneObject,
    clipPlanes: List<ClipPlane>,
    onInvalidFacesSkipped: ((Int) -> Unit)? = null,
  ): GeometryData? {
    if (clipPlanes.isEmpty() && objectData.mesh.flatPositions != null && objectData.mesh.intIndices != null) {
      val direct = objectGeometryDirect(objectData, onInvalidFacesSkipped)
      if (direct != null) return direct
    }
    val meshGeometry = meshGeometryFor(objectData, onInvalidFacesSkipped = onInvalidFacesSkipped)
    val sourcePoints = meshGeometry?.first ?: boxCorners(objectData.bounds).map(::toFilamentPoint)
    if (sourcePoints.isEmpty()) {
      return null
    }
    var fullyInsideClipVolume = clipPlanes.isEmpty()
    if (clipPlanes.isNotEmpty()) {
      fullyInsideClipVolume = true
      for (plane in clipPlanes) {
        var maximumDistance = Double.NEGATIVE_INFINITY
        var minimumDistance = Double.POSITIVE_INFINITY
        for (point in sourcePoints) {
          val distance = plane.distance(point)
          maximumDistance = max(maximumDistance, distance)
          minimumDistance = min(minimumDistance, distance)
        }
        if (maximumDistance < -1.0e-6) return null
        if (minimumDistance < -1.0e-6) fullyInsideClipVolume = false
      }
    }
    val sourceTriangles = meshGeometry?.second ?: run {
      listOf(
        intArrayOf(0, 1, 2), intArrayOf(0, 2, 3),
        intArrayOf(4, 6, 5), intArrayOf(4, 7, 6),
        intArrayOf(0, 4, 5), intArrayOf(0, 5, 1),
        intArrayOf(1, 5, 6), intArrayOf(1, 6, 2),
        intArrayOf(2, 6, 7), intArrayOf(2, 7, 3),
        intArrayOf(3, 7, 4), intArrayOf(3, 4, 0),
      )
    }
    val meshPoints = mutableListOf<ScenePoint>()
    val triangles = mutableListOf<IntArray>()
    if (fullyInsideClipVolume) {
      meshPoints.addAll(sourcePoints)
      triangles.addAll(sourceTriangles)
    } else {
      var nativeClipped = false
      try {
        val inPosBuf = ByteBuffer.allocateDirect(sourcePoints.size * 3 * 4).order(ByteOrder.nativeOrder())
        val inFloatBuf = inPosBuf.asFloatBuffer()
        for (pt in sourcePoints) {
          inFloatBuf.put(pt.x.toFloat())
          inFloatBuf.put(pt.y.toFloat())
          inFloatBuf.put(pt.z.toFloat())
        }
        val inIdxBuf = ByteBuffer.allocateDirect(sourceTriangles.size * 3 * 4).order(ByteOrder.nativeOrder())
        val inIntBuf = inIdxBuf.asIntBuffer()
        for (tri in sourceTriangles) {
          inIntBuf.put(tri[0])
          inIntBuf.put(tri[1])
          inIntBuf.put(tri[2])
        }
        val planesData = DoubleArray(clipPlanes.size * 4)
        for (i in clipPlanes.indices) {
          val p = clipPlanes[i]
          planesData[i * 4] = p.normal.x
          planesData[i * 4 + 1] = p.normal.y
          planesData[i * 4 + 2] = p.normal.z
          planesData[i * 4 + 3] = p.offset
        }
        val maxOutVerts = sourceTriangles.size * 12
        val maxOutIndices = sourceTriangles.size * 18
        val outPosBuf = ByteBuffer.allocateDirect(maxOutVerts * 3 * 4).order(ByteOrder.nativeOrder())
        val outIdxBuf = ByteBuffer.allocateDirect(maxOutIndices * 4).order(ByteOrder.nativeOrder())
        val outCounts = IntArray(2)

        val success = NativeBimCacheBridge.nativeClipTriangles(
          inPositionsBuffer = inPosBuf,
          inVertexCount = sourcePoints.size,
          inIndicesBuffer = inIdxBuf,
          inIndexCount = sourceTriangles.size * 3,
          clipPlanesData = planesData,
          planeCount = clipPlanes.size,
          outPositionsBuffer = outPosBuf,
          maxOutVertices = maxOutVerts,
          outIndicesBuffer = outIdxBuf,
          maxOutIndices = maxOutIndices,
          outCounts = outCounts,
        )
        if (success && outCounts[0] >= 3 && outCounts[1] >= 3) {
          val outVCount = outCounts[0]
          val outICount = outCounts[1]
          val fb = outPosBuf.asFloatBuffer()
          for (v in 0 until outVCount) {
            meshPoints.add(ScenePoint(fb.get().toDouble(), fb.get().toDouble(), fb.get().toDouble()))
          }
          val ib = outIdxBuf.asIntBuffer()
          for (t in 0 until outICount step 3) {
            triangles.add(intArrayOf(ib.get(), ib.get(), ib.get()))
          }
          nativeClipped = true
        }
      } catch (_: Throwable) {
        nativeClipped = false
      }

      if (!nativeClipped) {
        for (triangle in sourceTriangles) {
          if (triangle.any { it !in sourcePoints.indices }) continue
          var polygon = listOf(sourcePoints[triangle[0]], sourcePoints[triangle[1]], sourcePoints[triangle[2]])
          for (plane in clipPlanes) {
            if (polygon.isEmpty()) break
            val clipped = mutableListOf<ScenePoint>()
            for (index in polygon.indices) {
              val first = polygon[index]
              val second = polygon[(index + 1) % polygon.size]
              val firstDistance = plane.distance(first)
              val secondDistance = plane.distance(second)
              val firstInside = firstDistance >= -1.0e-6
              val secondInside = secondDistance >= -1.0e-6
              if (firstInside != secondInside) {
                val denominator = firstDistance - secondDistance
                val ratio = if (kotlin.math.abs(denominator) <= 1.0e-12) 0.0 else firstDistance / denominator
                clipped.add(ScenePoint(
                  first.x + (second.x - first.x) * ratio,
                  first.y + (second.y - first.y) * ratio,
                  first.z + (second.z - first.z) * ratio,
                ))
              }
              if (secondInside) clipped.add(second)
            }
            polygon = clipped
          }
          if (polygon.size >= 3) {
            val base = meshPoints.size
            meshPoints.addAll(polygon)
            for (index in 1 until polygon.size - 1) {
              triangles.add(intArrayOf(base, base + index, base + index + 1))
            }
          }
        }
      }
    }
    if (meshPoints.isEmpty() || triangles.isEmpty()) return null
    val vertexData = ByteBuffer.allocateDirect(meshPoints.size * 12).order(ByteOrder.nativeOrder())
    for (point in meshPoints) {
      vertexData.putFloat(point.x.toFloat())
      vertexData.putFloat(point.y.toFloat())
      vertexData.putFloat(point.z.toFloat())
    }
    vertexData.flip()
    val rawIndexData = ByteBuffer
      .allocateDirect(triangles.size * 3 * Int.SIZE_BYTES)
      .order(ByteOrder.nativeOrder())
    val indexData = rawIndexData.asIntBuffer()
    for (triangle in triangles) {
      indexData.put(triangle[0])
      indexData.put(triangle[1])
      indexData.put(triangle[2])
    }
    indexData.flip()
    return GeometryData(
      vertexCount = meshPoints.size,
      indexCount = triangles.size * 3,
      vertexData = vertexData,
      indexData = indexData,
      rawIndexBuffer = rawIndexData,
      bounds = boundsForPoints(meshPoints),
      points = meshPoints,
      triangles = triangles,
    )
  }

  internal data class SectionCutCapResult(
    val capGeometry: GeometryData?,
    val cutEdgeGeometry: GeometryData?,
  )

  fun extractSectionCutCapGeometry(
    sourcePoints: List<ScenePoint>,
    sourceTriangles: List<IntArray>,
    clipPlanes: List<ClipPlane>,
  ): SectionCutCapResult {
    if (clipPlanes.isEmpty() || sourcePoints.isEmpty() || sourceTriangles.isEmpty()) {
      return SectionCutCapResult(null, null)
    }

    val capPoints = mutableListOf<ScenePoint>()
    val capTriangles = mutableListOf<IntArray>()
    val edgePoints = mutableListOf<ScenePoint>()
    val edgeList = mutableListOf<NativeVisualEdge>()

    fun snapKey(p: ScenePoint): String =
      "${round(p.x * 500.0).toLong()}:${round(p.y * 500.0).toLong()}:${round(p.z * 500.0).toLong()}"

    fun clipSegmentAgainstOtherPlanes(
      start: ScenePoint,
      end: ScenePoint,
      currentPlane: ClipPlane,
    ): Pair<ScenePoint, ScenePoint>? {
      var a = start
      var b = end
      for (other in clipPlanes) {
        if (other === currentPlane) continue
        val da = other.distance(a)
        val db = other.distance(b)
        val inA = da >= -1e-3
        val inB = db >= -1e-3
        if (!inA && !inB) return null
        if (inA != inB) {
          val denom = da - db
          val t = if (abs(denom) <= 1e-12) 0.0 else (da / denom).coerceIn(0.0, 1.0)
          val hit = ScenePoint(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t, a.z + (b.z - a.z) * t)
          if (inA) b = hit else a = hit
        }
      }
      val dx = b.x - a.x
      val dy = b.y - a.y
      val dz = b.z - a.z
      if (dx * dx + dy * dy + dz * dz < 1e-7) return null
      return a to b
    }

    for (plane in clipPlanes) {
      val nLen = sqrt(plane.normal.x * plane.normal.x + plane.normal.y * plane.normal.y + plane.normal.z * plane.normal.z).coerceAtLeast(1e-6)
      val nx = plane.normal.x / nLen
      val ny = plane.normal.y / nLen
      val nz = plane.normal.z / nLen

      val segments = mutableListOf<Pair<ScenePoint, ScenePoint>>()
      for (tri in sourceTriangles) {
        if (tri.size != 3 || tri.any { it !in sourcePoints.indices }) continue
        val p0 = sourcePoints[tri[0]]
        val p1 = sourcePoints[tri[1]]
        val p2 = sourcePoints[tri[2]]
        val d0 = plane.distance(p0)
        val d1 = plane.distance(p1)
        val d2 = plane.distance(p2)

        val eps = 1e-5
        val s0 = if (abs(d0) <= eps) 0 else if (d0 > 0) 1 else -1
        val s1 = if (abs(d1) <= eps) 0 else if (d1 > 0) 1 else -1
        val s2 = if (abs(d2) <= eps) 0 else if (d2 > 0) 1 else -1
        if ((s0 >= 0 && s1 >= 0 && s2 >= 0) || (s0 <= 0 && s1 <= 0 && s2 <= 0)) continue

        val hits = mutableListOf<ScenePoint>()
        fun intersectEdge(a: ScenePoint, da: Double, b: ScenePoint, db: Double) {
          if ((da > eps && db < -eps) || (da < -eps && db > eps)) {
            val t = da / (da - db)
            hits.add(ScenePoint(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t, a.z + (b.z - a.z) * t))
          } else if (abs(da) <= eps) {
            hits.add(a)
          }
        }
        intersectEdge(p0, d0, p1, d1)
        intersectEdge(p1, d1, p2, d2)
        intersectEdge(p2, d2, p0, d0)

        if (hits.size >= 2) {
          val a = hits[0]
          val b = hits.lastOrNull {
            val dx = it.x - a.x; val dy = it.y - a.y; val dz = it.z - a.z
            dx * dx + dy * dy + dz * dz > 1e-8
          }
          if (b != null) {
            clipSegmentAgainstOtherPlanes(a, b, plane)?.let { clipped ->
              segments.add(clipped)
            }
          }
        }
      }

      if (segments.isEmpty()) continue

      // Always emit bold cut-boundary edges for all clipped cut segments
      for ((sa, sb) in segments) {
        val eBase = edgePoints.size
        edgePoints.add(ScenePoint(sa.x - nx * 0.004, sa.y - ny * 0.004, sa.z - nz * 0.004))
        edgePoints.add(ScenePoint(sb.x - nx * 0.004, sb.y - ny * 0.004, sb.z - nz * 0.004))
        edgeList.add(
          NativeVisualEdge(
            first = eBase,
            second = eBase + 1,
            triangleIndices = IntArray(0),
            sharp = true,
          ),
        )
      }

      // Chain segments into closed loops
      val adj = linkedMapOf<String, MutableList<Pair<Int, ScenePoint>>>()
      val segStarts = Array(segments.size) { snapKey(segments[it].first) }
      val segEnds = Array(segments.size) { snapKey(segments[it].second) }
      for (i in segments.indices) {
        adj.getOrPut(segStarts[i]) { mutableListOf() }.add(i to segments[i].second)
        adj.getOrPut(segEnds[i]) { mutableListOf() }.add(i to segments[i].first)
      }

      val used = BooleanArray(segments.size)
      val loops = mutableListOf<List<ScenePoint>>()
      val closeDistSq = 0.015 * 0.015
      for (startIdx in segments.indices) {
        if (used[startIdx]) continue
        used[startIdx] = true
        val loop = mutableListOf(segments[startIdx].first, segments[startIdx].second)
        var currKey = segEnds[startIdx]
        val startKey = segStarts[startIdx]
        var guard = 0
        var closed = currKey == startKey
        while (!closed && guard++ < segments.size + 4) {
          val neighbors = adj[currKey] ?: break
          val nextEdge = neighbors.firstOrNull { !used[it.first] } ?: break
          used[nextEdge.first] = true
          val nextPt = nextEdge.second
          val nextKey = snapKey(nextPt)
          val dx = nextPt.x - loop[0].x
          val dy = nextPt.y - loop[0].y
          val dz = nextPt.z - loop[0].z
          if (nextKey == startKey || (loop.size >= 3 && (dx * dx + dy * dy + dz * dz) <= closeDistSq)) {
            closed = true
            break
          }
          loop.add(nextPt)
          currKey = nextKey
        }
        if (loop.size >= 3) {
          val last = loop.last()
          val dx = last.x - loop[0].x
          val dy = last.y - loop[0].y
          val dz = last.z - loop[0].z
          if (closed || (dx * dx + dy * dy + dz * dz) <= closeDistSq) {
            loops.add(loop)
          }
        }
      }

      if (loops.isEmpty()) continue

      // Build 2D basis (u, v) on plane
      val rx = if (abs(ny) < 0.9) 0.0 else 1.0
      val ry = if (abs(ny) < 0.9) 1.0 else 0.0
      val rz = 0.0
      val uxRaw = ry * nz - rz * ny
      val uyRaw = rz * nx - rx * nz
      val uzRaw = rx * ny - ry * nx
      val uLen = sqrt(uxRaw * uxRaw + uyRaw * uyRaw + uzRaw * uzRaw).coerceAtLeast(1e-6)
      val ux = uxRaw / uLen; val uy = uyRaw / uLen; val uz = uzRaw / uLen
      val vx = ny * uz - nz * uy
      val vy = nz * ux - nx * uz
      val vz = nx * uy - ny * ux
      val origin = loops[0][0]

      for (loop in loops) {
        // Project to 2D (u, v) and triangulate via ear clipping
        val pts2d = loop.map { p ->
          val dx = p.x - origin.x; val dy = p.y - origin.y; val dz = p.z - origin.z
          (dx * ux + dy * uy + dz * uz) to (dx * vx + dy * vy + dz * vz)
        }
        var signedArea = 0.0
        for (i in pts2d.indices) {
          val j = (i + 1) % pts2d.size
          signedArea += pts2d[i].first * pts2d[j].second - pts2d[j].first * pts2d[i].second
        }
        if (abs(signedArea) < 1e-4) continue

        val orderedLoop = if (signedArea > 0) loop else loop.reversed()
        val ordered2d = if (signedArea > 0) pts2d else pts2d.reversed()

        val cBase = capPoints.size
        capPoints.addAll(
          orderedLoop.map { p ->
            ScenePoint(p.x - nx * 0.003, p.y - ny * 0.003, p.z - nz * 0.003)
          },
        )

        val remaining = ordered2d.indices.toMutableList()
        var earGuard = 0
        val maxIter = remaining.size * remaining.size + 8
        while (remaining.size >= 3 && earGuard++ < maxIter) {
          var clippedEar = false
          val count = remaining.size
          for (i in 0 until count) {
            val iPrev = remaining[(i + count - 1) % count]
            val iCurr = remaining[i]
            val iNext = remaining[(i + 1) % count]
            val ax = ordered2d[iPrev].first; val ay = ordered2d[iPrev].second
            val bx = ordered2d[iCurr].first; val by = ordered2d[iCurr].second
            val cx = ordered2d[iNext].first; val cy = ordered2d[iNext].second
            val cross = (bx - ax) * (cy - ay) - (by - ay) * (cx - ax)
            if (cross <= 1e-7) continue

            var containsPoint = false
            for (k in remaining) {
              if (k == iPrev || k == iCurr || k == iNext) continue
              val px = ordered2d[k].first; val py = ordered2d[k].second
              val c1 = (bx - ax) * (py - ay) - (by - ay) * (px - ax)
              val c2 = (cx - bx) * (py - by) - (cy - by) * (px - bx)
              val c3 = (ax - cx) * (py - cy) - (ay - cy) * (px - cx)
              if (c1 >= -1e-7 && c2 >= -1e-7 && c3 >= -1e-7) {
                containsPoint = true
                break
              }
            }
            if (!containsPoint) {
              capTriangles.add(intArrayOf(cBase + iPrev, cBase + iCurr, cBase + iNext))
              remaining.removeAt(i)
              clippedEar = true
              break
            }
          }
          if (!clippedEar) break
        }
      }
    }

    val capGeo = if (capPoints.isNotEmpty() && capTriangles.isNotEmpty()) {
      val vBuf = ByteBuffer.allocateDirect(capPoints.size * 12).order(ByteOrder.nativeOrder())
      for (p in capPoints) {
        vBuf.putFloat(p.x.toFloat()); vBuf.putFloat(p.y.toFloat()); vBuf.putFloat(p.z.toFloat())
      }
      vBuf.flip()
      val rawIBuf = ByteBuffer.allocateDirect(capTriangles.size * 3 * Int.SIZE_BYTES).order(ByteOrder.nativeOrder())
      val iBuf = rawIBuf.asIntBuffer()
      for (t in capTriangles) {
        iBuf.put(t[0]); iBuf.put(t[1]); iBuf.put(t[2])
      }
      iBuf.flip()
      GeometryData(
        vertexCount = capPoints.size,
        indexCount = capTriangles.size * 3,
        vertexData = vBuf,
        indexData = iBuf,
        rawIndexBuffer = rawIBuf,
        bounds = boundsForPoints(capPoints),
        points = capPoints,
        triangles = capTriangles,
      )
    } else null

    val cutEdgeGeo = if (edgePoints.isNotEmpty() && edgeList.isNotEmpty()) {
      RenderSceneEdgeGeometry.build(
        "section",
        edgePoints,
        edgeList,
        emptyList(),
        wallEdgePass = false,
        wallJunctionEdges = false,
        radiusScale = 1.0,
        edgeKind = "sectionCut",
      )
    } else null

    return SectionCutCapResult(capGeo, cutEdgeGeo)
  }

  internal data class ClippedChunkResult(
    val empty: Boolean = false,
    val vertexData: ByteBuffer? = null,
    val indexBuffer: IntBuffer? = null,
    val vertexCount: Int = 0,
    val indexCount: Int = 0,
    val capResult: SectionCutCapResult? = null,
  )

  fun clipNativeCacheChunk(
    filamentPositions: ByteBuffer,
    indices: IntBuffer,
    bounds: SceneBounds,
    clipPlanes: List<ClipPlane>,
    generateCap: Boolean,
  ): ClippedChunkResult? {
    if (clipPlanes.isEmpty()) return null
    val corners = boxCorners(bounds)
    var anyStraddles = false
    for (plane in clipPlanes) {
      var anyIn = false
      var anyOut = false
      for (c in corners) {
        if (plane.distance(c) >= -1e-4) anyIn = true else anyOut = true
      }
      if (!anyIn) return ClippedChunkResult(empty = true)
      if (anyOut) anyStraddles = true
    }
    if (!anyStraddles) return null

    val vCount = filamentPositions.capacity() / 12
    val iCount = indices.capacity()
    if (vCount <= 0 || iCount < 3) return ClippedChunkResult(empty = true)

    val posFloats = FloatArray(vCount * 3)
    filamentPositions.duplicate().order(ByteOrder.nativeOrder()).apply { rewind() }.asFloatBuffer().get(posFloats)
    val points = List(vCount) { idx ->
      val o = idx * 3
      ScenePoint(posFloats[o].toDouble(), posFloats[o + 1].toDouble(), posFloats[o + 2].toDouble())
    }

    val idxInts = IntArray(iCount)
    indices.duplicate().apply { rewind() }.get(idxInts)
    val sourceTriangles = ArrayList<IntArray>(iCount / 3)
    for (i in 0 until iCount - 2 step 3) {
      sourceTriangles.add(intArrayOf(idxInts[i], idxInts[i + 1], idxInts[i + 2]))
    }

    val capResult = if (generateCap) {
      extractSectionCutCapGeometry(points, sourceTriangles, clipPlanes)
    } else null

    val outPoints = mutableListOf<ScenePoint>()
    val outTris = mutableListOf<IntArray>()
    for (tri in sourceTriangles) {
      if (tri.any { it !in points.indices }) continue
      var poly = listOf(points[tri[0]], points[tri[1]], points[tri[2]])
      for (plane in clipPlanes) {
        if (poly.isEmpty()) break
        val clipped = mutableListOf<ScenePoint>()
        for (idx in poly.indices) {
          val a = poly[idx]
          val b = poly[(idx + 1) % poly.size]
          val da = plane.distance(a)
          val db = plane.distance(b)
          val inA = da >= -1e-6
          val inB = db >= -1e-6
          if (inA != inB) {
            val denom = da - db
            val t = if (abs(denom) <= 1e-12) 0.0 else da / denom
            clipped.add(ScenePoint(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t, a.z + (b.z - a.z) * t))
          }
          if (inB) clipped.add(b)
        }
        poly = clipped
      }
      if (poly.size >= 3) {
        val base = outPoints.size
        outPoints.addAll(poly)
        for (k in 1 until poly.size - 1) {
          outTris.add(intArrayOf(base, base + k, base + k + 1))
        }
      }
    }

    if (outPoints.isEmpty() || outTris.isEmpty()) {
      return ClippedChunkResult(empty = true, capResult = capResult)
    }

    val outPosBuf = ByteBuffer.allocateDirect(outPoints.size * 12).order(ByteOrder.nativeOrder())
    for (p in outPoints) {
      outPosBuf.putFloat(p.x.toFloat()); outPosBuf.putFloat(p.y.toFloat()); outPosBuf.putFloat(p.z.toFloat())
    }
    outPosBuf.flip()

    val outRawIdxBuf = ByteBuffer.allocateDirect(outTris.size * 3 * Int.SIZE_BYTES).order(ByteOrder.nativeOrder())
    val outIdxBuf = outRawIdxBuf.asIntBuffer()
    for (t in outTris) {
      outIdxBuf.put(t[0]); outIdxBuf.put(t[1]); outIdxBuf.put(t[2])
    }
    outIdxBuf.flip()

    val vertexData = ByteBuffer.allocateDirect(outPoints.size * 28).order(ByteOrder.nativeOrder())
    val ok = try {
      NativeBimCacheBridge.nativeComputeVertexDataWithTangents(
        outPosBuf,
        outPoints.size,
        outRawIdxBuf,
        outTris.size * 3,
        vertexData,
      )
    } catch (_: Throwable) {
      false
    }
    if (!ok) {
      return ClippedChunkResult(empty = true, capResult = capResult)
    }
    vertexData.position(0)
    vertexData.limit(outPoints.size * 28)

    return ClippedChunkResult(
      empty = false,
      vertexData = vertexData,
      indexBuffer = outIdxBuf,
      vertexCount = outPoints.size,
      indexCount = outTris.size * 3,
      capResult = capResult,
    )
  }
}


