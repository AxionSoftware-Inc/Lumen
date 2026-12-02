package com.example.viewer_flutter

import android.util.Log
import com.google.android.filament.Engine
import com.google.android.filament.Scene
import com.google.android.filament.View

/**
 * Handles authoritative RenderScene snapshot loading, scene fingerprinting,
 * compatibility overlay synchronization, and scene clearing.
 */
internal class RenderSceneObjectLoader(
  private val host: Host,
) {
  interface Host {
    val selectionOverlay: NativeSelectionOverlay
    val nativeBimCache: NativeBimCacheBridge.NativeBimCache?
    val nativeCacheFullBounds: SceneBounds?
    val sceneMetrics: FilamentSceneMetrics
    val filamentView: View?
    val gridBatch: GridBatchEntry?
    val engine: Engine?
    val scene: Scene?
    val displayStyle: String
    val edgeGeometryCache: MutableMap<Long, CachedEdgeGeometry>
    val visualObjectCache: MutableMap<Long, CachedVisualObject>
    val benchmarkTickRunnable: Runnable
    val clipVolumeMode: ClipVolumeMode

    var movePreviewElementId: Long?
    var movePreviewDelta: ScenePoint
    var projectionMode: String
    var nativeOrbitCameraActive: Boolean
    var nativeCacheLoadRevision: Long
    var currentScene: SceneState?
    var compatibilityScene: SceneState?
    var currentSceneFingerprint: Long?
    var statusMessage: String
    var rendererBenchmark: RendererBenchmarkRun?

    fun applyMovePreviewTransform(elementId: Long, delta: ScenePoint)
    fun hasRetainedSceneGeometry(): Boolean
    fun closeNativeBimCache()
    fun markNativePresentationInactive()
    fun nativeCacheSceneState(cache: NativeBimCacheBridge.NativeBimCache): SceneState
    fun resetClipVolumeState()
    fun realShadowVisible(mode: String): Boolean
    fun updateSunLightDirection(mode: String)
    fun applyDisplayLightingPreset()
    fun destroyGridBatch(engine: Engine?, scene: Scene?)
    fun applyFittedCameraParameters(bounds: SceneBounds)
    fun applyIncrementalSceneUpdate(previousScene: SceneState?, newScene: SceneState): Int?
    fun rebuildScene()
    fun toVisualObject(objectData: SceneObject): NativeVisualObject
    fun syncVisibility()
    fun refreshTintState()
    fun configureCameraProjection()
    fun updateOrbitCamera()
    fun syncVisualOverlay()
    fun fitCamera()
    fun requestRender(keepAliveMs: Long = 0L)
    fun updateMetrics()
    fun updateStatus(customMessage: String? = null)
    fun invalidate()
    fun destroyRenderables()
    fun removeCallbacks(runnable: Runnable): Boolean
    fun clearSelectionState()
    fun unionBounds(first: SceneBounds, second: SceneBounds): SceneBounds
    fun transformBounds(bounds: SceneBounds): SceneBounds
  }

  companion object {
    private const val TAG = "RenderSceneFilamentHost"
  }

  fun clearScene(message: String = "Scene cleared.") {
    host.removeCallbacks(host.benchmarkTickRunnable)
    host.rendererBenchmark = null
    host.nativeOrbitCameraActive = false
    host.nativeCacheLoadRevision += 1L
    host.closeNativeBimCache()
    host.resetClipVolumeState()
    host.currentScene = null
    host.currentSceneFingerprint = null
    host.clearSelectionState()
    host.selectionOverlay.clearVisualScene()
    host.destroyRenderables()
    host.edgeGeometryCache.clear()
    host.visualObjectCache.clear()
    host.updateMetrics()
    host.updateStatus(message)
    Log.i(TAG, message)
    host.invalidate()
  }

  fun sceneFingerprint(scene: SceneState): Long {
    var hash = 1125899906842597L
    hash = hash * 31L + scene.sceneVersion
    hash = hash * 31L + scene.objects.size
    hash = hash * 31L + scene.vertexCount
    hash = hash * 31L + scene.indexCount
    for (objectData in scene.objects) {
      hash = hash * 31L + (objectData.elementId ?: 0L)
      hash = hash * 31L + objectData.revision
      hash = hash * 31L + objectData.mesh.vertexCount
      hash = hash * 31L + objectData.mesh.indexCount
      hash = hash * 31L + objectData.bounds.hashCode()
      hash = hash * 31L + objectData.metadata.hashCode()
    }
    return hash
  }

  fun loadScene(
    newScene: SceneState?,
    preserveNativeCache: Boolean = false,
    targetProjectionMode: String? = null,
    preserveCameraOverride: Boolean? = null,
  ) {
    host.movePreviewElementId?.let { previousId ->
      host.applyMovePreviewTransform(previousId, ScenePoint(0.0, 0.0, 0.0))
    }
    host.movePreviewElementId = null
    host.movePreviewDelta = ScenePoint(0.0, 0.0, 0.0)
    host.selectionOverlay.setMovePreview(null, 0.0, 0.0)
    val isTopDownPlan = (targetProjectionMode == "topDown" || host.projectionMode == "topDown")
    val keepNativeGeometry = preserveNativeCache &&
      (host.nativeBimCache != null || (isTopDownPlan && host.hasRetainedSceneGeometry()))
    if (!keepNativeGeometry) {
      host.nativeCacheLoadRevision += 1L
      host.closeNativeBimCache()
    }
    if (newScene == null) {
      clearScene("RenderScene load failed or scene cleared.")
      return
    }
    if (keepNativeGeometry) {
      if (targetProjectionMode != null && targetProjectionMode != host.projectionMode) {
        host.projectionMode = targetProjectionMode
        host.nativeOrbitCameraActive = (host.projectionMode == "isometric")
        host.filamentView?.setShadowingEnabled(host.realShadowVisible(host.projectionMode))
        host.updateSunLightDirection(host.projectionMode)
        host.applyDisplayLightingPreset()
      }
      host.currentScene = host.currentScene ?: host.nativeBimCache?.let(host::nativeCacheSceneState)
      host.compatibilityScene = newScene
      host.currentSceneFingerprint = null
      host.resetClipVolumeState()
      if (!isTopDownPlan && host.nativeBimCache != null) {
        host.syncVisibility()
        host.requestRender()
        return
      }
      val overlayBounds = host.nativeCacheFullBounds ?: (
        newScene.objects
          .map { it.bounds }
          .reduceOrNull(host::unionBounds)
          ?: host.sceneMetrics.bounds
      )
      host.markNativePresentationInactive()
      host.selectionOverlay.setVisualScene(
        newScene.objects.map(host::toVisualObject),
        newScene.levels.map { level -> level.name to level.elevationMeters },
        overlayBounds,
      )
      host.selectionOverlay.setDisplayStyle(host.displayStyle)
      host.syncVisibility()
      host.refreshTintState()
      host.configureCameraProjection()
      host.updateOrbitCamera()
      host.statusMessage = if (host.nativeBimCache != null) {
        "Updated compatibility scene; native BIM cache retained."
      } else {
        "Updated compatibility scene; native JSON geometry retained."
      }
      Log.i(TAG, host.statusMessage)
      host.updateStatus()
      host.requestRender()
      host.invalidate()
      return
    }

    val previousScene = host.currentScene
    val previousSceneWasCompatibility = host.currentSceneFingerprint != null
    val projectionChanged =
      targetProjectionMode != null && targetProjectionMode != host.projectionMode
    if (projectionChanged) {
      host.projectionMode = targetProjectionMode!!
      host.nativeOrbitCameraActive = (host.projectionMode == "isometric")
      host.filamentView?.setShadowingEnabled(host.realShadowVisible(host.projectionMode))
      host.updateSunLightDirection(host.projectionMode)
      host.applyDisplayLightingPreset()
      if (host.projectionMode != "isometric" && host.gridBatch != null) {
        host.destroyGridBatch(host.engine, host.scene)
      }
    }
    val preserveCamera = preserveCameraOverride
      ?: (host.currentScene != null && host.currentSceneFingerprint != null && !projectionChanged)
    val fingerprint = sceneFingerprint(newScene)
    if (!projectionChanged &&
      host.currentSceneFingerprint == fingerprint &&
      host.clipVolumeMode == ClipVolumeMode.NONE
    ) {
      host.currentScene = newScene
      host.compatibilityScene = newScene
      host.syncVisibility()
      host.refreshTintState()
      host.requestRender()
      return
    }

    host.resetClipVolumeState()
    host.currentScene = newScene
    host.compatibilityScene = newScene
    host.currentSceneFingerprint = fingerprint
    if (!preserveCamera) {
      newScene.objects
        .map { host.transformBounds(it.bounds) }
        .reduceOrNull(host::unionBounds)
        ?.let(host::applyFittedCameraParameters)
    }
    val liveElementIds = newScene.objects.mapNotNull { it.elementId }.toSet()
    host.edgeGeometryCache.keys.retainAll(liveElementIds)
    host.visualObjectCache.keys.retainAll(liveElementIds)
    val incrementalChanges = if (previousSceneWasCompatibility && !projectionChanged) {
      host.applyIncrementalSceneUpdate(previousScene, newScene)
    } else {
      null
    }
    if (incrementalChanges == null) {
      host.rebuildScene()
    } else {
      Log.i(TAG, "GPU incremental update: changedObjects=$incrementalChanges")
    }
    host.selectionOverlay.setVisualScene(
      newScene.objects.map(host::toVisualObject),
      newScene.levels.map { level -> level.name to level.elevationMeters },
      host.sceneMetrics.bounds,
    )
    host.selectionOverlay.setDisplayStyle(host.displayStyle)
    host.syncVisibility()
    host.refreshTintState()
    host.applyDisplayLightingPreset()
    if (preserveCamera) {
      host.configureCameraProjection()
      host.updateOrbitCamera()
      host.syncVisualOverlay()
      host.requestRender()
    } else {
      host.fitCamera()
    }
    host.statusMessage = "Loaded ${host.sceneMetrics.objectCount} renderables from RenderScene."
    Log.i(TAG, host.statusMessage)
    host.updateStatus()
    host.invalidate()
  }
}
