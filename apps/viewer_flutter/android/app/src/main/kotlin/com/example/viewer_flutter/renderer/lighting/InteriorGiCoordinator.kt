package com.example.viewer_flutter.renderer.lighting

import android.util.Log
import com.example.viewer_flutter.renderer.geometry.TexturedGltfAsset
import com.example.viewer_flutter.renderer.shadows.VisualizationShadowCache
import com.google.android.filament.Box
import com.google.android.filament.Engine
import com.google.android.filament.Scene
import com.google.android.filament.Texture

/**
 * Coordinates interior spatial GI solving, window portal detection, directional
 * shadow-map baking ([VisualizationShadowCache]), bounce-rig application, and
 * room-oriented IBL cubemap rebuilding.
 */
internal class InteriorGiCoordinator(
  private val engine: Engine,
  scene: Scene,
  private val globalIllumination: VisualizationGlobalIllumination,
  private val bounceRig: VisualizationBounceRig,
) {
  private val shadowCache = VisualizationShadowCache(engine, scene)
  private val giSolver = InteriorGiSolver()

  var portals: List<InteriorWindowPortalDetector.WindowPortal> = emptyList()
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
  ): List<InteriorWindowPortalDetector.WindowPortal> {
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
  ) {
    giSolver.sampleSurfels(engine, asset, roomCenter, roomHalf, floorY, ceilingY)
    giSolver.invalidate()
    if (resetIblSync) {
      syncedIblWithGi = false
    } else {
      shadowCache.invalidate()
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
    interiorLightCount: Int,
    altitudeDegrees: Double,
    season: String,
    skyWarmth: Float,
    skyTint: String,
    currentIblIntensity: Float,
    forceRebake: Boolean,
    dominantLightDir: FloatArray = sunDirection,
    onCubemapBuilt: (Texture) -> Unit,
  ) {
    val roomCenter = bounds.center
    val roomHalf = bounds.halfExtent
    val lightKey = "$preset|" +
      "${(sunDirection[0] * 100).toInt()}_${(sunDirection[1] * 100).toInt()}_${(sunDirection[2] * 100).toInt()}|" +
      "${(buildingLightIntensity * 10).toInt()}_${(buildingLightDensity * 10).toInt()}_$interiorLightCount"
    if (forceRebake) {
      giSolver.invalidate()
      shadowCache.invalidate()
    }
    val skyRgb = when (preset) {
      "golden" -> floatArrayOf(1.0f, 0.80f, 0.58f)
      "evening" -> floatArrayOf(0.54f, 0.68f, 1.0f)
      "night" -> floatArrayOf(0.38f, 0.50f, 0.92f)
      else -> floatArrayOf(0.88f, 0.94f, 1.0f)
    }
    val giSolution = giSolver.solveIfDirty(
      lightKey = "$lightKey|$sunStrength|$skyStrength|${sunRgb.contentHashCode()}",
      sunDirection = sunDirection,
      sunRgb = sunRgb,
      sunStrength = sunStrength,
      portals = portals,
      skyRgb = skyRgb,
      skyStrength = skyStrength,
      roomCenter = roomCenter,
      roomHalf = roomHalf,
      floorY = floorY,
    )
    if (giSolution != null) {
      bounceRig.applyGiSolution(giSolution, preset, altitudeDegrees)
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
      }
    }
    runCatching {
      shadowCache.updateIfLightsChanged(
        asset = asset,
        bounds = bounds,
        floorY = floorY,
        dominantLightDir = dominantLightDir,
        lightKey = lightKey,
        isExterior = false,
        portals = portals,
        fixturePositions = asset.interiorFixturePositions,
        sunDirection = sunDirection,
        sunStrength = sunStrength,
        skyStrength = skyStrength,
        preset = preset,
      )
    }.onFailure {
      Log.w("LumenSample", "Shadow cache bake failed", it)
    }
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

  fun destroy() {
    shadowCache.destroy()
    giSolver.destroy()
  }
}
