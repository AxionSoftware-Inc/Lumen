package com.example.viewer_flutter.renderer.lighting

import com.example.viewer_flutter.renderer.contracts.BounceRigCommand
import com.example.viewer_flutter.renderer.contracts.InteriorLightingProfileApi
import com.example.viewer_flutter.renderer.contracts.InteriorLightingRegime
import com.example.viewer_flutter.renderer.contracts.InteriorProfileRequest
import com.example.viewer_flutter.renderer.contracts.ResolvedInteriorLightingFrame
import com.example.viewer_flutter.renderer.contracts.WindowPortal
import com.example.viewer_flutter.renderer.contracts.WindowPortalRigCommand
import com.example.viewer_flutter.renderer.shadows.ShadowSystemModule
import kotlin.math.pow
import kotlin.math.sin

/**
 * Modular router and completely isolated lighting regime solvers.
 *
 * Each regime ([SunlitInteriorProfile], [SunlessInteriorProfile], [NightInteriorProfile])
 * owns its own exposure, IBL, bounce, AO intensity, and window-portal commands so tuning
 * sunless GI or soft sky shadows can never unintentionally affect direct sunlight or night modes.
 */
internal object InteriorLightingProfiles {
  private val sunlitProfile: InteriorLightingProfileApi = SunlitInteriorProfile()
  private val sunlessProfile: InteriorLightingProfileApi = SunlessInteriorProfile()
  private val nightProfile: InteriorLightingProfileApi = NightInteriorProfile()

  fun selectRegime(
    preset: String,
    primaryCaster: ShadowSystemModule.RealtimeShadowCaster,
    sunCastShadows: Boolean,
  ): InteriorLightingRegime = when {
    preset == "night" || preset == "evening" -> InteriorLightingRegime.NIGHT_FIXTURES
    sunCastShadows && primaryCaster == ShadowSystemModule.RealtimeShadowCaster.SUN ->
      InteriorLightingRegime.SUNLIT
    else -> InteriorLightingRegime.SUNLESS_DAYLIGHT
  }

  fun solverFor(regime: InteriorLightingRegime): InteriorLightingProfileApi = when (regime) {
    InteriorLightingRegime.SUNLIT -> sunlitProfile
    InteriorLightingRegime.SUNLESS_DAYLIGHT -> sunlessProfile
    InteriorLightingRegime.NIGHT_FIXTURES -> nightProfile
  }

  fun resolve(req: InteriorProfileRequest): ResolvedInteriorLightingFrame {
    val regime = selectRegime(
      preset = req.preset,
      primaryCaster = req.shadowPlan.primaryCaster,
      sunCastShadows = req.shadowPlan.sunCastShadows,
    )
    return solverFor(regime).resolveFrame(req)
  }

  fun computeOpenRatio(portals: List<WindowPortal>, roomFootprintArea: Float): Float =
    if (portals.isEmpty()) {
      0.25f
    } else {
      val effectiveArea = portals
        .sumOf { (it.area * (0.35f + 0.65f * it.skyVisibility)).toDouble() }
        .toFloat()
      (effectiveArea / roomFootprintArea.coerceAtLeast(6f)).coerceIn(0.08f, 0.85f)
    }

  fun resolveEnvironmentScale(
    preset: String,
    portals: List<WindowPortal>,
    roomFootprintArea: Float = 24f,
  ): Float = envScaleForPreset(preset, computeOpenRatio(portals, roomFootprintArea))

  private fun envScaleForPreset(preset: String, openRatio: Float): Float = when (preset) {
    "night" -> 0.040f + 0.028f * openRatio
    "evening" -> 0.068f + 0.062f * openRatio
    "golden" -> 0.105f + 0.130f * openRatio
    else -> 0.112f + 0.150f * openRatio
  }

  /** Solver for interiors with direct sunlight beams (`SUN` primary caster). */
  private class SunlitInteriorProfile : InteriorLightingProfileApi {
    override val regime = InteriorLightingRegime.SUNLIT

