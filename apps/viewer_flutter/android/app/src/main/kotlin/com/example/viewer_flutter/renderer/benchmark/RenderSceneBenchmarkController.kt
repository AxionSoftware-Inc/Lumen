package com.example.viewer_flutter

import android.os.PowerManager
import android.os.SystemClock
import android.util.Log
import kotlin.math.max

/**
 * Coordinates automated renderer benchmarks for comparing legacy JSON scene
 * parsing against streaming native BIM cache presentation.
 */
internal class RenderSceneBenchmarkController(
  private val host: Host,
) {
  interface Host {
    var rendererBenchmark: RendererBenchmarkRun?
    var compatibilityScene: SceneState?
    var currentScene: SceneState?
    var currentSceneFingerprint: Long?
    var nativeCacheLoadRevision: Long
    var orbitYawRadians: Double
    var orbitPitchRadians: Double
    var orbitDistance: Double
    var orbitCenter: ScenePoint
    var renderDirty: Boolean
    val nativeBimCache: NativeBimCacheBridge.NativeBimCache?
    val sceneMetrics: FilamentSceneMetrics
    val powerManager: PowerManager?
    val renderables: Map<Long, FilamentRenderableEntry>
    val faceBatches: List<FaceBatchEntry>
    val instanceFaceGroups: List<InstanceFaceGroupEntry>
    val edgeBatches: List<EdgeBatchEntry>
    val nativeCacheResidentChunks: Set<Int>
    val selectionOverlay: NativeSelectionOverlay

    fun post(action: Runnable): Boolean
    fun postDelayed(action: Runnable, delayMillis: Long): Boolean
    fun removeCallbacks(action: Runnable): Boolean
    fun requestRender(keepAliveMs: Long = 0L)
    fun postInvalidateOnAnimation()
    fun closeNativeBimCache()
    fun resetClipVolumeState()
    fun sceneFingerprint(scene: SceneState): Long
    fun rebuildScene()
    fun toVisualObject(objectData: SceneObject): NativeVisualObject
    fun syncVisibility()
    fun refreshTintState()
    fun fitCamera()
    fun loadNativeBimCache(cachePath: String, sourceIfcPath: String)
    fun configureCameraProjection()
    fun updateOrbitCamera()
  }

  val benchmarkTick = object : Runnable {
    override fun run() {
      val benchmark = host.rendererBenchmark ?: return
      if (benchmark.phase == "complete") return
      driveAutomatedBenchmark(SystemClock.elapsedRealtimeNanos())
      if (host.rendererBenchmark != null) {
        host.requestRender()
        host.postInvalidateOnAnimation()
        host.postDelayed(this, 16L)
      }
    }
  }

  fun runAutomatedRendererBenchmark(
    mode: String,
    sourceIfcPath: String? = null,
    cachePath: String? = null,
    cacheCompileStats: NativeBimCacheCompileStats? = null,
  ) {
    val benchmark = RendererBenchmarkRun(
      mode = mode,
      startedNanos = SystemClock.elapsedRealtimeNanos(),
      sourceIfcPath = sourceIfcPath,
      cachePath = cachePath,
      cacheCompileStats = cacheCompileStats,
    ).also {
      it.gcCountAtStart = android.os.Debug.getRuntimeStat("art.gc.gc-count")?.toLongOrNull()
    }
    host.rendererBenchmark = benchmark
    host.removeCallbacks(benchmarkTick)
    host.post(benchmarkTick)
    Log.i("TbeBenchmark", "START mode=$mode source=${sourceIfcPath ?: "compatibility_scene"}")

    if (mode == "OLD_JSON") {
      val fallback = host.compatibilityScene
      if (fallback == null) {
        Log.e("TbeBenchmark", "BENCHMARK_ERROR no compatibility JSON scene is loaded")
        host.rendererBenchmark = null
        return
      }
      host.nativeCacheLoadRevision += 1L
      host.closeNativeBimCache()
      host.resetClipVolumeState()
      host.currentScene = fallback
      host.currentSceneFingerprint = host.sceneFingerprint(fallback)
      host.rebuildScene()
      host.selectionOverlay.setVisualScene(
        fallback.objects.map(host::toVisualObject),
        fallback.levels.map { level -> level.name to level.elevationMeters },
        host.sceneMetrics.bounds,
      )
      host.syncVisibility()
      host.refreshTintState()
      host.fitCamera()
      markBenchmarkFullSceneReady(benchmark)
    } else if (mode == "NEW_BIMCACHE") {
      if (sourceIfcPath.isNullOrBlank() || cachePath.isNullOrBlank()) {
        Log.e("TbeBenchmark", "BENCHMARK_ERROR cache benchmark requires sourceIfcPath and cachePath")
        host.rendererBenchmark = null
        return
      }
      host.loadNativeBimCache(cachePath, sourceIfcPath)
    } else {
      Log.e("TbeBenchmark", "BENCHMARK_ERROR unsupported mode=$mode")
      host.rendererBenchmark = null
    }
  }

  fun markBenchmarkFullSceneReady(benchmark: RendererBenchmarkRun) {
    if (host.rendererBenchmark !== benchmark) return
    RenderSceneBenchmarkRunner.markBenchmarkFullSceneReady(benchmark, host::requestRender)
  }

  fun markBenchmarkFirstSceneVisible(benchmark: RendererBenchmarkRun) {
    if (host.rendererBenchmark !== benchmark) return
    RenderSceneBenchmarkRunner.markBenchmarkFirstSceneVisible(benchmark)
  }

  fun driveAutomatedBenchmark(frameTimeNanos: Long) {
    val benchmark = host.rendererBenchmark ?: return
    if (benchmark.phase == "waiting" || benchmark.phase == "complete") return
    val elapsedMs = (frameTimeNanos - benchmark.phaseStartedNanos).toDouble() / 1_000_000.0
    when (benchmark.phase) {
      "idle" -> if (elapsedMs >= 1800.0) {
        benchmark.phase = "orbit"
        benchmark.phaseStartedNanos = frameTimeNanos
      }
      "orbit" -> {
        host.orbitYawRadians += 0.010
        host.orbitPitchRadians = (host.orbitPitchRadians + 0.0015).coerceIn(Math.toRadians(8.0), Math.toRadians(72.0))
        host.configureCameraProjection()
        host.updateOrbitCamera()
        host.renderDirty = true
        if (elapsedMs >= 3200.0) {
          benchmark.phase = "zoomPan"
          benchmark.phaseStartedNanos = frameTimeNanos
        }
      }
      "zoomPan" -> {
        host.orbitDistance = max(3.0, host.orbitDistance * 0.997)
        val scale = max(host.orbitDistance, 3.0) * 0.0012
        host.orbitCenter = host.orbitCenter.copy(x = host.orbitCenter.x + scale, z = host.orbitCenter.z - scale * 0.55)
        host.configureCameraProjection()
        host.updateOrbitCamera()
        host.renderDirty = true
        if (elapsedMs >= 3200.0) {
          benchmark.phase = "complete"
          finishAutomatedBenchmark(benchmark)
        }
      }
    }
  }

  fun recordAutomatedBenchmarkFrame(frameTimeNanos: Long, submitMs: Double) {
    RenderSceneBenchmarkRunner.recordAutomatedBenchmarkFrame(
      host.rendererBenchmark,
      frameTimeNanos,
      submitMs,
      host.powerManager,
    )
  }

  fun finishAutomatedBenchmark(benchmark: RendererBenchmarkRun) {
    if (host.rendererBenchmark !== benchmark) return
    host.removeCallbacks(benchmarkTick)
    val materialCount = (
      host.renderables.values.map { System.identityHashCode(it.material) } +
        host.faceBatches.map { System.identityHashCode(it.material) } +
        host.instanceFaceGroups.map { System.identityHashCode(it.material) }
      ).distinct().size
    val estimatedGpuBufferBytes =
      host.faceBatches.sumOf { it.vertexCount.toLong() * 12L + it.indexCount.toLong() * 4L } +
        host.renderables.values.sumOf { it.vertexBuffer.vertexCount.toLong() * 28L + it.indexBuffer.indexCount.toLong() * 4L } +
        host.instanceFaceGroups.sumOf { it.vertexCount.toLong() * 28L + it.indexCount.toLong() * 4L }
    val sourceCacheBytes = benchmark.cachePath?.let { path -> java.io.File(path).takeIf { it.isFile }?.length() } ?: 0L
    val sourceObjectCount = host.nativeBimCache?.primitives?.size ?: host.sceneMetrics.objectCount
    RenderSceneBenchmarkRunner.logBenchmarkResults(
      benchmark = benchmark,
      materialCount = materialCount,
      estimatedGpuBufferBytes = estimatedGpuBufferBytes,
      sourceCacheBytes = sourceCacheBytes,
      sourceObjectCount = sourceObjectCount,
      trianglesCount = host.sceneMetrics.indexCount / 3,
      vertexCount = host.sceneMetrics.vertexCount,
      renderablesCount = host.renderables.size + host.faceBatches.size + host.instanceFaceGroups.size,
      drawCallsCount = host.renderables.size + host.faceBatches.size + host.instanceFaceGroups.size + host.edgeBatches.size,
      loadedChunksCount = if (host.nativeBimCache != null) host.nativeCacheResidentChunks.size else host.faceBatches.size,
      visibleChunksCount = host.faceBatches.count { it.attached },
    )
    host.rendererBenchmark = null
  }
}
