package com.example.viewer_flutter.renderer.viewport

import android.content.Context
import android.view.Choreographer
import android.view.Surface
import android.view.View as AndroidView
import com.google.android.filament.Renderer
import com.google.android.filament.View
import kotlin.math.abs

/**
 * Manages Choreographer frame scheduling, interaction/ambient resolution policy,
 * TAA history reset, settle timers, display refresh-rate synchronization, and perf tracking.
 */
internal class ViewportFrameScheduler(
  private val context: Context,
  private val hostView: AndroidView,
  private val filamentView: View,
  private val isExterior: Boolean,
  private val isDisposed: () -> Boolean,
  private val isExportBlocked: () -> Boolean,
  private val isCameraAnimating: () -> Boolean,
  private val onInvalidateWaterReflection: () -> Unit,
  private val onUpdateInteractiveEffects: () -> Unit,
  private val onFrame: (Long) -> Unit,
) : Choreographer.FrameCallback {
  var interactionResolution: Boolean = false
    private set
  private var frameScheduled = false
  private var animationFrameScheduled = false
  private var ambientFrameScheduled = false
  private var wasCameraAnimating = false
  private var wasAmbientOnly = false
  private var settleFrames = 0
  private var taaResetStage = 0
  private var lastReportedRefreshRate: Float = 0f

  private val perfTracker = ViewportPerfTracker()
  private val settleRunnable = Runnable { if (!isDisposed()) setInteractionResolution(false) }

  private val targetDisplayRefreshRate: Float = run {
    val rate = if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.R) {
      context.display?.supportedModes?.maxOfOrNull { it.refreshRate } ?: 120f
    } else {
      @Suppress("DEPRECATION")
      (context.getSystemService(Context.WINDOW_SERVICE) as? android.view.WindowManager)
        ?.defaultDisplay?.supportedModes?.maxOfOrNull { it.refreshRate } ?: 120f
    }
    rate.coerceIn(60f, 120f)
  }

  fun activeDisplayRefreshRate(): Float {
    val active = if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.R) {
      context.display?.refreshRate
    } else {
      @Suppress("DEPRECATION")
      (context.getSystemService(Context.WINDOW_SERVICE) as? android.view.WindowManager)?.defaultDisplay?.refreshRate
    }
    return (active ?: targetDisplayRefreshRate).coerceIn(60f, 120f)
  }

  fun initDisplayInfo(renderer: Renderer) {
    val initRate = activeDisplayRefreshRate()
    lastReportedRefreshRate = initRate
    renderer.displayInfo = Renderer.DisplayInfo().apply {
      refreshRate = initRate
    }
  }

  fun syncDisplayRefreshRate(renderer: Renderer) {
    val curRate = activeDisplayRefreshRate()
    if (abs(curRate - lastReportedRefreshRate) > 1.5f) {
      lastReportedRefreshRate = curRate
      renderer.displayInfo = Renderer.DisplayInfo().apply { refreshRate = curRate }
    }
  }

  fun configureSurfaceFrameRate(surface: Surface) {
    if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.S) {
      runCatching {
        surface.setFrameRate(
          targetDisplayRefreshRate,
          Surface.FRAME_RATE_COMPATIBILITY_FIXED_SOURCE,
          Surface.CHANGE_FRAME_RATE_ALWAYS,
        )
      }
    } else if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.R) {
      runCatching {
        surface.setFrameRate(targetDisplayRefreshRate, Surface.FRAME_RATE_COMPATIBILITY_DEFAULT)
      }
    }
  }

  fun requestRender() {
    if (animationFrameScheduled || ambientFrameScheduled) {
      Choreographer.getInstance().removeFrameCallback(this)
      animationFrameScheduled = false
      ambientFrameScheduled = false
      frameScheduled = false
    }
    if (isDisposed() || frameScheduled) return
    frameScheduled = true
    Choreographer.getInstance().postFrameCallback(this)
  }

  /** Schedules smooth VSync-paced ambient life (clouds, water, swaying trees/grass). */
  fun requestAmbientRender() {
    if (isDisposed() || frameScheduled || animationFrameScheduled || ambientFrameScheduled) return
    ambientFrameScheduled = true
    Choreographer.getInstance().postFrameCallback(this)
  }

  override fun doFrame(frameTimeNanos: Long) {
    frameScheduled = false
    animationFrameScheduled = false
    ambientFrameScheduled = false
    onFrame(frameTimeNanos)
  }

  fun onTouchDown() {
    perfTracker.onTouchDown()
  }

  fun scheduleSettle() {
    hostView.removeCallbacks(settleRunnable)
    hostView.postDelayed(settleRunnable, if (isExterior) 180L else 85L)
  }

  fun cancelSettle() {
    hostView.removeCallbacks(settleRunnable)
  }

  fun setSettleFrames(frames: Int) {
    settleFrames = frames
  }

  fun ensureMinSettleFrames(frames: Int) {
    settleFrames = maxOf(settleFrames, frames)
  }

  fun setInteractionResolution(active: Boolean) {
    if (interactionResolution == active) return
    interactionResolution = active
    if (active) {
      settleFrames = 0
    } else {
      onInvalidateWaterReflection()
    }
    applyMotionQuality()
  }

  fun onClayToggled() {
    taaResetStage = 2
    settleFrames = 12
    requestRender()
  }

  fun onJoystickChanged(moving: Boolean, walkActive: Boolean) {
    if (!moving) {
      scheduleSettle()
    } else {
      cancelSettle()
      setInteractionResolution(true)
    }
    if (walkActive) requestRender()
  }

  fun syncCameraAnimationState() {
    val animNow = isCameraAnimating()
    if (animNow != wasCameraAnimating) {
      wasCameraAnimating = animNow
      applyMotionQuality()
    }
  }

  fun stepTaaReset() {
    if (taaResetStage == 2) {
      filamentView.temporalAntiAliasingOptions = View.TemporalAntiAliasingOptions().apply { enabled = false }
      taaResetStage = 1
    } else if (taaResetStage == 1) {
      taaResetStage = 0
      applyMotionQuality()
    }
  }

  fun applyMotionQuality() {
    if (isExportBlocked()) return
    val drag = interactionResolution
    val motion = drag || isCameraAnimating()
    val ambientLocked = !drag && !motion && wasAmbientOnly
    filamentView.dynamicResolutionOptions = View.DynamicResolutionOptions().apply {
      enabled = true
      homogeneousScaling = true
      minScale = when {
        !isExterior && (drag || motion) -> 0.62f
        !isExterior -> 0.85f
        drag -> 0.52f
        motion -> 0.54f
        ambientLocked -> 0.74f
        else -> 0.64f
      }
      maxScale = when {
        !isExterior && (drag || motion) -> 0.72f
        !isExterior -> 1.00f
        drag -> 0.74f
        motion -> 0.78f
        ambientLocked -> 0.74f
        else -> 0.86f
      }
      sharpness = if (isExterior) 0.55f else 0.60f
      quality = View.QualityLevel.MEDIUM
    }
    // Keep YCoCg + ACCURATE box-clipping enabled during drag too so TAA rejects grazing specular/sheen
    // fireflies immediately instead of smearing or glowing after orbiting stops.
    filamentView.dithering = if (ambientLocked) View.Dithering.NONE else View.Dithering.TEMPORAL
    filamentView.temporalAntiAliasingOptions = View.TemporalAntiAliasingOptions().apply {
      enabled = true
      feedback = when {
        drag -> 0.14f
        motion -> 0.20f
        ambientLocked -> 0.08f
        else -> 0.16f
      }
      filterWidth = when {
        drag -> 1.0f
        motion -> 1.05f
        ambientLocked -> 1.0f
        else -> 1.08f
      }
      boxClipping = View.TemporalAntiAliasingOptions.BoxClipping.ACCURATE
      preventFlickering = true
      useYCoCg = true
    }
    val settleTarget = if (isExterior) 5 else 3
    if (!motion && !ambientLocked && settleFrames < settleTarget) settleFrames = settleTarget
    // Do not rebuild SSR/AO/shadow pipelines on a gesture edge. On mobile GPUs a motion-tier
    // toggle can compile a new shader variant and block the first or last drag frame for
    // hundreds of milliseconds. Dynamic resolution + TAA switch immediately; lighting
    // changes and export/material actions still call the lighting director explicitly.
    requestRender()
  }

  fun onFrameRenderedAndScheduleNext(
    frameTimeNanos: Long,
    cpuDurationNs: Long,
    hasAmbient: Boolean,
    busyNow: Boolean,
  ) {
    val activeMotion = interactionResolution || isCameraAnimating()
    val ambientOnly = hasAmbient && !interactionResolution && !busyNow && settleFrames == 0
    if (ambientOnly != wasAmbientOnly) {
      wasAmbientOnly = ambientOnly
      applyMotionQuality()
    }
    if (!ambientOnly) {
      perfTracker.onFrameRendered(frameTimeNanos, cpuDurationNs, activeMotion, interactionResolution)
    }
    if (settleFrames > 0 && !interactionResolution) {
      settleFrames--
      requestRender()
    } else if (interactionResolution || busyNow) {
      // Keep the viewport VSync-driven for the whole active gesture. Without
      // this branch an interior scene with no ambient animation can render one
      // frame and then wait for the next touch event, which appears as a
      // freeze-then-jump when input events arrive unevenly. Dynamic resolution
      // and TAA motion settings above still protect the GPU during the gesture.
      requestRender()
    } else if (hasAmbient) {
      // Keep ambient clouds, water waves, and swaying 3D trees running nonstop even while
      // the user holds a finger on screen, drags slowly, orbits, zooms, or pans.
      requestAmbientRender()
    }
  }

  fun dispose() {
    hostView.removeCallbacks(settleRunnable)
    Choreographer.getInstance().removeFrameCallback(this)
  }
}