    override fun resolveFrame(req: InteriorProfileRequest): ResolvedInteriorLightingFrame {
      val openRatio = computeOpenRatio(req.portals, req.roomFootprintArea)
      val envScale = envScaleForPreset(req.preset, openRatio)
      val activeSunCov = (req.sunCoverage * req.shadowPlan.sunInteriorDirectScale).coerceIn(0.05f, 1.0f)
      val sunAdaptMix = (req.shadowPlan.sunInteriorDirectScale * (0.28f + 0.72f * req.sunCoverage.coerceIn(0f, 1f)))
        .coerceIn(0f, 1f)
      val ibl = req.rawIbl * envScale * req.hdriExposure * (1.0f - 0.58f * sunAdaptMix)
      val sunlightAdaptation = (1.0f - 0.22f * sunAdaptMix).coerceIn(0.65f, 1.0f)

      val sinAlt = sin(Math.toRadians(req.altitudeDegrees.coerceIn(5.0, 78.0))).toFloat().coerceAtLeast(0.14f)
      val lowAngleComp = (0.50f / sinAlt).coerceIn(1.0f, 2.40f)
      val sunBoost = when (req.preset) {
        "golden" -> 2.35f * lowAngleComp
        "studio" -> 1.85f * (1.0f + (lowAngleComp - 1.0f) * 0.65f)
        else -> 2.05f * lowAngleComp
      }
      val tintMix = if (req.preset == "golden") (req.shadowPlan.sunInteriorDirectScale * 0.55f).coerceIn(0f, 0.55f) else 0f
      val sunR = req.sunRgb[0] + (1.0f - req.sunRgb[0]) * tintMix
      val sunG = req.sunRgb[1] + (0.70f - req.sunRgb[1]) * tintMix
      val sunB = req.sunRgb[2] + (0.38f - req.sunRgb[2]) * tintMix

      val skyGain = if (req.preset == "studio") 1.0f else (0.06f + 0.94f * req.outdoorLight) * (1f - 0.20f * req.cloudCover)
      val baseWin = when (req.preset) {
        "golden" -> 65000f
        "studio" -> 105000f
        else -> 85000f
      }
      val winR = when (req.preset) {
        "golden" -> 0.62f
        "studio" -> 0.80f
        else -> 0.72f
      }
      val winG = when (req.preset) {
        "golden" -> 0.72f
        "studio" -> 0.90f
        else -> 0.86f
      }
      val winB = 1.0f
      val bounceG = if (req.preset == "golden") 0.84f else 0.99f
      val bounceB = if (req.preset == "golden") 0.64f else 1.0f
      val winCmd = WindowPortalRigCommand(
        standOutsideDist = 2.15f,
        horizontalAimPitchMin = -0.34f,
        horizontalAimPitchMax = -0.18f,
        windowBaseIntensity = baseWin * (if (req.preset == "studio") 1.0f else skyGain.coerceAtLeast(0.75f)),
        windowColorR = winR,
        windowColorG = winG,
        windowColorB = winB,
        wingColorR = if (req.preset == "golden") 0.74f else 0.86f,
        wingColorG = if (req.preset == "golden") 0.80f else 0.93f,
        wingColorB = 1.0f,
        keyBounceScale = (0.72f - 0.30f * activeSunCov).coerceAtLeast(0.32f),
        bounceFillR = if (req.preset == "golden") 1.0f else 0.98f,
        bounceFillG = bounceG,
        bounceFillB = bounceB,
        sunEntersPortal = true,
        sunCoverage = activeSunCov,
      )

      val daylight = ((req.altitudeDegrees + 4.0) / 28.0).coerceIn(0.0, 1.0).toFloat()
      val portalAtten = 1.0f - 0.54f * activeSunCov
      val bounceCmd = when (req.preset) {
        "golden" -> BounceRigCommand(
          neutralMixWithWhite = 0.0f,
          centerIntensity = (340f + 1100f * activeSunCov),
          floorIntensity = (400f + 2400f * activeSunCov),
          wallIntensity = if (activeSunCov > 0.08f) 1150f * activeSunCov else 0f,
          portalTotalIntensity = 9500f * portalAtten,
          portalColorR = 1.0f - 0.24f * activeSunCov,
          portalColorG = 0.84f - 0.04f * activeSunCov,
          portalColorB = 0.62f + 0.34f * activeSunCov,
          centerColorScaleR = 1.0f,
          centerColorScaleG = 0.90f,
          centerColorScaleB = 0.76f,
          floorColorScaleR = 1.0f,
          floorColorScaleG = 0.88f,
          floorColorScaleB = 0.72f - 0.08f * activeSunCov,
          fixturePoolIntensity = 80f,
        )
        "studio" -> BounceRigCommand(
          neutralMixWithWhite = 0.0f,
          centerIntensity = (380f + 780f * activeSunCov),
          floorIntensity = (440f + 1550f * activeSunCov),
          wallIntensity = if (activeSunCov > 0.08f) 780f * activeSunCov else 0f,
          portalTotalIntensity = 11500f * portalAtten,
          portalColorR = 0.96f - 0.12f * activeSunCov,
          portalColorG = 0.98f - 0.04f * activeSunCov,
          portalColorB = 1.0f,
          centerColorScaleR = 0.99f,
          centerColorScaleG = 0.99f,
          centerColorScaleB = 1.0f,
          floorColorScaleR = 1.0f,
          floorColorScaleG = 1.0f,
          floorColorScaleB = 1.0f,
          fixturePoolIntensity = 80f,
        )
        else -> {
          val gain = 0.78f + 0.35f * daylight
          BounceRigCommand(
            neutralMixWithWhite = 0.0f,
            centerIntensity = (350f + 980f * activeSunCov) * gain,
            floorIntensity = (410f + 2150f * activeSunCov) * gain,
            wallIntensity = if (activeSunCov > 0.08f) 980f * activeSunCov * gain else 0f,
            portalTotalIntensity = 10500f * (0.76f + 0.34f * daylight) * portalAtten,
            portalColorR = 0.92f - 0.14f * activeSunCov,
            portalColorG = 0.96f - 0.04f * activeSunCov,
            portalColorB = 1.0f,
            centerColorScaleR = 1.0f,
            centerColorScaleG = 1.0f,
            centerColorScaleB = 1.0f,
            floorColorScaleR = 1.0f,
            floorColorScaleG = 1.0f,
            floorColorScaleB = 1.0f,
            fixturePoolIntensity = 80f,
          )
        }
      }

      return ResolvedInteriorLightingFrame(
        regime = regime,
        environmentScale = envScale,
        effectiveIblIntensity = ibl,
        sunlightAdaptation = sunlightAdaptation,
        aoIntensity = 0.78f,
        sunDirectScale = req.shadowPlan.sunInteriorDirectScale * sunBoost,
        sunColorR = sunR,
        sunColorG = sunG,
        sunColorB = sunB,
        windowPortalCommand = winCmd,
        bounceCommand = bounceCmd,
      )
    }
  }

