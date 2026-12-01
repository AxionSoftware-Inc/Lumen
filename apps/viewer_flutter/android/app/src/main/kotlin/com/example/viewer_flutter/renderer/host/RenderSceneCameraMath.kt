package com.example.viewer_flutter

import android.opengl.Matrix
import android.view.MotionEvent
import com.google.android.filament.Camera
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.tan

/**
 * Pure camera projection, panning, depth calculation, and focus math
 * for the Filament host viewport.
 */
internal object RenderSceneCameraMath {

  fun aspectRatio(width: Int, height: Int): Double {
    val w = max(width, 1)
    val h = max(height, 1)
    return w.toDouble() / h.toDouble()
  }

  fun pointerFocusX(event: MotionEvent, ignoredIndex: Int = -1): Float {
    var total = 0f
    var count = 0
    for (index in 0 until event.pointerCount) {
      if (index == ignoredIndex) continue
      total += event.getX(index)
      count += 1
    }
    return if (count == 0) event.x else total / count
  }

  fun pointerFocusY(event: MotionEvent, ignoredIndex: Int = -1): Float {
    var total = 0f
    var count = 0
    for (index in 0 until event.pointerCount) {
      if (index == ignoredIndex) continue
      total += event.getY(index)
      count += 1
    }
    return if (count == 0) event.y else total / count
  }

  fun isPlanarProjection(projectionMode: String): Boolean = projectionMode != "isometric"

  fun isElevationProjection(mode: String): Boolean =
    mode == "northElevation" || mode == "southElevation" ||
      mode == "eastElevation" || mode == "westElevation"

  fun resetCameraOrientationForProjection(
    projectionMode: String,
    sectionDirection: ScenePoint?,
  ): Pair<Double, Double> {
    return when (projectionMode) {
      "northElevation" -> Pair(Math.PI / 2.0, 0.0)
      "southElevation" -> Pair(-Math.PI / 2.0, 0.0)
      "eastElevation" -> Pair(Math.PI, 0.0)
      "westElevation" -> Pair(0.0, 0.0)
      "section" -> {
        if (sectionDirection != null) {
          Pair(kotlin.math.atan2(-sectionDirection.z, -sectionDirection.x), 0.0)
        } else {
          Pair(Math.toRadians(45.0), Math.toRadians(24.0))
        }
      }
      else -> Pair(Math.toRadians(45.0), Math.toRadians(24.0))
    }
  }

  fun panPlanarCamera(
    dx: Float,
    dy: Float,
    projectionMode: String,
    topDownZoom: Double,
    orbitDistance: Double,
    surfaceWidth: Int,
    surfaceHeight: Int,
    orbitPitchRadians: Double,
    orbitYawRadians: Double,
    currentCenter: ScenePoint,
  ): ScenePoint {
    if (projectionMode == "topDown") {
      val metersPerPixel = (topDownZoom * 2.0) / max(surfaceHeight.toDouble(), 1.0)
      return currentCenter.copy(
        x = currentCenter.x - dx * metersPerPixel,
        z = currentCenter.z + dy * metersPerPixel,
      )
    }
    if (projectionMode == "northElevation" || projectionMode == "southElevation" ||
      projectionMode == "eastElevation" || projectionMode == "westElevation" ||
      projectionMode == "section"
    ) {
      return panOrbitCamera(
        dx = dx,
        dy = dy,
        surfaceWidth = surfaceWidth,
        surfaceHeight = surfaceHeight,
        orbitPitchRadians = orbitPitchRadians,
        orbitYawRadians = orbitYawRadians,
        orbitProjectionStyle = "orthographic",
        orbitDistance = orbitDistance,
        currentCenter = currentCenter,
      )
    }
    return currentCenter
  }

