package com.example.viewer_flutter

import android.os.Handler
import android.os.Process
import android.os.SystemClock
import android.util.Log
import android.view.Choreographer
import android.view.Surface
import android.view.SurfaceView
import android.widget.TextView
import com.google.android.filament.Engine
import com.google.android.filament.Renderer
import com.google.android.filament.SwapChain
import com.google.android.filament.View
import com.google.android.filament.Viewport
import com.google.android.filament.android.DisplayHelper
import com.google.android.filament.android.UiHelper
import kotlin.math.max

/**
 * Manages Filament surface and swapchain lifecycle, frame scheduling via Choreographer,
 * frame watchdog, and render performance telemetry.
 */
internal class RenderSceneFrameRenderer(
  private val host: Host,
) : UiHelper.RendererCallback, Choreographer.FrameCallback {

  interface Host {
    val engine: Engine?
    val renderer: Renderer?
    val filamentView: View?
    val renderSurface: SurfaceView
    val displayHelper: DisplayHelper
    val choreographer: Choreographer
    val sectionBoxHandler: Handler
    val statusView: TextView
    val disposed: Boolean
    val touching: Boolean
    val orbitInertiaActive: Boolean
    val rendererBenchmark: RendererBenchmarkRun?

    var statusMessage: String

    fun updateOrbitInertia(frameTimeNanos: Long)
    fun driveAutomatedBenchmark(frameTimeNanos: Long)
    fun recordAutomatedBenchmarkFrame(frameTimeNanos: Long, submitMs: Double)
    fun emitLiveCameraStateIfNeeded()
    fun isPlanarProjection(): Boolean
    fun configureCameraProjection()
    fun updateOrbitCamera()
    fun fitCamera()
    fun syncVisualOverlay()
    fun updateStatus(customMessage: String? = null)
  }

  companion object {
    private const val TAG = "RenderSceneFilamentHost"
  }

  var swapChain: SwapChain? = null
    internal set

  var currentSurface: Surface? = null
    private set

  var surfaceReady: Boolean = false
    internal set

  var framePosted: Boolean = false
    private set

  var renderDirty: Boolean = true
    internal set

  var cameraDirty: Boolean = false
    internal set

  var frameWatchdogPosted: Boolean = false
    internal set

  var consecutiveBeginFrameFailures: Int = 0
    private set

  var beginFrameFailureCount: Long = 0L
    private set

  var lastFrameCallbackElapsedRealtimeMs: Long = 0L
    private set

  var renderedFrameCount: Long = 0L
    private set

  var lastRenderedFrameNanos: Long = 0L
    private set

  var interactiveUntilMs: Long = 0L
    internal set

  private var telemetrySampleMs: Long = 0L
  private var telemetryCpuMs: Long = 0L
  private var telemetryFrameCount: Long = 0L
  private var interactiveFrameCount: Int = 0
  private var interactiveSubmitSumMs: Double = 0.0
  private var interactiveWindowStartMs: Long = 0L

  var cpuPercent: Double = 0.0
    private set

  var framesPerSecond: Double = 0.0
    private set

  var residentMemoryMb: Double = 0.0
    private set

  var nativeThreadCount: Int = 0
    private set

  val frameWatchdog = object : Runnable {
    override fun run() {
      frameWatchdogPosted = false
      if (host.disposed) return
      val needsFrame = surfaceReady &&
        (renderDirty || host.touching || host.orbitInertiaActive ||
          host.rendererBenchmark != null ||
          SystemClock.uptimeMillis() < interactiveUntilMs)
      if (needsFrame) {
        host.renderSurface.postInvalidateOnAnimation()
        scheduleFrame()
        postFrameWatchdog()
      }
    }
  }

  fun destroySwapChainSafely() {
    val chain = swapChain
    swapChain = null
    surfaceReady = false
    if (chain != null) {
      try {
        host.engine?.destroySwapChain(chain)
      } catch (t: Throwable) {
        Log.w(TAG, "Error destroying old swapChain", t)
      }
    }
  }

  fun recoverSwapChain() {
    val engine = host.engine ?: return
    Log.w(TAG, "Attempting to recover Filament SwapChain (failure count=$consecutiveBeginFrameFailures)...")
    destroySwapChainSafely()

    var targetSurface = currentSurface
    if (targetSurface == null || !targetSurface.isValid) {
      val holderSurface = host.renderSurface.holder.surface
      if (holderSurface != null && holderSurface.isValid) {
        targetSurface = holderSurface
        currentSurface = holderSurface
      }
    }

    if (targetSurface != null && targetSurface.isValid) {
      try {
        swapChain = engine.createSwapChain(targetSurface)
        if (swapChain != null) {
          surfaceReady = true
          consecutiveBeginFrameFailures = 0
          renderDirty = true
          host.renderSurface.display?.let { display ->
            host.renderer?.let { host.displayHelper.attach(it, display) }
          }
          Log.i(TAG, "Successfully recovered Filament SwapChain!")
          requestRender()
        }
      } catch (e: Throwable) {
        Log.e(TAG, "Failed to recover SwapChain", e)
        swapChain = null
        surfaceReady = false
      }
    } else {
      Log.w(TAG, "Cannot recover SwapChain: No valid surface available.")
    }
  }

  override fun onNativeWindowChanged(surface: Surface) {
    val engine = host.engine ?: return
    if (!surface.isValid) {
      Log.w(TAG, "onNativeWindowChanged called with invalid surface.")
      return
    }
    if (currentSurface == surface && swapChain != null) {
      surfaceReady = true
      requestRender()
      return
    }
    destroySwapChainSafely()
    currentSurface = surface
    try {
      swapChain = engine.createSwapChain(surface)
      surfaceReady = (swapChain != null)
      consecutiveBeginFrameFailures = 0
      host.statusMessage = "Surface attached."
      Log.i(TAG, host.statusMessage)
      host.updateStatus()
      host.renderSurface.display?.let { display ->
        host.renderer?.let { host.displayHelper.attach(it, display) }
      }
      requestRender()
      postFrameWatchdog()
    } catch (error: Throwable) {
      host.statusMessage = "SwapChain creation failed: ${error.message}"
      Log.e(TAG, host.statusMessage, error)
      swapChain = null
      surfaceReady = false
      host.updateStatus()
    }
  }

  override fun onDetachedFromSurface() {
    surfaceReady = false
    host.displayHelper.detach()
    destroySwapChainSafely()
    currentSurface = null
    host.statusMessage = "Surface detached."
    Log.i(TAG, host.statusMessage)
    host.updateStatus()
    cancelFrame()
    host.sectionBoxHandler.removeCallbacks(frameWatchdog)
    frameWatchdogPosted = false
  }

  override fun onResized(width: Int, height: Int) {
    host.filamentView?.viewport = Viewport(0, 0, width.coerceAtLeast(1), height.coerceAtLeast(1))
    // Reserve the upper-right quadrant for Flutter's compact model card.
    // Telemetry wraps here instead of disappearing behind that card.
    host.statusView.maxWidth = (width * 0.60f).toInt().coerceAtLeast(220)
    // Flutter owns every planar camera's scale and center. A TextureView
    // resize must only update the projection matrix; fitting here uses the
    // native 3D bounds and makes a floor plan open zoomed too far out until
    // the next Flutter gesture restores its authoritative camera.
    if (host.isPlanarProjection()) {
      host.configureCameraProjection()
      host.updateOrbitCamera()
    } else {
      host.fitCamera()
    }
    host.syncVisualOverlay()
    requestRender()
  }

  override fun doFrame(frameTimeNanos: Long) {
    framePosted = false
    lastFrameCallbackElapsedRealtimeMs = SystemClock.elapsedRealtime()
    host.updateOrbitInertia(frameTimeNanos)
    host.driveAutomatedBenchmark(frameTimeNanos)
    if (cameraDirty) {
      cameraDirty = false
      host.configureCameraProjection()
      host.updateOrbitCamera()
      renderDirty = true
    }
    host.emitLiveCameraStateIfNeeded()
    val renderer = host.renderer
    val view = host.filamentView
    val swapChain = swapChain
    // A static BIM viewport is event-driven. Rendering forever at an idle
    // 30 FPS made every face and border draw call a permanent battery cost.
    // Gestures retain display-cadence feedback; after interaction one final
    // dirty frame is submitted and the Choreographer loop goes completely idle.
    val benchmarking = host.rendererBenchmark != null
    val interactive = host.touching || host.orbitInertiaActive || benchmarking || SystemClock.uptimeMillis() < interactiveUntilMs
    val shouldRender = renderDirty || benchmarking
    if (shouldRender && renderer != null && view != null && swapChain != null) {
      if (renderer.beginFrame(swapChain, frameTimeNanos)) {
        consecutiveBeginFrameFailures = 0
        val submitStartedNanos = SystemClock.elapsedRealtimeNanos()
        renderer.render(view)
        renderer.endFrame()
        val submitMs = (SystemClock.elapsedRealtimeNanos() - submitStartedNanos).toDouble() / 1_000_000.0
        renderedFrameCount += 1
        lastRenderedFrameNanos = frameTimeNanos
        renderDirty = false
        host.recordAutomatedBenchmarkFrame(frameTimeNanos, submitMs)
        if (interactive) {
          val nowMs = SystemClock.uptimeMillis()
          if (interactiveFrameCount == 0) {
            interactiveWindowStartMs = nowMs
            interactiveSubmitSumMs = 0.0
          }
          interactiveFrameCount += 1
          interactiveSubmitSumMs += submitMs
          if (interactiveFrameCount >= 30) {
            val elapsedMs = max(nowMs - interactiveWindowStartMs, 1L)
            val fps = interactiveFrameCount.toDouble() * 1000.0 / elapsedMs.toDouble()
            val avgSubmit = interactiveSubmitSumMs / interactiveFrameCount.toDouble()
            Log.i(TAG, "Orbit telemetry: fps=%.1f avgSubmitMs=%.2f backend/surface=active".format(fps, avgSubmit))
            interactiveFrameCount = 0
            interactiveSubmitSumMs = 0.0
            interactiveWindowStartMs = nowMs
          }
        } else {
          sampleTelemetry()
        }
      } else {
        // Do not consume the dirty bit when the swapchain rejects a frame.
        // The old code could then go idle permanently, leaving a stale
        // TextureView tile while Flutter's overlay continued to move.
        consecutiveBeginFrameFailures += 1
        beginFrameFailureCount += 1L
        if (consecutiveBeginFrameFailures == 1 || consecutiveBeginFrameFailures % 60 == 0) {
          Log.w(TAG, "Filament beginFrame skipped; retrying (consecutive=$consecutiveBeginFrameFailures)")
        }
        val targetSurface = currentSurface
        if (targetSurface == null || !targetSurface.isValid || consecutiveBeginFrameFailures > 60) {
          recoverSwapChain()
        }
      }
    }
    if (interactive || (renderDirty && surfaceReady)) {
      scheduleFrame()
      postFrameWatchdog()
    }
  }

  private fun sampleTelemetry() {
    val nowMs = SystemClock.elapsedRealtime()
    if (telemetrySampleMs == 0L) {
      telemetrySampleMs = nowMs
      telemetryCpuMs = Process.getElapsedCpuTime()
      telemetryFrameCount = renderedFrameCount
      return
    }
    val elapsedMs = nowMs - telemetrySampleMs
    if (elapsedMs < 1000L) return
    val processCpuMs = Process.getElapsedCpuTime()
    cpuPercent = ((processCpuMs - telemetryCpuMs).toDouble() / elapsedMs.toDouble() * 100.0).coerceAtLeast(0.0)
    framesPerSecond = (renderedFrameCount - telemetryFrameCount).toDouble() * 1000.0 / elapsedMs.toDouble()
    residentMemoryMb = (NativeProcessMemoryTelemetry.snapshot()["totalPssMb"] as? Double) ?: 0.0
    nativeThreadCount = java.io.File("/proc/self/task").list()?.size ?: Thread.activeCount()
    telemetrySampleMs = nowMs
    telemetryCpuMs = processCpuMs
    telemetryFrameCount = renderedFrameCount
    host.updateStatus()
  }

  fun scheduleFrame() {
    if (!framePosted) {
      framePosted = true
      host.choreographer.postFrameCallback(this)
    }
  }

  fun cancelFrame() {
    if (framePosted) {
      host.choreographer.removeFrameCallback(this)
      framePosted = false
    }
  }

  fun postFrameWatchdog() {
    if (host.disposed || frameWatchdogPosted) return
    frameWatchdogPosted = true
    host.sectionBoxHandler.postDelayed(frameWatchdog, 250L)
  }

  fun requestRender(interactiveForMs: Long = 0L) {
    renderDirty = true
    if (interactiveForMs > 0L) {
      interactiveUntilMs = max(interactiveUntilMs, SystemClock.uptimeMillis() + interactiveForMs)
    }
    if (!surfaceReady && swapChain == null && (host.renderSurface.holder.surface?.isValid == true)) {
      recoverSwapChain()
    }
    if (surfaceReady) {
      if (!framePosted) {
        host.renderSurface.postInvalidateOnAnimation()
        scheduleFrame()
      }
      postFrameWatchdog()
    }
  }

  fun onWindowVisibilityChanged(visibility: Int) {
    if (visibility == android.view.View.VISIBLE) {
      if (swapChain == null || !surfaceReady) {
        if (host.renderSurface.holder.surface?.isValid == true) {
          recoverSwapChain()
        }
      }
      requestRender()
    }
  }

  fun onVisibilityAggregated(isVisible: Boolean) {
    if (isVisible) {
      if (swapChain == null || !surfaceReady) {
        if (host.renderSurface.holder.surface?.isValid == true) {
          recoverSwapChain()
        }
      }
      requestRender()
    }
  }

  fun dispose() {
    host.sectionBoxHandler.removeCallbacks(frameWatchdog)
    frameWatchdogPosted = false
    cancelFrame()
    val chain = swapChain
    if (chain != null) {
      try {
        host.engine?.destroySwapChain(chain)
      } catch (t: Throwable) {
        Log.w(TAG, "Error destroying swapChain on dispose", t)
      }
    }
    swapChain = null
    surfaceReady = false
    currentSurface = null
  }
}
