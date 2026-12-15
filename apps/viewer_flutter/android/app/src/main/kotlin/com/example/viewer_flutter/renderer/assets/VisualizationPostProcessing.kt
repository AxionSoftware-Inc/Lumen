package com.example.viewer_flutter

import com.google.android.filament.ColorGrading
import com.google.android.filament.Engine
import com.google.android.filament.ToneMapper
import com.google.android.filament.View

/**
 * Standalone Corona-style Tone Mapping & Post-Processing module.
 *
 * 1. AgX Filmic Tone Mapping + Highlight Compression: prevents bright lamp
 *    bulbs & sunlit windows from clipping into flat dead white circles,
 *    preserving smooth warm-core-to-cream roll-off.
 * 2. Lifted Blacks: gently lifts 0.0 blacks into velvety warm charcoal via
 *    `slopeOffsetPower` so deep shadows under furniture never crush to pitch black.
 * 3. Optical Bloom & Glare: adds soft real-camera light halos around hanging
 *    pendants, wall sconces, and sunlit highlights without softening matte walls.
 * 4. Subtle Lens Vignette: gentle architectural camera framing.
 */
internal class VisualizationPostProcessing(
  private val engine: Engine,
  private val view: View,
) {
  private var currentGrading: ColorGrading? = null
  private var currentKey: Pair<String, String>? = null

  /** Installs initial AgX color grading and subtle camera vignette. */
  fun installInitial() {
    applyVignette()
    applyColorGrading(
      preset = "daylight",
      season = "summer",
      wbTemp = 0.04f,
      wbTint = 0.0f,
      seasonContrast = 1.12f,
      seasonSaturation = 1.10f,
      force = true,
    )
  }

  /** Builds and applies Corona-style AgX ColorGrading with lifted blacks & highlight compression. */
  fun applyColorGrading(
    preset: String,
    season: String,
    wbTemp: Float,
    wbTint: Float,
    seasonContrast: Float,
    seasonSaturation: Float,
    force: Boolean = false,
  ) {
    val nextKey = season to preset
    if (!force && currentKey == nextKey && currentGrading != null) return

    val dusk = preset == "evening" || preset == "night"
    val warmth = when {
      preset == "golden" -> 0.04f
      dusk -> -0.02f
      else -> 0.01f
    }
    val shadowGamma = when (preset) {
      "night" -> 0.82f
      "evening" -> 0.86f
      "golden" -> 0.90f
      else -> 0.93f
    }
    val look = when (preset) {
      "golden" -> ToneMapper.Agx.AgxLook.GOLDEN
      else -> ToneMapper.Agx.AgxLook.NONE
    }
    // Gentle filmic black lift so dark appliances & ceiling corners hold soft shadow detail instead of crushing to #000.
    val liftR = if (dusk) 0.0045f else 0.0065f
    val liftG = if (dusk) 0.0045f else 0.0062f
    val liftB = if (dusk) 0.0055f else 0.0060f

    val toneMapper = ToneMapper.Agx(look)
    val nextGrading = ColorGrading.Builder()
      .quality(ColorGrading.QualityLevel.HIGH)
      .toneMapper(toneMapper)
      .luminanceScaling(true)
      .gamutMapping(true)
      .slopeOffsetPower(
        floatArrayOf(1.0f, 1.0f, 1.0f),
        floatArrayOf(liftR, liftG, liftB),
        floatArrayOf(1.0f, 1.0f, 1.0f),
      )
      .curves(FloatArray(3) { shadowGamma }, FloatArray(3) { 0.18f }, FloatArray(3) { 1.0f })
      .whiteBalance(wbTemp * 0.60f + warmth, wbTint * 0.55f)
      .contrast(1.03f + (seasonContrast - 1.0f) * 0.35f - if (dusk) 0.04f else 0.0f)
      .vibrance(1.06f)
      .saturation(1.0f + (seasonSaturation - 1.0f) * 0.35f - if (dusk) 0.04f else 0.0f)
      .build(engine)

    val prev = currentGrading
    view.colorGrading = nextGrading
    currentGrading = nextGrading
    currentKey = nextKey
    if (prev != null) {
      engine.destroyColorGrading(prev)
      view.clearFrameHistory(engine)
    }
  }

  /** Applies soft optical Bloom & Glare around bright lamps, sconces, and sunlit highlights. */
  fun applyBloom(
    enabled: Boolean,
    fixtureGlow: Float,
    lowSun: Boolean,
    hasFixtures: Boolean,
  ) {
    view.bloomOptions = View.BloomOptions().apply {
      this.enabled = enabled
      threshold = true
      blendMode = View.BloomOptions.BlendMode.ADD
      val baseStrength = if (hasFixtures) 0.11f else 0.075f
      strength = (baseStrength + 0.09f * fixtureGlow.coerceIn(0f, 1.4f)).coerceIn(0.06f, 0.24f)
      resolution = 360
      levels = 6
      highlight = 16f
      quality = View.QualityLevel.MEDIUM
      lensFlare = enabled && (lowSun || hasFixtures)
      starburst = false
      ghostCount = 2
      ghostSpacing = 0.55f
      ghostThreshold = 4.5f
      haloThreshold = 3.2f
      haloRadius = 0.24f
      haloThickness = 0.06f
      chromaticAberration = 0.0008f
    }
  }

  /** Applies a very light, natural architectural lens vignette. */
  fun applyVignette() {
    view.vignetteOptions = View.VignetteOptions().apply {
      enabled = true
      midPoint = 0.68f
      roundness = 0.55f
      feather = 0.85f
      color = floatArrayOf(0.03f, 0.028f, 0.026f, 0.26f)
    }
  }

  fun destroy() {
    currentGrading?.let {
      engine.destroyColorGrading(it)
    }
    currentGrading = null
    currentKey = null
  }
}