  /**
   * Solver for sunless daylight/overcast interiors (`WINDOW_PORTAL`): balances airy neutral sky
   * IBL, standoff exterior window portal (no doorway hotspot disc), and soft GI bounce so
   * under-furniture and contact shadows remain crisp and photographic.
   */
  private class SunlessInteriorProfile : InteriorLightingProfileApi {
    override val regime = InteriorLightingRegime.SUNLESS_DAYLIGHT

    override fun resolveFrame(req: InteriorProfileRequest): ResolvedInteriorLightingFrame {
      val openRatio = computeOpenRatio(req.portals, req.roomFootprintArea)
      val envScale = envScaleForPreset(req.preset, openRatio)
      val ibl = req.rawIbl * envScale * req.hdriExposure
      val skyGain = if (req.preset == "studio") 1.0f else (0.06f + 0.94f * req.outdoorLight) * (1f - 0.20f * req.cloudCover)
      val daylight = ((req.altitudeDegrees + 4.0) / 28.0).coerceIn(0.0, 1.0).toFloat()

      val (baseWinInt, wR, wG, wB) = when (req.preset) {
        "golden" -> floatArrayOf(880000f * skyGain.coerceAtLeast(0.72f), 0.98f, 0.89f, 0.78f)
        "studio" -> floatArrayOf(1180000f, 0.96f, 0.98f, 1.00f)
        else -> floatArrayOf(1120000f * skyGain.coerceAtLeast(0.78f), 0.94f, 0.97f, 1.00f)
      }
      // Keep directional sky portal key contrast consistent against ambient IBL regardless of
      // glass wall openRatio or HDRI brightness so heavily glazed rooms still cast soft shadows.
      val iblContrastScale = (ibl / 4500f).toDouble().pow(0.72).toFloat().coerceIn(0.84f, 1.58f)
      val winInt = baseWinInt * iblContrastScale
      val winCmd = WindowPortalRigCommand(
        standOutsideDist = 1.65f,
        horizontalAimPitchMin = -0.45f,
        horizontalAimPitchMax = -0.34f,
        windowBaseIntensity = winInt,
        windowColorR = wR,
        windowColorG = wG,
        windowColorB = wB,
        wingColorR = if (req.preset == "golden") 0.88f else 0.90f,
        wingColorG = if (req.preset == "golden") 0.84f else 0.95f,
        wingColorB = 1.0f,
        keyBounceScale = 0.56f,
        bounceFillR = if (req.preset == "golden") 1.0f else 0.98f,
        bounceFillG = if (req.preset == "golden") 0.91f else 0.99f,
        bounceFillB = if (req.preset == "golden") 0.80f else 1.0f,
        sunEntersPortal = false,
        sunCoverage = 0f,
      )

      val dayGain = 0.82f + 0.30f * daylight
      val bounceCmd = when (req.preset) {
        "golden" -> BounceRigCommand(
          neutralMixWithWhite = 0.50f,
          centerIntensity = 340f,
          floorIntensity = 250f,
          wallIntensity = 0f,
          portalTotalIntensity = 2000f,
          portalColorR = 0.98f,
          portalColorG = 0.90f,
          portalColorB = 0.80f,
          centerColorScaleR = 1.0f,
          centerColorScaleG = 0.94f,
          centerColorScaleB = 0.84f,
          floorColorScaleR = 1.0f,
          floorColorScaleG = 0.92f,
          floorColorScaleB = 0.82f,
          fixturePoolIntensity = 80f,
        )
        "studio" -> BounceRigCommand(
          neutralMixWithWhite = 0.62f,
          centerIntensity = 440f,
          floorIntensity = 310f,
          wallIntensity = 0f,
          portalTotalIntensity = 2600f,
          portalColorR = 0.96f,
          portalColorG = 0.98f,
          portalColorB = 1.0f,
          centerColorScaleR = 0.99f,
          centerColorScaleG = 0.99f,
          centerColorScaleB = 1.0f,
          floorColorScaleR = 1.0f,
          floorColorScaleG = 1.0f,
          floorColorScaleB = 1.0f,
          fixturePoolIntensity = 80f,
        )
        else -> BounceRigCommand(
          neutralMixWithWhite = 0.58f,
          centerIntensity = 420f * dayGain,
          floorIntensity = 300f * dayGain,
          wallIntensity = 0f,
          portalTotalIntensity = 2400f * (0.80f + 0.28f * daylight),
          portalColorR = 0.94f,
          portalColorG = 0.97f,
          portalColorB = 1.0f,
          centerColorScaleR = 1.0f,
          centerColorScaleG = 1.0f,
          centerColorScaleB = 1.0f,
          floorColorScaleR = 1.0f,
          floorColorScaleG = 1.0f,
          floorColorScaleB = 1.0f,
          fixturePoolIntensity = 80f,
        )
      }

      return ResolvedInteriorLightingFrame(
        regime = regime,
        environmentScale = envScale,
        effectiveIblIntensity = ibl,
        sunlightAdaptation = 1.0f,
        aoIntensity = 1.32f,
        sunDirectScale = 0f,
        sunColorR = req.sunRgb[0],
        sunColorG = req.sunRgb[1],
        sunColorB = req.sunRgb[2],
        windowPortalCommand = winCmd,
        bounceCommand = bounceCmd,
      )
    }
  }

