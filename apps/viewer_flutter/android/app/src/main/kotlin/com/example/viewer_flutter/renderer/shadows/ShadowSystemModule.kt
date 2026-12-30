package com.example.viewer_flutter.renderer.shadows

import android.util.Log
import com.example.viewer_flutter.renderer.contracts.ShadowCacheAssetSource
import com.example.viewer_flutter.renderer.contracts.ShadowEngineApi
import com.example.viewer_flutter.renderer.contracts.WindowPortal
import com.example.viewer_flutter.renderer.materials.VisualizationGlbMaterials
import com.google.android.filament.Box
import com.google.android.filament.Engine
import com.google.android.filament.LightManager
import com.google.android.filament.Scene
import com.google.android.filament.View
import kotlin.math.max

/**
 * Standalone Unified Shadow System Module for Lumen.
 *
 * Centralizes every real-time and cached shadow decision in one policy resolver:
 * 1. Exclusive real-time primary shadow caster selection ([resolveShadowPlan]):
 *    at most ONE real-time shadow-casting light is active per frame (`SUN` or
 *    `WINDOW_PORTAL` or `NONE`), eliminating redundant dual shadow passes and
 *    preventing interior light leaks when sun shadows are turned off.
 * 2. View-level soft shadow filtering (`DPCF` contact-hardening vs fast `PCF` motion).
 * 3. Directional `SUN` and interior window-portal `FOCUSED_SPOT` [LightManager.ShadowOptions].
 * 4. Screen-space contact shadow (`SSCT`) parameters.
 * 5. Two-stage background-baked interior floor/rug/tabletop shadow cache
 *    ([VisualizationShadowCache]) with de-duplicated blending weights.
 *
 * Geometry LOD classification ([ShadowCasterLodPolicy]) and QEM shadow proxies
 * ([ShadowProxyController] / [ShadowProxyOptimizer]) also reside in this package.
 */
