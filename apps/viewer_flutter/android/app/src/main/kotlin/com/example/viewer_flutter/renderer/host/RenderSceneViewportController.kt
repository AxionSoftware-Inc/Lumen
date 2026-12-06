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
    var activeDiscipline: String
    var viewportTheme: String
    var shadowsEnabled: Boolean
    var ambientOcclusionEnabled: Boolean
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
    var edgeLineStyle: String
    var edgeLineWidth: Float
    var sectionCutFillColor: String
    var sectionCutEdgeWidth: Float
    var edgeLineColorMode: String
    fun viewportEdgeColor(): FloatArray
    fun sectionCutCapRgba(): FloatArray
    var renderDirty: Boolean

    fun realShadowVisible(mode: String): Boolean
    fun supportsFilamentShadows(mode: String): Boolean
    fun applyDisplayLightingPreset()
    fun updateSunLightDirection(mode: String)
    fun updateSunSettings(
      azimuthDegrees: Double?,
      altitudeDegrees: Double?,
      intensity: Double?,
      softness: String?,
      sunCutThrough: Boolean?,
      ambientIntensity: Double?,
    ): Boolean
    fun updateShadowRange()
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
    private val LARGE_CACHE_SKIPPED_EDGE_KINDS = setOf(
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
    val shadowsActive = host.realShadowVisible(mode)
    host.filamentView?.setShadowingEnabled(shadowsActive)
    host.applyDisplayLightingPreset()
    syncEntityShadows(shadowsActive)
    syncAmbientOcclusionForProjection(mode)
    if (host.supportsFilamentShadows(mode) && shadowsActive && host.groundReceiver == null && host.currentScene != null && host.materialBuilderReady) {
      host.createGroundReceiver(host.engine ?: return, host.scene ?: return, host.currentScene!!)
    }
    if (familyFaceRepresentationNeedsRefresh && host.materialBuilderReady) {
      host.rebuildScene()
    } else if (edgeGeometryNeedsRefresh && host.nativeBimCache == null && host.currentScene != null && host.materialBuilderReady) {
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
          host.orbitDistance = (halfHeight / 0.6).coerceIn(host.minimumPlanarOrbitDistance(), 1200.0)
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

  fun syncEntityShadows(shadowsActive: Boolean) {
    val eng = host.engine ?: return
    val rm = eng.renderableManager
    var casterCount = 0
    var receiverCount = 0
    fun applyEntity(entity: Int, kind: String, isGlass: Boolean) {
      val inst = rm.getInstance(entity)
      if (inst == 0) return
      val cast = shadowsActive && !isGlass && RenderSceneLightingMath.isShadowCasterKind(kind)
      val receive = shadowsActive && RenderSceneLightingMath.isShadowReceiverKind(kind)
      if (cast) casterCount++
      if (receive) receiverCount++
      rm.setCastShadows(inst, cast)
      rm.setReceiveShadows(inst, receive)
    }
    for (entry in host.renderables.values) {
      applyEntity(
        entry.entity,
        entry.objectData.kind,
        entry.baseColor.size >= 4 && entry.baseColor[3] < 0.99f,
      )
    }
    for (batch in host.faceBatches) {
      applyEntity(
        batch.entity,
        batch.key.kind,
        batch.key.materialVariant == "glass",
      )
    }
    for (group in host.instanceFaceGroups) {
      val isGlass = group.baseColor.size >= 4 && group.baseColor[3] < 0.99f
      for (entity in group.entities) {
        applyEntity(entity, group.kind, isGlass)
      }
    }
    Log.i(
      "RenderSceneFilamentHost",
      "Shadow sync: enabled=$shadowsActive visible=${host.realShadowVisible(host.projectionMode)} casters=$casterCount receivers=$receiverCount",
    )
  }

  fun syncAmbientOcclusionForProjection(mode: String = host.projectionMode) {
    val isSection = mode == "section"
    val enabledAo = isSection || host.ambientOcclusionEnabled
    host.filamentView?.ambientOcclusionOptions = View.AmbientOcclusionOptions().apply {
      enabled = enabledAo
      quality = if (isSection) View.QualityLevel.MEDIUM else View.QualityLevel.HIGH
      upsampling = if (isSection) View.QualityLevel.LOW else View.QualityLevel.HIGH
      bilateralThreshold = if (isSection) 0.04f else 0.03f
      intensity = if (isSection) 0.72f else 0.50f
      radius = if (isSection) 0.42f else 0.25f
    }
    host.filamentView?.ambientOcclusion =
      if (enabledAo) View.AmbientOcclusion.SSAO else View.AmbientOcclusion.NONE
  }

  fun setRenderPerformanceSettings(
    shadows: Boolean?,
    ambientOcclusion: Boolean?,
    antiAliasing: String?,
    targetFps: Int?,
    edgeLineStyle: String? = null,
    edgeLineWidth: Float? = null,
    sunAzimuthDegrees: Double? = null,
    sunAltitudeDegrees: Double? = null,
    shadowIntensity: Double? = null,
    shadowSoftness: String? = null,
    sectionCutFillColor: String? = null,
    sectionCutEdgeWidth: Float? = null,
    sectionSunCutThrough: Boolean? = null,
    ambientLightIntensity: Double? = null,
    edgeLineColorMode: String? = null,
    showSectionBoxFrame: Boolean? = null,
  ) {
    if (shadows != null && host.shadowsEnabled != shadows) {
      host.shadowsEnabled = shadows
      host.selectionOverlay.shadowsEnabled = shadows
      host.selectionOverlay.invalidate()
      val shadowsActive = host.realShadowVisible(host.projectionMode)
      host.filamentView?.setShadowingEnabled(shadowsActive)
      host.updateSunLightDirection(host.projectionMode)
      syncEntityShadows(shadowsActive)
      if (shadowsActive && host.groundReceiver == null && host.currentScene != null && host.materialBuilderReady && host.supportsFilamentShadows(host.projectionMode)) {
        host.engine?.let { eng ->
          host.scene?.let { scn ->
            host.createGroundReceiver(eng, scn, host.currentScene!!)
          }
        }
      } else if (!shadowsActive && host.groundReceiver != null) {
        host.engine?.let { eng ->
          host.scene?.let { scn ->
            host.destroyGroundReceiver(eng, scn)
          }
        }
      }
      host.applyDisplayLightingPreset()
    }
    if (ambientOcclusion != null) {
      host.ambientOcclusionEnabled = ambientOcclusion
      syncAmbientOcclusionForProjection(host.projectionMode)
    }
    if (antiAliasing != null) {
      val samples = when (antiAliasing) {
        "msaa4x" -> 4
        "msaa2x" -> 2
        else -> 1
      }
      host.filamentView?.multiSampleAntiAliasingOptions = View.MultiSampleAntiAliasingOptions().apply {
        enabled = samples > 1
        sampleCount = samples
      }
      host.filamentView?.antiAliasing = if (antiAliasing == "fxaa") {
        View.AntiAliasing.FXAA
      } else {
        View.AntiAliasing.NONE
      }
    }
    var edgeStyleChanged = false
    if (edgeLineStyle != null && host.edgeLineStyle != edgeLineStyle) {
      host.edgeLineStyle = edgeLineStyle
      edgeStyleChanged = true
    }
    if (edgeLineWidth != null) {
      val clamped = edgeLineWidth.coerceIn(0.40f, 1.80f)
      if (kotlin.math.abs(host.edgeLineWidth - clamped) > 1e-4f) {
        host.edgeLineWidth = clamped
        edgeStyleChanged = true
      }
    }
    if (edgeStyleChanged) {
      host.syncVisibility()
      host.refreshTintState()
    }
    var sunChanged = false
    if (sunAzimuthDegrees != null) {
      host.selectionOverlay.sunAzimuthDegrees = sunAzimuthDegrees
      sunChanged = true
    }
    if (sunAltitudeDegrees != null) {
      host.selectionOverlay.sunAltitudeDegrees = sunAltitudeDegrees
      sunChanged = true
    }
    if (shadowIntensity != null) {
      host.selectionOverlay.shadowIntensity = shadowIntensity
      sunChanged = true
    }
    if (shadowSoftness != null) {
      host.filamentView?.setShadowType(View.ShadowType.PCF)
    }
    var rebuildForSectionStyle = false
    if (sectionCutFillColor != null && host.sectionCutFillColor != sectionCutFillColor) {
      val switchedMaterialMode =
        (host.sectionCutFillColor == "material") != (sectionCutFillColor == "material")
      host.sectionCutFillColor = sectionCutFillColor
      if (switchedMaterialMode) {
        rebuildForSectionStyle = true
      } else {
        val rgba = host.sectionCutCapRgba()
        val alpha = if (sectionCutFillColor == "material") 0.0f else 1.0f
        for (batch in host.faceBatches) {
          if (batch.key.kind == "sectioncap") {
            batch.materialInstance.setParameter(
              "baseColor",
              Colors.RgbaType.LINEAR,
              rgba[0], rgba[1], rgba[2], rgba[3],
            )
          }
          if (batch.materialInstance.material.hasParameter("sectionCutColor")) {
            batch.materialInstance.setParameter("sectionCutColor", rgba[0], rgba[1], rgba[2], alpha)
          }
        }
        for (entry in host.renderables.values) {
          if (entry.materialInstance.material.hasParameter("sectionCutColor")) {
            entry.materialInstance.setParameter("sectionCutColor", rgba[0], rgba[1], rgba[2], alpha)
          }
        }
        for (group in host.instanceFaceGroups) {
          if (group.materialInstance.material.hasParameter("sectionCutColor")) {
            group.materialInstance.setParameter("sectionCutColor", rgba[0], rgba[1], rgba[2], alpha)
          }
        }
      }
    }
    if (sectionCutEdgeWidth != null) {
      val clamped = sectionCutEdgeWidth.coerceIn(0.8f, 3.0f)
      if (kotlin.math.abs(host.sectionCutEdgeWidth - clamped) > 1e-4f) {
        host.sectionCutEdgeWidth = clamped
        val cutHalfWidth = (host.edgeLineWidth * clamped).coerceIn(0.6f, 4.5f)
        for (batch in host.edgeBatches) {
          if (batch.key.kind == "sectioncutedge" && batch.materialInstance.material.hasParameter("edgeParams")) {
            batch.materialInstance.setParameter("edgeParams", cutHalfWidth, 0.0f, 0.0f, 0.0f)
          }
        }
      }
    }
    if (rebuildForSectionStyle) {
      host.rebuildScene()
      host.syncVisibility()
      host.refreshTintState()
    }
    if (edgeLineColorMode != null && host.edgeLineColorMode != edgeLineColorMode) {
      host.edgeLineColorMode = edgeLineColorMode
      val edgeColor = host.viewportEdgeColor()
      for (batch in host.edgeBatches) {
        if (batch.key.kind != "sectioncutedge") {
          batch.materialInstance.setParameter("baseColor", edgeColor[0], edgeColor[1], edgeColor[2], edgeColor[3])
        }
      }
    }
    if (showSectionBoxFrame != null && host.selectionOverlay.showSectionBoxFrame != showSectionBoxFrame) {
      host.selectionOverlay.showSectionBoxFrame = showSectionBoxFrame
      host.selectionOverlay.invalidate()
    }
    if (host.updateSunSettings(
        sunAzimuthDegrees,
        sunAltitudeDegrees,
        shadowIntensity,
        shadowSoftness,
        sectionSunCutThrough,
        ambientLightIntensity,
      ) || sunChanged
    ) {
      host.updateShadowRange()
      host.selectionOverlay.invalidate()
    }
    host.requestRender(250L)
    host.invalidate()
  }

  fun setDisplayStyle(style: String) {
    if (host.displayStyle == style) return
    host.displayStyle = style
    val shadowsActive = host.realShadowVisible(host.projectionMode)
    host.applyDisplayLightingPreset()
    host.filamentView?.setShadowingEnabled(shadowsActive)
    syncEntityShadows(shadowsActive)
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

  fun setActiveDiscipline(discipline: String) {
    val normalized = discipline.trim().lowercase().ifEmpty { "architecture" }
    if (host.activeDiscipline == normalized) return
    host.activeDiscipline = normalized
    refreshFaceMaterials()
    host.syncVisibility()
    host.refreshTintState()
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
    val largeCache = cache.chunks.size > 60 ||
      cache.chunks.sumOf { it.estimatedIndexCount.toLong() } > 450_000L
    val edgeChunks = linkedMapOf<EdgeBatchKey, MutableList<GeometryData>>()
    host.nativeCacheResidentChunks.forEach { index ->
      val chunk = cache.chunks.getOrNull(index) ?: return@forEach
      if (largeCache && host.projectionMode != "topDown") {
        if (chunk.materialCategory.startsWith("detail:", ignoreCase = true)) return@forEach
        if (normalizeKind(chunk.kind) in LARGE_CACHE_SKIPPED_EDGE_KINDS) return@forEach
      }
      host.nativeCacheEdgeGeometry(chunk)?.let { geometry ->
        val key = EdgeBatchKey(
          kind = normalizeKind(chunk.kind),
          levelId = chunk.levelId,
          tileX = floor((geometry.bounds.min.x + geometry.bounds.max.x) * 0.5 / 24.0).toInt(),
          tileZ = floor((geometry.bounds.min.z + geometry.bounds.max.z) * 0.5 / 24.0).toInt(),
          nativeKindMask = chunk.kindMask,
          nativeChunkIndex = index,
          materialCategory = chunk.materialCategory,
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
      val resolved = RenderSceneMaterialFactory.resolveObjectMaterial(
        materials = host.materials,
        objectData = entry.objectData,
        displayStyle = host.displayStyle,
        viewportTheme = host.viewportTheme,
        fallback = fallback,
        baseColorOverride = entry.baseColor,
        activeDiscipline = host.activeDiscipline,
      )
      val replacement = RenderSceneMaterialFactory.createInstance(
        resolved = resolved,
        displayStyle = host.displayStyle,
        applySectionBoxState = host::applySectionBoxState,
      )
      val instance = manager.getInstance(entry.entity)
      if (instance != 0) manager.setMaterialInstanceAt(instance, 0, replacement)
      engine.destroyMaterialInstance(entry.materialInstance)
      entry.material = resolved.material
      entry.materialInstance = replacement
    }
    for (batch in host.faceBatches) {
      if (batch.key.kind == "sectioncap") continue
      val resolved = RenderSceneMaterialFactory.resolveObjectMaterial(
        materials = host.materials,
        objectData = batch.representative,
        displayStyle = host.displayStyle,
        viewportTheme = host.viewportTheme,
        fallback = fallback,
        kindOverride = batch.key.kind,
        materialCategoryOverride = batch.key.materialVariant,
        activeDiscipline = host.activeDiscipline,
      )
      val replacement = RenderSceneMaterialFactory.createInstance(
        resolved = resolved,
        displayStyle = host.displayStyle,
        applySectionBoxState = host::applySectionBoxState,
      )
      val instance = manager.getInstance(batch.entity)
      if (instance != 0) {
        manager.setMaterialInstanceAt(instance, 0, replacement)
        manager.setPriority(instance, if (resolved.isGlass) 6 else 4)
        manager.setCastShadows(instance, host.shadowsEnabled && !resolved.isGlass && RenderSceneLightingMath.isShadowCasterKind(batch.key.kind))
      }
      engine.destroyMaterialInstance(batch.materialInstance)
      batch.material = resolved.material
      batch.materialInstance = replacement
    }
    for (group in host.instanceFaceGroups) {
      val resolved = RenderSceneMaterialFactory.resolveObjectMaterial(
        materials = host.materials,
        objectData = group.representative,
        displayStyle = host.displayStyle,
        viewportTheme = host.viewportTheme,
        fallback = fallback,
        baseColorOverride = group.baseColor,
        activeDiscipline = host.activeDiscipline,
      )
      val replacement = RenderSceneMaterialFactory.createInstance(
        resolved = resolved,
        displayStyle = host.displayStyle,
        applySectionBoxState = host::applySectionBoxState,
      )
      for (entity in group.entities) {
        val instance = manager.getInstance(entity)
        if (instance != 0) manager.setMaterialInstanceAt(instance, 0, replacement)
      }
      engine.destroyMaterialInstance(group.materialInstance)
      group.material = resolved.material
      group.materialInstance = replacement
    }
  }

  fun setVisibleKinds(kinds: Set<String>) {
    val normalized = kinds.map { normalizeKind(it) }.toSet()
    if (normalized == host.visibleKinds) return
    host.visibleKinds.clear()
    host.visibleKinds.addAll(normalized)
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
