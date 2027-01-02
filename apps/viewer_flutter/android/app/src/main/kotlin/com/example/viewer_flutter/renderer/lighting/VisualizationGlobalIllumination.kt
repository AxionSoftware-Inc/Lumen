package com.example.viewer_flutter.renderer.lighting

import com.example.viewer_flutter.renderer.contracts.WindowPortal
import com.example.viewer_flutter.renderer.materials.RoomReflectance
import com.example.viewer_flutter.renderer.shadows.ShadowSystemModule
import com.google.android.filament.Engine
import com.google.android.filament.IndirectLight
import com.google.android.filament.Scene
import com.google.android.filament.Texture
import com.google.android.filament.View
import kotlin.math.max

/**
 * Global Illumination & GTAO module.
 *
 * 1. Computes dynamic 3-band Spherical Harmonics (`irradiance`) representing
 *    sky dome scatter + warm ground bounce light + directional sun bounce,
 *    combining them with the 360° HDRI reflection cubemap on [IndirectLight].
 * 2. Configures Ground Truth Ambient Occlusion (`GTAO`) while delegating
 *    contact shadows (`SSCT`) and view soft shadows (`DPCF`/`PCF`) to [ShadowSystemModule].
 */
internal class VisualizationGlobalIllumination(
  private val engine: Engine,
  private val scene: Scene,
) {
  private var room: RoomReflectance? = null
  private var portals: List<WindowPortal> = emptyList()
  private var giFloorBleedRgb: FloatArray? = null
  private var giWallBleedRgb: FloatArray? = null
  private var giDeepFillRgb: FloatArray? = null
  private var giFixtureBounceStrength: Float = 0f

  fun useRoomReflectance(value: RoomReflectance?) {
    room = value
    lastKey = ""
  }

  fun usePortals(value: List<WindowPortal>) {
    portals = value
    lastKey = ""
  }

  /**
   * Feeds the 2-bounce interior radiosity colors from [InteriorGiSolver] directly into the
   * 3-band Spherical Harmonics ambient fill so shadowed furniture undersides and room walls
   * absorb authentic floor/wall color bounce instead of flat monochrome gray.
   */
  fun useGiBounce(
    floorBleedRgb: FloatArray?,
    wallBleedRgb: FloatArray?,
    deepFillRgb: FloatArray?,
    fixtureBounceStrength: Float,
  ): Boolean {
    fun differs(a: FloatArray?, b: FloatArray?): Boolean {
      if (a == null && b == null) return false
      if (a == null || b == null || a.size < 3 || b.size < 3) return true
      return kotlin.math.abs(a[0] - b[0]) > 0.025f ||
        kotlin.math.abs(a[1] - b[1]) > 0.025f ||
        kotlin.math.abs(a[2] - b[2]) > 0.025f
    }
    val changed = differs(giFloorBleedRgb, floorBleedRgb) ||
      differs(giWallBleedRgb, wallBleedRgb) ||
      differs(giDeepFillRgb, deepFillRgb) ||
      kotlin.math.abs(giFixtureBounceStrength - fixtureBounceStrength) > 0.05f
    giFloorBleedRgb = floorBleedRgb?.clone()
    giWallBleedRgb = wallBleedRgb?.clone()
    giDeepFillRgb = deepFillRgb?.clone()
    giFixtureBounceStrength = fixtureBounceStrength.coerceIn(0f, 1.5f)
    if (changed) lastKey = ""
    return changed
  }

  private var currentIbl: IndirectLight? = null
  private var lastKey: String = ""
  private var lastAoKey: String = ""

  fun invalidateIndirectLight() {
    lastKey = ""
  }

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
    sceneScale: Float = 1.0f,
    clayMode: Boolean = false,
  ) {
    val effectiveMotion = isExterior && motionTier
    val s = if (isExterior) 1.0f else sceneScale.coerceIn(1.0f, 6.0f)
    val aoKey = "$isExterior|$enabled|$effectiveMotion|$studioQuality|$clayMode|${(s * 10).toInt()}|" +
      "${(radius * 100).toInt()}|${(intensity * 100).toInt()}|" +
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
      power = when {
        isExterior -> 0.96f
        // Interior GTAO is only the short-range contact layer. Lower power keeps a
        // knife-edge wall seam from becoming a painted black stripe; SSCT and the
        // baked GI cache still provide furniture grounding.
        clayMode -> 1.06f
        else -> 0.98f
      }
      bias = if (isExterior) 0.0022f else 0.0065f
      minHorizonAngleRad = if (isExterior) 0.04f else 0.065f
      // Keep interior viewport GTAO on a steady 0.75x bilateral pass across both drag and rest
      // (2.25x sharper contact creases under legs/vases than 0.5x without rebinding targets on drag).
      resolution = when {
        studioQuality >= 1 -> 1.0f
        !isExterior -> 0.75f
        else -> 0.5f
      }
      quality = when {
        studioQuality >= 2 -> View.QualityLevel.HIGH
        studioQuality == 1 -> View.QualityLevel.MEDIUM
        !isExterior -> View.QualityLevel.MEDIUM
        else -> View.QualityLevel.LOW
      }
      lowPassFilter = when {
        studioQuality >= 2 -> View.QualityLevel.HIGH
        studioQuality == 1 || !isExterior -> View.QualityLevel.HIGH
        else -> View.QualityLevel.LOW
      }
      upsampling = when {
        studioQuality >= 1 || !isExterior -> View.QualityLevel.HIGH
        else -> View.QualityLevel.LOW
      }
      bilateralThreshold = if (isExterior) 0.056f else 0.036f
      // Keep bentNormals & visibility bitmasks off: on mobile Adreno ES they darken curved chair/cushion rims.
      bentNormals = false
      gtaoSampleSliceCount = when {
        studioQuality >= 2 -> 4
        studioQuality == 1 || !isExterior -> 3
        else -> 2
      }
      gtaoSampleStepsPerSlice = when {
        studioQuality >= 2 -> 4
        studioQuality == 1 || !isExterior -> 4
        else -> 2
      }
      gtaoUseVisibilityBitmasks = false
      gtaoConstThickness = if (isExterior) 0.40f else (0.11f * s).coerceIn(0.09f, 0.30f)
      gtaoLinearThickness = false
      gtaoThicknessHeuristic = if (isExterior) 0.012f else 0.009f
      ShadowSystemModule.applySsctOptions(
        options = this,
        aoEnabled = enabled,
        sunDirection = sunDirection,
        sceneDistance = sceneDistance,
        isExterior = isExterior,
        motionTier = effectiveMotion,
        studioQuality = studioQuality,
        sceneScale = s,
        clayMode = clayMode,
      )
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
    val mix = resolveShadowColorMix(
      preset = preset,
      altitudeDegrees = altitude,
      season = season,
      skyWarmth = skyWarmth,
      skyTint = skyTint,
      isExterior = isExterior,
      giFloorBleedRgb = if (!isExterior) giFloorBleedRgb else null,
      giWallBleedRgb = if (!isExterior) giWallBleedRgb else null,
      giDeepFillRgb = if (!isExterior) giDeepFillRgb else null,
      fixtureBounceStrength = if (!isExterior) giFixtureBounceStrength else 0f,
    )
    val daylight = ((altitude + 4.0) / 28.0).coerceIn(0.0, 1.0).toFloat()

    var skyR = mix.skyRgb[0]
    var skyG = mix.skyRgb[1]
    var skyB = mix.skyRgb[2]
    var groundR = mix.groundBounceRgb[0]
    var groundG = mix.groundBounceRgb[1]
    var groundB = mix.groundBounceRgb[2]
    val oppR = mix.oppositeBounceRgb[0]
    val oppG = mix.oppositeBounceRgb[1]
    val oppB = mix.oppositeBounceRgb[2]

    if (!isExterior && giFloorBleedRgb == null) room?.let { surfaces ->
      groundR *= surfaces.gain(0, sunDirection)
      groundG *= surfaces.gain(1, sunDirection)
      groundB *= surfaces.gain(2, sunDirection)
    }

    // Build 3-band SH (9 vec3 = 27 floats) oriented strongly toward the detected window/skylight
    // openings: portal side carries clean sky/twilight/moonlight illumination while opposite interior
    // walls & ceilings carry luminous multi-bounce GI without turning white ceilings dark brown.
    val shScale = when {
      isExterior -> 1.0f
      preset == "daylight" || preset == "studio" -> 1.04f
      preset == "golden" -> 0.90f
      preset == "evening" -> 0.84f
      else -> 0.80f
    }
    var skylightBoost = 0f
    var portalDirX = -sunDirection[0]
    var portalDirZ = -sunDirection[2]
    if (!isExterior && portals.isNotEmpty()) {
      var sumX = 0f
      var sumZ = 0f
      var sumW = 0f
      for (p in portals) {
        val sunDotInward = sunDirection[0] * p.inwardNormal[0] +
          sunDirection[1] * p.inwardNormal[1] +
          sunDirection[2] * p.inwardNormal[2]
        val w = p.area * (0.25f + 0.75f * p.skyVisibility) * (0.65f + 0.55f * ((sunDotInward + 1f) * 0.5f))
        if (p.isSkylight) {
          skylightBoost += (p.area * 0.08f).coerceIn(0.08f, 0.36f)
        } else {
          // Outward vector toward the sky outside the opening is -inwardNormal.
          sumX += -p.inwardNormal[0] * w
          sumZ += -p.inwardNormal[2] * w
          sumW += w
        }
      }
      if (sumW > 1e-4f) {
        val mag = kotlin.math.sqrt(sumX * sumX + sumZ * sumZ).coerceAtLeast(1e-4f)
        portalDirX = sumX / mag
        portalDirZ = sumZ / mag
      }
    }
    val l0R = (skyR * 0.40f + groundR * 0.34f + oppR * 0.26f) * shScale
    val l0G = (skyG * 0.40f + groundG * 0.34f + oppG * 0.26f) * shScale
    val l0B = (skyB * 0.40f + groundB * 0.34f + oppB * 0.26f) * shScale

    val dyCoef = if (isExterior) 0.38f else (0.10f + skylightBoost * 0.28f) * shScale
    val dyR = (skyR - groundR) * dyCoef
    val dyG = (skyG - groundG) * dyCoef
    val dyB = (skyB - groundB) * dyCoef

    val horizStrength = when {
      isExterior -> 0.14f * daylight
      preset == "evening" -> 0.72f
      preset == "night" -> if (giFixtureBounceStrength > 0.15f) 0.62f else 0.38f
      preset == "golden" -> 0.80f
      else -> (0.82f * daylight).coerceAtLeast(0.45f)
    }
    val dirX = if (isExterior) -sunDirection[0] else (portalDirX * 0.84f - sunDirection[0] * 0.16f)
    val dirZ = if (isExterior) -sunDirection[2] else (portalDirZ * 0.84f - sunDirection[2] * 0.16f)

    // Chromatic dipole along portal axis: +dir receives crisp sky/twilight/moonlight while -dir
    // receives interior GI wall/floor color bounce, keeping vertical walls modeled naturally.
    val oppWeight = if (!isExterior && (preset == "daylight" || preset == "studio")) 0.86f else 0.72f
    val dipoleR = (skyR - oppR * oppWeight) * 0.52f * shScale
    val dipoleG = (skyG - oppG * oppWeight) * 0.52f * shScale
    val dipoleB = (skyB - oppB * oppWeight) * 0.52f * shScale

    // Filament expects 9 SH coefficients (band 0, band 1 [y, z, x], band 2).
    return floatArrayOf(
      // Band 0 (DC ambient)
      l0R, l0G, l0B,
      // Band 1: L_{1,-1} (Y), L_{1,0} (Z), L_{1,1} (X)
      dyR, dyG, dyB,
      (l0R * 0.45f + dipoleR) * dirZ * horizStrength,
      (l0G * 0.45f + dipoleG) * dirZ * horizStrength,
      (l0B * 0.45f + dipoleB) * dirZ * horizStrength,
      (l0R * 0.45f + dipoleR) * dirX * horizStrength,
      (l0G * 0.45f + dipoleG) * dirX * horizStrength,
      (l0B * 0.45f + dipoleB) * dirX * horizStrength,
      // Band 2: subtle quadratic vertical contrast
      0f, 0f, 0f,
      0f, 0f, 0f,
      (skyR + groundR - 2f * l0R) * 0.12f, (skyG + groundG - 2f * l0G) * 0.12f, (skyB + groundB - 2f * l0B) * 0.12f,
      0f, 0f, 0f,
      0f, 0f, 0f,
    )
  }

  companion object {
    data class ShadowColorMixSpec(
      val skyRgb: FloatArray,
      val groundBounceRgb: FloatArray,
      val oppositeBounceRgb: FloatArray,
    )

    /**
     * Pure time-of-day + indirect GI color-bounce resolver for ambient/shadow SH lobes.
     *
     * Balances cool sky/twilight/moonlight coming through windows against authentic warm
     * room-surface color bleeding (`giFloorBleedRgb` / `giWallBleedRgb` / `giDeepFillRgb`)
     * so interior shadows carry living color temperature instead of flat monochrome gray.
     */
    fun resolveShadowColorMix(
      preset: String,
      altitudeDegrees: Double,
      season: String,
      skyWarmth: Float,
      skyTint: String,
      isExterior: Boolean,
      giFloorBleedRgb: FloatArray? = null,
      giWallBleedRgb: FloatArray? = null,
      giDeepFillRgb: FloatArray? = null,
      fixtureBounceStrength: Float = 0f,
    ): ShadowColorMixSpec {
      val daylight = ((altitudeDegrees + 4.0) / 28.0).coerceIn(0.0, 1.0).toFloat()
      val warmFactor = (skyWarmth - 0.5f) * 0.25f

      // Sky zenith & shadow-fill color temperature (clean neutral daylight sky indoors, cool azure outdoors).
      var skyR = if (isExterior) (0.42f + 0.40f * daylight + warmFactor).coerceIn(0.08f, 1.15f) else (0.60f + 0.36f * daylight + warmFactor * 0.35f).coerceIn(0.14f, 1.12f)
      var skyG = if (isExterior) (0.52f + 0.46f * daylight).coerceIn(0.10f, 1.15f) else (0.63f + 0.37f * daylight).coerceIn(0.15f, 1.14f)
      var skyB = if (isExterior) (0.78f + 0.40f * daylight - warmFactor * 0.5f).coerceIn(0.14f, 1.25f) else (0.72f + 0.38f * daylight - warmFactor * 0.3f).coerceIn(0.18f, 1.20f)

      // Ground upward bounce into ceilings and furniture undersides.
      var groundR = if (isExterior) (0.26f + 0.42f * daylight).coerceIn(0.06f, 0.92f) else (0.44f + 0.38f * daylight).coerceIn(0.12f, 0.94f)
      var groundG = if (isExterior) (0.23f + 0.37f * daylight).coerceIn(0.06f, 0.88f) else (0.43f + 0.37f * daylight).coerceIn(0.12f, 0.92f)
      var groundB = if (isExterior) (0.18f + 0.27f * daylight).coerceIn(0.06f, 0.78f) else (0.40f + 0.35f * daylight).coerceIn(0.10f, 0.90f)

      var oppR = groundR * 1.04f
      var oppG = groundG * 1.03f
      var oppB = groundB * 1.01f

      when (preset) {
        "golden" -> {
          // Cool twilight-lavender shadow sky opposing warm amber sunlit floor bounce.
          skyR = if (isExterior) 0.78f else 0.54f
          skyG = if (isExterior) 0.58f else 0.62f
          skyB = if (isExterior) 0.54f else 0.92f
          groundR = 0.62f; groundG = 0.40f; groundB = 0.22f
          oppR = 0.72f; oppG = 0.48f; oppB = 0.26f
        }
        "evening" -> {
          // Blue Hour twilight window vs warm interior lamp-bounced floor/walls.
          skyR = 0.22f; skyG = 0.36f; skyB = 0.86f
          val warmLamp = fixtureBounceStrength.coerceIn(0f, 1.2f)
          groundR = 0.18f + 0.28f * warmLamp
          groundG = 0.16f + 0.19f * warmLamp
          groundB = 0.22f + 0.08f * warmLamp
          oppR = 0.20f + 0.32f * warmLamp
          oppG = 0.18f + 0.22f * warmLamp
          oppB = 0.22f + 0.09f * warmLamp
        }
        "night" -> {
          // Cool moonlight blue from window vs authentic warm floor/wall bounce inside lit room.
          skyR = 0.12f; skyG = 0.20f; skyB = 0.54f
          val warmLamp = fixtureBounceStrength.coerceIn(0f, 1.2f)
          groundR = 0.10f + 0.28f * warmLamp
          groundG = 0.09f + 0.18f * warmLamp
          groundB = 0.13f + 0.07f * warmLamp
          oppR = 0.11f + 0.30f * warmLamp
          oppG = 0.10f + 0.20f * warmLamp
          oppB = 0.13f + 0.08f * warmLamp
        }
        "studio" -> {
          skyR = 0.76f; skyG = 0.82f; skyB = 0.92f
          groundR = 0.46f; groundG = 0.44f; groundB = 0.42f
          oppR = 0.52f; oppG = 0.50f; oppB = 0.48f
        }
      }

      when (season) {
        "autumn" -> {
          groundR *= 1.16f; groundG *= 0.96f; groundB *= 0.78f
          oppR *= 1.12f; oppG *= 0.96f; oppB *= 0.82f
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

      // Blend solved 2-bounce interior floor & wall color bleeding directly into the ground and
      // interior-wall shadow lobes; keep overcast daylight ceil bounce airy rather than muddy brown.
      if (!isExterior) {
        val isChromaticMood = preset == "night" || preset == "evening" || preset == "golden"
        if (giFloorBleedRgb != null && giFloorBleedRgb.size >= 3) {
          val bleedWeight = when {
            preset == "night" || preset == "evening" -> 0.68f
            preset == "golden" -> 0.58f
            else -> 0.26f
          }
          val gMag = (groundR + groundG + groundB) / 3f
          val flMean = ((giFloorBleedRgb[0] + giFloorBleedRgb[1] + giFloorBleedRgb[2]) / 3f).coerceAtLeast(0.25f)
          groundR = groundR * (1f - bleedWeight) + (gMag * (giFloorBleedRgb[0] / flMean)) * bleedWeight
          groundG = groundG * (1f - bleedWeight) + (gMag * (giFloorBleedRgb[1] / flMean)) * bleedWeight
          groundB = groundB * (1f - bleedWeight) + (gMag * (giFloorBleedRgb[2] / flMean)) * bleedWeight
        }
        val wallTint = giDeepFillRgb ?: giWallBleedRgb
        if (wallTint != null && wallTint.size >= 3) {
          val wallWeight = when {
            preset == "night" || preset == "evening" -> 0.62f
            preset == "golden" -> 0.52f
            else -> 0.24f
          }
          val oMag = (oppR + oppG + oppB) / 3f
          val wMean = ((wallTint[0] + wallTint[1] + wallTint[2]) / 3f).coerceAtLeast(0.25f)
          oppR = oppR * (1f - wallWeight) + (oMag * (wallTint[0] / wMean)) * wallWeight
          oppG = oppG * (1f - wallWeight) + (oMag * (wallTint[1] / wMean)) * wallWeight
          oppB = oppB * (1f - wallWeight) + (oMag * (wallTint[2] / wMean)) * wallWeight
        }
        if (preset != "night" && preset != "evening") {
          // Keep interior ceilings bright and airy; daylight ceilings sit much closer to wall luminance than night rooms.
          val floorFloor = (skyR + skyG + skyB) * if (isChromaticMood) 0.28f else 0.31f
          val curGround = ((groundR + groundG + groundB) / 3f).coerceAtLeast(0.05f)
          if (curGround < floorFloor) {
            val boost = floorFloor / curGround
            groundR *= boost; groundG *= boost; groundB *= boost
          }
        }
      } else if (preset != "night" && preset != "evening") {
        groundR = max(groundR, 0.24f)
        groundG = max(groundG, 0.22f)
        groundB = max(groundB, 0.19f)
      }

      return ShadowColorMixSpec(
        skyRgb = floatArrayOf(skyR.coerceIn(0.05f, 1.35f), skyG.coerceIn(0.05f, 1.35f), skyB.coerceIn(0.05f, 1.40f)),
        groundBounceRgb = floatArrayOf(groundR.coerceIn(0.04f, 1.15f), groundG.coerceIn(0.04f, 1.10f), groundB.coerceIn(0.04f, 1.05f)),
        oppositeBounceRgb = floatArrayOf(oppR.coerceIn(0.04f, 1.15f), oppG.coerceIn(0.04f, 1.10f), oppB.coerceIn(0.04f, 1.05f)),
      )
    }
  }
}
