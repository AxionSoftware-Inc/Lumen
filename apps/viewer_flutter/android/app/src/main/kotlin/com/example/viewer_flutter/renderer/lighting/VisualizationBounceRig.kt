package com.example.viewer_flutter.renderer.lighting

import com.example.viewer_flutter.renderer.contracts.BounceRigCommand
import com.example.viewer_flutter.renderer.contracts.WindowPortal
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
  private var effectivePortalArea: Float = 6.0f
  private var roomFootprint: Float = 24.0f
  private val entities = mutableListOf<Int>()
  private val attachedEntities = HashSet<Int>()
  private var dragLod = false
  private var centerBaseIntensity = 4200f
  private var lastGiSolution: InteriorGiSolver.GiSolution? = null
  private var lastPreset: String = "daylight"
  private var lastAltitudeDegrees: Double = 38.0
  private var lastLampIntensity: Float = 1.0f
  private var lastLampWarmth: Float = 0.72f
  private var lastHasDedicatedFixtureRig: Boolean = false
  private var lastSunCoverage: Float = 0.0f
  private var lastUniversalStrength: Float = 1.0f
  private var lastCommand: BounceRigCommand? = null

  val isInstalled: Boolean
    get() = entities.isNotEmpty()

  fun setDragLod(active: Boolean) {
    // Unified mobile GI rig keeps all 4 light sources active at all times to avoid touch-drag hitches.
  }

  fun install(
    center: FloatArray,
    half: FloatArray,
    windowYaw: Double = 0.0,
    fixturePositions: List<FloatArray> = emptyList(),
    portals: List<WindowPortal> = emptyList(),
  ) {
    destroy()
    val refDist = half[1].coerceAtLeast(0.5f)
    refD2 = refDist * refDist
    val span = max(half[0], max(half[1], half[2])).coerceAtLeast(1.5f)
    roomFootprint = (half[0] * 2.0f * half[2] * 2.0f).coerceAtLeast(6.0f)

    // 1. Lean Spatial GI bounce lights with natural window-to-depth falloff
    val primaryPortal = portals.firstOrNull { !it.isSkylight } ?: portals.firstOrNull()
    val bounceX = if (primaryPortal != null) center[0] * 0.78f + primaryPortal.center[0] * 0.22f else center[0]
    val bounceZ = if (primaryPortal != null) center[2] * 0.78f + primaryPortal.center[2] * 0.22f else center[2]
    centerBounce = createBouncePoint(
      x = center[0],
      y = center[1] + half[1] * 0.14f,
      z = center[2],
      r = 1.0f,
      g = 0.94f,
      b = 0.88f,
      intensity = 3200f * refD2,
      falloff = (span * 2.8f).coerceAtLeast(6.0f),
    )
    floorBounce = createBouncePoint(
      x = bounceX,
      y = (center[1] - half[1] * 0.55f).coerceAtLeast(0.25f),
      z = bounceZ,
      r = 1.0f,
      g = 0.93f,
      b = 0.84f,
      intensity = 2400f * refD2,
      falloff = (span * 2.4f).coerceAtLeast(5.2f),
    )
    wallBounce = createBouncePoint(
      x = center[0],
      y = center[1] + half[1] * 0.10f,
      z = center[2],
      r = 1.0f,
      g = 0.94f,
      b = 0.88f,
      intensity = 0f,
      falloff = (span * 2.5f).coerceAtLeast(5.4f),
    )

    // 2. Window Area Portal Array (up to 3 spatially distinct openings for cross-room daylight)
    if (portals.isNotEmpty()) {
      totalPortalArea = portals.sumOf { it.area.toDouble() }.toFloat().coerceIn(2.0f, 32.0f)
      effectivePortalArea = portals
        .sumOf { (it.area * (0.35f + 0.65f * it.skyVisibility)).toDouble() }
        .toFloat()
        .coerceIn(1.5f, 40.0f)
      val minSeparationSq = (span * 0.40f).let { it * it }
      val ranked = portals.sortedByDescending { it.area * (0.35f + 0.65f * it.skyVisibility) }
      val selected = mutableListOf<WindowPortal>()
      for (candidate in ranked) {
        if (selected.size >= 3) break
        val isDistinct = selected.none { prev ->
          val ddx = candidate.center[0] - prev.center[0]
          val ddz = candidate.center[2] - prev.center[2]
          val nDot = candidate.inwardNormal[0] * prev.inwardNormal[0] +
            candidate.inwardNormal[2] * prev.inwardNormal[2]
          (ddx * ddx + ddz * ddz) < minSeparationSq && nDot > 0.65f
        }
        if (isDistinct) selected.add(candidate)
      }
      if (selected.isEmpty()) selected.add(ranked.first())
      val rawWeights = selected.mapIndexed { idx, p ->
        val base = (p.area * (0.35f + 0.65f * p.skyVisibility)).coerceAtLeast(0.4f)
        if (idx == 0 && selected.size > 1) base * 0.68f else base
      }
      val weightSum = rawWeights.sum().coerceAtLeast(0.01f)
      for (i in selected.indices) {
        val portal = selected[i]
        val portalShare = rawWeights[i] / weightSum
        val ax: Float
        val ay: Float
        val az: Float
        val px: Float
        val py: Float
        val pz: Float
        if (portal.isSkylight) {
          ax = portal.inwardNormal[0] * 0.14f
          ay = -0.98f
          az = portal.inwardNormal[2] * 0.14f
          px = portal.center[0]
          py = portal.center[1] - 0.14f
          pz = portal.center[2]
        } else {
          val aimLen = sqrt(
            portal.inwardNormal[0] * portal.inwardNormal[0] +
              0.14f * 0.14f +
              portal.inwardNormal[2] * portal.inwardNormal[2],
          ).coerceAtLeast(0.001f)
          ax = portal.inwardNormal[0] / aimLen
          ay = -0.14f / aimLen
          az = portal.inwardNormal[2] / aimLen
          // Place the diffuse portal emitter 1.15m outside the window plane so interior floors
          // near glass doors never develop an inverse-square lamp hotspot.
          py = portal.center[1] + portal.height * 0.12f
          px = portal.center[0] - portal.inwardNormal[0] * 1.15f
          pz = portal.center[2] - portal.inwardNormal[2] * 1.15f
        }
        val spot = createPortalSpot(
          x = px, y = py, z = pz,
          dx = ax, dy = ay, dz = az,
          r = 0.90f, g = 0.95f, b = 1.0f,
          intensity = 34000f * refD2 * portalShare,
          falloff = span * 4.2f,
        )
        portalLights.add(spot)
        portalWeights.add(portalShare)
      }
    } else {
      totalPortalArea = 6.0f
      effectivePortalArea = 4.5f
      val portalX = center[0] + (cos(windowYaw) * half[0] * 0.78).toFloat()
      val portalZ = center[2] + (sin(windowYaw) * half[2] * 0.78).toFloat()
      val nx = -cos(windowYaw).toFloat()
      val nz = -sin(windowYaw).toFloat()
      portalLights.add(
        createPortalSpot(
          x = portalX, y = center[1] + half[1] * 0.20f, z = portalZ,
          dx = nx * 0.98f, dy = -0.18f, dz = nz * 0.98f,
          r = 0.90f, g = 0.95f, b = 1.0f,
          intensity = 34000f * refD2,
          falloff = span * 4.0f,
        ),
      )
      portalWeights.add(1.0f)
    }

    // 3. Single warm 2700K–2900K Area-Light pool at dominant fixture cluster
    val clusters = clusterFixtures(fixturePositions, center, half, mergeDist = span * 0.42f, maxClusters = 1)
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
    hasDedicatedFixtureRig: Boolean = false,
  ) {
    lastGiSolution = solution
    if (!isInstalled) return
    val lm = engine.lightManager
    if (floorBounce != 0) {
      val inst = lm.getInstance(floorBounce)
      if (inst != 0) {
        lm.setPosition(inst, solution.floorBleedPos[0], solution.floorBleedPos[1], solution.floorBleedPos[2])
      }
    }
    if (wallBounce != 0) {
      val inst = lm.getInstance(wallBounce)
      if (inst != 0) {
        lm.setPosition(inst, solution.wallBleedPos[0], solution.wallBleedPos[1], solution.wallBleedPos[2])
      }
    }
    if (centerBounce != 0) {
      val inst = lm.getInstance(centerBounce)
      if (inst != 0) {
        lm.setPosition(inst, solution.deepFillPos[0], solution.deepFillPos[1], solution.deepFillPos[2])
      }
    }
    lastCommand?.let(::applyCommand) ?: updateMood(
      preset = preset,
      altitudeDegrees = altitudeDegrees,
      lampIntensity = lastLampIntensity,
      lampWarmth = lastLampWarmth,
      hasDedicatedFixtureRig = hasDedicatedFixtureRig,
      sunCoverage = lastSunCoverage,
      universalStrength = lastUniversalStrength,
    )
  }

  /** Applies an immutable [BounceRigCommand] from an isolated lighting regime solver. */
  fun applyCommand(cmd: BounceRigCommand) {
    lastCommand = cmd
    if (!isInstalled) return
    val lm = engine.lightManager
    val d2 = refD2
    val u = lastUniversalStrength
    val apertureFactor = sqrt(effectivePortalArea / (roomFootprint * 0.25f).coerceAtLeast(1.5f))
      .coerceIn(0.75f, 1.55f)
    val fixDiv = if (fixturePools.isNotEmpty()) sqrt(fixturePools.size.toFloat()) else 1f
    val gi = lastGiSolution
    val cRgb = gi?.deepFillRgb ?: floatArrayOf(1.0f, 0.96f, 0.92f)
    val fRgb = gi?.floorBleedRgb ?: floatArrayOf(1.0f, 0.94f, 0.86f)
    val wRgb = gi?.wallBleedRgb ?: floatArrayOf(0.98f, 0.97f, 0.95f)
    val deepPower = (gi?.deepFillPower ?: 1.0f).coerceIn(0.65f, 1.65f)
    val floorPower = (gi?.floorBleedPower ?: 1.0f).coerceIn(0.65f, 1.65f)
    val wallPower = (gi?.wallBleedPower ?: 1.0f).coerceIn(0.65f, 1.65f)
    val mixW = cmd.neutralMixWithWhite.coerceIn(0f, 1f)
    fun blendWhite(src: FloatArray): FloatArray = floatArrayOf(
      src[0] + (1.0f - src[0]) * mixW,
      src[1] + (0.99f - src[1]) * mixW,
      src[2] + (0.98f - src[2]) * mixW,
    )
    val cMixed = blendWhite(cRgb)
    val fMixed = blendWhite(fRgb)
    setLight(
      lm,
      centerBounce,
      cMixed[0] * cmd.centerColorScaleR,
      cMixed[1] * cmd.centerColorScaleG,
      cMixed[2] * cmd.centerColorScaleB,
      cmd.centerIntensity * d2 * apertureFactor * deepPower * u,
    )
    setLight(
      lm,
      floorBounce,
      fMixed[0] * cmd.floorColorScaleR,
      fMixed[1] * cmd.floorColorScaleG,
      fMixed[2] * cmd.floorColorScaleB,
      cmd.floorIntensity * d2 * apertureFactor * floorPower * u,
    )
    setLight(
      lm,
      wallBounce,
      wRgb[0],
      wRgb[1],
      wRgb[2],
      cmd.wallIntensity * d2 * apertureFactor * wallPower * u,
    )
    setPortals(lm, cmd.portalColorR, cmd.portalColorG, cmd.portalColorB, cmd.portalTotalIntensity * d2 * apertureFactor * u)
    val w = lastLampWarmth.coerceIn(0f, 1f)
    val warmR = 1.0f
    val warmG = 0.86f - 0.16f * w
    val warmB = 0.66f - 0.32f * w
    for (f in fixturePools) {
      setLight(lm, f, warmR, warmG, warmB, (cmd.fixturePoolIntensity * d2 * u) / fixDiv)
    }
  }

  /** Adapts warm fixtures, window portal emitters, and GI bounce to the active lighting mood. */
  fun updateMood(
    preset: String,
    altitudeDegrees: Double,
    lampIntensity: Float = 1.0f,
    lampWarmth: Float = 0.72f,
    hasDedicatedFixtureRig: Boolean = false,
    sunCoverage: Float = 0.0f,
    universalStrength: Float = 1.0f,
  ) {
    lastPreset = preset
    lastAltitudeDegrees = altitudeDegrees
    lastCommand = null
    lastLampIntensity = lampIntensity
    lastLampWarmth = lampWarmth
    lastHasDedicatedFixtureRig = hasDedicatedFixtureRig
    lastSunCoverage = sunCoverage
    lastUniversalStrength = universalStrength.coerceIn(0f, 1f)
    if (!isInstalled) return
    val lm = engine.lightManager
    val d2 = refD2
    val u = lastUniversalStrength
    val scale = lampIntensity.coerceIn(0f, 2.2f)
    val w = lampWarmth.coerceIn(0f, 1f)
    val daylight = ((altitudeDegrees + 4.0) / 28.0).coerceIn(0.0, 1.0).toFloat()
    val apertureFactor = sqrt(effectivePortalArea / (roomFootprint * 0.25f).coerceAtLeast(1.5f))
      .coerceIn(0.75f, 1.55f)
    val portalSunAtten = 1.0f - 0.54f * sunCoverage.coerceIn(0f, 1f)

    // 2700K–3000K warm architectural tungsten tint
    val warmR = 1.0f
    val warmG = 0.86f - 0.16f * w
    val warmB = 0.66f - 0.32f * w
    val fixDiv = if (fixturePools.isNotEmpty()) sqrt(fixturePools.size.toFloat()) else 1f
    val poolScale = if (hasDedicatedFixtureRig) 0f else 1f
    val gi = lastGiSolution
    val cRgb = gi?.deepFillRgb ?: floatArrayOf(1.0f, 0.96f, 0.92f)
    val fRgb = gi?.floorBleedRgb ?: floatArrayOf(1.0f, 0.94f, 0.86f)
    val wRgb = gi?.wallBleedRgb ?: floatArrayOf(0.98f, 0.97f, 0.95f)
    val deepPower = (gi?.deepFillPower ?: 1.0f).coerceIn(0.65f, 1.65f)
    val floorPower = (gi?.floorBleedPower ?: 1.0f).coerceIn(0.65f, 1.65f)
    val wallPower = (gi?.wallBleedPower ?: 1.0f).coerceIn(0.65f, 1.65f)
    val sunCov = sunCoverage.coerceIn(0f, 1f)
    // Neutralize excess brown wood/wall tint during overcast daylight so white ceilings & plaster stay airy white,
    // while allowing full chromatic GI bleeding when warm sunlight rays strike surfaces directly.
    fun softDayTint(src: FloatArray, mixWhite: Float): FloatArray = floatArrayOf(
      src[0] + (1.0f - src[0]) * mixWhite,
      src[1] + (0.99f - src[1]) * mixWhite,
      src[2] + (0.98f - src[2]) * mixWhite,
    )
    val cDay = softDayTint(cRgb, 0.62f * (1f - sunCov))
    val fDay = softDayTint(fRgb, 0.52f * (1f - sunCov))

    when (preset) {
      "golden" -> {
        setLight(lm, centerBounce, cDay[0], cDay[1] * 0.94f, cDay[2] * 0.84f, (680f + 850f * sunCov) * d2 * apertureFactor * deepPower * u)
        setLight(lm, floorBounce, fDay[0], fDay[1] * 0.92f, fDay[2] * (0.82f - 0.14f * sunCov), (520f + 2250f * sunCov) * d2 * apertureFactor * floorPower * u)
        setLight(lm, wallBounce, wRgb[0], wRgb[1] * 0.88f, wRgb[2] * 0.74f, (if (sunCov > 0.08f) 1150f * sunCov else 0f) * d2 * apertureFactor * wallPower * u)
        setPortals(lm, 0.98f - 0.22f * sunCov, 0.92f - 0.12f * sunCov, 0.82f + 0.14f * sunCov, 15500f * d2 * apertureFactor * portalSunAtten * u)
        for (f in fixturePools) setLight(lm, f, warmR, warmG, warmB, (80f * d2 * scale * poolScale * u) / fixDiv)
      }
      "studio" -> {
        setLight(lm, centerBounce, 0.99f, 0.99f, 1.0f, (880f + 420f * sunCov) * d2 * apertureFactor * deepPower * u)
        setLight(lm, floorBounce, fDay[0], fDay[1], fDay[2], (640f + 1350f * sunCov) * d2 * apertureFactor * floorPower * u)
        setLight(lm, wallBounce, wRgb[0], wRgb[1], wRgb[2], (if (sunCov > 0.08f) 780f * sunCov else 0f) * d2 * apertureFactor * wallPower * u)
        setPortals(lm, 0.95f - 0.11f * sunCov, 0.97f - 0.03f * sunCov, 1.0f, 19500f * d2 * apertureFactor * portalSunAtten * u)
        for (f in fixturePools) setLight(lm, f, warmR, warmG, warmB, (80f * d2 * scale * poolScale * u) / fixDiv)
      }
      "evening" -> {
        val centerScale = if (hasDedicatedFixtureRig) 0.06f else 1.0f
        val floorScale = if (hasDedicatedFixtureRig) 0.14f else 1.0f
        setLight(lm, centerBounce, cRgb[0] * warmR, cRgb[1] * warmG, cRgb[2] * warmB, 3800f * d2 * scale * centerScale * u)
        setLight(lm, floorBounce, fRgb[0], fRgb[1] * 0.90f, fRgb[2] * 0.78f, 1800f * d2 * scale * floorScale * u)
        setLight(lm, wallBounce, wRgb[0], wRgb[1], wRgb[2], 0f)
        setPortals(lm, 0.42f, 0.62f, 1.0f, (if (hasDedicatedFixtureRig) 7000f else 14000f) * d2 * u)
        for (f in fixturePools) setLight(lm, f, warmR, warmG * 0.95f, warmB * 0.88f, (19000f * d2 * scale * poolScale * u) / fixDiv)
      }
      "night" -> {
        val centerScale = if (hasDedicatedFixtureRig) 0.05f else 1.0f
        val floorScale = if (hasDedicatedFixtureRig) 0.13f else 1.0f
        setLight(lm, centerBounce, cRgb[0] * warmR, cRgb[1] * warmG, cRgb[2] * warmB, 3400f * d2 * scale * centerScale * u)
        setLight(lm, floorBounce, fRgb[0], fRgb[1] * 0.86f, fRgb[2] * 0.74f, 1400f * d2 * scale * floorScale * u)
        setLight(lm, wallBounce, wRgb[0], wRgb[1], wRgb[2], 0f)
        setPortals(lm, 0.28f, 0.48f, 0.96f, (if (hasDedicatedFixtureRig) 2500f else 5500f) * d2 * u)
        for (f in fixturePools) setLight(lm, f, warmR, warmG * 0.92f, warmB * 0.80f, (23000f * d2 * scale * poolScale * u) / fixDiv)
      }
      else -> {
        val dayGain = (0.82f + 0.30f * daylight) * apertureFactor * u
        setLight(lm, centerBounce, cDay[0], cDay[1], cDay[2], (820f + 620f * sunCov) * d2 * dayGain * deepPower)
        setLight(lm, floorBounce, fDay[0], fDay[1], fDay[2], (580f + 2000f * sunCov) * d2 * dayGain * floorPower)
        setLight(lm, wallBounce, wRgb[0], wRgb[1], wRgb[2], (if (sunCov > 0.08f) 980f * sunCov else 0f) * d2 * dayGain * wallPower)
        setPortals(lm, 0.94f - 0.16f * sunCov, 0.97f - 0.05f * sunCov, 1.0f, 18500f * d2 * (0.80f + 0.30f * daylight) * apertureFactor * portalSunAtten * u)
        for (f in fixturePools) setLight(lm, f, warmR, warmG, warmB, (80f * d2 * scale * poolScale * u) / fixDiv)
      }
    }
  }

  private fun setPortals(lm: LightManager, r: Float, g: Float, b: Float, totalIntensity: Float) {
    for (i in portalLights.indices) {
      val e = portalLights[i]
      val weight = portalWeights.getOrElse(i) { 1f / max(1, portalLights.size) }
      val eff = totalIntensity * weight
      syncScenePresence(e, eff > 0.01f)
      val inst = lm.getInstance(e)
      if (inst != 0) {
        lm.setColor(inst, r, g, b)
        lm.setIntensity(inst, eff)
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
    if (intensity > 0.01f) {
      scene.addEntity(entity)
      attachedEntities.add(entity)
    }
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
    if (intensity > 0.01f) {
      scene.addEntity(entity)
      attachedEntities.add(entity)
    }
    entities.add(entity)
    return entity
  }

  private fun syncScenePresence(entity: Int, active: Boolean) {
    if (entity == 0) return
    if (active) {
      if (attachedEntities.add(entity)) scene.addEntity(entity)
    } else if (attachedEntities.remove(entity)) {
      scene.removeEntity(entity)
    }
  }

  private fun setLight(lm: LightManager, entity: Int, r: Float, g: Float, b: Float, intensity: Float) {
    if (entity == 0) return
    val effective = if (entity == centerBounce) {
      centerBaseIntensity = intensity
      if (dragLod) intensity * 1.60f else intensity
    } else {
      intensity
    }
    syncScenePresence(entity, effective > 0.01f)
    val inst = lm.getInstance(entity)
    if (inst != 0) {
      lm.setColor(inst, r, g, b)
      lm.setIntensity(inst, effective)
    }
  }

  fun destroy() {
    dragLod = false
    for (entity in entities) {
      if (attachedEntities.remove(entity)) scene.removeEntity(entity)
      engine.destroyEntity(entity)
      EntityManager.get().destroy(entity)
    }
    entities.clear()
    attachedEntities.clear()
    portalLights.clear()
    portalWeights.clear()
    fixturePools.clear()
    floorBounce = 0
    wallBounce = 0
    centerBounce = 0
    lastGiSolution = null
    lastCommand = null
  }
}
