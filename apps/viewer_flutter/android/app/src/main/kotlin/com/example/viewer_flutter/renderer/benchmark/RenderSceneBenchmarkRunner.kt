package com.example.viewer_flutter

import android.os.Build
import android.os.PowerManager
import android.os.SystemClock
import android.util.Log

internal class RendererBenchmarkRun(
  val mode: String,
  val startedNanos: Long,
  val sourceIfcPath: String?,
  val cachePath: String?,
  val cacheCompileStats: NativeBimCacheCompileStats?,
) {
  var cacheAppliedNanos = 0L
  var firstVisibleNanos = 0L
  var fullReadyNanos = 0L
  var phase = "waiting"
  var phaseStartedNanos = 0L
  var previousFrameNanos = 0L
  var gcCountAtStart: Long? = null
  var maxThermalStatus = -1
  val frameIntervalsMs = linkedMapOf<String, MutableList<Double>>()
  val cpuSubmitMs = linkedMapOf<String, MutableList<Double>>()

  fun samples(target: MutableMap<String, MutableList<Double>>, phase: String): MutableList<Double> =
    target.getOrPut(phase) { mutableListOf() }
}

internal object RenderSceneBenchmarkMath {
  fun benchmarkAverage(values: List<Double>): Double =
    if (values.isEmpty()) 0.0 else values.average()

  fun benchmarkPercentile(values: List<Double>, percentile: Double): Double {
    if (values.isEmpty()) return 0.0
    val sorted = values.sorted()
    val index = ((sorted.size - 1) * percentile).toInt().coerceIn(0, sorted.lastIndex)
    return sorted[index]
  }

  fun benchmarkFps(values: List<Double>): Double {
    val average = benchmarkAverage(values)
    return if (average <= 0.0) 0.0 else 1000.0 / average
  }
}

internal object RenderSceneBenchmarkRunner {
  fun markBenchmarkFullSceneReady(
    current: RendererBenchmarkRun?,
    requestRender: () -> Unit,
  ) {
    val benchmark = current ?: return
    if (benchmark.fullReadyNanos != 0L) return
    benchmark.fullReadyNanos = SystemClock.elapsedRealtimeNanos()
    benchmark.phase = "idle"
    benchmark.phaseStartedNanos = benchmark.fullReadyNanos
    requestRender()
  }

  fun markBenchmarkFirstSceneVisible(current: RendererBenchmarkRun?) {
    val benchmark = current ?: return
    if (benchmark.firstVisibleNanos != 0L) return
    benchmark.firstVisibleNanos = SystemClock.elapsedRealtimeNanos()
  }

