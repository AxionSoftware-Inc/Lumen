package com.example.viewer_flutter.renderer.viewport

import com.example.viewer_flutter.renderer.contracts.VisualizationCameraPose
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.exp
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
  private var ceilingLimitY: Float? = null
  private var roomPanMinX: Double? = null
  private var roomPanMaxX: Double? = null
  private var roomPanMinZ: Double? = null
  private var roomPanMaxZ: Double? = null
  private var baseSceneDistance: Double = 10.0

  // Universal horizontal turntable sign (+1.0 everywhere so exterior and interior
  // orbit identically on horizontal swipe; flip only when user enables invertHorizontal).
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

  private var velocityYaw = 0.0
  private var velocityPitch = 0.0

  val isCoasting: Boolean
    get() = abs(velocityYaw) > INERTIA_STOP_EPS || abs(velocityPitch) > INERTIA_STOP_EPS

  val effectiveHorizontalSign: Double
    get() = if (invertHorizontal) -1.0 else 1.0

  fun stopInertia() {
    velocityYaw = 0.0
    velocityPitch = 0.0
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
    ceilingY: Float? = null,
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
    ceilingLimitY = ceilingY
    roomPanMinX = null
    roomPanMaxX = null
    roomPanMinZ = null
    roomPanMaxZ = null
    panX = 0.0
    panY = 0.0
    panZ = 0.0
    stopInertia()
  }

  /**
   * Configures soft interior pan limits from the full room envelope bounds
   * so panning works freely across the whole architectural space without invisible mid-room stops.
   */
  fun setRoomBounds(envelopeCenter: FloatArray, envelopeHalf: FloatArray) {
    val marginX = max(envelopeHalf[0].toDouble() * 1.35, 3.0)
    val marginZ = max(envelopeHalf[2].toDouble() * 1.35, 3.0)
    roomPanMinX = (envelopeCenter[0] - marginX) - center[0]
    roomPanMaxX = (envelopeCenter[0] + marginX) - center[0]
    roomPanMinZ = (envelopeCenter[2] - marginZ) - center[2]
    roomPanMaxZ = (envelopeCenter[2] + marginZ) - center[2]
  }

  /** Unified 1-finger orbit gesture across all bundled and imported projects. */
  fun orbitBy(deltaX: Float, deltaY: Float) {
    val step = gestureSensitivity()
    yaw += deltaX * step * effectiveHorizontalSign
    pitch = clampPitchForGround(pitch + deltaY * step)
  }

  /** Samples angular velocity during a 1-finger orbit drag for smooth post-release coasting. */
  fun recordOrbitVelocity(deltaX: Float, deltaY: Float, dtSeconds: Double) {
    if (!dtSeconds.isFinite() || dtSeconds < 0.002 || dtSeconds > 0.12) return
    val step = gestureSensitivity()
    val instYaw = (deltaX * step * effectiveHorizontalSign / dtSeconds).coerceIn(-MAX_INERTIA_RAD_PER_SEC, MAX_INERTIA_RAD_PER_SEC)
    val instPitch = (deltaY * step / dtSeconds).coerceIn(-MAX_INERTIA_RAD_PER_SEC, MAX_INERTIA_RAD_PER_SEC)
    velocityYaw = velocityYaw * 0.55 + instYaw * 0.45
    velocityPitch = velocityPitch * 0.55 + instPitch * 0.45
  }

  /**
   * Keeps touch rotation controllable in tight rooms and at close zoom levels.
   * The same user preference is preserved, while the gesture becomes gentler
   * as the camera gets closer to its scene-scale focus distance.
   */
  internal fun gestureSensitivity(extraMultiplier: Double = 1.0): Double {
    val distanceScale = (distance / baseSceneDistance.coerceAtLeast(1.0))
      .coerceIn(0.72, 1.0)
    return ORBIT_SENSITIVITY * sensitivityMultiplier.coerceIn(0.35, 3.0) *
      distanceScale * extraMultiplier
  }

  /** Advances post-release orbital inertia by [dtSeconds]; returns true while still coasting. */
  fun stepInertia(dtSeconds: Double): Boolean {
    if (!isCoasting) return false
    val dt = dtSeconds.coerceIn(0.001, 0.05)
    yaw += velocityYaw * dt
    val candidatePitch = pitch + velocityPitch * dt
    val clampedPitch = clampPitchForGround(candidatePitch)
    pitch = clampedPitch
    if (clampedPitch != candidatePitch) velocityPitch = 0.0
    val decay = exp(-INERTIA_DAMPING * dt)
    velocityYaw *= decay
    velocityPitch *= decay
    if (abs(velocityYaw) <= INERTIA_STOP_EPS) velocityYaw = 0.0
    if (abs(velocityPitch) <= INERTIA_STOP_EPS) velocityPitch = 0.0
    return true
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
    fovDegrees: Double = 45.0,
  ) {
    stopInertia()
    val safeRatio = if (invertZoom && zoomRatio > 0.01f) 1f / zoomRatio else zoomRatio
    val clampedRatio = safeRatio.coerceIn(0.67f, 1.5f)
    val rawNextDistance = distance * clampedRatio
    val nextDistance = rawNextDistance.coerceIn(minDistance, maxDistance)
    val vh = viewportHeight.coerceAtLeast(1)
    val units = 2.0 * tan(Math.toRadians(fovDegrees.coerceIn(20.0, 110.0) * 0.5)) / vh
    val midX = viewportWidth * 0.5
    val midY = vh * 0.5
    val right = ((fromX - midX) * distance - (toX - midX) * nextDistance) * units
    val up = ((toY - midY) * nextDistance - (fromY - midY) * distance) * units
    val horizontalUp = up * sin(pitch)
    panX += right * sin(yaw) - horizontalUp * cos(yaw)
    panY += up * cos(pitch)
    panZ -= right * cos(yaw) + horizontalUp * sin(yaw)

    // In interiors, if the user keeps pinching in past minDistance, smoothly glide the target
    // forward along the view direction so navigating deeper into rooms feels effortless.
    if (!isExteriorObjectOrbit && rawNextDistance < minDistance && clampedRatio < 1f) {
      val forwardStep = (minDistance - rawNextDistance).coerceAtMost(0.45)
      val cosP = cos(pitch)
      panX -= cos(yaw) * cosP * forwardStep
      panY -= sin(pitch) * forwardStep
      panZ -= sin(yaw) * cosP * forwardStep
    }

    clampPanBounds()
    distance = nextDistance
    pitch = clampPitchForGround(pitch)
  }

  private fun clampPanBounds() {
    val minX = roomPanMinX
    val maxX = roomPanMaxX
    if (minX != null && maxX != null && minX < maxX) {
      panX = panX.coerceIn(minX, maxX)
    }
    val minZ = roomPanMinZ
    val maxZ = roomPanMaxZ
    if (minZ != null && maxZ != null && minZ < maxZ) {
      panZ = panZ.coerceIn(minZ, maxZ)
    }
    groundFloorY?.let { floor ->
      panY = panY.coerceAtLeast(floor - center[1] + 0.15)
    }
    ceilingLimitY?.let { ceil ->
      if (!isExteriorObjectOrbit && !freeOrbit) {
        panY = panY.coerceAtMost(ceil - center[1] - 0.15)
      }
    }
  }

  fun clampTargetYForPose(candidateY: Double, candidateDistance: Double, candidatePitch: Double): Double {
    val floor = groundFloorY ?: return candidateY
    if (freeOrbit) return candidateY
    val minEyeY = floor + 0.25
    val minTargetY = minEyeY - candidateDistance * sin(candidatePitch)
    return max(candidateY, max(floor + 0.15, minTargetY))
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
    stopInertia()
    yaw = pose.yaw
    pitch = pose.pitch.coerceIn(minPitch, maxPitch)
    distance = pose.focusDistance.coerceIn(minDistance, maxDistance)
    val flat = distance * cos(pitch)
    panX = pose.x - flat * cos(yaw) - center[0]
    panY = pose.y - distance * sin(pitch) - center[1]
    panZ = pose.z - flat * sin(yaw) - center[2]
    clampPanBounds()
  }

  companion object {
    internal const val ORBIT_SENSITIVITY = 0.0021
    private const val MAX_INERTIA_RAD_PER_SEC = 3.2
    private const val INERTIA_DAMPING = 8.2
    private const val INERTIA_STOP_EPS = 1e-3
  }
}
