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
    hostView.postDelayed(settleRunnable, 180L)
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
      // Lock scale steady during calm GPU ambient motion (clouds/water/swaying trees)
      // so dynamic resolution never oscillates and causes thin-edge or foliage shimmer.
      minScale = when {
        drag -> if (isExterior) 0.52f else 0.48f
        motion -> if (isExterior) 0.54f else 0.52f
        ambientLocked -> if (isExterior) 0.74f else 0.72f
        else -> if (isExterior) 0.64f else 0.68f
      }
      maxScale = when {
        drag -> if (isExterior) 0.74f else 0.66f
        motion -> if (isExterior) 0.78f else 0.68f
        ambientLocked -> if (isExterior) 0.74f else 0.76f
        else -> if (isExterior) 0.86f else 0.80f
      }
      sharpness = 0.55f
      quality = View.QualityLevel.MEDIUM
    }
    // Pause rotating temporal dithering during calm ambient idle so static concrete/plaster
    // walls stay 100% still; use low-cost CLAMP box-clipping during rapid drag & ACCURATE at rest.
    filamentView.dithering = if (ambientLocked) View.Dithering.NONE else View.Dithering.TEMPORAL
    filamentView.temporalAntiAliasingOptions = View.TemporalAntiAliasingOptions().apply {
      enabled = true
      feedback = when {
        drag -> 0.16f
        motion -> 0.24f
        ambientLocked -> 0.08f
        else -> 0.16f
      }
      filterWidth = when {
        drag -> 1.0f
        motion -> 1.05f
        ambientLocked -> 1.0f
        else -> 1.08f
      }
      boxClipping = if (drag || motion) {
        View.TemporalAntiAliasingOptions.BoxClipping.CLAMP
      } else {
        View.TemporalAntiAliasingOptions.BoxClipping.ACCURATE
      }
      preventFlickering = true
      useYCoCg = !(drag || motion)
    }
    val settleTarget = if (isExterior) 5 else 4
    if (!motion && !ambientLocked && settleFrames < settleTarget) settleFrames = settleTarget
    onUpdateInteractiveEffects()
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
    } else if (busyNow) {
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
