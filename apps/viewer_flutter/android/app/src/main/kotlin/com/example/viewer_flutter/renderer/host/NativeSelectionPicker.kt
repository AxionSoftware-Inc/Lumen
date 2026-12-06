package com.example.viewer_flutter

import android.graphics.PointF
import android.opengl.Matrix
import com.google.android.filament.Camera
import kotlin.math.max

/**
 * Screen-space and 3D raycast picking algorithms for native viewport selection.
 */
internal object NativeSelectionPicker {

  fun selectionTierForKind(kind: String, metadata: Map<String, String>): Int {
    val norm = kind.trim().lowercase()
    if (norm == "door" || norm == "window" || norm == "opening") return 0
    if (norm in setOf("proxy", "column", "furniture", "fixture", "casework", "equipment", "generic", "stair") ||
      !metadata["family_asset_id"].isNullOrBlank() ||
      !metadata["property.family_asset_id"].isNullOrBlank() ||
      !metadata["family_plan_svg"].isNullOrBlank()
    ) return 1
    if (norm == "wall") return 2
    if (norm in setOf("floor", "ceiling", "roof")) return 3
    if (norm == "room") return 4
    return 5
  }

  fun pickElementAt(
    x: Float,
    y: Float,
    visibleKinds: Set<String>,
    allObjects: List<NativeVisualObject>,
    topDown: Boolean,
    activeLevelId: Long?,
    topDownZoom: Double,
    center: ScenePoint,
    width: Int,
    height: Int,
    displayDensity: Float,
    project: (ScenePoint) -> PointF?,
  ): Long? {
    var bestId: Long? = null
    var bestTier = Int.MAX_VALUE
    var bestScore = Double.POSITIVE_INFINITY
    val point = PointF(x, y)
    val tolerance = displayDensity * 16f
    val aspect = width.toDouble() / max(height, 1).toDouble()
    val halfHeight = max(topDownZoom, 0.001)
    val halfWidth = halfHeight * aspect
    val pixelsPerMeter = (height.toDouble() / (2.0 * halfHeight)).toFloat()
    for (objectData in allObjects) {
      val id = objectData.elementId ?: continue
      if (!objectData.selectable ||
        objectData.metadata["is_context_underlay"]?.equals("true", ignoreCase = true) == true ||
        (visibleKinds.isNotEmpty() && !visibleKinds.contains(objectData.kind))) continue
      if (topDown && activeLevelId != null) {
        val objLevel = objectData.metadata["level_id"]?.toLongOrNull()
        if (objLevel != null && objLevel != activeLevelId) continue
      }
      val tier = selectionTierForKind(objectData.kind, objectData.metadata)
      val isFamily = tier <= 1
      if (topDown && isFamily) {
        val centerObj = ScenePoint(
          (objectData.bounds.min.x + objectData.bounds.max.x) * 0.5,
          0.0,
          (objectData.bounds.min.z + objectData.bounds.max.z) * 0.5,
        )
        val screenX = (((centerObj.x - center.x) / halfWidth * 0.5 + 0.5) * width).toFloat()
        val screenY = (((centerObj.z - center.z) / halfHeight * 0.5 + 0.5) * height).toFloat()
        val widthM = objectData.metadata["width_meters"]?.toDoubleOrNull()
          ?.takeIf { it.isFinite() && it > 1.0e-6 }
          ?: (objectData.bounds.max.x - objectData.bounds.min.x).coerceAtLeast(0.4)
        val depthM = objectData.metadata["depth_meters"]?.toDoubleOrNull()
          ?.takeIf { it.isFinite() && it > 1.0e-6 }
          ?: (objectData.bounds.max.z - objectData.bounds.min.z).coerceAtLeast(0.4)
        val boxHalfW = (widthM * 0.5 * pixelsPerMeter).toFloat() + tolerance
        val boxHalfD = (depthM * 0.5 * pixelsPerMeter).toFloat() + tolerance
        if (point.x in (screenX - boxHalfW)..(screenX + boxHalfW) &&
            point.y in (screenY - boxHalfD)..(screenY + boxHalfD)) {
          val area = (boxHalfW * 2f) * (boxHalfD * 2f)
          val score = area.toDouble() * 0.00001
          if (tier < bestTier || (tier == bestTier && score < bestScore)) {
            bestTier = tier
            bestScore = score
            bestId = id
          }
        }
        continue
      }
      if (!projectedBoundsContains(objectData.bounds, x, y, tolerance, project)) continue
      val projected = objectData.points.map(project)
      val validPoints = projected.filterNotNull()
      if (validPoints.isEmpty()) {
        if (topDown && isFamily) {
          val area = ((objectData.bounds.max.x - objectData.bounds.min.x) *
            (objectData.bounds.max.z - objectData.bounds.min.z)).coerceAtLeast(0.01)
          val score = area * 0.00001
          if (tier < bestTier || (tier == bestTier && score < bestScore)) {
            bestTier = tier
            bestScore = score
            bestId = id
          }
        }
        continue
      }
      val left = validPoints.minOf { it.x } - tolerance
      val top = validPoints.minOf { it.y } - tolerance
      val right = validPoints.maxOf { it.x } + tolerance
      val bottom = validPoints.maxOf { it.y } + tolerance
      if (point.x !in left..right || point.y !in top..bottom) continue
      var triangleHit = false
      if (topDown && isFamily) {
        triangleHit = true
      } else {
        for (triangle in objectData.triangles) {
          val a = projected.getOrNull(triangle[0]) ?: continue
          val b = projected.getOrNull(triangle[1]) ?: continue
          val c = projected.getOrNull(triangle[2]) ?: continue
          if (pointInTriangle(point, a, b, c)) {
            triangleHit = true
            break
          }
        }
      }
      if (!triangleHit) continue
      val area = (right - left) * (bottom - top)
      val score = if (isFamily) area.toDouble() * 0.00001 else area.toDouble() * 0.001
      if (tier < bestTier || (tier == bestTier && score < bestScore)) {
        bestTier = tier
        bestScore = score
        bestId = id
      }
    }
    return bestId
  }

