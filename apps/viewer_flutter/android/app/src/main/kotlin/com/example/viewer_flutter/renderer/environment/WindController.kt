package com.example.viewer_flutter.renderer.environment

import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.sin

/**
 * Unified, non-repetitive organic wind simulation (single source of truth for
 * drifting clouds, water ripples/swells/foam, 3D tree branches, leaves, and grass).
 *
 * Uses incommensurate gust frequencies + cumulative phase integration so changing
 * strength, direction, or gustiness never snaps or jumps any animated surface.
 */
internal class WindController {
  data class Snapshot(
    val dirX: Float,
    val dirZ: Float,
    val effectiveStrength: Float,
    val gustEnvelope: Float,
    val phase: Float,
    val cloudOffsetX: Float,
    val cloudOffsetZ: Float,
    val waterOffsetX: Float,
    val waterOffsetZ: Float,
    val active: Boolean,
  )

  private var targetStrength = 0.38f
  private var targetDirectionDeg = 48f
  private var targetGustiness = 0.55f

  private var smoothStrength = 0.38f
  private var smoothDirX = cos(Math.toRadians(48.0)).toFloat()
  private var smoothDirZ = sin(Math.toRadians(48.0)).toFloat()

  private var lastFrameNs = 0L
  private var elapsedSec = 0.0
  private var phase = 0.0
  private var cloudOffsetX = 0.0
  private var cloudOffsetZ = 0.0
  private var waterOffsetX = 0.0
  private var waterOffsetZ = 0.0

  var snapshot: Snapshot = Snapshot(
    dirX = smoothDirX,
    dirZ = smoothDirZ,
    effectiveStrength = smoothStrength,
    gustEnvelope = 1f,
    phase = 0f,
    cloudOffsetX = 0f,
    cloudOffsetZ = 0f,
    waterOffsetX = 0f,
    waterOffsetZ = 0f,
    active = true,
  )
    private set

  val strength: Float get() = targetStrength
  val directionDegrees: Float get() = targetDirectionDeg
  val gustiness: Float get() = targetGustiness
  val isActive: Boolean get() = targetStrength > 0.005f || smoothStrength > 0.005f

  fun configure(strength: Float?, directionDegrees: Float?, gustiness: Float?) {
    if (strength != null && strength.isFinite()) {
      targetStrength = strength.coerceIn(0f, 1f)
    }
    if (directionDegrees != null && directionDegrees.isFinite()) {
      val norm = ((directionDegrees % 360f) + 360f) % 360f
      targetDirectionDeg = norm
    }
    if (gustiness != null && gustiness.isFinite()) {
      targetGustiness = gustiness.coerceIn(0f, 1f)
    }
  }

  /** Steps cumulative wind phase and organic gust envelope. Safe to call every frame (< 0.01ms). */
  fun step(frameTimeNanos: Long): Snapshot {
    val dt = if (lastFrameNs == 0L) 0.016 else {
      ((frameTimeNanos - lastFrameNs) * 1e-9).coerceIn(0.0, 0.08)
    }
    lastFrameNs = frameTimeNanos
    elapsedSec += dt

    // Smoothly approach user slider targets (no sudden jumps on drag).
    val blend = (1.0 - kotlin.math.exp(-dt * 4.5)).toFloat()
    smoothStrength += (targetStrength - smoothStrength) * blend
    val targetRad = Math.toRadians(targetDirectionDeg.toDouble())
    val tx = cos(targetRad).toFloat()
    val tz = sin(targetRad).toFloat()
    smoothDirX += (tx - smoothDirX) * blend
    smoothDirZ += (tz - smoothDirZ) * blend
    val len = hypot(smoothDirX, smoothDirZ).coerceAtLeast(1e-4f)
    val dx = smoothDirX / len
    val dz = smoothDirZ / len

    // Non-repetitive organic gust envelope (irrational-ratio frequencies + slow cross-swell).
    val t = elapsedSec
    val gSlow = sin(t * 0.173) * 0.42
    val gMed = sin(t * 0.419 + 1.37) * 0.30
    val gFast = sin(t * 1.073 + 2.71) * 0.16
    val gCross = sin(t * 0.281 - 0.92) * cos(t * 0.613 + 0.45) * 0.24
    val rawGust = (1.0 + gSlow + gMed + gFast + gCross).coerceIn(0.28, 1.85)
    val gustEnv = (1.0 + (rawGust - 1.0) * targetGustiness).toFloat()

    // Subtle organic direction meander (+/- ~8 deg when gusty).
    val meander = (sin(t * 0.131 + 0.7) * 0.10 + sin(t * 0.347 - 1.1) * 0.04) *
      targetGustiness * (0.25 + 0.75 * smoothStrength)
    val cm = cos(meander).toFloat()
    val sm = sin(meander).toFloat()
    val effDirX = dx * cm - dz * sm
    val effDirZ = dx * sm + dz * cm

    val effective = (smoothStrength * gustEnv).coerceIn(0f, 1.65f)
    // Cumulative integration guarantees zero snap/rewind when strength changes.
    phase += (0.28 + effective * 2.15) * dt
    val cloudSpeed = 0.002 + effective * 0.016
    cloudOffsetX = (cloudOffsetX + effDirX * cloudSpeed * dt) % 100.0
    cloudOffsetZ = (cloudOffsetZ + effDirZ * cloudSpeed * dt) % 100.0
    val waterSpeed = 0.025 + effective * 0.36
    waterOffsetX = (waterOffsetX + effDirX * waterSpeed * dt) % 256.0
    waterOffsetZ = (waterOffsetZ + effDirZ * waterSpeed * dt) % 256.0

    val snap = Snapshot(
      dirX = effDirX,
      dirZ = effDirZ,
      effectiveStrength = effective,
      gustEnvelope = gustEnv,
      phase = phase.toFloat(),
      cloudOffsetX = cloudOffsetX.toFloat(),
      cloudOffsetZ = cloudOffsetZ.toFloat(),
      waterOffsetX = waterOffsetX.toFloat(),
      waterOffsetZ = waterOffsetZ.toFloat(),
      active = isActive,
    )
    snapshot = snap
    return snap
  }
}
