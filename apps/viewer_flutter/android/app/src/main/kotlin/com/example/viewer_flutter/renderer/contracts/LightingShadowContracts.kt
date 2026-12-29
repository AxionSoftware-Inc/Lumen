package com.example.viewer_flutter.renderer.contracts

import com.example.viewer_flutter.renderer.shadows.ShadowSystemModule

/** Lighting regime selected independently from shadow casting and post-processing. */
internal enum class InteriorLightingRegime {
  SUNLIT,
  SUNLESS_DAYLIGHT,
  NIGHT_FIXTURES,
}

/** Input snapshot consumed by [InteriorLightingProfileApi] without mutating global renderer state. */
internal data class InteriorProfileRequest(
  val preset: String,
  val altitudeDegrees: Double,
  val cloudCover: Float,
  val outdoorLight: Float,
  val rawIbl: Float,
  val hdriExposure: Float,
  val sunIntensity: Float,
  val sunRgb: FloatArray,
  val sunDir: FloatArray,
  val portals: List<WindowPortal>,
  val roomFootprintArea: Float,
  val shadowPlan: ShadowSystemModule.ShadowPlan,
  val sunCoverage: Float,
  val hasDedicatedFixtureRig: Boolean,
  val lampIntensity: Float,
  val lampWarmth: Float,
)

/** Isolated command payload for [InteriorLightRig] window portal & ceiling fill lights. */
internal data class WindowPortalRigCommand(
  val standOutsideDist: Float,
  val horizontalAimPitchMin: Float,
  val horizontalAimPitchMax: Float,
  val windowBaseIntensity: Float,
  val windowColorR: Float,
  val windowColorG: Float,
  val windowColorB: Float,
  val wingColorR: Float,
  val wingColorG: Float,
  val wingColorB: Float,
  val keyBounceScale: Float,
  val bounceFillR: Float,
  val bounceFillG: Float,
  val bounceFillB: Float,
  val sunEntersPortal: Boolean,
  val sunCoverage: Float,
)

/** Isolated command payload for [VisualizationBounceRig] spatial GI bounce and shadowless portals. */
internal data class BounceRigCommand(
  val neutralMixWithWhite: Float,
  val centerIntensity: Float,
  val floorIntensity: Float,
  val wallIntensity: Float,
  val portalTotalIntensity: Float,
  val portalColorR: Float,
  val portalColorG: Float,
  val portalColorB: Float,
  val centerColorScaleR: Float,
  val centerColorScaleG: Float,
  val centerColorScaleB: Float,
  val floorColorScaleR: Float,
  val floorColorScaleG: Float,
  val floorColorScaleB: Float,
  val fixturePoolIntensity: Float,
)

/** Complete immutable output of an isolated lighting regime solver. */
internal data class ResolvedInteriorLightingFrame(
  val regime: InteriorLightingRegime,
  val environmentScale: Float,
  val effectiveIblIntensity: Float,
  val sunlightAdaptation: Float,
  val aoIntensity: Float,
  val sunDirectScale: Float,
  val sunColorR: Float,
  val sunColorG: Float,
  val sunColorB: Float,
  val windowPortalCommand: WindowPortalRigCommand,
  val bounceCommand: BounceRigCommand,
)

/**
 * Contract between the shadow policy engine and callers ([SceneLightingDirector]),
 * keeping real-time DPCF/SSCT and cached 3D ambient masks behind one API boundary.
 */
internal interface ShadowEngineApi {
  fun resolvePlan(ctx: ShadowSystemModule.ShadowSceneContext): ShadowSystemModule.ShadowPlan
  fun notifyPrimaryCaster(caster: ShadowSystemModule.RealtimeShadowCaster)
  fun syncViewSoftShadows(
    view: com.google.android.filament.View,
    isExterior: Boolean,
    studioQuality: Int,
    motionTier: Boolean,
  )
}

/**
 * Independent lighting regime API: sunlit, sunless daylight, and night/evening regimes
 * implement separate pure solvers so tuning one cannot alter any other regime.
 */
internal interface InteriorLightingProfileApi {
  val regime: InteriorLightingRegime
  fun resolveFrame(req: InteriorProfileRequest): ResolvedInteriorLightingFrame
}