  fun projectedBoundsContains(
    bounds: SceneBounds,
    x: Float,
    y: Float,
    tolerance: Float,
    project: (ScenePoint) -> PointF?,
  ): Boolean {
    var minX = Float.POSITIVE_INFINITY
    var minY = Float.POSITIVE_INFINITY
    var maxX = Float.NEGATIVE_INFINITY
    var maxY = Float.NEGATIVE_INFINITY
    var anyPoint = false
    val xs = doubleArrayOf(bounds.min.x, bounds.max.x)
    val ys = doubleArrayOf(bounds.min.y, bounds.max.y)
    val zs = doubleArrayOf(bounds.min.z, bounds.max.z)
    for (px in xs) {
      for (py in ys) {
        for (pz in zs) {
          val filamentPoint = ScenePoint(px, py, pz)
          val projected = project(filamentPoint) ?: continue
          anyPoint = true
          if (projected.x < minX) minX = projected.x
          if (projected.y < minY) minY = projected.y
          if (projected.x > maxX) maxX = projected.x
          if (projected.y > maxY) maxY = projected.y
        }
      }
    }
    if (!anyPoint) return false
    return x >= minX - tolerance &&
      x <= maxX + tolerance &&
      y >= minY - tolerance &&
      y <= maxY + tolerance
  }

