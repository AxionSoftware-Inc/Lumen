package com.example.viewer_flutter.renderer.lighting

import android.util.Log
import com.example.viewer_flutter.renderer.contracts.WindowPortal
import com.example.viewer_flutter.renderer.geometry.TexturedGltfAsset
import com.example.viewer_flutter.renderer.shadows.ShadowSystemModule
import com.google.android.filament.Box
import com.google.android.filament.Engine
import com.google.android.filament.Texture

/**
 * Coordinates interior spatial GI solving, window portal detection, directional
 * shadow-map baking (via [ShadowSystemModule]), bounce-rig application, and
 * room-oriented IBL cubemap rebuilding.
 */
internal class InteriorGiCoordinator(
  private val engine: Engine,
  private val globalIllumination: VisualizationGlobalIllumination,
  private val bounceRig: VisualizationBounceRig,
  private val shadowModule: ShadowSystemModule,
) {
  private val giSolver = InteriorGiSolver()

  var portals: List<WindowPortal> = emptyList()
    private set
  var allPortals: List<WindowPortal> = emptyList()
    private set
  var windowAngle: Double = 0.65
    private set
  var backdrop: String = "garden"

  private var lastGiFloorRgb: FloatArray? = null
  private var lastGiWallRgb: FloatArray? = null
  private var syncedIblWithGi = false

  fun detectPortals(
    asset: TexturedGltfAsset,
    center: FloatArray,
    half: FloatArray,
    detectedWindowAngle: Double,
    floorY: Float = center[1] - half[1],
    ceilingY: Float = center[1] + half[1],
  ): List<WindowPortal> {
    windowAngle = detectedWindowAngle
    val detected = InteriorWindowPortalDetector.detect(
      engine = engine,
      asset = asset,
      roomCenter = center,
      roomHalf = half,
      fallbackWindowYaw = detectedWindowAngle,
      floorY = floorY,
      ceilingY = ceilingY,
    )
    val wide = InteriorWindowPortalDetector.detect(
      engine = engine,
      asset = asset,
      roomCenter = center,
      roomHalf = half,
      fallbackWindowYaw = detectedWindowAngle,
      floorY = floorY,
      ceilingY = ceilingY,
      includeWidePerimeter = true,
      maxResults = 16,
    )
    val mergedAll = ArrayList<WindowPortal>(detected.size + wide.size)
    mergedAll.addAll(detected)
    for (cand in wide) {
      val duplicate = mergedAll.any { ex ->
        val dx = ex.center[0] - cand.center[0]
        val dz = ex.center[2] - cand.center[2]
        val dot = ex.inwardNormal[0] * cand.inwardNormal[0] + ex.inwardNormal[2] * cand.inwardNormal[2]
        dx * dx + dz * dz < 2.25f && dot > 0.78f
      }
      if (!duplicate) mergedAll.add(cand)
    }
    allPortals = mergedAll
    portals = detected
    globalIllumination.usePortals(detected)
    return detected
  }

  fun sampleSurfelsAndInvalidate(
    asset: TexturedGltfAsset,
    roomCenter: FloatArray,
    roomHalf: FloatArray,
    floorY: Float,
    ceilingY: Float,
    resetIblSync: Boolean = false,
    invalidateShadowGeometry: Boolean = true,
    clayMode: Boolean = false,
  ) {
    giSolver.sampleSurfels(
      engine = engine,
      asset = asset,
      roomCenter = roomCenter,
      roomHalf = roomHalf,
      floorY = floorY,
      ceilingY = ceilingY,
      clayMode = clayMode,
      clearCache = invalidateShadowGeometry,
    )
    if (invalidateShadowGeometry) {
      giSolver.invalidate()
      shadowModule.invalidateGeometry()
    }
    if (resetIblSync) {
      syncedIblWithGi = false
    }
  }

  fun sync(
    asset: TexturedGltfAsset,
    bounds: Box,
    floorY: Float,
    preset: String,
    sunDirection: FloatArray,
    sunRgb: FloatArray,
    sunStrength: Float,
    skyStrength: Float,
    buildingLightIntensity: Float,
    buildingLightDensity: Float,
    lampWarmth: Float = 0.72f,
    hasDedicatedFixtureRig: Boolean = false,
    interiorLightCount: Int,
    altitudeDegrees: Double,
    season: String,
    skyWarmth: Float,
    skyTint: String,
    currentIblIntensity: Float,
    forceRebake: Boolean,
    dominantLightDir: FloatArray = sunDirection,
    fixturePositions: List<FloatArray> = asset.interiorFixturePositions,
    cachePolicy: ShadowSystemModule.ShadowCachePolicy,
    reflectionCubemap: Texture? = null,
    focusCenter: FloatArray? = null,
    clayMode: Boolean = false,
    cameraFocusDistance: Double? = null,
    onCubemapBuilt: (Texture) -> Unit,
  ) {
    val roomCenter = bounds.center
    val roomHalf = bounds.halfExtent
    val fixtureStrength = when (preset) {
      "night" -> if (hasDedicatedFixtureRig) (1.25f * buildingLightIntensity).coerceIn(0f, 2.2f) else 0.70f * buildingLightIntensity
      "evening" -> if (hasDedicatedFixtureRig) (0.95f * buildingLightIntensity).coerceIn(0f, 1.8f) else 0.55f * buildingLightIntensity
      "golden" -> if (hasDedicatedFixtureRig) (0.34f * buildingLightIntensity).coerceIn(0f, 0.8f) else 0.18f * buildingLightIntensity
      else -> if (hasDedicatedFixtureRig && sunStrength < 0.05f) (0.18f * buildingLightIntensity).coerceIn(0f, 0.5f) else 0f
    }
    val w = lampWarmth.coerceIn(0f, 1f)
    val fixtureRgb = floatArrayOf(1.0f, (0.90f - 0.18f * w).coerceIn(0.62f, 0.96f), (0.72f - 0.36f * w).coerceIn(0.32f, 0.82f))
    val lightKey = "$preset|" +
      "${(sunDirection[0] * 100).toInt()}_${(sunDirection[1] * 100).toInt()}_${(sunDirection[2] * 100).toInt()}|" +
      "${(buildingLightIntensity * 10).toInt()}_${(buildingLightDensity * 10).toInt()}_${(w * 10).toInt()}_$interiorLightCount"
    if (forceRebake) {
      giSolver.invalidate()
      shadowModule.invalidateCache()
    }
    val skyRgb = when (preset) {
      "golden" -> floatArrayOf(0.68f, 0.74f, 0.98f)
      "evening" -> floatArrayOf(0.38f, 0.56f, 1.0f)
      "night" -> floatArrayOf(0.28f, 0.44f, 0.94f)
      else -> floatArrayOf(0.84f, 0.92f, 1.0f)
    }
    val sunPortals = allPortals.ifEmpty { portals }
    val giSolution = giSolver.solveIfDirty(
      lightKey = "$lightKey|clay=$clayMode|$sunStrength|$skyStrength|${(fixtureStrength * 10).toInt()}|${sunRgb.contentHashCode()}",
      sunDirection = sunDirection,
      sunRgb = sunRgb,
      sunStrength = sunStrength,
      portals = sunPortals,
      skyRgb = skyRgb,
      skyStrength = skyStrength,
      roomCenter = roomCenter,
      roomHalf = roomHalf,
      floorY = floorY,
      fixturePositions = fixturePositions,
      fixtureRgb = fixtureRgb,
      fixtureStrength = fixtureStrength,
      clayMode = clayMode,
    )
    if (giSolution != null) {
      bounceRig.applyGiSolution(giSolution, preset, altitudeDegrees, hasDedicatedFixtureRig = hasDedicatedFixtureRig)
      val shBounceChanged = globalIllumination.useGiBounce(
        floorBleedRgb = giSolution.floorBleedRgb,
        wallBleedRgb = giSolution.wallBleedRgb,
        deepFillRgb = giSolution.deepFillRgb,
        fixtureBounceStrength = fixtureStrength,
      )
      lastGiFloorRgb = giSolution.avgFloorRgb
      lastGiWallRgb = giSolution.avgWallRgb
      if (!syncedIblWithGi) {
        syncedIblWithGi = true
        rebuildIbl(
          intensity = currentIblIntensity,
          sunDirection = sunDirection,
          altitudeDegrees = altitudeDegrees,
          preset = preset,
          season = season,
          skyWarmth = skyWarmth,
          skyTint = skyTint,
          floorRgb = giSolution.avgFloorRgb,
          wallRgb = giSolution.avgWallRgb,
          onCubemapBuilt = onCubemapBuilt,
        )
      } else if (shBounceChanged && reflectionCubemap != null) {
        globalIllumination.updateIndirectLight(
          reflectionCubemap = reflectionCubemap,
          intensity = currentIblIntensity,
          sunDirection = sunDirection,
          altitudeDegrees = altitudeDegrees,
          preset = preset,
          season = season,
          skyWarmth = skyWarmth,
          skyTint = skyTint,
          isExterior = false,
          forceRebuild = true,
        )
      }
    }
    shadowModule.bakeInteriorCache(
      asset = asset,
      materialsLayout = asset.materialsLayout,
      bounds = bounds,
      floorY = floorY,
      dominantLightDir = dominantLightDir,
      lightKey = lightKey,
      portals = portals,
      fixturePositions = fixturePositions,
      sunDirection = sunDirection,
      sunStrength = sunStrength,
      skyStrength = skyStrength,
      preset = preset,
      cachePolicy = cachePolicy,
      giPrimitivesFor = asset::giPrimitives,
      focusCenter = focusCenter,
      clayMode = clayMode,
      cameraFocusDistance = cameraFocusDistance,
    )
  }

  fun rebuildIbl(
    intensity: Float,
    sunDirection: FloatArray,
    altitudeDegrees: Double,
    preset: String,
    season: String,
    skyWarmth: Float,
    skyTint: String,
    floorRgb: FloatArray? = lastGiFloorRgb,
    wallRgb: FloatArray? = lastGiWallRgb,
    onCubemapBuilt: (Texture) -> Unit,
  ) {
    runCatching {
      VisualizationInteriorIbl.build(
        engine = engine,
        windowYaw = windowAngle,
        floorRgb = floorRgb,
        wallRgb = wallRgb,
        backdrop = backdrop,
        portals = portals,
        preset = preset,
      )
    }.onSuccess { cubemap ->
      onCubemapBuilt(cubemap)
      globalIllumination.updateIndirectLight(
        reflectionCubemap = cubemap,
        intensity = intensity,
        sunDirection = sunDirection,
        altitudeDegrees = altitudeDegrees,
        preset = preset,
        season = season,
        skyWarmth = skyWarmth,
        skyTint = skyTint,
        isExterior = false,
        forceRebuild = true,
      )
    }.onFailure {
      Log.w("LumenSample", "Could not build interior reflection cubemap", it)
    }
  }

  fun sunCoverage(sunDirection: FloatArray): Float =
    giSolver.sunCoverageFraction(sunDirection, allPortals.ifEmpty { portals })

  fun sunReachesInterior(sunDirection: FloatArray): Boolean =
    giSolver.sunReachesInterior(sunDirection, allPortals.ifEmpty { portals })

  fun sunReachesCameraZone(
    sunDirection: FloatArray,
    focusCenter: FloatArray?,
    zoneRadius: Float,
  ): Boolean = giSolver.sunReachesCameraZone(sunDirection, allPortals.ifEmpty { portals }, focusCenter, zoneRadius)

  fun destroy() {
    giSolver.destroy()
  }
}
