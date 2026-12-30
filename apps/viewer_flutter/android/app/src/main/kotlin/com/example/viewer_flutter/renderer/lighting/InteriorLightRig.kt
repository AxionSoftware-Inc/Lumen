package com.example.viewer_flutter.renderer.lighting

import android.util.Log
import com.example.viewer_flutter.renderer.contracts.WindowPortal
import com.example.viewer_flutter.renderer.contracts.WindowPortalRigCommand
import com.example.viewer_flutter.renderer.geometry.TexturedGltfAsset
import com.example.viewer_flutter.renderer.shadows.ShadowSystemModule
import com.google.android.filament.Box
import com.google.android.filament.Engine
import com.google.android.filament.EntityManager
import com.google.android.filament.LightManager
import com.google.android.filament.Material
import com.google.android.filament.Scene
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * Manages a geometry-driven parallel-ray standoff Window Area Portal spotlight,
 * reflected fill spot, and soft ceiling bounce point light, keeping their intensities,
 * directions, and sun-portal visibility coupling synchronized with mood/time-of-day
 * presets and detected room openings.
 */
internal class InteriorLightRig(
  private val engine: Engine,
  private val scene: Scene,
) {
  private val lights = mutableListOf<Int>()
  private val attachedLights = HashSet<Int>()
  private var windowSpot: Int = 0
  private var windowSpot2: Int = 0
  private var keySpot: Int = 0
  private var ceilingLight: Int = 0
  private var refD2: Float = 1f
  private var windowDirX: Float = 0.796f
  private var windowDirZ: Float = 0.605f
  private var installedPortals: List<WindowPortal> = emptyList()
  private var standoffDist: Float = 2.8f
  private var portalOrigin: FloatArray = floatArrayOf(0f, 1.8f, 0f)
  private var portalHalfSpan: Float = 1.6f
  private var portalMinY: Float = 1.6f
  private var portalMaxY: Float = 3.6f
  private var baseSpotPos: FloatArray = floatArrayOf(0f, 2.5f, 0f)
  private var roomCenterPos: FloatArray = floatArrayOf(0f, 2.0f, 0f)
  private var roomFloorPosY: Float = 0f
  private var fixedSecondPortal: Boolean = false
  private var roomMaxHoriz: Float = 4.0f
  private var primaryIsSkylight: Boolean = false
  private var installedRoomFootprint: Float = 24.0f
  private var totalEffectivePortalArea: Float = 6.0f
  private var primaryThrowDist: Float = 5.4f
  private var hasSecondaryPortal: Boolean = false
  private var secSpotPos: FloatArray = floatArrayOf(0f, 2f, 0f)
  private var secWinDirX: Float = 0f
  private var secWinDirZ: Float = 0f
  private var secAim: FloatArray = floatArrayOf(0f, -0.35f, 0f)
  private var secThrowDist: Float = 5.4f
  private var secAreaScale: Float = 0.55f

  private var windowShadowEnabled = true
  private var secondaryWindowShadowEnabled = true

  val hasPortals: Boolean
    get() = installedPortals.isNotEmpty()
  var maxPortalSunDot: Float = 0.5f
    private set
  var dominantLightDir: FloatArray = floatArrayOf(-0.62f, -0.64f, -0.45f)
    private set
  var primaryShadowDir: FloatArray = floatArrayOf(-0.62f, -0.64f, -0.45f)
    private set
  var sunEntersPortal: Boolean = true
    private set
  var primaryPortalSunDot: Float = 0.5f
    private set
  var primaryPortalSkyVis: Float = 1.0f
    private set

  val lightCount: Int
    get() = lights.size

  fun install(
    center: FloatArray,
    half: FloatArray,
    floorY: Float,
    ceilingYBound: Float,
    windowAngle: Double,
    portals: List<WindowPortal> = emptyList(),
    occupiedCenter: FloatArray = center,
    occupiedHalf: FloatArray = half,
    asset: TexturedGltfAsset? = null,
  ) {
    destroy()
    installedPortals = portals
    val occupiedCeilingY = min(ceilingYBound, occupiedCenter[1] + occupiedHalf[1]).coerceAtLeast(floorY + 2.2f)
    val roomHeight = (occupiedCeilingY - floorY).coerceAtLeast(occupiedHalf[1] * 2.0f).coerceAtLeast(2.2f)
    val refDist = min(roomHeight * 0.5f, 1.85f).coerceAtLeast(1.0f)
    val maxHoriz = max(half[0], half[2]).coerceAtLeast(1.0f)
    roomMaxHoriz = maxHoriz
    installedRoomFootprint = min(
      half[0] * 2.0f * half[2] * 2.0f,
      (occupiedHalf[0] * 2.0f * occupiedHalf[2] * 2.0f) * 1.45f,
    ).coerceAtLeast(6.0f)
    totalEffectivePortalArea = portals
      .sumOf { (it.area * (0.35f + 0.65f * it.skyVisibility)).toDouble() }
      .toFloat()
      .coerceAtLeast(if (portals.isEmpty()) 4.5f else 1.5f)
    roomCenterPos = occupiedCenter.clone()
    roomFloorPosY = floorY
    val ceilingY = floorY + min(roomHeight * 0.66f, 2.85f)

    // Prefer a glazed, open-sky wall portal near the active floor band over far Pass-B envelope gaps,
    // and ensure a raycast-verified unobstructed standoff so exterior walls/balconies never block it.
    val blockers = if (asset != null) collectOpaqueBlockers(asset) else emptyList()
    val roomMidY = floorY + roomHeight * 0.5f
    var primaryPortal = InteriorWindowPortalDetector.selectPrimaryWallPortal(portals, roomMidY, roomHeight)
      ?: portals.firstOrNull()
    val aimX = occupiedCenter[0] * 0.65f + center[0] * 0.35f
    val aimZ = occupiedCenter[2] * 0.65f + center[2] * 0.35f
    var primaryResolvedStandoff = 1.65f
    if (primaryPortal != null && !primaryPortal.isSkylight && blockers.isNotEmpty()) {
      val (bestStandoff, bestClear) = resolveClearStandoff(
        asset!!, blockers, primaryPortal, occupiedCeilingY, floorY,
      )
      primaryResolvedStandoff = bestStandoff
      if (bestClear == 0) {
        val alternate = portals
          .filter { it !== primaryPortal && !it.isSkylight && it.area >= 1.2f }
          .map { cand -> cand to resolveClearStandoff(asset, blockers, cand, occupiedCeilingY, floorY) }
          .filter { it.second.second >= 2 }
          .maxByOrNull { InteriorWindowPortalDetector.portalRankScore(it.first) }
        if (alternate != null) {
          primaryPortal = alternate.first
          primaryResolvedStandoff = alternate.second.first
        }
      }
    }
    primaryIsSkylight = primaryPortal?.isSkylight == true

    val winDirX = if (primaryPortal != null && !primaryPortal.isSkylight) {
      -primaryPortal.inwardNormal[0]
    } else {
      cos(windowAngle).toFloat()
    }
    val winDirZ = if (primaryPortal != null && !primaryPortal.isSkylight) {
      -primaryPortal.inwardNormal[2]
    } else {
      sin(windowAngle).toFloat()
    }
    windowDirX = winDirX
    windowDirZ = winDirZ
    val sideX = -winDirZ
    val sideZ = winDirX

    val d2 = refDist * refDist
    refD2 = d2
    standoffDist = primaryResolvedStandoff

    val spotX: Float
    val spotY: Float
    val spotZ: Float
    val winAim: FloatArray
    if (primaryPortal != null && primaryPortal.isSkylight) {
      portalOrigin = primaryPortal.center.clone()
      portalHalfSpan = (primaryPortal.width * 0.42f).coerceIn(0.4f, 2.2f)
      spotX = primaryPortal.center[0]
      spotZ = primaryPortal.center[2]
      spotY = (ceilingYBound - 0.25f).coerceAtLeast(floorY + 1.8f)
      portalMinY = spotY - 0.10f
      portalMaxY = spotY
      winAim = normalize3(-winDirX * 0.14f, -0.98f, -winDirZ * 0.14f)
      primaryThrowDist = (spotY - floorY).coerceIn(2.6f, 9.0f)
    } else {
      val portalHeight = primaryPortal?.height ?: roomHeight
      val originX = primaryPortal?.center?.get(0) ?: (center[0] + winDirX * half[0] * 0.88f)
      val originZ = primaryPortal?.center?.get(2) ?: (center[2] + winDirZ * half[2] * 0.88f)
      val originY = primaryPortal?.center?.get(1) ?: (floorY + roomHeight * 0.56f)
      portalOrigin = floatArrayOf(originX, originY, originZ)
      portalHalfSpan = ((primaryPortal?.width ?: (maxHoriz * 0.9f)) * 0.42f).coerceIn(0.6f, 2.6f)
      val inwardX = primaryPortal?.inwardNormal?.get(0) ?: -winDirX
      val inwardZ = primaryPortal?.inwardNormal?.get(2) ?: -winDirZ
      spotX = originX - inwardX * primaryResolvedStandoff
      spotZ = originZ - inwardZ * primaryResolvedStandoff
      val localCeiling = if (asset != null) findLocalCeilingY(asset, originX + inwardX * 0.8f, originZ + inwardZ * 0.8f, floorY, ceilingYBound) else occupiedCeilingY
      val safeCeilingY = min(occupiedCeilingY, localCeiling).coerceAtLeast(floorY + 2.05f)
      val safeHeight = (safeCeilingY - floorY).coerceAtLeast(2.05f)
      val portalTopClamp = if (primaryPortal != null) {
        (originY + portalHeight * 0.24f).coerceAtMost(safeCeilingY - 0.18f)
      } else {
        safeCeilingY - 0.22f
      }
      spotY = (floorY + min(safeHeight * 0.78f, 2.65f)).coerceAtMost(portalTopClamp).coerceAtLeast(floorY + 1.95f)
      portalMinY = (floorY + min(safeHeight * 0.62f, 2.15f)).coerceAtMost(spotY)
      portalMaxY = (safeCeilingY - 0.18f).coerceAtLeast(spotY)
      val toRoom = normalize3(
        aimX - spotX,
        (floorY + roomHeight * 0.32f) - spotY,
        aimZ - spotZ,
      )
      val blendedY = (toRoom[1] * 0.68f - 0.38f * 0.32f).coerceIn(-0.45f, -0.32f)
      winAim = normalize3(
        toRoom[0] * 0.55f + inwardX * 0.45f,
        blendedY,
        toRoom[2] * 0.55f + inwardZ * 0.45f,
      )
      val occMaxHoriz = max(occupiedHalf[0], occupiedHalf[2]).coerceAtLeast(1.5f)
      val aimDist = hypot((aimX - spotX).toDouble(), (aimZ - spotZ).toDouble()).toFloat()
      primaryThrowDist = max(aimDist, occMaxHoriz * 1.15f).coerceIn(3.2f, 13.0f)
    }
    baseSpotPos = floatArrayOf(spotX, spotY, spotZ)
    dominantLightDir = winAim
    primaryShadowDir = winAim

    val roomSpanPerp = abs(sideX) * (half[0] * 2f) + abs(sideZ) * (half[2] * 2f)
    val outerCone = atan2((roomSpanPerp * 0.44f).toDouble(), max(primaryThrowDist * 0.85f, 2.6f).toDouble())
      .toFloat().coerceIn(0.92f, 1.16f)
    val innerCone = (outerCone * 0.60f).coerceIn(0.55f, 0.72f)

    val clampedHoriz = maxHoriz.coerceAtMost(12.5f)
    val falloffDist = max(clampedHoriz * 2.8f, 24.0f)
    val windowShadow = ShadowSystemModule.buildWindowPortalShadowOptions(clampedHoriz)
    val spotEntity = EntityManager.get().create()
    LightManager.Builder(LightManager.Type.FOCUSED_SPOT)
      .color(0.97f, 0.99f, 1.0f)
      .intensity(980000f * d2)
      .position(spotX, spotY, spotZ)
      .direction(winAim[0], winAim[1], winAim[2])
      .spotLightCone(innerCone, outerCone)
      .falloff(falloffDist)
      .castShadows(true)
      .shadowOptions(windowShadow)
      .build(engine, spotEntity)
    scene.addEntity(spotEntity)
    attachedLights.add(spotEntity)
    lights.add(spotEntity)
    windowSpot = spotEntity
    windowShadowEnabled = true

    // Install a 512px DPCF secondary wing portal ONLY when the scene has a distinct second wall
    // opening (L-shaped apartment or multi-room layout) so secondary rooms receive soft shadows too.
    val secPortal = InteriorWindowPortalDetector.selectSecondaryWallPortal(portals, primaryPortal, roomMidY, roomHeight)
    val secWindowShadow = ShadowSystemModule.buildWindowSecondaryShadowOptions(clampedHoriz)
    val spot2Entity = EntityManager.get().create()
    if (secPortal != null) {
      hasSecondaryPortal = true
      val secStandoff = if (asset != null && blockers.isNotEmpty()) {
        resolveClearStandoff(asset, blockers, secPortal, occupiedCeilingY, floorY).first
      } else {
        1.45f
      }
      val sInX = secPortal.inwardNormal[0]
      val sInZ = secPortal.inwardNormal[2]
      secWinDirX = -sInX
      secWinDirZ = -sInZ
      val sx = secPortal.center[0] - sInX * secStandoff
      val sz = secPortal.center[2] - sInZ * secStandoff
      val sy = (floorY + min(roomHeight * 0.76f, 2.55f))
        .coerceAtMost((secPortal.center[1] + secPortal.height * 0.24f).coerceAtMost(occupiedCeilingY - 0.18f))
        .coerceAtLeast(floorY + 1.90f)
      secSpotPos = floatArrayOf(sx, sy, sz)
      val toRoom2 = normalize3(aimX - sx, (floorY + roomHeight * 0.30f) - sy, aimZ - sz)
      secAim = normalize3(toRoom2[0] * 0.40f + sInX * 0.60f, -0.36f, toRoom2[2] * 0.40f + sInZ * 0.60f)
      secThrowDist = hypot((aimX - sx).toDouble(), (aimZ - sz).toDouble()).toFloat().coerceIn(3.0f, 11.5f)
      val pEff = ((primaryPortal?.area ?: 6f) * (0.35f + 0.65f * (primaryPortal?.skyVisibility ?: 1f))).coerceAtLeast(1.5f)
      val sEff = (secPortal.area * (0.35f + 0.65f * secPortal.skyVisibility)).coerceAtLeast(1.0f)
      secAreaScale = (sqrt(sEff / pEff) * 0.62f).coerceIn(0.38f, 0.72f)

      LightManager.Builder(LightManager.Type.FOCUSED_SPOT)
        .color(0.95f, 0.98f, 1.0f)
        .intensity(0f)
        .position(sx, sy, sz)
        .direction(secAim[0], secAim[1], secAim[2])
        .spotLightCone(0.58f, 1.04f)
        .falloff(falloffDist)
        .castShadows(true)
        .shadowOptions(secWindowShadow)
        .build(engine, spot2Entity)
    } else {
      hasSecondaryPortal = false
      val wingShift = (portalHalfSpan * 0.24f).coerceIn(0.28f, 0.46f)
      LightManager.Builder(LightManager.Type.FOCUSED_SPOT)
        .color(0.96f, 0.98f, 1.0f)
        .intensity(0f)
        .position(spotX + sideX * wingShift, spotY, spotZ + sideZ * wingShift)
        .direction(winAim[0], winAim[1], winAim[2])
        .spotLightCone(0.60f, 1.04f)
        .falloff(falloffDist)
        .castShadows(false)
        .build(engine, spot2Entity)
    }
    fixedSecondPortal = false
    lights.add(spot2Entity)
    windowSpot2 = spot2Entity
    secondaryWindowShadowEnabled = hasSecondaryPortal

    Log.i(
      "LumenSample",
      "InteriorLightRig installed: spot=[$spotX, $spotY, $spotZ] standoff=${"%.2f".format(primaryResolvedStandoff)} throw=${"%.1f".format(primaryThrowDist)} cone=${"%.2f".format(outerCone)} " +
        "sec=$hasSecondaryPortal aim=[${winAim[0]}, ${winAim[1]}, ${winAim[2]}] falloff=$falloffDist d2=$d2 maxY=$portalMaxY skyVis=${primaryPortal?.skyVisibility ?: 1f}",
    )

    // Broad upper-room window bounce fill (keeps window-side ceilings/walls airy while decaying with depth).
    val keyAim = normalize3(
      -winDirX * 0.44f - sideX * 0.24f,
      -0.78f,
      -winDirZ * 0.44f - sideZ * 0.24f,
    )
    val keyEntity = EntityManager.get().create()
    LightManager.Builder(LightManager.Type.FOCUSED_SPOT)
      .color(0.98f, 0.98f, 1.0f)
      .intensity(3200f * d2)
      .position(
        center[0] + (winDirX * 0.36f + sideX * 0.16f) * half[0],
        ceilingY,
        center[2] + (winDirZ * 0.36f + sideZ * 0.16f) * half[2],
      )
      .direction(keyAim[0], keyAim[1], keyAim[2])
      .spotLightCone(0.85f, 1.42f)
      .falloff(maxHoriz * 2.8f)
      .castShadows(false)
      .build(engine, keyEntity)
    scene.addEntity(keyEntity)
    attachedLights.add(keyEntity)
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
    attachedLights.add(ceilingFill)
    lights.add(ceilingFill)
    ceilingLight = ceilingFill
  }

  fun evaluateSunCoupling(dx: Float, dy: Float, dz: Float) {
    val primaryPortal = InteriorWindowPortalDetector.selectPrimaryWallPortal(installedPortals)
      ?: installedPortals.firstOrNull()
    val sunQualifiedPortals = installedPortals.filter {
      it.skyVisibility >= (if (it.isGlazedWindow) 0.26f else 0.38f)
    }.ifEmpty { installedPortals.filter { it.skyVisibility >= 0.45f } }
    primaryPortalSkyVis = if (sunQualifiedPortals.isNotEmpty()) {
      sunQualifiedPortals.maxOf { it.skyVisibility }
    } else {
      primaryPortal?.skyVisibility ?: 1.0f
    }
    val pDot = if (primaryPortal != null) {
      dx * primaryPortal.inwardNormal[0] + dy * primaryPortal.inwardNormal[1] + dz * primaryPortal.inwardNormal[2]
    } else {
      -(dx * windowDirX + dz * windowDirZ)
    }
    primaryPortalSunDot = pDot
    val couplingPortals = if (sunQualifiedPortals.isNotEmpty()) sunQualifiedPortals else installedPortals
    maxPortalSunDot = if (couplingPortals.isNotEmpty()) {
      couplingPortals.maxOf { p ->
        dx * p.inwardNormal[0] + dy * p.inwardNormal[1] + dz * p.inwardNormal[2]
      }
    } else {
      pDot
    }
  }

  fun setWindowShadowEnabled(enabled: Boolean, secondaryEnabled: Boolean = enabled) {
    if (windowShadowEnabled != enabled) {
      windowShadowEnabled = enabled
      if (windowSpot != 0) {
        val inst = engine.lightManager.getInstance(windowSpot)
        if (inst != 0) engine.lightManager.setShadowCaster(inst, enabled)
      }
    }
    val effectiveSecondary = secondaryEnabled && hasSecondaryPortal
    if (secondaryWindowShadowEnabled != effectiveSecondary) {
      secondaryWindowShadowEnabled = effectiveSecondary
      if (windowSpot2 != 0) {
        val inst2 = engine.lightManager.getInstance(windowSpot2)
        if (inst2 != 0) engine.lightManager.setShadowCaster(inst2, effectiveSecondary)
      }
    }
  }

  /** Applies an immutable [WindowPortalRigCommand] produced by an isolated lighting profile. */
  fun applyCommand(cmd: WindowPortalRigCommand, dx: Float, dy: Float, dz: Float) {
    if (lights.isEmpty()) return
    val lm = engine.lightManager
    val d2 = refD2
    val winDirX = windowDirX
    val winDirZ = windowDirZ
    val sideX = -winDirZ
    val sideZ = winDirX

    val lateralNudge = (dx * sideX + dz * sideZ).coerceIn(-0.85f, 0.85f)
    val lateralSlide = -lateralNudge * (portalHalfSpan * 0.30f)
    val altNorm = ((-dy) - 0.18f).coerceIn(0f, 0.72f) / 0.72f
    val dynY = if (primaryIsSkylight) {
      baseSpotPos[1]
    } else {
      portalMinY + (portalMaxY - portalMinY) * (0.56f + 0.38f * altNorm)
    }
    val dynCenterX = baseSpotPos[0] + sideX * lateralSlide
    val dynCenterZ = baseSpotPos[2] + sideZ * lateralSlide

    val winAim = if (primaryIsSkylight) {
      normalize3(
        -winDirX * 0.14f + sideX * (0.32f * lateralNudge),
        dy.coerceIn(-0.98f, -0.76f),
        -winDirZ * 0.14f + sideZ * (0.32f * lateralNudge),
      )
    } else {
      val gentlePitch = (dy * 0.42f - 0.24f).coerceIn(cmd.horizontalAimPitchMin, cmd.horizontalAimPitchMax)
      normalize3(
        -winDirX * 0.88f + sideX * (0.28f * lateralNudge),
        gentlePitch,
        -winDirZ * 0.88f + sideZ * (0.28f * lateralNudge),
      )
    }

    evaluateSunCoupling(dx, dy, dz)
    this.sunEntersPortal = cmd.sunEntersPortal
    val hemiBoost = 0.78f + 0.42f * ((primaryPortalSunDot + 1f) * 0.5f)
    val keyAim = normalize3(
      -winDirX * 0.40f + sideX * (0.24f * lateralNudge - 0.18f),
      -0.87f,
      -winDirZ * 0.40f + sideZ * (0.24f * lateralNudge - 0.18f),
    )
    dominantLightDir = if (cmd.sunEntersPortal) {
      val sunW = (maxPortalSunDot * 1.35f).coerceIn(0.28f, 0.85f)
      val skyW = 1f - sunW
      normalize3(
        dx * sunW + winAim[0] * skyW,
        dy * sunW + winAim[1] * skyW,
        dz * sunW + winAim[2] * skyW,
      )
    } else {
      winAim
    }
    primaryShadowDir = dominantLightDir
    val apertureFactor = sqrt(
      totalEffectivePortalArea / (installedRoomFootprint * 0.25f).coerceAtLeast(1.5f),
    ).coerceIn(0.80f, 1.48f)

    if (windowSpot != 0) {
      val throwComp = if (cmd.sunEntersPortal) {
        ((primaryThrowDist / 5.4f) * (primaryThrowDist / 5.4f) * (1.78f / d2)).coerceIn(0.75f, 1.65f)
      } else {
        ((primaryThrowDist / 5.4f) * (primaryThrowDist / 5.4f) * (1.78f / d2)).coerceIn(0.65f, 3.40f)
      }
      val mainIntensity = cmd.windowBaseIntensity * d2 * throwComp * hemiBoost.coerceAtLeast(if (cmd.sunEntersPortal) 0.78f else 0.90f) * apertureFactor
      syncLightPresence(windowSpot, mainIntensity > 0.01f)
      val instance = lm.getInstance(windowSpot)
      lm.setPosition(instance, dynCenterX, dynY, dynCenterZ)
      lm.setDirection(instance, winAim[0], winAim[1], winAim[2])
      lm.setColor(instance, cmd.windowColorR, cmd.windowColorG, cmd.windowColorB)
      lm.setIntensity(instance, mainIntensity)
    }
    if (windowSpot2 != 0 && hasSecondaryPortal && !cmd.sunEntersPortal && cmd.windowBaseIntensity > 1000f) {
      val secThrowComp = ((secThrowDist / 5.4f) * (secThrowDist / 5.4f) * (1.78f / d2)).coerceIn(0.65f, 3.00f)
      val secIntensity = cmd.windowBaseIntensity * d2 * secThrowComp * secAreaScale * apertureFactor
      syncLightPresence(windowSpot2, secIntensity > 0.01f)
      val inst2 = lm.getInstance(windowSpot2)
      lm.setPosition(inst2, secSpotPos[0], secSpotPos[1], secSpotPos[2])
      lm.setDirection(inst2, secAim[0], secAim[1], secAim[2])
      lm.setColor(inst2, cmd.wingColorR, cmd.wingColorG, cmd.wingColorB)
      lm.setIntensity(inst2, secIntensity)
      lm.setShadowCaster(inst2, secondaryWindowShadowEnabled && hasSecondaryPortal)
    } else {
      syncLightPresence(windowSpot2, false)
    }

    val keyInst = if (keySpot != 0) lm.getInstance(keySpot) else 0
    val ceilInst = if (ceilingLight != 0) lm.getInstance(ceilingLight) else 0
    if (keyInst != 0) {
      lm.setDirection(keyInst, keyAim[0], keyAim[1], keyAim[2])
      lm.setColor(keyInst, cmd.bounceFillR, cmd.bounceFillG, cmd.bounceFillB)
      val kInt = 3200f * d2 * apertureFactor * cmd.keyBounceScale
      lm.setIntensity(keyInst, kInt)
      syncLightPresence(keySpot, kInt > 0.01f)
    }
    if (ceilInst != 0) {
      lm.setColor(ceilInst, cmd.bounceFillR, cmd.bounceFillG, cmd.bounceFillB)
      val cInt = 420f * d2 * apertureFactor * cmd.keyBounceScale
      lm.setIntensity(ceilInst, cInt)
      syncLightPresence(ceilingLight, cInt > 0.01f)
    }
  }

  fun updateMood(
    preset: String,
    dx: Float,
    dy: Float,
    dz: Float,
    skyGain: Float,
    lampScale: Float,
    lampWarmth: Float,
    sunEntersPortal: Boolean,
    hasDedicatedFixtureRig: Boolean = false,
    sunCoverage: Float = if (sunEntersPortal) 0.5f else 0.0f,
  ) {
    if (lights.isEmpty()) return
    val lm = engine.lightManager
    val d2 = refD2
    val clampedScale = lampScale.coerceIn(0f, 2.5f)
    val warmth = lampWarmth.coerceIn(0f, 1f)
    val lampR = 0.90f + 0.10f * warmth
    val lampG = 0.94f - 0.22f * warmth
    val lampB = 1.00f - 0.58f * warmth

    val winDirX = windowDirX
    val winDirZ = windowDirZ
    val sideX = -winDirZ
    val sideZ = winDirX

    val lateralNudge = (dx * sideX + dz * sideZ).coerceIn(-0.85f, 0.85f)
    val lateralSlide = -lateralNudge * (portalHalfSpan * 0.30f)
    val altNorm = ((-dy) - 0.18f).coerceIn(0f, 0.72f) / 0.72f
    val dynY = if (primaryIsSkylight) {
      baseSpotPos[1]
    } else {
      portalMinY + (portalMaxY - portalMinY) * (0.56f + 0.38f * altNorm)
    }
    val dynCenterX = baseSpotPos[0] + sideX * lateralSlide
    val dynCenterZ = baseSpotPos[2] + sideZ * lateralSlide

    val winAim = if (primaryIsSkylight) {
      normalize3(
        -winDirX * 0.14f + sideX * (0.32f * lateralNudge),
        dy.coerceIn(-0.98f, -0.76f),
        -winDirZ * 0.14f + sideZ * (0.32f * lateralNudge),
      )
    } else {
      val gentlePitch = (dy * 0.34f - 0.12f).coerceIn(-0.34f, -0.16f)
      normalize3(
        -winDirX * 0.88f + sideX * (0.28f * lateralNudge),
        gentlePitch,
        -winDirZ * 0.88f + sideZ * (0.28f * lateralNudge),
      )
    }

    val halfWing = (portalHalfSpan * 0.14f).coerceIn(0.16f, 0.24f)
    fun setWindow(
      r: Float,
      g: Float,
      b: Float,
      intensity: Float,
      aim: FloatArray,
      spreadScale: Float = 0.46f,
      wingR: Float = r * 0.92f,
      wingG: Float = g * 0.96f,
      wingB: Float = (b * 1.04f).coerceAtMost(1.0f),
    ) {
      // Direct all primary window energy through the crisp 1024px DPCF caster so thin chair and
      // barstool legs cast unified dark umbras with distance-dependent softening and no ghost fill.
      val mainShare = 1.0f
      val wingShare = 0.0f
      val p1x = dynCenterX
      val p1z = dynCenterZ
      if (windowSpot != 0) {
        val mainIntensity = intensity * mainShare
        syncLightPresence(windowSpot, mainIntensity > 0.01f)
        val instance = lm.getInstance(windowSpot)
        lm.setPosition(instance, p1x, dynY, p1z)
        lm.setDirection(instance, aim[0], aim[1], aim[2])
        lm.setColor(instance, r, g, b)
        lm.setIntensity(instance, mainIntensity)
      }
      if (windowSpot2 != 0) {
        val wingIntensity = intensity * wingShare
        syncLightPresence(windowSpot2, wingIntensity > 0.01f)
        val instance2 = lm.getInstance(windowSpot2)
        if (instance2 != 0 && wingIntensity > 0.01f) {
          val p2x = dynCenterX + sideX * halfWing * 0.6f
          val p2z = dynCenterZ + sideZ * halfWing * 0.6f
          lm.setPosition(instance2, p2x, dynY, p2z)
          val aim2 = normalize3(
            (roomCenterPos[0] - p2x) * 0.14f + aim[0] * 0.86f,
            aim[1],
            (roomCenterPos[2] - p2z) * 0.14f + aim[2] * 0.86f,
          )
          lm.setDirection(instance2, aim2[0], aim2[1], aim2[2])
          lm.setColor(instance2, wingR, wingG, wingB)
          lm.setIntensity(instance2, wingIntensity)
        }
      }
    }
    val keyInst = if (keySpot != 0) lm.getInstance(keySpot) else 0
    val ceilInst = if (ceilingLight != 0) lm.getInstance(ceilingLight) else 0

    evaluateSunCoupling(dx, dy, dz)
    this.sunEntersPortal = sunEntersPortal
    val hemiBoost = 0.78f + 0.42f * ((primaryPortalSunDot + 1f) * 0.5f)
    val keyAim = normalize3(
      -winDirX * 0.40f + sideX * (0.24f * lateralNudge - 0.18f),
      -0.87f,
      -winDirZ * 0.40f + sideZ * (0.24f * lateralNudge - 0.18f),
    )
    dominantLightDir = if (sunEntersPortal) {
      val sunW = (maxPortalSunDot * 1.35f).coerceIn(0.28f, 0.85f)
      val skyW = 1f - sunW
      normalize3(
        dx * sunW + winAim[0] * skyW,
        dy * sunW + winAim[1] * skyW,
        dz * sunW + winAim[2] * skyW,
      )
    } else {
      winAim
    }
    primaryShadowDir = dominantLightDir
    val sunCov = if (sunEntersPortal) sunCoverage.coerceIn(0.05f, 1.0f) else 0f
    val apertureFactor = sqrt(
      totalEffectivePortalArea / (installedRoomFootprint * 0.25f).coerceAtLeast(1.5f),
    ).coerceIn(0.80f, 1.48f)

    fun applyDaylightBounceFill(r: Float, g: Float, b: Float, scale: Float) {
      if (keyInst != 0) {
        lm.setDirection(keyInst, keyAim[0], keyAim[1], keyAim[2])
        lm.setColor(keyInst, r, g, b)
        val kInt = 3200f * d2 * scale
        lm.setIntensity(keyInst, kInt)
        syncLightPresence(keySpot, kInt > 0.01f)
      }
      if (ceilInst != 0) {
        lm.setColor(ceilInst, r, g, b)
        val cInt = 420f * d2 * scale
        lm.setIntensity(ceilInst, cInt)
        syncLightPresence(ceilingLight, cInt > 0.01f)
      }
    }

    when (preset) {
      "golden" -> {
        val baseWin = 175000f + (65000f - 175000f) * sunCov
        val winIntensity = baseWin * d2 * skyGain.coerceAtLeast(0.72f) * hemiBoost * apertureFactor
        // When direct golden sunlight enters, shift diffuse sky window fill cooler twilight lavender
        // so shaded zones contrast authentically against warm sunset shafts.
        val winR = 0.97f + (0.62f - 0.97f) * sunCov
        val winG = 0.88f + (0.72f - 0.88f) * sunCov
        val winB = 0.78f + (1.0f - 0.78f) * sunCov
        setWindow(
          winR, winG, winB,
          winIntensity, winAim,
          wingR = 0.74f, wingG = 0.80f, wingB = 1.0f,
        )
        applyDaylightBounceFill(1.0f, 0.90f, 0.78f, skyGain.coerceAtLeast(0.70f) * apertureFactor * (0.68f - 0.25f * sunCov))
      }
      "evening" -> {
        // Blue Hour cool twilight portal contrasting against warm 2700-2900K room lamps.
        val winIntensity = if (hasDedicatedFixtureRig) 25000f * d2 else 38000f * d2
        setWindow(
          0.38f, 0.58f, 1.0f,
          winIntensity, winAim,
          spreadScale = 0.46f,
          wingR = 0.30f, wingG = 0.50f, wingB = 1.0f,
        )
        val fillScale = if (hasDedicatedFixtureRig) 0.025f else 1.0f
        if (keyInst != 0) {
          lm.setDirection(keyInst, keyAim[0], keyAim[1], keyAim[2])
          lm.setColor(keyInst, lampR, lampG, lampB)
          val kInt = 260000f * d2 * clampedScale * fillScale
          lm.setIntensity(keyInst, kInt)
          syncLightPresence(keySpot, kInt > 0.01f)
        }
        if (ceilInst != 0) {
          lm.setColor(ceilInst, lampR, lampG, lampB)
          val cInt = 3200f * d2 * clampedScale * if (hasDedicatedFixtureRig) 0.14f else 1.0f
          lm.setIntensity(ceilInst, cInt)
          syncLightPresence(ceilingLight, cInt > 0.01f)
        }
      }
      "night" -> {
        // Cool moonlight blue window accent contrasting with warm interior fixtures (wing shadow off for GPU budget).
        val winIntensity = if (hasDedicatedFixtureRig) 10500f * d2 else 18000f * d2
        setWindow(
          0.28f, 0.48f, 0.96f,
          winIntensity, winAim,
          spreadScale = if (hasDedicatedFixtureRig) 0.0f else 0.46f,
          wingR = 0.24f, wingG = 0.42f, wingB = 0.94f,
        )
        val fillScale = if (hasDedicatedFixtureRig) 0.015f else 1.0f
        if (keyInst != 0) {
          lm.setDirection(keyInst, keyAim[0], keyAim[1], keyAim[2])
          lm.setColor(keyInst, lampR, lampG, lampB)
          val kInt = 280000f * d2 * clampedScale * fillScale
          lm.setIntensity(keyInst, kInt)
          syncLightPresence(keySpot, kInt > 0.01f)
        }
        if (ceilInst != 0) {
          lm.setColor(ceilInst, lampR, lampG, lampB)
          val cInt = 3500f * d2 * clampedScale * if (hasDedicatedFixtureRig) 0.10f else 1.0f
          lm.setIntensity(ceilInst, cInt)
          syncLightPresence(ceilingLight, cInt > 0.01f)
        }
      }
      "studio" -> {
        val baseWin = 235000f + (105000f - 235000f) * sunCov
        val winIntensity = baseWin * d2 * apertureFactor
        val winR = 0.95f + (0.80f - 0.95f) * sunCov
        val winG = 0.98f + (0.90f - 0.98f) * sunCov
        setWindow(
          winR, winG, 1.0f,
          winIntensity, winAim,
          wingR = 0.90f, wingG = 0.94f, wingB = 1.0f,
        )
        applyDaylightBounceFill(0.98f, 0.99f, 1.0f, apertureFactor * (0.72f - 0.25f * sunCov))
      }
      else -> {
        val baseWin = 210000f + (85000f - 210000f) * sunCov
        val winIntensity = baseWin * d2 * skyGain.coerceAtLeast(0.78f) *
          hemiBoost.coerceAtLeast(0.90f) * apertureFactor
        // Keep overcast window portal diffuse neutral-cool sky while global SH+IBL fills the room smoothly
        // without creating a floor spotlight disc in front of glass doors.
        val winR = 0.93f + (0.72f - 0.93f) * sunCov
        val winG = 0.97f + (0.86f - 0.97f) * sunCov
        val winB = 1.00f
        setWindow(
          winR, winG, winB,
          winIntensity, winAim,
          wingR = 0.84f, wingG = 0.93f, wingB = 1.0f,
        )
        applyDaylightBounceFill(0.98f, 0.99f, 1.0f, skyGain.coerceAtLeast(0.78f) * apertureFactor * (0.72f - 0.26f * sunCov))
      }
    }
  }

  private fun syncLightPresence(entity: Int, active: Boolean) {
    if (entity == 0) return
    if (active) {
      if (attachedLights.add(entity)) scene.addEntity(entity)
    } else if (attachedLights.remove(entity)) {
      scene.removeEntity(entity)
    }
  }

  fun destroy() {
    lights.forEach { entity ->
      if (attachedLights.remove(entity)) scene.removeEntity(entity)
      engine.destroyEntity(entity)
      EntityManager.get().destroy(entity)
    }
    lights.clear()
    attachedLights.clear()
    windowSpot = 0
    windowSpot2 = 0
    keySpot = 0
    ceilingLight = 0
  }

  private fun findLocalCeilingY(
    asset: TexturedGltfAsset,
    spotX: Float,
    spotZ: Float,
    floorY: Float,
    maxCeilingY: Float,
  ): Float {
    val rm = engine.renderableManager
    val tm = engine.transformManager
    val localBox = Box()
    val xf = FloatArray(16)
    var bestCeilY = maxCeilingY
    for (entity in asset.renderableEntities) {
      val inst = rm.getInstance(entity)
      if (inst == 0 || rm.getPrimitiveCount(inst) == 0) continue
      val eName = asset.nameOf(entity).lowercase()
      if (eName.contains("glass") || eName.contains("glaz") || eName.contains("oyna") ||
        eName.contains("window") || eName.contains("curtain") || eName.contains("tulle")
      ) continue
      var anyOpaque = false
      for (p in 0 until rm.getPrimitiveCount(inst)) {
        if (rm.getMaterialInstanceAt(inst, p).material.blendingMode == Material.BlendingMode.OPAQUE) {
          anyOpaque = true
          break
        }
      }
      if (!anyOpaque) continue
      rm.getAxisAlignedBoundingBox(inst, localBox)
      val c = localBox.center
      val h = localBox.halfExtent
      val ti = tm.getInstance(entity)
      var mnX = Float.POSITIVE_INFINITY; var mnY = Float.POSITIVE_INFINITY; var mnZ = Float.POSITIVE_INFINITY
      var mxX = Float.NEGATIVE_INFINITY; var mxZ = Float.NEGATIVE_INFINITY
      if (ti != 0) {
        tm.getWorldTransform(ti, xf)
        for (sx in -1..1 step 2) for (sy in -1..1 step 2) for (sz in -1..1 step 2) {
          val px = c[0] + h[0] * sx; val py = c[1] + h[1] * sy; val pz = c[2] + h[2] * sz
          val wx = xf[0] * px + xf[4] * py + xf[8] * pz + xf[12]
          val wy = xf[1] * px + xf[5] * py + xf[9] * pz + xf[13]
          val wz = xf[2] * px + xf[6] * py + xf[10] * pz + xf[14]
          if (wx < mnX) mnX = wx
          if (wx > mxX) mxX = wx
          if (wy < mnY) mnY = wy
          if (wz < mnZ) mnZ = wz
          if (wz > mxZ) mxZ = wz
        }
      } else {
        mnX = c[0] - h[0]; mxX = c[0] + h[0]
        mnY = c[1] - h[1]
        mnZ = c[2] - h[2]; mxZ = c[2] + h[2]
      }
      val spanX = mxX - mnX
      val spanZ = mxZ - mnZ
      if (spanX >= 0.45f && spanZ >= 0.45f && max(spanX, spanZ) >= 1.2f &&
        spotX in (mnX - 0.35f)..(mxX + 0.35f) &&
        spotZ in (mnZ - 0.35f)..(mxZ + 0.35f) &&
        mnY in (floorY + 2.20f)..bestCeilY
      ) {
        bestCeilY = mnY
      }
    }
    return bestCeilY
  }

  private data class BlockerEntity(
    val entity: Int,
    val slots: List<com.example.viewer_flutter.renderer.materials.VisualizationGlbMaterials.Primitive>,
    val xform: FloatArray,
    val minX: Float, val minY: Float, val minZ: Float,
    val maxX: Float, val maxY: Float, val maxZ: Float,
  )

  private fun collectOpaqueBlockers(asset: TexturedGltfAsset): List<BlockerEntity> {
    val layout = asset.materialsLayout ?: return emptyList()
    val rm = engine.renderableManager
    val tm = engine.transformManager
    val box = Box()
    val out = ArrayList<BlockerEntity>()
    for (entity in asset.renderableEntities) {
      val inst = rm.getInstance(entity)
      if (inst == 0 || rm.getPrimitiveCount(inst) <= 0) continue
      val eName = asset.nameOf(entity).lowercase()
      if (eName.contains("glass") || eName.contains("glaz") || eName.contains("oyna") ||
        eName.contains("window") || eName.contains("curtain") || eName.contains("tulle") ||
        eName.contains("sheer") || eName.contains("parda")
      ) continue
      val primCount = rm.getPrimitiveCount(inst)
      val matNames = List(primCount) { rm.getMaterialInstanceAt(inst, it).name.orEmpty() }
      val slots = asset.giPrimitives(entity) ?: layout.primitives(asset.nameOf(entity), matNames) ?: continue
      val opaqueSlots = slots.filter { p ->
        val d = layout.description(p.material)
        p.positions != null && d != null && !d.transparent && !d.transmission && !d.masked && !d.unlit
      }
      if (opaqueSlots.isEmpty()) continue
      rm.getAxisAlignedBoundingBox(inst, box)
      val lc = box.center; val lh = box.halfExtent
      val xf = FloatArray(16)
      val ti = tm.getInstance(entity)
      if (ti != 0) tm.getWorldTransform(ti, xf) else {
        xf[0] = 1f; xf[5] = 1f; xf[10] = 1f; xf[15] = 1f
      }
      var mnX = Float.POSITIVE_INFINITY; var mnY = Float.POSITIVE_INFINITY; var mnZ = Float.POSITIVE_INFINITY
      var mxX = Float.NEGATIVE_INFINITY; var mxY = Float.NEGATIVE_INFINITY; var mxZ = Float.NEGATIVE_INFINITY
      for (sx in -1..1 step 2) for (sy in -1..1 step 2) for (sz in -1..1 step 2) {
        val px = lc[0] + lh[0] * sx; val py = lc[1] + lh[1] * sy; val pz = lc[2] + lh[2] * sz
        val wx = xf[0] * px + xf[4] * py + xf[8] * pz + xf[12]
        val wy = xf[1] * px + xf[5] * py + xf[9] * pz + xf[13]
        val wz = xf[2] * px + xf[6] * py + xf[10] * pz + xf[14]
        if (wx < mnX) mnX = wx; if (wy < mnY) mnY = wy; if (wz < mnZ) mnZ = wz
        if (wx > mxX) mxX = wx; if (wy > mxY) mxY = wy; if (wz > mxZ) mxZ = wz
      }
      if (max(mxX - mnX, max(mxY - mnY, mxZ - mnZ)) < 0.45f) continue
      out.add(BlockerEntity(entity, opaqueSlots, xf, mnX, mnY, mnZ, mxX, mxY, mxZ))
    }
    return out
  }

  private fun resolveClearStandoff(
    asset: TexturedGltfAsset,
    blockers: List<BlockerEntity>,
    portal: WindowPortal,
    occupiedCeilingY: Float,
    floorY: Float,
  ): Pair<Float, Int> {
    val layout = asset.materialsLayout ?: return 1.65f to 3
    val inX = portal.inwardNormal[0]
    val inZ = portal.inwardNormal[2]
    val tx = portal.tangentRight[0]
    val tz = portal.tangentRight[2]
    val spotY = (portal.center[1] + portal.height * 0.18f).coerceIn(floorY + 1.85f, occupiedCeilingY - 0.18f)
    val offsets = floatArrayOf(-0.24f * portal.width, 0f, 0.24f * portal.width)
    val standoffs = floatArrayOf(1.65f, 1.15f, 0.65f, 0.22f, -0.18f)
    var bestStandoff = -0.18f
    var bestClear = -1
    for (s in standoffs) {
      val sx = portal.center[0] - inX * s
      val sz = portal.center[2] - inZ * s
      var clear = 0
      for (off in offsets) {
        val targetX = portal.center[0] + tx * off + inX * 1.85f
        val targetY = (spotY - 0.35f).coerceAtLeast(floorY + 0.6f)
        val targetZ = portal.center[2] + tz * off + inZ * 1.85f
        if (!isRayBlocked(layout, blockers, sx, spotY, sz, targetX, targetY, targetZ)) {
          clear++
        }
      }
      if (clear >= 2) return s to clear
      if (clear > bestClear) {
        bestClear = clear
        bestStandoff = s
      }
    }
    return bestStandoff to bestClear.coerceAtLeast(0)
  }

  private fun isRayBlocked(
    layout: com.example.viewer_flutter.renderer.materials.VisualizationGlbMaterials,
    blockers: List<BlockerEntity>,
    ox: Float, oy: Float, oz: Float,
    tx: Float, ty: Float, tz: Float,
  ): Boolean {
    val dx = tx - ox; val dy = ty - oy; val dz = tz - oz
    val segMinX = min(ox, tx); val segMaxX = max(ox, tx)
    val segMinY = min(oy, ty); val segMaxY = max(oy, ty)
    val segMinZ = min(oz, tz); val segMaxZ = max(oz, tz)
    for (b in blockers) {
      if (b.maxX < segMinX || b.minX > segMaxX ||
        b.maxY < segMinY || b.minY > segMaxY ||
        b.maxZ < segMinZ || b.minZ > segMaxZ
      ) continue
      val xf = b.xform
      for (prim in b.slots) {
        var hit = false
        layout.forEachShadowTriangle(prim, maxTriangles = 2400) { ax, ay, az, bx, by, bz, cx, cy, cz ->
          if (hit) return@forEachShadowTriangle
          val v0x = xf[0] * ax + xf[4] * ay + xf[8] * az + xf[12]
          val v0y = xf[1] * ax + xf[5] * ay + xf[9] * az + xf[13]
          val v0z = xf[2] * ax + xf[6] * ay + xf[10] * az + xf[14]
          val v1x = xf[0] * bx + xf[4] * by + xf[8] * bz + xf[12]
          val v1y = xf[1] * bx + xf[5] * by + xf[9] * bz + xf[13]
          val v1z = xf[2] * bx + xf[6] * by + xf[10] * bz + xf[14]
          val v2x = xf[0] * cx + xf[4] * cy + xf[8] * cz + xf[12]
          val v2y = xf[1] * cx + xf[5] * cy + xf[9] * cz + xf[13]
          val v2z = xf[2] * cx + xf[6] * cy + xf[10] * cz + xf[14]
          val e1x = v1x - v0x; val e1y = v1y - v0y; val e1z = v1z - v0z
          val e2x = v2x - v0x; val e2y = v2y - v0y; val e2z = v2z - v0z
          val hx = dy * e2z - dz * e2y
          val hy = dz * e2x - dx * e2z
          val hz = dx * e2y - dy * e2x
          val a = e1x * hx + e1y * hy + e1z * hz
          if (abs(a) < 1e-6f) return@forEachShadowTriangle
          val f = 1f / a
          val sx = ox - v0x; val sy = oy - v0y; val sz = oz - v0z
          val u = f * (sx * hx + sy * hy + sz * hz)
          if (u < 0f || u > 1f) return@forEachShadowTriangle
          val qx = sy * e1z - sz * e1y
          val qy = sz * e1x - sx * e1z
          val qz = sx * e1y - sy * e1x
          val v = f * (dx * qx + dy * qy + dz * qz)
          if (v < 0f || u + v > 1f) return@forEachShadowTriangle
          val t = f * (e2x * qx + e2y * qy + e2z * qz)
          if (t in 0.04f..0.96f) hit = true
        }
        if (hit) return true
      }
    }
    return false
  }

  private fun normalize3(x: Float, y: Float, z: Float): FloatArray {
    val len = sqrt(x * x + y * y + z * z).coerceAtLeast(1e-4f)
    return floatArrayOf(x / len, y / len, z / len)
  }
}
