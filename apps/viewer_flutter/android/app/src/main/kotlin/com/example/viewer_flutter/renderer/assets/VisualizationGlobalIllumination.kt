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
      power = if (isExterior) 1.25f else 1.25f
      bias = 0.0005f
      // Half-res GTAO with HIGH low-pass filter & HIGH bilateral upsampling gives smooth, noise-free contact AO.
      resolution = 0.5f
      quality = View.QualityLevel.MEDIUM
      lowPassFilter = View.QualityLevel.HIGH
      upsampling = View.QualityLevel.HIGH
      bilateralThreshold = if (isExterior) 0.06f else 0.08f
      bentNormals = true
      gtaoSampleSliceCount = 4
      gtaoSampleStepsPerSlice = 4
      gtaoThicknessHeuristic = 0.004f
      // Enable Screen-Space Cone Tracing for subtle grounded contact shadows without wall grain.
      ssctEnabled = enabled
      ssctLightDirection = floatArrayOf(-sunDirection[0], -sunDirection[1], -sunDirection[2])
      ssctLightConeRad = if (isExterior) 0.42f else 0.48f
      ssctIntensity = if (isExterior) 0.65f else 0.55f
      ssctShadowDistance = if (isExterior) {
        (sceneDistance * 0.05).coerceIn(0.3, 4.0).toFloat()
      } else {
        (sceneDistance * 0.14).coerceIn(0.15, 140.0).toFloat()
      }
      ssctContactDistanceMax = if (isExterior) {
        (sceneDistance * 0.015).coerceIn(0.1, 1.5).toFloat()
      } else {
        (sceneDistance * 0.045).coerceIn(0.05, 45.0).toFloat()
      }
      ssctSampleCount = 4
      ssctRayCount = 1
    }
  }

  /** Configures reliable hardware-accelerated PCF sun shadows across all cascades. */
  fun applySoftShadows(view: View, isExterior: Boolean) {
    view.setShadowType(View.ShadowType.PCF)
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
    var groundR = (0.24f + 0.42f * daylight).coerceIn(0.06f, 0.92f)
    var groundG = (0.22f + 0.38f * daylight).coerceIn(0.06f, 0.88f)
    var groundB = (0.18f + 0.28f * daylight).coerceIn(0.06f, 0.78f)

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
      // Dynamic interior room GI: cool window/ceiling scatter + warm floor/wood bounce per mood.
      when (preset) {
        "golden" -> {
          skyR = 0.72f; skyG = 0.56f; skyB = 0.42f
          groundR = 0.58f; groundG = 0.38f; groundB = 0.22f
        }
        "evening" -> {
          skyR = 0.34f; skyG = 0.32f; skyB = 0.42f
          groundR = 0.44f; groundG = 0.28f; groundB = 0.16f
        }
        "night" -> {
          skyR = 0.14f; skyG = 0.15f; skyB = 0.22f
          groundR = 0.26f; groundG = 0.17f; groundB = 0.09f
        }
        "studio" -> {
          skyR = 0.76f; skyG = 0.78f; skyB = 0.80f
          groundR = 0.50f; groundG = 0.48f; groundB = 0.46f
        }
        else -> {
          skyR = 0.66f; skyG = 0.71f; skyB = 0.78f
          groundR = 0.44f; groundG = 0.36f; groundB = 0.27f
        }
      }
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
