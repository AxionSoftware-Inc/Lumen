package com.example.viewer_flutter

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
  private var currentIbl: IndirectLight? = null
  private var lastKey: String = ""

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
    isExterior: Boolean,
    forceRebuild: Boolean = false,
  ): IndirectLight? {
    val cubemap = reflectionCubemap ?: return currentIbl
    val key = if (isExterior) {
      "$preset|$season|$skyTint|${(altitudeDegrees / 3.0).toInt()}|${(skyWarmth * 10).toInt()}|" +
        "${(sunDirection[0] * 10).toInt()}_${(sunDirection[2] * 10).toInt()}"
    } else {
      "interior|$preset|$season"
    }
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
    isExterior: Boolean,
    sceneDistance: Double,
  ) {
    view.ambientOcclusion = View.AmbientOcclusion.SSAO
    view.ambientOcclusionOptions = View.AmbientOcclusionOptions().apply {
      this.enabled = enabled
      aoType = View.AmbientOcclusionOptions.AmbientOcclusionType.GTAO
      this.radius = radius
      this.intensity = intensity
      power = if (isExterior) 1.15f else 1.25f
      bias = 0.0005f
      resolution = 0.5f
      quality = View.QualityLevel.MEDIUM
      lowPassFilter = View.QualityLevel.MEDIUM
      upsampling = View.QualityLevel.LOW
      bentNormals = true
      gtaoSampleSliceCount = 4
      gtaoSampleStepsPerSlice = 4
      gtaoThicknessHeuristic = 0.004f
      // Enable Screen-Space Cone Tracing for subtle contact shadows under piers/corners.
      ssctEnabled = enabled && isExterior
      ssctLightDirection = floatArrayOf(-sunDirection[0], -sunDirection[1], -sunDirection[2])
      ssctLightConeRad = 0.35f
      ssctIntensity = 0.45f
      ssctShadowDistance = (sceneDistance * 0.05).coerceIn(0.3, 4.0).toFloat()
      ssctContactDistanceMax = (sceneDistance * 0.015).coerceIn(0.1, 1.5).toFloat()
      ssctSampleCount = 4
      ssctRayCount = 1
    }
  }

  /** Configures distance-dependent soft sun shadows (DPCF + SoftShadowOptions). */
  fun applySoftShadows(view: View, isExterior: Boolean) {
    view.setShadowType(if (isExterior) View.ShadowType.DPCF else View.ShadowType.PCF)
    if (isExterior) {
      view.softShadowOptions = View.SoftShadowOptions().apply {
        penumbraScale = 1.65f
        penumbraRatioScale = 2.25f
      }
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

    // Sky zenith & horizon colors.
    var skyR = (0.28f + 0.36f * daylight + warmFactor).coerceIn(0.05f, 1.0f)
    var skyG = (0.38f + 0.44f * daylight).coerceIn(0.06f, 1.0f)
    var skyB = (0.62f + 0.38f * daylight - warmFactor * 0.5f).coerceIn(0.10f, 1.1f)

    // Ground bounce color (warm concrete/earth/grass bounce upward onto undersides).
    var groundR = (0.14f + 0.36f * daylight).coerceIn(0.04f, 0.85f)
    var groundG = (0.13f + 0.31f * daylight).coerceIn(0.04f, 0.80f)
    var groundB = (0.11f + 0.22f * daylight).coerceIn(0.04f, 0.70f)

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

    if (!isExterior) {
      // Interior warm floor/wall bounce + neutral ceiling fill.
      skyR = 0.62f; skyG = 0.60f; skyB = 0.58f
      groundR = 0.42f; groundG = 0.35f; groundB = 0.28f
    }

    // Build 3-band SH (9 vec3 = 27 floats) from sky hemisphere (+Y), ground bounce (-Y),
    // and subtle directional sun-bounce lobe (-sunDirection).
    val l0R = (skyR + groundR) * 0.50f
    val l0G = (skyG + groundG) * 0.50f
    val l0B = (skyB + groundB) * 0.50f

    val dyR = (skyR - groundR) * 0.38f
    val dyG = (skyG - groundG) * 0.38f
    val dyB = (skyB - groundB) * 0.38f

    // Subtle horizontal bounce toward the sunlit side (-dx, -dz).
    val sunBounce = 0.14f * daylight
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
