package com.example.viewer_flutter.renderer.postprocess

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
  private var currentKey: String? = null
  private var currentBloomKey: String = ""

  /** Installs initial color grading (original ACES for exterior, lifted AgX for interior) and camera vignette. */
  fun installInitial(isExterior: Boolean) {
    applyVignette(isExterior)
    applyColorGrading(
      preset = "daylight",
      season = "summer",
      wbTemp = 0.04f,
      wbTint = 0.0f,
      seasonContrast = 1.12f,
      seasonSaturation = 1.10f,
      isExterior = isExterior,
      force = true,
    )
  }

  /** Builds and applies exterior ACES or interior Corona-style AgX ColorGrading. */
  fun applyColorGrading(
    preset: String,
    season: String,
    wbTemp: Float,
    wbTint: Float,
    seasonContrast: Float,
    seasonSaturation: Float,
    isExterior: Boolean = true,
    force: Boolean = false,
  ) {
    val nextKey = "$isExterior|$season|$preset|${(wbTemp * 1000f).toInt()}|" +
      "${(wbTint * 1000f).toInt()}|${(seasonContrast * 1000f).toInt()}|${(seasonSaturation * 1000f).toInt()}"
    if (!force && currentKey == nextKey && currentGrading != null) return

    val dusk = preset == "evening" || preset == "night"
    val nextGrading = if (isExterior) {
      val warmth = when {
        preset == "golden" -> 0.035f
        dusk -> -0.025f
        else -> 0.0f
      }
      val shadowGamma = when (preset) {
        "night" -> 0.78f
        "evening" -> 0.85f
        "golden" -> 0.92f
        else -> 1.0f
      }
      val shadowLift = if (dusk) 0.0024f else 0.0036f
      ColorGrading.Builder()
        .toneMapping(ColorGrading.ToneMapping.ACES)
        .slopeOffsetPower(
          floatArrayOf(1.0f, 1.0f, 1.0f),
          floatArrayOf(shadowLift, shadowLift, shadowLift + 0.0002f),
          floatArrayOf(1.0f, 1.0f, 1.0f),
        )
        .curves(FloatArray(3) { shadowGamma }, FloatArray(3) { 0.18f }, FloatArray(3) { 1.0f })
        .whiteBalance(wbTemp * 0.65f + warmth, wbTint * 0.60f)
        .contrast(1.0f + (seasonContrast - 1.0f) * 0.32f - if (dusk) 0.075f else 0.0f)
        .saturation(1.0f + (seasonSaturation - 1.0f) * 0.40f - if (dusk) 0.05f else 0.02f)
        .build(engine)
    } else {
      val warmth = when {
        preset == "golden" -> 0.030f
        dusk -> -0.025f
        preset == "studio" -> -0.024f
        else -> -0.016f
      }
      val shadowGamma = when {
        preset == "night" -> 0.90f
        preset == "evening" -> 0.93f
        preset == "golden" -> 0.97f
        // Lift the interior mid/shadow range so dark floors retain texture and a
        // white wall corner gets a natural luminance gradient instead of a flat
        // white face beside a crushed-black seam.
        else -> 0.96f
      }
      val look = when (preset) {
        "golden" -> ToneMapper.Agx.AgxLook.GOLDEN
        else -> ToneMapper.Agx.AgxLook.NONE
      }
      val liftR = if (dusk) 0.00035f else 0.0011f
      val liftG = if (dusk) 0.00035f else 0.0011f
      val liftB = if (dusk) 0.00040f else 0.0012f
      ColorGrading.Builder()
        .quality(ColorGrading.QualityLevel.HIGH)
        .toneMapper(ToneMapper.Agx(look))
        .luminanceScaling(true)
        .gamutMapping(true)
        .slopeOffsetPower(
          floatArrayOf(1.0f, 1.0f, 1.0f),
          floatArrayOf(liftR, liftG, liftB),
          floatArrayOf(1.0f, 1.0f, 1.0f),
        )
        .curves(FloatArray(3) { shadowGamma }, FloatArray(3) { 0.18f }, FloatArray(3) { 1.0f })
        .whiteBalance(wbTemp * 0.35f + warmth, wbTint * 0.35f)
        .contrast(1.07f + (seasonContrast - 1.0f) * 0.14f - if (dusk) 0.03f else 0.0f)
        .vibrance(1.03f)
        .saturation(1.0f + (seasonSaturation - 1.0f) * 0.16f - if (dusk) 0.03f else 0.0f)
        .build(engine)
    }

    val prev = currentGrading
    view.colorGrading = nextGrading
    currentGrading = nextGrading
    currentKey = nextKey
    if (prev != null) {
      engine.destroyColorGrading(prev)
      view.clearFrameHistory(engine)
    }
  }

  /** Applies original subtle exterior bloom or interior optical Bloom & Glare. */
  fun applyBloom(
    enabled: Boolean,
    fixtureGlow: Float,
    lowSun: Boolean,
    hasFixtures: Boolean,
    isExterior: Boolean = true,
    studioExport: Boolean = false,
  ) {
    val bloomKey = "$isExterior|$enabled|$lowSun|$hasFixtures|${(fixtureGlow * 100).toInt()}|$studioExport"
    if (bloomKey == currentBloomKey) return
    currentBloomKey = bloomKey
    view.bloomOptions = View.BloomOptions().apply {
      if (isExterior) {
        this.enabled = enabled && (lowSun || fixtureGlow > 0.02f)
        threshold = true
        blendMode = View.BloomOptions.BlendMode.ADD
        strength = 0.08f + 0.10f * fixtureGlow.coerceIn(0f, 1.4f)
        resolution = if (studioExport) 384 else 256
        levels = if (studioExport) 5 else 3
        quality = if (studioExport) View.QualityLevel.HIGH else View.QualityLevel.LOW
        highlight = 24f
        haloThickness = 0.07f
        chromaticAberration = 0.001f
      } else {
        this.enabled = enabled
        threshold = true
        blendMode = View.BloomOptions.BlendMode.ADD
        val activeGlow = lowSun || fixtureGlow > 0.08f
        val baseStrength = if (!activeGlow) 0.055f else if (hasFixtures) 0.10f else 0.070f
        strength = (baseStrength + 0.09f * fixtureGlow.coerceIn(0f, 1.4f)).coerceIn(0.050f, 0.22f)
        resolution = if (studioExport) 384 else 256
        levels = if (studioExport) 5 else 4
        highlight = 22f
        quality = if (studioExport) View.QualityLevel.HIGH else View.QualityLevel.LOW
        lensFlare = false
        starburst = false
        ghostCount = 2
        ghostSpacing = 0.55f
        ghostThreshold = 5.5f
        haloThreshold = if (activeGlow) 3.4f else 3.2f
        haloRadius = 0.24f
        haloThickness = 0.06f
        chromaticAberration = 0.0008f
      }
    }
  }

  /** Applies exterior original light vignette or interior architectural framing vignette. */
  fun applyVignette(isExterior: Boolean = true) {
    view.vignetteOptions = View.VignetteOptions().apply {
      enabled = true
      if (isExterior) {
        midPoint = 0.78f
        roundness = 0.46f
        feather = 0.90f
      } else {
        midPoint = 0.84f
        roundness = 0.55f
        feather = 0.90f
        color = floatArrayOf(0.02f, 0.02f, 0.024f, 0.06f)
      }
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
