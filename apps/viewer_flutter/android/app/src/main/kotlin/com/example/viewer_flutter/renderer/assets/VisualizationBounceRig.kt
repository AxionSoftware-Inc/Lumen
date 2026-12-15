package com.example.viewer_flutter

import com.google.android.filament.Engine
import com.google.android.filament.EntityManager
import com.google.android.filament.LightManager
import com.google.android.filament.Scene
import kotlin.math.max

/**
 * Standalone Corona-style Multi-Bounce Global Illumination Fill Rig.
 *
 * Simulates soft multi-bounce indirect light inside any architectural room
 * using 4 shadowless (`castShadows = false`), ultra-wide-falloff point lights
 * scaled physically to the room's dimensions (`refDist^2`), so it works
 * identically on meter-scale and millimeter-scale imported GLBs.
 *
 *  1. Floor-to-ceiling warm bounce (lifts dark ceilings & furniture undersides)
 *  2. Left-wall warm plaster fill (lifts shaded left wall & corners)
 *  3. Right-wall cool-neutral cross-fill (adds subtle warm/cool architectural depth)
 *  4. Center-room soft ambient diffuser (wraps indirect light around tables/objects)
 */
internal class VisualizationBounceRig(
  private val engine: Engine,
  private val scene: Scene,
) {
  private var floorBounce: Int = 0
  private var leftWallBounce: Int = 0
  private var rightWallBounce: Int = 0
  private var centerBounce: Int = 0
  private var refD2: Float = 1f
  private val entities = mutableListOf<Int>()

  val isInstalled: Boolean
    get() = entities.isNotEmpty()

  fun install(center: FloatArray, half: FloatArray) {
    destroy()
    val refDist = half[1].coerceAtLeast(0.5f)
    refD2 = refDist * refDist
    val span = max(half[0], max(half[1], half[2])).coerceAtLeast(1.5f)

    // 1. Floor-to-ceiling warm wood/plaster bounce
    floorBounce = createBouncePoint(
      x = center[0],
      y = center[1] - half[1] * 0.42f,
      z = center[2],
      r = 1.0f,
      g = 0.88f,
      b = 0.72f,
      intensity = 15500f * refD2,
      falloff = span * 4.5f,
    )

    // 2. Left-wall soft warm bounce fill
    leftWallBounce = createBouncePoint(
      x = center[0] - half[0] * 0.58f,
      y = center[1] + half[1] * 0.14f,
      z = center[2],
      r = 1.0f,
      g = 0.93f,
      b = 0.84f,
      intensity = 13500f * refD2,
      falloff = span * 4.2f,
    )

    // 3. Right-wall soft cool-neutral cross-bounce (subtle color contrast)
    rightWallBounce = createBouncePoint(
      x = center[0] + half[0] * 0.58f,
      y = center[1] + half[1] * 0.14f,
      z = center[2],
      r = 0.90f,
      g = 0.95f,
      b = 1.0f,
      intensity = 11000f * refD2,
      falloff = span * 4.2f,
    )

    // 4. Center-room soft upper ambient wrap
    centerBounce = createBouncePoint(
      x = center[0],
      y = center[1] + half[1] * 0.36f,
      z = center[2] - half[2] * 0.15f,
      r = 1.0f,
      g = 0.96f,
      b = 0.90f,
      intensity = 14000f * refD2,
      falloff = span * 5.0f,
    )
  }

  /** Adapts bounce fill color temperature & energy to the active lighting mood. */
  fun updateMood(
    preset: String,
    altitudeDegrees: Double,
    lampIntensity: Float = 1.0f,
    lampWarmth: Float = 0.72f,
  ) {
    if (!isInstalled) return
    val lm = engine.lightManager
    val d2 = refD2
    val scale = lampIntensity.coerceIn(0.35f, 2.2f)
    val w = lampWarmth.coerceIn(0f, 1f)
    val daylight = ((altitudeDegrees + 4.0) / 28.0).coerceIn(0.0, 1.0).toFloat()

    // Warm interior tungsten tint for evening/night
    val warmR = 0.94f + 0.06f * w
    val warmG = 0.90f - 0.18f * w
    val warmB = 0.88f - 0.44f * w

    when (preset) {
      "golden" -> {
        setLight(lm, floorBounce, 1.0f, 0.78f, 0.52f, 20000f * d2 * scale)
        setLight(lm, leftWallBounce, 1.0f, 0.82f, 0.58f, 17500f * d2 * scale)
        setLight(lm, rightWallBounce, 0.92f, 0.86f, 0.84f, 11500f * d2 * scale)
        setLight(lm, centerBounce, 1.0f, 0.86f, 0.66f, 16500f * d2 * scale)
      }
      "studio" -> {
        setLight(lm, floorBounce, 0.98f, 0.96f, 0.93f, 17500f * d2 * scale)
        setLight(lm, leftWallBounce, 0.98f, 0.98f, 0.99f, 16000f * d2 * scale)
        setLight(lm, rightWallBounce, 0.96f, 0.98f, 1.0f, 15000f * d2 * scale)
        setLight(lm, centerBounce, 1.0f, 0.99f, 0.98f, 17000f * d2 * scale)
      }
      "evening" -> {
        setLight(lm, floorBounce, warmR, warmG, warmB, 16000f * d2 * scale)
        setLight(lm, leftWallBounce, warmR, warmG * 0.98f, warmB, 14500f * d2 * scale)
        setLight(lm, rightWallBounce, 0.68f, 0.78f, 0.98f, 8500f * d2 * scale)
        setLight(lm, centerBounce, warmR, warmG, warmB, 15500f * d2 * scale)
      }
      "night" -> {
        setLight(lm, floorBounce, warmR, warmG * 0.92f, warmB * 0.85f, 13500f * d2 * scale)
        setLight(lm, leftWallBounce, warmR, warmG * 0.92f, warmB * 0.85f, 12000f * d2 * scale)
        setLight(lm, rightWallBounce, 0.55f, 0.68f, 0.94f, 5500f * d2 * scale)
        setLight(lm, centerBounce, warmR, warmG * 0.95f, warmB * 0.90f, 14000f * d2 * scale)
      }
      else -> {
        val dayGain = 0.75f + 0.35f * daylight
        setLight(lm, floorBounce, 1.0f, 0.88f, 0.72f, 15500f * d2 * dayGain * scale)
        setLight(lm, leftWallBounce, 1.0f, 0.93f, 0.84f, 13500f * d2 * dayGain * scale)
        setLight(lm, rightWallBounce, 0.90f, 0.95f, 1.0f, 11000f * d2 * dayGain * scale)
        setLight(lm, centerBounce, 1.0f, 0.96f, 0.90f, 14000f * d2 * dayGain * scale)
      }
    }
  }

  private fun createBouncePoint(
    x: Float,
    y: Float,
    z: Float,
    r: Float,
    g: Float,
    b: Float,
    intensity: Float,
    falloff: Float,
  ): Int {
    val entity = EntityManager.get().create()
    LightManager.Builder(LightManager.Type.POINT)
      .color(r, g, b)
      .intensity(intensity)
      .position(x, y, z)
      .falloff(falloff.coerceAtLeast(4.0f))
      .castShadows(false)
      .build(engine, entity)
    scene.addEntity(entity)
    entities.add(entity)
    return entity
  }

  private fun setLight(lm: LightManager, entity: Int, r: Float, g: Float, b: Float, intensity: Float) {
    if (entity == 0) return
    val inst = lm.getInstance(entity)
    if (inst != 0) {
      lm.setColor(inst, r, g, b)
      lm.setIntensity(inst, intensity)
    }
  }

  fun destroy() {
    for (entity in entities) {
      scene.removeEntity(entity)
      engine.destroyEntity(entity)
      EntityManager.get().destroy(entity)
    }
    entities.clear()
    floorBounce = 0
    leftWallBounce = 0
    rightWallBounce = 0
    centerBounce = 0
  }
}
