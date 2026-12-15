package com.example.viewer_flutter.renderer.lighting

import com.example.viewer_flutter.renderer.city.VisualizationBackgroundCity
import com.example.viewer_flutter.renderer.environment.VisualizationEnvironment
import com.example.viewer_flutter.renderer.environment.VisualizationWaterReflection
import com.example.viewer_flutter.renderer.geometry.InteriorRoomBoundsAnalyzer
import com.example.viewer_flutter.renderer.geometry.TexturedGltfAsset
import com.example.viewer_flutter.renderer.postprocess.VisualizationPostProcessing
import com.google.android.filament.Box
import com.google.android.filament.Camera
import com.google.android.filament.Engine
import com.google.android.filament.EntityManager
import com.google.android.filament.IndirectLight
import com.google.android.filament.LightManager
import com.google.android.filament.Scene
import com.google.android.filament.Texture
import com.google.android.filament.View
import com.google.android.filament.utils.KTX1Loader
import java.nio.ByteBuffer
import kotlin.math.cos
import kotlin.math.sin

/**
 * Owns all scene lighting, Filament sun light, IBL, GTAO, bloom, color grading,
 * SSR, and interior GI/shadow coordination so [VisualizationSampleView] remains
 * a thin platform-view shell.
 */
internal class SceneLightingDirector(
  private val engine: Engine,
  private val scene: Scene,
  private val view: View,
  private val camera: Camera,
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
) {
  private val sun: Int = EntityManager.get().create()
  private var ibl: IndirectLight? = null
  private var iblTexture: Texture? = null
  private val buildingLighting = VisualizationBuildingLighting()
  private val lightingAnimator = VisualizationLightingAnimator()
  private val globalIllumination = VisualizationGlobalIllumination(engine, scene)
  private val bounceRig = VisualizationBounceRig(engine, scene)
  private val postProcessing = VisualizationPostProcessing(engine, view)
  private val interiorLightRig = InteriorLightRig(engine, scene)
  private val interiorGi = InteriorGiCoordinator(engine, scene, globalIllumination, bounceRig)

  private var lowSun = false
  private var aoRadius = 0.25f
  private var aoIntensity = 0.95f
  private var interiorFloorY = 0f
  private var interiorCeilingY = 3.0f
  private var lastLightingPreset = "daylight"
  private var lastSunRgb = floatArrayOf(1f, 0.96f, 0.90f)
  private var lastSunStrength = 1.0f
  private var lastSkyStrength = 1.0f
  private var sunDirection = floatArrayOf(-0.42f, -0.78f, -0.46f)
  private var fixtureGlow = 0f

  var lightingPreview = false
    private set

  val interiorWindowAngle: Double
    get() = interiorGi.windowAngle

  fun initializeView() {
    postProcessing.installInitial(isExterior)
    updateBloom()
    globalIllumination.applySoftShadows(view, contactHardening = false)
    globalIllumination.applyGtao(
      view = view,
      enabled = true,
      radius = aoRadius,
      intensity = aoIntensity,
      sunDirection = sunDirection,
      sceneDistance = baseSceneDistanceProvider(),
      isExterior = isExterior,
      motionTier = false,
    )
    view.setShadowingEnabled(true)
    setScreenSpaceReflections(isExterior)
  }

  fun loadInitialEnvironmentLight(readAsset: (String) -> ByteBuffer): Float {
    // Use the clean outdoor daylight sky/horizon IBL so water and glass skyscrapers
    // reflect natural sky and clouds instead of a closed courtyard facade.
    val daylight = KTX1Loader.createIndirectLight(engine, readAsset("envs/daylight/daylight_ibl.ktx"))
    ibl = daylight.indirectLight
    iblTexture = daylight.cubemap
    val initialIblIntensity = if (isExterior) 55000f else 10800f
    val giLight = globalIllumination.updateIndirectLight(
      reflectionCubemap = iblTexture,
      intensity = initialIblIntensity,
      sunDirection = sunDirection,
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

  fun computeRoomBoundsIfInterior(asset: TexturedGltfAsset, rawBounds: Box): Box {
    if (isExterior) return rawBounds
    val result = InteriorRoomBoundsAnalyzer.computeRoomBounds(engine, asset, rawBounds)
    interiorFloorY = result.floorY
    interiorCeilingY = result.ceilingY
    return result.bounds
  }

  fun configureAoForBounds(half: FloatArray) {
    // Strong contact AO proportional to room/model height so objects feel grounded on the floor.
    aoRadius = if (isExterior) {
      (half[1] * 0.085f).coerceIn(0.18f, 2.5f)
    } else {
      (half[1] * 0.19f).coerceIn(0.20f, 0.48f)
    }
    aoIntensity = if (isExterior) 1.65f else 1.56f
    globalIllumination.applyGtao(
      view = view,
      enabled = true,
      radius = aoRadius,
      intensity = aoIntensity,
      sunDirection = sunDirection,
      sceneDistance = baseSceneDistanceProvider(),
      isExterior = isExterior,
    )
  }

  fun setupInteriorLighting(
    asset: TexturedGltfAsset,
    center: FloatArray,
    half: FloatArray,
    initialIblIntensity: Float,
  ): Double {
    val windowAngle = InteriorRoomBoundsAnalyzer.computeWindowAngle(engine, asset, center)
    val portals = interiorGi.detectPortals(asset, center, half, windowAngle)
    // Use a room-oriented prefiltered interior cubemap so kettles, appliances, and floors
    // reflect warm room walls and daylight windows rather than an outdoor sky dome.
    rebuildInteriorIbl(
      floorRgb = null,
      wallRgb = null,
      intensity = initialIblIntensity,
      altitude = 38.0,
      preset = "day",
    )
    interiorLightRig.install(center, half, interiorFloorY, interiorCeilingY, windowAngle)
    bounceRig.install(
      center = center,
      half = half,
      windowYaw = windowAngle,
      fixturePositions = asset.interiorFixturePositions,
      portals = portals,
    )
    return windowAngle
  }

  fun createSun() {
    buildSun(sun, if (isExterior) 2048 else 1024, cascades = if (isExterior) 3 else 1)
    scene.addEntity(sun)
  }

  private fun buildSun(entity: Int, resolution: Int, cascades: Int = if (isExterior) 3 else 1) {
    val baseDist = baseSceneDistanceProvider()
    val shadowOptions = LightManager.ShadowOptions().apply {
      mapSize = resolution
      shadowCascades = cascades
      stable = true
      shadowFar = if (isExterior) {
        (baseDist * 2.2).coerceIn(45.0, 5000.0).toFloat()
      } else {
        (baseDist * 5.0).coerceIn(14.0, 45.0).toFloat()
      }
      cascadeSplitPositions = if (isExterior) floatArrayOf(0.28f, 0.62f) else floatArrayOf(0.5f)
      normalBias = if (isExterior) 0.90f else 0.8f
      constantBias = if (isExterior) 0.0008f else 0.0006f
      shadowBulbRadius = if (isExterior) 0.03f else 0.026f
      // Disable LiSPSM perspective warping & SSCS raymarching so directional shadow edges stay rock-steady while orbiting.
      lispsm = false
      screenSpaceContactShadows = false
      elvsm = false
      blurWidth = 1.6f
    }
    val intensity = 110000f
    sunDirection = floatArrayOf(-0.42f, -0.78f, -0.46f)
    LightManager.Builder(LightManager.Type.SUN)
      .color(1.0f, 0.95f, 0.86f)
      .intensity(intensity)
      .direction(sunDirection[0], sunDirection[1], sunDirection[2])
      .sunAngularRadius(3.2f)
      .sunHaloSize(10.0f)
      .sunHaloFalloff(80.0f)
      .castShadows(true)
      .shadowOptions(shadowOptions)
      .build(engine, entity)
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
    sunDirection = floatArrayOf(dx, dy, dz)

    val seasonVals = when (season) {
      "spring" -> floatArrayOf(0.98f, 1.00f, 0.97f, 1.05f, -0.04f, -0.04f, 1.10f, 1.14f)
      "autumn" -> floatArrayOf(1.00f, 0.86f, 0.68f, 0.88f, 0.16f, 0.02f, 1.14f, 1.14f)
      "winter" -> floatArrayOf(0.84f, 0.92f, 1.00f, 0.82f, -0.18f, 0.02f, 1.08f, 0.86f)
      else -> floatArrayOf(1.00f, 0.98f, 0.92f, 1.00f, 0.04f, 0.00f, 1.12f, 1.10f)
    }

    val sunR = state.sunR
    val sunG = state.sunG
    val sunB = state.sunB
    val exteriorEnv = exteriorEnvironmentProvider()
    val outdoorLight = VisualizationLightingAnimator.outdoorLightFactor(altitude, exteriorEnv != null)
    val sunIntensity = VisualizationLightingAnimator.sunIntensityFor(state, exteriorEnv != null)
    val environmentScale = if (isExterior) 1.0f else 0.48f
    val iblIntensity = state.iblBaseIntensity * state.seasonIblScale * (0.11f + 0.89f * outdoorLight) * environmentScale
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

    val lm = engine.lightManager
    val sunInstance = lm.getInstance(sun)
    if (sunInstance != 0) {
      lm.setDirection(sunInstance, dx, dy, dz)
      lm.setColor(sunInstance, sunR, sunG, sunB)
      val direct = if (isExterior) 1f else 1f - 0.94f * cloudCover * cloudCover
      lm.setIntensity(sunInstance, sunIntensity * direct)
      val dynamicAngularRadius = (state.baseAngularRadius + cloudCover * 3.2f).coerceIn(2.0f, 10.0f)
      lm.setSunAngularRadius(sunInstance, dynamicAngularRadius)
    }
    if (!isExterior) {
      val direct = 1f - 0.94f * cloudCover * cloudCover
      lastSunRgb = floatArrayOf(sunR, sunG, sunB)
      lastSunStrength = (sunIntensity * direct / 110000f).coerceIn(0f, 1.8f)
      lastSkyStrength = (0.25f + 0.75f * outdoorLight) * (1f - 0.18f * cloudCover)
      val skyGain = (0.06f + 0.94f * outdoorLight) * (1f - 0.22f * cloudCover)
      interiorLightRig.updateMood(preset, dx, dy, dz, skyGain, buildingLighting.intensity, buildingLighting.warmth)
      sample?.setLampIntensity(buildingLighting.intensity)
    }
    bounceRig.updateMood(preset, altitude, buildingLighting.intensity, buildingLighting.warmth)
    exteriorEnv?.setProceduralSkyVisible(true)
    val baseSceneDistance = baseSceneDistanceProvider()
    if (interactive) {
      (scene.indirectLight ?: ibl)?.intensity = iblIntensity
    } else {
      val giLight = globalIllumination.updateIndirectLight(
        reflectionCubemap = iblTexture,
        intensity = iblIntensity,
        sunDirection = sunDirection,
        altitudeDegrees = altitude,
        preset = preset,
        season = season,
        skyWarmth = skyWarmth,
        skyTint = skyTint,
        isExterior = isExterior,
      )
      if (giLight != null) {
        ibl?.let { engine.destroyIndirectLight(it) }
        ibl = null
      } else {
        ibl?.intensity = iblIntensity
      }
      globalIllumination.applyGtao(
        view = view,
        enabled = true,
        radius = aoRadius,
        intensity = aoIntensity,
        sunDirection = if (isExterior) sunDirection else interiorLightRig.primaryShadowDir,
        sceneDistance = baseSceneDistance,
        isExterior = isExterior,
      )
    }
    waterReflectionProvider()?.invalidate()

    postProcessing.applyColorGrading(
      preset = preset,
      season = season,
      wbTemp = seasonVals[4],
      wbTint = seasonVals[5],
      seasonContrast = seasonVals[6],
      seasonSaturation = seasonVals[7],
      isExterior = isExterior,
    )

    val evMult = Math.pow(2.0, exposureBias).toFloat().coerceIn(0.25f, 4.0f)
    val sensitivity = baseSensitivity * evMult * if (isExterior) 1f else 1.55f
    camera.setExposure(16f, 1f / 125f, sensitivity)
    val horizon = exteriorEnv?.updateLighting(sunDirection, altitude, season, cloudCover, skyHaze, skyWarmth, skyTint)
    view.fogOptions = View.FogOptions().apply {
      enabled = true
      val fogStart = if (isExterior) {
        (baseSceneDistance * 0.19).toFloat().coerceIn(3f, 65f)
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
          "winter" -> 1.25
          "autumn" -> 1.12
          else -> 1.0
        }
        val haze = skyHaze.coerceIn(0f, 1f)
        if (isExterior) {
          ((0.095 + 0.68 * haze * haze) * seasonalHaze / baseSceneDistance.coerceAtLeast(45.0)).toFloat()
        } else {
          ((0.065 + 0.65 * haze * haze) * seasonalHaze / 36.0).toFloat()
        }
      } else when (season) {
        "winter" -> 0.14f
        "autumn" -> 0.10f
        else -> 0.06f
      }
      color = if (horizon != null) {
        height = exteriorEnv?.groundY ?: 0f
        heightFalloff = (1.6 / baseSceneDistance.coerceAtLeast(55.0)).toFloat()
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
    exteriorEnv?.updateAtmosphere(
      altitude, cloudCover.toDouble(), skyHaze.toDouble(), preset == "golden", lightingPreview,
    )
    if (!interactive && !isExterior) {
      sample?.takeUnless { it.isLoading }?.let { loaded ->
        syncInteriorGiAndShadows(loaded, forceRebake = state.reBakeShadows)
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
      interiorGi.sampleSurfelsAndInvalidate(
        asset = asset,
        roomCenter = bounds.center,
        roomHalf = bounds.halfExtent,
        floorY = interiorFloorY,
        ceilingY = interiorCeilingY,
        resetIblSync = false,
      )
      val currentState = lightingAnimator.currentState()
      if (currentState != null) {
        renderLightingState(currentState, lightingPreview)
      } else {
        syncInteriorGiAndShadows(asset, forceRebake = true)
      }
    }
    setScreenSpaceReflections(!interactionResolution)
  }

  fun onMaterialChanged(asset: TexturedGltfAsset) {
    setScreenSpaceReflections(true)
    if (!isExterior) {
      val bounds = computeRoomBoundsIfInterior(asset, asset.bounds)
      interiorGi.sampleSurfelsAndInvalidate(
        asset = asset,
        roomCenter = bounds.center,
        roomHalf = bounds.halfExtent,
        floorY = interiorFloorY,
        ceilingY = interiorCeilingY,
        resetIblSync = true,
      )
      syncInteriorGiAndShadows(asset, forceRebake = true)
    }
  }

  fun setClayMode(enabled: Boolean) {
    val asset = sampleProvider()?.takeUnless { it.isLoading } ?: return
    asset.setClayMode(enabled)
    if (!isExterior) {
      val bounds = computeRoomBoundsIfInterior(asset, asset.bounds)
      globalIllumination.useRoomReflectance(if (enabled) null else asset.roomReflectance)
      interiorGi.sampleSurfelsAndInvalidate(
        asset = asset,
        roomCenter = bounds.center,
        roomHalf = bounds.halfExtent,
        floorY = interiorFloorY,
        ceilingY = interiorCeilingY,
        resetIblSync = true,
      )
      syncInteriorGiAndShadows(asset)
    }
  }

  fun setInteriorBackdrop(mode: String) {
    if (isExterior) return
    interiorGi.backdrop = mode
    exteriorEnvironmentProvider()?.setInteriorBackdrop(mode)
    rebuildInteriorIbl()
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
    val lightsWereAnimating = buildingLighting.isAnimating
    val lightsAnimating = buildingLighting.update(frameTimeNanos)
    if (lightsWereAnimating) {
      val lightVals = buildingLighting.uniformValues()
      asset?.setBuildingLighting(lightVals)
      backgroundCity?.setBuildingLighting(lightVals)
    }
    return lightsAnimating || lightingAnimator.isAnimating
  }

  fun updateInteractiveEffects() {
    val ssrEnabled = isExterior && !lightingPreview && !isInteractingOrPresenting()
    val aoEnabled = !lightingPreview
    setScreenSpaceReflections(ssrEnabled)
    globalIllumination.applyGtao(
      view = view,
      enabled = aoEnabled,
      radius = aoRadius,
      intensity = aoIntensity,
      sunDirection = if (isExterior) sunDirection else interiorLightRig.primaryShadowDir,
      sceneDistance = baseSceneDistanceProvider(),
      isExterior = isExterior,
      motionTier = false,
    )
  }

  fun setScreenSpaceReflections(enabled: Boolean) {
    val water = sampleProvider()?.hasAnimatedWater == true
    val baseDist = baseSceneDistanceProvider()
    val allowSsr = isExterior && enabled && !lightingPreview && (isCity || water || baseDist <= 150.0)
    view.screenSpaceReflectionsOptions = View.ScreenSpaceReflectionsOptions().apply {
      this.enabled = allowSsr
      bias = 0.04f
      maxDistance = when {
        isCity -> (baseDist * .12).coerceIn(70.0, 260.0).toFloat()
        water -> 12f
        isExterior -> 5.5f
        else -> 6.0f
      }
      stride = if (isExterior) 2.0f else 1.0f
      thickness = if (isCity) 1.2f else 0.12f
    }
  }

  fun updateBloom() {
    postProcessing.applyBloom(
      enabled = !lightingPreview,
      fixtureGlow = fixtureGlow,
      lowSun = lowSun,
      hasFixtures = bounceRig.isInstalled || (sampleProvider()?.interiorFixturePositions?.isNotEmpty() == true),
      isExterior = isExterior,
    )
  }

  private fun replaceIblTexture(cubemap: Texture) {
    iblTexture?.let(engine::destroyTexture)
    iblTexture = cubemap
  }

  private fun syncInteriorGiAndShadows(asset: TexturedGltfAsset, forceRebake: Boolean = false) {
    if (isExterior || asset.isLoading) return
    val bounds = computeRoomBoundsIfInterior(asset, asset.bounds)
    val cur = lightingAnimator.currentState()
    interiorGi.sync(
      asset = asset,
      bounds = bounds,
      floorY = interiorFloorY,
      preset = lastLightingPreset,
      sunDirection = sunDirection,
      sunRgb = lastSunRgb,
      sunStrength = lastSunStrength,
      skyStrength = lastSkyStrength,
      buildingLightIntensity = buildingLighting.intensity,
      buildingLightDensity = buildingLighting.density,
      interiorLightCount = interiorLightRig.lightCount,
      altitudeDegrees = cur?.altitudeDegrees ?: 26.0,
      season = cur?.season ?: "summer",
      skyWarmth = cur?.skyWarmth ?: 0.50f,
      skyTint = cur?.skyTint ?: "natural",
      currentIblIntensity = (scene.indirectLight ?: ibl)?.intensity ?: 10800f,
      forceRebake = forceRebake,
      onCubemapBuilt = ::replaceIblTexture,
    )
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
        sunDirection = sunDirection,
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
        sunDirection = sunDirection,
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
    interiorGi.destroy()
  }

  fun destroyPostAsset() {
    interiorLightRig.destroy()
    scene.removeEntity(sun)
    engine.destroyEntity(sun)
    EntityManager.get().destroy(sun)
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
}
