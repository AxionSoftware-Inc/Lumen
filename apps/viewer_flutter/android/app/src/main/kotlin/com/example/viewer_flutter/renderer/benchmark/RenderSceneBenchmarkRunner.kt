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
