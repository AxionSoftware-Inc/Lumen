package com.example.viewer_flutter.renderer.viewport

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.view.HapticFeedbackConstants
import android.view.MotionEvent
import android.view.SurfaceView
import android.view.ViewConfiguration
import com.example.viewer_flutter.renderer.geometry.TexturedGltfAsset
import com.google.android.filament.Camera
import com.google.android.filament.View
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.tan

/**
 * Handles multi-touch orbit/pan/pinch/walk gestures and Filament ray/buffer
 * picking for tap-to-teleport and interactive material selection.
 */
internal class VisualizationViewportTouchController(
  context: Context,
  private val view: View,
  private val camera: Camera,
  private val cameraRig: VisualizationCameraRig,
  private val isExterior: Boolean,
  private val isDisposed: () -> Boolean,
  private val isExporting: () -> Boolean,
  private val hasSwapChain: () -> Boolean,
  private val sampleProvider: () -> TexturedGltfAsset?,
  private val viewportSizeProvider: () -> Pair<Int, Int>,
  private val onTouchDown: () -> Unit,
  private val onPresentationCancelled: () -> Unit,
  private val onInteractionChange: (Boolean) -> Unit,
  private val onScheduleSettle: () -> Unit,
  private val onCancelSettle: () -> Unit,
  private val onApplyCameraNow: () -> Unit,
  private val onRequestPickRender: () -> Unit,
  private val onMaterialPicked: (Map<String, Any>?) -> Unit,
  private val onTeleportRequested: (x: Double, y: Double, z: Double, markerRadius: Double) -> Unit = { _, _, _, _ -> },
  private val onModelDragDelta: (dx: Float, dz: Float) -> Unit = { _, _ -> },
  private val onModelDragFinished: () -> Unit = {},
  private val onLibraryPlacePick: (x: Double, y: Double, z: Double) -> Unit = { _, _, _ -> },
  private val onLibrarySelectRenderable: (renderable: Int) -> Boolean = { false },
  private val onLibraryDragDelta: (dx: Float, dz: Float) -> Unit = { _, _ -> },
  private val onLibraryDragFinished: () -> Unit = {},
) {
  var panMode = false
  var moveMode = false
  var libraryPlaceMode = false
  var libraryMoveMode = false
  var libraryBrowseMode = false
  private var materialMode = false
  private var hapticView: android.view.View? = null
  private var draggingModel = false
  private var draggingLibraryAsset = false
  private val pickHandler = Handler(Looper.getMainLooper())
  private var pickGeneration = 0L
  private var tapX = 0f
  private var tapY = 0f
  private var touchMoved = false
  private val touchSlop = ViewConfiguration.get(context).scaledTouchSlop.toFloat()
  private var lastX = 0f
  private var lastY = 0f
  private var lastSpan = 0f
  private var lastPointerCount = 0
  private var lastMoveTimeNs = 0L
  private var lastTapUpMs = 0L
  private var lastTapUpX = 0f
  private var lastTapUpY = 0f
  private val minimumPinchSpan = 24f * context.resources.displayMetrics.density

  fun attachTo(surface: SurfaceView) {
    hapticView = surface
    surface.setOnTouchListener { _, event ->
      if (isExporting()) return@setOnTouchListener true
      // Allow retargeting a walk or in-room teleport mid-glide so rapid VR-style taps feel effortless.
      if (cameraRig.isFlying && cameraRig.walking == null && !cameraRig.isInRoomMode) return@setOnTouchListener true
      when (event.actionMasked) {
        MotionEvent.ACTION_DOWN -> {
          onTouchDown()
          cameraRig.orbit.stopInertia()
          cameraRig.stopLookInertia()
          lastMoveTimeNs = 0L
          draggingModel = false
          draggingLibraryAsset = false
          if (cameraRig.cancelPresentationIfActive()) {
            onPresentationCancelled()
          }
          onCancelSettle()
          tapX = event.x
          tapY = event.y
          touchMoved = false
          updateGesture(event, applyMovement = false)
          onInteractionChange(true)
        }
        MotionEvent.ACTION_POINTER_DOWN -> {
          cameraRig.orbit.stopInertia()
          cameraRig.stopLookInertia()
          lastMoveTimeNs = 0L
          if (draggingModel) {
            draggingModel = false
            onModelDragFinished()
          }
          if (draggingLibraryAsset) {
            draggingLibraryAsset = false
            onLibraryDragFinished()
          }
          touchMoved = true
          updateGesture(event, applyMovement = false)
        }
        MotionEvent.ACTION_POINTER_UP -> {
          cameraRig.orbit.stopInertia()
          cameraRig.stopLookInertia()
          lastMoveTimeNs = 0L
          updateGesture(event, applyMovement = false, skip = event.actionIndex)
        }
        MotionEvent.ACTION_MOVE -> {
          if (touchMoved) {
            updateGesture(event, applyMovement = true)
          } else if (hypot(event.x - tapX, event.y - tapY) > touchSlop) {
            touchMoved = true
            // Anchor gesture at the current point so crossing touchSlop never snaps.
            updateGesture(event, applyMovement = false)
          }
        }
        MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
          if (draggingModel) {
            draggingModel = false
            onModelDragFinished()
          }
          if (draggingLibraryAsset) {
            draggingLibraryAsset = false
            onLibraryDragFinished()
          }
          val wasOrbitDrag = event.actionMasked == MotionEvent.ACTION_UP &&
            touchMoved && !panMode && !moveMode && !libraryMoveMode && !cameraRig.isInRoomMode && cameraRig.walking == null && lastPointerCount == 1
          val wasInRoomLookDrag = event.actionMasked == MotionEvent.ACTION_UP &&
            touchMoved && !panMode && !moveMode && !libraryMoveMode && cameraRig.isInRoomMode && cameraRig.walking == null && lastPointerCount == 1
          val timeSinceMoveNs = System.nanoTime() - lastMoveTimeNs
          val hasFreshMove = lastMoveTimeNs != 0L && timeSinceMoveNs <= 90_000_000L
          if (!wasOrbitDrag || !hasFreshMove) {
            cameraRig.orbit.stopInertia()
          }
          if (!wasInRoomLookDrag || !hasFreshMove) {
            cameraRig.stopLookInertia()
          }
          lastMoveTimeNs = 0L
          lastPointerCount = 0
          onScheduleSettle()
          val tapDurationMs = event.eventTime - event.downTime
          val isCrispTap = event.actionMasked == MotionEvent.ACTION_UP && !touchMoved && tapDurationMs <= 380L
          if (isCrispTap) {
            if (materialMode) {
              pickMaterial(event.x.toInt(), event.y.toInt()) { selection ->
                if (!isDisposed() && materialMode) onMaterialPicked(selection)
              }
            } else if (libraryPlaceMode) {
              pickLibrarySurface(event.x.toInt(), event.y.toInt())
            } else if (libraryBrowseMode) {
              pickPlacedLibraryItem(event.x.toInt(), event.y.toInt())
            } else if (cameraRig.walking != null || (cameraRig.isInRoomMode && !moveMode)) {
              teleportToTap(event.x.toInt(), event.y.toInt())
            } else if (!moveMode) {
              val nowMs = android.os.SystemClock.uptimeMillis()
              val isDoubleTap = lastTapUpMs != 0L &&
                (nowMs - lastTapUpMs) <= 280L &&
                hypot(event.x - lastTapUpX, event.y - lastTapUpY) <= touchSlop * 2.5f
              if (isDoubleTap) {
                lastTapUpMs = 0L
                focusOrResetOnDoubleTap(event.x.toInt(), event.y.toInt())
              } else {
                lastTapUpMs = nowMs
                lastTapUpX = event.x
                lastTapUpY = event.y
              }
            }
          }
        }
      }
      true
    }
  }

  fun resetPointers() {
    lastPointerCount = 0
  }

  fun bumpPickGeneration() {
    pickGeneration++
  }

  fun setMaterialMode(enabled: Boolean) {
    materialMode = enabled
    view.isTransparentPickingEnabled = enabled
    pickGeneration++
  }

  fun canDropMaterialPick(): Boolean = materialMode

  fun pickMaterial(
    x: Int,
    y: Int,
    cancelled: () -> Unit = {},
    selected: (Map<String, Any>?) -> Unit,
  ) {
    val asset = sampleProvider()?.takeUnless { it.isLoading }
    val (viewportWidth, viewportHeight) = viewportSizeProvider()
    if (asset == null || !hasSwapChain() || x !in 0 until viewportWidth || y !in 0 until viewportHeight) {
      selected(null)
      return
    }
    onApplyCameraNow()
    val model = camera.getModelMatrix(FloatArray(16))
    val origin = floatArrayOf(model[12], model[13], model[14], 1f)
    val fov = tan(Math.toRadians(cameraRig.fovDegrees * 0.5)).toFloat()
    val horizontal = (2f * (x + 0.5f) - viewportWidth) / viewportHeight * fov
    val vertical = (viewportHeight - 2f * (y + 0.5f)) / viewportHeight * fov
    val ray = FloatArray(4)
    for (axis in 0..2) ray[axis] = model[axis] * horizontal + model[4 + axis] * vertical - model[8 + axis]
    val near = camera.near
    val generation = ++pickGeneration
    view.pick(x, viewportHeight - 1 - y, pickHandler) { hit ->
      if (isDisposed() || !materialMode || generation != pickGeneration || sampleProvider() !== asset) {
        cancelled()
        return@pick
      }
      val depth = if (hit.depth > 0f) near / hit.depth else Float.POSITIVE_INFINITY
      selected(asset.selectMaterial(hit.renderable, origin, ray, depth))
    }
    onRequestPickRender()
  }

  private fun pickLibrarySurface(x: Int, y: Int) {
    pickLibrarySurfaceAt(x, y, requirePlaceMode = true) { hx, hy, hz ->
      onLibraryPlacePick(hx, hy, hz)
    }
  }

  fun pickLibrarySurfaceAt(
    x: Int,
    y: Int,
    requirePlaceMode: Boolean = false,
    onHit: (hx: Double, hy: Double, hz: Double) -> Unit,
  ) {
    val asset = sampleProvider()?.takeUnless { it.isLoading }
    val (viewportWidth, viewportHeight) = viewportSizeProvider()
    if (asset == null || !hasSwapChain() || x !in 0 until viewportWidth || y !in 0 until viewportHeight) return
    onApplyCameraNow()
    val model = camera.getModelMatrix(FloatArray(16))
    val fov = tan(Math.toRadians(cameraRig.fovDegrees * 0.5)).toFloat()
    val horizontal = (2f * (x + 0.5f) - viewportWidth) / viewportHeight * fov
    val vertical = (viewportHeight - 2f * (y + 0.5f)) / viewportHeight * fov
    val ray = FloatArray(3)
    for (axis in 0..2) ray[axis] = model[axis] * horizontal + model[4 + axis] * vertical - model[8 + axis]
    val near = camera.near
    val generation = ++pickGeneration
    val floorY = cameraRig.sceneFloorY
    val maxReach = max(60.0, cameraRig.baseSceneDistance * 2.5)
    view.pick(x, viewportHeight - 1 - y, pickHandler) { hit ->
      if (isDisposed() || (requirePlaceMode && !libraryPlaceMode) || generation != pickGeneration || sampleProvider() !== asset) return@pick
      var hx: Double
      var hy: Double
      var hz: Double
      val validHit = hit.renderable != 0 && hit.depth > 0f
      if (validHit) {
        val depth = (near / hit.depth).toDouble()
        if (depth.isFinite() && depth in 0.2..maxReach) {
          hx = model[12] + ray[0] * depth
          hy = model[13] + ray[1] * depth
          hz = model[14] + ray[2] * depth
        } else {
          val gHit = groundRayHit(model, x.toFloat(), y.toFloat(), viewportWidth, viewportHeight, floorY, maxReach) ?: return@pick
          hx = gHit.first; hy = floorY; hz = gHit.second
        }
      } else {
        val gHit = groundRayHit(model, x.toFloat(), y.toFloat(), viewportWidth, viewportHeight, floorY, maxReach) ?: return@pick
        hx = gHit.first; hy = floorY; hz = gHit.second
      }
      hapticView?.performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY)
      onHit(hx, hy, hz)
    }
    onRequestPickRender()
  }

  private fun pickPlacedLibraryItem(x: Int, y: Int) {
    val asset = sampleProvider()?.takeUnless { it.isLoading }
    val (viewportWidth, viewportHeight) = viewportSizeProvider()
    if (asset == null || !hasSwapChain() || x !in 0 until viewportWidth || y !in 0 until viewportHeight) return
    onApplyCameraNow()
    val generation = ++pickGeneration
    view.pick(x, viewportHeight - 1 - y, pickHandler) { hit ->
      if (isDisposed() || !libraryBrowseMode || generation != pickGeneration || sampleProvider() !== asset) return@pick
      if (hit.renderable != 0 && onLibrarySelectRenderable(hit.renderable)) {
        hapticView?.performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY)
      }
    }
    onRequestPickRender()
  }

  private fun groundRayHit(
    model: FloatArray,
    screenX: Float,
    screenY: Float,
    viewportWidth: Int,
    viewportHeight: Int,
    planeY: Double,
    maxDist: Double,
  ): Pair<Double, Double>? {
    val fov = tan(Math.toRadians(cameraRig.fovDegrees * 0.5)).toFloat()
    val horizontal = (2f * (screenX + 0.5f) - viewportWidth) / viewportHeight * fov
    val vertical = (viewportHeight - 2f * (screenY + 0.5f)) / viewportHeight * fov
    val rx = model[0] * horizontal + model[4] * vertical - model[8]
    val ry = model[1] * horizontal + model[5] * vertical - model[9]
    val rz = model[2] * horizontal + model[6] * vertical - model[10]
    if (ry >= -0.02f) return null
    val t = (planeY - model[13].toDouble()) / ry.toDouble()
    if (!t.isFinite() || t < 0.2 || t > maxDist) return null
    return (model[12] + rx * t) to (model[14] + rz * t)
  }

  private fun teleportToTap(x: Int, y: Int) {
    val asset = sampleProvider()?.takeUnless { it.isLoading }
    val cur = cameraRig.walking ?: if (cameraRig.isInRoomMode) cameraRig.currentPose() else null
    val (viewportWidth, viewportHeight) = viewportSizeProvider()
    if (asset == null || cur == null || !hasSwapChain() ||
      x !in 0 until viewportWidth || y !in 0 until viewportHeight
    ) {
      return
    }
    onApplyCameraNow()
    val model = camera.getModelMatrix(FloatArray(16))
    val fov = tan(Math.toRadians(cameraRig.fovDegrees * 0.5)).toFloat()
    val horizontal = (2f * (x + 0.5f) - viewportWidth) / viewportHeight * fov
    val vertical = (viewportHeight - 2f * (y + 0.5f)) / viewportHeight * fov
    val ray = FloatArray(3)
    for (axis in 0..2) {
      ray[axis] = model[axis] * horizontal + model[4 + axis] * vertical - model[8 + axis]
    }
    val near = camera.near
    val generation = ++pickGeneration
    val floorY = cameraRig.sceneFloorY
    val baseDist = cameraRig.baseSceneDistance
    val maxReach = max(35.0, baseDist * 1.65)
    view.pick(x, viewportHeight - 1 - y, pickHandler) { hit ->
      if (isDisposed() || (cameraRig.walking == null && !cameraRig.isInRoomMode) || materialMode || generation != pickGeneration || sampleProvider() !== asset) {
        return@pick
      }
      var hx: Double
      var hy: Double
      var hz: Double
      val validMeshHit = hit.renderable != 0 && hit.depth > 0f
      if (validMeshHit) {
        val depth = (near / hit.depth).toDouble()
        if (!depth.isFinite() || depth < 0.35 || depth > maxReach) return@pick
        hx = model[12] + ray[0] * depth
        hy = model[13] + ray[1] * depth
        hz = model[14] + ray[2] * depth
        // Ignore taps high on walls/ceilings/roofs.
        if (hy > cur.y + 0.55) return@pick
        // If user tapped a vertical exterior wall near eye height, step back slightly toward camera
        // so they land cleanly in front of the facade instead of clipping inside the wall.
        if (isExterior && cameraRig.walkNavigator == null && hy > floorY + 0.40) {
          val dx = model[12] - hx
          val dz = model[14] - hz
          val dLen = hypot(dx, dz)
          if (dLen > 0.8) {
            val pull = min(1.35, dLen * 0.35)
            hx += (dx / dLen) * pull
            hz += (dz / dLen) * pull
          }
          hy = floorY
        }
      } else {
        // Fallback: intersect mathematical ground plane so tapping empty ground always works.
        val groundHit = groundRayHit(model, x.toFloat(), y.toFloat(), viewportWidth, viewportHeight, floorY, maxReach)
          ?: return@pick
        hx = groundHit.first
        hy = floorY
        hz = groundHit.second
      }

      val nav = if (cameraRig.walking != null) cameraRig.walkNavigator else null
      val bc = cameraRig.movedBuildingCenter()
      val (tx, tz) = if (nav != null) {
        nav.resolveMove(cur.x, cur.z, hx, hz)
      } else {
        val range = max(45.0, baseDist * 1.6)
        hx.coerceIn(bc[0] - range, bc[0] + range) to
          hz.coerceIn(bc[2] - range, bc[2] + range)
      }
      val ty = if (isExterior && nav == null) {
        max(floorY + WALK_EYE_HEIGHT, hy + WALK_EYE_HEIGHT)
      } else {
        cur.y
      }
      val markerY = if (isExterior && nav == null) {
        max(floorY, hy)
      } else {
        floorY
      }
      val stepDist = hypot(tx - cur.x, tz - cur.z)
      if (stepDist < 0.25) return@pick
      val markerRadius = if (isExterior) {
        (baseDist * 0.042).coerceIn(0.62, 1.55)
      } else {
        (baseDist * 0.16).coerceIn(0.42, 0.82)
      }
      hapticView?.performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY)
      onTeleportRequested(tx, markerY, tz, markerRadius)
      val glideNs = ((stepDist / max(3.6, baseDist * 0.14)) * 780_000_000.0)
        .coerceIn(480_000_000.0, 1_120_000_000.0)
      cameraRig.beginFlight(
        listOf(cur.copy(x = tx, y = ty, z = tz, walk = cameraRig.walking != null)),
        glideNs,
        isTeleport = true,
      )
    }
    onRequestPickRender()
  }

  private fun focusOrResetOnDoubleTap(x: Int, y: Int) {
    val asset = sampleProvider()?.takeUnless { it.isLoading }
    val (viewportWidth, viewportHeight) = viewportSizeProvider()
    if (asset == null || !hasSwapChain() || x !in 0 until viewportWidth || y !in 0 until viewportHeight) {
      return
    }
    onApplyCameraNow()
    val model = camera.getModelMatrix(FloatArray(16))
    val fov = tan(Math.toRadians(cameraRig.fovDegrees * 0.5)).toFloat()
    val horizontal = (2f * (x + 0.5f) - viewportWidth) / viewportHeight * fov
    val vertical = (viewportHeight - 2f * (y + 0.5f)) / viewportHeight * fov
    val ray = FloatArray(3)
    for (axis in 0..2) {
      ray[axis] = model[axis] * horizontal + model[4 + axis] * vertical - model[8 + axis]
    }
    val near = camera.near
    val generation = ++pickGeneration
    view.pick(x, viewportHeight - 1 - y, pickHandler) { hit ->
      if (isDisposed() || materialMode || cameraRig.walking != null ||
        generation != pickGeneration || sampleProvider() !== asset
      ) {
        return@pick
      }
      val maxReach = max(120.0, cameraRig.baseSceneDistance * 4.0)
      val depth = if (hit.renderable != 0 && hit.depth > 0f) (near / hit.depth).toDouble() else Double.NaN
      if (depth.isFinite() && depth in 0.2..maxReach) {
        val hx = model[12] + ray[0] * depth
        val hy = model[13] + ray[1] * depth
        val hz = model[14] + ray[2] * depth
        cameraRig.focusOnWorldPoint(hx, hy, hz)
      } else {
        cameraRig.flyToOverview()
      }
    }
    onRequestPickRender()
  }

  private fun updateGesture(event: MotionEvent, applyMovement: Boolean, skip: Int = -1) {
    val count = event.pointerCount - if (skip >= 0) 1 else 0
    if (count !in 1..2) {
      lastPointerCount = 0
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
    }
    if (applyMovement && count == lastPointerCount && (x != lastX || y != lastY || span != lastSpan)) {
      val (viewportWidth, viewportHeight) = viewportSizeProvider()
      if ((moveMode || libraryMoveMode) && count == 1 && !materialMode && !panMode) {
        onApplyCameraNow()
        val model = camera.getModelMatrix(FloatArray(16))
        val maxDist = max(250.0, cameraRig.baseSceneDistance * 8.0)
        val planeY = cameraRig.sceneFloorY
        val prevHit = groundRayHit(model, lastX, lastY, viewportWidth, viewportHeight, planeY, maxDist)
        val curHit = groundRayHit(model, x, y, viewportWidth, viewportHeight, planeY, maxDist)
        if (prevHit != null && curHit != null) {
          val dx = (curHit.first - prevHit.first).toFloat()
          val dz = (curHit.second - prevHit.second).toFloat()
          if (dx.isFinite() && dz.isFinite()) {
            if (libraryMoveMode) {
              draggingLibraryAsset = true
              onLibraryDragDelta(dx, dz)
            } else {
              draggingModel = true
              onModelDragDelta(dx, dz)
            }
          }
        }
      } else if (cameraRig.walking != null || (cameraRig.isInRoomMode && !(moveMode && count == 1 && !materialMode))) {
        val dx = x - lastX
        val dy = y - lastY
        if (count == 1 && panMode) {
          cameraRig.stopLookInertia()
          lastMoveTimeNs = 0L
          cameraRig.strafeInRoom(dx, dy, viewportHeight)
        } else if (count == 1) {
          val nowNs = System.nanoTime()
          cameraRig.lookInRoomBy(dx, dy)
          if (cameraRig.isInRoomMode && cameraRig.walking == null) {
            if (lastMoveTimeNs != 0L) {
              cameraRig.recordInRoomLookVelocity(dx, dy, (nowNs - lastMoveTimeNs) * 1e-9)
            }
            lastMoveTimeNs = nowNs
          }
        } else if (count == 2) {
          cameraRig.stopLookInertia()
          lastMoveTimeNs = 0L
          if (span > 0f && lastSpan > 0f) {
            val zoomSign = if (cameraRig.orbit.invertZoom) -1.0 else 1.0
            cameraRig.dollyInRoom((span - lastSpan) * 0.012 * zoomSign)
          }
          cameraRig.strafeInRoom(dx, dy, viewportHeight)
        }
      } else if (count == 2 || panMode) {
        cameraRig.orbit.stopInertia()
        lastMoveTimeNs = 0L
        val zoomRatio = if (count == 2 && span > 0f) lastSpan / span else 1f
        cameraRig.orbit.panAndZoom(
          lastX,
          lastY,
          x,
          y,
          viewportWidth,
          viewportHeight,
          zoomRatio,
          fovDegrees = cameraRig.fovDegrees,
        )
      } else {
        val nowNs = System.nanoTime()
        val dx = x - lastX
        val dy = y - lastY
        cameraRig.orbit.orbitBy(dx, dy)
        if (lastMoveTimeNs != 0L) {
          cameraRig.orbit.recordOrbitVelocity(dx, dy, (nowNs - lastMoveTimeNs) * 1e-9)
        }
        lastMoveTimeNs = nowNs
      }
      cameraRig.markDirty()
    }
    lastX = x
    lastY = y
    lastSpan = span
    lastPointerCount = count
  }
}
