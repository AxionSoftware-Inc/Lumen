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
 * Spatial Multi-Bounce GI & Window Area Portal Rig for architectural interiors.
 *
 * 1. Window Area Portal Array: places wide cosine-falloff shadowless emitters across
 *    the detected physical window rectangles so daylight naturally decays into the
 *    room even under overcast/diffuse daylight (Reference #3).
 * 2. Spatial Color-Bleeding Bounce Emitters: positions floor, wall, and deep-room
 *    indirect bounce lights using the 2-bounce solution from [InteriorGiSolver].
 * 3. Clustered 2700K–2900K Fixture Pools: soft warm pools at pendant/sconce fixtures.
 */
internal class VisualizationBounceRig(
  private val engine: Engine,
  private val scene: Scene,
) {
  private var floorBounce: Int = 0
  private var wallBounce: Int = 0
  private var centerBounce: Int = 0
  private val portalLights = mutableListOf<Int>()
  private val portalWeights = mutableListOf<Float>()
  private val fixturePools = mutableListOf<Int>()
  private var refD2: Float = 1f
  private var totalPortalArea: Float = 6.0f
  private val entities = mutableListOf<Int>()
  private var dragLod = false
  private var centerBaseIntensity = 4200f
  private var lastGiSolution: InteriorGiSolver.GiSolution? = null

  val isInstalled: Boolean
    get() = entities.isNotEmpty()

  fun setDragLod(active: Boolean) {
    if (dragLod == active || !isInstalled) return
    dragLod = active
    for (e in portalLights) {
      if (active) scene.removeEntity(e) else scene.addEntity(e)
    }
    if (wallBounce != 0) {
      if (active) scene.removeEntity(wallBounce) else scene.addEntity(wallBounce)
    }
    if (floorBounce != 0) {
      if (active) scene.removeEntity(floorBounce) else scene.addEntity(floorBounce)
    }
    for (f in fixturePools) {
      if (active) scene.removeEntity(f) else scene.addEntity(f)
    }
    val lm = engine.lightManager
    if (centerBounce != 0) {
      val inst = lm.getInstance(centerBounce)
      if (inst != 0) lm.setIntensity(inst, centerBaseIntensity * if (active) 1.60f else 1.0f)
    }
  }

  fun install(
    center: FloatArray,
    half: FloatArray,
    windowYaw: Double = 0.0,
    fixturePositions: List<FloatArray> = emptyList(),
    portals: List<InteriorWindowPortalDetector.WindowPortal> = emptyList(),
  ) {
    destroy()
    val refDist = half[1].coerceAtLeast(0.5f)
    refD2 = refDist * refDist
    val span = max(half[0], max(half[1], half[2])).coerceAtLeast(1.5f)

    // 1. Spatial GI bounce lights (positions & colors refined by InteriorGiSolver)
    centerBounce = createBouncePoint(
      x = center[0],
      y = center[1] + half[1] * 0.14f,
      z = center[2],
      r = 1.0f,
      g = 0.92f,
      b = 0.84f,
      intensity = 3800f * refD2,
      falloff = span * 5.2f,
    )
    floorBounce = createBouncePoint(
      x = center[0],
      y = (center[1] - half[1] * 0.55f).coerceAtLeast(0.25f),
      z = center[2],
      r = 1.0f,
      g = 0.90f,
      b = 0.78f,
      intensity = 2200f * refD2,
      falloff = span * 4.2f,
    )
    wallBounce = createBouncePoint(
      x = center[0] - (cos(windowYaw) * half[0] * 0.35).toFloat(),
      y = center[1],
      z = center[2] - (sin(windowYaw) * half[2] * 0.35).toFloat(),
      r = 0.98f,
      g = 0.95f,
      b = 0.91f,
      intensity = 1900f * refD2,
      falloff = span * 4.4f,
    )

    // 2. Window Area Portal Array
    if (portals.isNotEmpty()) {
      totalPortalArea = portals.sumOf { it.area.toDouble() }.toFloat().coerceIn(2.0f, 32.0f)
      for ((pIdx, portal) in portals.withIndex()) {
        val offsets = when {
          pIdx == 0 && portal.width >= 2.0f -> floatArrayOf(-0.28f, 0.28f)
          else -> floatArrayOf(0f)
        }
        val portalShare = (portal.area / totalPortalArea).coerceIn(0.15f, 1.0f) / offsets.size.toFloat()
        val aimLen = sqrt(
          portal.inwardNormal[0] * portal.inwardNormal[0] +
            0.18f * 0.18f +
            portal.inwardNormal[2] * portal.inwardNormal[2],
        )
        val ax = portal.inwardNormal[0] / aimLen
        val ay = -0.18f / aimLen
        val az = portal.inwardNormal[2] / aimLen
        val py = portal.center[1] + portal.height * 0.08f
        for (off in offsets) {
          val px = portal.center[0] + portal.tangentRight[0] * (portal.width * off) + portal.inwardNormal[0] * 0.16f
          val pz = portal.center[2] + portal.tangentRight[2] * (portal.width * off) + portal.inwardNormal[2] * 0.16f
          val initIntensity = 140000f * refD2 * portalShare
          val spot = createPortalSpot(
            x = px, y = py, z = pz,
            dx = ax, dy = ay, dz = az,
            r = 0.90f, g = 0.95f, b = 1.0f,
            intensity = initIntensity,
            falloff = span * 4.0f,
          )
          portalLights.add(spot)
          portalWeights.add(portalShare)
        }
      }
    } else {
      totalPortalArea = 6.0f
      val portalX = center[0] + (cos(windowYaw) * half[0] * 0.78).toFloat()
      val portalZ = center[2] + (sin(windowYaw) * half[2] * 0.78).toFloat()
      val nx = -cos(windowYaw).toFloat()
      val nz = -sin(windowYaw).toFloat()
      portalLights.add(
        createPortalSpot(
          x = portalX, y = center[1] + half[1] * 0.20f, z = portalZ,
          dx = nx * 0.98f, dy = -0.18f, dz = nz * 0.98f,
          r = 0.90f, g = 0.95f, b = 1.0f,
          intensity = 140000f * refD2,
          falloff = span * 4.0f,
        ),
      )
      portalWeights.add(1.0f)
    }

    // 3. Up to 2 warm 2700K–2900K Area-Light pools at wall sconces & pendants
    val clusters = clusterFixtures(fixturePositions, center, half, mergeDist = span * 0.42f, maxClusters = 2)
    val perFixtureIntensity = if (clusters.isNotEmpty()) (14000f * refD2) / sqrt(clusters.size.toFloat()) else 0f
    for (pos in clusters) {
      val light = createBouncePoint(
        x = pos[0],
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

  /** Applies 2-bounce spatial color bleeding & centroid locations from [InteriorGiSolver]. */
  fun applyGiSolution(
    solution: InteriorGiSolver.GiSolution,
    preset: String,
    altitudeDegrees: Double,
  ) {
    lastGiSolution = solution
    if (!isInstalled) return
    val lm = engine.lightManager
    val daylight = ((altitudeDegrees + 4.0) / 28.0).coerceIn(0.0, 1.0).toFloat()
    val moodMult = when (preset) {
      "night" -> 0.35f
      "evening" -> 0.55f
      "golden" -> 0.95f
      else -> 0.75f + 0.35f * daylight
    }
    if (floorBounce != 0) {
      val inst = lm.getInstance(floorBounce)
      if (inst != 0) {
        lm.setPosition(inst, solution.floorBleedPos[0], solution.floorBleedPos[1], solution.floorBleedPos[2])
        lm.setColor(inst, solution.floorBleedRgb[0], solution.floorBleedRgb[1], solution.floorBleedRgb[2])
        lm.setIntensity(inst, 2500f * refD2 * solution.floorBleedPower * moodMult)
      }
    }
    if (wallBounce != 0) {
      val inst = lm.getInstance(wallBounce)
      if (inst != 0) {
        lm.setPosition(inst, solution.wallBleedPos[0], solution.wallBleedPos[1], solution.wallBleedPos[2])
        lm.setColor(inst, solution.wallBleedRgb[0], solution.wallBleedRgb[1], solution.wallBleedRgb[2])
        lm.setIntensity(inst, 2100f * refD2 * solution.wallBleedPower * moodMult)
      }
    }
    if (centerBounce != 0) {
      val inst = lm.getInstance(centerBounce)
      if (inst != 0) {
        lm.setPosition(inst, solution.deepFillPos[0], solution.deepFillPos[1], solution.deepFillPos[2])
        val lum = 3600f * refD2 * solution.deepFillPower * moodMult
        centerBaseIntensity = lum
        lm.setColor(inst, solution.deepFillRgb[0], solution.deepFillRgb[1], solution.deepFillRgb[2])
        lm.setIntensity(inst, lum * if (dragLod) 1.60f else 1.0f)
      }
    }
  }

  /** Adapts warm fixtures, window portal emitters, and GI bounce to the active lighting mood. */
  fun updateMood(
    preset: String,
    altitudeDegrees: Double,
    lampIntensity: Float = 1.0f,
    lampWarmth: Float = 0.72f,
  ) {
    if (!isInstalled) return
    val lm = engine.lightManager
    val d2 = refD2
    val scale = lampIntensity.coerceIn(0f, 2.2f)
    val w = lampWarmth.coerceIn(0f, 1f)
    val daylight = ((altitudeDegrees + 4.0) / 28.0).coerceIn(0.0, 1.0).toFloat()
    val areaGain = sqrt(totalPortalArea / 6.0f).coerceIn(0.70f, 1.65f)

    // 2700K–3000K warm architectural tungsten tint
    val warmR = 1.0f
    val warmG = 0.86f - 0.16f * w
    val warmB = 0.66f - 0.32f * w
    val fixDiv = if (fixturePools.isNotEmpty()) sqrt(fixturePools.size.toFloat()) else 1f

    val gi = lastGiSolution
    val cRgb = gi?.deepFillRgb ?: floatArrayOf(1.0f, 0.92f, 0.84f)
    val fRgb = gi?.floorBleedRgb ?: floatArrayOf(1.0f, 0.90f, 0.78f)

    when (preset) {
      "golden" -> {
        setLight(lm, centerBounce, cRgb[0], cRgb[1] * 0.90f, cRgb[2] * 0.76f, 4000f * d2 * scale)
        setLight(lm, floorBounce, fRgb[0], fRgb[1] * 0.88f, fRgb[2] * 0.72f, 2400f * d2)
        setPortals(lm, 1.0f, 0.82f, 0.60f, 125000f * d2 * areaGain)
        for (f in fixturePools) setLight(lm, f, warmR, warmG, warmB, (15000f * d2 * scale) / fixDiv)
      }
      "studio" -> {
        setLight(lm, centerBounce, 0.99f, 0.98f, 0.97f, 4400f * d2 * scale)
        setLight(lm, floorBounce, fRgb[0], fRgb[1], fRgb[2], 2400f * d2)
        setPortals(lm, 0.92f, 0.96f, 1.0f, 130000f * d2 * areaGain)
        for (f in fixturePools) setLight(lm, f, 1.0f, 0.86f, 0.66f, (11000f * d2 * scale) / fixDiv)
      }
      "evening" -> {
        setLight(lm, centerBounce, warmR, warmG * 0.98f, warmB, 3800f * d2 * scale)
        setLight(lm, floorBounce, fRgb[0], fRgb[1] * 0.90f, fRgb[2] * 0.82f, 1800f * d2 * scale)
        setPortals(lm, 0.54f, 0.68f, 1.0f, 52000f * d2 * areaGain)
        for (f in fixturePools) setLight(lm, f, warmR, warmG * 0.95f, warmB * 0.88f, (19000f * d2 * scale) / fixDiv)
      }
      "night" -> {
        setLight(lm, centerBounce, warmR, warmG * 0.94f, warmB * 0.84f, 3400f * d2 * scale)
        setLight(lm, floorBounce, fRgb[0], fRgb[1] * 0.86f, fRgb[2] * 0.78f, 1400f * d2 * scale)
        setPortals(lm, 0.42f, 0.56f, 0.95f, 24000f * d2 * areaGain)
        for (f in fixturePools) setLight(lm, f, warmR, warmG * 0.92f, warmB * 0.80f, (23000f * d2 * scale) / fixDiv)
      }
      else -> {
        val dayGain = 0.72f + 0.35f * daylight
        setLight(lm, centerBounce, cRgb[0], cRgb[1], cRgb[2], 3600f * d2 * dayGain)
        setLight(lm, floorBounce, fRgb[0], fRgb[1], fRgb[2], 2400f * d2 * dayGain)
        setPortals(lm, 0.90f, 0.95f, 1.0f, 145000f * d2 * areaGain * (0.35f + 0.65f * daylight))
        for (f in fixturePools) setLight(lm, f, warmR, warmG, warmB, (13000f * d2 * scale) / fixDiv)
      }
    }
  }

  private fun setPortals(lm: LightManager, r: Float, g: Float, b: Float, totalIntensity: Float) {
    for (i in portalLights.indices) {
      val e = portalLights[i]
      val weight = portalWeights.getOrElse(i) { 1f / max(1, portalLights.size) }
      val inst = lm.getInstance(e)
      if (inst != 0) {
        lm.setColor(inst, r, g, b)
        lm.setIntensity(inst, totalIntensity * weight)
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

  private fun createPortalSpot(
    x: Float,
    y: Float,
    z: Float,
    dx: Float,
    dy: Float,
    dz: Float,
    r: Float,
    g: Float,
    b: Float,
    intensity: Float,
    falloff: Float,
  ): Int {
    val entity = EntityManager.get().create()
    LightManager.Builder(LightManager.Type.FOCUSED_SPOT)
      .color(r, g, b)
      .intensity(intensity)
      .position(x, y, z)
      .direction(dx, dy, dz)
      .spotLightCone(1.15f, 1.52f)
      .falloff(falloff.coerceAtLeast(5.0f))
      .castShadows(false)
      .build(engine, entity)
    scene.addEntity(entity)
    entities.add(entity)
    return entity
  }

  private fun setLight(lm: LightManager, entity: Int, r: Float, g: Float, b: Float, intensity: Float) {
    if (entity == 0) return
    val effective = if (entity == centerBounce) {
      centerBaseIntensity = intensity
      if (dragLod) intensity * 1.60f else intensity
    } else {
      intensity
    }
    val inst = lm.getInstance(entity)
    if (inst != 0) {
      lm.setColor(inst, r, g, b)
      lm.setIntensity(inst, effective)
    }
  }

  fun destroy() {
    dragLod = false
    for (entity in entities) {
      scene.removeEntity(entity)
      engine.destroyEntity(entity)
      EntityManager.get().destroy(entity)
    }
    entities.clear()
    portalLights.clear()
    portalWeights.clear()
    fixturePools.clear()
    floorBounce = 0
    wallBounce = 0
    centerBounce = 0
    lastGiSolution = null
  }
}
