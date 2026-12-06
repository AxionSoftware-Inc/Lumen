package com.example.viewer_flutter

import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PointF
import android.graphics.RectF
import android.graphics.DashPathEffect
import android.graphics.Typeface
import android.opengl.Matrix
import android.os.SystemClock
import android.view.MotionEvent
import android.view.View
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.tan
import kotlin.math.sqrt
import com.google.android.filament.Camera

internal class NativeSelectionOverlay(context: Context) : android.view.View(context) {
  private val stroke = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.STROKE
    strokeWidth = context.resources.displayMetrics.density * 2f
  }
  private val fill = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.FILL
  }
  private var rectangle: RectF? = null
  private var crossing = false
  private var draftSurface: NativeSurfaceDraft? = null
  private val draftFillPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL }
  private val draftStrokePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }
  private val draftCandidatePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }
  private val draftVertexWhitePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL; color = Color.WHITE }
  private val draftVertexFillPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL }
  private val draftVertexStrokePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }

  fun setDraftSurface(draft: NativeSurfaceDraft?) {
    draftSurface = draft
    invalidate()
  }
  var shadowsEnabled: Boolean = false
  var showSectionBoxFrame: Boolean = true
  var sunAzimuthDegrees: Double = 135.0
  var sunAltitudeDegrees: Double = 45.0
  var shadowIntensity: Double = 0.38
    set(value) {
      if (field != value) {
        field = value
        invalidate()
      }
    }
  private var objects = emptyList<NativeVisualObject>()
  private var allObjects = emptyList<NativeVisualObject>()
  // The joined plan contour is scene geometry, not camera geometry. Repeating
  // Path.Op(UNION) from onDraw made every pinch sample redo boolean work on the
  // UI thread and could produce unstable rasterization at thin zoom levels.
  // Build it only when the visual scene or category filter changes; camera
  // motion only applies the cheap model-to-screen transform.
  private var joinedPlanWallPath: Path? = null
  private var planShadowPaths: NativePlanWallPainter.PlanShadowPaths? = null
  private val cachedWallProfiles = mutableListOf<List<ScenePoint>>()
  private var planWallPathDirty = true
  private var cachedStairPlans: List<CachedStairPlan>? = null
  private var cachedStairsDirty = true
  private var selectedIds = emptySet<Long>()
  private var activeId: Long? = null
  private var activeLevelId: Long? = null

  fun setActiveLevel(levelId: Long?) {
    if (activeLevelId != levelId) {
      activeLevelId = levelId
      planWallPathDirty = true
      cachedStairsDirty = true
      invalidate()
    }
  }
  private var movePreviewId: Long? = null
  private var movePreviewDx = 0.0
  private var movePreviewDy = 0.0
  private val familySymbolCache = mutableMapOf<String, List<List<NativePlanSymbolCommand>>>()
  private val familyPathCache = mutableMapOf<String, List<Path>>()
  private val reusableOpeningCutPath = Path()
  private val reusableArcRect = RectF()
  private val reusableGlassPath = Path()
  private val familyNormalFill = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.FILL
    color = Color.argb(18, 71, 85, 105)
  }
  private val familyNormalStroke = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.STROKE
    strokeWidth = context.resources.displayMetrics.density * 1.15f
    color = Color.rgb(71, 85, 105)
    strokeJoin = Paint.Join.ROUND
  }
  private val familySelectedFill = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.FILL
    color = Color.argb(42, 37, 99, 235)
  }
  private val familySelectedStroke = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.STROKE
    strokeWidth = context.resources.displayMetrics.density * 2.4f
    color = Color.rgb(37, 99, 235)
    strokeJoin = Paint.Join.ROUND
  }
  private var visibleKinds = emptySet<String>()
  private var levels = emptyList<Pair<String, Double>>()
  private val openingPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.STROKE
    color = Color.rgb(17, 24, 39)
    strokeWidth = context.resources.displayMetrics.density * 1.05f
    strokeCap = Paint.Cap.SQUARE
    strokeJoin = Paint.Join.MITER
  }
  private val windowPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.STROKE
    color = Color.rgb(17, 24, 39)
    strokeWidth = context.resources.displayMetrics.density * 1.35f
    strokeCap = Paint.Cap.SQUARE
    strokeJoin = Paint.Join.MITER
  }
  private val windowGlassFillPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.FILL
    color = Color.argb(40, 56, 189, 248)
  }
  private val windowSillPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.STROKE
    color = Color.rgb(100, 116, 139)
    strokeWidth = context.resources.displayMetrics.density * 1.0f
    strokeCap = Paint.Cap.BUTT
  }
  private val windowSwingPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.STROKE
    color = Color.rgb(59, 130, 246)
    strokeWidth = context.resources.displayMetrics.density * 1.1f
    strokeCap = Paint.Cap.ROUND
  }
  private val windowSwingArcPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.STROKE
    color = Color.argb(120, 59, 130, 246)
    strokeWidth = context.resources.displayMetrics.density * 0.85f
    pathEffect = DashPathEffect(floatArrayOf(context.resources.displayMetrics.density * 4f, context.resources.displayMetrics.density * 3f), 0f)
  }
  private val openingCutPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.FILL
    color = Color.rgb(244, 247, 245)
  }
  private var planOpeningSpecs = emptyList<PlanOpeningSpec>()
  private var sceneBounds = SceneBounds(ScenePoint(0.0, 0.0, 0.0), ScenePoint(0.0, 0.0, 0.0))
  private var center = ScenePoint(0.0, 0.0, 0.0)
  private var yawRadians = 0.0
  private var pitchRadians = 0.0
  private var distance = 12.0
  private var topDownZoom = 8.0
  private var topDown = true
  private var perspective = true
  private var showNativeLevels = true
  private var visualViewProjection: FloatArray? = null
  private val visualViewProjectionBuf = FloatArray(16)
  private var lastIdleLevelInvalidateMs = 0L
  private var wireframe = false
  private var viewportTheme = "light"
  // Filament owns the normal architectural edge batches. Painting the same
  // sampled edges again in the Android overlay made every 2D pan/zoom walk
  // hundreds of projected vertices (and, in elevation/section, recompute
  // face-facing tests) on the UI thread. Keep this overlay path reserved for
  // wireframe and explicit selection feedback.
  private var showObjectEdges = false
  private var hasExternalMeshEdges = false
  private var sectionBoxEnabled = false
  private var sectionBoxMin = ScenePoint(0.0, 0.0, 0.0)
  private var sectionBoxMax = ScenePoint(0.0, 0.0, 0.0)
  private val sectionFill = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.FILL
    color = Color.argb(5, 0, 137, 123)
  }
  private val sectionStroke = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.STROKE
    color = Color.rgb(0, 121, 107)
    strokeWidth = context.resources.displayMetrics.density * 1.6f
  }
  private val sectionHandle = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.FILL
    color = Color.rgb(0, 121, 107)
  }
  private val outline = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.STROKE
    color = Color.rgb(0, 0, 0)
    strokeWidth = context.resources.displayMetrics.density * 1.15f
  }
  private val externalOutline = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.STROKE
    color = Color.rgb(0, 0, 0)
    strokeWidth = context.resources.displayMetrics.density * 1.35f
    strokeCap = Paint.Cap.SQUARE
    strokeJoin = Paint.Join.MITER
  }
  private val selectedOutline = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.STROKE
    color = Color.rgb(37, 99, 235)
    strokeWidth = context.resources.displayMetrics.density * 2.8f
  }
  private val levelPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.STROKE
    color = Color.argb(195, 8, 119, 139)
    strokeWidth = context.resources.displayMetrics.density * 1.2f
  }
  private val levelText = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    color = Color.rgb(8, 119, 139)
    textSize = context.resources.displayMetrics.scaledDensity * 11f
    typeface = Typeface.create(Typeface.MONOSPACE, Typeface.BOLD)
  }
  private val planWallOutline = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.STROKE
    color = Color.argb(150, 24, 39, 52)
    strokeWidth = context.resources.displayMetrics.density * 1.05f
    strokeCap = Paint.Cap.BUTT
    strokeJoin = Paint.Join.MITER
  }
  private val planWallFill = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.FILL
    color = Color.rgb(235, 240, 237)
  }
  private val planStairFill = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.FILL
    color = Color.rgb(248, 250, 252)
  }
  private val planStairFillSelected = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.FILL
    color = Color.rgb(239, 246, 255)
  }
  private val planStairSolidStringer = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.STROKE
    color = Color.rgb(30, 41, 59)
    strokeWidth = context.resources.displayMetrics.density * 1.35f
    strokeCap = Paint.Cap.ROUND
    strokeJoin = Paint.Join.ROUND
  }
  private val planStairDashedStringer = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.STROKE
    color = Color.argb(200, 30, 41, 59)
    strokeWidth = context.resources.displayMetrics.density * 1.15f
    strokeCap = Paint.Cap.ROUND
  }
  private val planStairSolidTread = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.STROKE
    color = Color.rgb(71, 85, 105)
    strokeWidth = context.resources.displayMetrics.density * 1.0f
    strokeCap = Paint.Cap.ROUND
  }
  private val planStairDashedTread = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.STROKE
    color = Color.argb(140, 71, 85, 105)
    strokeWidth = context.resources.displayMetrics.density * 0.9f
    strokeCap = Paint.Cap.ROUND
  }
  private val planStairCutBreak = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.STROKE
    color = Color.rgb(15, 23, 42)
    strokeWidth = context.resources.displayMetrics.density * 1.8f
    strokeCap = Paint.Cap.ROUND
    strokeJoin = Paint.Join.MITER
  }
  private val planStairWalklineSolid = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.STROKE
    color = Color.rgb(15, 23, 42)
    strokeWidth = context.resources.displayMetrics.density * 1.3f
    strokeCap = Paint.Cap.ROUND
    strokeJoin = Paint.Join.ROUND
  }
  private val planStairWalklineDashed = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.STROKE
    color = Color.argb(215, 15, 23, 42)
    strokeWidth = context.resources.displayMetrics.density * 1.1f
    strokeCap = Paint.Cap.ROUND
  }
  private val planStairWalklineArrow = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.FILL
    color = Color.rgb(15, 23, 42)
  }
  private val planStairWalklineText = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    color = Color.rgb(51, 65, 85)
    textSize = context.resources.displayMetrics.scaledDensity * 10f
    typeface = Typeface.create(Typeface.SANS_SERIF, Typeface.BOLD)
  }

  init {
    isClickable = false
  }

  fun setRectangle(value: RectF, isCrossing: Boolean) {
    rectangle = RectF(value)
    crossing = isCrossing
    invalidate()
  }

  fun clear() {
    if (rectangle == null) return
    rectangle = null
    invalidate()
  }

  fun setSectionBox(enabled: Boolean, minPoint: ScenePoint, maxPoint: ScenePoint) {
    sectionBoxEnabled = enabled
    sectionBoxMin = minPoint
    sectionBoxMax = maxPoint
    invalidate()
  }

  fun hitSectionHandle(x: Float, y: Float): String? =
    NativeSectionBoxHelper.hitSectionHandle(
      x = x,
      y = y,
      enabled = sectionBoxEnabled && showSectionBoxFrame,
      topDown = topDown,
      density = resources.displayMetrics.density,
      minPoint = sectionBoxMin,
      maxPoint = sectionBoxMax,
      project = ::project,
    )

  fun sectionAxisDelta(handle: String, dx: Float, dy: Float): Double =
    NativeSectionBoxHelper.sectionAxisDelta(
      handle = handle,
      dx = dx,
      dy = dy,
      minPoint = sectionBoxMin,
      maxPoint = sectionBoxMax,
      project = ::project,
    )

  private fun sectionFaceCenters(): Map<String, ScenePoint> =
    NativeSectionBoxHelper.sectionFaceCenters(sectionBoxMin, sectionBoxMax)

  fun setVisualScene(
    value: List<NativeVisualObject>,
    levelValues: List<Pair<String, Double>>,
    bounds: SceneBounds,
  ) {
    // Keep coverage across every building at city scale. Sampling avoids line
    // soup but never makes a campus fall back to an unannotated old view.
    val stride = max(1, (value.size + 649) / 650)
    val isLargeScene = value.size > 200
    hasExternalMeshEdges = !isLargeScene && value.any {
      it.metadata["external_mesh"] == "true" && it.metadata["native_cache"] != "true"
    }
    allObjects = value
    val sampledObjects = value.filterIndexed { index, _ -> index % stride == 0 }
    val externalObjects = if (isLargeScene) emptyList() else value.filter { it.metadata["external_mesh"] == "true" }
    // A large scene may be sampled for the lightweight Canvas overlay. Never
    // let that sampling omit the imported mesh that the user is inspecting in small scenes.
    // In large scenes, Filament already renders all edge batches directly on GPU.
    objects = (sampledObjects + externalObjects).distinctBy { it.elementId ?: it.hashCode().toLong() }
    planOpeningSpecs = buildPlanOpeningSpecs(value)
    levels = levelValues
    sceneBounds = bounds
    planWallPathDirty = true
    cachedStairsDirty = true
    invalidate()
  }

  fun removeElements(ids: Set<Long>) {
    if (ids.isEmpty()) return
    allObjects = allObjects.filterNot { it.elementId != null && ids.contains(it.elementId) }
    objects = objects.filterNot { it.elementId != null && ids.contains(it.elementId) }
    planOpeningSpecs = planOpeningSpecs.filterNot { it.elementId != null && ids.contains(it.elementId) }
    selectedIds = selectedIds - ids
    if (activeId != null && ids.contains(activeId)) {
      activeId = null
    }
    planWallPathDirty = true
    cachedStairsDirty = true
    invalidate()
  }

  fun patchElements(removedIds: Set<Long>, updatedObjects: List<NativeVisualObject>) {
    if (removedIds.isEmpty() && updatedObjects.isEmpty()) return
    val touchedIds = LinkedHashSet<Long>(removedIds.size + updatedObjects.size)
    touchedIds.addAll(removedIds)
    for (obj in updatedObjects) {
      obj.elementId?.let(touchedIds::add)
    }
    allObjects = allObjects.filterNot { it.elementId != null && touchedIds.contains(it.elementId) } + updatedObjects
    objects = objects.filterNot { it.elementId != null && touchedIds.contains(it.elementId) } + updatedObjects
    planOpeningSpecs = planOpeningSpecs.filterNot {
      it.elementId != null && touchedIds.contains(it.elementId)
    } + buildPlanOpeningSpecs(updatedObjects)
    if (removedIds.isNotEmpty()) {
      selectedIds = selectedIds - removedIds
      if (activeId != null && removedIds.contains(activeId)) {
        activeId = null
      }
    }
    planWallPathDirty = true
    cachedStairsDirty = true
    invalidate()
  }

  fun boundsForSelection(ids: Set<Long>): SceneBounds? {
    return allObjects
      .asSequence()
      .filter { objectData ->
        objectData.elementId != null && ids.contains(objectData.elementId)
      }
      .map { it.bounds }
      .reduceOrNull { first, second ->
        SceneBounds(
          min = ScenePoint(
            min(first.min.x, second.min.x),
            min(first.min.y, second.min.y),
            min(first.min.z, second.min.z),
          ),
          max = ScenePoint(
            max(first.max.x, second.max.x),
            max(first.max.y, second.max.y),
            max(first.max.z, second.max.z),
          ),
        )
      }
  }

  fun pickElementAt(x: Float, y: Float, visibleKinds: Set<String>): Long? =
    NativeSelectionPicker.pickElementAt(
      x = x,
      y = y,
      visibleKinds = visibleKinds,
      allObjects = allObjects,
      topDown = topDown,
      activeLevelId = activeLevelId,
      topDownZoom = topDownZoom,
      center = center,
      width = width,
      height = height,
      displayDensity = resources.displayMetrics.density,
      project = ::project,
    )

  fun pickByCameraRay(
    camera: Camera?,
    x: Float,
    y: Float,
    visibleKinds: Set<String>,
  ): Long? = NativeSelectionPicker.pickByCameraRay(
    camera = camera,
    x = x,
    y = y,
    visibleKinds = visibleKinds,
    allObjects = allObjects,
    topDown = topDown,
    activeLevelId = activeLevelId,
    width = width,
    height = height,
  )

  fun liveCameraRay(x: Float, y: Float): NativeCameraRay? =
    NativeSelectionPicker.liveCameraRay(
      x = x,
      y = y,
      width = width,
      height = height,
      center = center,
      distance = distance,
      pitchRadians = pitchRadians,
      yawRadians = yawRadians,
      perspective = perspective,
      topDown = topDown,
      topDownZoom = topDownZoom,
    )

  fun pickByLiveCameraRay(x: Float, y: Float, visibleKinds: Set<String>): Long? =
    NativeSelectionPicker.pickByLiveCameraRay(
      x = x,
      y = y,
      visibleKinds = visibleKinds,
      allObjects = allObjects,
      topDown = topDown,
      activeLevelId = activeLevelId,
      width = width,
      height = height,
      center = center,
      distance = distance,
      pitchRadians = pitchRadians,
      yawRadians = yawRadians,
      perspective = perspective,
      topDownZoom = topDownZoom,
    )

  fun pickOverriddenByLiveCameraRay(
    x: Float,
    y: Float,
    visibleKinds: Set<String>,
    overrideIds: Set<Long>,
  ): Long? {
    if (overrideIds.isEmpty()) return null
    val subset = allObjects.filter { it.elementId != null && it.elementId in overrideIds }
    if (subset.isEmpty()) return null
    return NativeSelectionPicker.pickByLiveCameraRay(
      x = x,
      y = y,
      visibleKinds = visibleKinds,
      allObjects = subset,
      topDown = topDown,
      activeLevelId = activeLevelId,
      width = width,
      height = height,
      center = center,
      distance = distance,
      pitchRadians = pitchRadians,
      yawRadians = yawRadians,
      perspective = perspective,
      topDownZoom = topDownZoom,
    )
  }

  fun clearVisualScene() {
    objects = emptyList()
    allObjects = emptyList()
    joinedPlanWallPath = null
    planWallPathDirty = true
    cachedStairPlans = null
    cachedStairsDirty = true
    hasExternalMeshEdges = false
    visibleKinds = emptySet()
    planOpeningSpecs = emptyList()
    movePreviewId = null
    movePreviewDx = 0.0
    movePreviewDy = 0.0
    familySymbolCache.clear()
    familyPathCache.clear()
    levels = emptyList()
    invalidate()
  }

  fun setSelection(ids: Set<Long>, active: Long?) {
    selectedIds = ids
    activeId = active
    val selected = allObjects.filter { objectData ->
      val id = objectData.elementId
      id != null && (ids.contains(id) || NativeBimCacheBridge.virtualIfcPartSourceId(id)?.let { ids.contains(it) } == true)
    }
    objects = (objects + selected).distinctBy { it.elementId ?: it.hashCode().toLong() }
    invalidate()
  }

  fun setMovePreview(elementId: Long?, deltaX: Double, deltaY: Double) {
    movePreviewId = elementId
    movePreviewDx = if (deltaX.isFinite()) deltaX else 0.0
    movePreviewDy = if (deltaY.isFinite()) deltaY else 0.0
    invalidate()
  }

  fun setDisplayStyle(style: String) {
    wireframe = style == "wireframe"
    // Solid uses only canonical, front-facing crease/silhouette lines. Canvas
    // line width is density-aware, unlike GPU line primitives on Android.
    // Solid borders are a depth-tested Filament mesh. The overlay is retained
    // for Wire and selected-object feedback only.
    // External mesh imports need a small screen-space fallback because their
    // Filament edge prisms can be depth-occluded by coplanar FBX faces on
    // mobile drivers. Architectural BIM edges stay GPU-only for performance.
    showObjectEdges = style == "wireframe" || hasExternalMeshEdges
    outline.color = when (style) {
      "wireframe" -> Color.argb(225, 18, 30, 42)
      "solid" -> Color.argb(170, 37, 51, 65)
      else -> Color.TRANSPARENT
    }
    outline.strokeWidth = resources.displayMetrics.density * if (wireframe) 1.45f else 1.6f
    invalidate()
  }

  fun setVisibleKinds(kinds: Set<String>) {
    visibleKinds = kinds.map(::normalizeKind).toSet()
    planWallPathDirty = true
    cachedStairsDirty = true
    invalidate()
  }

  fun setViewportTheme(theme: String) {
    viewportTheme = when (theme) {
      "standardDark", "amoledBlack" -> theme
      else -> "light"
    }
    val dark = viewportTheme != "light"
    outline.color = if (dark) Color.argb(210, 218, 226, 231) else Color.argb(155, 24, 39, 52)
    planWallOutline.color = if (dark) Color.argb(190, 218, 226, 231) else Color.argb(150, 24, 39, 52)
    planWallFill.color = if (dark) {
      if (viewportTheme == "amoledBlack") Color.rgb(24, 28, 30) else Color.rgb(61, 70, 73)
    } else {
      Color.rgb(235, 240, 237)
    }
    externalOutline.color = if (dark) Color.argb(235, 226, 235, 238) else Color.argb(232, 28, 45, 55)
    openingPaint.color = if (dark) Color.rgb(220, 228, 232) else Color.rgb(17, 24, 39)
    windowPaint.color = if (dark) Color.rgb(190, 211, 219) else Color.rgb(17, 24, 39)
    openingCutPaint.color = if (dark) {
      if (viewportTheme == "amoledBlack") Color.BLACK else Color.rgb(32, 36, 39)
    } else {
      Color.rgb(244, 247, 245)
    }
    invalidate()
  }

  fun setVisualCamera(
    center: ScenePoint,
    yawRadians: Double,
    pitchRadians: Double,
    distance: Double,
    topDownZoom: Double,
    topDown: Boolean,
    perspective: Boolean,
    showNativeLevels: Boolean,
    viewProjection: FloatArray? = null,
  ) {
    this.center = center
    this.yawRadians = yawRadians
    this.pitchRadians = pitchRadians
    this.distance = distance
    this.topDownZoom = topDownZoom
    this.topDown = topDown
    this.perspective = perspective
    this.showNativeLevels = showNativeLevels
    this.visualViewProjection = if (viewProjection != null && viewProjection.size >= 16) {
      System.arraycopy(viewProjection, 0, visualViewProjectionBuf, 0, 16)
      visualViewProjectionBuf
    } else {
      null
    }
    val alwaysNeedsOverlay =
      topDown ||
        sectionBoxEnabled ||
        selectedIds.isNotEmpty() ||
        wireframe ||
        draftSurface != null
    if (alwaysNeedsOverlay) {
      invalidate()
    } else if (showNativeLevels && levels.isNotEmpty()) {
      val now = SystemClock.uptimeMillis()
      if (now - lastIdleLevelInvalidateMs >= 66L) {
        lastIdleLevelInvalidateMs = now
        invalidate()
      }
    }
  }

  override fun onDraw(canvas: Canvas) {
    super.onDraw(canvas)
    drawAuthoringEdges(canvas)
    drawPlanStairs(canvas)
    drawPlanFamilySymbols(canvas)
    // NativeSelectionOverlay is the single owner of committed 2D opening
    // symbols on Android. Flutter keeps only draft/selection overlays, so
    // doors and windows are not painted twice on every plan frame.
    drawPlanOpeningSymbols(canvas)
    drawDraftSurface(canvas)
    drawSectionBox(canvas)
    val rect = rectangle ?: return
    val color = if (crossing) Color.rgb(245, 158, 11) else Color.rgb(37, 99, 235)
    fill.color = Color.argb(40, Color.red(color), Color.green(color), Color.blue(color))
    stroke.color = color
    canvas.drawRect(rect, fill)
    canvas.drawRect(rect, stroke)
  }

  private fun drawDraftSurface(canvas: Canvas) {
    NativeDraftSurfacePainter.drawDraftSurface(
      canvas = canvas,
      context = context,
      surface = draftSurface,
      draftFillPaint = draftFillPaint,
      draftStrokePaint = draftStrokePaint,
      draftCandidatePaint = draftCandidatePaint,
      draftVertexFillPaint = draftVertexFillPaint,
      draftVertexStrokePaint = draftVertexStrokePaint,
      draftVertexWhitePaint = draftVertexWhitePaint,
      project = ::project,
    )
  }

  private fun drawSectionBox(canvas: Canvas) {
    if (!showSectionBoxFrame) return
    NativeSectionBoxHelper.drawSectionBox(
      canvas = canvas,
      enabled = sectionBoxEnabled,
      topDown = topDown,
      resources = resources,
      minPoint = sectionBoxMin,
      maxPoint = sectionBoxMax,
      sectionFill = sectionFill,
      sectionStroke = sectionStroke,
      sectionHandle = sectionHandle,
      project = ::project,
    )
  }

  private fun drawAuthoringEdges(canvas: Canvas) {
    if (width <= 1 || height <= 1) return
    if (topDown) {
      drawPlanWallContours(canvas)
      // In 2D floor plan mode, architectural walls, openings, stairs and symbols are
      // rendered via dedicated 2D paths. Bypassing 3D object edge loops stops CPU lag.
      if (selectedIds.isEmpty()) return
    } else {
      drawNativeLevels(canvas)
      // In 3D isometric/perspective, Filament already renders all architectural and mesh
      // edges via hardware batched draw calls on the GPU. The 2D Canvas overlay should only draw
      // outline feedback for selected objects or explicit wireframe mode.
      if (!wireframe && selectedIds.isEmpty()) return
    }

    val targets = if (!wireframe && selectedIds.isNotEmpty()) {
      // Fast path: only process the explicitly selected objects (typically 1 to 5),
      // completely skipping thousands of unselected objects.
      objects.filter { objectData ->
        objectData.elementId != null && (selectedIds.contains(objectData.elementId) ||
          NativeBimCacheBridge.virtualIfcPartSourceId(objectData.elementId)?.let { selectedIds.contains(it) } == true)
      }
    } else {
      objects
    }

    for (objectData in targets) {
      if (visibleKinds.isNotEmpty() &&
        !visibleKinds.contains(normalizeKind(objectData.kind))
      ) continue
      val selected = objectData.elementId != null && (selectedIds.contains(objectData.elementId) ||
        NativeBimCacheBridge.virtualIfcPartSourceId(objectData.elementId)?.let { selectedIds.contains(it) } == true)
      // Family instances use their compact semantic plan symbol in 2D. Their
      // fallback bounds are retained for picking, but must not be painted as
      // a second outline over the symbol (or it becomes a noisy rectangle).
      val familyPlanObject = topDown &&
        (normalizeKind(objectData.kind) == "column" || normalizeKind(objectData.kind) == "proxy") &&
        !objectData.metadata["family_asset_id"].isNullOrBlank()
      if (familyPlanObject) continue
      val externalMesh = objectData.metadata["external_mesh"] == "true"
      // The Android overlay is a semantic interaction layer, not a second
      // renderer. In Solid/Shaded it must never paint native-cache bounds:
      // those envelopes are not architectural edges and make filled IFC
      // models look like wireframe. External mesh imports are different: an
      // FBX/OBJ/GLB often has smooth or split topology, so its bounded,
      // deterministic feature-edge fallback is the only lightweight way to
      // preserve a readable model outline on tablet GPUs. Keep that fallback
      // enabled only for explicitly identified external meshes.
      if (!wireframe && !selected && (!externalMesh || !showObjectEdges || allObjects.size > 200)) continue
      // Do not project sampled geometry for the normal path. Filament already
      // owns the batched architectural edges; this Android overlay is only
      // needed for wireframe or selected-object feedback.
      val projected = objectData.points.map(::project)
      val edgePaint = when {
        selected -> selectedOutline
        externalMesh -> externalOutline
        else -> outline
      }
      if (selected && objectData.featureEdges.isEmpty()) {
        if (objectData.triangles.isNotEmpty() && objectData.points.size > 8) {
          val fillPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.argb(85, 37, 99, 235)
            style = Paint.Style.FILL
          }
          val triPath = Path()
          for (tri in objectData.triangles) {
            if (tri.size < 3) continue
            val p0 = projected.getOrNull(tri[0]) ?: continue
            val p1 = projected.getOrNull(tri[1]) ?: continue
            val p2 = projected.getOrNull(tri[2]) ?: continue
            triPath.moveTo(p0.x, p0.y)
            triPath.lineTo(p1.x, p1.y)
            triPath.lineTo(p2.x, p2.y)
            triPath.close()
          }
          canvas.drawPath(triPath, fillPaint)
          val meshEdges = RenderSceneEdgeTopology.featureEdges(
            objectData.points,
            objectData.triangles,
            creaseDotThreshold = 0.80,
            includeBoundaryEdges = true,
          )
          val edgePath = Path()
          for (edge in meshEdges) {
            val first = projected.getOrNull(edge.first) ?: continue
            val second = projected.getOrNull(edge.second) ?: continue
            edgePath.moveTo(first.x, first.y)
            edgePath.lineTo(second.x, second.y)
          }
          canvas.drawPath(edgePath, edgePaint)
        } else {
          val min = objectData.bounds.min
          val max = objectData.bounds.max
          val corners = arrayOf(
            project(ScenePoint(min.x, min.y, min.z)),
            project(ScenePoint(max.x, min.y, min.z)),
            project(ScenePoint(max.x, max.y, min.z)),
            project(ScenePoint(min.x, max.y, min.z)),
            project(ScenePoint(min.x, min.y, max.z)),
            project(ScenePoint(max.x, min.y, max.z)),
            project(ScenePoint(max.x, max.y, max.z)),
            project(ScenePoint(min.x, max.y, max.z)),
          )
          val boxEdges = arrayOf(
            0 to 1, 1 to 2, 2 to 3, 3 to 0,
            4 to 5, 5 to 6, 6 to 7, 7 to 4,
            0 to 4, 1 to 5, 2 to 6, 3 to 7,
          )
          for ((a, b) in boxEdges) {
            val pa = corners[a]
            val pb = corners[b]
            if (pa != null && pb != null) {
              canvas.drawLine(pa.x, pa.y, pb.x, pb.y, edgePaint)
            }
          }
        }
      } else {
        for (edge in objectData.featureEdges) {
          if (!wireframe && !selected && !externalMesh && !isVisibleSolidEdge(objectData, edge)) continue
          val first = projected.getOrNull(edge.first)
          val second = projected.getOrNull(edge.second)
          if (first != null && second != null) {
            canvas.drawLine(first.x, first.y, second.x, second.y, edgePaint)
          }
        }
      }
    }
  }

  private fun drawNativeLevels(canvas: Canvas) {
    if (!showNativeLevels || topDown || levels.isEmpty()) return
    val widthSpan = max(sceneBounds.max.x - sceneBounds.min.x, 1.0)
    val backZ = sceneBounds.max.z
    for ((name, elevation) in levels) {
      // Level annotation is documentation, not geometry. Keep it in a
      // dedicated exterior gutter instead of drawing through the model;
      // Canvas has no Filament depth buffer and otherwise appears on the
      // far side of a building while orbiting.
      val first = project(ScenePoint(sceneBounds.min.x - widthSpan * 0.30, elevation, backZ))
      val second = project(ScenePoint(sceneBounds.min.x - widthSpan * 0.06, elevation, backZ))
      if (first != null && second != null) {
        canvas.drawLine(first.x, first.y, second.x, second.y, levelPaint)
        canvas.drawText(name, first.x + 6f, first.y - 5f, levelText)
      }
    }
  }

  /**
   * Floor-plan wall linework is a documentation overlay, not a second wall
   * renderer. The depth-tested Filament ribbon can be hidden by a slab or a
   * neighbouring storey even though the wall belongs to the active cut band.
   * Reproject the authoritative joined profile here so every wall remains
   * readable and stable while the plan camera pans or zooms.
   */
  private fun drawPlanWallContours(canvas: Canvas) {
    if (planWallPathDirty) rebuildPlanWallPath()
    NativePlanWallPainter.drawPlanWallContours(
      canvas = canvas,
      context = context,
      joinedPath = joinedPlanWallPath,
      shadowPaths = planShadowPaths,
      shadowsEnabled = shadowsEnabled,
      wireframe = wireframe,
      sunAzimuthDegrees = sunAzimuthDegrees,
      sunAltitudeDegrees = sunAltitudeDegrees,
      shadowIntensity = shadowIntensity,
      planWallFill = planWallFill,
      planWallOutline = planWallOutline,
      project = ::project,
    )
  }

  private fun rebuildPlanWallPath() {
    planWallPathDirty = false
    joinedPlanWallPath = NativePlanWallPainter.rebuildPlanWallPath(
      allObjects = allObjects,
      visibleKinds = visibleKinds,
      activeLevelId = activeLevelId,
      cachedWallProfiles = cachedWallProfiles,
      sourcePlanPoint = ::sourcePlanPoint,
    )
    planShadowPaths = NativePlanWallPainter.rebuildPlanShadowPaths(
      allObjects = allObjects,
      visibleKinds = visibleKinds,
      activeLevelId = activeLevelId,
      wallPath = joinedPlanWallPath,
    )
  }

  private fun familyModelPaths(svg: String?): List<Path> =
    NativePlanFamilyPainter.familyModelPaths(svg, familyPathCache, familySymbolCache)

  private fun drawPlanFamilySymbols(canvas: Canvas) {
    NativePlanFamilyPainter.drawPlanFamilySymbols(
      canvas = canvas,
      topDown = topDown,
      width = width,
      height = height,
      topDownZoom = topDownZoom,
      resources = resources,
      allObjects = allObjects,
      visibleKinds = visibleKinds,
      activeLevelId = activeLevelId,
      center = center,
      movePreviewId = movePreviewId,
      movePreviewDx = movePreviewDx,
      movePreviewDy = movePreviewDy,
      selectedIds = selectedIds,
      familyNormalFill = familyNormalFill,
      familySelectedFill = familySelectedFill,
      familyNormalStroke = familyNormalStroke,
      familySelectedStroke = familySelectedStroke,
      familyPathCache = familyPathCache,
      familySymbolCache = familySymbolCache,
    )
  }

  private fun familyPlanPaths(svg: String?): List<List<NativePlanSymbolCommand>> =
    NativePlanFamilyPainter.familyPlanPaths(svg, familySymbolCache)

  private fun drawPlanOpeningSymbols(canvas: Canvas) {
    if (!topDown) return
    NativePlanOpeningPainter.drawPlanOpeningSymbols(
      canvas = canvas,
      context = context,
      planOpeningSpecs = planOpeningSpecs,
      selectedIds = selectedIds,
      activeLevelId = activeLevelId,
      reusableOpeningCutPath = reusableOpeningCutPath,
      reusableGlassPath = reusableGlassPath,
      reusableArcRect = reusableArcRect,
      openingCutPaint = openingCutPaint,
      openingPaint = openingPaint,
      windowPaint = windowPaint,
      windowSillPaint = windowSillPaint,
      windowGlassFillPaint = windowGlassFillPaint,
      windowSwingPaint = windowSwingPaint,
      windowSwingArcPaint = windowSwingArcPaint,
      sourcePlanPoint = ::sourcePlanPoint,
      project = ::project,
    )
  }

  private fun drawPlanSlideArrow(
    canvas: Canvas,
    x1: Float,
    y1: Float,
    x2: Float,
    y2: Float,
    paint: Paint,
  ) {
    NativePlanOpeningPainter.drawPlanSlideArrow(canvas, context, x1, y1, x2, y2, paint)
  }

  private fun buildPlanOpeningSpecs(value: List<NativeVisualObject>): List<PlanOpeningSpec> =
    NativePlanOpeningPainter.buildPlanOpeningSpecs(value)


  private fun drawDashedLine(
    canvas: Canvas,
    x1: Float,
    y1: Float,
    x2: Float,
    y2: Float,
    paint: Paint,
    dashDp: Float = 4f,
    gapDp: Float = 3f,
  ) {
    NativePlanStairPainter.drawDashedLine(canvas, context, x1, y1, x2, y2, paint, dashDp, gapDp)
  }

  private fun rebuildPlanStairsCache() {
    cachedStairPlans = NativePlanStairPainter.rebuildPlanStairsCache(allObjects)
    cachedStairsDirty = false
  }

  private fun drawPlanStairs(canvas: Canvas) {
    if (!topDown) return
    if (visibleKinds.isNotEmpty() && !visibleKinds.contains("stair")) return
    if (cachedStairsDirty || cachedStairPlans == null) {
      rebuildPlanStairsCache()
    }
    NativePlanStairPainter.drawPlanStairs(
      canvas = canvas,
      context = context,
      cachedStairPlans = cachedStairPlans,
      selectedIds = selectedIds,
      activeLevelId = activeLevelId,
      planStairFill = planStairFill,
      planStairFillSelected = planStairFillSelected,
      planStairSolidStringer = planStairSolidStringer,
      planStairDashedStringer = planStairDashedStringer,
      planStairSolidTread = planStairSolidTread,
      planStairDashedTread = planStairDashedTread,
      planStairCutBreak = planStairCutBreak,
      planStairWalklineSolid = planStairWalklineSolid,
      planStairWalklineDashed = planStairWalklineDashed,
      planStairWalklineArrow = planStairWalklineArrow,
      planStairWalklineText = planStairWalklineText,
      sourcePlanPoint = ::sourcePlanPoint,
      project = ::project,
    )
  }

  private fun sourcePlanPoint(x: Double, y: Double): ScenePoint =
    ScenePoint(x, 0.0, -y)

  private fun isVisibleSolidEdge(
    objectData: NativeVisualObject,
    edge: NativeVisualEdge,
  ): Boolean {
    if (topDown) return true
    val cosPitch = cos(pitchRadians)
    val eye = ScenePoint(
      center.x + distance * cosPitch * cos(yawRadians),
      center.y + distance * sin(pitchRadians),
      center.z + distance * cosPitch * sin(yawRadians),
    )
    val facing = mutableListOf<Boolean>()
    for (triangleIndex in edge.triangleIndices) {
      val triangle = objectData.triangles.getOrNull(triangleIndex) ?: continue
      val a = objectData.points[triangle[0]]
      val b = objectData.points[triangle[1]]
      val c = objectData.points[triangle[2]]
      val normal = overlayTriangleNormal(a, b, c)
      val centroidX = (a.x + b.x + c.x) / 3.0
      val centroidY = (a.y + b.y + c.y) / 3.0
      val centroidZ = (a.z + b.z + c.z) / 3.0
      facing += normal[0] * (eye.x - centroidX) +
        normal[1] * (eye.y - centroidY) +
        normal[2] * (eye.z - centroidZ) > 1e-5
    }
    if (facing.isEmpty()) return false
    // An open boundary is visible only when its face faces the camera. An
    // edge between front/back faces is a real silhouette. Keep only very
    // sharp front-facing corners as architectural creases.
    if (facing.size == 1) return facing.first()
    if (facing.any() && facing.any { !it }) return true
    return edge.sharp && facing.all { it }
  }

  private fun overlayTriangleNormal(
    a: ScenePoint,
    b: ScenePoint,
    c: ScenePoint,
  ): DoubleArray {
    val abX = b.x - a.x; val abY = b.y - a.y; val abZ = b.z - a.z
    val acX = c.x - a.x; val acY = c.y - a.y; val acZ = c.z - a.z
    val x = abY * acZ - abZ * acY
    val y = abZ * acX - abX * acZ
    val z = abX * acY - abY * acX
    val length = kotlin.math.sqrt(x * x + y * y + z * z)
    return if (length <= 1e-9) {
      doubleArrayOf(0.0, 0.0, 0.0)
    } else {
      doubleArrayOf(x / length, y / length, z / length)
    }
  }

  private fun project(point: ScenePoint): android.graphics.PointF? {
    // Use Filament's live view-projection matrix whenever it is available.
    // The manual orbit formula below is retained only for the short startup
    // window before the camera has a valid viewport. This prevents Inspector
    // and level annotations from drifting while the real model rotates.
    //
    // A plan is different: the wall documentation contour is intentionally
    // painted by this Canvas overlay while Filament hides the 3D wall faces.
    // Reading the live GPU matrix for that contour can be one frame behind the
    // pinch gesture, so the linework briefly lands on two adjacent raster
    // positions and shimmers. The deterministic top-down camera formula below
    // shares the same center/zoom state as updateOrbitCamera and keeps the
    // entire plan overlay in one coordinate space during motion.
    if (!topDown) visualViewProjection?.let { matrix ->
      if (matrix.size >= 16) {
        val clip = FloatArray(4)
        Matrix.multiplyMV(
          clip,
          0,
          matrix,
          0,
          floatArrayOf(point.x.toFloat(), point.y.toFloat(), point.z.toFloat(), 1f),
          0,
        )
        val clipW = clip[3]
        if (clipW.isFinite() && clipW > 1.0e-6f) {
          val ndcX = clip[0] / clipW
          val ndcY = clip[1] / clipW
          if (ndcX.isFinite() && ndcY.isFinite()) {
            return android.graphics.PointF(
              (((ndcX + 1f) * 0.5f) * width).toFloat(),
              (((1f - ndcY) * 0.5f) * height).toFloat(),
            )
          }
        }
      }
    }
    val aspect = width.toDouble() / max(height, 1).toDouble()
    if (topDown) {
      val halfHeight = max(topDownZoom, 0.001)
      val halfWidth = halfHeight * aspect
      return android.graphics.PointF(
        ((point.x - center.x) / halfWidth * 0.5 + 0.5).times(width).toFloat(),
        ((point.z - center.z) / halfHeight * 0.5 + 0.5).times(height).toFloat(),
      )
    }
    val cosPitch = cos(pitchRadians)
    val eye = ScenePoint(
      center.x + distance * cosPitch * cos(yawRadians),
      center.y + distance * sin(pitchRadians),
      center.z + distance * cosPitch * sin(yawRadians),
    )
    val forward = normalize(ScenePoint(center.x - eye.x, center.y - eye.y, center.z - eye.z))
    val right = normalize(cross(forward, ScenePoint(0.0, 1.0, 0.0)))
    val up = cross(right, forward)
    val relative = ScenePoint(point.x - eye.x, point.y - eye.y, point.z - eye.z)
    val x = dot(relative, right)
    val y = dot(relative, up)
    val depth = dot(relative, forward)
    if (depth <= 0.01) return null
    val (screenX, screenY) = if (perspective) {
      val tangent = tan(Math.toRadians(45.0) * 0.5)
      (x / (depth * tangent * aspect)) to (y / (depth * tangent))
    } else {
      val halfHeight = max(distance * 0.6, 2.0)
      (x / (halfHeight * aspect)) to (y / halfHeight)
    }
    return android.graphics.PointF(
      ((screenX * 0.5 + 0.5) * width).toFloat(),
      ((0.5 - screenY * 0.5) * height).toFloat(),
    )
  }

  private fun dot(first: ScenePoint, second: ScenePoint): Double =
    first.x * second.x + first.y * second.y + first.z * second.z

  private fun cross(first: ScenePoint, second: ScenePoint): ScenePoint = ScenePoint(
    first.y * second.z - first.z * second.y,
    first.z * second.x - first.x * second.z,
    first.x * second.y - first.y * second.x,
  )

  private fun normalize(value: ScenePoint): ScenePoint {
    val length = kotlin.math.sqrt(dot(value, value))
    return if (length <= 1e-9) ScenePoint(0.0, 0.0, 0.0) else ScenePoint(value.x / length, value.y / length, value.z / length)
  }
}
