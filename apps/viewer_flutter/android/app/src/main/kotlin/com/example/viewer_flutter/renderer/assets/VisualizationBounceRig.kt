package com.example.viewer_flutter

import com.google.android.filament.Engine
import com.google.android.filament.EntityManager
import com.google.android.filament.LightManager
import com.google.android.filament.Scene
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * Standalone Corona-style Multi-Bounce GI & Warm/Cool Area-Light Rig.
 *
 * Universally adapts to any architectural interior GLB (meter or mm scale):
 *  1. Soft wide-falloff multi-bounce fill lights (floor-to-ceiling warm bounce,
 *     left/right soft wall diffusion, center-room wrap) with `castShadows = false`
 *     so walls have zero harsh spotlight streaks.
 *  2. Cool 6800K Daylight Window Portal placed automatically on the window side
 *     to create Corona's signature warm-vs-cool depth contrast.
 *  3. Up to 4 warm 2700K–2900K Area-Light-feel point pools placed automatically
 *     at the clustered positions of the model's detected pendant/sconce fixtures.
 */
internal class VisualizationBounceRig(
  private val engine: Engine,
  private val scene: Scene,
) {
  private var floorBounce: Int = 0
  private var leftWallBounce: Int = 0
  private var rightWallBounce: Int = 0
  private var centerBounce: Int = 0
  private var daylightPortal: Int = 0
  private val fixturePools = mutableListOf<Int>()
  private var refD2: Float = 1f
  private val entities = mutableListOf<Int>()

  val isInstalled: Boolean
    get() = entities.isNotEmpty()

  fun install(
    center: FloatArray,
    half: FloatArray,
    windowYaw: Double = 0.0,
    fixturePositions: List<FloatArray> = emptyList(),
  ) {
    destroy()
    val refDist = half[1].coerceAtLeast(0.5f)
    refD2 = refDist * refDist
    val span = max(half[0], max(half[1], half[2])).coerceAtLeast(1.5f)

    // 1. Floor-to-ceiling warm wood/plaster bounce (2900K) — lifts dark ceilings/walls naturally
    floorBounce = createBouncePoint(
      x = center[0],
      y = center[1] - half[1] * 0.42f,
      z = center[2],
      r = 1.0f,
      g = 0.87f,
      b = 0.70f,
      intensity = 2200f * refD2,
      falloff = span * 5.0f,
    )

    // 2. Left-wall soft warm plaster diffusion
    leftWallBounce = createBouncePoint(
      x = center[0] - half[0] * 0.56f,
      y = center[1] + half[1] * 0.10f,
      z = center[2],
      r = 1.0f,
      g = 0.91f,
      b = 0.80f,
      intensity = 1800f * refD2,
      falloff = span * 4.8f,
    )

    // 3. Right-wall soft neutral-warm fill
    rightWallBounce = createBouncePoint(
      x = center[0] + half[0] * 0.56f,
      y = center[1] + half[1] * 0.10f,
      z = center[2],
      r = 0.98f,
      g = 0.94f,
      b = 0.88f,
      intensity = 1600f * refD2,
      falloff = span * 4.8f,
    )

    // 4. Center-room soft upper ambient wrap (prevents pitch-black ceilings)
    centerBounce = createBouncePoint(
      x = center[0],
      y = center[1] + half[1] * 0.34f,
      z = center[2] - half[2] * 0.12f,
      r = 1.0f,
      g = 0.94f,
      b = 0.86f,
      intensity = 2400f * refD2,
      falloff = span * 5.5f,
    )

    // 5. Soft cool sky-scatter near window (main directional window light is the shadow-casting FOCUSED_SPOT)
    val portalX = center[0] + (cos(windowYaw) * half[0] * 0.78).toFloat()
    val portalZ = center[2] + (sin(windowYaw) * half[2] * 0.78).toFloat()
    daylightPortal = createBouncePoint(
      x = portalX,
      y = center[1] + half[1] * 0.22f,
      z = portalZ,
      r = 0.78f,
      g = 0.90f,
      b = 1.0f,
      intensity = 3800f * refD2,
      falloff = span * 4.2f,
    )

    // 6. Auto-clustered 2700K–2900K Area-Light pools at actual detected hanging lamps & sconces
    val clusters = clusterFixtures(fixturePositions, center, half, mergeDist = span * 0.34f, maxClusters = 4)
    val perFixtureIntensity = if (clusters.isNotEmpty()) (16000f * refD2) / sqrt(clusters.size.toFloat()) else 0f
    for (pos in clusters) {
      val light = createBouncePoint(
        x = pos[0],
        // Offset slightly below pendant/sconce bulb so light wraps softly downward onto tables & walls.
        y = (pos[1] - half[1] * 0.08f).coerceIn(center[1] - half[1] * 0.5f, center[1] + half[1] * 0.78f),
        z = pos[2],
        r = 1.0f,
        g = 0.75f,
        b = 0.43f,
        intensity = perFixtureIntensity,
        falloff = span * 2.8f,
      )
      fixturePools.add(light)
    }
  }

  /** Adapts warm fixtures, cool daylight portal, and room bounce to the active lighting mood. */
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

    // 2700K–3000K warm architectural tungsten tint
    val warmR = 1.0f
    val warmG = 0.86f - 0.16f * w
    val warmB = 0.66f - 0.32f * w
    val fixDiv = if (fixturePools.isNotEmpty()) sqrt(fixturePools.size.toFloat()) else 1f

    when (preset) {
      "golden" -> {
        setLight(lm, floorBounce, 1.0f, 0.78f, 0.52f, 2600f * d2 * scale)
        setLight(lm, leftWallBounce, 1.0f, 0.82f, 0.58f, 2100f * d2 * scale)
        setLight(lm, rightWallBounce, 0.98f, 0.85f, 0.68f, 1800f * d2 * scale)
        setLight(lm, centerBounce, 1.0f, 0.84f, 0.62f, 2600f * d2 * scale)
        setLight(lm, daylightPortal, 1.0f, 0.80f, 0.56f, 4200f * d2)
        for (f in fixturePools) setLight(lm, f, warmR, warmG, warmB, (18000f * d2 * scale) / fixDiv)
      }
      "studio" -> {
        setLight(lm, floorBounce, 0.98f, 0.96f, 0.93f, 2400f * d2 * scale)
        setLight(lm, leftWallBounce, 0.98f, 0.98f, 0.99f, 2000f * d2 * scale)
        setLight(lm, rightWallBounce, 0.96f, 0.98f, 1.0f, 1900f * d2 * scale)
        setLight(lm, centerBounce, 1.0f, 0.99f, 0.98f, 2600f * d2 * scale)
        setLight(lm, daylightPortal, 0.88f, 0.94f, 1.0f, 4000f * d2)
        for (f in fixturePools) setLight(lm, f, 1.0f, 0.86f, 0.66f, (13000f * d2 * scale) / fixDiv)
      }
      "evening" -> {
        setLight(lm, floorBounce, warmR, warmG, warmB, 2200f * d2 * scale)
        setLight(lm, leftWallBounce, warmR, warmG * 0.98f, warmB, 1800f * d2 * scale)
        setLight(lm, rightWallBounce, warmR, warmG * 0.96f, warmB, 1600f * d2 * scale)
        setLight(lm, centerBounce, warmR, warmG, warmB, 2200f * d2 * scale)
        setLight(lm, daylightPortal, 0.54f, 0.68f, 1.0f, 1800f * d2)
        for (f in fixturePools) setLight(lm, f, warmR, warmG * 0.95f, warmB * 0.88f, (24000f * d2 * scale) / fixDiv)
      }
      "night" -> {
        setLight(lm, floorBounce, warmR, warmG * 0.92f, warmB * 0.82f, 1800f * d2 * scale)
        setLight(lm, leftWallBounce, warmR, warmG * 0.92f, warmB * 0.82f, 1600f * d2 * scale)
        setLight(lm, rightWallBounce, warmR, warmG * 0.92f, warmB * 0.82f, 1400f * d2 * scale)
        setLight(lm, centerBounce, warmR, warmG * 0.95f, warmB * 0.86f, 1900f * d2 * scale)
        setLight(lm, daylightPortal, 0.44f, 0.58f, 0.96f, 1000f * d2)
        for (f in fixturePools) setLight(lm, f, warmR, warmG * 0.92f, warmB * 0.80f, (28000f * d2 * scale) / fixDiv)
      }
      else -> {
        // Daylight: balanced indirect bounce so ceilings & dark cabinets stay readable while cast shadows stay rich.
        val dayGain = 0.72f + 0.35f * daylight
        setLight(lm, floorBounce, 1.0f, 0.87f, 0.70f, 2200f * d2 * dayGain * scale)
        setLight(lm, leftWallBounce, 1.0f, 0.91f, 0.80f, 1800f * d2 * dayGain * scale)
        setLight(lm, rightWallBounce, 0.98f, 0.94f, 0.88f, 1600f * d2 * dayGain * scale)
        setLight(lm, centerBounce, 1.0f, 0.94f, 0.86f, 2400f * d2 * dayGain * scale)
        setLight(lm, daylightPortal, 0.78f, 0.90f, 1.0f, 3800f * d2 * (0.25f + 0.75f * daylight))
        for (f in fixturePools) setLight(lm, f, warmR, warmG, warmB, (16000f * d2 * scale) / fixDiv)
      }
    }
  }

  private fun clusterFixtures(
    positions: List<FloatArray>,
    center: FloatArray,
    half: FloatArray,
    mergeDist: Float,
    maxClusters: Int,
  ): List<FloatArray> {
    if (positions.isEmpty()) return emptyList()
    val maxX = half[0] * 1.35f
    val maxY = half[1] * 1.35f
    val maxZ = half[2] * 1.35f
    val inside = positions.filter { p ->
      kotlin.math.abs(p[0] - center[0]) <= maxX &&
        kotlin.math.abs(p[1] - center[1]) <= maxY &&
        kotlin.math.abs(p[2] - center[2]) <= maxZ
    }
    val sums = mutableListOf<FloatArray>()
    val counts = mutableListOf<Int>()
    val r2 = mergeDist * mergeDist
    for (p in inside) {
      var matched = -1
      for (i in sums.indices) {
        val c = counts[i].toFloat()
        val dx = p[0] - sums[i][0] / c
        val dy = p[1] - sums[i][1] / c
        val dz = p[2] - sums[i][2] / c
        if (dx * dx + dy * dy + dz * dz <= r2) {
          matched = i
          break
        }
      }
      if (matched >= 0) {
        sums[matched][0] += p[0]
        sums[matched][1] += p[1]
        sums[matched][2] += p[2]
        counts[matched] += 1
      } else if (sums.size < maxClusters) {
        sums.add(floatArrayOf(p[0], p[1], p[2]))
        counts.add(1)
      }
    }
    return sums.indices.map { i ->
      val c = counts[i].toFloat()
      floatArrayOf(sums[i][0] / c, sums[i][1] / c, sums[i][2] / c)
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
    fixturePools.clear()
    floorBounce = 0
    leftWallBounce = 0
    rightWallBounce = 0
    centerBounce = 0
    daylightPortal = 0
  }
}
