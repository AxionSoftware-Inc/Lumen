package com.example.viewer_flutter

import android.graphics.RectF
import android.opengl.Matrix
import com.google.android.filament.Engine

/**
 * Encapsulates element selection, move preview transform math, marquee selection rectangle,
 * draft surface geometry, and highlight state.
 */
internal class RenderSceneAuthoringPresenter(
  private val host: Host,
) {
  interface Host {
    val engine: Engine?
    val sceneMetrics: FilamentSceneMetrics
    val selectionOverlay: NativeSelectionOverlay
    val renderables: Map<Long, FilamentRenderableEntry>
    val projectionMode: String
    val density: Float
    var orbitCenter: ScenePoint
    var nativeOrbitCameraActive: Boolean
    var renderDirty: Boolean

    fun refreshSelectionTintState()
    fun updateStatus(customMessage: String? = null)
    fun invalidate()
    fun updateOrbitCamera()
    fun requestRender(keepAliveMs: Long = 0L)
    fun isFamilyPlanObject(elementId: Long?): Boolean
    fun toFilamentPoint(point: ScenePoint): ScenePoint
  }

  var selectedElementId: Long? = null
  var selectedElementIds: Set<Long> = emptySet()
  var highlightedElementId: Long? = null
  var movePreviewElementId: Long? = null
  var movePreviewDelta: ScenePoint = ScenePoint(0.0, 0.0, 0.0)

  fun selectElement(elementId: Any?) {
    selectedElementId = toLong(elementId)
    selectedElementIds = selectedElementId?.let { setOf(it) } ?: emptySet()
    host.selectionOverlay.setSelection(selectedElementIds, selectedElementId)
    // In Revit and professional CAD viewers, selecting an element does NOT
    // teleport or jump the camera eye/target. The camera view stays completely
    // stationary.
    host.refreshSelectionTintState()
    host.updateStatus()
    host.invalidate()
  }

  fun setSelection(selection: Map<*, *>?) {
    val ids = (selection?.get("ids") as? List<*>)
      ?.mapNotNull { toLong(it) }
      ?.toSet()
      ?: emptySet()
    selectedElementIds = ids
    selectedElementId = toLong(selection?.get("activeId"))?.takeIf { ids.contains(it) }
    host.selectionOverlay.setSelection(selectedElementIds, selectedElementId)
    // In Revit and professional CAD viewers, selecting an element does NOT
    // teleport or jump the camera eye/target. The camera view stays completely
    // stationary.
    host.refreshSelectionTintState()
    host.updateStatus()
    host.invalidate()
  }

  fun updateOrbitTargetForSelection(ids: Set<Long>) {
    val targetBounds = if (ids.isEmpty()) {
      host.sceneMetrics.bounds
    } else {
      host.selectionOverlay.boundsForSelection(ids) ?: return
    }
    val center = ScenePoint(
      (targetBounds.min.x + targetBounds.max.x) * 0.5,
      (targetBounds.min.y + targetBounds.max.y) * 0.5,
      (targetBounds.min.z + targetBounds.max.z) * 0.5,
    )
    if (center == host.orbitCenter) return
    host.orbitCenter = center
    host.nativeOrbitCameraActive = true
    host.updateOrbitCamera()
    host.requestRender(250L)
  }

  fun setObjectMovePreview(payload: Map<*, *>?) {
    val nextId = toLong(payload?.get("elementId"))
    val nextDelta = ScenePoint(
      toDouble(payload?.get("deltaX"))?.takeIf { it.isFinite() } ?: 0.0,
      0.0,
      toDouble(payload?.get("deltaY"))?.takeIf { it.isFinite() } ?: 0.0,
    )
    val previousId = movePreviewElementId
    if (previousId != null && previousId != nextId) {
      applyMovePreviewTransform(previousId, ScenePoint(0.0, 0.0, 0.0))
    }
    movePreviewElementId = nextId
    movePreviewDelta = if (nextId == null) {
      ScenePoint(0.0, 0.0, 0.0)
    } else {
      nextDelta
    }
    if (nextId != null) {
      applyMovePreviewTransform(nextId, movePreviewDelta)
    }
    host.selectionOverlay.setMovePreview(
      nextId,
      movePreviewDelta.x,
      movePreviewDelta.z,
    )
    // A family in a floor plan has no Filament renderable by design. Its
    // preview lives entirely in the Canvas symbol overlay, so submitting a
    // full GPU frame for every finger sample only adds latency. Keep the
    // render path for 3D and for transitions to/from ordinary geometry.
    val symbolOnlyPlanPreview = host.projectionMode == "topDown" &&
      (nextId != null && host.isFamilyPlanObject(nextId) &&
        (previousId == null || host.isFamilyPlanObject(previousId)) ||
        nextId == null && previousId != null && host.isFamilyPlanObject(previousId))
    if (symbolOnlyPlanPreview) {
      host.selectionOverlay.invalidate()
    } else {
      host.renderDirty = true
      host.requestRender()
      host.invalidate()
    }
  }

  fun applyMovePreviewTransform(elementId: Long, delta: ScenePoint) {
    val entry = host.renderables[elementId] ?: return
    val activeEngine = host.engine ?: return
    var transformInstance = activeEngine.transformManager.getInstance(entry.entity)
    if (transformInstance == 0) {
      transformInstance = activeEngine.transformManager.create(entry.entity)
    }
    val transform = FloatArray(16)
    Matrix.setIdentityM(transform, 0)
    // Document plane X/Y maps to Filament X/-Z. The preview changes only the
    // entity transform; vertex/index buffers remain untouched.
    Matrix.translateM(transform, 0, delta.x.toFloat(), 0.0f, -delta.z.toFloat())
    activeEngine.transformManager.setTransform(transformInstance, transform)
  }

  fun setSelectionRectangle(payload: Map<*, *>?) {
    val left = toDouble(payload?.get("left"))
    val top = toDouble(payload?.get("top"))
    val right = toDouble(payload?.get("right"))
    val bottom = toDouble(payload?.get("bottom"))
    if (left == null || top == null || right == null || bottom == null) {
      host.selectionOverlay.clear()
      return
    }
    val density = host.density
    host.selectionOverlay.setRectangle(
      RectF(
        (left * density).toFloat(),
        (top * density).toFloat(),
        (right * density).toFloat(),
        (bottom * density).toFloat(),
      ),
      payload?.get("crossing") as? Boolean ?: false,
    )
  }

  fun setDraftSurface(payload: Map<*, *>?) {
    if (payload == null) {
      host.selectionOverlay.setDraftSurface(null)
      return
    }
    val kind = payload["kind"] as? String ?: "floor"
    val closed = payload["closed"] as? Boolean ?: true
    val boundarySketch = payload["boundarySketch"] as? Boolean ?: false
    val committedPointCount = (payload["committedPointCount"] as? Number)?.toInt()
    val label = payload["label"] as? String
    val areaSquareMeters = (payload["areaSquareMeters"] as? Number)?.toDouble()
    val rawPoints = payload["points"] as? List<*> ?: emptyList<Any>()
    val points = rawPoints.mapNotNull { raw ->
      parsePoint(raw)?.let { host.toFilamentPoint(it) }
    }
    host.selectionOverlay.setDraftSurface(
      NativeSurfaceDraft(
        kind = kind,
        closed = closed,
        boundarySketch = boundarySketch,
        committedPointCount = committedPointCount,
        label = label,
        areaSquareMeters = areaSquareMeters,
        points = points,
      )
    )
  }

  fun highlightElement(elementId: Any?) {
    val nextId = toLong(elementId)
    if (highlightedElementId == nextId) return
    highlightedElementId = nextId
    host.refreshSelectionTintState()
    host.updateStatus()
    host.invalidate()
  }

  fun clearSelectionState() {
    selectedElementId = null
    selectedElementIds = emptySet()
    highlightedElementId = null
    movePreviewElementId = null
    movePreviewDelta = ScenePoint(0.0, 0.0, 0.0)
    host.selectionOverlay.clear()
    host.selectionOverlay.setMovePreview(null, 0.0, 0.0)
  }
}
