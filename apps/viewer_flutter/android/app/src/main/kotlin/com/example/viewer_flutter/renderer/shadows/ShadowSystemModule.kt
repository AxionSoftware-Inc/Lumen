package com.example.viewer_flutter.renderer.shadows

import android.util.Log
import com.example.viewer_flutter.renderer.contracts.ShadowCacheAssetSource
import com.example.viewer_flutter.renderer.contracts.WindowPortal
import com.example.viewer_flutter.renderer.materials.VisualizationGlbMaterials
import com.google.android.filament.Box
import com.google.android.filament.Engine
import com.google.android.filament.LightManager
import com.google.android.filament.Scene
import com.google.android.filament.View
import kotlin.math.max

/**
 * Standalone Shadow System Module for Lumen.
 *
 * Centralizes all real-time and cached shadow subsystems in one place:
 * 1. View-level soft shadow filtering (`DPCF` contact-hardening vs fast `PCF` motion).
 * 2. Directional `SUN` and interior window-portal `FOCUSED_SPOT` [LightManager.ShadowOptions].
 * 3. Screen-space contact shadow (`SSCT`) parameters.
 * 4. Multi-source interior floor/rug/tabletop shadow baking ([VisualizationShadowCache]).
 *
 * Geometry LOD classification ([ShadowCasterLodPolicy]) and QEM shadow proxies
 * ([ShadowProxyController] / [ShadowProxyOptimizer]) also reside in this package.
 */
