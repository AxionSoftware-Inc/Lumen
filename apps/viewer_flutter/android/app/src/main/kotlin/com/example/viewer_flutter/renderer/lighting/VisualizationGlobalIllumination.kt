package com.example.viewer_flutter.renderer.lighting

import com.google.android.filament.Engine
import com.google.android.filament.IndirectLight
import com.google.android.filament.Scene
import com.google.android.filament.Texture
import com.google.android.filament.View
import kotlin.math.max

/**
 * Standalone Global Illumination, GTAO, and Soft-Shadow module.
 *
 * 1. Computes dynamic 3-band Spherical Harmonics (`irradiance`) representing
 *    sky dome scatter + warm ground bounce light + directional sun bounce,
 *    combining them with the 360° HDRI reflection cubemap on [IndirectLight].
 * 2. Configures Ground Truth Ambient Occlusion (`GTAO`) with bent normals and
 *    Screen-Space Cone Tracing (`SSCT`) for grounded contact shadows.
 * 3. Configures distance-dependent soft shadows (`DPCF` + `SoftShadowOptions`).
 */
internal class VisualizationGlobalIllumination(
  private val engine: Engine,
  private val scene: Scene,
) {
  private var room: RoomReflectance? = null

  fun useRoomReflectance(value: RoomReflectance?) {
    room = value
    lastKey = ""
  }

  private var currentIbl: IndirectLight? = null
  private var lastKey: String = ""
  private var lastAoKey: String = ""
  private var lastShadowKey: String = ""

  /**
   * Updates the scene's [IndirectLight] with dynamic 3-band SH sky + ground
   * bounce irradiance while keeping [reflectionCubemap] for crisp 360° reflections.
   */
  fun updateIndirectLight(
    reflectionCubemap: Texture?,
    intensity: Float,
    sunDirection: FloatArray,
    altitudeDegrees: Double,
    preset: String,
    season: String,
    skyWarmth: Float,
    skyTint: String,
    isExterior: Boolean = true,
    forceRebuild: Boolean = false,
  ): IndirectLight? {
    val cubemap = reflectionCubemap ?: return currentIbl
    val key = "$isExterior|$preset|$season|$skyTint|${(altitudeDegrees / 3.0).toInt()}|${(skyWarmth * 10).toInt()}|" +
      "${(sunDirection[0] * 10).toInt()}_${(sunDirection[2] * 10).toInt()}"
    if (!forceRebuild && key == lastKey && currentIbl != null) {
      currentIbl?.intensity = intensity
      return currentIbl
    }
    lastKey = key

    val sh = computeBounceSh(
      sunDirection = sunDirection,
      altitude = altitudeDegrees,
      preset = preset,
      season = season,
      skyWarmth = skyWarmth,
      skyTint = skyTint,
      isExterior = isExterior,
    )
    val nextIbl = IndirectLight.Builder()
      .reflections(cubemap)
      .irradiance(3, sh)
      .intensity(intensity)
      .build(engine)

    val prev = currentIbl
    scene.indirectLight = nextIbl
    currentIbl = nextIbl
    prev?.let { engine.destroyIndirectLight(it) }
    return nextIbl
  }

  /** Configures Ground Truth Ambient Occlusion (GTAO) + SSCT contact shadows. */
  fun applyGtao(
    view: View,
    enabled: Boolean,
    radius: Float,
    intensity: Float,
    sunDirection: FloatArray,
    sceneDistance: Double,
    isExterior: Boolean = true,
    motionTier: Boolean = false,
    studioQuality: Int = 0, // 0=viewport fast, 1=video studio, 2=photo studio ultra
  ) {
    val aoKey = "$isExterior|$enabled|$motionTier|$studioQuality|${(radius * 100).toInt()}|${(intensity * 100).toInt()}|" +
      "${(sunDirection[0] * 50).toInt()}_${(sunDirection[1] * 50).toInt()}_${(sunDirection[2] * 50).toInt()}|" +
      "${sceneDistance.toInt()}"
    if (aoKey == lastAoKey) return
    lastAoKey = aoKey
    view.ambientOcclusion = View.AmbientOcclusion.SSAO
    view.ambientOcclusionOptions = View.AmbientOcclusionOptions().apply {
      this.enabled = enabled
      aoType = View.AmbientOcclusionOptions.AmbientOcclusionType.GTAO
      this.radius = radius
      this.intensity = intensity
      power = if (isExterior) 0.88f else 0.94f
      bias = if (isExterior) 0.0022f else 0.0018f
      resolution = 0.5f
      quality = when (studioQuality) {
        2 -> View.QualityLevel.HIGH
        1 -> View.QualityLevel.MEDIUM
        else -> View.QualityLevel.LOW
      }
      lowPassFilter = if (studioQuality >= 2) View.QualityLevel.HIGH else View.QualityLevel.LOW
      upsampling = if (studioQuality >= 1) View.QualityLevel.HIGH else View.QualityLevel.LOW
      bilateralThreshold = if (isExterior) 0.056f else 0.042f
      bentNormals = studioQuality >= 1
      gtaoSampleSliceCount = if (studioQuality >= 2) 3 else 2
      gtaoSampleStepsPerSlice = if (studioQuality >= 2) 3 else 2
      gtaoUseVisibilityBitmasks = studioQuality >= 1
      gtaoConstThickness = if (isExterior) 0.40f else 0.24f
      gtaoLinearThickness = false
      gtaoThicknessHeuristic = if (isExterior) 0.012f else 0.016f
      // Keep SSCT steady on interiors only; toggling SSCT during exterior orbit pops shadows.
      ssctEnabled = enabled && !isExterior
      ssctLightDirection = if (isExterior) {
        floatArrayOf(-sunDirection[0], -sunDirection[1], -sunDirection[2])
      } else {
        floatArrayOf(sunDirection[0], sunDirection[1].coerceAtMost(-0.38f), sunDirection[2])
      }
      ssctLightConeRad = if (isExterior) 0.42f else 0.48f
      ssctIntensity = if (isExterior) 0.28f else 0.22f
      ssctShadowDistance = if (isExterior) {
        (sceneDistance * 0.05).coerceIn(0.25, 4.0).toFloat()
      } else {
        0.45f
      }
      ssctContactDistanceMax = if (isExterior) {
        (sceneDistance * 0.015).coerceIn(0.08, 1.5).toFloat()
      } else {
        0.18f
      }
      ssctDepthBias = if (isExterior) (sceneDistance * 0.00028).coerceIn(0.01, 0.055).toFloat() else 0.01f
      ssctDepthSlopeBias = if (isExterior) 0.02f else 0.01f
      ssctSampleCount = if (isExterior) 4 else 3
      ssctRayCount = 1
    }
  }

  /**
   * Configures GMEM-friendly hardware-filtered VSM soft shadows for interiors (zero stochastic
   * stipple noise on stationary frames) and DPCF contact-hardening for exteriors.
   */
  fun applySoftShadows(
    view: View,
    contactHardening: Boolean = true,
    isExterior: Boolean = true,
    studioQuality: Int = 0,
  ) {
    val shadowKey = "$isExterior|$contactHardening|$studioQuality"
    if (shadowKey == lastShadowKey) return
    lastShadowKey = shadowKey
    if (studioQuality >= 2 && isExterior) {
      // Studio Photo Export: ultra-crisp contact-hardening DPCF soft shadows.
      view.setShadowType(View.ShadowType.DPCF)
      view.softShadowOptions = View.SoftShadowOptions().apply {
        penumbraScale = 1.45f
        penumbraRatioScale = 2.15f
      }
      return
    }
    if (!contactHardening && studioQuality == 0) {
      view.setShadowType(View.ShadowType.PCF)
      return
    }
    // Live viewport (60-90 FPS) and offline video export: hardware mipmapped VSM.
    view.setShadowType(View.ShadowType.VSM)
    view.vsmShadowOptions = View.VsmShadowOptions().apply {
      anisotropy = if (studioQuality >= 1) 4 else 2
      mipmapping = true
      msaaSamples = 1
      highPrecision = false
      minVarianceScale = if (isExterior) 1.05f else 0.90f
      lightBleedReduction = if (isExterior) 0.25f else 0.26f
    }
  }

  fun destroy() {
    currentIbl?.let {
      scene.indirectLight = null
      engine.destroyIndirectLight(it)
    }
    currentIbl = null
  }

  private fun computeBounceSh(
    sunDirection: FloatArray,
    altitude: Double,
    preset: String,
    season: String,
    skyWarmth: Float,
    skyTint: String,
    isExterior: Boolean,
  ): FloatArray {
    val daylight = ((altitude + 4.0) / 28.0).coerceIn(0.0, 1.0).toFloat()
    val warmFactor = (skyWarmth - 0.5f) * 0.25f

    // Sky zenith & horizon colors (brighter sky scatter so vertical facades never turn black).
    var skyR = (0.42f + 0.44f * daylight + warmFactor).coerceIn(0.08f, 1.15f)
    var skyG = (0.52f + 0.48f * daylight).coerceIn(0.10f, 1.15f)
    var skyB = (0.76f + 0.42f * daylight - warmFactor * 0.5f).coerceIn(0.14f, 1.25f)

    // Ground bounce color (warm concrete/earth/grass bounce upward onto undersides).
    var groundR = if (isExterior) (0.24f + 0.42f * daylight).coerceIn(0.06f, 0.92f) else (0.28f + 0.46f * daylight).coerceIn(0.08f, 0.96f)
    var groundG = if (isExterior) (0.22f + 0.38f * daylight).coerceIn(0.06f, 0.88f) else (0.24f + 0.39f * daylight).coerceIn(0.07f, 0.88f)
    var groundB = if (isExterior) (0.18f + 0.28f * daylight).coerceIn(0.06f, 0.78f) else (0.18f + 0.27f * daylight).coerceIn(0.06f, 0.76f)

    when (preset) {
      "golden" -> {
        skyR = 0.82f; skyG = 0.54f; skyB = 0.42f
        groundR = 0.48f; groundG = 0.32f; groundB = 0.20f
      }
      "evening" -> {
        skyR = 0.26f; skyG = 0.34f; skyB = 0.68f
        groundR = 0.16f; groundG = 0.16f; groundB = 0.24f
      }
      "night" -> {
        skyR = 0.10f; skyG = 0.15f; skyB = 0.34f
        groundR = 0.08f; groundG = 0.08f; groundB = 0.12f
      }
      "studio" -> {
        skyR = 0.78f; skyG = 0.82f; skyB = 0.88f
        groundR = 0.42f; groundG = 0.42f; groundB = 0.44f
      }
    }

    when (season) {
      "autumn" -> {
        groundR *= 1.16f; groundG *= 0.96f; groundB *= 0.78f
      }
      "winter" -> {
        skyR *= 0.92f; skyB *= 1.10f
        groundR = max(groundR, 0.32f); groundG = max(groundG, 0.34f); groundB = max(groundB, 0.38f)
      }
    }

    when (skyTint) {
      "rose" -> { skyR *= 1.14f; skyB *= 1.06f }
      "peach" -> { skyR *= 1.18f; skyG *= 1.02f }
      "mint" -> { skyG *= 1.10f; skyB *= 1.08f }
      "lavender" -> { skyR *= 1.06f; skyB *= 1.18f }
    }

    if (!isExterior) room?.let { surfaces ->
      groundR *= surfaces.gain(0, sunDirection)
      groundG *= surfaces.gain(1, sunDirection)
      groundB *= surfaces.gain(2, sunDirection)
    }
    if (preset != "night" && preset != "evening") {
      // Prevent undersides and small curved meshes from losing all sky/ground bounce in shadow.
      groundR = max(groundR, 0.24f)
      groundG = max(groundG, 0.22f)
      groundB = max(groundB, 0.19f)
    }

    // Build 3-band SH (9 vec3 = 27 floats) calibrated so walls & ceilings have soft
    // Corona-style indirect bounce while shadowed areas keep ~4.5:1 architectural contrast.
    val shScale = if (isExterior) 1.0f else 0.80f
    val l0R = (skyR + groundR) * 0.50f * shScale
    val l0G = (skyG + groundG) * 0.50f * shScale
    val l0B = (skyB + groundB) * 0.50f * shScale

    val dyCoef = if (isExterior) 0.38f else 0.42f * shScale
    val dyR = (skyR - groundR) * dyCoef
    val dyG = (skyG - groundG) * dyCoef
    val dyB = (skyB - groundB) * dyCoef

    val sunBounce = (if (isExterior) 0.14f else 0.26f) * daylight
    val sx = -sunDirection[0] * sunBounce
    val sz = -sunDirection[2] * sunBounce

    // Filament expects 9 SH coefficients (band 0, band 1 [y, z, x], band 2).
    return floatArrayOf(
      // Band 0 (DC ambient)
      l0R, l0G, l0B,
      // Band 1: L_{1,-1} (Y), L_{1,0} (Z), L_{1,1} (X)
      dyR, dyG, dyB,
      l0R * sz, l0G * sz, l0B * sz,
      l0R * sx, l0G * sx, l0B * sx,
      // Band 2: subtle quadratic vertical contrast
      0f, 0f, 0f,
      0f, 0f, 0f,
      (skyR + groundR - 2f * l0R) * 0.12f, (skyG + groundG - 2f * l0G) * 0.12f, (skyB + groundB - 2f * l0B) * 0.12f,
      0f, 0f, 0f,
      0f, 0f, 0f,
    )
  }
}
