package com.example.viewer_flutter.renderer.viewport

import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.sin
import kotlin.math.tan

/**
 * Single centralized orbit/pan/zoom camera controller shared across ALL scenes
 * (both exterior and interior, bundled and user-imported).
 *
 * Guarantees identical, predictable touch gesture feel across every project:
 *  - 1-finger drag orbits smoothly around the focus target
 *  - 2-finger pinch zooms smoothly toward/away from the focus target
 *  - 2-finger drag (or 1-finger in pan mode) pans the focus target in screen space
 */
internal class VisualizationOrbitController {
  var center = floatArrayOf(0f, 0f, 0f)
    private set
  var yaw: Double = 0.65
  var pitch: Double = 0.20
  var distance: Double = 4.0
  var minDistance: Double = 0.35
    private set
  var maxDistance: Double = 100.0
    private set
  var panX: Double = 0.0
  var panY: Double = 0.0
  var panZ: Double = 0.0

  private var minPitch: Double = -0.55
  private var maxPitch: Double = 1.38
  private var groundFloorY: Float? = null
  private var baseSceneDistance: Double = 10.0

  // Direct-touch horizontal orbit sign:
  //  - Exterior (camera outside looking at target, D < distance): +1.0 rotates building WITH finger
  //  - Interior (camera inside looking across pivot at walls, D > distance): -1.0 pans room WITH finger
  var isExteriorObjectOrbit: Boolean = false
    private set
  var invertHorizontal: Boolean = false
  var invertZoom: Boolean = false
  var sensitivityMultiplier: Double = 1.0
  var freeOrbit: Boolean = false
    set(value) {
      field = value
      minPitch = if (value) -1.45 else -0.75
      maxPitch = 1.48
      pitch = clampPitchForGround(pitch)
    }

  val effectiveHorizontalSign: Double
    get() {
      val base = if (isExteriorObjectOrbit) 1.0 else -1.0
      return if (invertHorizontal) -base else base
    }

  fun configure(
    roomCenter: FloatArray,
    initialYaw: Double,
    initialPitch: Double,
    initialDistance: Double,
    minDist: Double,
    maxDist: Double,
    floorY: Float? = null,
    isExterior: Boolean = isExteriorObjectOrbit,
  ) {
    center = roomCenter.copyOf()
    isExteriorObjectOrbit = isExterior
    yaw = initialYaw
    minPitch = if (freeOrbit) -1.45 else -0.75
    maxPitch = 1.48
    pitch = initialPitch.coerceIn(minPitch, maxPitch)
    minDistance = minDist.coerceAtLeast(0.15)
    maxDistance = max(maxDist, max(350.0, minDistance * 10.0))
    distance = initialDistance.coerceIn(minDistance, maxDistance)
    baseSceneDistance = distance
    groundFloorY = floorY
    panX = 0.0
    panY = 0.0
    panZ = 0.0
  }

  /** Unified 1-finger orbit gesture across all bundled and imported projects. */
  fun orbitBy(deltaX: Float, deltaY: Float) {
    val step = ORBIT_SENSITIVITY * sensitivityMultiplier.coerceIn(0.35, 3.0)
    yaw += deltaX * step * effectiveHorizontalSign
    pitch = clampPitchForGround(pitch + deltaY * step)
  }

  /** Unified 2-finger pinch-zoom + screen-space pan, or 1-finger pan mode. */
  fun panAndZoom(
    fromX: Float,
    fromY: Float,
    toX: Float,
    toY: Float,
    viewportWidth: Int,
    viewportHeight: Int,
    zoomRatio: Float = 1f,
  ) {
    val safeRatio = if (invertZoom && zoomRatio > 0.01f) 1f / zoomRatio else zoomRatio
    val nextDistance = (distance * safeRatio.coerceIn(0.67f, 1.5f))
      .coerceIn(minDistance, maxDistance)
    val vh = viewportHeight.coerceAtLeast(1)
    val units = 2.0 * tan(Math.PI / 8.0) / vh
    val midX = viewportWidth * 0.5
    val midY = vh * 0.5
    val right = ((fromX - midX) * distance - (toX - midX) * nextDistance) * units
    val up = ((toY - midY) * nextDistance - (fromY - midY) * distance) * units
    val horizontalUp = up * sin(pitch)
    panX += right * sin(yaw) - horizontalUp * cos(yaw)
    panY += up * cos(pitch)
    panZ -= right * cos(yaw) + horizontalUp * sin(yaw)
    groundFloorY?.let { floor ->
      panY = panY.coerceAtLeast(floor - center[1] + 0.15)
    }
    distance = nextDistance
    pitch = clampPitchForGround(pitch)
  }

  private fun clampPitchForGround(candidatePitch: Double): Double {
    var clamped = candidatePitch.coerceIn(minPitch, maxPitch)
    if (freeOrbit) return clamped
    val floor = groundFloorY ?: return clamped
    val minEyeY = floor + 0.25
    val targetY = center[1] + panY
    if (distance > 0.01 && targetY + distance * sin(clamped) < minEyeY) {
      val sinMin = ((minEyeY - targetY) / distance).coerceIn(-0.99, 0.99)
      val floorPitch = kotlin.math.asin(sinMin)
      clamped = max(clamped, floorPitch).coerceIn(minPitch, maxPitch)
    }
    return clamped
  }

  fun pose(): VisualizationCameraPose {
    val targetY = center[1] + panY
    val flat = distance * cos(pitch)
    val eyeY = targetY + distance * sin(pitch)
    return VisualizationCameraPose(
      center[0] + panX + flat * cos(yaw),
      eyeY,
      center[2] + panZ + flat * sin(yaw),
      yaw,
      pitch,
      distance,
    )
  }

  fun setFromPose(pose: VisualizationCameraPose) {
    yaw = pose.yaw
    pitch = pose.pitch.coerceIn(minPitch, maxPitch)
    distance = pose.focusDistance.coerceIn(minDistance, maxDistance)
    val flat = distance * cos(pitch)
    panX = pose.x - flat * cos(yaw) - center[0]
    panY = pose.y - distance * sin(pitch) - center[1]
    panZ = pose.z - flat * sin(yaw) - center[2]
  }

  companion object {
    internal const val ORBIT_SENSITIVITY = 0.0032
  }
}
