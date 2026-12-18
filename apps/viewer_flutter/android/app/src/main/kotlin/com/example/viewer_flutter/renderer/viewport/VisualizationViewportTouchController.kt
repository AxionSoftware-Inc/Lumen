package com.example.viewer_flutter.renderer.viewport

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.view.MotionEvent
import android.view.SurfaceView
import android.view.ViewConfiguration
import com.example.viewer_flutter.renderer.geometry.TexturedGltfAsset
import com.google.android.filament.Camera
import com.google.android.filament.View
import kotlin.math.hypot
import kotlin.math.max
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
) {
  var panMode = false
  private var materialMode = false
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
    surface.setOnTouchListener { _, event ->
      if (cameraRig.isFlying || isExporting()) return@setOnTouchListener true
      when (event.actionMasked) {
        MotionEvent.ACTION_DOWN -> {
          onTouchDown()
          cameraRig.orbit.stopInertia()
          lastMoveTimeNs = 0L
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
          lastMoveTimeNs = 0L
          touchMoved = true
          updateGesture(event, applyMovement = false)
        }
        MotionEvent.ACTION_POINTER_UP -> {
          cameraRig.orbit.stopInertia()
          lastMoveTimeNs = 0L
          updateGesture(event, applyMovement = false, skip = event.actionIndex)
        }
        MotionEvent.ACTION_MOVE -> {
          if (!materialMode || touchMoved) {
            updateGesture(event, applyMovement = true)
          } else if (hypot(event.x - tapX, event.y - tapY) > touchSlop) {
            touchMoved = true
            updateGesture(event, applyMovement = false)
          }
        }
        MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
          val wasOrbitDrag = event.actionMasked == MotionEvent.ACTION_UP &&
            touchMoved && !panMode && cameraRig.walking == null && lastPointerCount == 1
          val timeSinceMoveNs = System.nanoTime() - lastMoveTimeNs
          if (!wasOrbitDrag || lastMoveTimeNs == 0L || timeSinceMoveNs > 90_000_000L) {
            cameraRig.orbit.stopInertia()
          }
          lastMoveTimeNs = 0L
          lastPointerCount = 0
          onScheduleSettle()
          if (event.actionMasked == MotionEvent.ACTION_UP && !touchMoved) {
            if (materialMode) {
              pickMaterial(event.x.toInt(), event.y.toInt()) { selection ->
                if (!isDisposed() && materialMode) onMaterialPicked(selection)
              }
            } else if (cameraRig.walking != null) {
              teleportToTap(event.x.toInt(), event.y.toInt())
            } else {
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

  private fun teleportToTap(x: Int, y: Int) {
    val asset = sampleProvider()?.takeUnless { it.isLoading }
    val walk = cameraRig.walking
    val (viewportWidth, viewportHeight) = viewportSizeProvider()
    if (asset == null || walk == null || !hasSwapChain() ||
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
    view.pick(x, viewportHeight - 1 - y, pickHandler) { hit ->
      if (isDisposed() || cameraRig.walking == null || materialMode || generation != pickGeneration || sampleProvider() !== asset) {
        return@pick
      }
      if (hit.renderable == 0 || hit.depth <= 0f) return@pick
      val depth = (near / hit.depth).toDouble()
      val baseDist = cameraRig.baseSceneDistance
      val maxReach = max(25.0, baseDist * 1.4)
      if (!depth.isFinite() || depth < 0.35 || depth > maxReach) return@pick
      val hx = model[12] + ray[0] * depth
      val hy = model[13] + ray[1] * depth
      val hz = model[14] + ray[2] * depth
      // Allow tapping floors, patios, and low steps (ignore high ceilings/sky).
      if (hy > walk.y + 0.35) return@pick
      val nav = cameraRig.interiorNavigator
      val center = cameraRig.center
      val (tx, tz) = if (nav != null) {
        nav.resolveMove(walk.x, walk.z, hx, hz)
      } else {
        val range = max(25.0, baseDist * 1.3)
        hx.coerceIn(center[0] - range, center[0] + range) to
          hz.coerceIn(center[2] - range, center[2] + range)
      }
      val ty = if (isExterior && nav == null) {
        max(walk.y - 1.2, hy + WALK_EYE_HEIGHT)
      } else {
        walk.y
      }
      val stepDist = hypot(tx - walk.x, tz - walk.z)
      val glideNs = ((stepDist / max(4.5, baseDist * 0.16)) * 650_000_000.0)
        .coerceIn(300_000_000.0, 920_000_000.0)
      cameraRig.beginFlight(listOf(walk.copy(x = tx, y = ty, z = tz, walk = true)), glideNs)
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
      if (cameraRig.walking != null) {
        val sens = VisualizationOrbitController.ORBIT_SENSITIVITY * cameraRig.orbit.sensitivityMultiplier
        val horizSign = if (cameraRig.orbit.invertHorizontal) 1.0 else -1.0
        if (count == 1) {
          cameraRig.updateWalkLook((x - lastX) * sens * horizSign, (y - lastY) * sens)
        } else if (count == 2 && span > 0f && lastSpan > 0f) {
          val zoomSign = if (cameraRig.orbit.invertZoom) -1.0 else 1.0
          cameraRig.moveWalkForward((span - lastSpan) * 0.012 * zoomSign)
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
