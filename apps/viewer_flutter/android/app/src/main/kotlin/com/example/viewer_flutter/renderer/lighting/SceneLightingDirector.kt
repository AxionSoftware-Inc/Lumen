package com.example.viewer_flutter.renderer.lighting

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import com.example.viewer_flutter.renderer.city.VisualizationBackgroundCity
import com.example.viewer_flutter.renderer.contracts.InteriorLightSpec
import com.example.viewer_flutter.renderer.contracts.InteriorProfileRequest
import com.example.viewer_flutter.renderer.contracts.ResolvedInteriorLightingFrame
import com.example.viewer_flutter.renderer.contracts.ShadowEngineApi
import com.example.viewer_flutter.renderer.contracts.VisualizationCameraPose
import com.example.viewer_flutter.renderer.contracts.WindowPortal
import com.example.viewer_flutter.renderer.environment.VisualizationEnvironment
import com.example.viewer_flutter.renderer.environment.VisualizationWaterReflection
import com.example.viewer_flutter.renderer.geometry.InteriorRoomBoundsAnalyzer
import com.example.viewer_flutter.renderer.geometry.TexturedGltfAsset
import com.example.viewer_flutter.renderer.postprocess.VisualizationPostProcessing
import com.example.viewer_flutter.renderer.shadows.InteriorEnclosureEstimator
import com.example.viewer_flutter.renderer.shadows.ShadowSystemModule
import com.google.android.filament.Box
import com.google.android.filament.Camera
import com.google.android.filament.Engine
import com.google.android.filament.IndirectLight
import com.google.android.filament.Scene
import com.google.android.filament.Texture
import com.google.android.filament.View
import com.google.android.filament.utils.KTX1Loader
import java.nio.ByteBuffer
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin

/**
 * Owns all scene lighting, Filament sun light, IBL, GTAO, bloom, color grading,
 * SSR, and interior GI/shadow coordination so [VisualizationSampleView] remains
 * a thin platform-view shell.
 */
