package com.example.viewer_flutter.renderer.viewport

import android.content.Context
import com.example.viewer_flutter.renderer.environment.VisualizationEnvironment
import com.example.viewer_flutter.renderer.environment.VisualizationWaterReflection
import com.example.viewer_flutter.renderer.geometry.TexturedGltfAsset
import com.google.android.filament.Box
import com.google.android.filament.Camera
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.tan

/**
 * Owns camera orbit/walk/flight/presentation state, bookmarks, interior walkway
 * bounds, and 2-point vertical architectural projection updates.
 */
internal class VisualizationCameraRig(
  private val context: Context,
  private val camera: Camera,
  private val isExterior: Boolean,
  private val onCameraInvalidated: () -> Unit,
  private val onNavigationStateChanged: (walk: Boolean, flying: Boolean) -> Unit,
  private val onFlightEndedRestoreSsr: () -> Unit,
  private val onCancelInteractionResolution: () -> Unit,
  private val onTeleportFinished: () -> Unit = {},
) {
  private data class Flight(
    val from: VisualizationCameraPose,
    val to: VisualizationCameraPose,
    var start: Long = 0L,
    val durationNs: Double = 1_850_000_000.0,
  )

  data class SavedExportState(
    val yaw: Double,
    val pitch: Double,
    val distance: Double,
    val panX: Double,
    val panY: Double,
    val panZ: Double,
    val walking: VisualizationCameraPose?,
  )

  private var flight: Flight? = null
  private var flightPose: VisualizationCameraPose? = null
  private val flightQueue = ArrayDeque<VisualizationCameraPose>()
  private var orbitBeforeWalk: VisualizationCameraPose? = null

  val orbit = VisualizationOrbitController()
  var center = floatArrayOf(0f, 0f, 0f)
  var sceneHalf = floatArrayOf(1f, 1f, 1f)
  var sceneFloorY: Double = 0.0
    private set
  var sceneCeilingY: Double = 3.0
    private set
  var modelOffsetX: Double = 0.0
    private set
  var modelOffsetY: Double = 0.0
    private set
  var modelOffsetZ: Double = 0.0
    private set
  var baseSceneDistance = 10.0
  var walking: VisualizationCameraPose? = null
    private set
  private var inRoomPose: VisualizationCameraPose? = null
  private var lookVelYaw = 0.0
  private var lookVelPitch = 0.0
  var bookmarks: VisualizationCameraBookmarks? = null
    private set
  var interiorNavigator: VisualizationInteriorNavigator? = null
    private set
  var walkNavigator: VisualizationInteriorNavigator? = null
    private set
  var entrance: VisualizationCameraPose? = null
    private set
  private var isTeleportFlight = false

  /** True for interior scenes where camera stays comfortably inside the room by default (no walk toggle needed). */
  val isInRoomMode: Boolean
    get() = !isExterior && !presentationMode

  val isLookCoasting: Boolean
    get() = abs(lookVelYaw) > 1e-3 || abs(lookVelPitch) > 1e-3

  var walkRight = 0.0
  var walkForward = 0.0
  private var lastNavigationFrame = 0L
  private var lastInertiaFrame = 0L

  var cameraDirty = true
  var fovDegrees = 45.0
    private set
  private var projectionAspect = 0.0
  private var projectionDistance = 0.0
  private var projectionFov = 0.0

  var presentationMode = false
    private set
  private var presentationLastNanos = 0L
  private var presentationElapsed = 0.0
  private var presentationStartYaw = 0.0
  private var lastPresentationLightAlt = Double.NaN

  val isFlying: Boolean
    get() = flight != null

  val isWalkMoving: Boolean
    get() = walking != null && (walkRight != 0.0 || walkForward != 0.0)

  val isAnimating: Boolean
    get() = presentationMode || isFlying || isWalkMoving || orbit.isCoasting || isLookCoasting

  fun configureForScene(
    asset: TexturedGltfAsset,
    bounds: Box,
    rawBounds: Box,
    windowAngle: Double?,
    groundY: Float?,
    bookmarkKey: String,
    roomFloorY: Float? = null,
    roomCeilingY: Float? = null,
  ) {
    center = bounds.center
    val half = bounds.halfExtent
    val rawHalf = rawBounds.halfExtent
    val rawMaxExtent = max(rawHalf[0], max(rawHalf[1], rawHalf[2])).toDouble().coerceAtLeast(1.0)
    val unifiedMaxDist = max(350.0, rawMaxExtent * 8.0)

    sceneHalf = half.copyOf()
    val floor = if (!isExterior) {
      (roomFloorY ?: groundY ?: (center[1] - half[1])).toDouble()
    } else {
      groundY?.toDouble() ?: (center[1] - half[1]).toDouble()
    }
    val ceiling = if (!isExterior) {
      max(floor + 2.2, (roomCeilingY ?: (center[1] + half[1])).toDouble())
    } else {
      (center[1] + half[1]).toDouble()
    }
    sceneFloorY = floor
    sceneCeilingY = ceiling

    val overview: VisualizationCameraPose
    val entry: VisualizationCameraPose
    if (!isExterior) {
      val resolvedWindowAngle = windowAngle ?: 0.65
      // Natural interior 3/4 view looking diagonally across the room toward the sunlit window.
      val initialYaw = resolvedWindowAngle + Math.PI - 0.48
      val eyeY = (floor + WALK_EYE_HEIGHT).coerceIn(floor + 0.95, max(floor + 0.95, ceiling - 0.30))
      val roomMinSpan = min(half[0], half[2]).toDouble().coerceAtLeast(1.2)
      val nav = asset.createInteriorNavigator(
        center[0].toDouble(), eyeY, center[2].toDouble(), bounds, isExterior = false,
      )
      interiorNavigator = nav
      walkNavigator = nav

      // Stand slightly behind room center away from the window so the whole room opens up comfortably.
      val backOffset = (roomMinSpan * 0.32).coerceIn(0.4, 1.8)
      val rawSpawnX = center[0].toDouble() + cos(initialYaw) * backOffset
      val rawSpawnZ = center[2].toDouble() + sin(initialYaw) * backOffset
      val (safeX, safeZ) = nav.resolveMove(center[0].toDouble(), center[2].toDouble(), rawSpawnX, rawSpawnZ)

      val startPose = VisualizationCameraPose(
        x = safeX,
        y = eyeY,
        z = safeZ,
        yaw = initialYaw,
        pitch = 0.04,
        focusDistance = (roomMinSpan * 0.85).coerceIn(1.2, 4.0),
        walk = false,
      )
      inRoomPose = startPose
      orbit.configure(
        roomCenter = center,
        initialYaw = initialYaw,
        initialPitch = 0.04,
        initialDistance = (roomMinSpan * 0.58).coerceIn(1.0, 2.6),
        minDist = 0.15,
        maxDist = unifiedMaxDist,
        floorY = floor.toFloat(),
        isExterior = false,
      )
      baseSceneDistance = max(2.2, roomMinSpan)
      overview = startPose
      entry = startPose.copy(walk = true)
    } else {
      val maxExtent = max(half[0], max(half[1], half[2])).toDouble().coerceAtLeast(1.0)
      orbit.configure(
        roomCenter = center,
        initialYaw = 0.72,
        initialPitch = 0.28,
        initialDistance = maxExtent * 2.2,
        minDist = (maxExtent * 0.02).coerceIn(0.15, 25.0),
        maxDist = unifiedMaxDist,
        floorY = groundY,
        isExterior = true,
      )
      baseSceneDistance = orbit.distance
      walkNavigator = asset.createInteriorNavigator(
        center[0].toDouble(), floor + WALK_EYE_HEIGHT, center[2].toDouble(), rawBounds, isExterior = true,
      )
      overview = orbitPose()
      entry = entranceCamera(center[0].toDouble(), floor, center[2].toDouble(), half[2], true)
    }
    entrance = entry
    val side = if (isExterior) {
      entry.copy(x = center[0] + half[0] + 3.0, z = entry.z + 2.0, yaw = 0.75)
    } else {
      val nav = interiorNavigator
      val oppYaw = overview.yaw + Math.PI
      val step = min(half[0], half[2]).toDouble().coerceAtLeast(1.2) * 0.45
      val ox = center[0].toDouble() + cos(oppYaw) * step
      val oz = center[2].toDouble() + sin(oppYaw) * step
      val (sx, sz) = nav?.resolveMove(overview.x, overview.z, ox, oz) ?: (ox to oz)
      overview.copy(x = sx, z = sz, yaw = oppYaw, pitch = 0.04)
    }
    bookmarks = VisualizationCameraBookmarks(
      context.getSharedPreferences("visualization_cameras", Context.MODE_PRIVATE),
      bookmarkKey,
      listOf(
        VisualizationCameraBookmark("overview", "Umumiy", overview),
        VisualizationCameraBookmark("entry", if (isExterior) "Kirish" else "Interyer", entry),
        VisualizationCameraBookmark("side", if (isExterior) "Hovli" else "Qarama-qarshi", side),
      ),
    )
  }

  fun orbitPose(): VisualizationCameraPose = orbit.pose()

  fun currentPose(): VisualizationCameraPose =
    flightPose ?: walking ?: if (isInRoomMode) (inRoomPose ?: orbitPose()) else orbitPose()

  fun stopLookInertia() {
    lookVelYaw = 0.0
    lookVelPitch = 0.0
  }

  /** Silky-smooth in-place look around for interior (and walk) without clipping through walls. */
  fun lookInRoomBy(deltaX: Float, deltaY: Float) {
    val base = walking ?: inRoomPose ?: return
    val sens = VisualizationOrbitController.ORBIT_SENSITIVITY * orbit.sensitivityMultiplier.coerceIn(0.35, 3.0) * 1.15
    val horizSign = if (orbit.invertHorizontal) 1.0 else -1.0
    val next = base.copy(
      yaw = base.yaw + deltaX * sens * horizSign,
      pitch = (base.pitch + deltaY * sens * 0.85).coerceIn(-1.22, 1.22),
    )
    if (walking != null) walking = next else inRoomPose = next
  }

  fun recordInRoomLookVelocity(deltaX: Float, deltaY: Float, dtSeconds: Double) {
    if (!dtSeconds.isFinite() || dtSeconds < 0.002 || dtSeconds > 0.12) return
    val sens = VisualizationOrbitController.ORBIT_SENSITIVITY * orbit.sensitivityMultiplier.coerceIn(0.35, 3.0) * 1.15
    val horizSign = if (orbit.invertHorizontal) 1.0 else -1.0
    val instY = (deltaX * sens * horizSign / dtSeconds).coerceIn(-3.0, 3.0)
    val instP = (deltaY * sens * 0.85 / dtSeconds).coerceIn(-2.2, 2.2)
    lookVelYaw = lookVelYaw * 0.55 + instY * 0.45
    lookVelPitch = lookVelPitch * 0.55 + instP * 0.45
  }

  /** Steps smoothly forward/backward along view direction while staying clamped inside the room. */
  fun dollyInRoom(stepMeters: Double) {
    val base = walking ?: inRoomPose ?: return
    val fwdX = -cos(base.yaw)
    val fwdZ = -sin(base.yaw)
    val rawX = base.x + fwdX * stepMeters
    val rawZ = base.z + fwdZ * stepMeters
    val nav = if (walking != null) walkNavigator else null
    val (sx, sz) = nav?.resolveMove(base.x, base.z, rawX, rawZ) ?: (rawX to rawZ)
    val next = base.copy(x = sx, z = sz)
    if (walking != null) walking = next else inRoomPose = next
  }

  /** Smooth screen-space strafe inside the room at eye height (2-finger drag or Pan mode). */
  fun strafeInRoom(dxPixels: Float, dyPixels: Float, viewportHeight: Int) {
    val base = walking ?: inRoomPose ?: return
    val scale = (baseSceneDistance * 1.1 / viewportHeight.coerceAtLeast(1)).coerceIn(0.002, 0.02)
    val rightStep = -dxPixels * scale
    val fwdStep = dyPixels * scale
    val moved = base.moved(rightStep, fwdStep, 1.0, speed = 1.0)
    val nav = if (walking != null) walkNavigator else null
    val (sx, sz) = nav?.resolveMove(base.x, base.z, moved.x, moved.z) ?: (moved.x to moved.z)
    val next = base.copy(x = sx, z = sz)
    if (walking != null) walking = next else inRoomPose = next
  }

  fun updateOrbitPreferences(
    orbitMode: String?,
    sensitivity: Double?,
    invertZoom: Boolean?,
    invertHorizontal: Boolean?,
    fov: Double?,
  ) {
    if (orbitMode != null) orbit.freeOrbit = orbitMode == "free"
    if (sensitivity != null && sensitivity.isFinite()) {
      orbit.sensitivityMultiplier = sensitivity.coerceIn(0.35, 3.0)
    }
    if (invertZoom != null) orbit.invertZoom = invertZoom
    if (invertHorizontal != null) orbit.invertHorizontal = invertHorizontal
    if (fov != null && fov.isFinite()) {
      fovDegrees = fov.coerceIn(30.0, 100.0)
    }
    markDirty()
  }

  fun setPose(pose: VisualizationCameraPose) {
    orbit.stopInertia()
    stopLookInertia()
    lastInertiaFrame = 0L
    if (pose.walk) {
      if (walking == null && orbitBeforeWalk == null) orbitBeforeWalk = currentPose()
      walking = pose
      if (!isExterior) inRoomPose = pose.copy(walk = false)
    } else if (!isExterior) {
      walking = null
      orbitBeforeWalk = null
      inRoomPose = pose.copy(walk = false)
    } else {
      walking = null
      orbitBeforeWalk = null
      orbit.setFromPose(pose)
    }
  }

  fun updateWalkLook(deltaYaw: Double, deltaPitch: Double) {
    val walk = walking ?: return
    walking = walk.copy(
      yaw = walk.yaw + deltaYaw,
      pitch = (walk.pitch + deltaPitch).coerceIn(-1.28, 1.28),
    )
  }

  fun moveWalkForward(step: Double) {
    val walk = walking ?: return
    val fwdX = -cos(walk.yaw)
    val fwdZ = -sin(walk.yaw)
    walking = walk.copy(
      x = walk.x + fwdX * step,
      z = walk.z + fwdZ * step,
    )
  }

  fun resetWalkInput() {
    walkRight = 0.0
    walkForward = 0.0
    lastNavigationFrame = 0L
  }

  fun updateModelOffset(ox: Double, oy: Double, oz: Double) {
    modelOffsetX = ox
    modelOffsetY = oy
    modelOffsetZ = oz
  }

  /** Effective world-space center of the building including user move offset. */
  fun movedBuildingCenter(): FloatArray = floatArrayOf(
    (center[0] + modelOffsetX).toFloat(),
    (center[1] + modelOffsetY).toFloat(),
    (center[2] + modelOffsetZ).toFloat(),
  )

  /**
   * Computes a safe exterior walk spawn pose on the ground OUTSIDE the building footprint,
   * aligned with the user's current orbit azimuth so pressing Walk naturally drops them
   * right in front of the side they were viewing (never underneath or inside the model).
   */
  private fun computeExteriorWalkSpawn(): VisualizationCameraPose {
    val bc = movedBuildingCenter()
    val dirX = kotlin.math.cos(orbit.yaw)
    val dirZ = kotlin.math.sin(orbit.yaw)
    // Ray-to-AABB clearance along horizontal orbit direction so even wide rectangular buildings
    // always place the user well outside the nearest facade.
    val hx = max(sceneHalf[0], 0.5f).toDouble()
    val hz = max(sceneHalf[2], 0.5f).toDouble()
    val tx = if (kotlin.math.abs(dirX) > 1e-4) hx / kotlin.math.abs(dirX) else Double.POSITIVE_INFINITY
    val tz = if (kotlin.math.abs(dirZ) > 1e-4) hz / kotlin.math.abs(dirZ) else Double.POSITIVE_INFINITY
    val faceDist = kotlin.math.min(tx, tz).takeIf { it.isFinite() } ?: max(hx, hz)
    val standOff = (max(hx, hz) * 0.35 + 3.4).coerceIn(3.6, 16.0)
    val spawnDist = faceDist + standOff
    val spawnX = bc[0] + dirX * spawnDist
    val spawnZ = bc[2] + dirZ * spawnDist
    val floorY = if (isExterior) sceneFloorY else (sceneFloorY + modelOffsetY)
    val spawnY = floorY + WALK_EYE_HEIGHT
    // Slight gentle upward pitch for taller buildings so the facade feels monumental.
    val lookTargetY = bc[1].toDouble().coerceAtLeast(spawnY)
    val vertDelta = lookTargetY - spawnY
    val pitch = (-kotlin.math.atan2(vertDelta * 0.28, spawnDist)).coerceIn(-0.22, 0.02)
    return VisualizationCameraPose(
      x = spawnX,
      y = spawnY,
      z = spawnZ,
      yaw = orbit.yaw,
      pitch = pitch,
      focusDistance = 4.0,
      walk = true,
    )
  }

  fun setWalk(enabled: Boolean): Boolean {
    stopFlight()
    orbit.stopInertia()
    stopLookInertia()
    lastInertiaFrame = 0L
    if (enabled && walking == null) {
      // Preserve the current camera location when entering walk mode. Older behavior
      // used the saved room entry or an exterior spawn, which made Walk feel like a teleport.
      val current = currentPose()
      val keep = if (isExterior) {
        current.copy(y = sceneFloorY + WALK_EYE_HEIGHT, walk = true)
      } else {
        current.copy(walk = true)
      }
      orbitBeforeWalk = current.copy(walk = false)
      walking = keep
    } else if (!enabled && walking != null) {
      val lastWalk = walking!!
      walking = null
      onTeleportFinished()
      if (!isExterior) {
        inRoomPose = lastWalk.copy(walk = false)
      } else {
        orbitBeforeWalk?.let(::setPose)
      }
      orbitBeforeWalk = null
    }
    resetWalkInput()
    onFlightEndedRestoreSsr()
    onNavigationStateChanged(walking != null, false)
    markDirty()
    return walking != null
  }

  fun setJoystick(right: Double, forward: Double): Boolean {
    val scale = max(1.0, kotlin.math.hypot(right, forward))
    walkRight = right / scale
    walkForward = forward / scale
    val moving = walkRight != 0.0 || walkForward != 0.0
    if (!moving) lastNavigationFrame = 0L
    return moving
  }

  fun beginFlight(
    route: List<VisualizationCameraPose>,
    durationNs: Double = 1_850_000_000.0,
    isTeleport: Boolean = false,
  ) {
    orbit.stopInertia()
    lastInertiaFrame = 0L
    isTeleportFlight = isTeleport
    val from = currentPose()
    flightQueue.clear()
    flightQueue.addAll(route.drop(1))
    flight = Flight(from, route.first(), durationNs = durationNs)
    flightPose = from
    resetWalkInput()
    onCancelInteractionResolution()
    onNavigationStateChanged(walking != null, true)
    markDirty()
  }

  fun stopFlight() {
    if (flight == null) return
    val pose = currentPose()
    val wasTeleport = isTeleportFlight
    isTeleportFlight = false
    flight = null
    flightPose = null
    flightQueue.clear()
    if (wasTeleport) {
      onTeleportFinished()
      if (isExterior || walking != null) {
        setPose(pose.copy(walk = true))
      } else {
        setPose(pose.copy(walk = false))
      }
    } else {
      setPose(pose.copy(walk = false))
    }
    onNavigationStateChanged(walking != null, false)
    markDirty()
  }

  fun focusOnWorldPoint(wx: Double, wy: Double, wz: Double, durationNs: Double = 620_000_000.0) {
    if (!isExterior) {
      // Smoothly glide partway toward the tapped furniture/wall while staying safely inside the room.
      val cur = currentPose()
      val dx = wx - cur.x
      val dz = wz - cur.z
      val dist = hypot(dx, dz)
      if (dist < 0.35) return
      val desiredX = cur.x + dx * 0.55
      val desiredZ = cur.z + dz * 0.55
      val (tx, tz) = interiorNavigator?.resolveMove(cur.x, cur.z, desiredX, desiredZ) ?: (desiredX to desiredZ)
      val nextYaw = kotlin.math.atan2(cur.z - wz, cur.x - wx)
      val nextPitch = kotlin.math.atan2(cur.y - wy, max(0.5, dist * 0.45)).coerceIn(-0.45, 0.45)
      beginFlight(listOf(cur.copy(x = tx, z = tz, yaw = nextYaw, pitch = nextPitch, walk = walking != null)), durationNs, isTeleport = true)
      return
    }
    val yaw = orbit.yaw
    val pitch = orbit.pitch
    val nextDist = (orbit.distance * 0.55).coerceIn(orbit.minDistance, orbit.maxDistance)
    val safeTargetY = orbit.clampTargetYForPose(wy, nextDist, pitch)
    val flat = nextDist * cos(pitch)
    val targetPose = VisualizationCameraPose(
      x = wx + flat * cos(yaw),
      y = safeTargetY + nextDist * sin(pitch),
      z = wz + flat * sin(yaw),
      yaw = yaw,
      pitch = pitch,
      focusDistance = nextDist,
      walk = false,
    )
    beginFlight(listOf(targetPose), durationNs)
  }

  fun flyToOverview(durationNs: Double = 750_000_000.0): Boolean {
    val overview = bookmarks?.all()?.firstOrNull { it.id == "overview" }?.pose ?: return false
    beginFlight(listOf(overview), durationNs)
    return true
  }

  fun setPresentation(enabled: Boolean) {
    orbit.stopInertia()
    stopLookInertia()
    lastInertiaFrame = 0L
    presentationMode = enabled
    presentationLastNanos = 0L
    presentationElapsed = 0.0
    presentationStartYaw = orbit.yaw
    if (enabled) {
      stopFlight()
      walking = null
      onTeleportFinished()
      onNavigationStateChanged(false, false)
    }
  }

  fun cancelPresentationIfActive(): Boolean {
    if (!presentationMode) return false
    presentationMode = false
    presentationLastNanos = 0L
    return true
  }

  fun advanceNavigation(time: Long) {
    val motion = flight
    if (motion != null) {
      if (motion.start == 0L) motion.start = time
      val t = (time - motion.start) / motion.durationNs
      flightPose = motion.from.interpolate(motion.to, t)
      if (t >= 1.0) {
        val next = flightQueue.removeFirstOrNull()
        flight = next?.let { Flight(motion.to, it, durationNs = motion.durationNs) }
        if (next == null) {
          val wasTeleport = isTeleportFlight
          isTeleportFlight = false
          setPose(motion.to)
          flightPose = null
          if (wasTeleport) onTeleportFinished()
          onFlightEndedRestoreSsr()
          onNavigationStateChanged(walking != null, false)
        }
      }
    } else if (walking != null) {
      lastInertiaFrame = 0L
      val walk = walking ?: return
      if (walkRight == 0.0 && walkForward == 0.0) return
      val delta = if (lastNavigationFrame == 0L) 0.0 else ((time - lastNavigationFrame) * 1e-9).coerceIn(0.0, 0.05)
      lastNavigationFrame = time
      val walkSpeed = if (isExterior) {
        (baseSceneDistance * 0.06).coerceIn(2.6, 4.2)
      } else {
        (baseSceneDistance * 0.16).coerceIn(2.4, 4.5)
      }
      val next = walk.moved(walkRight, walkForward, delta, walkSpeed)
      val nav = walkNavigator
      if (nav != null) {
        val resolved = nav.resolveWalkMove(walk.x, walk.y, walk.z, next.x, next.z)
        walking = next.copy(x = resolved.x, y = resolved.y, z = resolved.z)
      } else {
        val bc = movedBuildingCenter()
        val range = max(45.0, baseSceneDistance * 1.6)
        val minEyeY = if (isExterior) sceneFloorY + WALK_EYE_HEIGHT else next.y
        walking = next.copy(
          x = next.x.coerceIn(bc[0] - range, bc[0] + range),
          y = max(next.y, minEyeY),
          z = next.z.coerceIn(bc[2] - range, bc[2] + range),
        )
      }
    } else if (!presentationMode && isInRoomMode && isLookCoasting) {
      val dt = if (lastInertiaFrame == 0L) 0.016 else ((time - lastInertiaFrame) * 1e-9).coerceIn(0.001, 0.05)
      lastInertiaFrame = time
      val cur = inRoomPose ?: run {
        stopLookInertia()
        lastInertiaFrame = 0L
        return
      }
      inRoomPose = cur.copy(
        yaw = cur.yaw + lookVelYaw * dt,
        pitch = (cur.pitch + lookVelPitch * dt).coerceIn(-1.22, 1.22),
      )
      val decay = exp(-8.0 * dt)
      lookVelYaw *= decay
      lookVelPitch *= decay
      if (abs(lookVelYaw) <= 1e-3) lookVelYaw = 0.0
      if (abs(lookVelPitch) <= 1e-3) lookVelPitch = 0.0
    } else if (!presentationMode && isExterior && orbit.isCoasting) {
      val dt = if (lastInertiaFrame == 0L) 0.016 else ((time - lastInertiaFrame) * 1e-9).coerceIn(0.001, 0.05)
      lastInertiaFrame = time
      if (!orbit.stepInertia(dt)) {
        lastInertiaFrame = 0L
        return
      }
    } else {
      lastInertiaFrame = 0L
      return
    }
    cameraDirty = true
    onCameraInvalidated()
  }

  fun stepPresentation(
    frameTimeNanos: Long,
    onLightingCycle: (preset: String, azimuth: Double, altitude: Double) -> Unit,
  ) {
    if (!presentationMode || flight != null || walking != null) return
    val dt = if (presentationLastNanos == 0L) 0.016 else {
      ((frameTimeNanos - presentationLastNanos) * 1e-9).coerceIn(0.001, 0.05)
    }
    presentationLastNanos = frameTimeNanos
    presentationElapsed += dt
    orbit.yaw = presentationStartYaw + presentationElapsed * 0.22
    val wave = 0.5 + 0.5 * cos(presentationElapsed * 0.18)
    val alt = -3.0 + wave * 42.0
    val preset = when {
      alt < 2.0 -> "night"
      alt < 16.0 -> "sunset"
      else -> "daylight"
    }
    if (lastPresentationLightAlt.isNaN() || kotlin.math.abs(alt - lastPresentationLightAlt) >= 1.5) {
      lastPresentationLightAlt = alt
      onLightingCycle(preset, 215.0 + presentationElapsed * 4.0, alt)
    }
    cameraDirty = true
  }

  fun applyCamera(
    viewportWidth: Int,
    viewportHeight: Int,
    exteriorEnvironment: VisualizationEnvironment?,
    waterReflection: VisualizationWaterReflection?,
  ) {
    if (!cameraDirty) return
    cameraDirty = false
    val aspect = viewportWidth.toDouble() / viewportHeight.toDouble()
    val pose = currentPose()
    if (projectionAspect != aspect || projectionDistance != pose.focusDistance || projectionFov != fovDegrees) {
      val nearPlane = if (isExterior) {
        when {
          pose.walk || pose.focusDistance < 4.0 -> 0.10
          pose.focusDistance < 18.0 -> max(0.18, pose.focusDistance / 110.0)
          else -> max(0.25, pose.focusDistance / 80.0)
        }
      } else {
        (pose.focusDistance * 0.04).coerceIn(0.06, 0.18)
      }
      val farPlane = if (isExterior) {
        if (pose.walk) {
          max(2200.0, baseSceneDistance * 10.0).coerceAtMost(10000.0)
        } else {
          max(max(2800.0, pose.focusDistance * 12.0), kotlin.math.min(baseSceneDistance * 10.0, 14000.0))
        }
      } else {
        max(max(420.0, pose.focusDistance * 24.0), baseSceneDistance * 6.0)
      }
      camera.setProjection(fovDegrees, aspect, nearPlane, farPlane, Camera.Fov.VERTICAL)
      projectionAspect = aspect
      projectionDistance = pose.focusDistance
      projectionFov = fovDegrees
    }
    val effectivePitch: Double
    val yShift: Double
    if (!isExterior) {
      val absPitch = kotlin.math.abs(pose.pitch)
      val straighten = 1.0 - ((absPitch - 0.18) / 0.16).coerceIn(0.0, 1.0)
      effectivePitch = pose.pitch * (1.0 - straighten)
      val pitchShift = pose.pitch * straighten
      yShift = (tan(pitchShift) / tan(Math.toRadians(22.5))).coerceIn(-0.42, 0.42)
      camera.setShift(0.0, yShift)
    } else {
      effectivePitch = pose.pitch
      yShift = 0.0
      camera.setShift(0.0, 0.0)
    }
    val flat = pose.focusDistance * cos(effectivePitch)
    camera.lookAt(
      pose.x, pose.y, pose.z,
      pose.x - flat * cos(pose.yaw), pose.y - pose.focusDistance * sin(effectivePitch),
      pose.z - flat * sin(pose.yaw), 0.0, 1.0, 0.0,
    )
    exteriorEnvironment?.updateCamera(pose.copy(pitch = effectivePitch), aspect, yShift)
    waterReflection?.invalidate()
  }

  fun applyExportFrameCamera(
    frameIdx: Int,
    totalFrames: Int,
    encW: Int,
    encH: Int,
    savedYaw: Double,
    tour: List<VisualizationCameraPose>,
    exteriorEnvironment: VisualizationEnvironment?,
  ) {
    val progress = frameIdx.toDouble() / (totalFrames - 1).coerceAtLeast(1)
    val pose = if (tour.size >= 2) {
      val segCount = tour.size - 1
      val scaled = progress * segCount
      val segIdx = scaled.toInt().coerceIn(0, segCount - 1)
      val localT = scaled - segIdx
      tour[segIdx].interpolate(tour[segIdx + 1], localT)
    } else {
      val targetYaw = savedYaw + progress * Math.PI * 2.0
      orbit.yaw = targetYaw
      orbitPose()
    }
    val aspect = encW.toDouble() / encH.toDouble()
    val nearPlane = max(0.05, pose.focusDistance / 500.0)
    val farPlane = max(max(500.0, pose.focusDistance * 12.0), baseSceneDistance * 4.0)
    camera.setProjection(45.0, aspect, nearPlane, farPlane, Camera.Fov.VERTICAL)
    val flat = pose.focusDistance * cos(pose.pitch)
    camera.lookAt(
      pose.x, pose.y, pose.z,
      pose.x - flat * cos(pose.yaw), pose.y - pose.focusDistance * sin(pose.pitch),
      pose.z - flat * sin(pose.yaw), 0.0, 1.0, 0.0,
    )
    exteriorEnvironment?.updateCamera(pose, aspect)
  }

  fun saveState(): SavedExportState = SavedExportState(
    yaw = orbit.yaw,
    pitch = orbit.pitch,
    distance = orbit.distance,
    panX = orbit.panX,
    panY = orbit.panY,
    panZ = orbit.panZ,
    walking = walking,
  )

  fun restoreState(state: SavedExportState) {
    orbit.yaw = state.yaw
    orbit.pitch = state.pitch
    orbit.distance = state.distance
    orbit.panX = state.panX
    orbit.panY = state.panY
    orbit.panZ = state.panZ
    walking = state.walking
    projectionAspect = 0.0
    cameraDirty = true
  }

  fun markDirty() {
    cameraDirty = true
    onCameraInvalidated()
  }
}
