package com.example.viewer_flutter.renderer.lighting

import com.google.android.filament.Camera
import com.google.android.filament.View

/**
 * Computes seasonal color-grading parameters, physical camera exposure,
 * atmospheric height fog, and Screen-Space Reflections configuration.
 */
internal object AtmosphereFogController {
  data class SeasonGrading(
    val wbTemp: Float,
    val wbTint: Float,
    val contrast: Float,
    val saturation: Float,
  )

  fun seasonGrading(season: String): SeasonGrading = when (season) {
    "spring" -> SeasonGrading(-0.04f, -0.04f, 1.10f, 1.14f)
    "autumn" -> SeasonGrading(0.16f, 0.02f, 1.14f, 1.14f)
    "winter" -> SeasonGrading(-0.18f, 0.02f, 1.08f, 0.86f)
    else -> SeasonGrading(0.04f, 0.00f, 1.12f, 1.10f)
  }

  internal fun interiorExposureScale(preset: String, altitudeDegrees: Double): Float {
    val dayT = ((altitudeDegrees + 2.0) / 22.0).coerceIn(0.0, 1.0).toFloat()
    return when (preset) {
      "night" -> 4.25f
      "evening" -> 4.45f
      "golden" -> 4.95f
      "studio" -> 5.35f
      else -> 4.50f + 0.95f * dayT
    }
  }

  fun applyExposureAndFog(
    view: View,
    camera: Camera,
    baseSceneDistance: Double,
    isExterior: Boolean,
    season: String,
    skyHaze: Float,
    exposureBias: Double,
    baseSensitivity: Float,
    iblIntensity: Float,
    horizon: FloatArray?,
    groundY: Float,
    preset: String = "daylight",
    altitudeDegrees: Double = 28.0,
    interiorBlend: Float = if (isExterior) 0f else 1f,
    sunlightAdaptation: Float = 1.0f,
  ) {
    val evMult = Math.pow(2.0, exposureBias).toFloat().coerceIn(0.25f, 4.0f)
    val blendT = UniversalLightingBlend.smoothstep(interiorBlend)
    val expScale = 1.0f + (interiorExposureScale(preset, altitudeDegrees) - 1.0f) * blendT
    val sensitivity = baseSensitivity * evMult * expScale * sunlightAdaptation.coerceIn(0.65f, 1.15f)
    camera.setExposure(16f, 1f / 125f, sensitivity)
    val fogVis = (1.0f - blendT).coerceIn(0f, 1f)
    view.fogOptions = View.FogOptions().apply {
      enabled = isExterior && blendT < 0.96f
      val fogStart = if (isExterior) {
        (baseSceneDistance * 0.50).toFloat().coerceIn(12f, 95f)
      } else {
        (baseSceneDistance * 3.4).toFloat().coerceIn(7.8f, 10.5f)
      }
      distance = if (horizon != null) fogStart
        else (baseSceneDistance * 0.45).toFloat().coerceAtLeast(15f)
      maximumOpacity = if (horizon != null) 1f else when (season) {
        "winter" -> 0.55f
        "autumn" -> 0.42f
        else -> 0.28f
      }
      density = if (horizon != null) {
        val seasonalHaze = when (season) {
          "winter" -> 1.28
          "autumn" -> 1.15
          else -> 1.0
        }
        val haze = skyHaze.coerceIn(0f, 1f)
        val baseDensity = if (isExterior) {
          // Calibrated so buildings stay razor sharp while ground dissolves to >99% horizon mist
          // well before the 2.2-14km far clip plane (eliminates the hard cut-off horizon line).
          ((0.26 + 0.92 * haze * haze) * seasonalHaze / maxOf(baseSceneDistance * 1.15, 85.0)).toFloat()
        } else {
          ((0.065 + 0.65 * haze * haze) * seasonalHaze / 36.0).toFloat()
        }
        baseDensity * fogVis
      } else (when (season) {
        "winter" -> 0.14f
        "autumn" -> 0.10f
        else -> 0.06f
      }) * fogVis
      color = if (horizon != null) {
        height = groundY
        // Gentle height falloff so high elevated orbit views keep continuous aerial perspective
        // instead of punching through fog and exposing a dark slab edge at the horizon.
        heightFalloff = if (isExterior) {
          (0.24 / baseSceneDistance.coerceAtLeast(90.0)).toFloat().coerceIn(0.0004f, 0.0036f)
        } else {
          (1.6 / baseSceneDistance.coerceAtLeast(55.0)).toFloat()
        }
        inScatteringSize = -1f
        val luminance = (iblIntensity * sensitivity / (100f * 1.2f * 16f * 16f * 125f)).coerceAtLeast(0.01f)
        val exteriorWash = if (isExterior) 1.0f else 1.12f
        FloatArray(3) { (horizon[it] * exteriorWash) / luminance }
      } else when (season) {
        "winter" -> floatArrayOf(0.76f, 0.84f, 0.94f)
        "autumn" -> floatArrayOf(0.94f, 0.82f, 0.68f)
        "spring" -> floatArrayOf(0.84f, 0.92f, 0.96f)
        else -> floatArrayOf(0.86f, 0.91f, 0.98f)
      }
    }
  }

  fun applyScreenSpaceReflections(
    view: View,
    isExterior: Boolean,
    isCity: Boolean,
    enabled: Boolean,
    lightingPreview: Boolean,
    hasAnimatedWater: Boolean,
    baseSceneDistance: Double,
    studioExport: Boolean = false,
    motionTier: Boolean = false,
  ) {
    val allowSsr = enabled && !lightingPreview && (!isExterior || studioExport || isCity || hasAnimatedWater)
    view.screenSpaceReflectionsOptions = View.ScreenSpaceReflectionsOptions().apply {
      this.enabled = allowSsr
      bias = if (isExterior) 0.04f else 0.032f
      maxDistance = when {
        isCity -> (baseSceneDistance * .12).coerceIn(70.0, 260.0).toFloat()
        studioExport || hasAnimatedWater -> 12f
        isExterior -> 5.5f
        else -> 3.4f
      }
      stride = when {
        studioExport -> 1.0f
        else -> 2.0f
      }
      thickness = if (isCity) 1.2f else if (isExterior) 0.14f else 0.08f
    }
  }
}