internal class SceneLightingDirector(
  context: Context,
  private val engine: Engine,
  private val scene: Scene,
  private val view: View,
  private val camera: Camera,
  sceneKey: String,
  private val isExterior: Boolean,
  private val isCity: Boolean,
  private val requestRender: () -> Unit,
  private val setSettleFrames: (Int) -> Unit,
  private val sampleProvider: () -> TexturedGltfAsset?,
  private val exteriorEnvironmentProvider: () -> VisualizationEnvironment?,
  private val backgroundCityProvider: () -> VisualizationBackgroundCity?,
  private val waterReflectionProvider: () -> VisualizationWaterReflection?,
  private val baseSceneDistanceProvider: () -> Double,
  private val isInteractingOrPresenting: () -> Boolean,
  private val onInteriorLightsChanged: (Map<String, Any?>) -> Unit = {},
) {
  private val sunController = SunLightController(engine, scene, isExterior)
  private var ibl: IndirectLight? = null
  private var iblTexture: Texture? = null
  private var environmentAssetReader: ((String) -> ByteBuffer)? = null
  private var activeHdriId: String = VisualizationHdriCatalog.PROCEDURAL_ID
  private val mainHandler by lazy { Looper.getMainLooper()?.let(::Handler) }
  private var pendingMaterialRefresh: Runnable? = null
  private var destroyed = false
  private val buildingLighting = VisualizationBuildingLighting()
  private val lightingAnimator = VisualizationLightingAnimator()
  private val globalIllumination = VisualizationGlobalIllumination(engine, scene)
  private val bounceRig = VisualizationBounceRig(engine, scene)
  private val postProcessing = VisualizationPostProcessing(engine, view)
  private val shadowModule = ShadowSystemModule(engine, scene, requestRender)
  private val shadowApi: ShadowEngineApi = shadowModule
  private val interiorLightRig = InteriorLightRig(engine, scene)
  private val interiorGi = InteriorGiCoordinator(engine, globalIllumination, bounceRig, shadowModule)
  private var importedInteriorLights: List<InteriorLightSpec> = emptyList()
  private var lastPublishedLightSignature: Int = -1
  val artificialLights = InteriorArtificialLightSystem(context, engine, scene, sceneKey) {
    onArtificialLightsChanged()
  }

  private fun publishInteriorLightsSnapshot() {
    lastPublishedLightSignature =
      artificialLights.activeFixturePositions.size * 31 + artificialLights.activeShadowCasterCount
    onInteriorLightsChanged(artificialLights.getSnapshot())
  }

  fun setImportedInteriorLights(lights: List<InteriorLightSpec>) {
    importedInteriorLights = lights
  }

  private fun onArtificialLightsChanged() {
    if (isExterior) return
    shadowModule.invalidateCache()
    sampleProvider()?.takeUnless { it.isLoading }?.let { loaded ->
      syncInteriorGiAndShadows(loaded, forceRebake = true)
    }
    publishInteriorLightsSnapshot()
    setSettleFrames(4)
    requestRender()
  }

  private var activeShadowCaster = ShadowSystemModule.RealtimeShadowCaster.NONE
  private var lastCachePolicy = ShadowSystemModule.resolveShadowPlan(
    ShadowSystemModule.ShadowSceneContext(
      isExterior = isExterior,
      preset = "daylight",
      altitudeDegrees = 26.0,
      cloudCover = 0.45f,
      hasPortals = false,
      primaryPortalSkyVis = 1.0f,
      maxPortalSunDot = 0.5f,
    ),
  ).cachePolicy
  private var lastLoggedShadowSummary = ""

  private var lowSun = false
  private var aoRadius = 0.25f
  private var exteriorBaseAoRadius = 0.25f
  private var aoIntensity = 0.95f
  private var interiorFloorY = 0f
  private var interiorCeilingY = 3.0f
  private var interiorEnvelopeBounds: Box? = null
  private var lastLightingPreset = "daylight"
  private var exteriorRoomEnclosure = 0f
  private var targetInteriorBlend = if (isExterior) 0f else 1f
  private var smoothInteriorBlend = if (isExterior) 0f else 1f
  private var lastBlendFrameNanos = 0L
  private var universalInteriorGrading = !isExterior
  private var universalUseInteriorSh = !isExterior
  private var universalRoomBox: InteriorEnclosureEstimator.RoomBox? = null
  private var universalPortals: List<WindowPortal> = emptyList()
  private var lastExteriorIblUnattenuated = 55000f
  private var lastSunRgb = floatArrayOf(1f, 0.96f, 0.90f)
  private var lastSunStrength = 1.0f
  private var lastSkyStrength = 1.0f
  private var fixtureGlow = 0f
  private var wasMotionInteractive = false
  private var lastCameraFocus: FloatArray? = null
  private var lastCacheFocus: FloatArray? = null
  private var lastCacheFocusDistance: Double = 10.0
  private var lastCameraFocusDistance: Double = 10.0
  private var clayMode: Boolean = false

  private fun computeInteriorSceneScale(bounds: Box? = interiorEnvelopeBounds ?: sampleProvider()?.bounds): Float {
    val fullBox = sampleProvider()?.bounds ?: bounds ?: return 1.0f
    val half = fullBox.halfExtent
    val sx = half[0] * 2.0f
    val sy = half[1] * 2.0f
    val sz = half[2] * 2.0f
    return if (sx > 36.0f && sz > 36.0f && sy > 15.0f) {
      (min(sx, sz) / 14.0f).coerceIn(2.0f, 4.5f)
    } else if (sy > 7.5f && min(sx, sz) > 20.0f) {
      (sy / 5.5f).coerceIn(1.0f, 10.0f)
    } else {
      1.0f
    }
  }

  var lightingPreview = false
    private set

  val interiorWindowAngle: Double
    get() = interiorGi.windowAngle

  val resolvedInteriorFloorY: Float
    get() = interiorFloorY

  val resolvedInteriorCeilingY: Float
    get() = interiorCeilingY

  val resolvedInteriorEnvelopeBounds: Box?
    get() = interiorEnvelopeBounds

  fun initializeView() {
    postProcessing.installInitial(isExterior)
    updateBloom()
    shadowModule.applyViewSoftShadows(view, contactHardening = true, isExterior = isExterior)
    globalIllumination.applyGtao(
      view = view,
      enabled = true,
      radius = aoRadius,
      intensity = aoIntensity,
      sunDirection = sunController.direction,
      sceneDistance = baseSceneDistanceProvider(),
      isExterior = isExterior,
      motionTier = false,
    )
    view.setShadowingEnabled(true)
    setScreenSpaceReflections(isExterior)
  }

  fun loadInitialEnvironmentLight(readAsset: (String) -> ByteBuffer): Float {
    environmentAssetReader = readAsset
    // Use the clean outdoor daylight sky/horizon IBL so water and glass skyscrapers
    // reflect natural sky and clouds instead of a closed courtyard facade.
    val daylight = KTX1Loader.createIndirectLight(
      engine,
      readAsset(checkNotNull(VisualizationHdriCatalog.find("daylight_hdr")).iblAsset),
    )
    ibl = daylight.indirectLight
    iblTexture = daylight.cubemap
    val initialIblIntensity = if (isExterior) 55000f else 4200f
    val giLight = globalIllumination.updateIndirectLight(
      reflectionCubemap = iblTexture,
      intensity = initialIblIntensity,
      sunDirection = sunController.direction,
      altitudeDegrees = 38.0,
      preset = "day",
      season = "summer",
      skyWarmth = 0.50f,
      skyTint = "natural",
      isExterior = isExterior,
      forceRebuild = true,
    )
    if (giLight != null) {
      ibl?.let { engine.destroyIndirectLight(it) }
      ibl = null
    } else {
      ibl?.intensity = initialIblIntensity
      scene.indirectLight = ibl
    }
    return initialIblIntensity
  }

  /** Changes the reflection / IBL source while preserving the current sun and grading state. */
  fun setHdri(id: String): Boolean {
    if (id != VisualizationHdriCatalog.PROCEDURAL_ID && VisualizationHdriCatalog.find(id) == null) {
      return false
    }
    if (id == activeHdriId) return true
    val reader = environmentAssetReader ?: return false
    val target = if (id == VisualizationHdriCatalog.PROCEDURAL_ID) {
      VisualizationHdriCatalog.find("daylight_hdr")
    } else {
      VisualizationHdriCatalog.find(id)
    } ?: return false
    val next = runCatching {
      KTX1Loader.createIndirectLight(engine, reader(target.iblAsset))
    }.getOrElse {
      Log.w("LumenSample", "Could not load HDRI ${target.id}", it)
      return false
    }

    iblTexture?.let(engine::destroyTexture)
    ibl?.let(engine::destroyIndirectLight)
    ibl = next.indirectLight
    iblTexture = next.cubemap
    scene.indirectLight = ibl
    activeHdriId = id
    globalIllumination.invalidateIndirectLight()
    lightingAnimator.currentState()?.let { renderLightingState(it, interactive = false) }
    return true
  }

  fun activeHdri(): String = activeHdriId

  fun computeRoomBoundsIfInterior(asset: TexturedGltfAsset, rawBounds: Box): Box {
    if (isExterior) return rawBounds
    val result = InteriorRoomBoundsAnalyzer.computeRoomBounds(engine, asset, rawBounds)
    interiorFloorY = result.floorY
    interiorCeilingY = result.ceilingY
    interiorEnvelopeBounds = result.envelopeBounds
    return result.bounds
  }

  fun configureAoForBounds(half: FloatArray) {
    // Ground columns, furniture legs, full dining tables, and wall-ceiling coves cleanly.
    val scale = if (isExterior) 1.0f else computeInteriorSceneScale()
    exteriorBaseAoRadius = (half[1] * 0.085f).coerceIn(0.18f, 2.5f)
    aoRadius = if (isExterior) {
      exteriorBaseAoRadius
    } else {
      // Interior GTAO is a local contact effect. A room-sized radius makes wall/ceiling
      // corners read as black holes, especially in compact rooms where the old 0.86 m
      // minimum covered most of the room. Keep the radius physical and bounded; direct
      // lights, portal shadows, and the baked GI cache still provide the larger-scale tone.
      (half[1] * 0.28f).coerceIn(0.28f, 0.60f)
    }
    aoIntensity = if (isExterior) 0.76f else 0.78f
    globalIllumination.applyGtao(
      view = view,
      enabled = true,
      radius = aoRadius,
      intensity = effectiveAoIntensity(),
      sunDirection = sunController.direction,
      sceneDistance = baseSceneDistanceProvider(),
      isExterior = isExterior,
      sceneScale = scale,
      clayMode = clayMode,
    )
  }

  private var profileAoIntensity: Float = 0.94f

  private fun effectiveAoIntensity(): Float =
    if (!isExterior) {
      if (clayMode) (profileAoIntensity * 1.22f).coerceAtMost(1.85f) else profileAoIntensity
    } else {
      aoIntensity
    }

  fun setupInteriorLighting(
    asset: TexturedGltfAsset,
    center: FloatArray,
    half: FloatArray,
    initialIblIntensity: Float,
  ): Double {
    val env = interiorEnvelopeBounds
    val pCenter = env?.center ?: center
    val pHalf = env?.halfExtent ?: half
    val windowAngle = InteriorRoomBoundsAnalyzer.computeWindowAngle(engine, asset, pCenter)
    val portals = interiorGi.detectPortals(asset, pCenter, pHalf, windowAngle, interiorFloorY, interiorCeilingY)
    // Use a room-oriented prefiltered interior cubemap so kettles, appliances, and floors
    // reflect warm room walls and daylight windows rather than an outdoor sky dome.
    rebuildInteriorIbl(
      floorRgb = null,
      wallRgb = null,
      intensity = initialIblIntensity,
      altitude = 38.0,
      preset = "day",
    )
    interiorLightRig.install(
      center = pCenter,
      half = pHalf,
      floorY = interiorFloorY,
      ceilingYBound = interiorCeilingY,
      windowAngle = windowAngle,
      portals = portals,
      occupiedCenter = center,
      occupiedHalf = half,
      asset = asset,
      allBuildingPortals = interiorGi.allPortals,
    )
    artificialLights.configureRoom(pCenter, pHalf, interiorFloorY, interiorCeilingY)
    bounceRig.install(
      center = pCenter,
      half = pHalf,
      windowYaw = windowAngle,
      fixturePositions = asset.interiorFixturePositions,
      portals = portals,
    )
    return windowAngle
  }

  fun createSun() {
    sunController.install(baseSceneDistanceProvider())
  }

  fun applyInitialLighting() {
    // For interiors, align initial sun azimuth with the detected window (+14° diagonal slant)
    // at 26° altitude so sunlight streams directly through the window into the room.
    val initAzimuth = if (isExterior) 248.0 else (Math.toDegrees(interiorGi.windowAngle) + 14.0)
    val initAltitude = if (isExterior) 16.0 else 26.0
    applyLighting("daylight", "summer", initAzimuth, initAltitude, 0.0, false)
  }

  fun getSunAngles(): Map<String, Double>? = lightingAnimator.currentState()?.let {
    mapOf("azimuth" to ((it.azimuthDegrees % 360 + 360) % 360), "altitude" to it.altitudeDegrees)
  }

  fun configureBuildingLights(density: Float?, intensity: Float?, warmth: Float?) {
    if (density != null || intensity != null || warmth != null) {
      buildingLighting.configure(
        density = density ?: buildingLighting.density,
        intensity = intensity ?: buildingLighting.intensity,
        warmth = warmth ?: buildingLighting.warmth,
      )
    }
  }

  fun applyLighting(
    preset: String,
    season: String,
    azimuthDegrees: Double,
    altitudeDegrees: Double,
    exposureBias: Double,
    reBakeShadows: Boolean,
    cloudCover: Float = 0.45f,
    skyHaze: Float = 0.40f,
    skyWarmth: Float = 0.50f,
    skyTint: String = "natural",
    interactive: Boolean = false,
    animate: Boolean = false,
  ) {
    val nextState = VisualizationLightingAnimator.resolveState(
      preset = preset,
      season = season,
      azimuthDegrees = azimuthDegrees,
      altitudeDegrees = altitudeDegrees,
      exposureBias = exposureBias,
      reBakeShadows = reBakeShadows,
      cloudCover = cloudCover,
      skyHaze = skyHaze,
      skyWarmth = skyWarmth,
      skyTint = skyTint,
      hasExteriorEnv = exteriorEnvironmentProvider() != null,
    )
    if (animate && !interactive) {
      if (lightingAnimator.animateTo(nextState)) {
        requestRender()
        return
      }
    } else {
      lightingAnimator.snapTo(nextState)
    }
    renderLightingState(nextState, interactive = interactive)
  }

  fun renderLightingState(
    state: VisualizationLightingAnimator.LightingState,
    interactive: Boolean,
    suppressRebake: Boolean = false,
  ) {
    val preset = state.preset
    lastLightingPreset = preset
    val season = state.season
    val azimuthDegrees = state.azimuthDegrees
    val altitude = state.altitudeDegrees
    val exposureBias = state.exposureBias
    val cloudCover = state.cloudCover
    val skyHaze = state.skyHaze
    val skyWarmth = state.skyWarmth
    val skyTint = state.skyTint

    val previewChanged = lightingPreview != interactive
    lightingPreview = interactive
    val azRad = Math.toRadians(azimuthDegrees)
    val altRad = Math.toRadians(altitude)
    val cosAlt = cos(altRad)
    val dx = -(cosAlt * cos(azRad)).toFloat()
    val dy = -sin(altRad).toFloat()
    val dz = -(cosAlt * sin(azRad)).toFloat()

    val grading = AtmosphereFogController.seasonGrading(season)
    val sunR = state.sunR
    val sunG = state.sunG
    val sunB = state.sunB
    val exteriorEnv = exteriorEnvironmentProvider()
    val outdoorLight = VisualizationLightingAnimator.outdoorLightFactor(altitude, exteriorEnv != null)
    val sunIntensity = VisualizationLightingAnimator.sunIntensityFor(state, exteriorEnv != null)
    val envFootprint = interiorEnvelopeBounds?.let {
      (it.halfExtent[0] * 2f * it.halfExtent[2] * 2f).coerceAtLeast(6f)
    } ?: universalRoomBox?.footprintArea ?: 24f
    val activePortals = if (isExterior) universalPortals else interiorGi.portals
    val resolvedIntEnvScale = resolveInteriorEnvironmentScale(preset, activePortals, envFootprint)
    val universalParams = UniversalLightingBlend.resolveParams(
      preset = preset,
      altitudeDegrees = altitude,
      isExterior = isExterior,
      blend = smoothInteriorBlend,
      previousInteriorGrading = universalInteriorGrading,
      exteriorAoRadius = exteriorBaseAoRadius,
      interiorAoRadius = 0.34f,
      exteriorEnvScale = 1.0f,
      interiorEnvScale = resolvedIntEnvScale,
    )
    val prevShMode = universalUseInteriorSh
    val prevGradingMode = universalInteriorGrading
    universalUseInteriorSh = universalParams.useInteriorSh
    universalInteriorGrading = universalParams.useInteriorColorGrading
    val shOrGradingChanged = prevShMode != universalUseInteriorSh || prevGradingMode != universalInteriorGrading
    aoRadius = if (isExterior) universalParams.aoRadius else aoRadius
    val environmentScale = universalParams.environmentScale
    val nightBounceFloor = if ((!isExterior || universalParams.useInteriorSh) && (preset == "night" || preset == "evening")) 0.22f else 0.14f
    val rawIbl = state.iblBaseIntensity * state.seasonIblScale * (nightBounceFloor + (1.0f - nightBounceFloor) * outdoorLight)
    if (isExterior) lastExteriorIblUnattenuated = rawIbl
    val hdriExposure = if (activeHdriId == VisualizationHdriCatalog.PROCEDURAL_ID) {
      1.0f
    } else if (isExterior) {
      1.15f
    } else {
      2.40f
    }
    val iblIntensity = rawIbl * environmentScale * hdriExposure
    val baseSensitivity = state.baseSensitivity
    fixtureGlow = state.fixtureGlowTarget
    lowSun = altitude in 0.0..20.0 && preset != "night" && cloudCover < .85f
    buildingLighting.setTargetGlow(fixtureGlow * 2.35f)
    val lightVals = buildingLighting.uniformValues()
    val sample = sampleProvider()
    val backgroundCity = backgroundCityProvider()
    sample?.setBuildingLighting(lightVals)
    backgroundCity?.setBuildingLighting(lightVals)
    backgroundCity?.setStreetLightGlow(fixtureGlow)
    exteriorEnv?.updateStreetLights(fixtureGlow)
    updateBloom()
    if (buildingLighting.isAnimating) requestRender()

    val sunReachesInteriorNow: Boolean
    val interiorSunCoverage: Float
    if (!isExterior) {
      val sunDir = floatArrayOf(dx, dy, dz)
      interiorLightRig.evaluateSunCoupling(dx, dy, dz)
      interiorSunCoverage = interiorGi.sunCoverage(sunDir)
      val sceneScale = computeInteriorSceneScale(sample?.bounds)
      val env = interiorEnvelopeBounds ?: sample?.bounds
      val spanRoom = env?.let { max(it.halfExtent[0], it.halfExtent[2]) * 1.35f } ?: 7.0f
      val zoneRadius = max(6.5f * sceneScale, min(spanRoom, 28.0f * sceneScale))
      sunReachesInteriorNow = interiorGi.sunReachesCameraZone(sunDir, lastCameraFocus, zoneRadius)
    } else {
      interiorSunCoverage = if (universalPortals.isEmpty()) {
        0.35f
      } else {
        universalPortals.maxOf { p ->
          ((dx * p.inwardNormal[0] + dy * p.inwardNormal[1] + dz * p.inwardNormal[2]) * p.skyVisibility)
        }.coerceIn(0f, 1f)
      }
      sunReachesInteriorNow = true
    }
    val shadowPlan = shadowApi.resolvePlan(
      ShadowSystemModule.ShadowSceneContext(
        isExterior = isExterior,
        preset = preset,
        altitudeDegrees = altitude,
        cloudCover = cloudCover,
        hasPortals = !isExterior && interiorLightRig.hasPortals,
        primaryPortalSkyVis = interiorLightRig.primaryPortalSkyVis,
        maxPortalSunDot = interiorLightRig.maxPortalSunDot,
        previousCaster = activeShadowCaster,
        motionTier = isInteractingOrPresenting() && studioExportQuality == 0,
        studioQuality = studioExportQuality,
        baseSceneDistance = baseSceneDistanceProvider(),
        aoEnabled = !lightingPreview,
        sunReachesInterior = sunReachesInteriorNow,
        clayMode = clayMode,
      ),
    )
    val casterChanged = activeShadowCaster != shadowPlan.primaryCaster
    activeShadowCaster = shadowPlan.primaryCaster
    shadowApi.notifyPrimaryCaster(activeShadowCaster)
    if (casterChanged && !isExterior) {
      shadowApi.syncViewSoftShadows(
        view = view,
        isExterior = false,
        studioQuality = studioExportQuality,
        motionTier = isInteractingOrPresenting() && studioExportQuality == 0,
      )
    }
    lastCachePolicy = shadowPlan.cachePolicy
    val resolvedInterior: ResolvedInteriorLightingFrame?
    val effectiveIblIntensity: Float
    val sunlightAdaptation: Float
    if (isExterior) {
      resolvedInterior = null
      effectiveIblIntensity = iblIntensity
      sunlightAdaptation = 1.0f
    } else {
      val hasFixtures = artificialLights.hasActiveFixtures
      val req = InteriorProfileRequest(
        preset = preset,
        altitudeDegrees = altitude,
        cloudCover = cloudCover,
        outdoorLight = outdoorLight,
        rawIbl = rawIbl,
        hdriExposure = hdriExposure,
        sunIntensity = sunIntensity,
        sunRgb = floatArrayOf(sunR, sunG, sunB),
        sunDir = floatArrayOf(dx, dy, dz),
        portals = interiorGi.portals,
        roomFootprintArea = envFootprint,
        shadowPlan = shadowPlan,
        sunCoverage = interiorSunCoverage,
        hasDedicatedFixtureRig = hasFixtures,
        lampIntensity = buildingLighting.intensity,
        lampWarmth = buildingLighting.warmth,
      )
      resolvedInterior = InteriorLightingProfiles.resolve(req)
      effectiveIblIntensity = if (clayMode) resolvedInterior.effectiveIblIntensity * 0.72f else resolvedInterior.effectiveIblIntensity
      sunlightAdaptation = resolvedInterior.sunlightAdaptation
      profileAoIntensity = resolvedInterior.aoIntensity
    }
    val summary = "ext=$isExterior regime=${resolvedInterior?.regime ?: "EXT"} preset=$preset caster=${shadowPlan.primaryCaster} " +
      "sunShadow=${shadowPlan.sunCastShadows} winShadow=${shadowPlan.windowSpotCastShadows} " +
      "sunDirect=${"%.2f".format(shadowPlan.sunInteriorDirectScale)} cache=${shadowPlan.cachePolicy.enabled} " +
      "ibl=${effectiveIblIntensity.toInt()} envS=${"%.3f".format(resolvedInterior?.environmentScale ?: environmentScale)}"
    if (casterChanged || (!interactive && summary != lastLoggedShadowSummary)) {
      lastLoggedShadowSummary = summary
      Log.i("LumenSample", "ShadowPlan: $summary")
    }

    sunController.setShadowsEnabled(shadowPlan.sunCastShadows)
    sunController.updateCameraDistance(
      cameraFocusDistance = lastCameraFocusDistance,
      sceneScale = if (isExterior) 1.0f else computeInteriorSceneScale(sample?.bounds),
      motion = interactive,
    )
    if (isExterior) {
      sunController.update(dx, dy, dz, sunR, sunG, sunB, sunIntensity, cloudCover, state.baseAngularRadius, directIntensityScale = 1.0f)
      bounceRig.updateMood(
        preset = preset,
        altitudeDegrees = altitude,
        lampIntensity = buildingLighting.intensity,
        lampWarmth = buildingLighting.warmth,
        hasDedicatedFixtureRig = false,
        sunCoverage = interiorSunCoverage,
        universalStrength = universalParams.bounceStrength,
      )
    } else {
      val frame = resolvedInterior!!
      val direct = 1f - 0.94f * cloudCover * cloudCover
      artificialLights.updateMood(
        preset = preset,
        fixtureGlow = fixtureGlow,
        lampScale = buildingLighting.intensity,
        lampWarmth = buildingLighting.warmth,
        sunEntersPortal = shadowPlan.sunCastShadows,
      )
      val nightWithFixtures = preset == "night" && artificialLights.hasActiveFixtures
      interiorLightRig.setWindowShadowEnabled(
        enabled = shadowPlan.windowSpotCastShadows && !nightWithFixtures,
        secondaryEnabled = shadowPlan.windowSpotCastShadows && !nightWithFixtures,
      )
      interiorLightRig.applyCommand(frame.windowPortalCommand, dx, dy, dz)
      bounceRig.applyCommand(frame.bounceCommand)
      val nextSig =
        artificialLights.activeFixturePositions.size * 31 + artificialLights.activeShadowCasterCount
      if (!interactive && nextSig != lastPublishedLightSignature) {
        publishInteriorLightsSnapshot()
      }
      sunController.update(
        dx = dx,
        dy = dy,
        dz = dz,
        sunR = frame.sunColorR,
        sunG = frame.sunColorG,
        sunB = frame.sunColorB,
        sunIntensity = sunIntensity,
        cloudCover = cloudCover,
        baseAngularRadius = state.baseAngularRadius,
        directIntensityScale = frame.sunDirectScale,
      )
      lastSunRgb = floatArrayOf(frame.sunColorR, frame.sunColorG, frame.sunColorB)
      lastSunStrength = (sunIntensity * direct * frame.sunDirectScale / 110000f).coerceIn(0f, 3.8f)
      lastSkyStrength = (0.25f + 0.75f * outdoorLight) * (1f - 0.18f * cloudCover)
      sample?.setLampIntensity(buildingLighting.intensity)
    }
    val baseSceneDistance = baseSceneDistanceProvider()
    val effectiveAo = if (isExterior) universalParams.aoIntensity else effectiveAoIntensity()
    if (interactive && !shOrGradingChanged) {
      (scene.indirectLight ?: ibl)?.intensity = effectiveIblIntensity
    } else {
      val giLight = globalIllumination.updateIndirectLight(
        reflectionCubemap = iblTexture,
        intensity = effectiveIblIntensity,
        sunDirection = sunController.direction,
        altitudeDegrees = altitude,
        preset = preset,
        season = season,
        skyWarmth = skyWarmth,
        skyTint = skyTint,
        isExterior = !universalUseInteriorSh,
      )
      if (giLight != null) {
        ibl = null
      } else {
        ibl?.intensity = effectiveIblIntensity
      }
      globalIllumination.applyGtao(
        view = view,
        enabled = true,
        radius = aoRadius,
        intensity = effectiveAo,
        sunDirection = effectiveSsctDirection(),
        sceneDistance = baseSceneDistance,
        isExterior = !universalUseInteriorSh,
        motionTier = isInteractingOrPresenting() && studioExportQuality == 0,
        studioQuality = studioExportQuality,
        sceneScale = if (isExterior) 1.0f else computeInteriorSceneScale(sample?.bounds),
        clayMode = clayMode,
      )
    }
    waterReflectionProvider()?.invalidate()

    postProcessing.applyColorGrading(
      preset = preset,
      season = season,
      wbTemp = grading.wbTemp,
      wbTint = grading.wbTint,
      seasonContrast = grading.contrast,
      seasonSaturation = grading.saturation,
      isExterior = !universalInteriorGrading,
    )

    val horizon = exteriorEnv?.updateLighting(
      direction = sunController.direction,
      altitude = altitude,
      season = season,
      preset = preset,
      cloudCover = cloudCover,
      haze = skyHaze,
      skyWarmth = skyWarmth,
      skyTintId = skyTint,
    )
    AtmosphereFogController.applyExposureAndFog(
      view = view,
      camera = camera,
      baseSceneDistance = baseSceneDistance,
      isExterior = isExterior,
      season = season,
      skyHaze = skyHaze,
      exposureBias = exposureBias,
      baseSensitivity = baseSensitivity,
      iblIntensity = effectiveIblIntensity,
      horizon = horizon,
      groundY = exteriorEnv?.groundY ?: 0f,
      preset = preset,
      altitudeDegrees = altitude,
      interiorBlend = if (isExterior) smoothInteriorBlend else 1.0f,
      sunlightAdaptation = sunlightAdaptation,
    )
    exteriorEnv?.updateAtmosphere(
      altitude, cloudCover.toDouble(), skyHaze.toDouble(), preset == "golden", lightingPreview,
    )
    if (!interactive && !isExterior) {
      val doRebake = state.reBakeShadows && !suppressRebake
      if (state.reBakeShadows) lightingAnimator.consumeRebakeFlag()
      sample?.takeUnless { it.isLoading }?.let { loaded ->
        syncInteriorGiAndShadows(loaded, forceRebake = doRebake)
      }
    }
    if (previewChanged) updateInteractiveEffects()
    setSettleFrames(if (interactive) 0 else if (isExterior) 3 else 6)
    requestRender()
  }

  fun onAssetFinishedLoading(asset: TexturedGltfAsset, interactionResolution: Boolean) {
    asset.setBuildingLighting(buildingLighting.uniformValues())
    if (!isExterior) {
      globalIllumination.useRoomReflectance(asset.roomReflectance)
      val bounds = computeRoomBoundsIfInterior(asset, asset.bounds)
      val env = interiorEnvelopeBounds ?: bounds
      // Detect portals over the full room envelope so unobstructed exterior sky bays are
      // always discovered alongside glazed windows (preventing backlit exterior courtyards).
      val windowAngle = InteriorRoomBoundsAnalyzer.computeWindowAngle(engine, asset, env.center)
      val portals = interiorGi.detectPortals(asset, env.center, env.halfExtent, windowAngle, interiorFloorY, interiorCeilingY)
      interiorLightRig.install(
        center = env.center,
        half = env.halfExtent,
        floorY = interiorFloorY,
        ceilingYBound = interiorCeilingY,
        windowAngle = windowAngle,
        portals = portals,
        occupiedCenter = bounds.center,
        occupiedHalf = bounds.halfExtent,
        asset = asset,
        allBuildingPortals = interiorGi.allPortals,
      )
      artificialLights.configureRoom(env.center, env.halfExtent, interiorFloorY, interiorCeilingY)
      artificialLights.loadImportedAndRestoreUser(importedInteriorLights, asset.interiorFixturePositions)
      publishInteriorLightsSnapshot()
      bounceRig.install(
        center = env.center,
        half = env.halfExtent,
        windowYaw = windowAngle,
        fixturePositions = asset.interiorFixturePositions,
        portals = portals,
      )
      rebuildInteriorIbl(
        floorRgb = null,
        wallRgb = null,
        intensity = (scene.indirectLight ?: ibl)?.intensity ?: 10800f,
        altitude = lightingAnimator.currentState()?.altitudeDegrees ?: 28.0,
        preset = lastLightingPreset,
      )
      interiorGi.sampleSurfelsAndInvalidate(
        asset = asset,
        roomCenter = env.center,
        roomHalf = env.halfExtent,
        floorY = interiorFloorY,
        ceilingY = interiorCeilingY,
        resetIblSync = false,
      )
      val candidateWallPortals = (portals + interiorGi.allPortals)
        .filter { !it.isSkylight && it.area >= 0.8f }
        .distinctBy { "${(it.center[0] * 2).toInt()}_${(it.center[2] * 2).toInt()}" }
        .sortedByDescending { it.area * (0.35f + 0.65f * it.skyVisibility) }
        .take(8)
      var bestWall = InteriorWindowPortalDetector.selectPrimaryWallPortal(
        portals,
        roomMidY = (interiorFloorY + interiorCeilingY) * 0.5f,
        roomHeight = interiorCeilingY - interiorFloorY,
      ) ?: portals.firstOrNull { !it.isSkylight }
      var bestAzimuth = bestWall?.let {
        Math.toDegrees(atan2(-it.inwardNormal[2].toDouble(), -it.inwardNormal[0].toDouble()))
      }
      var bestCoverage = -1f
      fun testSunCovAt(azDeg: Double): Float {
        val azRadCand = Math.toRadians(azDeg)
        val altRadCand = Math.toRadians(32.0)
        val cosAltCand = cos(altRadCand)
        val testDir = floatArrayOf(
          -(cosAltCand * cos(azRadCand)).toFloat(),
          -sin(altRadCand).toFloat(),
          -(cosAltCand * sin(azRadCand)).toFloat(),
        )
        return interiorGi.sunCoverage(testDir)
      }
      for (cand in candidateWallPortals) {
        val az = Math.toDegrees(atan2(-cand.inwardNormal[2].toDouble(), -cand.inwardNormal[0].toDouble()))
        val cov = testSunCovAt(az)
        if (cov > bestCoverage + 0.002f) {
          bestCoverage = cov
          bestWall = cand
          bestAzimuth = az
        }
      }
      if (bestCoverage <= 0.01f) {
        for (step in 0 until 8) {
          val az = step * 45.0
          val cov = testSunCovAt(az)
          if (cov > bestCoverage + 0.002f) {
            bestCoverage = cov
            bestAzimuth = az
          }
        }
      }
      lastCameraFocus = null
      lastCacheFocus = null
      if (lastLightingPreset == "daylight" && bestAzimuth != null) {
        applyLighting("daylight", lightingAnimator.currentState()?.season ?: "summer", bestAzimuth, 32.0, 0.0, true)
      } else {
        val currentState = lightingAnimator.currentState()
        if (currentState != null) {
          renderLightingState(currentState, lightingPreview)
        } else {
          syncInteriorGiAndShadows(asset, forceRebake = true)
        }
      }
    }
    setScreenSpaceReflections(!interactionResolution, motionTier = false)
  }

  fun onMaterialChanged(asset: TexturedGltfAsset) {
    setScreenSpaceReflections(true)
    if (!isExterior) {
      val handler = mainHandler
      pendingMaterialRefresh?.let { handler?.removeCallbacks(it) }
      val task = Runnable {
        pendingMaterialRefresh = null
        if (destroyed || sampleProvider() !== asset) return@Runnable
        val bounds = computeRoomBoundsIfInterior(asset, asset.bounds)
        val env = interiorEnvelopeBounds ?: bounds
        interiorGi.sampleSurfelsAndInvalidate(
          asset = asset,
          roomCenter = env.center,
          roomHalf = env.halfExtent,
          floorY = interiorFloorY,
          ceilingY = interiorCeilingY,
          resetIblSync = true,
        )
        syncInteriorGiAndShadows(asset, forceRebake = true)
        setSettleFrames(2)
        requestRender()
      }
      if (handler != null) {
        pendingMaterialRefresh = task
        // Defer surfel/IBL GI rebake until the ~1050ms 3D reveal wave finishes so motion stays at 60fps.
        handler.postDelayed(task, 1080L)
      } else {
        task.run()
      }
    }
  }

  fun setClayMode(enabled: Boolean) {
    clayMode = enabled
    val asset = sampleProvider()?.takeUnless { it.isLoading } ?: return
    asset.setClayMode(enabled)
    if (!isExterior) {
      val bounds = computeRoomBoundsIfInterior(asset, asset.bounds)
      val env = interiorEnvelopeBounds ?: bounds
      globalIllumination.useRoomReflectance(if (enabled) null else asset.roomReflectance)
      interiorGi.sampleSurfelsAndInvalidate(
        asset = asset,
        roomCenter = env.center,
        roomHalf = env.halfExtent,
        floorY = interiorFloorY,
        ceilingY = interiorCeilingY,
        resetIblSync = true,
        invalidateShadowGeometry = false,
        clayMode = enabled,
      )
      lightingAnimator.currentState()?.let { state ->
        renderLightingState(state, interactive = false, suppressRebake = true)
      } ?: syncInteriorGiAndShadows(asset)
      setSettleFrames(6)
    } else {
      lightingAnimator.currentState()?.let { state ->
        renderLightingState(state, interactive = false)
      }
      setSettleFrames(4)
    }
    requestRender()
  }

  fun setInteriorBackdrop(mode: String) {
    if (isExterior) return
    interiorGi.backdrop = mode
    exteriorEnvironmentProvider()?.setInteriorBackdrop(mode)
    rebuildInteriorIbl()
  }

  private fun resolveCameraFocus(pose: VisualizationCameraPose): FloatArray {
    val scale = if (isExterior) 1.0f else computeInteriorSceneScale()
    val targetDist = if (pose.walk) {
      (3.8 * scale).coerceIn(3.2, 28.0)
    } else {
      pose.focusDistance.coerceIn(1.5 * scale, 12.0 * scale)
    }
    val flat = targetDist * cos(pose.pitch)
    return floatArrayOf(
      (pose.x - flat * cos(pose.yaw)).toFloat(),
      (pose.y - targetDist * sin(pose.pitch)).toFloat(),
      (pose.z - flat * sin(pose.yaw)).toFloat(),
    )
  }

  fun updateCamera(pose: VisualizationCameraPose, moving: Boolean) {
    lastCameraFocusDistance = pose.focusDistance
    val sceneScale = if (isExterior) 1.0f else computeInteriorSceneScale()
    var requestUpdate = sunController.updateCameraDistance(pose.focusDistance, sceneScale, moving)
    if (isExterior) {
      if (requestUpdate) {
        setSettleFrames(2)
        requestRender()
      }
      return
    }
    val focus = resolveCameraFocus(pose)
    lastCameraFocus = focus
    if (!moving || pose.walk) {
      if (interiorLightRig.updateCameraFocus(focus[0], focus[1], focus[2], moving = moving)) {
        lightingAnimator.currentState()?.let { state ->
          renderLightingState(state, interactive = moving)
        }
        requestUpdate = true
      }
      val envHalf = interiorEnvelopeBounds?.halfExtent
      val spanX = if (envHalf != null) envHalf[0] * 2f else 0f
      val spanZ = if (envHalf != null) envHalf[2] * 2f else 0f
      val needsLocalTile = envHalf != null && (
        spanX > 15.5f * sceneScale ||
          spanZ > 15.5f * sceneScale ||
          (pose.focusDistance < 6.5 * sceneScale && max(spanX, spanZ) > 10.5f * sceneScale)
        )
      val prev = lastCacheFocus
      val moveThreshold = max(3.2, 3.8 * sceneScale)
      val movedZone = prev == null ||
        hypot((focus[0] - prev[0]).toDouble(), (focus[2] - prev[2]).toDouble()) >= moveThreshold ||
        abs(focus[1] - prev[1]) >= 2.0f * sceneScale
      val zoomShifted = needsLocalTile &&
        abs(pose.focusDistance - lastCacheFocusDistance) / max(2.0, lastCacheFocusDistance) >= 0.35
      if (movedZone || zoomShifted) {
        lastCacheFocus = focus.clone()
        lastCacheFocusDistance = pose.focusDistance
        sampleProvider()?.takeUnless { it.isLoading }?.let { loaded ->
          val curState = lightingAnimator.currentState()
          if (!moving && curState != null) {
            renderLightingState(curState, interactive = false)
          } else {
            syncInteriorGiAndShadows(loaded)
          }
          requestUpdate = true
        }
      }
    }
    val slotsChanged = artificialLights.updateCamera(pose, moving)
    if (!slotsChanged) {
      if (requestUpdate) {
        setSettleFrames(3)
        requestRender()
      }
      return
    }
    if ((lastLightingPreset == "night" || lastLightingPreset == "evening") && artificialLights.hasActiveFixtures) {
      globalIllumination.applyGtao(
        view = view,
        enabled = !lightingPreview,
        radius = aoRadius,
        intensity = effectiveAoIntensity(),
        sunDirection = effectiveSsctDirection(),
        sceneDistance = baseSceneDistanceProvider(),
        isExterior = false,
        motionTier = moving && studioExportQuality == 0,
        studioQuality = studioExportQuality,
        sceneScale = sceneScale,
        clayMode = clayMode,
      )
    }
    val nextSig =
      artificialLights.activeFixturePositions.size * 31 + artificialLights.activeShadowCasterCount
    if (!moving && nextSig != lastPublishedLightSignature) {
      publishInteriorLightsSnapshot()
    }
    setSettleFrames(if (moving) 0 else 3)
    requestRender()
  }

  fun updateExteriorRoomEnclosure(enclosure: Float) {
    updateUniversalOccupancy(
      InteriorEnclosureEstimator.EnclosureSnapshot(enclosure, universalRoomBox),
      insideStreamInterior = false,
    ) { universalPortals }
  }

  /**
   * Drives universal outdoor <-> indoor adaptation when an exterior building camera enters,
   * switches between, or leaves an enclosed room. Reuses cached local portals and drives
   * smooth temporal transitions in exposure, IBL, bounce rig, GTAO radius, and horizon fog.
   */
  fun updateUniversalOccupancy(
    snapshot: InteriorEnclosureEstimator.EnclosureSnapshot,
    insideStreamInterior: Boolean,
    resolvePortals: (InteriorEnclosureEstimator.RoomBox) -> List<WindowPortal>,
  ) {
    if (!isExterior) return
    val target = UniversalLightingBlend.resolveTargetBlend(
      isExterior = true,
      enclosure = snapshot.enclosure,
      insideStreamInterior = insideStreamInterior,
    )
    val room = snapshot.roomBox
    var roomChanged = false
    if (room != null && target >= 0.35f) {
      val prev = universalRoomBox
      roomChanged = prev == null ||
        abs(room.centerX - prev.centerX) > max(prev.halfX * 0.65f, 1.8f) ||
        abs(room.floorY - prev.floorY) > 1.2f ||
        abs(room.centerZ - prev.centerZ) > max(prev.halfZ * 0.65f, 1.8f)
      if (roomChanged) {
        val portals = resolvePortals(room)
        universalRoomBox = room
        universalPortals = portals
        globalIllumination.usePortals(portals)
        bounceRig.install(
          center = floatArrayOf(room.centerX, room.centerY, room.centerZ),
          half = floatArrayOf(room.halfX, room.halfY, room.halfZ),
          windowYaw = interiorWindowAngle,
          fixturePositions = emptyList(),
          portals = portals,
        )
      }
    } else if (target < 0.05f && smoothInteriorBlend < 0.05f && universalRoomBox != null) {
      universalRoomBox = null
      universalPortals = emptyList()
      globalIllumination.usePortals(emptyList())
      bounceRig.destroy()
    }

    val targetChanged = abs(target - targetInteriorBlend) >= 0.02f
    if (!targetChanged && !roomChanged) return
    targetInteriorBlend = target
    exteriorRoomEnclosure = target
    sunController.setEnclosedRoom(target >= 0.35f, baseSceneDistanceProvider())
    setSettleFrames(2)
    requestRender()
  }

  fun stepFrameAnimations(
    frameTimeNanos: Long,
    asset: TexturedGltfAsset?,
    backgroundCity: VisualizationBackgroundCity?,
  ): Boolean {
    val lightingStep = lightingAnimator.update(frameTimeNanos)
    if (lightingStep != null) {
      renderLightingState(lightingStep.state, interactive = !lightingStep.isFinalFrame)
    }
    var universalAnimating = false
    if (isExterior) {
      val dt = if (lastBlendFrameNanos == 0L) {
        0.016f
      } else {
        ((frameTimeNanos - lastBlendFrameNanos) / 1_000_000_000.0).toFloat()
      }
      lastBlendFrameNanos = frameTimeNanos
      val diff = abs(smoothInteriorBlend - targetInteriorBlend)
      if (diff > 0.008f) {
        smoothInteriorBlend = UniversalLightingBlend.stepSmoothBlend(smoothInteriorBlend, targetInteriorBlend, dt)
        val remaining = abs(smoothInteriorBlend - targetInteriorBlend)
        if (remaining <= 0.008f) {
          smoothInteriorBlend = targetInteriorBlend
          lightingAnimator.currentState()?.let { renderLightingState(it, interactive = false) }
          setSettleFrames(2)
        } else {
          lightingAnimator.currentState()?.let { renderLightingState(it, interactive = true) }
          universalAnimating = true
        }
      } else if (smoothInteriorBlend != targetInteriorBlend) {
        smoothInteriorBlend = targetInteriorBlend
        lightingAnimator.currentState()?.let { renderLightingState(it, interactive = false) }
        setSettleFrames(2)
      }
    }
    val lightsWereAnimating = buildingLighting.isAnimating
    val lightsAnimating = buildingLighting.update(frameTimeNanos)
    if (lightsWereAnimating) {
      val lightVals = buildingLighting.uniformValues()
      asset?.setBuildingLighting(lightVals)
      backgroundCity?.setBuildingLighting(lightVals)
    }
    return lightsAnimating || lightingAnimator.isAnimating || universalAnimating
  }

  fun syncBackgroundCity(bgCity: VisualizationBackgroundCity) {
    val lightVals = buildingLighting.uniformValues()
    bgCity.setBuildingLighting(lightVals)
    bgCity.setStreetLightGlow(fixtureGlow)
  }

  fun updateInteractiveEffects() {
    val motion = isInteractingOrPresenting()
    val exitedMotion = wasMotionInteractive && !motion
    wasMotionInteractive = motion
    // Keep GTAO, Bloom, DPCF soft shadows, and all 6 fixture shadow casters active across
    // interior orbit so nothing disappears during drag or visibly pops/recalculates after
    // stopping. Only SSR pauses during drag (preventing Adreno GLES motion reflection
    // artifacts) and blends cleanly back in at rest over TAA without a hard history reset.
    val effectiveExterior = !universalUseInteriorSh
    val ssrEnabled = !lightingPreview && !motion
    val aoEnabled = !lightingPreview && (!effectiveExterior || !motion)
    sampleProvider()?.setMotionTier(motion)
    if (!isExterior) artificialLights.setMotionTier(motion && studioExportQuality == 0)
    shadowModule.applyViewSoftShadows(
      view = view,
      contactHardening = true,
      isExterior = effectiveExterior,
      studioQuality = studioExportQuality,
      motionTier = motion && studioExportQuality == 0,
    )
    setScreenSpaceReflections(studioExportQuality > 0 || ssrEnabled, motionTier = false)
    updateBloom()
    globalIllumination.applyGtao(
      view = view,
      enabled = aoEnabled,
      radius = aoRadius,
      intensity = effectiveAoIntensity(),
      sunDirection = effectiveSsctDirection(),
      sceneDistance = baseSceneDistanceProvider(),
      isExterior = effectiveExterior,
      motionTier = motion && studioExportQuality == 0,
      studioQuality = studioExportQuality,
      sceneScale = if (isExterior) 1.0f else computeInteriorSceneScale(),
      clayMode = clayMode,
    )
    if (effectiveExterior && exitedMotion && studioExportQuality == 0) {
      view.clearFrameHistory(engine)
    }
  }

  private fun effectiveSsctDirection(): FloatArray = when {
    isExterior || activeShadowCaster == ShadowSystemModule.RealtimeShadowCaster.SUN -> sunController.direction
    (lastLightingPreset == "night" || lastLightingPreset == "evening") && artificialLights.hasActiveFixtures ->
      artificialLights.primaryFixtureDirection
    else -> interiorLightRig.dominantLightDir
  }

  private var studioExportQuality: Int = 0 // 0=viewport, 1=video, 2=photo

  fun setStudioExportMode(enabled: Boolean, isPhoto: Boolean) {
    val tier = if (!enabled) 0 else if (isPhoto) 2 else 1
    if (studioExportQuality == tier) return
    studioExportQuality = tier
    sunController.setStudioExport(enabled)
    shadowModule.applyViewSoftShadows(view, contactHardening = true, isExterior = !universalUseInteriorSh, studioQuality = tier, motionTier = false)
    globalIllumination.applyGtao(
      view = view,
      enabled = true,
      radius = aoRadius,
      intensity = effectiveAoIntensity(),
      sunDirection = effectiveSsctDirection(),
      sceneDistance = baseSceneDistanceProvider(),
      isExterior = !universalUseInteriorSh,
      motionTier = false,
      studioQuality = tier,
      sceneScale = if (isExterior) 1.0f else computeInteriorSceneScale(),
      clayMode = clayMode,
    )
    setScreenSpaceReflections(enabled || !isInteractingOrPresenting(), motionTier = false)
    updateBloom()
  }

  fun setScreenSpaceReflections(enabled: Boolean, motionTier: Boolean = false) {
    AtmosphereFogController.applyScreenSpaceReflections(
      view = view,
      isExterior = !universalInteriorGrading,
      isCity = isCity,
      enabled = enabled,
      lightingPreview = lightingPreview,
      hasAnimatedWater = sampleProvider()?.hasAnimatedWater == true,
      baseSceneDistance = baseSceneDistanceProvider(),
      studioExport = studioExportQuality > 0,
      motionTier = motionTier,
    )
  }

  fun updateBloom() {
    val motion = isInteractingOrPresenting() && studioExportQuality == 0
    postProcessing.applyBloom(
      enabled = !lightingPreview && (!isExterior || !motion),
      fixtureGlow = fixtureGlow,
      lowSun = lowSun,
      hasFixtures = bounceRig.isInstalled || (sampleProvider()?.interiorFixturePositions?.isNotEmpty() == true),
      isExterior = !universalInteriorGrading,
      studioExport = studioExportQuality > 0,
    )
  }

  private fun replaceIblTexture(cubemap: Texture) {
    iblTexture?.let(engine::destroyTexture)
    iblTexture = cubemap
  }

  private fun syncInteriorGiAndShadows(asset: TexturedGltfAsset, forceRebake: Boolean = false) {
    if (isExterior || asset.isLoading) return
    val bounds = computeRoomBoundsIfInterior(asset, asset.bounds)
    val env = interiorEnvelopeBounds ?: bounds
    val cur = lightingAnimator.currentState()
    interiorGi.sync(
      asset = asset,
      bounds = env,
      floorY = interiorFloorY,
      preset = lastLightingPreset,
      sunDirection = sunController.direction,
      sunRgb = lastSunRgb,
      sunStrength = lastSunStrength,
      skyStrength = lastSkyStrength,
      buildingLightIntensity = buildingLighting.intensity,
      buildingLightDensity = buildingLighting.density,
      lampWarmth = buildingLighting.warmth,
      hasDedicatedFixtureRig = artificialLights.hasActiveFixtures,
      interiorLightCount = interiorLightRig.lightCount + artificialLights.activeFixturePositions.size,
      altitudeDegrees = cur?.altitudeDegrees ?: 26.0,
      season = cur?.season ?: "summer",
      skyWarmth = cur?.skyWarmth ?: 0.50f,
      skyTint = cur?.skyTint ?: "natural",
      currentIblIntensity = (scene.indirectLight ?: ibl)?.intensity ?: 10800f,
      forceRebake = forceRebake,
      dominantLightDir = interiorLightRig.dominantLightDir,
      fixturePositions = combinedFixturePositions(asset),
      cachePolicy = lastCachePolicy,
      reflectionCubemap = iblTexture,
      focusCenter = lastCameraFocus,
      clayMode = clayMode,
      cameraFocusDistance = lastCameraFocusDistance,
      onCubemapBuilt = ::replaceIblTexture,
    )
  }

  private fun combinedFixturePositions(asset: TexturedGltfAsset): List<FloatArray> {
    val active = artificialLights.activeFixturePositions
    if (active.isEmpty()) return asset.interiorFixturePositions
    val out = ArrayList<FloatArray>(active.size + asset.interiorFixturePositions.size)
    out.addAll(active)
    for (det in asset.interiorFixturePositions) {
      if (active.none { a ->
          val dx = a[0] - det[0]; val dy = a[1] - det[1]; val dz = a[2] - det[2]
          dx * dx + dy * dy + dz * dz < 0.09f
        }
      ) {
        out.add(det)
      }
    }
    return out
  }

  private fun rebuildInteriorIbl(
    floorRgb: FloatArray? = null,
    wallRgb: FloatArray? = null,
    intensity: Float = (scene.indirectLight ?: ibl)?.intensity ?: 10800f,
    altitude: Double = lightingAnimator.currentState()?.altitudeDegrees ?: 38.0,
    preset: String = lastLightingPreset,
  ) {
    val cur = lightingAnimator.currentState()
    if (floorRgb != null || wallRgb != null) {
      interiorGi.rebuildIbl(
        intensity = intensity,
        sunDirection = sunController.direction,
        altitudeDegrees = altitude,
        preset = preset,
        season = cur?.season ?: "summer",
        skyWarmth = cur?.skyWarmth ?: 0.50f,
        skyTint = cur?.skyTint ?: "natural",
        floorRgb = floorRgb,
        wallRgb = wallRgb,
        onCubemapBuilt = ::replaceIblTexture,
      )
    } else {
      interiorGi.rebuildIbl(
        intensity = intensity,
        sunDirection = sunController.direction,
        altitudeDegrees = altitude,
        preset = preset,
        season = cur?.season ?: "summer",
        skyWarmth = cur?.skyWarmth ?: 0.50f,
        skyTint = cur?.skyTint ?: "natural",
        onCubemapBuilt = ::replaceIblTexture,
      )
    }
  }

  fun destroyPreAsset() {
    destroyed = true
    val handler = mainHandler
    pendingMaterialRefresh?.let { handler?.removeCallbacks(it) }
    pendingMaterialRefresh = null
    shadowModule.destroy()
    interiorGi.destroy()
  }

  fun destroyPostAsset() {
    artificialLights.destroy()
    interiorLightRig.destroy()
    sunController.destroy()
    globalIllumination.destroy()
    bounceRig.destroy()
    scene.indirectLight = null
    ibl?.let { engine.destroyIndirectLight(it) }
    iblTexture?.let { engine.destroyTexture(it) }
  }

  fun destroyPostProcessing() {
    view.colorGrading = null
    postProcessing.destroy()
  }

  companion object {
    /**
     * Resolves interior IBL multiplier from active glazing/portal aperture area relative to room
     * footprint and time-of-day preset, so bright daylight rooms with large glass walls receive
     * realistic sky-bounce ambient illumination while closed or evening/night rooms remain moody.
     */
    internal fun resolveInteriorEnvironmentScale(
      preset: String,
      portals: List<WindowPortal>,
      roomFootprintArea: Float = 24f,
    ): Float = InteriorLightingProfiles.resolveEnvironmentScale(preset, portals, roomFootprintArea)
  }
}
