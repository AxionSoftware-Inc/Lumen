package com.example.viewer_flutter.renderer.lighting

import kotlin.math.abs
import kotlin.math.max

/**
 * Pure state-transition and parameter-blending logic for unified outdoor <-> indoor
 * rendering. Drives smooth camera exposure, IBL attenuation, local room bounce,
 * GTAO contact radius, fog density, and AgX tone-mapping transitions when the user
 * moves between exterior vistas and enclosed building interiors in a single scene.
 */
internal object UniversalLightingBlend {
  data class BlendedParams(
    val exposureScale: Float,
    val environmentScale: Float,
    val bounceStrength: Float,
    val aoRadius: Float,
    val aoIntensity: Float,
    val fogDensityScale: Float,
    val useInteriorColorGrading: Boolean,
    val useInteriorSh: Boolean,
  )

  fun resolveTargetBlend(
    isExterior: Boolean,
    enclosure: Float,
    insideStreamInterior: Boolean,
  ): Float {
    if (!isExterior) return 1.0f
    val raw = if (insideStreamInterior) {
      max(0.90f, enclosure)
    } else {
      enclosure
    }
    return raw.coerceIn(0.0f, 1.0f)
  }

  fun stepSmoothBlend(
    current: Float,
    target: Float,
    dtSeconds: Float,
  ): Float {
    val diff = target - current
    if (abs(diff) <= 0.008f) return target
    val clampedDt = dtSeconds.coerceIn(0.001f, 0.08f)
    val rate = if (diff > 0f) 2.6f else 3.2f
    val step = diff * (rate * clampedDt).coerceIn(0.05f, 0.45f)
    val next = current + step
    return if ((diff > 0f && next >= target) || (diff < 0f && next <= target)) {
      target
    } else {
      next.coerceIn(0.0f, 1.0f)
    }
  }

  fun smoothstep(t: Float): Float {
    val x = t.coerceIn(0f, 1f)
    return x * x * (3f - 2f * x)
  }

  fun resolveParams(
    preset: String,
    altitudeDegrees: Double,
    isExterior: Boolean,
    blend: Float,
    previousInteriorGrading: Boolean,
    exteriorAoRadius: Float,
    interiorAoRadius: Float = 0.34f,
    exteriorEnvScale: Float = 1.0f,
    interiorEnvScale: Float = 0.145f,
  ): BlendedParams {
    val interiorTargetExposure = AtmosphereFogController.interiorExposureScale(preset, altitudeDegrees)
    if (!isExterior) {
      return BlendedParams(
        exposureScale = interiorTargetExposure,
        environmentScale = interiorEnvScale,
        bounceStrength = 1.0f,
        aoRadius = interiorAoRadius,
        aoIntensity = 0.58f,
        fogDensityScale = 0.0f,
        useInteriorColorGrading = true,
        useInteriorSh = true,
      )
    }
    val t = smoothstep(blend)
    val exposureScale = 1.0f + (interiorTargetExposure - 1.0f) * t
    val environmentScale = exteriorEnvScale + (interiorEnvScale - exteriorEnvScale) * t
    val aoRadius = exteriorAoRadius + (interiorAoRadius - exteriorAoRadius) * t
    val aoIntensity = 0.76f + (0.58f - 0.76f) * t
    val fogDensityScale = (1.0f - t).coerceIn(0.0f, 1.0f)
    val nextGrading = if (previousInteriorGrading) {
      t > 0.35f
    } else {
      t >= 0.55f
    }
    return BlendedParams(
      exposureScale = exposureScale,
      environmentScale = environmentScale,
      bounceStrength = t,
      aoRadius = aoRadius,
      aoIntensity = aoIntensity,
      fogDensityScale = fogDensityScale,
      useInteriorColorGrading = nextGrading,
      useInteriorSh = t >= 0.45f,
    )
  }
}