  fun panOrbitCamera(
    dx: Float,
    dy: Float,
    surfaceWidth: Int,
    surfaceHeight: Int,
    orbitPitchRadians: Double,
    orbitYawRadians: Double,
    orbitProjectionStyle: String,
    orbitDistance: Double,
    currentCenter: ScenePoint,
  ): ScenePoint {
    if (surfaceWidth <= 1 || surfaceHeight <= 1) return currentCenter
    fun crossVector(first: ScenePoint, second: ScenePoint) = ScenePoint(
      first.y * second.z - first.z * second.y,
      first.z * second.x - first.x * second.z,
      first.x * second.y - first.y * second.x,
    )
    fun normalizeVector(value: ScenePoint): ScenePoint {
      val length = kotlin.math.sqrt(value.x * value.x + value.y * value.y + value.z * value.z)
        .coerceAtLeast(1.0e-9)
      return ScenePoint(value.x / length, value.y / length, value.z / length)
    }
    val cosPitch = cos(orbitPitchRadians)
    val forward = normalizeVector(
      ScenePoint(
        -cosPitch * kotlin.math.cos(orbitYawRadians),
        -sin(orbitPitchRadians),
        -cosPitch * kotlin.math.sin(orbitYawRadians),
      ),
    )
    val right = normalizeVector(crossVector(forward, ScenePoint(0.0, 1.0, 0.0)))
    val up = normalizeVector(crossVector(right, forward))
    val visibleHalfHeight = if (orbitProjectionStyle == "perspective") {
      orbitDistance * tan(Math.toRadians(45.0) * 0.5)
    } else {
      max(orbitDistance * 0.6, 2.0)
    }
    val metersPerPixel = (visibleHalfHeight * 2.0) / surfaceHeight.toDouble()
    return currentCenter.copy(
      x = currentCenter.x - right.x * dx * metersPerPixel + up.x * dy * metersPerPixel,
      y = currentCenter.y - right.y * dx * metersPerPixel + up.y * dy * metersPerPixel,
      z = currentCenter.z - right.z * dx * metersPerPixel + up.z * dy * metersPerPixel,
    )
  }

  fun visualViewProjectionMatrix(
    camera: Camera?,
    surfaceWidth: Int,
    surfaceHeight: Int,
  ): FloatArray? {
    val activeCamera = camera ?: return null
    if (surfaceWidth <= 1 || surfaceHeight <= 1) return null
    val projection = activeCamera.getProjectionMatrix(DoubleArray(16))
      .map { it.toFloat() }
      .toFloatArray()
    val view = activeCamera.getViewMatrix(DoubleArray(16))
      .map { it.toFloat() }
      .toFloatArray()
    return FloatArray(16).also { result ->
      Matrix.multiplyMM(result, 0, projection, 0, view, 0)
    }
  }

  fun cameraDepthRange(
    projectionMode: String,
    bounds: SceneBounds,
    sceneSpan: Double,
    orbitCenter: ScenePoint,
    orbitDistance: Double,
    orbitPitchRadians: Double,
    orbitYawRadians: Double,
    topDownZoom: Double,
  ): Pair<Double, Double> {
    val center = orbitCenter
    if (projectionMode == "isometric") {
      val boundCenterX = (bounds.min.x + bounds.max.x) * 0.5
      val boundCenterY = (bounds.min.y + bounds.max.y) * 0.5
      val boundCenterZ = (bounds.min.z + bounds.max.z) * 0.5
      val hx = (bounds.max.x - bounds.min.x) * 0.5
      val hy = (bounds.max.y - bounds.min.y) * 0.5
      val hz = (bounds.max.z - bounds.min.z) * 0.5
      val sphereRadius = kotlin.math.sqrt(hx * hx + hy * hy + hz * hz)
      val centerOffset = kotlin.math.sqrt(
        (center.x - boundCenterX) * (center.x - boundCenterX) +
        (center.y - boundCenterY) * (center.y - boundCenterY) +
        (center.z - boundCenterZ) * (center.z - boundCenterZ)
      )
      val maxRadius = sphereRadius + centerOffset
      val minSceneDist = orbitDistance - maxRadius
      val maxSceneDist = orbitDistance + maxRadius

      val near = if (minSceneDist > 0.5) {
        max(0.12, minSceneDist * 0.80)
      } else {
        max(0.005, min(0.12, orbitDistance * 0.08))
      }
      val far = max(near + 4.0, maxSceneDist * 1.15 + 10.0)
      return near to far
    }

    val eye = if (projectionMode == "topDown") {
      val eyeY = center.y + max(orbitDistance, topDownZoom * 2.5)
      ScenePoint(center.x, eyeY, center.z)
    } else {
      val cosPitch = cos(orbitPitchRadians)
      ScenePoint(
        center.x + orbitDistance * cosPitch * cos(orbitYawRadians),
        center.y + orbitDistance * sin(orbitPitchRadians),
        center.z + orbitDistance * cosPitch * sin(orbitYawRadians),
      )
    }
    val forward = RenderSceneGeometryUtils.normalizeScenePoint(
      ScenePoint(center.x - eye.x, center.y - eye.y, center.z - eye.z)
    )
    val depths = RenderSceneGeometryUtils.boxCorners(bounds).map { point ->
      RenderSceneGeometryUtils.dotScenePoints(
        ScenePoint(point.x - eye.x, point.y - eye.y, point.z - eye.z),
        forward,
      )
    }
    val safetyMargin = max(sceneSpan * 0.04, 0.10)
    val near = max(0.12, (depths.minOrNull() ?: 0.0) - safetyMargin)
    val far = max(near + max(sceneSpan * 1.25, 4.0), (depths.maxOrNull() ?: 1.0) + safetyMargin)
    return near to far
  }
}
