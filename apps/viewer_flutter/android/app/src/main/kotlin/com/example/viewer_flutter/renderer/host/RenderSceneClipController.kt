package com.example.viewer_flutter

import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import com.google.android.filament.Engine
import com.google.android.filament.MaterialInstance
import com.google.android.filament.Scene
import com.google.android.filament.View
import kotlin.math.atan2
import kotlin.math.hypot

/**
 * Encapsulates section box and section view clipping, universal ClipVolume lifecycle,
 * bounding planes generation, handle drag updates, and material clipping uniform parameters.
 */
internal class RenderSceneClipController(
  private val host: Host,
) {
  interface Host {
    val engine: Engine?
    val scene: Scene?
    val filamentView: View?
    val selectionOverlay: NativeSelectionOverlay
    val renderables: Map<Long, FilamentRenderableEntry>
    val faceBatches: List<FaceBatchEntry>
    val instanceFaceGroups: List<InstanceFaceGroupEntry>
    val edgeBatches: List<EdgeBatchEntry>
    val gridBatch: GridBatchEntry?
    val currentScene: SceneState?
    val materialBuilderReady: Boolean
    val shadowsEnabled: Boolean
    val sectionCutFillColor: String
    fun sectionCutCapRgba(): FloatArray
    val groundReceiver: GroundReceiverEntry?
    val sceneMetrics: FilamentSceneMetrics
    var projectionMode: String
    var orbitYawRadians: Double
    var orbitPitchRadians: Double
    var interactiveUntilMs: Long

    fun realShadowVisible(mode: String): Boolean
    fun applyDisplayLightingPreset()
    fun updateSunLightDirection(mode: String)
    fun syncEntityShadows(shadowsActive: Boolean)
    fun syncAmbientOcclusionForProjection(mode: String)
    fun supportsFilamentShadows(mode: String): Boolean
    fun createGroundReceiver(engine: Engine, scene: Scene, sceneState: SceneState)
    fun configureCameraProjection()
    fun updateOrbitCamera()
    fun syncVisualOverlay()
    fun fitCameraToSectionBox()
    fun fitCameraToSectionView()
    fun rebuildScene()
    fun syncVisibility()
    fun refreshTintState()
    fun invalidate()
    fun requestRender(keepAliveMs: Long = 0L)
    fun toFilamentPoint(point: ScenePoint): ScenePoint
    fun fromFilamentPoint(point: ScenePoint): ScenePoint
  }

  private val handler = Handler(Looper.getMainLooper())

  var clipVolume: ClipVolumeState = ClipVolumeState.none()
  var sectionSceneMin: ScenePoint = ScenePoint(-100000.0, -100000.0, -100000.0)
  var sectionSceneMax: ScenePoint = ScenePoint(100000.0, 100000.0, 100000.0)
  var fitSectionBoxOnNextRebuild: Boolean = false
  var fitSectionViewOnNextRebuild: Boolean = false

  val sectionBoxEnabled: Boolean get() = clipVolume.isSectionBox
  val sectionBoxMin: ScenePoint get() = clipVolume.boxMin
  val sectionBoxMax: ScenePoint get() = clipVolume.boxMax
  val clipPlanes: List<ClipPlane> get() = clipVolume.planes

  val sectionBoxRebuild = Runnable {
    host.rebuildScene()
    host.syncVisibility()
    host.refreshTintState()
    host.syncEntityShadows(host.realShadowVisible(host.projectionMode))
    if (fitSectionBoxOnNextRebuild) {
      fitSectionBoxOnNextRebuild = false
      host.fitCameraToSectionBox()
    }
    if (fitSectionViewOnNextRebuild) {
      fitSectionViewOnNextRebuild = false
      host.fitCameraToSectionView()
    }
    host.invalidate()
  }

  fun resetClipVolumeState() {
    clipVolume = ClipVolumeState.none()
    sectionSceneMin = ScenePoint(-100000.0, -100000.0, -100000.0)
    sectionSceneMax = ScenePoint(100000.0, 100000.0, 100000.0)
    fitSectionBoxOnNextRebuild = false
    fitSectionViewOnNextRebuild = false
    host.selectionOverlay.setSectionBox(false, clipVolume.boxMin, clipVolume.boxMax)
  }

  fun setSectionBox(payload: Map<*, *>?) {
    val enabled = payload?.get("enabled") as? Boolean ?: false
    val minPoint = parsePoint(payload?.get("min"))
    val maxPoint = parsePoint(payload?.get("max"))
    if (!enabled && clipVolume.mode == ClipVolumeMode.NONE) {
      host.selectionOverlay.setSectionBox(false, sectionBoxMin, sectionBoxMax)
      return
    }
    if (enabled && sectionBoxEnabled && minPoint != null && maxPoint != null) {
      return
    }
    if (enabled && minPoint != null && maxPoint != null) {
      sectionSceneMin = minPoint
      sectionSceneMax = maxPoint
      val corners = listOf(
        ScenePoint(minPoint.x, minPoint.y, minPoint.z), ScenePoint(minPoint.x, minPoint.y, maxPoint.z),
        ScenePoint(minPoint.x, maxPoint.y, minPoint.z), ScenePoint(minPoint.x, maxPoint.y, maxPoint.z),
        ScenePoint(maxPoint.x, minPoint.y, minPoint.z), ScenePoint(maxPoint.x, minPoint.y, maxPoint.z),
        ScenePoint(maxPoint.x, maxPoint.y, minPoint.z), ScenePoint(maxPoint.x, maxPoint.y, maxPoint.z),
      ).map(host::toFilamentPoint)
      val bounds = RenderSceneGeometryUtils.boundsForPoints(corners)
      val tolerance = 0.05
      val boxMin = ScenePoint(bounds.min.x - tolerance, bounds.min.y - tolerance, bounds.min.z - tolerance)
      val boxMax = ScenePoint(bounds.max.x + tolerance, bounds.max.y + tolerance, bounds.max.z + tolerance)
      clipVolume = ClipVolumeState(
        mode = ClipVolumeMode.SECTION_BOX,
        planes = RenderSceneGeometryUtils.boxClipPlanes(boxMin, boxMax),
        boxMin = boxMin,
        boxMax = boxMax,
      )
      fitSectionBoxOnNextRebuild = true
    } else {
      resetClipVolumeState()
    }
    applySectionBoxState()
    host.selectionOverlay.setSectionBox(sectionBoxEnabled, sectionBoxMin, sectionBoxMax)
    handler.removeCallbacks(sectionBoxRebuild)
    handler.post(sectionBoxRebuild)
    host.invalidate()
  }

  fun setSectionView(payload: Map<*, *>?) {
    val enabled = payload?.get("enabled") as? Boolean ?: false
    val start = parsePoint(payload?.get("start"))
    val end = parsePoint(payload?.get("end"))
    if (!enabled || start == null || end == null) {
      if (clipVolume.mode != ClipVolumeMode.SECTION_VIEW) return
      resetClipVolumeState()
      handler.removeCallbacks(sectionBoxRebuild)
      handler.post(sectionBoxRebuild)
      return
    }
    host.selectionOverlay.setSectionBox(false, sectionBoxMin, sectionBoxMax)
    val first = host.toFilamentPoint(start.copy(z = 0.0))
    val second = host.toFilamentPoint(end.copy(z = 0.0))
    val length = hypot(second.x - first.x, second.z - first.z)
    if (length <= 1.0e-6) return
    val along = ScenePoint((second.x - first.x) / length, 0.0, (second.z - first.z) / length)
    val inward = ScenePoint(-along.z, 0.0, along.x)
    val lineMargin = 0.05
    clipVolume = ClipVolumeState(
      mode = ClipVolumeMode.SECTION_VIEW,
      planes = listOf(
        RenderSceneGeometryUtils.planeThrough(first, along, lineMargin),
        RenderSceneGeometryUtils.planeThrough(second, ScenePoint(-along.x, 0.0, -along.z), lineMargin),
        RenderSceneGeometryUtils.planeThrough(first, inward, 0.001),
      ),
      sectionDirection = inward,
      sectionCenter = ScenePoint(
        (first.x + second.x) * 0.5,
        (host.sceneMetrics.bounds.min.y + host.sceneMetrics.bounds.max.y) * 0.5,
        (first.z + second.z) * 0.5,
      ),
      sectionLength = length,
    )
    host.projectionMode = "section"
    host.orbitYawRadians = atan2(-inward.z, -inward.x)
    host.orbitPitchRadians = 0.0
    fitSectionViewOnNextRebuild = false
    val shadowsActive = host.realShadowVisible("section")
    host.filamentView?.setShadowingEnabled(shadowsActive)
    host.updateSunLightDirection("section")
    host.applyDisplayLightingPreset()
    host.syncEntityShadows(shadowsActive)
    host.syncAmbientOcclusionForProjection("section")
    if (host.supportsFilamentShadows("section") && shadowsActive && host.groundReceiver == null && host.currentScene != null && host.materialBuilderReady) {
      host.createGroundReceiver(host.engine ?: return, host.scene ?: return, host.currentScene!!)
    }
    host.configureCameraProjection()
    host.updateOrbitCamera()
    host.syncVisualOverlay()
    handler.removeCallbacks(sectionBoxRebuild)
    handler.post(sectionBoxRebuild)
    host.invalidate()
  }

  fun moveSectionHandle(handle: String, delta: Double) {
    if (!sectionBoxEnabled || !delta.isFinite()) return
    val (minPoint, maxPoint) = RenderSceneGeometryUtils.updateSectionBounds(
      handle, delta, sectionBoxMin, sectionBoxMax,
    )
    clipVolume = clipVolume.copy(
      planes = RenderSceneGeometryUtils.boxClipPlanes(minPoint, maxPoint),
      boxMin = minPoint,
      boxMax = maxPoint,
    )
    val sceneBounds = RenderSceneGeometryUtils.boundsForPoints(
      RenderSceneGeometryUtils.boxCorners(SceneBounds(minPoint, maxPoint)).map(host::fromFilamentPoint)
    )
    sectionSceneMin = sceneBounds.min
    sectionSceneMax = sceneBounds.max
    applySectionBoxState()
    host.selectionOverlay.setSectionBox(true, minPoint, maxPoint)
    handler.removeCallbacks(sectionBoxRebuild)
    handler.postDelayed(sectionBoxRebuild, 55L)
    host.interactiveUntilMs = SystemClock.uptimeMillis() + 500L
    host.requestRender(500L)
    host.invalidate()
  }

  fun applySectionBoxState() {
    for (entry in host.renderables.values) {
      applySectionBoxState(entry.materialInstance)
    }
    for (batch in host.faceBatches) {
      if (batch.key.kind == "sectioncap") {
        batch.materialInstance.setParameter("sectionBoxEnabled", 0.0f)
      } else {
        applySectionBoxState(batch.materialInstance)
      }
    }
    for (group in host.instanceFaceGroups) applySectionBoxState(group.materialInstance)
    for (batch in host.edgeBatches) {
      if (batch.key.kind == "sectioncutedge") {
        batch.materialInstance.setParameter("sectionBoxEnabled", 0.0f)
      } else {
        applySectionBoxState(batch.materialInstance)
      }
    }
    host.gridBatch?.let { batch -> applySectionBoxState(batch.materialInstance) }
    host.requestRender()
  }

  fun applySectionBoxState(instance: MaterialInstance) {
    instance.setParameter("sectionBoxEnabled", if (sectionBoxEnabled) 1.0f else 0.0f)
    instance.setParameter("sectionBoxMin", sectionBoxMin.x.toFloat(), sectionBoxMin.y.toFloat(), sectionBoxMin.z.toFloat(), 0.0f)
    instance.setParameter("sectionBoxMax", sectionBoxMax.x.toFloat(), sectionBoxMax.y.toFloat(), sectionBoxMax.z.toFloat(), 0.0f)
    if (instance.material.hasParameter("sectionCutColor")) {
      val rgba = host.sectionCutCapRgba()
      val alpha = if (host.sectionCutFillColor == "material") 0.0f else 1.0f
      instance.setParameter("sectionCutColor", rgba[0], rgba[1], rgba[2], alpha)
    }
  }

  fun cancelRebuild() {
    handler.removeCallbacks(sectionBoxRebuild)
  }
}
