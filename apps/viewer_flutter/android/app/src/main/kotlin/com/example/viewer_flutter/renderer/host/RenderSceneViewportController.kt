package com.example.viewer_flutter

import android.graphics.Color
import android.util.Log
import com.google.android.filament.Colors
import com.google.android.filament.Engine
import com.google.android.filament.Material
import com.google.android.filament.MaterialInstance
import com.google.android.filament.Renderer
import com.google.android.filament.Scene
import com.google.android.filament.Skybox
import com.google.android.filament.View
import kotlin.math.floor

/**
 * Encapsulates viewport presentation settings: projection mode, orbit projection style,
 * camera channel updates, performance settings (shadows, AO, anti-aliasing), display styles,
 * themes, edge rebuilds, and visible category / level filters.
 */
internal class RenderSceneViewportController(
  private val host: Host,
) {
  interface Host {
    val engine: Engine?
    val scene: Scene?
    val filamentView: View?
    val renderer: Renderer?
    val selectionOverlay: NativeSelectionOverlay
    val currentScene: SceneState?
    val nativeBimCache: NativeBimCacheBridge.NativeBimCache?
    val sceneMetrics: FilamentSceneMetrics
    val materialBuilderReady: Boolean
    val materials: RenderSceneMaterialBundle?
    val fallbackMaterial: Material?
    val hdriSkybox: Skybox?
    val groundReceiver: GroundReceiverEntry?
    var cameraFovDegrees: Double
    val gridBatch: GridBatchEntry?
    val renderables: Map<Long, FilamentRenderableEntry>
    val faceBatches: List<FaceBatchEntry>
    val instanceFaceGroups: List<InstanceFaceGroupEntry>
    val edgeBatches: List<EdgeBatchEntry>
    val nativeCacheResidentChunks: Set<Int>

    var projectionMode: String
    var orbitProjectionStyle: String
    var displayStyle: String
    var viewportTheme: String
    var shadowsEnabled: Boolean
    var activeLevelId: Long?
    val visibleKinds: MutableSet<String>
    var nativeOrbitCameraActive: Boolean
    var colorSkybox: Skybox?
    var skybox: Skybox?
    var orbitCenter: ScenePoint
    var topDownZoom: Double
    var orbitDistance: Double
    var orbitYawRadians: Double
    var orbitPitchRadians: Double
    var edgeGeometryPixelsPerMeter: Double
    var edgeGeometryScaleRefreshPending: Boolean
    var renderDirty: Boolean

    fun realShadowVisible(mode: String): Boolean
    fun supportsFilamentShadows(mode: String): Boolean
    fun applyDisplayLightingPreset()
    fun updateSunLightDirection(mode: String)
    fun createGroundReceiver(engine: Engine, scene: Scene, sceneState: SceneState)
    fun destroyGroundReceiver(engine: Engine, scene: Scene)
    fun createGridBatch(engine: Engine, scene: Scene, sceneState: SceneState)
    fun destroyGridBatch(engine: Engine?, scene: Scene?)
    fun rebuildScene()
    fun rebuildEdgeBatchesForProjection()
    fun syncVisibility()
    fun refreshTintState()
    fun toVisualObject(objectData: SceneObject): NativeVisualObject
    fun refreshNativeCacheVisibility()
    fun fitCamera()
    fun resetCameraOrientationForProjection()
    fun configureCameraProjection()
    fun updateOrbitCamera()
    fun syncVisualOverlay()
    fun requestRender(keepAliveMs: Long = 0L)
    fun updateStatus(customMessage: String? = null)
    fun invalidate()
    fun setBackgroundColor(color: Int)
    fun isPlanarProjection(mode: String): Boolean
    fun minimumPlanarOrbitDistance(): Double
    fun minimumOrbitDistance(): Double
    fun currentIsometricPixelsPerMeter(): Double?
    fun resetNativeCacheEdgeBudget(cache: NativeBimCacheBridge.NativeBimCache?)
    fun destroyEdgeBatches(engine: Engine, scene: Scene?)
    fun createEdgeBatches(engine: Engine, scene: Scene, edgeChunks: Map<EdgeBatchKey, List<GeometryData>>)
    fun updateMetrics()
    fun nativeCacheEdgeGeometry(chunk: NativeBimCacheChunk): GeometryData?
    fun materialForObject(objectData: SceneObject, fallback: Material): Material
    fun applySectionBoxState(instance: MaterialInstance)
    fun applyDisplayStyle(instance: MaterialInstance)
    fun applyWallSurfaceKind(instance: MaterialInstance, objectData: SceneObject)
    fun applyFloorSurfaceKind(instance: MaterialInstance, objectData: SceneObject)
    fun toFilamentPoint(point: ScenePoint): ScenePoint
  }

  companion object {
    private const val TAG = "RenderSceneFilamentHost"
  }

  fun setProjectionMode(mode: String) {
    if (host.projectionMode == mode) return
    val edgeGeometryNeedsRefresh =
      (host.projectionMode == "topDown") != (mode == "topDown")
    val familyFaceRepresentationNeedsRefresh =
      edgeGeometryNeedsRefresh &&
        host.currentScene?.objects?.any { objectData ->
          normalizeKind(objectData.kind) in setOf("column", "proxy", "furniture", "fixture", "equipment", "generic") &&
            !objectData.metadata["family_asset_id"].isNullOrBlank()
        } == true &&
        host.nativeBimCache == null
    val previousMode = host.projectionMode
    host.projectionMode = mode
    if (mode != "topDown" && host.activeLevelId != null) {
      host.activeLevelId = null
      host.selectionOverlay.setActiveLevel(null)
    }
    host.nativeOrbitCameraActive = (mode == "isometric")
    host.filamentView?.setShadowingEnabled(host.realShadowVisible(mode))
    host.applyDisplayLightingPreset()
    if (host.supportsFilamentShadows(mode) && host.shadowsEnabled && host.groundReceiver == null && host.currentScene != null && host.materialBuilderReady) {
      host.createGroundReceiver(host.engine ?: return, host.scene ?: return, host.currentScene!!)
    }
    if (familyFaceRepresentationNeedsRefresh && host.materialBuilderReady) {
      host.rebuildScene()
    } else if (edgeGeometryNeedsRefresh && host.currentScene != null && host.materialBuilderReady) {
      host.rebuildEdgeBatchesForProjection()
      host.syncVisibility()
      host.refreshTintState()
    }
    if (edgeGeometryNeedsRefresh && host.nativeBimCache == null) {
      host.currentScene?.let { sceneState ->
        host.selectionOverlay.setVisualScene(
          sceneState.objects.map(host::toVisualObject),
          sceneState.levels.map { level -> level.name to level.elevationMeters },
          host.sceneMetrics.bounds,
        )
      }
    }
    if (mode == "isometric" && host.gridBatch == null && host.currentScene != null && host.materialBuilderReady) {
      host.createGridBatch(host.engine ?: return, host.scene ?: return, host.currentScene!!)
    } else if (mode != "isometric" && host.gridBatch != null) {
      host.destroyGridBatch(host.engine, host.scene)
    }
    host.syncVisibility()
    if (edgeGeometryNeedsRefresh && host.nativeBimCache != null) {
      rebuildNativeBimCacheEdgeBatches()
      host.refreshNativeCacheVisibility()
    }
    if (mode == "isometric" && previousMode != "isometric" && host.nativeBimCache != null) {
      host.fitCamera()
      host.updateSunLightDirection(mode)
    } else {
      host.resetCameraOrientationForProjection()
      host.updateSunLightDirection(mode)
      host.configureCameraProjection()
      host.updateOrbitCamera()
    }
    host.syncVisualOverlay()
    host.requestRender(250L)
    host.updateStatus()
    host.invalidate()
  }

  fun setOrbitProjectionStyle(style: String) {
    if (host.orbitProjectionStyle == style) return
    host.orbitProjectionStyle = style
    host.configureCameraProjection()
    host.updateOrbitCamera()
    host.syncVisualOverlay()
    host.requestRender(250L)
    host.updateStatus()
    host.invalidate()
  }

  fun setCamera(payload: Map<*, *>?) {
    val forceOrbitCamera = payload?.get("forceOrbitCamera") == true
    if (forceOrbitCamera && host.projectionMode == "isometric") {
      host.nativeOrbitCameraActive = false
    }
    val orbitCenterPayload = parsePoint(payload?.get("orbitCenter"))
    val planCenterPayload = parsePoint(payload?.get("planCenter"))
    if (host.isPlanarProjection(host.projectionMode) && planCenterPayload != null) {
      host.orbitCenter = host.toFilamentPoint(planCenterPayload)
      val planZoom = toDouble(payload?.get("planZoom"))
      val planViewportHeight = toDouble(payload?.get("planViewportHeight"))
      if (planZoom != null && planZoom > 0.0 && planViewportHeight != null && planViewportHeight > 0.0) {
        val halfHeight = (planViewportHeight / (2.0 * planZoom)).coerceIn(0.3, 200.0)
        if (host.projectionMode == "topDown") {
          host.topDownZoom = halfHeight
        } else {
          host.orbitDistance = (halfHeight / 0.6).coerceIn(host.minimumPlanarOrbitDistance(), 250.0)
        }
      }
    } else if (orbitCenterPayload != null &&
      !(host.projectionMode == "isometric" && (host.nativeOrbitCameraActive || host.nativeBimCache != null) && !forceOrbitCamera)
    ) {
      if (host.nativeBimCache != null && orbitCenterPayload.x == 0.0 && orbitCenterPayload.y == 0.0 && orbitCenterPayload.z == 0.0) {
        // Retain native BIM cache center; Flutter has no geometry bounds
      } else {
        host.orbitCenter = host.toFilamentPoint(orbitCenterPayload)
      }
    }
    if (host.projectionMode == "isometric" &&
      (!host.nativeOrbitCameraActive || forceOrbitCamera)
    ) {
      host.orbitYawRadians = toDouble(payload?.get("orbitYawRadians")) ?: host.orbitYawRadians
      host.orbitPitchRadians = toDouble(payload?.get("orbitPitchRadians")) ?: host.orbitPitchRadians
    }
    val distance = toDouble(payload?.get("orbitDistance"))
    val zoom = toDouble(payload?.get("orbitZoomScale"))
    val fov = toDouble(payload?.get("fovDegrees"))
    if (fov != null && fov.isFinite()) {
      host.cameraFovDegrees = fov.coerceIn(20.0, 90.0)
    }
    if (distance != null && !host.isPlanarProjection(host.projectionMode) &&
      (!host.nativeOrbitCameraActive || forceOrbitCamera)
    ) {
      if (forceOrbitCamera || host.nativeBimCache == null || distance > 25.0) {
        host.orbitDistance = (distance / (zoom ?: 1.0)).coerceIn(host.minimumOrbitDistance(), 2500.0)
      }
    }
    host.configureCameraProjection()
    host.updateOrbitCamera()
    host.requestRender()
    host.invalidate()
  }

  fun setRenderPerformanceSettings(
    shadows: Boolean?,
    ambientOcclusion: Boolean?,
    antiAliasing: String?,
    targetFps: Int?,
  ) {
    if (shadows != null && host.shadowsEnabled != shadows) {
      host.shadowsEnabled = shadows
      host.selectionOverlay.shadowsEnabled = shadows
      host.selectionOverlay.invalidate()
      host.filamentView?.setShadowingEnabled(host.realShadowVisible(host.projectionMode))
      host.updateSunLightDirection(host.projectionMode)
      host.engine?.let { eng ->
        val rm = eng.renderableManager
        var casterCount = 0
        var receiverCount = 0
        fun syncEntityShadows(entity: Int, kind: String, isGlass: Boolean) {
          val inst = rm.getInstance(entity)
          if (inst == 0) return
          val cast = shadows && !isGlass && RenderSceneLightingMath.isShadowCasterKind(kind)
          val receive = shadows && RenderSceneLightingMath.isShadowReceiverKind(kind)
          if (cast) casterCount++
          if (receive) receiverCount++
          rm.setCastShadows(inst, cast)
          rm.setReceiveShadows(inst, receive)
        }
        for (entry in host.renderables.values) {
          syncEntityShadows(
            entry.entity,
            entry.objectData.kind,
            entry.baseColor.size >= 4 && entry.baseColor[3] < 0.99f,
          )
        }
        for (batch in host.faceBatches) {
          syncEntityShadows(
            batch.entity,
            batch.key.kind,
            batch.key.materialVariant == "glass",
          )
        }
        for (group in host.instanceFaceGroups) {
          val isGlass = group.baseColor.size >= 4 && group.baseColor[3] < 0.99f
          for (entity in group.entities) {
            syncEntityShadows(entity, group.kind, isGlass)
          }
        }
        android.util.Log.i(
          "RenderSceneFilamentHost",
          "Shadow sync: enabled=$shadows visible=${host.realShadowVisible(host.projectionMode)} casters=$casterCount receivers=$receiverCount",
        )
      }
      if (host.shadowsEnabled && host.groundReceiver == null && host.currentScene != null && host.materialBuilderReady && host.supportsFilamentShadows(host.projectionMode)) {
        host.engine?.let { eng ->
          host.scene?.let { scn ->
            host.createGroundReceiver(eng, scn, host.currentScene!!)
          }
        }
      } else if (!host.shadowsEnabled && host.groundReceiver != null) {
        host.engine?.let { eng ->
          host.scene?.let { scn ->
            host.destroyGroundReceiver(eng, scn)
          }
        }
      }
      host.applyDisplayLightingPreset()
    }
    if (ambientOcclusion != null) {
      host.filamentView?.ambientOcclusion =
        if (ambientOcclusion) View.AmbientOcclusion.SSAO else View.AmbientOcclusion.NONE
    }
    if (antiAliasing != null) {
      host.filamentView?.antiAliasing = when (antiAliasing) {
        "msaa2x", "msaa4x" -> View.AntiAliasing.FXAA
        "off" -> View.AntiAliasing.NONE
        else -> View.AntiAliasing.FXAA
      }
    }
    host.requestRender(250L)
    host.invalidate()
  }

  fun setDisplayStyle(style: String) {
    if (host.displayStyle == style) return
    host.displayStyle = style
    host.applyDisplayLightingPreset()
    host.filamentView?.setShadowingEnabled(host.realShadowVisible(host.projectionMode))
    host.updateSunLightDirection(host.projectionMode)
    host.selectionOverlay.setDisplayStyle(style)
    if (style != "wireframe") refreshFaceMaterials()
    if (style != "wireframe" && host.shadowsEnabled && host.supportsFilamentShadows(host.projectionMode) &&
      host.groundReceiver == null && host.currentScene != null && host.materialBuilderReady
    ) {
      host.createGroundReceiver(host.engine ?: return, host.scene ?: return, host.currentScene!!)
    }
    host.syncVisibility()
    host.refreshTintState()
    host.updateStatus(if (style == "wireframe") "Wireframe: faces hidden, mesh edges shown." else null)
    host.requestRender(250L)
    host.invalidate()
  }

  fun rebuildNativeBimCacheEdgeBatches() {
    val engine = host.engine ?: return
    val scene = host.scene ?: return
    val cache = host.nativeBimCache ?: return
    host.edgeGeometryPixelsPerMeter = host.currentIsometricPixelsPerMeter() ?: 0.0
    host.edgeGeometryScaleRefreshPending = false
    host.resetNativeCacheEdgeBudget(cache)
    host.destroyEdgeBatches(engine, scene)
    val edgeChunks = linkedMapOf<EdgeBatchKey, MutableList<GeometryData>>()
    host.nativeCacheResidentChunks.forEach { index ->
      val chunk = cache.chunks.getOrNull(index) ?: return@forEach
      host.nativeCacheEdgeGeometry(chunk)?.let { geometry ->
        val key = EdgeBatchKey(
          kind = normalizeKind(chunk.kind),
          levelId = chunk.levelId,
          tileX = floor((geometry.bounds.min.x + geometry.bounds.max.x) * 0.5 / 24.0).toInt(),
          tileZ = floor((geometry.bounds.min.z + geometry.bounds.max.z) * 0.5 / 24.0).toInt(),
          nativeKindMask = chunk.kindMask,
          nativeChunkIndex = index,
        )
        edgeChunks.getOrPut(key) { mutableListOf() }.add(geometry)
      }
    }
    host.createEdgeBatches(engine, scene, edgeChunks)
    host.updateMetrics()
    host.renderDirty = true
  }

  fun setViewportTheme(theme: String) {
    val normalized = when (theme) {
      "standardDark", "amoledBlack" -> theme
      else -> "light"
    }
    if (host.viewportTheme == normalized) return
    host.viewportTheme = normalized
    applyViewportTheme()
    if (host.materialBuilderReady) host.refreshTintState()
    host.syncVisibility()
    host.requestRender(120L)
    host.invalidate()
  }

  fun applyViewportTheme() {
    val background = when (host.viewportTheme) {
      "standardDark" -> intArrayOf(32, 36, 39)
      "amoledBlack" -> intArrayOf(0, 0, 0)
      else -> intArrayOf(243, 247, 244)
    }
    val clear = when (host.viewportTheme) {
      "standardDark" -> doubleArrayOf(0.125, 0.141, 0.153, 1.0)
      "amoledBlack" -> doubleArrayOf(0.0, 0.0, 0.0, 1.0)
      else -> doubleArrayOf(0.985, 0.99, 0.985, 1.0)
    }
    val sky = when (host.viewportTheme) {
      "standardDark" -> floatArrayOf(0.018f, 0.021f, 0.024f, 1.0f)
      "amoledBlack" -> floatArrayOf(0.0f, 0.0f, 0.0f, 1.0f)
      else -> floatArrayOf(0.985f, 0.99f, 0.985f, 1.0f)
    }
    host.setBackgroundColor(Color.rgb(background[0], background[1], background[2]))
    host.renderer?.setClearOptions(Renderer.ClearOptions().apply {
      this.clear = true
      clearColor = clear
    })
    host.selectionOverlay.setViewportTheme(host.viewportTheme)
    val engine = host.engine ?: return
    val nativeScene = host.scene ?: return
    val previousColorSkybox = host.colorSkybox
    val nextColorSkybox = Skybox.Builder()
      .color(sky[0], sky[1], sky[2], sky[3])
      .build(engine)
    host.colorSkybox = nextColorSkybox
    host.skybox = nextColorSkybox
    nativeScene.skybox = nextColorSkybox
    previousColorSkybox?.let { old ->
      if (old !== host.hdriSkybox && old !== nextColorSkybox) engine.destroySkybox(old)
    }
  }

  fun refreshFaceMaterials() {
    val engine = host.engine ?: return
    val fallback = host.fallbackMaterial ?: return
    val manager = engine.renderableManager
    for (entry in host.renderables.values) {
      val target = host.materialForObject(entry.objectData, fallback)
      if (entry.material === target) continue
      val replacement = target.createInstance().also { instance ->
        host.applySectionBoxState(instance)
        host.applyDisplayStyle(instance)
        host.applyWallSurfaceKind(instance, entry.objectData)
        host.applyFloorSurfaceKind(instance, entry.objectData)
        instance.setParameter(
          "baseColor", Colors.RgbaType.LINEAR,
          entry.baseColor[0], entry.baseColor[1], entry.baseColor[2], entry.baseColor[3],
        )
      }
      val instance = manager.getInstance(entry.entity)
      if (instance != 0) manager.setMaterialInstanceAt(instance, 0, replacement)
      engine.destroyMaterialInstance(entry.materialInstance)
      entry.material = target
      entry.materialInstance = replacement
    }
    for (batch in host.faceBatches) {
      val variant = batch.key.materialVariant.trim().lowercase()
      val isWindow = batch.key.kind == "window"
      val isGlass = variant.contains("glass") || variant.contains("shisha") ||
        variant.contains("curtain") || (batch.baseColor.size >= 4 && batch.baseColor[3] < 0.99f)
      val materials = host.materials
      val target = if (isGlass) {
        if (host.displayStyle == "solid") {
          materials?.solidWindowGlassMaterial ?: materials?.solidWallGlassMaterial ?: fallback
        } else {
          materials?.windowGlassMaterial ?: materials?.wallGlassMaterial ?: fallback
        }
      } else if (isWindow) {
        if (host.displayStyle == "solid") {
          materials?.solidWindowMaterial ?: fallback
        } else {
          materials?.windowMaterial ?: fallback
        }
      } else {
        host.materialForObject(batch.representative, fallback)
      }
      val color = if (isGlass) {
        if (host.displayStyle == "solid") {
          floatArrayOf(0.70f, 0.85f, 0.95f, 0.30f)
        } else {
          floatArrayOf(0.68f, 0.84f, 0.95f, 0.35f)
        }
      } else if (isWindow) {
        if (host.displayStyle == "solid") {
          floatArrayOf(0.40f, 0.42f, 0.45f, 1.0f)
        } else {
          floatArrayOf(0.24f, 0.26f, 0.28f, 1.0f)
        }
      } else {
        batch.baseColor
      }
      val replacement = target.createInstance().also { instance ->
        host.applySectionBoxState(instance)
        host.applyDisplayStyle(instance)
        if (isGlass) {
          instance.setParameter("surfaceKind", 3.0f)
        } else {
          host.applyWallSurfaceKind(instance, batch.representative)
        }
        host.applyFloorSurfaceKind(instance, batch.representative)
        instance.setParameter(
          "baseColor", Colors.RgbaType.LINEAR,
          color[0], color[1], color[2], color[3],
        )
      }
      val instance = manager.getInstance(batch.entity)
      if (instance != 0) manager.setMaterialInstanceAt(instance, 0, replacement)
      engine.destroyMaterialInstance(batch.materialInstance)
      batch.material = target
      batch.materialInstance = replacement
    }
    for (group in host.instanceFaceGroups) {
      val target = host.materialForObject(group.representative, fallback)
      if (group.material === target) continue
      val replacement = target.createInstance().also { instance ->
        host.applySectionBoxState(instance)
        host.applyDisplayStyle(instance)
        host.applyWallSurfaceKind(instance, group.representative)
        host.applyFloorSurfaceKind(instance, group.representative)
        instance.setParameter(
          "baseColor", Colors.RgbaType.LINEAR,
          group.baseColor[0], group.baseColor[1], group.baseColor[2], group.baseColor[3],
        )
      }
      for (entity in group.entities) {
        val instance = manager.getInstance(entity)
        if (instance != 0) manager.setMaterialInstanceAt(instance, 0, replacement)
      }
      engine.destroyMaterialInstance(group.materialInstance)
      group.material = target
      group.materialInstance = replacement
    }
  }

  fun setVisibleKinds(kinds: Set<String>) {
    host.visibleKinds.clear()
    host.visibleKinds.addAll(kinds.map { normalizeKind(it) })
    host.selectionOverlay.setVisibleKinds(host.visibleKinds)
    Log.i(
      TAG,
      "Visibility kinds=${host.visibleKinds.sorted().joinToString(",")} " +
        "faceAttached=${host.faceBatches.count { it.attached }} " +
        "edgeAttached=${host.edgeBatches.count { it.attached }} " +
        "cache=${host.nativeBimCache != null}",
    )
    host.refreshNativeCacheVisibility()
    host.syncVisibility()
    host.updateStatus()
    host.invalidate()
  }

  fun setActiveLevel(levelId: Long?) {
    if (host.activeLevelId == levelId) return
    host.activeLevelId = levelId
    host.selectionOverlay.setActiveLevel(levelId)
    if (host.nativeBimCache != null) {
      host.refreshNativeCacheVisibility()
      host.syncVisibility()
      host.updateStatus()
      host.invalidate()
    }
  }
}
