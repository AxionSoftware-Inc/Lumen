package com.example.viewer_flutter.renderer.viewport

import android.view.MotionEvent
import com.example.viewer_flutter.renderer.contracts.VisualizationCameraPose
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.sin
import kotlin.math.atan2

/**
 * Single unified viewport control module for ALL scenes (exterior & interior).
 *
 * Centralizes every touch gesture, mode flag, orbit/pan/zoom routing, first-person
 * walk look/move/inertia, and tap intent dispatch so no other class implements
 * duplicate or conflicting camera control logic.
 */
internal class ViewportControlModule(
  private val touchSlop: Float,
  private val minimumPinchSpan: Float,
  private val isExterior: Boolean,
  val orbit: VisualizationOrbitController = VisualizationOrbitController(),
) {
  enum class TapAction {
    NONE,
    MATERIAL_PICK,
    LIBRARY_PLACE,
    LIBRARY_BROWSE,
    LIGHT_PLACE,
    LIGHT_BROWSE,
    WALK_TELEPORT,
    DOUBLE_TAP_FOCUS,
  }

  interface Callbacks {
    val isExporting: Boolean
    val isFlying: Boolean
    val baseSceneDistance: Double
    val fovDegrees: Double
    val viewportSize: Pair<Int, Int>
    val walkingPose: VisualizationCameraPose?
    fun updateWalkingPose(pose: VisualizationCameraPose)
    fun resolveWalkMove(fromX: Double, fromZ: Double, toX: Double, toZ: Double): Pair<Double, Double>
    fun onTouchDown(x: Float, y: Float)
    fun cancelPresentationIfActive(): Boolean
    fun onPresentationCancelled()
    fun onInteractionChange(active: Boolean)
    fun onScheduleSettle()
    fun onCancelSettle()
    fun onCameraMoved()
    fun onModelDragScreen(prevX: Float, prevY: Float, curX: Float, curY: Float, libraryMode: Boolean): Boolean
    fun onLibraryRotateScreen(deltaDegrees: Float): Boolean
    fun onLibraryRotateScreen(prevX: Float, prevY: Float, curX: Float, curY: Float): Boolean
    fun onModelDragFinished(libraryMode: Boolean)
    fun onLandscapePathPoint(x: Float, y: Float)
    fun onLandscapePathFinished()
    fun onTapAction(action: TapAction, x: Int, y: Int)
  }

  var panMode = false
  var moveMode = false
  var libraryPlaceMode = false
  var libraryMoveMode = false
  /** True only while the pointer is manipulating the selected asset's ring handle. */
  var libraryRingRotateMode = false
  var libraryBrowseMode = false
  var lightPlaceMode = false
  var lightBrowseMode = false
  var materialMode = false
  var landscapePathMode = false

  private var draggingModel = false
  private var draggingLibraryAsset = false
  private var rotatingLibraryAsset = false
  private var tapX = 0f
  private var tapY = 0f
  private var touchMoved = false
  private var lastX = 0f
  private var lastY = 0f
  private var lastSpan = 0f
  private var lastPointerCount = 0
  private var lastMoveTimeNs = 0L
  private var lastTapUpMs = 0L
  private var lastTapUpX = 0f
  private var lastTapUpY = 0f
  private var lastPairAngle = Double.NaN
  private var drawingLandscapePath = false

  private var lookVelYaw = 0.0
  private var lookVelPitch = 0.0

  val isLookCoasting: Boolean
    get() = abs(lookVelYaw) > 1e-3 || abs(lookVelPitch) > 1e-3

  fun resetPointers() {
    lastPointerCount = 0
  }

  fun stopAllInertia() {
    orbit.stopInertia()
    stopLookInertia()
  }

  fun stopLookInertia() {
    lookVelYaw = 0.0
    lookVelPitch = 0.0
  }

  /**
   * Handles all touch gestures identically across exterior and interior scenes.
   * Orbit mode always routes 1-finger to [VisualizationOrbitController.orbitBy] and
   * 2-finger pinch/drag to [VisualizationOrbitController.panAndZoom]; Walk mode routes
   * 1-finger to look and 2-finger to walk strafe/step.
   */
  fun onTouchEvent(event: MotionEvent, cb: Callbacks): Boolean {
    if (cb.isExporting) return true
    if (cb.isFlying && cb.walkingPose == null) return true

    when (event.actionMasked) {
      MotionEvent.ACTION_DOWN -> {
        cb.onTouchDown(event.x, event.y)
        stopAllInertia()
        lastMoveTimeNs = 0L
        draggingModel = false
        draggingLibraryAsset = false
        rotatingLibraryAsset = false
        lastPairAngle = Double.NaN
        libraryRingRotateMode = false
        if (cb.cancelPresentationIfActive()) cb.onPresentationCancelled()
        cb.onCancelSettle()
        tapX = event.x
        tapY = event.y
        touchMoved = false
        drawingLandscapePath = landscapePathMode
        if (drawingLandscapePath) cb.onLandscapePathPoint(event.x, event.y)
        updateGesture(event, applyMovement = false, cb = cb)
        cb.onInteractionChange(true)
      }
      MotionEvent.ACTION_POINTER_DOWN -> {
        stopAllInertia()
        lastMoveTimeNs = 0L
        flushActiveDrag(cb)
        touchMoved = true
        updateGesture(event, applyMovement = false, cb = cb)
      }
      MotionEvent.ACTION_POINTER_UP -> {
        stopAllInertia()
        lastMoveTimeNs = 0L
        updateGesture(event, applyMovement = false, skip = event.actionIndex, cb = cb)
      }
      MotionEvent.ACTION_MOVE -> {
        if (drawingLandscapePath) {
          if (hypot(event.x - tapX, event.y - tapY) > touchSlop) touchMoved = true
          cb.onLandscapePathPoint(event.x, event.y)
        } else if (touchMoved) {
          updateGesture(event, applyMovement = true, cb = cb)
        } else if (hypot(event.x - tapX, event.y - tapY) > touchSlop) {
          touchMoved = true
          // Anchor at threshold crossing so initial movement never jumps.
          updateGesture(event, applyMovement = false, cb = cb)
        }
      }
      MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
        if (drawingLandscapePath) {
          cb.onLandscapePathFinished()
          drawingLandscapePath = false
          touchMoved = true
          lastPointerCount = 0
          cb.onInteractionChange(false)
          return true
        }
        flushActiveDrag(cb)
        val isWalk = cb.walkingPose != null
        val singleFingerDrag = event.actionMasked == MotionEvent.ACTION_UP &&
          touchMoved && !panMode && !moveMode && !libraryMoveMode && lastPointerCount == 1
        val freshMove = lastMoveTimeNs != 0L && (System.nanoTime() - lastMoveTimeNs) <= 90_000_000L
        if (!singleFingerDrag || !freshMove || isWalk) orbit.stopInertia()
        if (!singleFingerDrag || !freshMove || !isWalk) stopLookInertia()

        lastMoveTimeNs = 0L
        lastPointerCount = 0
        cb.onScheduleSettle()

        val tapDurationMs = event.eventTime - event.downTime
        val isCrispTap = event.actionMasked == MotionEvent.ACTION_UP && !touchMoved && tapDurationMs <= 380L
        if (isCrispTap) {
          dispatchTap(event.x, event.y, cb)
        }
      }
    }
    return true
  }

  /** Steps post-release orbit or walk-look inertia; returns true if camera moved. */
  fun stepInertia(
    dtSeconds: Double,
    presentationMode: Boolean,
    walkingPose: VisualizationCameraPose?,
    updateWalkingPose: (VisualizationCameraPose) -> Unit,
  ): Boolean {
    if (presentationMode) return false
    if (walkingPose != null) {
      if (!isLookCoasting) return false
      val dt = dtSeconds.coerceIn(0.001, 0.05)
      updateWalkingPose(
        walkingPose.copy(
          yaw = walkingPose.yaw + lookVelYaw * dt,
          pitch = (walkingPose.pitch + lookVelPitch * dt).coerceIn(-1.22, 1.22),
        ),
      )
      val decay = exp(-8.0 * dt)
      lookVelYaw *= decay
      lookVelPitch *= decay
      if (abs(lookVelYaw) <= 1e-3) lookVelYaw = 0.0
      if (abs(lookVelPitch) <= 1e-3) lookVelPitch = 0.0
      return true
    }
    return orbit.stepInertia(dtSeconds)
  }

  private fun flushActiveDrag(cb: Callbacks) {
    if (draggingModel) {
      draggingModel = false
      cb.onModelDragFinished(libraryMode = false)
    }
    if (draggingLibraryAsset) {
      draggingLibraryAsset = false
      cb.onModelDragFinished(libraryMode = true)
    }
    if (rotatingLibraryAsset) {
      rotatingLibraryAsset = false
      cb.onModelDragFinished(libraryMode = true)
    }
  }

  private fun dispatchTap(x: Float, y: Float, cb: Callbacks) {
    val ix = x.toInt()
    val iy = y.toInt()
    when {
      materialMode -> cb.onTapAction(TapAction.MATERIAL_PICK, ix, iy)
      libraryPlaceMode -> cb.onTapAction(TapAction.LIBRARY_PLACE, ix, iy)
      libraryBrowseMode -> cb.onTapAction(TapAction.LIBRARY_BROWSE, ix, iy)
      lightPlaceMode -> cb.onTapAction(TapAction.LIGHT_PLACE, ix, iy)
      lightBrowseMode -> cb.onTapAction(TapAction.LIGHT_BROWSE, ix, iy)
      cb.walkingPose != null -> cb.onTapAction(TapAction.WALK_TELEPORT, ix, iy)
      !moveMode -> {
        val nowMs = android.os.SystemClock.uptimeMillis()
        val isDoubleTap = lastTapUpMs != 0L &&
          (nowMs - lastTapUpMs) <= 280L &&
          hypot(x - lastTapUpX, y - lastTapUpY) <= touchSlop * 2.5f
        if (isDoubleTap) {
          lastTapUpMs = 0L
          cb.onTapAction(TapAction.DOUBLE_TAP_FOCUS, ix, iy)
        } else {
          lastTapUpMs = nowMs
          lastTapUpX = x
          lastTapUpY = y
        }
      }
    }
  }

  private fun updateGesture(
    event: MotionEvent,
    applyMovement: Boolean,
    skip: Int = -1,
    cb: Callbacks,
  ) {
    val count = event.pointerCount - if (skip >= 0) 1 else 0
    if (count !in 1..2) {
      lastPointerCount = 0
      lastPairAngle = Double.NaN
      return
    }
    val first = if (skip == 0) 1 else 0
    var x = event.getX(first)
    var y = event.getY(first)
    var span = 0f
    if (count == 2) {
      val second = if (skip == 0 || skip == 1) 2 else 1
      val otherX = event.getX(second)
      val otherY = event.getY(second)
      span = hypot(x - otherX, y - otherY).coerceAtLeast(minimumPinchSpan)
      x = (x + otherX) * 0.5f
      y = (y + otherY) * 0.5f
      val pairAngle = atan2((otherY - event.getY(first)).toDouble(), (otherX - event.getX(first)).toDouble())
      if (!applyMovement) lastPairAngle = pairAngle
    } else {
      lastPairAngle = Double.NaN
    }

    if (applyMovement && count == lastPointerCount && (x != lastX || y != lastY || span != lastSpan)) {
      val (viewportWidth, viewportHeight) = cb.viewportSize
      val walk = cb.walkingPose
      if (libraryMoveMode && count == 2 && !materialMode && !panMode) {
        val currentAngle = atan2(
          (event.getY(if (skip == 0) 2 else 1) - event.getY(if (skip == 0) 1 else 0)).toDouble(),
          (event.getX(if (skip == 0) 2 else 1) - event.getX(if (skip == 0) 1 else 0)).toDouble(),
        )
        if (lastPairAngle.isFinite()) {
          var delta = Math.toDegrees(currentAngle - lastPairAngle).toFloat()
          while (delta > 180f) delta -= 360f
          while (delta < -180f) delta += 360f
          if (delta.isFinite() && cb.onLibraryRotateScreen(delta.coerceIn(-12f, 12f))) {
            rotatingLibraryAsset = true
          }
        }
        lastPairAngle = currentAngle
      } else if (libraryMoveMode && libraryRingRotateMode && count == 1 && !materialMode && !panMode) {
        if (cb.onLibraryRotateScreen(lastX, lastY, x, y)) {
          rotatingLibraryAsset = true
        }
      } else if ((moveMode || libraryMoveMode) && count == 1 && !materialMode && !panMode) {
        val isLib = libraryMoveMode
        if (cb.onModelDragScreen(lastX, lastY, x, y, isLib)) {
          if (isLib) draggingLibraryAsset = true else draggingModel = true
        }
      } else if (walk != null) {
        handleWalkGesture(walk, count, x, y, span, viewportHeight, cb)
      } else if (count == 2 || panMode) {
        orbit.stopInertia()
        lastMoveTimeNs = 0L
        val zoomRatio = if (count == 2 && span > 0f && lastSpan > 0f) lastSpan / span else 1f
        orbit.panAndZoom(
          fromX = lastX,
          fromY = lastY,
          toX = x,
          toY = y,
          viewportWidth = viewportWidth,
          viewportHeight = viewportHeight,
          zoomRatio = zoomRatio,
          fovDegrees = cb.fovDegrees,
        )
      } else {
        val nowNs = System.nanoTime()
        val dx = x - lastX
        val dy = y - lastY
        orbit.orbitBy(dx, dy)
        if (lastMoveTimeNs != 0L) {
          orbit.recordOrbitVelocity(dx, dy, (nowNs - lastMoveTimeNs) * 1e-9)
        }
        lastMoveTimeNs = nowNs
      }
      cb.onCameraMoved()
    }

    lastX = x
    lastY = y
    lastSpan = span
    lastPointerCount = count
  }

  private fun handleWalkGesture(
    walk: VisualizationCameraPose,
    pointerCount: Int,
    x: Float,
    y: Float,
    span: Float,
    viewportHeight: Int,
    cb: Callbacks,
  ) {
    val dx = x - lastX
    val dy = y - lastY
    if (pointerCount == 2 || panMode) {
      stopLookInertia()
      lastMoveTimeNs = 0L
      val scale = (max(cb.baseSceneDistance, 2.4) * 1.35 / viewportHeight.coerceAtLeast(1)).coerceIn(0.0032, 0.025)
      val rightStep = -dx * scale
      var fwdStep = dy * scale
      if (pointerCount == 2 && span > 0f && lastSpan > 0f) {
        val zoomSign = if (orbit.invertZoom) -1.0 else 1.0
        fwdStep += (span - lastSpan) * 0.012 * zoomSign
      }
      val moved = walk.moved(rightStep, fwdStep, 1.0, speed = 1.0)
      val (sx, sz) = cb.resolveWalkMove(walk.x, walk.z, moved.x, moved.z)
      cb.updateWalkingPose(walk.copy(x = sx, z = sz))
      return
    }

    val nowNs = System.nanoTime()
    val sens = VisualizationOrbitController.ORBIT_SENSITIVITY * orbit.sensitivityMultiplier.coerceIn(0.35, 3.0) * 1.55
    val horizSign = if (orbit.invertHorizontal) 1.0 else -1.0
    cb.updateWalkingPose(
      walk.copy(
        yaw = walk.yaw + dx * sens * horizSign,
        pitch = (walk.pitch + dy * sens * 0.85).coerceIn(-1.22, 1.22),
      ),
    )
    if (lastMoveTimeNs != 0L) {
      val dt = (nowNs - lastMoveTimeNs) * 1e-9
      if (dt.isFinite() && dt in 0.002..0.12) {
        val instY = (dx * sens * horizSign / dt).coerceIn(-3.0, 3.0)
        val instP = (dy * sens * 0.85 / dt).coerceIn(-2.2, 2.2)
        lookVelYaw = lookVelYaw * 0.55 + instY * 0.45
        lookVelPitch = lookVelPitch * 0.55 + instP * 0.45
      }
    }
    lastMoveTimeNs = nowNs
  }
}
