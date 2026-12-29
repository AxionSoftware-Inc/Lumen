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
import kotlin.math.cos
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

    // Prefer a glazed, open-sky wall portal near the active floor band over far Pass-B envelope gaps.
    val roomMidY = floorY + roomHeight * 0.5f
    val primaryPortal = InteriorWindowPortalDetector.selectPrimaryWallPortal(portals, roomMidY, roomHeight)
      ?: portals.firstOrNull()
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
    standoffDist = 0f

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
    } else {
      val portalHeight = primaryPortal?.height ?: roomHeight
      val originX = primaryPortal?.center?.get(0) ?: (center[0] + winDirX * half[0] * 0.88f)
      val originZ = primaryPortal?.center?.get(2) ?: (center[2] + winDirZ * half[2] * 0.88f)
      val originY = primaryPortal?.center?.get(1) ?: (floorY + roomHeight * 0.56f)
      portalOrigin = floatArrayOf(originX, originY, originZ)
      portalHalfSpan = ((primaryPortal?.width ?: (maxHoriz * 0.9f)) * 0.42f).coerceIn(0.6f, 2.6f)
      val inwardX = primaryPortal?.inwardNormal?.get(0) ?: -winDirX
      val inwardZ = primaryPortal?.inwardNormal?.get(2) ?: -winDirZ
      // Stand the sky aperture emitter outside the glazed plane so light floods horizontally
      // across walls, tables, and floors with no doorway spotlight hotspot disc on the floor.
      val exteriorStandoff = 1.65f
      spotX = originX - inwardX * exteriorStandoff
      spotZ = originZ - inwardZ * exteriorStandoff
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
      val aimX = occupiedCenter[0] * 0.65f + center[0] * 0.35f
      val aimZ = occupiedCenter[2] * 0.65f + center[2] * 0.35f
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
    }
    baseSpotPos = floatArrayOf(spotX, spotY, spotZ)
    dominantLightDir = winAim
    primaryShadowDir = winAim

    val clampedHoriz = maxHoriz.coerceAtMost(9.0f)
    val falloffDist = max(clampedHoriz * 2.8f, 24.0f)
    val windowShadow = ShadowSystemModule.buildWindowPortalShadowOptions(clampedHoriz)
    val spotEntity = EntityManager.get().create()
    LightManager.Builder(LightManager.Type.FOCUSED_SPOT)
      .color(0.97f, 0.99f, 1.0f)
      .intensity(980000f * d2)
      .position(spotX, spotY, spotZ)
      .direction(winAim[0], winAim[1], winAim[2])
      .spotLightCone(0.55f, 0.92f)
      .falloff(falloffDist)
      .castShadows(true)
      .shadowOptions(windowShadow)
      .build(engine, spotEntity)
    scene.addEntity(spotEntity)
    attachedLights.add(spotEntity)
    lights.add(spotEntity)
    windowSpot = spotEntity
    windowShadowEnabled = true

    // Secondary wing emitter kept off by default during directional window casting so the single
    // 1024px DPCF caster produces clean, distance-softened furniture & stool umbras without washout.
    val wingShift = (portalHalfSpan * 0.24f).coerceIn(0.28f, 0.46f)
    fixedSecondPortal = false
    val s2x = spotX + sideX * wingShift
    val s2z = spotZ + sideZ * wingShift
    val spot2Entity = EntityManager.get().create()
    LightManager.Builder(LightManager.Type.FOCUSED_SPOT)
      .color(0.96f, 0.98f, 1.0f)
      .intensity(0f)
      .position(s2x, spotY, s2z)
      .direction(winAim[0], winAim[1], winAim[2])
      .spotLightCone(0.60f, 1.04f)
      .falloff(falloffDist)
      .castShadows(false)
      .build(engine, spot2Entity)
    lights.add(spot2Entity)
    windowSpot2 = spot2Entity
    secondaryWindowShadowEnabled = false

    Log.i(
      "LumenSample",
      "InteriorLightRig installed: spot=[$spotX, $spotY, $spotZ] " +
        "aim=[${winAim[0]}, ${winAim[1]}, ${winAim[2]}] falloff=$falloffDist d2=$d2 maxY=$portalMaxY skyVis=${primaryPortal?.skyVisibility ?: 1f}",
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
    if (secondaryWindowShadowEnabled != secondaryEnabled) {
      secondaryWindowShadowEnabled = secondaryEnabled
      if (windowSpot2 != 0) {
        val inst2 = engine.lightManager.getInstance(windowSpot2)
        if (inst2 != 0) engine.lightManager.setShadowCaster(inst2, secondaryEnabled)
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
      val mainIntensity = cmd.windowBaseIntensity * d2 * hemiBoost.coerceAtLeast(if (cmd.sunEntersPortal) 0.78f else 0.90f) * apertureFactor
      syncLightPresence(windowSpot, mainIntensity > 0.01f)
      val instance = lm.getInstance(windowSpot)
      lm.setPosition(instance, dynCenterX, dynY, dynCenterZ)
      lm.setDirection(instance, winAim[0], winAim[1], winAim[2])
      lm.setColor(instance, cmd.windowColorR, cmd.windowColorG, cmd.windowColorB)
      lm.setIntensity(instance, mainIntensity)
    }
    syncLightPresence(windowSpot2, false)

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

  private fun normalize3(x: Float, y: Float, z: Float): FloatArray {
    val len = sqrt(x * x + y * y + z * z).coerceAtLeast(1e-4f)
    return floatArrayOf(x / len, y / len, z / len)
  }
}
