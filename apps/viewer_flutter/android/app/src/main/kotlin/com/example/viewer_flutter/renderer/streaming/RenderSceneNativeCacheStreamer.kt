package com.example.viewer_flutter

import android.os.SystemClock
import com.google.android.filament.Engine
import com.google.android.filament.EntityManager
import com.google.android.filament.Material
import com.google.android.filament.Scene
import java.util.ArrayDeque

internal const val NATIVE_CACHE_INITIAL_UPLOAD_CHUNKS = 64
internal const val NATIVE_CACHE_STEADY_UPLOAD_CHUNKS = 64
internal const val NATIVE_CACHE_UPLOAD_DELAY_MS = 12L
internal const val NATIVE_CACHE_REPRIORITIZE_DELAY_MS = 56L
internal const val NATIVE_CACHE_EDGE_SEGMENT_BUDGET = 60_000

/**
 * Manages chunk streaming, residency, prioritization, and GPU lifecycle for native BIM caches.
 */
internal class RenderSceneNativeCacheStreamer(
  private val host: Host,
) {
  interface Host {
    val nativeBimCache: NativeBimCacheBridge.NativeBimCache?
    val currentScene: SceneState?
    val engine: Engine?
    val scene: Scene?
    val fallbackMaterial: Material?
    val projectionMode: String
    val shadowsEnabled: Boolean
    val visibleKinds: Set<String>
    val orbitCenter: ScenePoint
    val orbitDistance: Double
    val topDownZoom: Double
    val orbitPitchRadians: Double
    val orbitYawRadians: Double
    val faceBatches: MutableList<FaceBatchEntry>
    val edgeBatches: MutableList<EdgeBatchEntry>
    val isInteracting: Boolean
    val isDisposed: Boolean
    val hasClipPlanes: Boolean

    fun postDelayed(runnable: Runnable, delayMs: Long): Boolean
    fun levelVisible(levelId: Long?): Boolean
    fun openingVisibleInPlan(kind: String): Boolean
    fun createNativeBimCacheChunk(engine: Engine, scene: Scene, cache: NativeBimCacheBridge.NativeBimCache, fallbackMaterial: Material, index: Int): Boolean
    fun createMergedNativeBimCacheChunks(
      engine: Engine,
      scene: Scene,
      cache: NativeBimCacheBridge.NativeBimCache,
      fallbackMaterial: Material,
      chunkIndices: List<Int>,
    ): Int
    fun nativeCacheEdgeGeometry(chunk: NativeBimCacheChunk): GeometryData?
    fun createEdgeBatches(engine: Engine, scene: Scene, edgeChunks: Map<EdgeBatchKey, List<GeometryData>>)
    fun createGridBatch(engine: Engine, scene: Scene, sceneState: SceneState)
    fun createGroundReceiver(engine: Engine, scene: Scene, sceneState: SceneState)
    fun onNativeCacheUploadFinished(residentCount: Int, totalCount: Int)
    fun onNativeCacheFirstSceneVisible()
    fun onNativeCacheFullSceneReady()
    fun updateMetrics()
    fun syncVisibility()
    fun requestRender(durationMs: Long = 0L)
    fun markRenderDirty()
  }

  var nativeCacheUploadRevision = 0L
    private set
  var nativeCacheUploadPosted = false
    private set
  var nativeCacheReprioritizePosted = false
    private set
  val nativeCachePendingChunks = ArrayDeque<Int>()
  val nativeCacheResidentChunks = linkedSetOf<Int>()
  var nativeCacheTargetResidentBytes = 0L
    private set
  var nativeCacheEvictionCount = 0L
    private set
  var lastNativeMetricsUpdateMs = 0L
    private set
  var nativeCacheEdgeBudgetRemaining = NATIVE_CACHE_EDGE_SEGMENT_BUDGET
    private set

  private val nativeSpatialStreamingPolicy = NativeSpatialStreamingPolicy()

  fun resetNativeCacheEdgeBudget(cache: NativeBimCacheBridge.NativeBimCache? = host.nativeBimCache) {
    nativeCacheEdgeBudgetRemaining = RenderSceneStreamingMath.calculateNativeCacheEdgeBudget(
      cache?.chunks?.size ?: 0,
    )
  }

  fun consumeEdgeBudget(amount: Int) {
    nativeCacheEdgeBudgetRemaining -= amount
  }

  private var cachedIsLargeCache: Boolean? = null
  private var cachedIsLargeCacheRef: NativeBimCacheBridge.NativeBimCache? = null

  private fun isLargeCache(cache: NativeBimCacheBridge.NativeBimCache): Boolean {
    if (cachedIsLargeCacheRef === cache) {
      cachedIsLargeCache?.let { return it }
    }
    val large = cache.chunks.size > 60 ||
      cache.chunks.sumOf { it.estimatedIndexCount.toLong() } > 450_000L
    cachedIsLargeCacheRef = cache
    cachedIsLargeCache = large
    return large
  }

  fun shouldGenerateNativeChunkEdges(
    cache: NativeBimCacheBridge.NativeBimCache,
    chunk: NativeBimCacheChunk,
  ): Boolean {
    if (!isLargeCache(cache) || host.projectionMode == "topDown") return true
    if (chunk.materialCategory.startsWith("detail:#", ignoreCase = true)) return true
    if (chunk.materialCategory.startsWith("detail:", ignoreCase = true)) return false
    val kind = normalizeKind(chunk.kind)
    return kind !in skippedLargeCacheEdgeKinds
  }

  private val skippedLargeCacheEdgeKinds = setOf(
    "furniture",
    "furnituresystems",
    "planting",
    "entourage",
    "parking",
    "curtainwallmullion",
    "curtainwallmullions",
    "railing",
    "baluster",
    "electricalfixture",
    "electricalfixtures",
    "lightingfixture",
    "lightingfixtures",
    "plumbingfixture",
    "plumbingfixtures",
    "sprinkler",
    "sprinklers",
    "mechanicalequipment",
    "specialityequipment",
  )

  fun nativeCacheChunkVisible(chunk: NativeBimCacheChunk): Boolean =
    RenderSceneStreamingMath.nativeCacheKindMaskVisible(chunk.kindMask, host.visibleKinds) &&
      nativeCacheLevelVisible(chunk.levelId) &&
      host.openingVisibleInPlan(normalizeKind(chunk.kind))

  fun nativeCacheBatchVisible(mask: Long, levelId: Long?): Boolean =
    RenderSceneStreamingMath.nativeCacheKindMaskVisible(mask, host.visibleKinds) &&
      nativeCacheLevelVisible(levelId ?: 0L)

  fun nativeCacheLevelVisible(levelId: Long): Boolean =
    host.levelVisible(if (levelId == 0L) null else levelId)

  fun nativeCacheStreamingChunks(
    cache: NativeBimCacheBridge.NativeBimCache,
  ): List<NativeSpatialStreamingPolicy.Chunk> =
    nativeSpatialStreamingPolicy
      .chunksFromCache(cache.chunks, host.visibleKinds)
      .map { chunk ->
        val levelId = cache.chunks.getOrNull(chunk.index)?.levelId ?: 0L
        chunk.copy(visible = chunk.visible && nativeCacheLevelVisible(levelId))
      }

  fun nativeCacheStreamingCamera(): NativeSpatialStreamingPolicy.Camera =
    RenderSceneStreamingMath.nativeCacheStreamingCamera(
      orbitCenter = host.orbitCenter,
      projectionMode = host.projectionMode,
      orbitDistance = host.orbitDistance,
      topDownZoom = host.topDownZoom,
      orbitPitchRadians = host.orbitPitchRadians,
      orbitYawRadians = host.orbitYawRadians,
    )

  fun rebuildNativeBimCacheScene(
    engine: Engine,
    scene: Scene,
    cache: NativeBimCacheBridge.NativeBimCache,
    fallbackMaterial: Material,
  ) {
    nativeCacheUploadRevision += 1L
    nativeCacheUploadPosted = false
    nativeCachePendingChunks.clear()
    nativeCacheResidentChunks.clear()
    resetNativeCacheEdgeBudget(cache)
    val revision = nativeCacheUploadRevision
    val initialDecision = nativeSpatialStreamingPolicy.decide(
      camera = nativeCacheStreamingCamera(),
      chunks = nativeCacheStreamingChunks(cache),
      currentResident = nativeCacheResidentChunks,
    )
    nativeCacheTargetResidentBytes = initialDecision.targetResidentBytes
    initialDecision.loadOrder.forEach(nativeCachePendingChunks::addLast)
    uploadNativeBimCacheChunks(
      engine = engine,
      scene = scene,
      cache = cache,
      fallbackMaterial = fallbackMaterial,
      revision = revision,
      maxChunks = NATIVE_CACHE_INITIAL_UPLOAD_CHUNKS,
    )
    if (host.projectionMode == "isometric") {
      host.currentScene?.let { host.createGridBatch(engine, scene, it) }
      if (host.shadowsEnabled) {
        host.currentScene?.let { host.createGroundReceiver(engine, scene, it) }
      }
    }
    host.updateMetrics()
    host.markRenderDirty()
  }

  fun uploadNativeBimCacheChunks(
    engine: Engine,
    scene: Scene,
    cache: NativeBimCacheBridge.NativeBimCache,
    fallbackMaterial: Material,
    revision: Long,
    maxChunks: Int,
  ) {
    if (host.isDisposed || revision != nativeCacheUploadRevision || cache !== host.nativeBimCache) return
    val edgeChunks = linkedMapOf<EdgeBatchKey, MutableList<GeometryData>>()
    val useMegaBatch = !host.hasClipPlanes && cache.chunks.size <= 1500
    if (useMegaBatch) {
      val polledIndices = ArrayList<Int>(maxChunks)
      repeat(maxChunks) {
        val index = nativeCachePendingChunks.pollFirst() ?: return@repeat
        polledIndices.add(index)
      }
      if (polledIndices.isNotEmpty()) {
        val uploadedCount = host.createMergedNativeBimCacheChunks(
          engine = engine,
          scene = scene,
          cache = cache,
          fallbackMaterial = fallbackMaterial,
          chunkIndices = polledIndices,
        )
        if (uploadedCount > 0) {
          for (index in polledIndices) {
            nativeCacheResidentChunks.add(index)
            val chunk = cache.chunks.getOrNull(index)
            if (chunk != null && shouldGenerateNativeChunkEdges(cache, chunk)) {
              host.nativeCacheEdgeGeometry(chunk)?.let { geometry ->
                val key = EdgeBatchKey(
                  kind = normalizeKind(chunk.kind),
                  levelId = chunk.levelId,
                  tileX = 0,
                  tileZ = 0,
                  nativeKindMask = chunk.kindMask,
                  nativeChunkIndex = null,
                  materialCategory = chunk.materialCategory,
                )
                edgeChunks.getOrPut(key) { mutableListOf() }.add(geometry)
              }
            }
          }
        }
      }
    } else {
      repeat(maxChunks) {
        val index = nativeCachePendingChunks.pollFirst() ?: return@repeat
        if (host.createNativeBimCacheChunk(engine, scene, cache, fallbackMaterial, index)) {
          nativeCacheResidentChunks.add(index)
          val chunk = cache.chunks.getOrNull(index)
          if (chunk != null && shouldGenerateNativeChunkEdges(cache, chunk)) {
            host.nativeCacheEdgeGeometry(chunk)?.let { geometry ->
              val key = EdgeBatchKey(
                kind = normalizeKind(chunk.kind),
                levelId = chunk.levelId,
                tileX = kotlin.math.floor((geometry.bounds.min.x + geometry.bounds.max.x) * 0.5 / 24.0).toInt(),
                tileZ = kotlin.math.floor((geometry.bounds.min.z + geometry.bounds.max.z) * 0.5 / 24.0).toInt(),
                nativeKindMask = chunk.kindMask,
                nativeChunkIndex = index,
                materialCategory = chunk.materialCategory,
              )
              edgeChunks.getOrPut(key) { mutableListOf() }.add(geometry)
            }
          }
        }
      }
    }
    host.createEdgeBatches(engine, scene, edgeChunks)
    if (nativeCacheResidentChunks.isNotEmpty()) {
      host.onNativeCacheFirstSceneVisible()
    }
    val finished = nativeCachePendingChunks.isEmpty()
    val nowMs = SystemClock.uptimeMillis()
    if (finished || nowMs - lastNativeMetricsUpdateMs >= 500L) {
      lastNativeMetricsUpdateMs = nowMs
      host.updateMetrics()
      host.syncVisibility()
    }
    host.markRenderDirty()
    host.requestRender(250L)

    if (finished) {
      android.util.Log.i(
        "RenderSceneFilamentHost",
        "Mega-batch ready: chunks=${nativeCacheResidentChunks.size}/${cache.chunks.size} faceBatches=${host.faceBatches.size} edgeBatches=${host.edgeBatches.size}",
      )
      host.onNativeCacheUploadFinished(nativeCacheResidentChunks.size, cache.chunks.size)
      host.onNativeCacheFullSceneReady()
      return
    }
    scheduleNativeBimCacheUpload(engine, scene, cache, fallbackMaterial, revision)
  }

  fun scheduleNativeBimCacheUpload(
    engine: Engine,
    scene: Scene,
    cache: NativeBimCacheBridge.NativeBimCache,
    fallbackMaterial: Material,
    revision: Long,
  ) {
    if (nativeCacheUploadPosted) return
    nativeCacheUploadPosted = true
    host.postDelayed({
      nativeCacheUploadPosted = false
      if (host.isDisposed || revision != nativeCacheUploadRevision || cache !== host.nativeBimCache) return@postDelayed
      if (host.isInteracting) {
        scheduleNativeBimCacheUpload(engine, scene, cache, fallbackMaterial, revision)
        return@postDelayed
      }
      val pendingCount = nativeCachePendingChunks.size
      val steadyChunks = when {
        pendingCount > 500 -> 20
        else -> NATIVE_CACHE_STEADY_UPLOAD_CHUNKS
      }
      uploadNativeBimCacheChunks(
        engine = engine,
        scene = scene,
        cache = cache,
        fallbackMaterial = fallbackMaterial,
        revision = revision,
        maxChunks = steadyChunks,
      )
    }, NATIVE_CACHE_UPLOAD_DELAY_MS)
  }

  fun scheduleNativeBimCacheReprioritization() {
    val cache = host.nativeBimCache ?: return
    if (nativeCacheResidentChunks.size >= cache.chunks.size && nativeCachePendingChunks.isEmpty()) return
    if (nativeCacheReprioritizePosted) return
    val revision = nativeCacheUploadRevision
    nativeCacheReprioritizePosted = true
    host.postDelayed({
      nativeCacheReprioritizePosted = false
      if (host.isDisposed || revision != nativeCacheUploadRevision || cache !== host.nativeBimCache) return@postDelayed
      if (host.isInteracting) {
        scheduleNativeBimCacheReprioritization()
        return@postDelayed
      }

      val decision = nativeSpatialStreamingPolicy.decide(
        camera = nativeCacheStreamingCamera(),
        chunks = nativeCacheStreamingChunks(cache),
        currentResident = nativeCacheResidentChunks,
      )
      nativeCacheTargetResidentBytes = decision.targetResidentBytes

      val currentEngine = host.engine ?: return@postDelayed
      val currentScene = host.scene
      decision.evict.forEach { index ->
        destroyNativeBimCacheChunk(currentEngine, currentScene, cache, index)
      }

      nativeCachePendingChunks.clear()
      decision.loadOrder.forEach(nativeCachePendingChunks::addLast)
      if (nativeCachePendingChunks.isNotEmpty()) {
        val currentSceneRequired = currentScene ?: return@postDelayed
        val fallbackMaterial = host.fallbackMaterial ?: return@postDelayed
        resetNativeCacheEdgeBudget(cache)
        uploadNativeBimCacheChunks(
          engine = currentEngine,
          scene = currentSceneRequired,
          cache = cache,
          fallbackMaterial = fallbackMaterial,
          revision = revision,
          maxChunks = NATIVE_CACHE_STEADY_UPLOAD_CHUNKS,
        )
      } else {
        host.updateMetrics()
        host.syncVisibility()
        host.markRenderDirty()
        host.requestRender(250L)
      }
    }, NATIVE_CACHE_REPRIORITIZE_DELAY_MS)
  }

  fun refreshNativeCacheVisibility() {
    val cache = host.nativeBimCache ?: return
    val currentEngine = host.engine ?: return
    val currentScene = host.scene ?: return
    val fallbackMaterial = host.fallbackMaterial ?: return
    nativeCacheUploadRevision += 1L
    nativeCacheUploadPosted = false
    nativeCachePendingChunks.clear()

    val decision = nativeSpatialStreamingPolicy.decide(
      camera = nativeCacheStreamingCamera(),
      chunks = nativeCacheStreamingChunks(cache),
      currentResident = nativeCacheResidentChunks,
    )
    decision.evict.forEach { index ->
      destroyNativeBimCacheChunk(currentEngine, currentScene, cache, index)
    }
    decision.loadOrder.forEach(nativeCachePendingChunks::addLast)
    nativeCacheTargetResidentBytes = decision.targetResidentBytes
    resetNativeCacheEdgeBudget(cache)
    val revision = nativeCacheUploadRevision
    if (nativeCachePendingChunks.isNotEmpty()) {
      uploadNativeBimCacheChunks(
        engine = currentEngine,
        scene = currentScene,
        cache = cache,
        fallbackMaterial = fallbackMaterial,
        revision = revision,
        maxChunks = NATIVE_CACHE_INITIAL_UPLOAD_CHUNKS,
      )
    } else {
      host.updateMetrics()
      host.markRenderDirty()
      host.requestRender(250L)
    }
  }

  fun destroyNativeBimCacheChunk(
    engine: Engine,
    scene: Scene?,
    cache: NativeBimCacheBridge.NativeBimCache,
    chunkIndex: Int,
  ) {
    val faceIterator = host.faceBatches.iterator()
    while (faceIterator.hasNext()) {
      val batch = faceIterator.next()
      if (batch.nativeChunkIndex != chunkIndex) continue
      if (batch.attached) scene?.removeEntity(batch.entity)
      engine.destroyEntity(batch.entity)
      engine.destroyMaterialInstance(batch.materialInstance)
      engine.destroyVertexBuffer(batch.vertexBuffer)
      engine.destroyIndexBuffer(batch.indexBuffer)
      EntityManager.get().destroy(batch.entity)
      faceIterator.remove()
    }

    val edgeIterator = host.edgeBatches.iterator()
    while (edgeIterator.hasNext()) {
      val batch = edgeIterator.next()
      if (batch.key.nativeChunkIndex != chunkIndex) continue
      if (batch.attached) scene?.removeEntity(batch.entity)
      engine.destroyEntity(batch.entity)
      engine.destroyMaterialInstance(batch.materialInstance)
      engine.destroyVertexBuffer(batch.vertexBuffer)
      engine.destroyIndexBuffer(batch.indexBuffer)
      EntityManager.get().destroy(batch.entity)
      edgeIterator.remove()
    }

    cache.chunks.getOrNull(chunkIndex)?.releaseGeometryView()
    if (nativeCacheResidentChunks.remove(chunkIndex)) nativeCacheEvictionCount += 1L
  }

  fun closeNativeBimCache() {
    nativeCacheUploadRevision += 1L
    nativeCacheUploadPosted = false
    nativeCacheReprioritizePosted = false
    nativeCachePendingChunks.clear()

    val cache = host.nativeBimCache
    val currentEngine = host.engine
    if (cache != null && currentEngine != null) {
      nativeCacheResidentChunks.toList().forEach { index ->
        destroyNativeBimCacheChunk(currentEngine, host.scene, cache, index)
      }
    } else {
      cache?.chunks?.forEach(NativeBimCacheChunk::releaseGeometryView)
      nativeCacheResidentChunks.clear()
    }
    nativeCacheTargetResidentBytes = 0L
  }
}
