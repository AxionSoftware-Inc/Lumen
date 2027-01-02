package com.example.viewer_flutter.renderer.lighting

import kotlin.math.abs
import kotlin.math.max
import kotlin.math.sqrt
import com.example.viewer_flutter.renderer.seasons.SeasonProfiles

/**
 * Standalone cinematic lighting & sun transition animator.
 *
 * Smoothly interpolates sun position (shortest-arc azimuth + altitude),
 * sun color/intensity, IBL intensity, camera exposure sensitivity,
 * sun angular radius, sky atmosphere (clouds, haze, warmth), and
 * street/building fixture glow when switching between Daylight, Golden Hour,
 * Studio, Evening, Night, seasons, or sky tints.
 */
internal class VisualizationLightingAnimator {

  data class LightingState(
    val preset: String,
    val season: String,
    val azimuthDegrees: Double,
    val altitudeDegrees: Double,
    val exposureBias: Double,
    val cloudCover: Float,
    val skyHaze: Float,
    val skyWarmth: Float,
    val skyTint: String,
    val sunR: Float,
    val sunG: Float,
    val sunB: Float,
    val sunBaseIntensity: Float,
    val iblBaseIntensity: Float,
    val baseSensitivity: Float,
    val fixtureGlowTarget: Float,
    val baseAngularRadius: Float,
    val seasonIblScale: Float,
    val reBakeShadows: Boolean,
  )

  data class StepResult(
    val state: LightingState,
    val isFinalFrame: Boolean,
  )

  private var current: LightingState? = null
  private var start: LightingState? = null
  private var target: LightingState? = null
  private var startNanos: Long = 0L
  private var durationNanos: Long = 0L

  val isAnimating: Boolean
    get() = target != null && durationNanos > 0L

  fun currentState(): LightingState? = current

  /** Clears a one-shot [LightingState.reBakeShadows] trigger once consumed so later camera/Clay refreshes keep cached composites. */
  fun consumeRebakeFlag() {
    current = current?.let { if (it.reBakeShadows) it.copy(reBakeShadows = false) else it }
    target = target?.let { if (it.reBakeShadows) it.copy(reBakeShadows = false) else it }
  }

  /** Immediately sets the lighting state without animation (used for drag/initial/kiosk). */
  fun snapTo(state: LightingState): LightingState {
    current = state
    start = null
    target = null
    startNanos = 0L
    durationNanos = 0L
    return state
  }

  /**
   * Starts a smooth transition from the current state to [next].
   * Returns `true` if an animation was started (caller should call `requestRender()`),
   * or `false` if the state should be applied immediately (no visible delta or first init).
   */
  fun animateTo(next: LightingState, durationMs: Long? = null): Boolean {
    val from = current
    if (from == null) {
      snapTo(next)
      return false
    }

    val azDelta = abs(shortestAngleDelta(from.azimuthDegrees, next.azimuthDegrees))
    val altDelta = abs(next.altitudeDegrees - from.altitudeDegrees)
    val presetChanged = from.preset != next.preset
    val seasonChanged = from.season != next.season
    val tintChanged = from.skyTint != next.skyTint
    val scalarDelta = max(
      max(abs(next.exposureBias - from.exposureBias).toFloat(), abs(next.cloudCover - from.cloudCover)),
      max(abs(next.skyHaze - from.skyHaze), abs(next.skyWarmth - from.skyWarmth)),
    )

    // If nothing meaningful changed (e.g. commit right after interactive drag), apply immediately.
    if (!presetChanged && !seasonChanged && !tintChanged && azDelta < 0.35 && altDelta < 0.25 && scalarDelta < 0.008f) {
      snapTo(next)
      return false
    }

    val chosenMs = durationMs ?: when {
      presetChanged || altDelta >= 14.0 || azDelta >= 35.0 -> 1150L
      altDelta >= 5.0 || azDelta >= 10.0 || seasonChanged || tintChanged -> 650L
      else -> 420L
    }

    start = from
    target = next
    startNanos = 0L
    durationNanos = chosenMs * 1_000_000L
    return true
  }

