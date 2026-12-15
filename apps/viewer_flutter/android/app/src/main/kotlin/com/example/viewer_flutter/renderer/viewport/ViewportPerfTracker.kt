package com.example.viewer_flutter.renderer.viewport

import android.util.Log

/**
 * Measures first-drag-frame latency and 1.5s rolling motion FPS/CPU frame timings
 * for diagnostic telemetry without affecting render scheduling.
 */
internal class ViewportPerfTracker {
  private var touchDownNs = 0L
  private var perfWindowStartNs = 0L
  private var perfFrameCount = 0
  private var perfCpuRenderNs = 0L

  fun onTouchDown() {
    touchDownNs = System.nanoTime()
  }

  fun onFrameRendered(
    frameTimeNanos: Long,
    frameCpuNs: Long,
    activeMotion: Boolean,
    interactionResolution: Boolean,
  ) {
    if (touchDownNs != 0L) {
      val ms = (System.nanoTime() - touchDownNs) / 1_000_000.0
      Log.i("LumenSample", String.format("FirstDragFrame: %.2f ms", ms))
      touchDownNs = 0L
    }
    if (activeMotion) {
      if (perfWindowStartNs == 0L) {
        perfWindowStartNs = frameTimeNanos
        perfFrameCount = 0
        perfCpuRenderNs = 0L
      } else {
        perfFrameCount++
        perfCpuRenderNs += frameCpuNs
        val elapsedNs = frameTimeNanos - perfWindowStartNs
        if (elapsedNs >= 1_500_000_000L && perfFrameCount >= 10) {
          val fps = perfFrameCount * 1_000_000_000.0 / elapsedNs
          val avgMs = elapsedNs / (perfFrameCount * 1_000_000.0)
          val cpuMs = perfCpuRenderNs / (perfFrameCount * 1_000_000.0)
          val mode = if (interactionResolution) "drag" else "motion"
          Log.i(
            "LumenSample",
            String.format("Perf[%s]: %.1f fps (avg %.2f ms, cpu %.2f ms, frames=%d)", mode, fps, avgMs, cpuMs, perfFrameCount),
          )
          perfWindowStartNs = frameTimeNanos
          perfFrameCount = 0
          perfCpuRenderNs = 0L
        }
      }
    } else {
      perfWindowStartNs = 0L
      perfFrameCount = 0
      perfCpuRenderNs = 0L
    }
  }
}