  fun recordAutomatedBenchmarkFrame(
    benchmark: RendererBenchmarkRun?,
    frameTimeNanos: Long,
    submitMs: Double,
    powerManager: PowerManager?,
  ) {
    if (benchmark == null) return
    if (benchmark.mode == "NEW_BIMCACHE" && benchmark.cacheAppliedNanos == 0L) return
    if (benchmark.firstVisibleNanos == 0L) {
      benchmark.firstVisibleNanos = SystemClock.elapsedRealtimeNanos()
      if (benchmark.fullReadyNanos != 0L) {
        benchmark.phase = "idle"
        benchmark.phaseStartedNanos = frameTimeNanos
      }
    }
    val phase = benchmark.phase
    if (phase == "waiting" || phase == "complete") return
    if (benchmark.previousFrameNanos != 0L) {
      val intervalMs = (frameTimeNanos - benchmark.previousFrameNanos).toDouble() / 1_000_000.0
      if (intervalMs in 0.1..1000.0) benchmark.samples(benchmark.frameIntervalsMs, phase).add(intervalMs)
    }
    benchmark.samples(benchmark.cpuSubmitMs, phase).add(submitMs)
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
      benchmark.maxThermalStatus = maxOf(
        benchmark.maxThermalStatus,
        powerManager?.currentThermalStatus ?: PowerManager.THERMAL_STATUS_NONE,
      )
    }
    benchmark.previousFrameNanos = frameTimeNanos
  }

  fun logBenchmarkResults(
    benchmark: RendererBenchmarkRun,
    materialCount: Int,
    estimatedGpuBufferBytes: Long,
    sourceCacheBytes: Long,
    sourceObjectCount: Int,
    trianglesCount: Int,
    vertexCount: Int,
    renderablesCount: Int,
    drawCallsCount: Int,
    loadedChunksCount: Int,
    visibleChunksCount: Int,
  ) {
    val allFrameIntervals = benchmark.frameIntervalsMs.values.flatten()
    val allCpuSubmit = benchmark.cpuSubmitMs.values.flatten()
    val processMemory = (NativeProcessMemoryTelemetry.snapshot()["totalPssMb"] as? Double) ?: 0.0
    val nativeHeapMb = android.os.Debug.getNativeHeapAllocatedSize().toDouble() / (1024.0 * 1024.0)
    val gcNow = android.os.Debug.getRuntimeStat("art.gc.gc-count")?.toLongOrNull()
    val gcDelta = if (benchmark.gcCountAtStart != null && gcNow != null) gcNow - benchmark.gcCountAtStart!! else -1L
    fun phaseFps(name: String) = RenderSceneBenchmarkMath.benchmarkFps(benchmark.frameIntervalsMs[name] ?: emptyList())
    fun Double.format(digits: Int): String = "%.${digits}f".format(this)
    val readyMs = if (benchmark.fullReadyNanos == 0L) -1L else (benchmark.fullReadyNanos - benchmark.startedNanos) / 1_000_000L
    val visibleMs = if (benchmark.firstVisibleNanos == 0L) -1L else (benchmark.firstVisibleNanos - benchmark.startedNanos) / 1_000_000L
    val applyMs = if (benchmark.cacheAppliedNanos == 0L) -1L else (benchmark.cacheAppliedNanos - benchmark.startedNanos) / 1_000_000L
    val compileMs = benchmark.cacheCompileStats?.elapsedMs ?: -1L
    Log.i(
      "TbeBenchmark",
      "RESULT mode=${benchmark.mode} firstVisibleMs=$visibleMs fullReadyMs=$readyMs cacheAppliedMs=$applyMs " +
        "cacheCompileMs=$compileMs cacheBytes=$sourceCacheBytes fpsIdle=${RenderSceneBenchmarkMath.benchmarkFps(benchmark.frameIntervalsMs["idle"] ?: emptyList()).format(2)} " +
        "fpsOrbit=${phaseFps("orbit").format(2)} fpsZoomPan=${phaseFps("zoomPan").format(2)} " +
        "frameAvgMs=${RenderSceneBenchmarkMath.benchmarkAverage(allFrameIntervals).format(2)} frameP95Ms=${RenderSceneBenchmarkMath.benchmarkPercentile(allFrameIntervals, 0.95).format(2)} " +
        "frameP99Ms=${RenderSceneBenchmarkMath.benchmarkPercentile(allFrameIntervals, 0.99).format(2)} cpuSubmitAvgMs=${RenderSceneBenchmarkMath.benchmarkAverage(allCpuSubmit).format(2)} " +
        "cpuSubmitP95Ms=${RenderSceneBenchmarkMath.benchmarkPercentile(allCpuSubmit, 0.95).format(2)} objects=$sourceObjectCount triangles=$trianglesCount " +
        "vertices=$vertexCount renderables=$renderablesCount " +
        "drawCalls=$drawCallsCount materials=$materialCount " +
        "loadedChunks=$loadedChunksCount " +
        "visibleChunks=$visibleChunksCount estimatedGpuBufferBytes=$estimatedGpuBufferBytes " +
        "javaHeapMb=${processMemory.format(1)} nativeHeapMb=${nativeHeapMb.format(1)} gcDelta=$gcDelta " +
        "thermalMaxStatus=${benchmark.maxThermalStatus}",
    )
  }
}
