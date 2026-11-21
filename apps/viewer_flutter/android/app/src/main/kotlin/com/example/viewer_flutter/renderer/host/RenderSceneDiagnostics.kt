package com.example.viewer_flutter

import android.os.Build
import android.os.PowerManager
import android.os.SystemClock
import android.widget.TextView
import com.google.android.filament.Engine
import com.google.android.filament.Material
import com.google.android.filament.View

/**
 * Handles scene metrics calculation, status bar string updates, and runtime diagnostics snapshots.
 */
internal class RenderSceneDiagnostics(
  private val host: Host,
) {
  interface Host {
    val renderables: Map<Long, FilamentRenderableEntry>
    val faceBatches: List<FaceBatchEntry>
    val instanceFaceGroups: List<InstanceFaceGroupEntry>
    val edgeBatches: List<EdgeBatchEntry>
    val nativeBimCache: NativeBimCacheBridge.NativeBimCache?
    val nativeCacheFullBounds: SceneBounds?
    val currentScene: SceneState?
    val selectedElementId: Long?
    val highlightedElementId: Long?
    val surfaceReady: Boolean
    val cpuPercent: Double
    val framesPerSecond: Double
    val residentMemoryMb: Double
    val nativeThreadCount: Int
    val statusView: TextView
    val nativeCacheResidentChunks: Set<Int>
    val nativeCachePendingChunks: Collection<Int>
    val nativeCacheTargetResidentBytes: Long
    val nativeCacheEvictionCount: Long
    val engine: Engine?
    val filamentView: View?
    val edgeGeometryCache: Map<Long, CachedEdgeGeometry>
    val material: Material?
    val swapChainReady: Boolean
    val framePosted: Boolean
    val renderDirty: Boolean
    val beginFrameFailureCount: Long
    val consecutiveBeginFrameFailures: Int
    val lastRenderedFrameNanos: Long
    val lastFrameCallbackElapsedRealtimeMs: Long
    val renderedFrameCount: Long
    val powerManager: PowerManager?

    var sceneMetrics: FilamentSceneMetrics
    var orbitCenter: ScenePoint
    var statusMessage: String
  }

  fun updateMetrics() {
    val entries = host.renderables.values.toList()
    val allBounds = entries.map { it.bounds } + host.faceBatches.map { it.bounds } + host.instanceFaceGroups.map { it.bounds }
    val uploadedBounds = if (allBounds.isEmpty()) {
      SceneBounds(ScenePoint(0.0, 0.0, 0.0), ScenePoint(0.0, 0.0, 0.0))
    } else {
      allBounds.reduce(RenderSceneGeometryUtils::unionBounds)
    }
    // A progressive cache renderer may have only its nearest tiles resident.
    // Camera fitting and section/elevation extents must nevertheless describe
    // the complete immutable model, otherwise every background upload shifts
    // the user’s camera target.  The counters below intentionally remain the
    // full cache totals as well: they describe the opened BIM asset, not a
    // transient GPU upload slice.
    val cache = host.nativeBimCache
    val bounds = host.nativeCacheFullBounds ?: uploadedBounds
    host.sceneMetrics = FilamentSceneMetrics(
      bounds = bounds,
      objectCount = cache?.primitives?.size
        ?: (entries.size + host.faceBatches.sumOf { it.objectCount } + host.instanceFaceGroups.sumOf { it.objectCount }),
      // Resident counts only. Reading cache.positions/indices here would
      // defeat lazy CPU streaming during a diagnostics/status refresh.
      vertexCount = entries.sumOf { it.vertexBuffer.vertexCount } +
        host.faceBatches.sumOf { it.vertexCount } +
        host.instanceFaceGroups.sumOf { it.vertexCount * it.objectCount },
      indexCount = entries.sumOf { it.indexBuffer.indexCount } +
        host.faceBatches.sumOf { it.indexCount } +
        host.instanceFaceGroups.sumOf { it.indexCount * it.objectCount },
      edgeBatchCount = host.edgeBatches.size,
      edgeVertexCount = host.edgeBatches.sumOf { it.vertexCount },
      edgeIndexCount = host.edgeBatches.sumOf { it.indexCount },
      instanceGroupCount = host.instanceFaceGroups.size,
      instancedObjectCount = host.instanceFaceGroups.sumOf { it.objectCount },
      sharedFaceVertexCount = host.instanceFaceGroups.sumOf { it.vertexCount },
    )
    // `fitCamera` initializes a cache scene from its full bounds.  Never
    // overwrite a user pan while later cache chunks become resident.
    if (cache == null || host.nativeCacheFullBounds == null) {
      val centerX = (bounds.min.x + bounds.max.x) * 0.5
      val centerY = (bounds.min.y + bounds.max.y) * 0.5
      val centerZ = (bounds.min.z + bounds.max.z) * 0.5
      host.orbitCenter = ScenePoint(centerX, centerY, centerZ)
    }
  }

  fun updateStatus(customMessage: String? = null) {
    val scene = host.currentScene
    val objectCount = host.sceneMetrics.objectCount
    val triangleCount = host.sceneMetrics.indexCount / 3
    val selectedLabel = host.selectedElementId?.let { "selected=$it" } ?: "selected=none"
    val highlightLabel = host.highlightedElementId?.let { "highlighted=$it" } ?: "highlighted=none"
    val status = customMessage ?: buildString {
      append(if (scene != null) "Loaded" else "Idle")
      append(" · ")
      append(objectCount)
      append(" objects · ")
      append(host.sceneMetrics.vertexCount)
      append(" vertices · ")
      append(triangleCount)
      append(" triangles · ")
      append(selectedLabel)
      append(" · ")
      append(highlightLabel)
      if (host.surfaceReady) {
        append(" · CPU ")
        append(host.cpuPercent.format(0))
        append("% · ")
        append(host.framesPerSecond.format(0))
        append(" fps · ")
        append(host.residentMemoryMb.format(0))
        append(" MB · ")
        append(host.nativeThreadCount)
        append(" threads/")
        append(Runtime.getRuntime().availableProcessors())
        append(" cores")
      }
    }
    host.statusMessage = status
    host.statusView.text = status
  }

  fun diagnostics(): Map<String, Any> = mapOf(
    "status" to host.statusMessage,
    "inputObjects" to (host.currentScene?.objects?.size ?: 0),
    "renderables" to host.sceneMetrics.objectCount,
    "nativeCacheChunks" to (host.nativeBimCache?.chunks?.size ?: 0),
    "nativeCacheResidentChunks" to host.nativeCacheResidentChunks.size,
    "nativeCachePendingChunks" to host.nativeCachePendingChunks.size,
    "nativeCacheTargetResidentMb" to host.nativeCacheTargetResidentBytes.toDouble() / (1024.0 * 1024.0),
    "nativeCacheEvictions" to host.nativeCacheEvictionCount,
    "processMemory" to NativeProcessMemoryTelemetry.snapshot(),
    "faceBatches" to host.faceBatches.size,
    "instanceGroups" to host.sceneMetrics.instanceGroupCount,
    "instancedObjects" to host.sceneMetrics.instancedObjectCount,
    "sharedFaceVertices" to host.sceneMetrics.sharedFaceVertexCount,
    "vertices" to host.sceneMetrics.vertexCount,
    "indices" to host.sceneMetrics.indexCount,
    "edgeBatches" to host.sceneMetrics.edgeBatchCount,
    "edgeVertices" to host.sceneMetrics.edgeVertexCount,
    "edgeIndices" to host.sceneMetrics.edgeIndexCount,
    "estimatedDrawCalls" to (host.renderables.size + host.faceBatches.size + host.instanceFaceGroups.size + host.edgeBatches.size),
    "automaticInstancing" to (host.engine?.isAutomaticInstancingEnabled ?: false),
    "frustumCulling" to (host.filamentView?.isFrustumCullingEnabled ?: false),
    "edgeCacheEntries" to host.edgeGeometryCache.size,
    "materialReady" to (host.material != null),
    "surfaceReady" to host.surfaceReady,
    "swapChainReady" to host.swapChainReady,
    "framePosted" to host.framePosted,
    "renderDirty" to host.renderDirty,
    "beginFrameFailures" to host.beginFrameFailureCount,
    "consecutiveBeginFrameFailures" to host.consecutiveBeginFrameFailures,
    "lastFrameAgeMs" to if (host.lastRenderedFrameNanos == 0L) -1L else
      (SystemClock.elapsedRealtimeNanos() - host.lastRenderedFrameNanos) / 1_000_000L,
    "lastFrameCallbackAgeMs" to if (host.lastFrameCallbackElapsedRealtimeMs == 0L) -1L else
      SystemClock.elapsedRealtime() - host.lastFrameCallbackElapsedRealtimeMs,
    "renderedFrames" to host.renderedFrameCount,
    "cpuPercent" to host.cpuPercent,
    "fps" to host.framesPerSecond,
    "residentMemoryMb" to host.residentMemoryMb,
    "threadCount" to host.nativeThreadCount,
    "cpuCores" to Runtime.getRuntime().availableProcessors(),
    "thermalStatus" to if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
      host.powerManager?.currentThermalStatus ?: PowerManager.THERMAL_STATUS_NONE
    } else {
      -1
    },
  )
}
