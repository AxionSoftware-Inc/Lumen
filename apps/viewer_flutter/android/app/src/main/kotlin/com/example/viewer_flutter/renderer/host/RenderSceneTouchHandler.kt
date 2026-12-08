package com.example.viewer_flutter

import android.content.Context
import android.os.SystemClock
import android.view.MotionEvent
import android.view.ScaleGestureDetector
import com.google.android.filament.View
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.sin

/**
 * Handles touch, multi-touch gestures (pinch-zoom, 2-finger pan),
 * single-finger orbit/pan, section box handle manipulation,
 * orbit inertia physics, and ray/screen-space element picking
 * for the Filament 3D/2D viewport.
 */
internal class RenderSceneTouchHandler(
  private val host: Host,
) {
  interface Host {
    val context: Context
    val projectionMode: String
    var nativeOrbitCameraActive: Boolean
    val selectionOverlay: NativeSelectionOverlay
    val displayDensity: Float
    val movePreviewElementId: Long?
    val filamentView: View?
    val nativeBimCache: NativeBimCacheBridge.NativeBimCache?
    val overriddenRenderableIds: Set<Long>
    val visibleKinds: Set<String>
    val activeDiscipline: String
    val orbitProjectionStyle: String
    val selectedElementIds: Set<Long>
    val surfaceWidth: Int
    val surfaceHeight: Int
    fun toFilamentPoint(point: ScenePoint): ScenePoint

    var orbitCenter: ScenePoint
    var orbitYawRadians: Double
    var orbitPitchRadians: Double
    var orbitDistance: Double
    var topDownZoom: Double

    fun isPlanarProjection(): Boolean
    fun minimumPlanarOrbitDistance(): Double
    fun minimumOrbitDistance(): Double
    fun panOrbitCamera(focusDx: Float, focusDy: Float)
    fun panPlanarCamera(dx: Float, dy: Float)
    fun configureCameraProjection()
    fun updateOrbitCamera()
    fun syncVisualOverlay()
    fun requestRender(durationMs: Long = 0L)
    fun invalidate()
    fun updateStatus(customMessage: String? = null)
    fun moveSectionHandle(handle: String, delta: Double)
    fun onObjectTapped(elementId: Long?)
    fun requestDisallowInterceptTouchEvent(disallow: Boolean)
    fun markRenderDirty()
    fun markCameraDirty()
    fun pauseShadowsDuringInteraction()
    fun scheduleShadowResume()
    fun emitLiveCameraStateIfNeeded(force: Boolean = false)
  }

  var touching = false
    private set
  var touchMoved = false
    private set
  var multiTouching = false
    private set
  var multiTouchPinchActive = false
    private set
  var multiTouchFocusX = 0f
    private set
  var multiTouchFocusY = 0f
    private set
  var multiTouchFocusValid = false
    private set
  var lastTouchX = 0f
    private set
  var lastTouchY = 0f
    private set
  var touchDownX = 0f
    private set
  var touchDownY = 0f
    private set
  var lastOrbitMotionTimeMs = 0L
    private set
  var activeSectionHandle: String? = null
    private set
  var orbitYawVelocity = 0.0
    private set
  var orbitPitchVelocity = 0.0
    private set
  var orbitInertiaActive = false
    private set
  var lastInertiaFrameNanos = 0L
    private set
  private var orbitPivotAnchoredForGesture = false

  val isInteracting: Boolean
    get() = touching || multiTouching || orbitInertiaActive


  private val scaleGestureDetector = ScaleGestureDetector(
    host.context,
    object : ScaleGestureDetector.SimpleOnScaleGestureListener() {
      override fun onScaleBegin(detector: ScaleGestureDetector): Boolean {
        cancelOrbitInertia()
        orbitYawVelocity = 0.0
        orbitPitchVelocity = 0.0
        reanchorOrbitPivotIfNeeded(detector.focusX, detector.focusY)
        return true
      }

      override fun onScale(detector: ScaleGestureDetector): Boolean {
        if (host.isPlanarProjection()) {
          if (host.projectionMode == "topDown") {
            host.topDownZoom = (host.topDownZoom / detector.scaleFactor.toDouble()).coerceIn(0.5, 200.0)
          } else {
            host.orbitDistance = (host.orbitDistance / detector.scaleFactor.toDouble())
              .coerceIn(host.minimumPlanarOrbitDistance(), 1200.0)
          }
        } else {
          val scale = detector.scaleFactor.toDouble()
          val nextDistance = host.orbitDistance / scale
          if (scale > 1.0 && host.selectedElementIds.isEmpty() && (nextDistance < 1.5 || host.orbitDistance < 1.5)) {
            // Push orbitCenter forward along camera gaze vector so zoom never stalls or slows to a crawl
            val cosPitch = kotlin.math.cos(host.orbitPitchRadians)
            val forwardX = -cosPitch * kotlin.math.cos(host.orbitYawRadians)
            val forwardZ = -cosPitch * kotlin.math.sin(host.orbitYawRadians)
            val forwardY = -kotlin.math.sin(host.orbitPitchRadians)
            val step = (scale - 1.0) * maxOf(host.orbitDistance, 0.8)
            host.orbitCenter = ScenePoint(
              host.orbitCenter.x + forwardX * step,
              host.orbitCenter.y + forwardY * step,
              host.orbitCenter.z + forwardZ * step
            )
            host.orbitDistance = maxOf(nextDistance, host.minimumOrbitDistance())
          } else {
            host.orbitDistance = nextDistance.coerceIn(host.minimumOrbitDistance(), 1200.0)
          }
        }
        host.markCameraDirty()
        if (host.isPlanarProjection()) {
          host.emitLiveCameraStateIfNeeded()
        }
        host.requestRender(250L)
        return true
      }
    },
  )

  fun handleTouchEvent(event: MotionEvent): Boolean {
    scaleGestureDetector.onTouchEvent(event)
    when (event.actionMasked) {
      MotionEvent.ACTION_DOWN -> {
        cancelOrbitInertia()
        host.requestDisallowInterceptTouchEvent(true)
        if (host.projectionMode == "isometric") {
          host.nativeOrbitCameraActive = true
        }
        multiTouching = false
        multiTouchPinchActive = false
        multiTouchFocusValid = false
        lastOrbitMotionTimeMs = SystemClock.uptimeMillis()
        lastTouchX = event.x
        lastTouchY = event.y
        touchDownX = event.x
        touchDownY = event.y
        touchMoved = false
        orbitPivotAnchoredForGesture = false
        touching = true
        host.pauseShadowsDuringInteraction()
        host.requestRender(250L)
        activeSectionHandle = host.selectionOverlay.hitSectionHandle(event.x, event.y)
        return true
      }
      MotionEvent.ACTION_POINTER_DOWN -> {
        // Keep a native focus baseline for two-finger pan. ScaleGestureDetector
        // is still responsible for pinch distance, but on some tablet builds
        // it does not emit onScale for a pure focus translation.
        cancelOrbitInertia()
        activeSectionHandle = null
        multiTouching = true
        multiTouchPinchActive = true
        multiTouchFocusX = RenderSceneCameraMath.pointerFocusX(event)
        multiTouchFocusY = RenderSceneCameraMath.pointerFocusY(event)
        multiTouchFocusValid = true
        lastOrbitMotionTimeMs = 0L
        touchMoved = true
        return true
      }
      MotionEvent.ACTION_MOVE -> {
        if (event.pointerCount > 1 || multiTouching || multiTouchPinchActive || scaleGestureDetector.isInProgress) {
          if (event.pointerCount > 1) {
            val focusX = RenderSceneCameraMath.pointerFocusX(event)
            val focusY = RenderSceneCameraMath.pointerFocusY(event)
            if (!multiTouchFocusValid) {
              multiTouchFocusX = focusX
              multiTouchFocusY = focusY
              multiTouchFocusValid = true
            } else {
              val focusDx = focusX - multiTouchFocusX
              val focusDy = focusY - multiTouchFocusY
              if (focusDx != 0f || focusDy != 0f) {
                if (host.projectionMode == "isometric") {
                  host.panOrbitCamera(focusDx, focusDy)
                  host.markCameraDirty()
                  host.requestRender(250L)
                } else if (host.isPlanarProjection()) {
                  // Enable two-finger translation (pan) on hardware level for 2D planar
                  // views (topDown, elevations, sections) at native 60/120fps display rate.
                  host.panPlanarCamera(focusDx, focusDy)
                  host.markCameraDirty()
                  host.emitLiveCameraStateIfNeeded()
                  host.requestRender(250L)
                }
              }
              multiTouchFocusX = focusX
              multiTouchFocusY = focusY
            }
          }
          touchMoved = true
          return true
        }
        if (touching) {
          val dx = event.x - lastTouchX
          val dy = event.y - lastTouchY
          if (dx == 0f && dy == 0f) return true
          val nowMs = SystemClock.uptimeMillis()
          if (host.projectionMode == "isometric" && activeSectionHandle == null && lastOrbitMotionTimeMs > 0L) {
            val deltaSeconds = ((nowMs - lastOrbitMotionTimeMs).coerceIn(1L, 50L)).toDouble() / 1000.0
            val instantYawVelocity = dx.toDouble() * 0.01 / deltaSeconds
            val instantPitchVelocity = dy.toDouble() * 0.01 / deltaSeconds
            orbitYawVelocity = orbitYawVelocity * 0.65 + instantYawVelocity * 0.35
            orbitPitchVelocity = orbitPitchVelocity * 0.65 + instantPitchVelocity * 0.35
          }
          lastOrbitMotionTimeMs = nowMs
          if (hypot(event.x - touchDownX, event.y - touchDownY) > host.displayDensity * 8f) {
            touchMoved = true
          }
          lastTouchX = event.x
          lastTouchY = event.y
          val sectionHandle = activeSectionHandle
          if (sectionHandle != null) {
            host.moveSectionHandle(sectionHandle, host.selectionOverlay.sectionAxisDelta(sectionHandle, dx, dy))
          } else if (host.isPlanarProjection()) {
            if (host.movePreviewElementId == null) {
              host.panPlanarCamera(dx, dy)
            }
          } else {
            if (!orbitPivotAnchoredForGesture) {
              orbitPivotAnchoredForGesture = true
              reanchorOrbitPivotIfNeeded(touchDownX, touchDownY)
            }
            host.orbitYawRadians += dx * 0.01
            host.orbitPitchRadians = (host.orbitPitchRadians + dy * 0.01).coerceIn(Math.toRadians(-88.0), Math.toRadians(88.0))
          }
          host.markCameraDirty()
          if (host.isPlanarProjection()) {
            host.emitLiveCameraStateIfNeeded()
          }
          host.requestRender(250L)
        }
        return true
      }
      MotionEvent.ACTION_POINTER_UP -> {
        touchMoved = true
        orbitYawVelocity = 0.0
        orbitPitchVelocity = 0.0
        lastOrbitMotionTimeMs = 0L
        cancelOrbitInertia()
        val releasedIndex = event.actionIndex
        val remainingCount = event.pointerCount - 1
        if (remainingCount > 1) {
          multiTouchFocusX = RenderSceneCameraMath.pointerFocusX(event, releasedIndex)
          multiTouchFocusY = RenderSceneCameraMath.pointerFocusY(event, releasedIndex)
          multiTouchFocusValid = true
          multiTouching = true
          multiTouchPinchActive = true
        } else {
          multiTouchFocusValid = false
          multiTouching = false
          // Keep pinch suppression active in 3D orbit so releasing the remaining
          // finger does not register as single-finger orbit or trigger inertia.
          // In planar views (Section / Elevation / Plan), allow immediate 1-finger pan.
          multiTouchPinchActive = !host.isPlanarProjection()
        }
        val remainingIndex = (0 until event.pointerCount)
          .firstOrNull { index -> index != releasedIndex }
        if (remainingIndex != null) {
          lastTouchX = event.getX(remainingIndex)
          lastTouchY = event.getY(remainingIndex)
        }
        return true
      }
      MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
        // Flutter's viewport wrapper forwards a stationary 3D tap through
        // pickNormalized. Keeping selection on that one path prevents the
        // native TextureView and Flutter overlay from racing with different
        // results for the same pointer-up event.
        if (event.actionMasked == MotionEvent.ACTION_UP && touchMoved && activeSectionHandle == null && !multiTouchPinchActive) {
          startOrbitInertia()
        } else {
          cancelOrbitInertia()
        }
        host.requestDisallowInterceptTouchEvent(false)
        activeSectionHandle = null
        multiTouching = false
        multiTouchPinchActive = false
        multiTouchFocusValid = false
        lastOrbitMotionTimeMs = 0L
        touching = false
        if (!orbitInertiaActive) {
          host.scheduleShadowResume()
        }
        host.syncVisualOverlay()
        host.emitLiveCameraStateIfNeeded(force = true)
        host.requestRender()
        return true
      }
      else -> return true
    }
  }

  fun handleSectionOverlayTouch(event: MotionEvent): Boolean {
    when (event.actionMasked) {
      MotionEvent.ACTION_DOWN -> {
        val handle = host.selectionOverlay.hitSectionHandle(event.x, event.y) ?: return false
        activeSectionHandle = handle
        lastTouchX = event.x
        lastTouchY = event.y
        host.requestDisallowInterceptTouchEvent(true)
        touching = true
        host.pauseShadowsDuringInteraction()
        host.requestRender(250L)
        return true
      }
      MotionEvent.ACTION_MOVE -> {
        val handle = activeSectionHandle ?: return false
        val dx = event.x - lastTouchX
        val dy = event.y - lastTouchY
        lastTouchX = event.x
        lastTouchY = event.y
        host.moveSectionHandle(handle, host.selectionOverlay.sectionAxisDelta(handle, dx, dy))
        return true
      }
      MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
        if (activeSectionHandle == null) return false
        activeSectionHandle = null
        touching = false
        host.scheduleShadowResume()
        host.requestDisallowInterceptTouchEvent(false)
        host.requestRender()
        return true
      }
      else -> return activeSectionHandle != null
    }
  }

  fun updateOrbitInertia(frameTimeNanos: Long) {
    if (!orbitInertiaActive || host.projectionMode != "isometric") return
    if (lastInertiaFrameNanos == 0L) {
      lastInertiaFrameNanos = frameTimeNanos
      return
    }
    val deltaSeconds = ((frameTimeNanos - lastInertiaFrameNanos).toDouble() / 1_000_000_000.0)
      .coerceIn(0.0, 0.05)
    lastInertiaFrameNanos = frameTimeNanos
    if (deltaSeconds <= 0.0) return

    host.orbitYawRadians += orbitYawVelocity * deltaSeconds
    host.orbitPitchRadians = (host.orbitPitchRadians + orbitPitchVelocity * deltaSeconds)
      .coerceIn(Math.toRadians(-88.0), Math.toRadians(88.0))
    val friction = Math.exp(-6.5 * deltaSeconds)
    orbitYawVelocity *= friction
    orbitPitchVelocity *= friction
    if (max(kotlin.math.abs(orbitYawVelocity), kotlin.math.abs(orbitPitchVelocity)) < 0.015) {
      cancelOrbitInertia()
      return
    }
    host.configureCameraProjection()
    host.updateOrbitCamera()
    host.markRenderDirty()
  }

  fun cancelOrbitInertia() {
    if (orbitInertiaActive) {
      host.emitLiveCameraStateIfNeeded(force = true)
    }
    orbitInertiaActive = false
    lastInertiaFrameNanos = 0L
    orbitYawVelocity = 0.0
    orbitPitchVelocity = 0.0
    if (!touching) {
      host.scheduleShadowResume()
    }
  }

  fun startOrbitInertia() {
    if (host.projectionMode != "isometric") return
    val speed = max(kotlin.math.abs(orbitYawVelocity), kotlin.math.abs(orbitPitchVelocity))
    if (speed < 0.10) {
      cancelOrbitInertia()
      return
    }
    orbitYawVelocity = orbitYawVelocity.coerceIn(-3.2, 3.2)
    orbitPitchVelocity = orbitPitchVelocity.coerceIn(-2.4, 2.4)
    orbitInertiaActive = true
    lastInertiaFrameNanos = 0L
    host.requestRender()
  }

  private fun reanchorOrbitPivotIfNeeded(screenX: Float, screenY: Float) {
    if (host.projectionMode != "isometric") return
    val selected = host.selectedElementIds
    val pivotBounds = if (selected.isNotEmpty()) {
      host.selectionOverlay.boundsForSelection(selected)
    } else {
      val cx = host.surfaceWidth * 0.5f
      val cy = host.surfaceHeight * 0.5f
      val step = 36f * host.displayDensity
      val hitId = findElementIdAt(screenX, screenY)
        ?: if (host.surfaceWidth > 0 && host.surfaceHeight > 0) {
          findElementIdAt(cx, cy)
            ?: findElementIdAt(cx - step, cy)
            ?: findElementIdAt(cx + step, cy)
            ?: findElementIdAt(cx, cy - step)
            ?: findElementIdAt(cx, cy + step)
        } else null
      hitId?.let { host.selectionOverlay.boundsForSelection(setOf(it)) }
    } ?: return

    val targetCenter = host.toFilamentPoint(
      ScenePoint(
        (pivotBounds.min.x + pivotBounds.max.x) * 0.5,
        (pivotBounds.min.y + pivotBounds.max.y) * 0.5,
        (pivotBounds.min.z + pivotBounds.max.z) * 0.5,
      ),
    )

    if (host.orbitProjectionStyle == "orthographic") {
      // In orthographic projection, orbitDistance is the zoom scale while the
      // camera eye sits far back (>= 450m). Re-anchoring orbitCenter keeps
      // zoom and viewing angles intact and locks rotation around targetCenter.
      host.orbitCenter = targetCenter
      return
    }

    val cosPitch = cos(host.orbitPitchRadians)
    val fwdX = -cosPitch * cos(host.orbitYawRadians)
    val fwdZ = -cosPitch * sin(host.orbitYawRadians)
    val fwdY = -sin(host.orbitPitchRadians)
    val eyeX = host.orbitCenter.x - fwdX * host.orbitDistance
    val eyeY = host.orbitCenter.y - fwdY * host.orbitDistance
    val eyeZ = host.orbitCenter.z - fwdZ * host.orbitDistance

    val toTargetX = targetCenter.x - eyeX
    val toTargetY = targetCenter.y - eyeY
    val toTargetZ = targetCenter.z - eyeZ
    val forwardDot = toTargetX * fwdX + toTargetY * fwdY + toTargetZ * fwdZ
    if (forwardDot <= 0.05) {
      if (selected.isNotEmpty()) {
        host.orbitCenter = targetCenter
      }
      return
    }

    val dx = eyeX - targetCenter.x
    val dy = eyeY - targetCenter.y
    val dz = eyeZ - targetCenter.z
    val newDist = kotlin.math.sqrt(dx * dx + dy * dy + dz * dz)
    if (!newDist.isFinite() || newDist < host.minimumOrbitDistance()) return
    // If nothing was explicitly selected, only pivot to the hit object when it is
    // reasonably close to the gaze axis so off-center taps do not snap the view.
    if (selected.isEmpty() && (forwardDot / newDist) < 0.35) return

    val horiz = hypot(dx, dz)
    val newPitch = kotlin.math.atan2(dy, horiz).coerceIn(Math.toRadians(-88.0), Math.toRadians(88.0))
    val newYaw = kotlin.math.atan2(dz, dx)
    host.orbitCenter = targetCenter
    host.orbitDistance = newDist
    host.orbitYawRadians = newYaw
    host.orbitPitchRadians = newPitch
  }

  private fun findElementIdAt(x: Float, y: Float): Long? {
    val view = host.filamentView
    val pickKinds = when (host.activeDiscipline.trim().lowercase()) {
      "mep" -> host.visibleKinds
        .filter { it == "proxy" || it == "pipe" || it == "duct" || it == "cable_tray" || it == "mep_equipment" }
        .toSet()
        .ifEmpty { host.visibleKinds }
      "structure" -> host.visibleKinds
        .filter {
          it == "column" || it == "beam" || it == "slab" || it == "wall" ||
            it == "foundation" || it == "structuralcolumn" || it == "structuralframing" ||
            it == "structuralfoundation" || it == "proxy"
        }
        .toSet()
        .ifEmpty { host.visibleKinds }
      else -> host.visibleKinds
    }
    if (view == null || host.projectionMode == "topDown") {
      val overlayHit = host.selectionOverlay.pickElementAt(x, y, pickKinds)
      if (overlayHit != null) {
        return NativeBimCacheBridge.virtualIfcPartSourceId(overlayHit) ?: overlayHit
      }
    }
    if (view == null) return null
    val activeCache = host.nativeBimCache
    val overriddenHit = if (activeCache != null && host.overriddenRenderableIds.isNotEmpty()) {
      host.selectionOverlay.pickOverriddenByLiveCameraRay(
        x,
        y,
        pickKinds,
        host.overriddenRenderableIds,
      )
    } else {
      null
    }
    if (overriddenHit != null) {
      return NativeBimCacheBridge.virtualIfcPartSourceId(overriddenHit) ?: overriddenHit
    }
    val rayElementId = if (activeCache != null) {
      host.selectionOverlay.liveCameraRay(x, y)?.let { ray ->
        activeCache.pick(ray.origin, ray.direction, pickKinds)
      }
    } else {
      host.selectionOverlay.pickByLiveCameraRay(x, y, pickKinds)
    }
    if (rayElementId != null) {
      return NativeBimCacheBridge.virtualIfcPartSourceId(rayElementId) ?: rayElementId
    }
    return host.selectionOverlay.pickElementAt(x, y, pickKinds)?.let {
      NativeBimCacheBridge.virtualIfcPartSourceId(it) ?: it
    }
  }

  fun pickVisibleObject(x: Float, y: Float) {
    host.onObjectTapped(findElementIdAt(x, y))
  }

  fun pickNormalized(normalizedX: Double, normalizedY: Double) {
    val width = host.selectionOverlay.width
    val height = host.selectionOverlay.height
    if (width <= 1 || height <= 1) return
    val x = (normalizedX.coerceIn(0.0, 1.0) * width).toFloat()
    val y = (normalizedY.coerceIn(0.0, 1.0) * height).toFloat()
    pickVisibleObject(x, y)
  }
}