  /** Solver for Evening Blue Hour and Night interior fixture lighting. */
  private class NightInteriorProfile : InteriorLightingProfileApi {
    override val regime = InteriorLightingRegime.NIGHT_FIXTURES

    override fun resolveFrame(req: InteriorProfileRequest): ResolvedInteriorLightingFrame {
      val openRatio = computeOpenRatio(req.portals, req.roomFootprintArea)
      val envScale = envScaleForPreset(req.preset, openRatio)
      val ibl = req.rawIbl * envScale * req.hdriExposure
      val isNight = req.preset == "night"
      val w = req.lampWarmth.coerceIn(0f, 1f)
      val scale = req.lampIntensity.coerceIn(0f, 2.2f)
      val warmR = 1.0f
      val warmG = 0.86f - 0.16f * w
      val warmB = 0.66f - 0.32f * w

      val winCmd = WindowPortalRigCommand(
        standOutsideDist = 2.15f,
        horizontalAimPitchMin = -0.34f,
        horizontalAimPitchMax = -0.18f,
        windowBaseIntensity = if (isNight) {
          if (req.hasDedicatedFixtureRig) 10500f else 18000f
        } else {
          if (req.hasDedicatedFixtureRig) 25000f else 38000f
        },
        windowColorR = if (isNight) 0.28f else 0.38f,
        windowColorG = if (isNight) 0.48f else 0.58f,
        windowColorB = if (isNight) 0.96f else 1.0f,
        wingColorR = if (isNight) 0.24f else 0.30f,
        wingColorG = if (isNight) 0.42f else 0.50f,
        wingColorB = if (isNight) 0.94f else 1.0f,
        keyBounceScale = if (req.hasDedicatedFixtureRig) (if (isNight) 0.015f else 0.025f) else 1.0f,
        bounceFillR = 0.90f + 0.10f * w,
        bounceFillG = 0.94f - 0.22f * w,
        bounceFillB = 1.00f - 0.58f * w,
        sunEntersPortal = false,
        sunCoverage = 0f,
      )

      val centerScale = if (req.hasDedicatedFixtureRig) (if (isNight) 0.05f else 0.06f) else 1.0f
      val floorScale = if (req.hasDedicatedFixtureRig) (if (isNight) 0.13f else 0.14f) else 1.0f
      val bounceCmd = BounceRigCommand(
        neutralMixWithWhite = 0.0f,
        centerIntensity = (if (isNight) 3400f else 3800f) * scale * centerScale,
        floorIntensity = (if (isNight) 1400f else 1800f) * scale * floorScale,
        wallIntensity = 0f,
        portalTotalIntensity = if (isNight) {
          if (req.hasDedicatedFixtureRig) 2500f else 5500f
        } else {
          if (req.hasDedicatedFixtureRig) 7000f else 14000f
        },
        portalColorR = if (isNight) 0.28f else 0.42f,
        portalColorG = if (isNight) 0.48f else 0.62f,
        portalColorB = if (isNight) 0.96f else 1.0f,
        centerColorScaleR = warmR,
        centerColorScaleG = warmG,
        centerColorScaleB = warmB,
        floorColorScaleR = 1.0f,
        floorColorScaleG = if (isNight) 0.86f else 0.90f,
        floorColorScaleB = if (isNight) 0.74f else 0.78f,
        fixturePoolIntensity = if (req.hasDedicatedFixtureRig) 0f else if (isNight) 23000f * scale else 19000f * scale,
      )

      return ResolvedInteriorLightingFrame(
        regime = regime,
        environmentScale = envScale,
        effectiveIblIntensity = ibl,
        sunlightAdaptation = 1.0f,
        aoIntensity = 1.15f,
        sunDirectScale = 0f,
        sunColorR = req.sunRgb[0],
        sunColorG = req.sunRgb[1],
        sunColorB = req.sunRgb[2],
        windowPortalCommand = winCmd,
        bounceCommand = bounceCmd,
      )
    }
  }
}