  fun pickByCameraRay(
    camera: Camera?,
    x: Float,
    y: Float,
    visibleKinds: Set<String>,
    allObjects: List<NativeVisualObject>,
    topDown: Boolean,
    activeLevelId: Long?,
    width: Int,
    height: Int,
  ): Long? {
    if (camera == null || width <= 1 || height <= 1) return null
    val projection = camera.getProjectionMatrix(DoubleArray(16)).map { it.toFloat() }.toFloatArray()
    val view = camera.getViewMatrix(DoubleArray(16)).map { it.toFloat() }.toFloatArray()
    val viewProjection = FloatArray(16)
    val inverse = FloatArray(16)
    Matrix.multiplyMM(viewProjection, 0, projection, 0, view, 0)
    if (!Matrix.invertM(inverse, 0, viewProjection, 0)) return null
    val clipX = x / width.toFloat() * 2f - 1f
    val clipY = 1f - y / height.toFloat() * 2f
    fun unproject(clipZ: Float): ScenePoint? {
      val point = FloatArray(4)
      Matrix.multiplyMV(point, 0, inverse, 0, floatArrayOf(clipX, clipY, clipZ, 1f), 0)
      if (kotlin.math.abs(point[3]) < 1e-7f) return null
      return ScenePoint(
        (point[0] / point[3]).toDouble(),
        (point[1] / point[3]).toDouble(),
        (point[2] / point[3]).toDouble(),
      )
    }
    val near = unproject(0f) ?: return null
    val far = unproject(1f) ?: return null
    val direction = normalize(ScenePoint(far.x - near.x, far.y - near.y, far.z - near.z))
    var nearestDistance = Double.POSITIVE_INFINITY
    var nearestId: Long? = null
    var nearestOpeningDistance = Double.POSITIVE_INFINITY
    var nearestOpeningId: Long? = null
    for (objectData in allObjects) {
      val id = objectData.elementId ?: continue
      if (!objectData.selectable ||
        objectData.metadata["is_context_underlay"]?.equals("true", ignoreCase = true) == true ||
        (visibleKinds.isNotEmpty() && !visibleKinds.contains(objectData.kind))) continue
      if (topDown && activeLevelId != null) {
        val objLevel = objectData.metadata["level_id"]?.toLongOrNull()
        if (objLevel != null && objLevel != activeLevelId) continue
      }
      val isOpening = objectData.kind == "door" || objectData.kind == "window"
      val maxDistance = if (isOpening) {
        nearestOpeningDistance
      } else {
        max(nearestDistance + 0.35, nearestOpeningDistance)
      }
      if (!rayIntersectsBounds(near, direction, objectData.bounds, maxDistance)) continue
      for (triangle in objectData.triangles) {
        val first = objectData.points.getOrNull(triangle[0]) ?: continue
        val second = objectData.points.getOrNull(triangle[1]) ?: continue
        val third = objectData.points.getOrNull(triangle[2]) ?: continue
        val distance = rayTriangleDistance(near, direction, first, second, third) ?: continue
        if (isOpening) {
          if (distance < nearestOpeningDistance) {
            nearestOpeningDistance = distance
            nearestOpeningId = id
          }
        } else if (distance < nearestDistance) {
          nearestDistance = distance
          nearestId = id
        }
      }
    }
    return preferredOpeningHit(
      nearestId,
      nearestDistance,
      nearestOpeningId,
      nearestOpeningDistance,
    )
  }

  fun liveCameraRay(
    x: Float,
    y: Float,
    width: Int,
    height: Int,
    center: ScenePoint,
    distance: Double,
    pitchRadians: Double,
    yawRadians: Double,
    perspective: Boolean,
    topDown: Boolean,
    topDownZoom: Double,
  ): NativeCameraRay? {
    if (width <= 1 || height <= 1) return null
    val cosPitch = kotlin.math.cos(pitchRadians)
    val eye = ScenePoint(
      center.x + distance * cosPitch * kotlin.math.cos(yawRadians),
      center.y + distance * kotlin.math.sin(pitchRadians),
      center.z + distance * cosPitch * kotlin.math.sin(yawRadians),
    )
    val forward = normalize(ScenePoint(center.x - eye.x, center.y - eye.y, center.z - eye.z))
    val worldUp = ScenePoint(0.0, 1.0, 0.0)
    val right = normalize(cross(forward, worldUp))
    val up = normalize(cross(right, forward))
    val normalizedX = (x / width.toFloat()).toDouble() * 2.0 - 1.0
    val normalizedY = 1.0 - (y / height.toFloat()).toDouble() * 2.0
    val aspect = width.toDouble() / height.toDouble()

    val origin: ScenePoint
    val direction: ScenePoint
    if (perspective) {
      val tangent = kotlin.math.tan(Math.toRadians(45.0) * 0.5)
      origin = eye
      direction = normalize(ScenePoint(
        forward.x + right.x * normalizedX * tangent * aspect + up.x * normalizedY * tangent,
        forward.y + right.y * normalizedX * tangent * aspect + up.y * normalizedY * tangent,
        forward.z + right.z * normalizedX * tangent * aspect + up.z * normalizedY * tangent,
      ))
    } else {
      val halfHeight = if (topDown) topDownZoom else kotlin.math.max(distance * 0.6, 2.0)
      val halfWidth = halfHeight * aspect
      origin = ScenePoint(
        eye.x + right.x * normalizedX * halfWidth + up.x * normalizedY * halfHeight,
        eye.y + right.y * normalizedX * halfWidth + up.y * normalizedY * halfHeight,
        eye.z + right.z * normalizedX * halfWidth + up.z * normalizedY * halfHeight,
      )
      direction = forward
    }
    return NativeCameraRay(origin, direction)
  }