internal class ShadowSystemModule(
  engine: Engine,
  scene: Scene,
) {
  private val shadowCache = VisualizationShadowCache(engine, scene)
  private var lastViewShadowKey: String = ""

  fun applyViewSoftShadows(
    view: View,
    contactHardening: Boolean = true,
    isExterior: Boolean = true,
    studioQuality: Int = 0,
    motionTier: Boolean = false,
  ) {
    val shadowKey = "$isExterior|$contactHardening|$studioQuality|$motionTier"
    if (shadowKey == lastViewShadowKey) return
    lastViewShadowKey = shadowKey
    val spec = resolveSoftShadowSpec(
      contactHardening = contactHardening,
      isExterior = isExterior,
      studioQuality = studioQuality,
      motionTier = motionTier,
    )
    if (!spec.useDpcf) {
      view.setShadowType(View.ShadowType.PCF)
      return
    }
    view.setShadowType(View.ShadowType.DPCF)
    view.softShadowOptions = View.SoftShadowOptions().apply {
      penumbraScale = spec.penumbraScale
      penumbraRatioScale = spec.penumbraRatioScale
    }
  }

  fun invalidateCache() {
    shadowCache.invalidate()
  }

  fun bakeInteriorCache(
    asset: ShadowCacheAssetSource,
    materialsLayout: VisualizationGlbMaterials?,
    bounds: Box,
    floorY: Float,
    dominantLightDir: FloatArray,
    lightKey: String,
    portals: List<WindowPortal>,
    fixturePositions: List<FloatArray>,
    sunDirection: FloatArray,
    sunStrength: Float,
    skyStrength: Float,
    preset: String,
  ) {
    runCatching {
      shadowCache.updateIfLightsChanged(
        asset = asset,
        materialsLayout = materialsLayout,
        bounds = bounds,
        floorY = floorY,
        dominantLightDir = dominantLightDir,
        lightKey = lightKey,
        isExterior = false,
        portals = portals,
        fixturePositions = fixturePositions,
        sunDirection = sunDirection,
        sunStrength = sunStrength,
        skyStrength = skyStrength,
        preset = preset,
      )
    }.onFailure {
      Log.w("LumenSample", "Shadow cache bake failed", it)
    }
  }

  fun destroy() {
    shadowCache.destroy()
  }

  companion object {
    data class SoftShadowSpec(
      val useDpcf: Boolean,
      val penumbraScale: Float = 1.0f,
      val penumbraRatioScale: Float = 1.0f,
    )

    data class SunShadowSpec(
      val mapSize: Int,
      val cascades: Int,
      val stable: Boolean,
      val shadowFar: Float,
      val cascadeSplits: FloatArray,
      val normalBias: Float,
      val constantBias: Float,
      val shadowBulbRadius: Float,
      val blurWidth: Float,
    )

    data class WindowShadowSpec(
      val mapSize: Int,
      val cascades: Int,
      val stable: Boolean,
      val shadowNearHint: Float,
      val shadowFarHint: Float,
      val normalBias: Float,
      val constantBias: Float,
      val shadowBulbRadius: Float,
    )

    data class SsctSpec(
      val enabled: Boolean,
      val lightConeRad: Float,
      val intensity: Float,
      val shadowDistance: Float,
      val contactDistanceMax: Float,
      val depthBias: Float,
      val depthSlopeBias: Float,
      val sampleCount: Int,
      val rayCount: Int,
      val minUpComponent: Float,
    )

    fun resolveSoftShadowSpec(
      contactHardening: Boolean,
      isExterior: Boolean,
      studioQuality: Int,
      motionTier: Boolean,
    ): SoftShadowSpec {
      if (studioQuality >= 2) {
        return SoftShadowSpec(
          useDpcf = true,
          penumbraScale = 1.45f,
          penumbraRatioScale = if (isExterior) 2.25f else 2.65f,
        )
      }
      if (motionTier || !contactHardening) {
        return SoftShadowSpec(useDpcf = false)
      }
      return SoftShadowSpec(
        useDpcf = true,
        penumbraScale = if (isExterior) 1.05f else 0.92f,
        penumbraRatioScale = if (isExterior) 1.85f else 1.75f,
      )
    }

    fun resolveSunShadowSpec(
      isExterior: Boolean,
      baseSceneDistance: Double,
      motion: Boolean,
      resolution: Int,
      cascades: Int,
      studioExport: Boolean = false,
    ): SunShadowSpec {
      val shadowFar = if (isExterior) {
        val maxDist = when {
          studioExport -> if (baseSceneDistance > 140.0) 1800.0 else 160.0
          motion -> 95.0
          baseSceneDistance > 140.0 -> 1400.0
          else -> 95.0
        }
        val factor = if (studioExport) 2.5 else if (motion) 1.4 else 2.0
        val minDist = if (studioExport) 55.0 else if (motion) 30.0 else 38.0
        (baseSceneDistance * factor).coerceIn(minDist, maxDist).toFloat()
      } else {
        (baseSceneDistance * 3.2).coerceIn(14.0, 22.0).toFloat()
      }
      val splits = when {
        cascades >= 3 -> floatArrayOf(0.26f, 0.60f)
        cascades == 2 -> floatArrayOf(0.32f)
        else -> floatArrayOf(0.5f)
      }
      val normalBias = if (isExterior) {
        (0.95 + baseSceneDistance * 0.003).coerceIn(0.95, 1.85).toFloat()
      } else if (studioExport) {
        0.22f
      } else {
        0.16f
      }
      val constantBias = if (isExterior) {
        (baseSceneDistance * 0.000018).coerceIn(0.00065, 0.0036).toFloat()
      } else {
        0.00018f
      }
      val bulbRadius = if (studioExport) {
        if (isExterior) 0.10f else 0.14f
      } else {
        if (isExterior) 0.11f else 0.13f
      }
      val blurWidth = if (studioExport) {
        if (isExterior) 3.4f else 3.5f
      } else {
        if (isExterior) 4.4f else 0.0f
      }
      return SunShadowSpec(
        mapSize = resolution,
        cascades = cascades,
        stable = true,
        shadowFar = shadowFar,
        cascadeSplits = splits,
        normalBias = normalBias,
        constantBias = constantBias,
        shadowBulbRadius = bulbRadius,
        blurWidth = blurWidth,
      )
    }

    fun buildSunShadowOptions(
      isExterior: Boolean,
      baseSceneDistance: Double,
      motion: Boolean,
      resolution: Int,
      cascades: Int,
      studioExport: Boolean = false,
    ): LightManager.ShadowOptions {
      val spec = resolveSunShadowSpec(isExterior, baseSceneDistance, motion, resolution, cascades, studioExport)
      return LightManager.ShadowOptions().apply {
        mapSize = spec.mapSize
        shadowCascades = spec.cascades
        stable = spec.stable
        shadowFar = spec.shadowFar
        cascadeSplitPositions = spec.cascadeSplits
        normalBias = spec.normalBias
        constantBias = spec.constantBias
        shadowBulbRadius = spec.shadowBulbRadius
        lispsm = false
        screenSpaceContactShadows = false
        elvsm = false
        blurWidth = spec.blurWidth
      }
    }

    fun resolveWindowPortalShadowSpec(clampedHoriz: Float): WindowShadowSpec = WindowShadowSpec(
      mapSize = 512,
      cascades = 1,
      stable = true,
      shadowNearHint = 0.22f,
      shadowFarHint = max(clampedHoriz * 2.0f, 16.0f),
      normalBias = 0.16f,
      constantBias = 0.00022f,
      shadowBulbRadius = 0.24f,
    )

    fun buildWindowPortalShadowOptions(clampedHoriz: Float): LightManager.ShadowOptions {
      val spec = resolveWindowPortalShadowSpec(clampedHoriz)
      return LightManager.ShadowOptions().apply {
        mapSize = spec.mapSize
        shadowCascades = spec.cascades
        stable = spec.stable
        shadowNearHint = spec.shadowNearHint
        shadowFarHint = spec.shadowFarHint
        normalBias = spec.normalBias
        constantBias = spec.constantBias
        shadowBulbRadius = spec.shadowBulbRadius
        screenSpaceContactShadows = false
        elvsm = false
        blurWidth = 0f
      }
    }

    fun resolveSsctSpec(
      aoEnabled: Boolean,
      sceneDistance: Double,
      isExterior: Boolean,
      motionTier: Boolean,
      studioQuality: Int,
    ): SsctSpec = SsctSpec(
      enabled = aoEnabled && !isExterior && (!motionTier || studioQuality > 0),
      lightConeRad = if (isExterior) 0.42f else 0.68f,
      intensity = when {
        isExterior -> 0.28f
        studioQuality >= 2 -> 0.46f
        else -> 0.38f
      },
      shadowDistance = when {
        isExterior -> (sceneDistance * 0.05).coerceIn(0.25, 4.0).toFloat()
        studioQuality >= 2 -> 0.62f
        else -> 0.48f
      },
      contactDistanceMax = when {
        isExterior -> (sceneDistance * 0.015).coerceIn(0.08, 1.5).toFloat()
        studioQuality >= 2 -> 0.22f
        else -> 0.18f
      },
      depthBias = if (isExterior) (sceneDistance * 0.00028).coerceIn(0.01, 0.055).toFloat() else 0.012f,
      depthSlopeBias = if (isExterior) 0.02f else 0.022f,
      sampleCount = when {
        isExterior -> 4
        studioQuality >= 2 -> 8
        studioQuality == 1 -> 5
        motionTier -> 2
        else -> 3
      },
      rayCount = if (!isExterior && studioQuality >= 2) 2 else 1,
      minUpComponent = if (isExterior) 0.05f else 0.40f,
    )

    fun applySsctOptions(
      options: View.AmbientOcclusionOptions,
      aoEnabled: Boolean,
      sunDirection: FloatArray,
      sceneDistance: Double,
      isExterior: Boolean,
      motionTier: Boolean,
      studioQuality: Int,
    ) {
      val spec = resolveSsctSpec(aoEnabled, sceneDistance, isExterior, motionTier, studioQuality)
      options.apply {
        ssctEnabled = spec.enabled
        ssctLightDirection = floatArrayOf(
          -sunDirection[0],
          (-sunDirection[1]).coerceAtLeast(spec.minUpComponent),
          -sunDirection[2],
        )
        ssctLightConeRad = spec.lightConeRad
        ssctIntensity = spec.intensity
        ssctShadowDistance = spec.shadowDistance
        ssctContactDistanceMax = spec.contactDistanceMax
        ssctDepthBias = spec.depthBias
        ssctDepthSlopeBias = spec.depthSlopeBias
        ssctSampleCount = spec.sampleCount
        ssctRayCount = spec.rayCount
      }
    }
  }
}
