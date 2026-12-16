package com.example.viewer_flutter.renderer.lighting

import com.google.android.filament.Engine
import com.google.android.filament.EntityManager
import com.google.android.filament.LightManager
import com.google.android.filament.Scene
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * Manages interior daylight portal spot, reflected fill spot, and soft ceiling
 * bounce point light, keeping their intensities and directions synchronized with
 * mood/time-of-day presets and room dimensions.
 */
internal class InteriorLightRig(
  private val engine: Engine,
  private val scene: Scene,
) {
  private val lights = mutableListOf<Int>()
  private var windowSpot: Int = 0
  private var keySpot: Int = 0
  private var ceilingLight: Int = 0
  private var refD2: Float = 1f
  private var windowDirX: Float = 0.796f
  private var windowDirZ: Float = 0.605f

  var primaryShadowDir: FloatArray = floatArrayOf(-0.62f, -0.64f, -0.45f)
    private set

  val lightCount: Int
    get() = lights.size

  fun install(
    center: FloatArray,
    half: FloatArray,
    floorY: Float,
    ceilingYBound: Float,
    windowAngle: Double,
    portals: List<InteriorWindowPortalDetector.WindowPortal> = emptyList(),
  ) {
    // Use the actual structural floor-to-ceiling height so spotlights sit cleanly
    // near the ceiling (not at furniture/eye height) and inverse-square lux scales properly.
    val roomHeight = (ceilingYBound - floorY).coerceAtLeast(half[1] * 2.0f).coerceAtLeast(2.2f)
    val refDist = kotlin.math.min(roomHeight * 0.5f, 1.85f).coerceAtLeast(1.0f)
    val d2 = refDist * refDist
    refD2 = d2
    val maxHoriz = max(half[0], half[2]).coerceAtLeast(1.0f)
    // Keep spotlights cleanly below ceiling soffits, AC ducts, and hanging lamp canopies (~2.8-3.05m).
    val ceilingY = floorY + kotlin.math.min(roomHeight * 0.66f, 3.05f)
    val windowLightY = floorY + kotlin.math.min(roomHeight * 0.62f, 2.85f)

    val primaryPortal = portals.firstOrNull()
    val winDirX = if (primaryPortal != null) -primaryPortal.inwardNormal[0] else cos(windowAngle).toFloat()
    val winDirZ = if (primaryPortal != null) -primaryPortal.inwardNormal[2] else sin(windowAngle).toFloat()
    windowDirX = winDirX
    windowDirZ = winDirZ
    val sideX = -winDirZ
    val sideZ = winDirX

    val windowShadow = LightManager.ShadowOptions().apply {
      mapSize = 1024
      shadowCascades = 1
      stable = false
      shadowNearHint = 0.22f
      shadowFarHint = max(maxHoriz, roomHeight) * 4.0f
      normalBias = 0.22f
      constantBias = 0.00018f
      shadowBulbRadius = 0.42f
      screenSpaceContactShadows = true
      stepCount = 8
      maxShadowDistance = 0.16f
      elvsm = true
      blurWidth = 9.0f
    }
    val winAim = normalize3(
      -winDirX * 0.82f - sideX * 0.14f,
      -0.56f,
      -winDirZ * 0.82f - sideZ * 0.14f,
    )
    primaryShadowDir = winAim
    val spotX = if (primaryPortal != null) {
      primaryPortal.center[0] + primaryPortal.inwardNormal[0] * 0.38f
    } else {
      center[0] + winDirX * half[0] * 0.78f + sideX * half[0] * 0.10f
    }
    val spotY = if (primaryPortal != null) {
      kotlin.math.min(primaryPortal.center[1] + primaryPortal.height * 0.14f, windowLightY)
    } else {
      windowLightY
    }
    val spotZ = if (primaryPortal != null) {
      primaryPortal.center[2] + primaryPortal.inwardNormal[2] * 0.38f
    } else {
      center[2] + winDirZ * half[2] * 0.78f + sideZ * half[2] * 0.10f
    }
    val spotEntity = EntityManager.get().create()
    LightManager.Builder(LightManager.Type.FOCUSED_SPOT)
      .color(0.95f, 0.97f, 1.0f)
      .intensity(225000f * d2)
      .position(spotX, spotY, spotZ)
      .direction(winAim[0], winAim[1], winAim[2])
      .spotLightCone(0.86f, 1.42f)
      .falloff(maxHoriz * 7.5f)
      .castShadows(true)
      .shadowOptions(windowShadow)
      .build(engine, spotEntity)
    scene.addEntity(spotEntity)
    lights.add(spotEntity)
    windowSpot = spotEntity

    // Broad reflected fill stays weaker than the shadowed window during daytime.
    val keyAim = normalize3(
      -winDirX * 0.44f - sideX * 0.24f,
      -0.84f,
      -winDirZ * 0.44f - sideZ * 0.24f,
    )
    val keyEntity = EntityManager.get().create()
    LightManager.Builder(LightManager.Type.FOCUSED_SPOT)
      .color(1.0f, 0.95f, 0.88f)
      .intensity(10000f * d2)
      .position(
        center[0] + (winDirX * 0.34f + sideX * 0.22f) * half[0],
        ceilingY,
        center[2] + (winDirZ * 0.34f + sideZ * 0.22f) * half[2],
      )
      .direction(keyAim[0], keyAim[1], keyAim[2])
      .spotLightCone(0.66f, 1.16f)
      .falloff(maxHoriz * 6.5f)
      .castShadows(false)
      .build(engine, keyEntity)
    scene.addEntity(keyEntity)
    lights.add(keyEntity)
    keySpot = keyEntity

    // Soft airy sky-bounce point light (keeps upper walls & corners naturally lit).
    val ceilingFill = EntityManager.get().create()
    LightManager.Builder(LightManager.Type.POINT)
      .color(0.95f, 0.96f, 1.0f)
      .intensity(1600f * d2)
      .position(
        center[0] - winDirX * half[0] * 0.32f,
        ceilingY,
        center[2] - winDirZ * half[2] * 0.32f,
      )
      .falloff(maxHoriz * 5.0f)
      .castShadows(false)
      .build(engine, ceilingFill)
    scene.addEntity(ceilingFill)
    lights.add(ceilingFill)
    ceilingLight = ceilingFill
  }

  fun updateMood(
    preset: String,
    dx: Float,
    dy: Float,
    dz: Float,
    skyGain: Float,
    lampScale: Float,
    lampWarmth: Float,
  ) {
    if (lights.isEmpty()) return
    val lm = engine.lightManager
    val d2 = refD2
    val clampedScale = lampScale.coerceIn(0f, 2.5f)
    val warmth = lampWarmth.coerceIn(0f, 1f)
    val lampR = 0.90f + 0.10f * warmth
    val lampG = 0.94f - 0.22f * warmth
    val lampB = 1.00f - 0.58f * warmth

    fun setWindow(r: Float, g: Float, b: Float, intensity: Float, aim: FloatArray) {
      if (windowSpot != 0) {
        val instance = lm.getInstance(windowSpot)
        lm.setDirection(instance, aim[0], aim[1], aim[2])
        lm.setColor(instance, r, g, b)
        lm.setIntensity(instance, intensity)
      }
    }
    val keyInst = if (keySpot != 0) lm.getInstance(keySpot) else 0
    val ceilInst = if (ceilingLight != 0) lm.getInstance(ceilingLight) else 0

    val winDirX = windowDirX
    val winDirZ = windowDirZ
    val sideX = -winDirZ
    val sideZ = winDirX

    // Blend user sun azimuth nudge gently while ALWAYS aiming inward from the window across the room floor.
    val lateralNudge = (dx * sideX + dz * sideZ).coerceIn(-0.45f, 0.45f)
    val winAim = normalize3(
      -winDirX * 0.80f + sideX * (0.28f * lateralNudge - 0.12f),
      dy.coerceIn(-0.74f, -0.46f),
      -winDirZ * 0.80f + sideZ * (0.28f * lateralNudge - 0.12f),
    )
    val keyAim = normalize3(
      -winDirX * 0.40f + sideX * (0.24f * lateralNudge - 0.18f),
      -0.87f,
      -winDirZ * 0.40f + sideZ * (0.24f * lateralNudge - 0.18f),
    )
    primaryShadowDir = winAim

    when (preset) {
      "golden" -> {
        setWindow(1.0f, 0.76f, 0.46f, 175000f * d2 * skyGain, winAim)
        if (keyInst != 0) {
          lm.setDirection(keyInst, keyAim[0], keyAim[1], keyAim[2])
          lm.setColor(keyInst, 1.0f, 0.82f, 0.56f)
          lm.setIntensity(keyInst, 9000f * d2 * skyGain)
        }
        if (ceilInst != 0) {
          lm.setColor(ceilInst, lampR, lampG, lampB)
          lm.setIntensity(ceilInst, 1700f * d2 * clampedScale)
        }
      }
      "evening" -> {
        setWindow(0.52f, 0.66f, 1.0f, 65000f * d2, winAim)
        if (keyInst != 0) {
          lm.setDirection(keyInst, keyAim[0], keyAim[1], keyAim[2])
          lm.setColor(keyInst, lampR, lampG, lampB)
          lm.setIntensity(keyInst, 260000f * d2 * clampedScale)
        }
        if (ceilInst != 0) {
          lm.setColor(ceilInst, lampR, lampG, lampB)
          lm.setIntensity(ceilInst, 3200f * d2 * clampedScale)
        }
      }
      "night" -> {
        setWindow(0.34f, 0.48f, 0.92f, 22000f * d2, winAim)
        if (keyInst != 0) {
          lm.setDirection(keyInst, keyAim[0], keyAim[1], keyAim[2])
          lm.setColor(keyInst, lampR, lampG, lampB)
          lm.setIntensity(keyInst, 280000f * d2 * clampedScale)
        }
        if (ceilInst != 0) {
          lm.setColor(ceilInst, lampR, lampG, lampB)
          lm.setIntensity(ceilInst, 3500f * d2 * clampedScale)
        }
      }
      "studio" -> {
        setWindow(0.96f, 0.98f, 1.0f, 235000f * d2, winAim)
        if (keyInst != 0) {
          lm.setDirection(keyInst, keyAim[0], keyAim[1], keyAim[2])
          lm.setColor(keyInst, 0.99f, 0.98f, 0.96f)
          lm.setIntensity(keyInst, 28000f * d2)
        }
        if (ceilInst != 0) {
          lm.setColor(ceilInst, 0.98f, 0.97f, 0.95f)
          lm.setIntensity(ceilInst, 1900f * d2 * clampedScale)
        }
      }
      else -> {
        setWindow(0.94f, 0.97f, 1.0f, 225000f * d2 * skyGain, winAim)
        if (keyInst != 0) {
          lm.setDirection(keyInst, keyAim[0], keyAim[1], keyAim[2])
          lm.setColor(keyInst, 1.0f, 0.96f, 0.89f)
          lm.setIntensity(keyInst, 10000f * d2 * skyGain)
        }
        if (ceilInst != 0) {
          lm.setColor(ceilInst, lampR, lampG, lampB)
          lm.setIntensity(ceilInst, 1600f * d2 * clampedScale)
        }
      }
    }
  }

  fun destroy() {
    lights.forEach { entity ->
      scene.removeEntity(entity)
      engine.destroyEntity(entity)
      EntityManager.get().destroy(entity)
    }
    lights.clear()
    windowSpot = 0
    keySpot = 0
    ceilingLight = 0
  }

  private fun normalize3(x: Float, y: Float, z: Float): FloatArray {
    val len = sqrt(x * x + y * y + z * z).coerceAtLeast(1e-4f)
    return floatArrayOf(x / len, y / len, z / len)
  }
}