  /** Advances the transition for the current frame. Returns null if idle. */
  fun update(frameTimeNanos: Long): StepResult? {
    val from = start ?: return null
    val to = target ?: return null
    if (durationNanos <= 0L) {
      val finalState = snapTo(to)
      return StepResult(finalState, isFinalFrame = true)
    }

    if (startNanos == 0L) {
      startNanos = frameTimeNanos
    }
    val elapsed = (frameTimeNanos - startNanos).coerceAtLeast(0L)
    val rawT = (elapsed.toDouble() / durationNanos.toDouble()).coerceIn(0.0, 1.0)
    // Quintic smootherstep (Perlin): zero velocity & zero acceleration at both endpoints.
    val t = rawT * rawT * rawT * (rawT * (rawT * 6.0 - 15.0) + 10.0)
    val tf = t.toFloat()

    if (rawT >= 1.0) {
      val finalState = snapTo(to)
      return StepResult(finalState, isFinalFrame = true)
    }

    val az = normalizeAzimuth(from.azimuthDegrees + shortestAngleDelta(from.azimuthDegrees, to.azimuthDegrees) * t)
    val alt = lerp(from.altitudeDegrees, to.altitudeDegrees, t)

    // Subtle cinematic golden warmth bump when crossing the horizon (-4..14 deg) during day<->night sweeps.
    val crossingHorizon = (from.altitudeDegrees > 14.0 && to.altitudeDegrees < 2.0) ||
      (from.altitudeDegrees < 2.0 && to.altitudeDegrees > 14.0)
    val horizonGlow = if (crossingHorizon) {
      val dist = abs(alt - 4.5) / 11.5
      ((1.0 - dist * dist).coerceIn(0.0, 1.0)).toFloat() * 0.45f
    } else 0f

    val baseSunR = lerp(from.sunR, to.sunR, tf)
    val baseSunG = lerp(from.sunG, to.sunG, tf)
    val baseSunB = lerp(from.sunB, to.sunB, tf)

    val blended = LightingState(
      preset = if (t < 0.5) from.preset else to.preset,
      season = if (t < 0.5) from.season else to.season,
      azimuthDegrees = az,
      altitudeDegrees = alt,
      exposureBias = lerp(from.exposureBias, to.exposureBias, t),
      cloudCover = lerp(from.cloudCover, to.cloudCover, tf),
      skyHaze = lerp(from.skyHaze, to.skyHaze, tf),
      skyWarmth = (lerp(from.skyWarmth, to.skyWarmth, tf) + horizonGlow * 0.25f).coerceIn(0f, 1f),
      skyTint = if (t < 0.5) from.skyTint else to.skyTint,
      sunR = lerp(baseSunR, 1.0f, horizonGlow),
      sunG = lerp(baseSunG, 0.72f, horizonGlow),
      sunB = lerp(baseSunB, 0.42f, horizonGlow),
      sunBaseIntensity = lerp(from.sunBaseIntensity, to.sunBaseIntensity, tf),
      iblBaseIntensity = lerp(from.iblBaseIntensity, to.iblBaseIntensity, tf),
      baseSensitivity = lerp(from.baseSensitivity, to.baseSensitivity, tf),
      fixtureGlowTarget = lerp(from.fixtureGlowTarget, to.fixtureGlowTarget, tf),
      baseAngularRadius = lerp(from.baseAngularRadius, to.baseAngularRadius, tf),
      seasonIblScale = lerp(from.seasonIblScale, to.seasonIblScale, tf),
      reBakeShadows = false,
    )
    current = blended
    return StepResult(blended, isFinalFrame = false)
  }

  companion object {
    fun resolveState(
      preset: String,
      season: String,
      azimuthDegrees: Double,
      altitudeDegrees: Double,
      exposureBias: Double,
      reBakeShadows: Boolean,
      cloudCover: Float,
      skyHaze: Float,
      skyWarmth: Float,
      skyTint: String,
      hasExteriorEnv: Boolean,
    ): LightingState {
      val altitude = altitudeDegrees.coerceIn(if (hasExteriorEnv) -12.0 else 10.0, 82.0)
      val presetVals = when (preset) {
        "golden" -> floatArrayOf(1.0f, 0.78f, 0.54f, 130000f, 26000f, 115f)
        "studio" -> floatArrayOf(1.0f, 0.98f, 0.96f, 85000f, 58000f, 120f)
        "evening" -> floatArrayOf(0.72f, 0.80f, 1.0f, 38000f, 18000f, 165f)
        "night" -> floatArrayOf(0.55f, 0.68f, 1.0f, 12000f, 10000f, 220f)
        else -> floatArrayOf(1.0f, 0.96f, 0.88f, 165000f, 34000f, 100f)
      }
      val seasonProfile = SeasonProfiles.resolve(season)
      val seasonVals = floatArrayOf(
        seasonProfile.sunRScale,
        seasonProfile.sunGScale,
        seasonProfile.sunBScale,
        seasonProfile.iblScale,
      )
      val sunR = (presetVals[0] * seasonVals[0]).coerceIn(0f, 1f)
      val sunG = (presetVals[1] * seasonVals[1]).coerceIn(0f, 1f)
      val sunB = (presetVals[2] * seasonVals[2]).coerceIn(0f, 1f)
      val fixtureGlowTarget = when (preset) {
        "golden" -> .58f
        "evening" -> 1.20f
        "night" -> 1.45f
        else -> ((9.0 - altitude) / 15.0).coerceIn(0.0, 1.0).toFloat()
      }
      val baseAngularRadius = when (preset) {
        "golden" -> 4.2f
        "evening", "night" -> 5.0f
        "studio" -> 3.6f
        else -> 2.8f
      }
      return LightingState(
        preset = preset,
        season = season,
        azimuthDegrees = normalizeAzimuth(azimuthDegrees),
        altitudeDegrees = altitude,
        exposureBias = exposureBias,
        cloudCover = cloudCover,
        skyHaze = skyHaze,
        skyWarmth = skyWarmth,
        skyTint = skyTint,
        sunR = sunR,
        sunG = sunG,
        sunB = sunB,
        sunBaseIntensity = presetVals[3],
        iblBaseIntensity = presetVals[4],
        baseSensitivity = presetVals[5],
        fixtureGlowTarget = fixtureGlowTarget,
        baseAngularRadius = baseAngularRadius,
        seasonIblScale = seasonVals[3],
        reBakeShadows = reBakeShadows,
      )
    }

    fun outdoorLightFactor(altitude: Double, hasExteriorEnv: Boolean): Float =
      if (hasExteriorEnv) ((altitude + 2.0) / 25.0).coerceIn(0.0, 1.0).toFloat() else 1f

    fun sunIntensityFor(state: LightingState, hasExteriorEnv: Boolean): Float =
      state.sunBaseIntensity * sqrt(outdoorLightFactor(state.altitudeDegrees, hasExteriorEnv))

    private fun shortestAngleDelta(fromDeg: Double, toDeg: Double): Double =
      ((toDeg - fromDeg + 540.0) % 360.0 + 360.0) % 360.0 - 180.0

    private fun normalizeAzimuth(deg: Double): Double =
      ((deg % 360.0) + 360.0) % 360.0

    private fun lerp(a: Double, b: Double, t: Double): Double = a + (b - a) * t
    private fun lerp(a: Float, b: Float, t: Float): Float = a + (b - a) * t
  }
}
