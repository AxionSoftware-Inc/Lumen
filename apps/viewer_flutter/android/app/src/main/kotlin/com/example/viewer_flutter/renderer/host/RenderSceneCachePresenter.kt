package com.example.viewer_flutter

import android.os.SystemClock
import android.util.Log

/**
 * Encapsulates the native BIM cache lifecycle, bounds calculation, scene state synthesis,
 * visual primitive adaptation, presentation switching between native cache and JSON scene,
 * and retained geometry checks.
 */
internal class RenderSceneCachePresenter(
  private val host: Host,
) {
  interface Host {
    val disposed: Boolean
    var nativeBimCache: NativeBimCacheBridge.NativeBimCache?
    var nativeCacheLoadRevision: Long
    var nativeCacheFullBounds: SceneBounds?
    var currentScene: SceneState?
    var currentSceneFingerprint: Long?
    var compatibilityScene: SceneState?
    var statusMessage: String
    val displayStyle: String
    val projectionMode: String
    val sceneMetrics: FilamentSceneMetrics
    val renderables: Map<Long, FilamentRenderableEntry>
    val faceBatches: List<FaceBatchEntry>
    val instanceFaceGroups: List<InstanceFaceGroupEntry>
    val edgeBatches: List<EdgeBatchEntry>
    val selectionOverlay: NativeSelectionOverlay
    val nativeCacheStreamer: RenderSceneNativeCacheStreamer
    var rendererBenchmark: RendererBenchmarkRun?

    fun post(action: Runnable): Boolean
    fun invalidate()
    fun requestRender(keepAliveMs: Long = 0L)
    fun updateStatus(customMessage: String? = null)
    fun updateMetrics()
    fun fitCamera()
    fun rebuildScene()
    fun syncVisibility()
    fun refreshTintState()
    fun refreshNativeCacheVisibility()
    fun configureCameraProjection()
    fun updateOrbitCamera()
    fun resetClipVolumeState()
    fun resetNativeCacheEdgeBudget(cache: NativeBimCacheBridge.NativeBimCache?)
    fun toVisualObject(objectData: SceneObject): NativeVisualObject
  }

  companion object {
    private const val TAG = "RenderSceneFilamentHost"
  }

  var nativePresentationActive: Boolean = false
  private var cachedNativeSceneState: SceneState? = null
  private var cachedOverlayObjects: List<NativeVisualObject>? = null
  private var cachedOverlayCacheRef: NativeBimCacheBridge.NativeBimCache? = null

  fun loadNativeBimCache(cachePath: String, sourceIfcPath: String) {
    val requestRevision = host.nativeCacheLoadRevision + 1L
    host.nativeCacheLoadRevision = requestRevision
    host.statusMessage = "Opening native BIM cache: $cachePath"
    host.updateStatus()
    Thread {
      val loaded = NativeBimCacheBridge.open(cachePath, sourceIfcPath)
      val posted = host.post { installNativeBimCache(loaded, sourceIfcPath, requestRevision) }
      if (!posted) {
        // A cache owns mmap/direct buffers until it is installed or closed.
        // The view may be disposed while the background open is in flight.
        loaded?.close()
      }
    }.apply {
      name = "tbe-bim-cache-open"
      isDaemon = true
      start()
    }
  }

  fun loadNativeBimCache(
    loaded: NativeBimCacheBridge.NativeBimCache,
    sourceIfcPath: String,
  ) {
    val requestRevision = host.nativeCacheLoadRevision + 1L
    host.nativeCacheLoadRevision = requestRevision
    val posted = host.post { installNativeBimCache(loaded, sourceIfcPath, requestRevision) }
    if (!posted) {
      loaded.close()
    }
  }

  fun installNativeBimCache(
    loaded: NativeBimCacheBridge.NativeBimCache?,
    sourceIfcPath: String,
    requestRevision: Long,
  ) {
    if (host.disposed || requestRevision != host.nativeCacheLoadRevision) {
      loaded?.close()
      return
    }
    if (loaded == null || loaded.chunks.isEmpty()) {
      loaded?.close()
      host.statusMessage = "Native BIM cache unavailable; using compatibility scene."
      host.updateStatus()
      return
    }
    closeNativeBimCache()
    host.nativeBimCache = loaded
    host.resetNativeCacheEdgeBudget(loaded)
    host.nativeCacheFullBounds = nativeCacheBounds(loaded)
    host.resetClipVolumeState()
    host.currentScene = nativeCacheSceneState(loaded)
    host.currentSceneFingerprint = null
    host.rendererBenchmark?.takeIf { it.mode == "NEW_BIMCACHE" }?.let { benchmark ->
      benchmark.cacheAppliedNanos = SystemClock.elapsedRealtimeNanos()
    }
    // Fit against the complete cached model before submitting its first
    // GPU tile. Otherwise a near-first stream would fit to a façade
    // fragment and make the camera jump as later chunks arrive.
    host.updateMetrics()
    host.fitCamera()
    host.rebuildScene()
    val overlayPrimitives = if (loaded.primitives.size > 8000) {
      loaded.primitives.asSequence().filter {
        it.kind == "wall" || it.kind == "window" || it.kind == "door" ||
        it.kind == "roof" || it.kind == "column" || it.kind == "furniture" ||
        it.kind == "genericModel" || it.metadata["external_mesh"] == "true"
      }.take(8000).toList()
    } else {
      loaded.primitives
    }
    val visualObjects = overlayPrimitives.map(::nativeCacheVisualObject).also { objects ->
      val importedCount = objects.count { it.metadata["external_mesh"] == "true" }
      val edgeCount = objects.sumOf { it.featureEdges.size }
      Log.i(TAG, "Native cache overlay: primitives=${objects.size}, imported=$importedCount, boundsEdges=$edgeCount")
    }
    cachedNativeSceneState = host.currentScene
    cachedOverlayObjects = visualObjects
    cachedOverlayCacheRef = loaded
    nativePresentationActive = true
    host.selectionOverlay.setVisualScene(
      visualObjects,
      host.currentScene?.levels?.map { level -> level.name to level.elevationMeters } ?: emptyList(),
      host.sceneMetrics.bounds,
    )
    host.selectionOverlay.setDisplayStyle(host.displayStyle)
    host.syncVisibility()
    host.refreshTintState()
    host.statusMessage = "Streaming ${loaded.chunks.size} native BIM chunks."
    Log.i(TAG, "${host.statusMessage} source=$sourceIfcPath")
    host.updateStatus()
    host.invalidate()
  }

  fun restoreNativeBimCachePresentation() {
    val cache = host.nativeBimCache ?: return
    if (nativePresentationActive && host.faceBatches.isNotEmpty() && cachedOverlayCacheRef === cache) {
      host.syncVisibility()
      host.requestRender()
      return
    }
    val sceneState = cachedNativeSceneState?.takeIf { cachedOverlayCacheRef === cache }
      ?: nativeCacheSceneState(cache).also { cachedNativeSceneState = it }
    host.currentScene = sceneState
    host.currentSceneFingerprint = null
    val bounds = host.nativeCacheFullBounds ?: host.sceneMetrics.bounds
    val visualObjects = cachedOverlayObjects?.takeIf { cachedOverlayCacheRef === cache } ?: run {
      val overlayPrimitives = if (cache.primitives.size > 8000) {
        cache.primitives.asSequence().filter {
          it.kind == "wall" || it.kind == "window" || it.kind == "door" ||
          it.kind == "roof" || it.kind == "column" || it.kind == "furniture" ||
          it.kind == "genericModel" || it.metadata["external_mesh"] == "true"
        }.take(8000).toList()
      } else {
        cache.primitives
      }
      overlayPrimitives.map(::nativeCacheVisualObject).also {
        cachedOverlayObjects = it
        cachedOverlayCacheRef = cache
      }
    }
    host.selectionOverlay.setVisualScene(
      visualObjects,
      host.currentScene?.levels?.map { level -> level.name to level.elevationMeters } ?: emptyList(),
      bounds,
    )
    host.selectionOverlay.setDisplayStyle(host.displayStyle)
    host.refreshNativeCacheVisibility()
    host.syncVisibility()
    host.refreshTintState()
    if (host.projectionMode == "isometric") {
      host.fitCamera()
    } else {
      host.configureCameraProjection()
      host.updateOrbitCamera()
    }
    nativePresentationActive = true
    host.requestRender()
    host.invalidate()
  }

  fun restoreRetainedNativeScenePresentation() {
    if (host.nativeBimCache != null || !hasRetainedSceneGeometry()) return
    val sceneState = host.currentScene ?: return
    host.compatibilityScene = sceneState
    host.currentSceneFingerprint = null
    host.selectionOverlay.setVisualScene(
      sceneState.objects.map(host::toVisualObject),
      sceneState.levels.map { level -> level.name to level.elevationMeters },
      host.sceneMetrics.bounds,
    )
    host.selectionOverlay.setDisplayStyle(host.displayStyle)
    host.syncVisibility()
    host.refreshTintState()
    host.configureCameraProjection()
    host.updateOrbitCamera()
    host.requestRender()
    host.invalidate()
  }

  fun hasRetainedSceneGeometry(): Boolean =
    host.nativeBimCache == null &&
      (host.renderables.isNotEmpty() || host.faceBatches.isNotEmpty() ||
        host.instanceFaceGroups.isNotEmpty() || host.edgeBatches.isNotEmpty())

  fun closeNativeBimCache() {
    nativePresentationActive = false
    cachedNativeSceneState = null
    cachedOverlayObjects = null
    cachedOverlayCacheRef = null
    host.nativeCacheStreamer.closeNativeBimCache()
    host.nativeCacheFullBounds = null
    host.nativeBimCache?.close()
    host.nativeBimCache = null
  }

  fun nativeCacheBounds(cache: NativeBimCacheBridge.NativeBimCache): SceneBounds {
    val nonZeroChunks = cache.chunks.filter { chunk ->
      val b = chunk.sourceBounds
      b.max.x > b.min.x || b.max.y > b.min.y || b.max.z > b.min.z
    }
    if (nonZeroChunks.isEmpty()) {
      return SceneBounds(ScenePoint(0.0, 0.0, 0.0), ScenePoint(0.0, 0.0, 0.0))
    }

    // For models with geographic/UTM coordinates, an IFC site origin marker
    // or coordinate datum can sit at (0, 0) while the entire building is hundreds of
    // kilometers away (e.g. UTM 417585, 78704). Unioning that isolated point creates
    // a 400 km bounding box that breaks camera fitting and streaming relevance.
    val centersX = nonZeroChunks.map { (it.sourceBounds.min.x + it.sourceBounds.max.x) * 0.5 }.sorted()
    val centersY = nonZeroChunks.map { (it.sourceBounds.min.y + it.sourceBounds.max.y) * 0.5 }.sorted()
    val medianX = centersX[centersX.size / 2]
    val medianY = centersY[centersY.size / 2]

    val inlierChunks = nonZeroChunks.filter { chunk ->
      val cx = (chunk.sourceBounds.min.x + chunk.sourceBounds.max.x) * 0.5
      val cy = (chunk.sourceBounds.min.y + chunk.sourceBounds.max.y) * 0.5
      val dx = cx - medianX
      val dy = cy - medianY
      (dx * dx + dy * dy) <= 5000.0 * 5000.0
    }.ifEmpty { nonZeroChunks }

    val bounds = inlierChunks.map { chunk -> RenderSceneGeometryUtils.transformBounds(chunk.sourceBounds) }
    return bounds.reduceOrNull(RenderSceneGeometryUtils::unionBounds)
      ?: SceneBounds(ScenePoint(0.0, 0.0, 0.0), ScenePoint(0.0, 0.0, 0.0))
  }

  fun nativeCacheSceneState(cache: NativeBimCacheBridge.NativeBimCache): SceneState {
    val objects = cache.chunks.mapIndexed { index, chunk ->
      val firstRange = chunk.primitiveRanges.firstOrNull()
      SceneObject(
        elementId = -(index.toLong() + 1L),
        kind = chunk.kind,
        levelId = chunk.levelId,
        selectable = false,
        visibleByDefault = true,
        revision = 1,
        bounds = chunk.sourceBounds,
        mesh = SceneMesh(emptyList(), emptyList()),
        featureEdges = emptyList(),
        materialCategory = chunk.materialCategory,
        metadata = firstRange?.metadata ?: emptyMap(),
      )
    }
    val levels = objects
      .mapNotNull { entry -> entry.levelId }
      .distinct()
      .sorted()
      .map { levelId -> SceneLevel(levelId, "Level $levelId", 0.0) }
    return SceneState(
      sceneVersion = 1,
      units = "meters",
      coordinateSystem = "X/Y plan, Z up",
      objectCount = cache.primitives.size,
      // The Flutter/Kotlin semantic scene owns no mesh payload. Exact GPU
      // counts are resident-working-set metrics, not startup metadata.
      vertexCount = 0,
      indexCount = 0,
      levels = levels,
      objects = objects,
    )
  }

  fun nativeCacheVisualObject(primitive: NativeBimCachePrimitive): NativeVisualObject {
    val sourceElementId = NativeBimCacheBridge.virtualIfcPartSourceId(primitive.elementId)
    // The cache compiler preserves IFCBUILDINGELEMENTPROXY as `proxy` when
    // the source exporter did not provide virtual part ids. Those objects are
    // still imported mesh payloads from the viewport's point of view and must
    // receive the same stable outline fallback as FBX/OBJ imports.
    val importedPart = sourceElementId != null || normalizeKind(primitive.kind) == "proxy"
    val authoritativeFeatureEdges = primitive.featureEdges
    // The native cache keeps the real triangle soup off the Kotlin heap, so
    // its overlay uses a bounds box as the deterministic screen-space pick
    // fallback. Keep that box even when authoritative feature edges exist;
    // edge-only overlay data cannot answer a 3D selection query.
    val box = primitive.sourceBounds
    val points = ArrayList<ScenePoint>(8 + authoritativeFeatureEdges.size * 2)
    points.add(RenderSceneGeometryUtils.toFilamentPoint(ScenePoint(box.min.x, box.min.y, box.min.z)))
    points.add(RenderSceneGeometryUtils.toFilamentPoint(ScenePoint(box.max.x, box.min.y, box.min.z)))
    points.add(RenderSceneGeometryUtils.toFilamentPoint(ScenePoint(box.max.x, box.max.y, box.min.z)))
    points.add(RenderSceneGeometryUtils.toFilamentPoint(ScenePoint(box.min.x, box.max.y, box.min.z)))
    points.add(RenderSceneGeometryUtils.toFilamentPoint(ScenePoint(box.min.x, box.min.y, box.max.z)))
    points.add(RenderSceneGeometryUtils.toFilamentPoint(ScenePoint(box.max.x, box.min.y, box.max.z)))
    points.add(RenderSceneGeometryUtils.toFilamentPoint(ScenePoint(box.max.x, box.max.y, box.max.z)))
    points.add(RenderSceneGeometryUtils.toFilamentPoint(ScenePoint(box.min.x, box.max.y, box.max.z)))
    if (authoritativeFeatureEdges.isNotEmpty()) {
      for (edge in authoritativeFeatureEdges) {
        points.add(RenderSceneGeometryUtils.toFilamentPoint(edge.start))
        points.add(RenderSceneGeometryUtils.toFilamentPoint(edge.end))
      }
    }
    val featureEdges = if (authoritativeFeatureEdges.isNotEmpty()) {
      authoritativeFeatureEdges.indices.map { index ->
        NativeVisualEdge(
          first = 8 + index * 2,
          second = 8 + index * 2 + 1,
          triangleIndices = intArrayOf(),
          sharp = true,
          wallAxis = RenderSceneGeometryUtils.wallAxisEndpoints(primitive.metadata),
        )
      }
    } else {
      RenderSceneStyle.STATIC_SELECTION_BOUNDS_EDGES
    }
    return NativeVisualObject(
      elementId = primitive.elementId,
      kind = resolveVisualKind(primitive.kind, primitive.metadata),
      selectable = true,
      bounds = RenderSceneGeometryUtils.transformBounds(primitive.sourceBounds),
      metadata = buildMap {
        put("native_cache", "true")
        put("level_id", primitive.levelId.toString())
        putAll(primitive.metadata)
        if (importedPart) {
          put("external_mesh", "true")
        }
        sourceElementId?.let { sourceId ->
          put("source_element_id", sourceId.toString())
          put("selection_scope", "imported_mesh_part")
        }
      },
      points = points,
      triangles = RenderSceneStyle.STATIC_SURFACE_TRIANGLES,
      featureEdges = featureEdges,
      levelId = primitive.levelId,
    )
  }
}