  fun pickByLiveCameraRay(
    x: Float,
    y: Float,
    visibleKinds: Set<String>,
    allObjects: List<NativeVisualObject>,
    topDown: Boolean,
    activeLevelId: Long?,
    width: Int,
    height: Int,
    center: ScenePoint,
    distance: Double,
    pitchRadians: Double,
    yawRadians: Double,
    perspective: Boolean,
    topDownZoom: Double,
  ): Long? {
    val ray = liveCameraRay(
      x = x,
      y = y,
      width = width,
      height = height,
      center = center,
      distance = distance,
      pitchRadians = pitchRadians,
      yawRadians = yawRadians,
      perspective = perspective,
      topDown = topDown,
      topDownZoom = topDownZoom,
    ) ?: return null
    return nearestTriangleHit(
      origin = ray.origin,
      direction = ray.direction,
      visibleKinds = visibleKinds,
      allObjects = allObjects,
      topDown = topDown,
      activeLevelId = activeLevelId,
    )
  }

  fun nearestTriangleHit(
    origin: ScenePoint,
    direction: ScenePoint,
    visibleKinds: Set<String>,
    allObjects: List<NativeVisualObject>,
    topDown: Boolean,
    activeLevelId: Long?,
  ): Long? {
    var nearestDistance = Double.POSITIVE_INFINITY
    var nearestId: Long? = null
    var nearestOpeningDistance = Double.POSITIVE_INFINITY
    var nearestOpeningId: Long? = null
    for (objectData in allObjects) {
      val id = objectData.elementId ?: continue
      if (!objectData.selectable ||
        objectData.metadata["is_context_underlay"]?.equals("true", ignoreCase = true) == true ||
        (visibleKinds.isNotEmpty() && !visibleKinds.contains(objectData.kind))) continue
      if (topDown && activeLevelId != null) {
        val objLevel = objectData.metadata["level_id"]?.toLongOrNull()
        if (objLevel != null && objLevel != activeLevelId) continue
      }
      val isOpening = objectData.kind == "door" || objectData.kind == "window"
      val maxDistance = if (isOpening) {
        nearestOpeningDistance
      } else {
        max(nearestDistance + 0.35, nearestOpeningDistance)
      }
      if (!rayIntersectsBounds(origin, direction, objectData.bounds, maxDistance)) continue
      for (triangle in objectData.triangles) {
        val first = objectData.points.getOrNull(triangle[0]) ?: continue
        val second = objectData.points.getOrNull(triangle[1]) ?: continue
        val third = objectData.points.getOrNull(triangle[2]) ?: continue
        val hitDistance = rayTriangleDistance(origin, direction, first, second, third) ?: continue
        if (isOpening) {
          if (hitDistance < nearestOpeningDistance) {
            nearestOpeningDistance = hitDistance
            nearestOpeningId = id
          }
        } else if (hitDistance < nearestDistance) {
          nearestDistance = hitDistance
          nearestId = id
        }
      }
    }
    return preferredOpeningHit(
      nearestId,
      nearestDistance,
      nearestOpeningId,
      nearestOpeningDistance,
    )
  }