internal class ShadowSystemModule(
  engine: Engine,
  scene: Scene,
  onCacheReady: () -> Unit = {},
) : ShadowEngineApi {
  private val shadowCache = VisualizationShadowCache(engine, scene, onCacheReady)
  private var lastViewShadowKey: String = ""
  private var lastPrimaryCaster: RealtimeShadowCaster = RealtimeShadowCaster.NONE

  override fun resolvePlan(ctx: ShadowSceneContext): ShadowPlan = resolveShadowPlan(ctx)

  override fun notifyPrimaryCaster(caster: RealtimeShadowCaster) = setPrimaryCaster(caster)

  override fun syncViewSoftShadows(
    view: View,
    isExterior: Boolean,
    studioQuality: Int,
    motionTier: Boolean,
  ) = applyViewSoftShadows(
    view = view,
    contactHardening = true,
    isExterior = isExterior,
    studioQuality = studioQuality,
    motionTier = motionTier,
  )

  fun setPrimaryCaster(caster: RealtimeShadowCaster) {
    lastPrimaryCaster = caster
  }

  fun applyViewSoftShadows(
    view: View,
    contactHardening: Boolean = true,
    isExterior: Boolean = true,
    studioQuality: Int = 0,
    motionTier: Boolean = false,
  ) {
    val effectiveMotion = isExterior && motionTier
    val isSunlessInterior = !isExterior && lastPrimaryCaster != RealtimeShadowCaster.SUN
    val shadowKey = "$isExterior|$isSunlessInterior|$contactHardening|$studioQuality|$effectiveMotion"
    if (shadowKey == lastViewShadowKey) return
    lastViewShadowKey = shadowKey
    val spec = resolveSoftShadowSpec(
      contactHardening = contactHardening,
      isExterior = isExterior,
      studioQuality = studioQuality,
      motionTier = motionTier,
      sunlessPortal = isSunlessInterior,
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

  /** Invalidates only the dynamic light-dependent composite (keeps static contact/ambient/tabletop masks). */
  fun invalidateCache() {
    shadowCache.invalidate()
  }

  /** Invalidates both static geometry masks and dynamic composite (call on asset load, material change, or clay toggle). */
  fun invalidateGeometry() {
    shadowCache.invalidateGeometry()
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
    cachePolicy: ShadowCachePolicy = defaultInteriorCachePolicy(sunEnters = false, lowLight = false),
    giPrimitivesFor: (Int) -> List<VisualizationGlbMaterials.Primitive>? = { null },
    focusCenter: FloatArray? = null,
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
        cachePolicy = cachePolicy,
        giPrimitivesFor = giPrimitivesFor,
        focusCenter = focusCenter,
      )
    }.onFailure {
      Log.w("LumenSample", "Shadow cache bake failed", it)
    }
  }

  fun destroy() {
    shadowCache.destroy()
  }

  enum class RealtimeShadowCaster { NONE, SUN, WINDOW_PORTAL }

  data class ShadowSceneContext(
    val isExterior: Boolean,
    val preset: String,
    val altitudeDegrees: Double,
    val cloudCover: Float,
    val hasPortals: Boolean,
    val primaryPortalSkyVis: Float,
    val maxPortalSunDot: Float,
    val previousCaster: RealtimeShadowCaster = RealtimeShadowCaster.NONE,
    val motionTier: Boolean = false,
    val studioQuality: Int = 0,
    val baseSceneDistance: Double = 10.0,
    val aoEnabled: Boolean = true,
    val sunReachesInterior: Boolean = true,
  )

  data class ShadowCachePolicy(
    val enabled: Boolean,
    val contactWeight: Float,
    val ambientWeight: Float,
    val directionalMidWeight: Float,
    val directionalFarWeight: Float,
    val portalWeight: Float,
    val portalSecondaryBlend: Float,
  ) {
    fun cacheKey(): String =
      "$enabled|${(contactWeight * 100).toInt()}_${(ambientWeight * 100).toInt()}_" +
        "${(directionalMidWeight * 100).toInt()}_${(directionalFarWeight * 100).toInt()}_" +
        "${(portalWeight * 100).toInt()}_${(portalSecondaryBlend * 100).toInt()}"
  }

  data class ShadowPlan(
    val primaryCaster: RealtimeShadowCaster,
    val sunCastShadows: Boolean,
    val windowSpotCastShadows: Boolean,
    val sunInteriorDirectScale: Float,
    val softShadowSpec: SoftShadowSpec,
    val ssctSpec: SsctSpec,
    val cachePolicy: ShadowCachePolicy,
  )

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

    data class FixtureShadowSpec(
      val category: String,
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

    private fun defaultInteriorCachePolicy(sunEnters: Boolean, lowLight: Boolean): ShadowCachePolicy =
      if (sunEnters) {
        // Real-time 2-cascade DPCF sun shadow handles all interior sunlight geometry cleanly.
        ShadowCachePolicy(
          enabled = false,
          contactWeight = 0f,
          ambientWeight = 0f,
          directionalMidWeight = 0f,
          directionalFarWeight = 0f,
          portalWeight = 0f,
          portalSecondaryBlend = 0f,
        )
      } else {
        // Sunless interiors layer soft 3D under-furniture ambient & contact GI occlusion (zero 2D
        // directional stripes) beneath real-time 1024px DPCF window-portal sky shadows + GTAO/SSCT.
        ShadowCachePolicy(
          enabled = true,
          contactWeight = if (lowLight) 0.84f else 0.78f,
          ambientWeight = if (lowLight) 0.94f else 0.90f,
          directionalMidWeight = 0f,
          directionalFarWeight = 0f,
          portalWeight = 0.16f,
          portalSecondaryBlend = 0f,
        )
      }

    /**
     * Single source of truth for real-time and cached shadows across exterior,
     * sunlit interior, shaded interior, evening, and night modes.
     *
     * Strict invariants:
     * - NEVER enables both `sunCastShadows` and `windowSpotCastShadows` simultaneously.
     * - In interiors, `sunInteriorDirectScale == 0f` whenever `sunCastShadows == false`
     *   so disabled sun shadows can never leak through opaque walls.
     */
    fun resolveShadowPlan(ctx: ShadowSceneContext): ShadowPlan {
      val softSpec = resolveSoftShadowSpec(
        contactHardening = true,
        isExterior = ctx.isExterior,
        studioQuality = ctx.studioQuality,
        motionTier = ctx.motionTier,
      )
      val ssctSpec = resolveSsctSpec(
        aoEnabled = ctx.aoEnabled,
        sceneDistance = ctx.baseSceneDistance,
        isExterior = ctx.isExterior,
        motionTier = ctx.motionTier,
        studioQuality = ctx.studioQuality,
      )

      if (ctx.isExterior) {
        val primary = if (ctx.altitudeDegrees > -2.0) RealtimeShadowCaster.SUN else RealtimeShadowCaster.NONE
        return ShadowPlan(
          primaryCaster = primary,
          sunCastShadows = primary == RealtimeShadowCaster.SUN,
          windowSpotCastShadows = false,
          sunInteriorDirectScale = 1.0f,
          softShadowSpec = softSpec,
          ssctSpec = ssctSpec,
          cachePolicy = ShadowCachePolicy(
            enabled = false,
            contactWeight = 0f,
            ambientWeight = 0f,
            directionalMidWeight = 0f,
            directionalFarWeight = 0f,
            portalWeight = 0f,
            portalSecondaryBlend = 0f,
          ),
        )
      }

      val isDayLike = ctx.preset == "daylight" || ctx.preset == "golden" || ctx.preset == "studio"
      val isCloudBlocked = ctx.cloudCover >= 0.88f
      val isSunAboveHorizon = ctx.altitudeDegrees > 2.0
      val enterThreshold = 0.16f
      val exitThreshold = 0.08f

      val sunEnters: Boolean
      val directScale: Float
      if (!ctx.hasPortals) {
        sunEnters = isDayLike && isSunAboveHorizon && !isCloudBlocked && ctx.sunReachesInterior
        directScale = if (sunEnters) 1.0f else 0.0f
      } else {
        val portalDotAllows = if (ctx.previousCaster == RealtimeShadowCaster.SUN) {
          ctx.maxPortalSunDot > exitThreshold
        } else {
          ctx.maxPortalSunDot > enterThreshold
        }
        val skyAllows = ctx.primaryPortalSkyVis >= 0.26f
        sunEnters = isDayLike && isSunAboveHorizon && !isCloudBlocked && portalDotAllows && skyAllows && ctx.sunReachesInterior
        directScale = if (sunEnters) {
          ((ctx.maxPortalSunDot - exitThreshold) / 0.16f).coerceIn(0.05f, 1.0f)
        } else {
          0.0f
        }
      }

      val primary = if (sunEnters) RealtimeShadowCaster.SUN else RealtimeShadowCaster.WINDOW_PORTAL
      val lowLight = ctx.preset == "evening" || ctx.preset == "night" || !sunEnters
      return ShadowPlan(
        primaryCaster = primary,
        sunCastShadows = primary == RealtimeShadowCaster.SUN,
        windowSpotCastShadows = primary == RealtimeShadowCaster.WINDOW_PORTAL,
        sunInteriorDirectScale = if (primary == RealtimeShadowCaster.SUN) directScale else 0.0f,
        softShadowSpec = softSpec,
        ssctSpec = ssctSpec,
        cachePolicy = defaultInteriorCachePolicy(sunEnters = sunEnters, lowLight = lowLight),
      )
    }

    fun resolveSoftShadowSpec(
      contactHardening: Boolean,
      isExterior: Boolean,
      studioQuality: Int,
      motionTier: Boolean,
      sunlessPortal: Boolean = false,
    ): SoftShadowSpec {
      if (studioQuality >= 2) {
        return SoftShadowSpec(
          useDpcf = true,
          penumbraScale = if (sunlessPortal) 1.75f else 1.45f,
          penumbraRatioScale = when {
            isExterior -> 2.25f
            sunlessPortal -> 3.15f
            else -> 2.65f
          },
        )
      }
      // Keep DPCF continuous in interiors during orbit/walk motion so shadows never snap
      // between hard PCF and soft DPCF and Filament never switches shader variants on touch up/down.
      if (!contactHardening || (isExterior && motionTier)) {
        return SoftShadowSpec(useDpcf = false)
      }
      return SoftShadowSpec(
        useDpcf = true,
        penumbraScale = when {
          isExterior -> 1.05f
          sunlessPortal -> 1.15f
          else -> 0.92f
        },
        penumbraRatioScale = when {
          isExterior -> 1.85f
          sunlessPortal -> 2.10f
          else -> 2.05f
        },
      )
    }

    fun resolveSunShadowSpec(
      isExterior: Boolean,
      baseSceneDistance: Double,
      motion: Boolean,
      resolution: Int,
      cascades: Int,
      studioExport: Boolean = false,
      enclosedRoom: Boolean = false,
    ): SunShadowSpec {
      val shadowFar = if (isExterior) {
        if (enclosedRoom && !studioExport) {
          26.0f
        } else {
          val maxDist = when {
            studioExport -> if (baseSceneDistance > 140.0) 1800.0 else 160.0
            motion -> 95.0
            baseSceneDistance > 140.0 -> 1400.0
            else -> 95.0
          }
          val factor = if (studioExport) 2.5 else if (motion) 1.4 else 2.0
          val minDist = if (studioExport) 55.0 else if (motion) 30.0 else 38.0
          (baseSceneDistance * factor).coerceIn(minDist, maxDist).toFloat()
        }
      } else {
        (baseSceneDistance * 2.5).coerceIn(11.0, 22.0).toFloat()
      }
      val splits = when {
        cascades >= 3 -> if (isExterior) floatArrayOf(0.26f, 0.60f) else floatArrayOf(0.20f, 0.54f)
        cascades == 2 -> if (isExterior) floatArrayOf(0.32f) else floatArrayOf(0.24f)
        else -> floatArrayOf(0.5f)
      }
      val normalBias = if (isExterior) {
        if (enclosedRoom) 0.18f else (0.95 + baseSceneDistance * 0.003).coerceIn(0.95, 1.85).toFloat()
      } else if (studioExport) {
        0.024f
      } else {
        0.020f
      }
      val constantBias = if (isExterior) {
        if (enclosedRoom) 0.00022f else (baseSceneDistance * 0.000018).coerceIn(0.00065, 0.0036).toFloat()
      } else {
        0.000032f
      }
      val bulbRadius = if (studioExport) {
        if (isExterior) 0.10f else 0.032f
      } else {
        if (isExterior) 0.11f else 0.026f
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
      enclosedRoom: Boolean = false,
    ): LightManager.ShadowOptions {
      val spec = resolveSunShadowSpec(isExterior, baseSceneDistance, motion, resolution, cascades, studioExport, enclosedRoom)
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
      mapSize = 1024,
      cascades = 1,
      stable = true,
      shadowNearHint = 0.25f,
      shadowFarHint = max(clampedHoriz * 2.4f, 16.0f),
      normalBias = 0.007f,
      constantBias = 0.000016f,
      shadowBulbRadius = 0.048f,
    )

    fun buildWindowSecondaryShadowOptions(clampedHoriz: Float): LightManager.ShadowOptions =
      LightManager.ShadowOptions().apply {
        mapSize = 512
        shadowCascades = 1
        stable = true
        shadowNearHint = 0.20f
        shadowFarHint = max(clampedHoriz * 2.0f, 13.5f)
        normalBias = 0.008f
        constantBias = 0.000022f
        shadowBulbRadius = 0.056f
        screenSpaceContactShadows = false
        elvsm = false
        blurWidth = 0f
      }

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

    /**
     * Resolves physically differentiated interior shadow options per fixture category:
     * tight spotlights & recessed downlights cast sharper edges, floor/table shades cast
     * medium-soft gradients, and wide pendants/chandeliers cast broad silky penumbras so
     * overlapping multi-light shadows blend naturally without harsh stadium stripes.
     */
    fun resolveInteriorFixtureShadowSpec(
      category: String,
      range: Float,
      isHero: Boolean = false,
    ): FixtureShadowSpec {
      val normCategory = category.lowercase()
      val baseBulbRadius = when (normCategory) {
        "spotlight" -> 0.032f
        "downlight" -> 0.044f
        "sconce" -> 0.068f
        "table_lamp" -> 0.078f
        "floor_lamp" -> 0.082f
        "pendant" -> 0.095f
        "chandelier" -> 0.132f
        "linear" -> 0.145f
        else -> 0.088f
      }
      val heroCrispScale = if (isHero) 0.88f else 1.0f
      val normalBias = when (normCategory) {
        "spotlight" -> 0.008f
        "downlight" -> 0.009f
        "sconce", "table_lamp" -> 0.011f
        "floor_lamp", "pendant" -> 0.012f
        "chandelier" -> 0.014f
        "linear" -> 0.015f
        else -> 0.011f
      }
      val constantBias = when (normCategory) {
        "spotlight" -> 0.000018f
        "downlight" -> 0.000020f
        "sconce", "table_lamp" -> 0.000026f
        "floor_lamp", "pendant" -> 0.000028f
        "chandelier" -> 0.000032f
        "linear" -> 0.000035f
        else -> 0.000025f
      }
      val nearHint = when (normCategory) {
        "table_lamp" -> 0.16f
        "sconce" -> 0.18f
        "spotlight" -> 0.20f
        "downlight", "floor_lamp" -> 0.24f
        else -> 0.28f
      }
      val mapSize = if (isHero && normCategory != "linear") 1024 else 512
      return FixtureShadowSpec(
        category = normCategory,
        mapSize = mapSize,
        cascades = 1,
        stable = true,
        shadowNearHint = nearHint,
        shadowFarHint = max(range * 1.35f, 8.0f),
        normalBias = normalBias,
        constantBias = constantBias,
        shadowBulbRadius = baseBulbRadius * heroCrispScale,
      )
    }

    fun buildInteriorFixtureShadowOptions(
      range: Float,
      isHero: Boolean = false,
      category: String = "pendant",
    ): LightManager.ShadowOptions {
      val spec = resolveInteriorFixtureShadowSpec(category = category, range = range, isHero = isHero)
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
      // Keep interior SSCT continuously active on the steady half-res GTAO pass so orbiting
      // never triggers an SSAO shader-variant recompile or post-orbit contact-shadow pop.
      enabled = aoEnabled && !isExterior,
      lightConeRad = if (isExterior) 0.42f else 0.80f,
      intensity = when {
        isExterior -> 0.28f
        studioQuality >= 2 -> 0.56f
        else -> 0.50f
      },
      shadowDistance = when {
        isExterior -> (sceneDistance * 0.05).coerceIn(0.25, 4.0).toFloat()
        studioQuality >= 2 -> 0.82f
        else -> 0.68f
      },
      contactDistanceMax = when {
        isExterior -> (sceneDistance * 0.015).coerceIn(0.08, 1.5).toFloat()
        studioQuality >= 2 -> 0.24f
        else -> 0.20f
      },
      depthBias = if (isExterior) (sceneDistance * 0.00028).coerceIn(0.01, 0.055).toFloat() else 0.009f,
      depthSlopeBias = if (isExterior) 0.02f else 0.016f,
      sampleCount = when {
        isExterior -> 4
        studioQuality >= 2 -> 8
        studioQuality == 1 -> 6
        else -> 5
      },
      rayCount = if (!isExterior && studioQuality >= 2) 2 else 1,
      minUpComponent = if (isExterior) 0.05f else 0.56f,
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
