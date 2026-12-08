package com.example.viewer_flutter

import android.content.Context
import android.os.Handler
import android.os.PowerManager
import android.util.Log
import android.view.Choreographer
import android.view.SurfaceView
import com.google.android.filament.View
import android.widget.TextView
import com.google.android.filament.Camera
import com.google.android.filament.Engine
import com.google.android.filament.Material
import com.google.android.filament.MaterialInstance
import com.google.android.filament.Renderer
import com.google.android.filament.Scene
import com.google.android.filament.Skybox
import com.google.android.filament.android.DisplayHelper

/**
 * Manages construction and wiring of all presenters and controllers for RenderSceneFilamentHostView.
 */
internal class RenderScenePresenterBindings(
  private val host: RenderSceneFilamentHostView,
) {
  companion object {
    private const val TAG = "RenderSceneFilamentHost"
  }

  val lightingManager: RenderSceneLightingManager by lazy {
    RenderSceneLightingManager(
      object : RenderSceneLightingManager.Host {
        override val context: Context get() = host.context
        override val engine: Engine? get() = host.engine
        override val scene: Scene? get() = host.scene
        override val projectionMode: String get() = host.projectionMode
        override val orbitYawRadians: Double get() = host.orbitYawRadians
        override val shadowsEnabled: Boolean get() = host.shadowsEnabled
        override val displayStyle: String get() = host.displayStyle

        override fun onStatusUpdate(message: String) {
          host.statusMessage = message
          diagnosticsPresenter.updateStatus()
        }
      }
    )
  }

  val streamer: RenderSceneNativeCacheStreamer by lazy {
    RenderSceneNativeCacheStreamer(
      object : RenderSceneNativeCacheStreamer.Host {
        override val nativeBimCache get() = host.nativeBimCache
        override val currentScene get() = host.currentScene
        override val engine get() = host.engine
        override val scene get() = host.scene
        override val fallbackMaterial get() = host.material
        override val projectionMode get() = host.projectionMode
        override val shadowsEnabled get() = host.shadowsEnabled
        override val visibleKinds get() = host.visibleKinds
        override val orbitCenter get() = host.orbitCenter
        override val orbitDistance get() = host.orbitDistance
        override val topDownZoom get() = host.topDownZoom
        override val orbitPitchRadians get() = host.orbitPitchRadians
        override val orbitYawRadians get() = host.orbitYawRadians
        override val faceBatches get() = host.faceBatches
        override val edgeBatches get() = host.edgeBatches
        override val isInteracting get() = host.touching || host.multiTouching || host.orbitInertiaActive
        override val isDisposed get() = host.disposed
        override val hasClipPlanes get() = host.clipPlanes.isNotEmpty()

        override fun postDelayed(runnable: Runnable, delayMs: Long): Boolean =
          host.postDelayed(runnable, delayMs)
        override fun levelVisible(levelId: Long?): Boolean =
          batchController.levelVisible(levelId)
        override fun openingVisibleInPlan(kind: String): Boolean =
          batchController.openingVisibleInPlan(kind)
        override fun createNativeBimCacheChunk(engine: Engine, scene: Scene, cache: NativeBimCacheBridge.NativeBimCache, fallbackMaterial: Material, index: Int): Boolean =
          batchController.createNativeBimCacheChunk(engine, scene, cache, fallbackMaterial, index)
        override fun createMergedNativeBimCacheChunks(
          engine: Engine,
          scene: Scene,
          cache: NativeBimCacheBridge.NativeBimCache,
          fallbackMaterial: Material,
          chunkIndices: List<Int>,
        ): Int = batchController.createMergedNativeBimCacheChunks(
          engine,
          scene,
          cache,
          fallbackMaterial,
          chunkIndices,
        )
        override fun nativeCacheEdgeGeometry(chunk: NativeBimCacheChunk): GeometryData? =
          host.nativeCacheEdgeGeometry(chunk)
        override fun createEdgeBatches(engine: Engine, scene: Scene, edgeChunks: Map<EdgeBatchKey, List<GeometryData>>) =
          batchController.createEdgeBatches(engine, scene, edgeChunks)
        override fun createGridBatch(engine: Engine, scene: Scene, sceneState: SceneState) =
          batchController.createGridBatch(engine, scene, sceneState)
        override fun createGroundReceiver(engine: Engine, scene: Scene, sceneState: SceneState) =
          batchController.createGroundReceiver(engine, scene, sceneState)
        override fun onNativeCacheUploadFinished(residentCount: Int, totalCount: Int) {
          host.statusMessage = "Resident $residentCount/$totalCount native BIM chunks (camera-bounded working set)."
          Log.i(TAG, host.statusMessage)
          diagnosticsPresenter.updateStatus()
        }
        override fun onNativeCacheFirstSceneVisible() {
          host.rendererBenchmark?.takeIf { it.mode == "NEW_BIMCACHE" }?.let(benchmarkController::markBenchmarkFirstSceneVisible)
        }
        override fun onNativeCacheFullSceneReady() {
          host.rendererBenchmark?.takeIf { it.mode == "NEW_BIMCACHE" }?.let(benchmarkController::markBenchmarkFullSceneReady)
        }
        override fun updateMetrics() = diagnosticsPresenter.updateMetrics()
        override fun syncVisibility() = batchController.syncVisibility()
        override fun requestRender(durationMs: Long) = frameRenderer.requestRender(durationMs)
        override fun markRenderDirty() { frameRenderer.renderDirty = true }
      }
    )
  }

  val touchHandler: RenderSceneTouchHandler by lazy {
    RenderSceneTouchHandler(
      object : RenderSceneTouchHandler.Host {
        override val context: Context get() = host.context
        override val projectionMode: String get() = host.projectionMode
        override var nativeOrbitCameraActive: Boolean
          get() = cameraController.nativeOrbitCameraActive
          set(value) { cameraController.nativeOrbitCameraActive = value }
        override val selectionOverlay: NativeSelectionOverlay get() = host.selectionOverlay
        override val displayDensity: Float get() = host.resources.displayMetrics.density
        override val movePreviewElementId: Long? get() = authoringPresenter.movePreviewElementId
        override val filamentView: View? get() = host.filamentView
        override val nativeBimCache: NativeBimCacheBridge.NativeBimCache? get() = host.nativeBimCache
        override val overriddenRenderableIds: Set<Long> get() = host.renderables.keys
        override val visibleKinds: Set<String> get() = host.visibleKinds
        override val activeDiscipline: String get() = host.activeDiscipline
        override val orbitProjectionStyle: String get() = host.orbitProjectionStyle
        override val selectedElementIds: Set<Long> get() = authoringPresenter.selectedElementIds
        override val surfaceWidth: Int get() = host.width
        override val surfaceHeight: Int get() = host.height
        override fun toFilamentPoint(point: ScenePoint): ScenePoint = RenderSceneGeometryUtils.toFilamentPoint(point)

        override var orbitCenter: ScenePoint
          get() = host.orbitCenter
          set(value) { host.orbitCenter = value }
        override var orbitYawRadians: Double
          get() = host.orbitYawRadians
          set(value) { host.orbitYawRadians = value }
        override var orbitPitchRadians: Double
          get() = host.orbitPitchRadians
          set(value) { host.orbitPitchRadians = value }
        override var orbitDistance: Double
          get() = host.orbitDistance
          set(value) { host.orbitDistance = value }
        override var topDownZoom: Double
          get() = host.topDownZoom
          set(value) { host.topDownZoom = value }

        override fun isPlanarProjection(): Boolean = cameraController.isPlanarProjection(host.projectionMode)
        override fun minimumPlanarOrbitDistance(): Double = cameraController.minimumPlanarOrbitDistance()
        override fun minimumOrbitDistance(): Double = cameraController.minimumOrbitDistance()
        override fun panOrbitCamera(focusDx: Float, focusDy: Float) = cameraController.panOrbitCamera(focusDx, focusDy)
        override fun panPlanarCamera(dx: Float, dy: Float) = cameraController.panPlanarCamera(dx, dy)
        override fun configureCameraProjection() = cameraController.configureCameraProjection()
        override fun updateOrbitCamera() = cameraController.updateOrbitCamera()
        override fun syncVisualOverlay() = cameraController.syncVisualOverlay()
        override fun requestRender(durationMs: Long) = frameRenderer.requestRender(durationMs)
        override fun invalidate() = host.invalidate()
        override fun updateStatus(customMessage: String?) = diagnosticsPresenter.updateStatus(customMessage)
        override fun moveSectionHandle(handle: String, delta: Double) = clipController.moveSectionHandle(handle, delta)
        override fun onObjectTapped(elementId: Long?) = host.onObjectTapped(elementId)
        override fun requestDisallowInterceptTouchEvent(disallow: Boolean) {
          host.parent?.requestDisallowInterceptTouchEvent(disallow)
        }
        override fun markRenderDirty() { frameRenderer.renderDirty = true }
        override fun markCameraDirty() { frameRenderer.cameraDirty = true }
        override fun pauseShadowsDuringInteraction() = host.pauseShadowsDuringInteraction()
        override fun scheduleShadowResume() = host.scheduleShadowResume()
        override fun emitLiveCameraStateIfNeeded(force: Boolean) = cameraController.emitLiveCameraStateIfNeeded(force)
      }
    )
  }

  val cameraController: RenderSceneCameraController by lazy {
    RenderSceneCameraController(
      object : RenderSceneCameraController.Host {
        override val camera: Camera? get() = host.camera
        override val projectionMode: String get() = host.projectionMode
        override val orbitProjectionStyle: String get() = host.orbitProjectionStyle
        override val surfaceWidth: Int get() = host.renderSurface.width
        override val surfaceHeight: Int get() = host.renderSurface.height
        override val aspectRatio: Double get() = RenderSceneCameraMath.aspectRatio(host.renderSurface.width, host.renderSurface.height)
        override val sceneBounds: SceneBounds get() = host.sceneMetrics.bounds
        override val sceneObjectCount: Int get() = host.currentScene?.objects?.size ?: 0
        override val clipVolume: ClipVolumeState get() = host.clipVolume
        override val selectionOverlay: NativeSelectionOverlay get() = host.selectionOverlay
        override val isDisposed: Boolean get() = host.disposed
        override val isInteracting: Boolean get() = touchHandler.isInteracting
        override val hasNativeBimCache: Boolean get() = host.nativeBimCache != null

        override fun postDelayed(runnable: Runnable, delayMs: Long): Boolean =
          host.postDelayed(runnable, delayMs)
        override fun onCameraChanged(cameraMap: Map<String, Any?>) =
          host.onCameraChanged(cameraMap)
        override fun syncVisibility() = batchController.syncVisibility()
        override fun scheduleNativeBimCacheReprioritization() =
          streamer.scheduleNativeBimCacheReprioritization()
        override fun rebuildNativeBimCacheEdgeBatches() =
          viewportController.rebuildNativeBimCacheEdgeBatches()
        override fun rebuildEdgeBatchesForProjection() =
          batchController.rebuildEdgeBatchesForProjection()
        override fun requestRender(durationMs: Long) =
          frameRenderer.requestRender(durationMs)
      }
    )
  }

  val cachePresenter: RenderSceneCachePresenter by lazy {
    RenderSceneCachePresenter(
      object : RenderSceneCachePresenter.Host {
        override val disposed: Boolean get() = host.disposed
        override var nativeBimCache: NativeBimCacheBridge.NativeBimCache?
          get() = host.nativeBimCache
          set(value) { host.nativeBimCache = value }
        override var nativeCacheLoadRevision: Long
          get() = host.nativeCacheLoadRevision
          set(value) { host.nativeCacheLoadRevision = value }
        override var nativeCacheFullBounds: SceneBounds?
          get() = host.nativeCacheFullBounds
          set(value) { host.nativeCacheFullBounds = value }
        override var currentScene: SceneState?
          get() = host.currentScene
          set(value) { host.currentScene = value }
        override var currentSceneFingerprint: Long?
          get() = host.currentSceneFingerprint
          set(value) { host.currentSceneFingerprint = value }
        override var compatibilityScene: SceneState?
          get() = host.compatibilityScene
          set(value) { host.compatibilityScene = value }
        override var statusMessage: String
          get() = host.statusMessage
          set(value) { host.statusMessage = value }
        override val displayStyle: String get() = host.displayStyle
        override val projectionMode: String get() = host.projectionMode
        override val sceneMetrics: FilamentSceneMetrics get() = host.sceneMetrics
        override val renderables: Map<Long, FilamentRenderableEntry> get() = host.renderables
        override val faceBatches: List<FaceBatchEntry> get() = host.faceBatches
        override val instanceFaceGroups: List<InstanceFaceGroupEntry> get() = host.instanceFaceGroups
        override val edgeBatches: List<EdgeBatchEntry> get() = host.edgeBatches
        override val selectionOverlay: NativeSelectionOverlay get() = host.selectionOverlay
        override val nativeCacheStreamer: RenderSceneNativeCacheStreamer get() = streamer
        override var rendererBenchmark: RendererBenchmarkRun?
          get() = host.rendererBenchmark
          set(value) { host.rendererBenchmark = value }

        override fun post(action: Runnable): Boolean = host.post(action)
        override fun invalidate() = host.invalidate()
        override fun requestRender(keepAliveMs: Long) = frameRenderer.requestRender(keepAliveMs)
        override fun updateStatus(customMessage: String?) = diagnosticsPresenter.updateStatus(customMessage)
        override fun updateMetrics() = diagnosticsPresenter.updateMetrics()
        override fun fitCamera() = host.fitCamera()
        override fun rebuildScene() = batchController.rebuildScene()
        override fun syncVisibility() = batchController.syncVisibility()
        override fun refreshTintState() = batchController.refreshTintState()
        override fun refreshNativeCacheVisibility() = streamer.refreshNativeCacheVisibility()
        override fun configureCameraProjection() = cameraController.configureCameraProjection()
        override fun updateOrbitCamera() = cameraController.updateOrbitCamera()
        override fun resetClipVolumeState() = clipController.resetClipVolumeState()
        override fun resetNativeCacheEdgeBudget(cache: NativeBimCacheBridge.NativeBimCache?) =
          streamer.resetNativeCacheEdgeBudget(cache)
        override fun toVisualObject(objectData: SceneObject): NativeVisualObject =
          host.toVisualObject(objectData)
      }
    )
  }

  val benchmarkController: RenderSceneBenchmarkController by lazy {
    RenderSceneBenchmarkController(
      object : RenderSceneBenchmarkController.Host {
        override var rendererBenchmark: RendererBenchmarkRun?
          get() = host.rendererBenchmark
          set(value) { host.rendererBenchmark = value }
        override var compatibilityScene: SceneState?
          get() = host.compatibilityScene
          set(value) { host.compatibilityScene = value }
        override var currentScene: SceneState?
          get() = host.currentScene
          set(value) { host.currentScene = value }
        override var currentSceneFingerprint: Long?
          get() = host.currentSceneFingerprint
          set(value) { host.currentSceneFingerprint = value }
        override var nativeCacheLoadRevision: Long
          get() = host.nativeCacheLoadRevision
          set(value) { host.nativeCacheLoadRevision = value }
        override var orbitYawRadians: Double
          get() = host.orbitYawRadians
          set(value) { host.orbitYawRadians = value }
        override var orbitPitchRadians: Double
          get() = host.orbitPitchRadians
          set(value) { host.orbitPitchRadians = value }
        override var orbitDistance: Double
          get() = host.orbitDistance
          set(value) { host.orbitDistance = value }
        override var orbitCenter: ScenePoint
          get() = host.orbitCenter
          set(value) { host.orbitCenter = value }
        override var renderDirty: Boolean
          get() = frameRenderer.renderDirty
          set(value) { frameRenderer.renderDirty = value }
        override val nativeBimCache: NativeBimCacheBridge.NativeBimCache? get() = host.nativeBimCache
        override val sceneMetrics: FilamentSceneMetrics get() = host.sceneMetrics
        override val powerManager: PowerManager? get() = host.powerManager
        override val renderables: Map<Long, FilamentRenderableEntry> get() = host.renderables
        override val faceBatches: List<FaceBatchEntry> get() = host.faceBatches
        override val instanceFaceGroups: List<InstanceFaceGroupEntry> get() = host.instanceFaceGroups
        override val edgeBatches: List<EdgeBatchEntry> get() = host.edgeBatches
        override val nativeCacheResidentChunks: Set<Int> get() = streamer.nativeCacheResidentChunks
        override val selectionOverlay: NativeSelectionOverlay get() = host.selectionOverlay

        override fun post(action: Runnable): Boolean = host.post(action)
        override fun postDelayed(action: Runnable, delayMillis: Long): Boolean = host.postDelayed(action, delayMillis)
        override fun removeCallbacks(action: Runnable): Boolean = host.removeCallbacks(action)
        override fun requestRender(keepAliveMs: Long) = frameRenderer.requestRender(keepAliveMs)
        override fun postInvalidateOnAnimation() = host.renderSurface.postInvalidateOnAnimation()
        override fun closeNativeBimCache() = host.closeNativeBimCache()
        override fun resetClipVolumeState() = clipController.resetClipVolumeState()
        override fun sceneFingerprint(scene: SceneState): Long = objectLoader.sceneFingerprint(scene)
        override fun rebuildScene() = batchController.rebuildScene()
        override fun toVisualObject(objectData: SceneObject): NativeVisualObject = host.toVisualObject(objectData)
        override fun syncVisibility() = batchController.syncVisibility()
        override fun refreshTintState() = batchController.refreshTintState()
        override fun fitCamera() = host.fitCamera()
        override fun loadNativeBimCache(cachePath: String, sourceIfcPath: String) =
          cachePresenter.loadNativeBimCache(cachePath, sourceIfcPath)
        override fun configureCameraProjection() = cameraController.configureCameraProjection()
        override fun updateOrbitCamera() = cameraController.updateOrbitCamera()
      }
    )
  }

  val authoringPresenter: RenderSceneAuthoringPresenter by lazy {
    RenderSceneAuthoringPresenter(
      object : RenderSceneAuthoringPresenter.Host {
        override val engine: Engine? get() = host.engine
        override val sceneMetrics: FilamentSceneMetrics get() = host.sceneMetrics
        override val selectionOverlay: NativeSelectionOverlay get() = host.selectionOverlay
        override val renderables: Map<Long, FilamentRenderableEntry> get() = host.renderables
        override val projectionMode: String get() = host.projectionMode
        override val density: Float get() = host.resources.displayMetrics.density
        override var orbitCenter: ScenePoint
          get() = host.orbitCenter
          set(value) { host.orbitCenter = value }
        override var nativeOrbitCameraActive: Boolean
          get() = cameraController.nativeOrbitCameraActive
          set(value) { cameraController.nativeOrbitCameraActive = value }
        override var renderDirty: Boolean
          get() = frameRenderer.renderDirty
          set(value) { frameRenderer.renderDirty = value }

        override fun refreshSelectionTintState() = batchController.refreshSelectionTintState()
        override fun updateStatus(customMessage: String?) = diagnosticsPresenter.updateStatus(customMessage)
        override fun invalidate() = host.invalidate()
        override fun updateOrbitCamera() = cameraController.updateOrbitCamera()
        override fun requestRender(keepAliveMs: Long) = frameRenderer.requestRender(keepAliveMs)
        override fun isFamilyPlanObject(elementId: Long?): Boolean = batchController.isFamilyPlanObject(elementId)
        override fun toFilamentPoint(point: ScenePoint): ScenePoint = RenderSceneGeometryUtils.toFilamentPoint(point)
      }
    )
  }

  val clipController: RenderSceneClipController by lazy {
    RenderSceneClipController(
      object : RenderSceneClipController.Host {
        override val engine: Engine? get() = host.engine
        override val scene: Scene? get() = host.scene
        override val filamentView: View? get() = host.filamentView
        override val selectionOverlay: NativeSelectionOverlay get() = host.selectionOverlay
        override val renderables: Map<Long, FilamentRenderableEntry> get() = host.renderables
        override val faceBatches: List<FaceBatchEntry> get() = host.faceBatches
        override val instanceFaceGroups: List<InstanceFaceGroupEntry> get() = host.instanceFaceGroups
        override val edgeBatches: List<EdgeBatchEntry> get() = host.edgeBatches
        override val gridBatch: GridBatchEntry? get() = host.gridBatch
        override val currentScene: SceneState? get() = host.currentScene
        override val materialBuilderReady: Boolean get() = host.materialBuilderReady
        override val shadowsEnabled: Boolean get() = host.shadowsEnabled
        override val sectionCutFillColor: String get() = host.sectionCutFillColor
        override fun sectionCutCapRgba(): FloatArray = host.sectionCutCapRgba()
        override val groundReceiver: GroundReceiverEntry? get() = host.groundReceiver
        override val sceneMetrics: FilamentSceneMetrics get() = host.sceneMetrics
        override var projectionMode: String
          get() = host.projectionMode
          set(value) { host.projectionMode = value }
        override var orbitYawRadians: Double
          get() = host.orbitYawRadians
          set(value) { host.orbitYawRadians = value }
        override var orbitPitchRadians: Double
          get() = host.orbitPitchRadians
          set(value) { host.orbitPitchRadians = value }
        override var interactiveUntilMs: Long
          get() = frameRenderer.interactiveUntilMs
          set(value) { frameRenderer.interactiveUntilMs = value }

        override fun realShadowVisible(mode: String): Boolean = lightingManager.realShadowVisible(mode)
        override fun applyDisplayLightingPreset() = lightingManager.applyDisplayLightingPreset()
        override fun updateSunLightDirection(mode: String) = lightingManager.updateSunLightDirection(mode)
        override fun syncEntityShadows(shadowsActive: Boolean) = viewportController.syncEntityShadows(shadowsActive)
        override fun syncAmbientOcclusionForProjection(mode: String) = viewportController.syncAmbientOcclusionForProjection(mode)
        override fun supportsFilamentShadows(mode: String): Boolean = lightingManager.supportsFilamentShadows(mode)
        override fun createGroundReceiver(engine: Engine, scene: Scene, sceneState: SceneState) =
          batchController.createGroundReceiver(engine, scene, sceneState)
        override fun configureCameraProjection() = cameraController.configureCameraProjection()
        override fun updateOrbitCamera() = cameraController.updateOrbitCamera()
        override fun syncVisualOverlay() = cameraController.syncVisualOverlay()
        override fun fitCameraToSectionBox() = host.fitCameraToSectionBox()
        override fun fitCameraToSectionView() = host.fitCameraToSectionView()
        override fun rebuildScene() = batchController.rebuildScene()
        override fun syncVisibility() = batchController.syncVisibility()
        override fun refreshTintState() = batchController.refreshTintState()
        override fun invalidate() = host.invalidate()
        override fun requestRender(keepAliveMs: Long) = frameRenderer.requestRender(keepAliveMs)
        override fun toFilamentPoint(point: ScenePoint): ScenePoint = RenderSceneGeometryUtils.toFilamentPoint(point)
        override fun fromFilamentPoint(point: ScenePoint): ScenePoint = RenderSceneGeometryUtils.fromFilamentPoint(point)
      }
    )
  }

  val viewportController: RenderSceneViewportController by lazy {
    RenderSceneViewportController(
      object : RenderSceneViewportController.Host {
        override val engine: Engine? get() = host.engine
        override val scene: Scene? get() = host.scene
        override val filamentView: View? get() = host.filamentView
        override val renderer: Renderer? get() = host.renderer
        override val selectionOverlay: NativeSelectionOverlay get() = host.selectionOverlay
        override val currentScene: SceneState? get() = host.currentScene
        override val nativeBimCache: NativeBimCacheBridge.NativeBimCache? get() = host.nativeBimCache
        override val sceneMetrics: FilamentSceneMetrics get() = host.sceneMetrics
        override val materialBuilderReady: Boolean get() = host.materialBuilderReady
        override val materials: RenderSceneMaterialBundle? get() = host.materials
        override val fallbackMaterial: Material? get() = host.material
        override val hdriSkybox: Skybox? get() = lightingManager.hdriSkybox
        override val groundReceiver: GroundReceiverEntry? get() = host.groundReceiver
        override val gridBatch: GridBatchEntry? get() = host.gridBatch
        override val renderables: Map<Long, FilamentRenderableEntry> get() = host.renderables
        override val faceBatches: List<FaceBatchEntry> get() = host.faceBatches
        override val instanceFaceGroups: List<InstanceFaceGroupEntry> get() = host.instanceFaceGroups
        override val edgeBatches: List<EdgeBatchEntry> get() = host.edgeBatches
        override val nativeCacheResidentChunks: Set<Int> get() = streamer.nativeCacheResidentChunks

        override var projectionMode: String
          get() = host.projectionMode
          set(value) { host.projectionMode = value }
        override var orbitProjectionStyle: String
          get() = host.orbitProjectionStyle
          set(value) { host.orbitProjectionStyle = value }
        override var displayStyle: String
          get() = host.displayStyle
          set(value) { host.displayStyle = value }
        override var activeDiscipline: String
          get() = host.activeDiscipline
          set(value) { host.activeDiscipline = value }
        override var viewportTheme: String
          get() = host.viewportTheme
          set(value) { host.viewportTheme = value }
        override var shadowsEnabled: Boolean
          get() = host.shadowsEnabled
          set(value) { host.shadowsEnabled = value }
        override var ambientOcclusionEnabled: Boolean
          get() = host.ambientOcclusionEnabled
          set(value) { host.ambientOcclusionEnabled = value }
        override var cameraFovDegrees: Double
          get() = cameraController.cameraFovDegrees
          set(value) { cameraController.cameraFovDegrees = value }
        override var activeLevelId: Long?
          get() = host.activeLevelId
          set(value) { host.activeLevelId = value }
        override val visibleKinds: MutableSet<String> get() = host.visibleKinds
        override var nativeOrbitCameraActive: Boolean
          get() = cameraController.nativeOrbitCameraActive
          set(value) { cameraController.nativeOrbitCameraActive = value }
        override var colorSkybox: Skybox?
          get() = host.colorSkybox
          set(value) { host.colorSkybox = value }
        override var skybox: Skybox?
          get() = host.skybox
          set(value) { host.skybox = value }
        override var orbitCenter: ScenePoint
          get() = host.orbitCenter
          set(value) { host.orbitCenter = value }
        override var topDownZoom: Double
          get() = host.topDownZoom
          set(value) { host.topDownZoom = value }
        override var orbitDistance: Double
          get() = host.orbitDistance
          set(value) { host.orbitDistance = value }
        override var orbitYawRadians: Double
          get() = host.orbitYawRadians
          set(value) { host.orbitYawRadians = value }
        override var orbitPitchRadians: Double
          get() = host.orbitPitchRadians
          set(value) { host.orbitPitchRadians = value }
        override var edgeGeometryPixelsPerMeter: Double
          get() = host.edgeGeometryPixelsPerMeter
          set(value) { host.edgeGeometryPixelsPerMeter = value }
        override var edgeGeometryScaleRefreshPending: Boolean
          get() = cameraController.edgeGeometryScaleRefreshPending
          set(value) { cameraController.edgeGeometryScaleRefreshPending = value }
        override var edgeLineStyle: String
          get() = host.edgeLineStyle
          set(value) { host.edgeLineStyle = value }
        override var edgeLineWidth: Float
          get() = host.edgeLineWidth
          set(value) { host.edgeLineWidth = value }
        override var sectionCutFillColor: String
          get() = host.sectionCutFillColor
          set(value) { host.sectionCutFillColor = value }
        override var sectionCutEdgeWidth: Float
          get() = host.sectionCutEdgeWidth
          set(value) { host.sectionCutEdgeWidth = value }
        override var edgeLineColorMode: String
          get() = host.edgeLineColorMode
          set(value) { host.edgeLineColorMode = value }
        override fun viewportEdgeColor(): FloatArray = host.viewportEdgeColor()
        override fun sectionCutCapRgba(): FloatArray = host.sectionCutCapRgba()
        override var renderDirty: Boolean
          get() = frameRenderer.renderDirty
          set(value) { frameRenderer.renderDirty = value }

        override fun realShadowVisible(mode: String): Boolean = lightingManager.realShadowVisible(mode)
        override fun supportsFilamentShadows(mode: String): Boolean = lightingManager.supportsFilamentShadows(mode)
        override fun applyDisplayLightingPreset() = lightingManager.applyDisplayLightingPreset()
        override fun updateSunLightDirection(mode: String) = lightingManager.updateSunLightDirection(mode)
        override fun updateSunSettings(
          azimuthDegrees: Double?,
          altitudeDegrees: Double?,
          intensity: Double?,
          softness: String?,
          sunCutThrough: Boolean?,
          ambientIntensity: Double?,
        ): Boolean =
          lightingManager.updateSunSettings(
            azimuthDegrees,
            altitudeDegrees,
            intensity,
            softness,
            sunCutThrough,
            ambientIntensity,
          )
        override fun updateShadowRange() = lightingManager.updateShadowRange(
          if (host.sectionBoxEnabled) SceneBounds(host.sectionBoxMin, host.sectionBoxMax)
          else host.sceneMetrics.bounds,
        )
        override fun createGroundReceiver(engine: Engine, scene: Scene, sceneState: SceneState) =
          batchController.createGroundReceiver(engine, scene, sceneState)
        override fun destroyGroundReceiver(engine: Engine, scene: Scene) =
          batchController.destroyGroundReceiver(engine, scene)
        override fun createGridBatch(engine: Engine, scene: Scene, sceneState: SceneState) =
          batchController.createGridBatch(engine, scene, sceneState)
        override fun destroyGridBatch(engine: Engine?, scene: Scene?) =
          batchController.destroyGridBatch(engine, scene)
        override fun rebuildScene() = batchController.rebuildScene()
        override fun rebuildEdgeBatchesForProjection() = batchController.rebuildEdgeBatchesForProjection()
        override fun syncVisibility() = batchController.syncVisibility()
        override fun refreshTintState() = batchController.refreshTintState()
        override fun toVisualObject(objectData: SceneObject): NativeVisualObject = host.toVisualObject(objectData)
        override fun refreshNativeCacheVisibility() = host.refreshNativeCacheVisibility()
        override fun fitCamera() = host.fitCamera()
        override fun resetCameraOrientationForProjection() = cameraController.resetCameraOrientationForProjection()
        override fun configureCameraProjection() = cameraController.configureCameraProjection()
        override fun updateOrbitCamera() = cameraController.updateOrbitCamera()
        override fun syncVisualOverlay() = cameraController.syncVisualOverlay()
        override fun requestRender(keepAliveMs: Long) = frameRenderer.requestRender(keepAliveMs)
        override fun updateStatus(customMessage: String?) = diagnosticsPresenter.updateStatus(customMessage)
        override fun invalidate() = host.invalidate()
        override fun setBackgroundColor(color: Int) = host.setBackgroundColor(color)
        override fun isPlanarProjection(mode: String): Boolean = cameraController.isPlanarProjection(mode)
        override fun minimumPlanarOrbitDistance(): Double = cameraController.minimumPlanarOrbitDistance()
        override fun minimumOrbitDistance(): Double = cameraController.minimumOrbitDistance()
        override fun currentIsometricPixelsPerMeter(): Double? = cameraController.currentIsometricPixelsPerMeter()
        override fun resetNativeCacheEdgeBudget(cache: NativeBimCacheBridge.NativeBimCache?) =
          host.resetNativeCacheEdgeBudget(cache)
        override fun destroyEdgeBatches(engine: Engine, scene: Scene?) =
          batchController.destroyEdgeBatches(engine, scene)
        override fun createEdgeBatches(engine: Engine, scene: Scene, edgeChunks: Map<EdgeBatchKey, List<GeometryData>>) =
          batchController.createEdgeBatches(engine, scene, edgeChunks)
        override fun updateMetrics() = diagnosticsPresenter.updateMetrics()
        override fun nativeCacheEdgeGeometry(chunk: NativeBimCacheChunk): GeometryData? =
          host.nativeCacheEdgeGeometry(chunk)
        override fun materialForObject(objectData: SceneObject, fallback: Material): Material =
          host.materialForObject(objectData, fallback)
        override fun applySectionBoxState(instance: MaterialInstance) =
          host.applySectionBoxState(instance)
        override fun applyDisplayStyle(instance: MaterialInstance) =
          RenderSceneStyle.applyDisplayStyle(instance, host.displayStyle)
        override fun applyWallSurfaceKind(instance: MaterialInstance, objectData: SceneObject) =
          RenderSceneStyle.applyWallSurfaceKind(instance, objectData)
        override fun applyFloorSurfaceKind(instance: MaterialInstance, objectData: SceneObject) =
          RenderSceneStyle.applyFloorSurfaceKind(instance, objectData)
        override fun toFilamentPoint(point: ScenePoint): ScenePoint = RenderSceneGeometryUtils.toFilamentPoint(point)
      }
    )
  }

  val batchController: RenderSceneBatchController by lazy {
    RenderSceneBatchController(
      object : RenderSceneBatchController.Host {
        override val engine: Engine? get() = host.engine
        override val scene: Scene? get() = host.scene
        override val filamentView: View? get() = host.filamentView
        override val materials: RenderSceneMaterialBundle? get() = host.materials
        override val material: Material? get() = host.material
        override val planEdgeMaterial: Material? get() = host.planEdgeMaterial
        override val edgeMaterial: Material? get() = host.edgeMaterial
        override val groundMaterial: Material? get() = host.groundMaterial
        override val gridMaterial: Material? get() = host.gridMaterial
        override val shadowMaterial: Material? get() = host.shadowMaterial
        override val solidWindowGlassMaterial: Material? get() = host.solidWindowGlassMaterial
        override val solidWallGlassMaterial: Material? get() = host.solidWallGlassMaterial
        override val windowGlassMaterial: Material? get() = host.windowGlassMaterial
        override val wallGlassMaterial: Material? get() = host.wallGlassMaterial
        override val solidWindowMaterial: Material? get() = host.solidWindowMaterial
        override val windowMaterial: Material? get() = host.windowMaterial
        override val materialBuilderReady: Boolean get() = host.materialBuilderReady
        override var currentScene: SceneState?
          get() = host.currentScene
          set(value) { host.currentScene = value }
        override var compatibilityScene: SceneState?
          get() = host.compatibilityScene
          set(value) { host.compatibilityScene = value }
        override var currentSceneFingerprint: Long?
          get() = host.currentSceneFingerprint
          set(value) { host.currentSceneFingerprint = value }
        override val nativeBimCache: NativeBimCacheBridge.NativeBimCache? get() = host.nativeBimCache
        override val selectionOverlay: NativeSelectionOverlay get() = host.selectionOverlay
        override val sceneMetrics: FilamentSceneMetrics get() = host.sceneMetrics

        override var projectionMode: String
          get() = host.projectionMode
          set(value) { host.projectionMode = value }
        override var displayStyle: String
          get() = host.displayStyle
          set(value) { host.displayStyle = value }
        override var activeDiscipline: String
          get() = host.activeDiscipline
          set(value) { host.activeDiscipline = value }
        override val edgeLineStyle: String get() = host.edgeLineStyle
        override val viewportTheme: String get() = host.viewportTheme
        override val activeLevelId: Long? get() = host.activeLevelId
        override val visibleKinds: MutableSet<String> get() = host.visibleKinds
        override val shadowsEnabled: Boolean get() = host.shadowsEnabled
        override val isInteracting: Boolean get() = host.touching || host.multiTouching || host.orbitInertiaActive
        override val orbitDistance: Double get() = host.orbitDistance
        override val orbitCenter: ScenePoint get() = host.orbitCenter
        override val clipVolume: ClipVolumeState get() = host.clipVolume
        override val clipPlanes: List<ClipPlane> get() = host.clipPlanes
        override val edgeLineWidth: Float get() = host.edgeLineWidth
        override val sectionCutFillColor: String get() = host.sectionCutFillColor
        override val sectionCutEdgeWidth: Float get() = host.sectionCutEdgeWidth
        override fun sectionCutCapRgba(): FloatArray = host.sectionCutCapRgba()
        override val isometricCurvedWallEdgeVisible: Boolean get() = host.isometricCurvedWallEdgeVisible
        override val renderables: MutableMap<Long, FilamentRenderableEntry> get() = host.renderables
        override val faceBatches: MutableList<FaceBatchEntry> get() = host.faceBatches
        override val instanceFaceGroups: MutableList<InstanceFaceGroupEntry> get() = host.instanceFaceGroups
        override val edgeBatches: MutableList<EdgeBatchEntry> get() = host.edgeBatches
        override val attachedEntities: MutableSet<Int> get() = host.attachedEntities
        override var gridBatch: GridBatchEntry?
          get() = host.gridBatch
          set(value) { host.gridBatch = value }
        override var groundReceiver: GroundReceiverEntry?
          get() = host.groundReceiver
          set(value) { host.groundReceiver = value }
        override var staticShadowBatch: StaticShadowBatchEntry?
          get() = host.staticShadowBatch
          set(value) { host.staticShadowBatch = value }
        override val selectedElementId: Long? get() = authoringPresenter.selectedElementId
        override val selectedElementIds: Set<Long> get() = authoringPresenter.selectedElementIds
        override val highlightedElementId: Long? get() = authoringPresenter.highlightedElementId
        override val edgeGeometryCache: MutableMap<Long, CachedEdgeGeometry> get() = host.edgeGeometryCache
        override val visualObjectCache: MutableMap<Long, CachedVisualObject> get() = host.visualObjectCache
        override var importedMeshEdgeBudgetRemaining: Int
          get() = host.importedMeshEdgeBudgetRemaining
          set(value) { host.importedMeshEdgeBudgetRemaining = value }
        override var edgeGeometryPixelsPerMeter: Double
          get() = host.edgeGeometryPixelsPerMeter
          set(value) { host.edgeGeometryPixelsPerMeter = value }
        override var edgeGeometryScaleRefreshPending: Boolean
          get() = cameraController.edgeGeometryScaleRefreshPending
          set(value) { cameraController.edgeGeometryScaleRefreshPending = value }
        override var instanceGroupingEnabled: Boolean
          get() = host.instanceGroupingEnabled
          set(value) { host.instanceGroupingEnabled = value }
        override var renderDirty: Boolean
          get() = frameRenderer.renderDirty
          set(value) { frameRenderer.renderDirty = value }
        override var statusMessage: String
          get() = host.statusMessage
          set(value) { host.statusMessage = value }

        override fun buildRuntimeMaterial(): Boolean = host.buildRuntimeMaterial()
        override fun rebuildNativeBimCacheScene(engine: Engine, scene: Scene, cache: NativeBimCacheBridge.NativeBimCache, material: Material) =
          host.rebuildNativeBimCacheScene(engine, scene, cache, material)
        override fun currentIsometricPixelsPerMeter(): Double? = cameraController.currentIsometricPixelsPerMeter()
        override fun supportsFilamentShadows(mode: String): Boolean = lightingManager.supportsFilamentShadows(mode)
        override fun realShadowVisible(mode: String): Boolean = lightingManager.realShadowVisible(mode)
        override fun applySectionBoxState(instance: MaterialInstance) = host.applySectionBoxState(instance)
        override fun applyDisplayStyle(instance: MaterialInstance) =
          RenderSceneStyle.applyDisplayStyle(instance, host.displayStyle)
        override fun applyEdgeParams(instance: MaterialInstance) = host.applyEdgeParams(instance)
        override fun applyWallSurfaceKind(instance: MaterialInstance, objectData: SceneObject) =
          RenderSceneStyle.applyWallSurfaceKind(instance, objectData)
        override fun applyFloorSurfaceKind(instance: MaterialInstance, objectData: SceneObject) =
          RenderSceneStyle.applyFloorSurfaceKind(instance, objectData)
        override fun viewportEdgeColor(): FloatArray = host.viewportEdgeColor()
        override fun viewportGridColor(): FloatArray = host.viewportGridColor()
        override fun viewportGroundColor(): FloatArray = host.viewportGroundColor()
        override fun displayBaseColor(objectData: SceneObject): FloatArray =
          RenderSceneStyle.displayBaseColor(objectData, host.displayStyle, host.viewportTheme)
        override fun toVisualObject(objectData: SceneObject): NativeVisualObject = host.toVisualObject(objectData)
        override fun objectGeometry(objectData: SceneObject): GeometryData? =
          RenderSceneGeometryUtils.objectGeometry(
            objectData = objectData,
            clipPlanes = host.clipPlanes,
            onInvalidFacesSkipped = { count ->
              Log.w(TAG, "Skipped $count invalid IFC faces for ${objectData.elementId ?: "unassigned"}.")
            },
          )
        override fun edgeGeometryFor(objectData: SceneObject, geometry: GeometryData?, wallJunctionElevations: List<Double>): GeometryData? =
          host.edgeGeometryFor(objectData, geometry, wallJunctionElevations)
        override fun nativeCacheBatchVisible(mask: Long, levelId: Long?): Boolean =
          host.nativeCacheBatchVisible(mask, levelId)
        override fun nativeCacheChunkVisible(chunk: NativeBimCacheChunk): Boolean =
          host.nativeCacheChunkVisible(chunk)
        override fun transformBounds(bounds: SceneBounds): SceneBounds = host.transformBounds(bounds)
        override fun updateMetrics() = diagnosticsPresenter.updateMetrics()
        override fun updateStatus(customMessage: String?) = diagnosticsPresenter.updateStatus(customMessage)
        override fun requestRender(keepAliveMs: Long) = frameRenderer.requestRender(keepAliveMs)
        override fun invalidate() = host.invalidate()
      }
    )
  }

  val objectLoader: RenderSceneObjectLoader by lazy {
    RenderSceneObjectLoader(
      object : RenderSceneObjectLoader.Host {
        override val selectionOverlay: NativeSelectionOverlay get() = host.selectionOverlay
        override val nativeBimCache: NativeBimCacheBridge.NativeBimCache? get() = host.nativeBimCache
        override val nativeCacheFullBounds: SceneBounds? get() = host.nativeCacheFullBounds
        override val sceneMetrics: FilamentSceneMetrics get() = host.sceneMetrics
        override val filamentView: View? get() = host.filamentView
        override val gridBatch: GridBatchEntry? get() = host.gridBatch
        override val engine: Engine? get() = host.engine
        override val scene: Scene? get() = host.scene
        override val displayStyle: String get() = host.displayStyle
        override val edgeGeometryCache: MutableMap<Long, CachedEdgeGeometry> get() = host.edgeGeometryCache
        override val visualObjectCache: MutableMap<Long, CachedVisualObject> get() = host.visualObjectCache
        override val benchmarkTickRunnable: Runnable get() = benchmarkController.benchmarkTick
        override val clipVolumeMode: ClipVolumeMode get() = host.clipVolume.mode

        override var movePreviewElementId: Long?
          get() = authoringPresenter.movePreviewElementId
          set(value) { authoringPresenter.movePreviewElementId = value }
        override var movePreviewDelta: ScenePoint
          get() = authoringPresenter.movePreviewDelta
          set(value) { authoringPresenter.movePreviewDelta = value }
        override var projectionMode: String
          get() = host.projectionMode
          set(value) { host.projectionMode = value }
        override var nativeOrbitCameraActive: Boolean
          get() = cameraController.nativeOrbitCameraActive
          set(value) { cameraController.nativeOrbitCameraActive = value }
        override var nativeCacheLoadRevision: Long
          get() = host.nativeCacheLoadRevision
          set(value) { host.nativeCacheLoadRevision = value }
        override var currentScene: SceneState?
          get() = host.currentScene
          set(value) { host.currentScene = value }
        override var compatibilityScene: SceneState?
          get() = host.compatibilityScene
          set(value) { host.compatibilityScene = value }
        override var currentSceneFingerprint: Long?
          get() = host.currentSceneFingerprint
          set(value) { host.currentSceneFingerprint = value }
        override var statusMessage: String
          get() = host.statusMessage
          set(value) { host.statusMessage = value }
        override var rendererBenchmark: RendererBenchmarkRun?
          get() = host.rendererBenchmark
          set(value) { host.rendererBenchmark = value }

        override fun applyMovePreviewTransform(elementId: Long, delta: ScenePoint) =
          authoringPresenter.applyMovePreviewTransform(elementId, delta)
        override fun hasRetainedSceneGeometry(): Boolean = host.hasRetainedSceneGeometry()
        override fun closeNativeBimCache() = host.closeNativeBimCache()
        override fun markNativePresentationInactive() {
          cachePresenter.nativePresentationActive = false
        }
        override fun nativeCacheSceneState(cache: NativeBimCacheBridge.NativeBimCache): SceneState =
          host.nativeCacheSceneState(cache)
        override fun resetClipVolumeState() = clipController.resetClipVolumeState()
        override fun realShadowVisible(mode: String): Boolean = lightingManager.realShadowVisible(mode)
        override fun updateSunLightDirection(mode: String) = lightingManager.updateSunLightDirection(mode)
        override fun applyDisplayLightingPreset() = lightingManager.applyDisplayLightingPreset()
        override fun destroyGridBatch(engine: Engine?, scene: Scene?) =
          batchController.destroyGridBatch(engine, scene)
        override fun applyFittedCameraParameters(bounds: SceneBounds) = cameraController.applyFittedCameraParameters(bounds)
        override fun applyIncrementalSceneUpdate(previousScene: SceneState?, newScene: SceneState): Int? =
          batchController.applyIncrementalSceneUpdate(previousScene, newScene)
        override fun rebuildScene() = batchController.rebuildScene()
        override fun toVisualObject(objectData: SceneObject): NativeVisualObject = host.toVisualObject(objectData)
        override fun syncVisibility() = batchController.syncVisibility()
        override fun refreshTintState() = batchController.refreshTintState()
        override fun configureCameraProjection() = cameraController.configureCameraProjection()
        override fun updateOrbitCamera() = cameraController.updateOrbitCamera()
        override fun syncVisualOverlay() = cameraController.syncVisualOverlay()
        override fun fitCamera() = host.fitCamera()
        override fun requestRender(keepAliveMs: Long) = frameRenderer.requestRender(keepAliveMs)
        override fun updateMetrics() = diagnosticsPresenter.updateMetrics()
        override fun updateStatus(customMessage: String?) = diagnosticsPresenter.updateStatus(customMessage)
        override fun invalidate() = host.invalidate()
        override fun destroyRenderables() = batchController.destroyRenderables()
        override fun removeCallbacks(runnable: Runnable): Boolean = host.removeCallbacks(runnable)
        override fun clearSelectionState() = authoringPresenter.clearSelectionState()
        override fun unionBounds(first: SceneBounds, second: SceneBounds): SceneBounds =
          RenderSceneGeometryUtils.unionBounds(first, second)
        override fun transformBounds(bounds: SceneBounds): SceneBounds =
          RenderSceneGeometryUtils.transformBounds(bounds)
      }
    )
  }

  val frameRenderer: RenderSceneFrameRenderer by lazy {
    RenderSceneFrameRenderer(
      object : RenderSceneFrameRenderer.Host {
        override val engine: Engine? get() = host.engine
        override val renderer: Renderer? get() = host.renderer
        override val filamentView: View? get() = host.filamentView
        override val renderSurface: SurfaceView get() = host.renderSurface
        override val displayHelper: DisplayHelper get() = host.displayHelper
        override val choreographer: Choreographer get() = host.choreographer
        override val sectionBoxHandler: Handler get() = host.sectionBoxHandler
        override val statusView: TextView get() = host.statusView
        override val disposed: Boolean get() = host.disposed
        override val touching: Boolean get() = touchHandler.touching
        override val orbitInertiaActive: Boolean get() = touchHandler.orbitInertiaActive
        override val rendererBenchmark: RendererBenchmarkRun? get() = host.rendererBenchmark

        override var statusMessage: String
          get() = host.statusMessage
          set(value) { host.statusMessage = value }

        override fun updateOrbitInertia(frameTimeNanos: Long) = touchHandler.updateOrbitInertia(frameTimeNanos)
        override fun driveAutomatedBenchmark(frameTimeNanos: Long) = benchmarkController.driveAutomatedBenchmark(frameTimeNanos)
        override fun recordAutomatedBenchmarkFrame(frameTimeNanos: Long, submitMs: Double) =
          benchmarkController.recordAutomatedBenchmarkFrame(frameTimeNanos, submitMs)
        override fun emitLiveCameraStateIfNeeded() = cameraController.emitLiveCameraStateIfNeeded()
        override fun isPlanarProjection(): Boolean = cameraController.isPlanarProjection(host.projectionMode)
        override fun configureCameraProjection() = cameraController.configureCameraProjection()
        override fun updateOrbitCamera() = cameraController.updateOrbitCamera()
        override fun fitCamera() = host.fitCamera()
        override fun syncVisualOverlay() = cameraController.syncVisualOverlay()
        override fun updateStatus(customMessage: String?) = diagnosticsPresenter.updateStatus(customMessage)
      }
    )
  }

  val diagnosticsPresenter: RenderSceneDiagnostics by lazy {
    RenderSceneDiagnostics(
      object : RenderSceneDiagnostics.Host {
        override val renderables: Map<Long, FilamentRenderableEntry> get() = host.renderables
        override val faceBatches: List<FaceBatchEntry> get() = host.faceBatches
        override val instanceFaceGroups: List<InstanceFaceGroupEntry> get() = host.instanceFaceGroups
        override val edgeBatches: List<EdgeBatchEntry> get() = host.edgeBatches
        override val nativeBimCache: NativeBimCacheBridge.NativeBimCache? get() = host.nativeBimCache
        override val nativeCacheFullBounds: SceneBounds? get() = host.nativeCacheFullBounds
        override val currentScene: SceneState? get() = host.currentScene
        override val selectedElementId: Long? get() = authoringPresenter.selectedElementId
        override val highlightedElementId: Long? get() = authoringPresenter.highlightedElementId
        override val surfaceReady: Boolean get() = frameRenderer.surfaceReady
        override val cpuPercent: Double get() = frameRenderer.cpuPercent
        override val framesPerSecond: Double get() = frameRenderer.framesPerSecond
        override val residentMemoryMb: Double get() = frameRenderer.residentMemoryMb
        override val nativeThreadCount: Int get() = frameRenderer.nativeThreadCount
        override val statusView: TextView get() = host.statusView
        override val nativeCacheResidentChunks: Set<Int> get() = streamer.nativeCacheResidentChunks
        override val nativeCachePendingChunks: Collection<Int> get() = streamer.nativeCachePendingChunks
        override val nativeCacheTargetResidentBytes: Long get() = streamer.nativeCacheTargetResidentBytes
        override val nativeCacheEvictionCount: Long get() = streamer.nativeCacheEvictionCount
        override val engine: Engine? get() = host.engine
        override val filamentView: View? get() = host.filamentView
        override val edgeGeometryCache: Map<Long, CachedEdgeGeometry> get() = host.edgeGeometryCache
        override val material: Material? get() = host.material
        override val swapChainReady: Boolean get() = frameRenderer.swapChain != null
        override val framePosted: Boolean get() = frameRenderer.framePosted
        override val renderDirty: Boolean get() = frameRenderer.renderDirty
        override val beginFrameFailureCount: Long get() = frameRenderer.beginFrameFailureCount
        override val consecutiveBeginFrameFailures: Int get() = frameRenderer.consecutiveBeginFrameFailures
        override val lastRenderedFrameNanos: Long get() = frameRenderer.lastRenderedFrameNanos
        override val lastFrameCallbackElapsedRealtimeMs: Long get() = frameRenderer.lastFrameCallbackElapsedRealtimeMs
        override val renderedFrameCount: Long get() = frameRenderer.renderedFrameCount
        override val powerManager: PowerManager? get() = host.powerManager

        override var sceneMetrics: FilamentSceneMetrics
          get() = host.sceneMetrics
          set(value) { host.sceneMetrics = value }
        override var orbitCenter: ScenePoint
          get() = host.orbitCenter
          set(value) { host.orbitCenter = value }
        override var statusMessage: String
          get() = host.statusMessage
          set(value) { host.statusMessage = value }
      }
    )
  }
}