  fun rayIntersectsBounds(
    origin: ScenePoint,
    direction: ScenePoint,
    bounds: SceneBounds,
    maxDistance: Double,
  ): Boolean {
    var tMin = 0.0
    var tMax = maxDistance
    val pad = 0.02
    fun checkAxis(orig: Double, dir: Double, bMin: Double, bMax: Double): Boolean {
      val minVal = bMin - pad
      val maxVal = bMax + pad
      if (kotlin.math.abs(dir) < 1e-9) {
        return orig in minVal..maxVal
      }
      val inv = 1.0 / dir
      var t0 = (minVal - orig) * inv
      var t1 = (maxVal - orig) * inv
      if (t0 > t1) {
        val tmp = t0
        t0 = t1
        t1 = tmp
      }
      if (t0 > tMin) tMin = t0
      if (t1 < tMax) tMax = t1
      return tMin <= tMax
    }
    return checkAxis(origin.x, direction.x, bounds.min.x, bounds.max.x) &&
      checkAxis(origin.y, direction.y, bounds.min.y, bounds.max.y) &&
      checkAxis(origin.z, direction.z, bounds.min.z, bounds.max.z)
  }

  fun preferredOpeningHit(
    nearestId: Long?,
    nearestDistance: Double,
    openingId: Long?,
    openingDistance: Double,
  ): Long? {
    if (openingId != null && openingDistance <= nearestDistance + 0.35) {
      return openingId
    }
    return nearestId
  }

  fun rayTriangleDistance(
    origin: ScenePoint,
    direction: ScenePoint,
    first: ScenePoint,
    second: ScenePoint,
    third: ScenePoint,
  ): Double? {
    val edgeOneX = second.x - first.x
    val edgeOneY = second.y - first.y
    val edgeOneZ = second.z - first.z
    val edgeTwoX = third.x - first.x
    val edgeTwoY = third.y - first.y
    val edgeTwoZ = third.z - first.z
    val pX = direction.y * edgeTwoZ - direction.z * edgeTwoY
    val pY = direction.z * edgeTwoX - direction.x * edgeTwoZ
    val pZ = direction.x * edgeTwoY - direction.y * edgeTwoX
    val determinant = edgeOneX * pX + edgeOneY * pY + edgeOneZ * pZ
    if (kotlin.math.abs(determinant) < 1e-9) return null
    val inverse = 1.0 / determinant
    val tX = origin.x - first.x
    val tY = origin.y - first.y
    val tZ = origin.z - first.z
    val u = (tX * pX + tY * pY + tZ * pZ) * inverse
    if (u < -1e-7 || u > 1.0000001) return null
    val qX = tY * edgeOneZ - tZ * edgeOneY
    val qY = tZ * edgeOneX - tX * edgeOneZ
    val qZ = tX * edgeOneY - tY * edgeOneX
    val v = (direction.x * qX + direction.y * qY + direction.z * qZ) * inverse
    if (v < -1e-7 || u + v > 1.0000001) return null
    val distance = (edgeTwoX * qX + edgeTwoY * qY + edgeTwoZ * qZ) * inverse
    return distance.takeIf { it > 1e-6 }
  }

  fun pointInTriangle(point: PointF, a: PointF, b: PointF, c: PointF): Boolean {
    fun sign(first: PointF, second: PointF, third: PointF): Float =
      (first.x - third.x) * (second.y - third.y) - (second.x - third.x) * (first.y - third.y)
    val first = sign(point, a, b)
    val second = sign(point, b, c)
    val third = sign(point, c, a)
    return !((first < 0f || second < 0f || third < 0f) &&
      (first > 0f || second > 0f || third > 0f))
  }

  private fun dot(first: ScenePoint, second: ScenePoint): Double =
    first.x * second.x + first.y * second.y + first.z * second.z

  private fun cross(first: ScenePoint, second: ScenePoint): ScenePoint = ScenePoint(
    first.y * second.z - first.z * second.y,
    first.z * second.x - first.x * second.z,
    first.x * second.y - first.y * second.x,
  )

  private fun normalize(value: ScenePoint): ScenePoint {
    val length = kotlin.math.sqrt(dot(value, value))
    return if (length <= 1e-9) ScenePoint(0.0, 0.0, 0.0) else ScenePoint(value.x / length, value.y / length, value.z / length)
  }
}
