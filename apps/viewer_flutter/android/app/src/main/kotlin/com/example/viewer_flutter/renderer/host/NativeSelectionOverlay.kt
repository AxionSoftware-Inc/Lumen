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
  var shadowsEnabled: Boolean = true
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
  private val cachedWallProfiles = mutableListOf<List<ScenePoint>>()
  private var planWallPathDirty = true
  private data class CachedStairPlan(
    val elementId: Long?,
    val landings: List<List<PlanPoint2D>>,
    val flights: List<PlanStairFlightGeom>,
    val cutBreakSegments: List<Pair<PlanPoint2D, PlanPoint2D>>,
    val fullWalkline: List<PlanPoint2D>,
  )
  private var cachedStairPlans: List<CachedStairPlan>? = null
  private var cachedStairsDirty = true
  private var selectedIds = emptySet<Long>()
  private var activeId: Long? = null
  private var activeLevelId: Long? = null

  fun setActiveLevel(levelId: Long?) {
    activeLevelId = levelId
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

  fun hitSectionHandle(x: Float, y: Float): String? {
    if (!sectionBoxEnabled || topDown) return null
    val touch = PointF(x, y)
    val radius = resources.displayMetrics.density * 48f
    return sectionFaceCenters().mapNotNull { (name, point) ->
      val projected = project(point) ?: return@mapNotNull null
      name to kotlin.math.hypot((projected.x - touch.x).toDouble(), (projected.y - touch.y).toDouble())
    }.filter { it.second <= radius }.minByOrNull { it.second }?.first
  }

  fun sectionAxisDelta(handle: String, dx: Float, dy: Float): Double {
    val centerPoint = sectionFaceCenters()[handle] ?: return 0.0
    val axis = when (handle.firstOrNull()) {
      'x' -> ScenePoint(1.0, 0.0, 0.0)
      'y' -> ScenePoint(0.0, 1.0, 0.0)
      else -> ScenePoint(0.0, 0.0, 1.0)
    }
    val first = project(centerPoint) ?: return 0.0
    val second = project(ScenePoint(centerPoint.x + axis.x, centerPoint.y + axis.y, centerPoint.z + axis.z)) ?: return 0.0
    val sx = (second.x - first.x).toDouble()
    val sy = (second.y - first.y).toDouble()
    val lengthSquared = sx * sx + sy * sy
    if (lengthSquared < 1.0e-6) return 0.0
    return (dx * sx + dy * sy) / lengthSquared
  }

  private fun sectionFaceCenters(): Map<String, ScenePoint> {
    val midX = (sectionBoxMin.x + sectionBoxMax.x) * 0.5
    val midY = (sectionBoxMin.y + sectionBoxMax.y) * 0.5
    val midZ = (sectionBoxMin.z + sectionBoxMax.z) * 0.5
    return mapOf(
      "xMin" to ScenePoint(sectionBoxMin.x, midY, midZ),
      "xMax" to ScenePoint(sectionBoxMax.x, midY, midZ),
      "yMin" to ScenePoint(midX, sectionBoxMin.y, midZ),
      "yMax" to ScenePoint(midX, sectionBoxMax.y, midZ),
      "zMin" to ScenePoint(midX, midY, sectionBoxMin.z),
      "zMax" to ScenePoint(midX, midY, sectionBoxMax.z),
    )
  }

  fun setVisualScene(
    value: List<NativeVisualObject>,
    levelValues: List<Pair<String, Double>>,
    bounds: SceneBounds,
  ) {
    // Keep coverage across every building at city scale. Sampling avoids line
    // soup but never makes a campus fall back to an unannotated old view.
    val stride = max(1, (value.size + 649) / 650)
    hasExternalMeshEdges = value.any {
      it.metadata["external_mesh"] == "true" && it.metadata["native_cache"] != "true"
    }
    allObjects = value
    val sampledObjects = value.filterIndexed { index, _ -> index % stride == 0 }
    val externalObjects = value.filter { it.metadata["external_mesh"] == "true" }
    // A large scene may be sampled for the lightweight Canvas overlay. Never
    // let that sampling omit the imported mesh that the user is inspecting.
    objects = (sampledObjects + externalObjects).distinctBy { it.elementId ?: it.hashCode().toLong() }
    planOpeningSpecs = buildPlanOpeningSpecs(value)
    levels = levelValues
    sceneBounds = bounds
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

  private fun selectionTierForKind(kind: String, metadata: Map<String, String>): Int {
    val norm = kind.trim().lowercase()
    if (norm == "door" || norm == "window" || norm == "opening") return 0
    if (norm in setOf("proxy", "column", "furniture", "fixture", "casework", "equipment", "generic", "stair") ||
      !metadata["family_asset_id"].isNullOrBlank() ||
      !metadata["property.family_asset_id"].isNullOrBlank() ||
      !metadata["family_plan_svg"].isNullOrBlank()
    ) return 1
    if (norm == "wall") return 2
    if (norm in setOf("floor", "ceiling", "roof")) return 3
    if (norm == "room") return 4
    return 5
  }

  /// Native navigation changes the Filament camera without a Flutter frame.
  /// Pick in this same projection space so a single tap always targets the
  /// visible object rather than a stale fallback-camera approximation.
  fun pickElementAt(x: Float, y: Float, visibleKinds: Set<String>): Long? {
    var bestId: Long? = null
    var bestTier = Int.MAX_VALUE
    var bestScore = Double.POSITIVE_INFINITY
    val point = PointF(x, y)
    val tolerance = resources.displayMetrics.density * 16f
    val aspect = width.toDouble() / max(height, 1).toDouble()
    val halfHeight = max(topDownZoom, 0.001)
    val halfWidth = halfHeight * aspect
    val pixelsPerMeter = (height.toDouble() / (2.0 * halfHeight)).toFloat()
    for (objectData in allObjects) {
      val id = objectData.elementId ?: continue
      if (!objectData.selectable || (visibleKinds.isNotEmpty() && !visibleKinds.contains(objectData.kind))) continue
      if (topDown && activeLevelId != null) {
        val objLevel = objectData.metadata["level_id"]?.toLongOrNull()
        if (objLevel != null && objLevel != activeLevelId) continue
      }
      val tier = selectionTierForKind(objectData.kind, objectData.metadata)
      val isFamily = tier <= 1
      if (topDown && isFamily) {
        val centerObj = ScenePoint(
          (objectData.bounds.min.x + objectData.bounds.max.x) * 0.5,
          0.0,
          (objectData.bounds.min.z + objectData.bounds.max.z) * 0.5,
        )
        val screenX = (((centerObj.x - center.x) / halfWidth * 0.5 + 0.5) * width).toFloat()
        val screenY = (((centerObj.z - center.z) / halfHeight * 0.5 + 0.5) * height).toFloat()
        val widthM = objectData.metadata["width_meters"]?.toDoubleOrNull()
          ?.takeIf { it.isFinite() && it > 1.0e-6 }
          ?: (objectData.bounds.max.x - objectData.bounds.min.x).coerceAtLeast(0.4)
        val depthM = objectData.metadata["depth_meters"]?.toDoubleOrNull()
          ?.takeIf { it.isFinite() && it > 1.0e-6 }
          ?: (objectData.bounds.max.z - objectData.bounds.min.z).coerceAtLeast(0.4)
        val boxHalfW = (widthM * 0.5 * pixelsPerMeter).toFloat() + tolerance
        val boxHalfD = (depthM * 0.5 * pixelsPerMeter).toFloat() + tolerance
        if (point.x in (screenX - boxHalfW)..(screenX + boxHalfW) &&
            point.y in (screenY - boxHalfD)..(screenY + boxHalfD)) {
          val area = (boxHalfW * 2f) * (boxHalfD * 2f)
          val score = area.toDouble() * 0.00001
          if (tier < bestTier || (tier == bestTier && score < bestScore)) {
            bestTier = tier
            bestScore = score
            bestId = id
          }
        }
        continue
      }
      if (!projectedBoundsContains(objectData.bounds, x, y, tolerance)) continue
      val projected = objectData.points.map(::project)
      val validPoints = projected.filterNotNull()
      if (validPoints.isEmpty()) {
        if (topDown && isFamily) {
          val area = ((objectData.bounds.max.x - objectData.bounds.min.x) *
            (objectData.bounds.max.z - objectData.bounds.min.z)).coerceAtLeast(0.01)
          val score = area * 0.00001
          if (tier < bestTier || (tier == bestTier && score < bestScore)) {
            bestTier = tier
            bestScore = score
            bestId = id
          }
        }
        continue
      }
      val left = validPoints.minOf { it.x } - tolerance
      val top = validPoints.minOf { it.y } - tolerance
      val right = validPoints.maxOf { it.x } + tolerance
      val bottom = validPoints.maxOf { it.y } + tolerance
      if (point.x !in left..right || point.y !in top..bottom) continue
      var triangleHit = false
      if (topDown && isFamily) {
        triangleHit = true
      } else {
        for (triangle in objectData.triangles) {
          val a = projected.getOrNull(triangle[0]) ?: continue
          val b = projected.getOrNull(triangle[1]) ?: continue
          val c = projected.getOrNull(triangle[2]) ?: continue
          if (pointInTriangle(point, a, b, c)) {
            triangleHit = true
            break
          }
        }
      }
      if (!triangleHit) continue
      val area = (right - left) * (bottom - top)
      val score = if (isFamily) area.toDouble() * 0.00001 else area.toDouble() * 0.001
      if (tier < bestTier || (tier == bestTier && score < bestScore)) {
        bestTier = tier
        bestScore = score
        bestId = id
      }
    }
    return bestId
  }

  private fun projectedBoundsContains(
    bounds: SceneBounds,
    x: Float,
    y: Float,
    tolerance: Float,
  ): Boolean {
    var minX = Float.POSITIVE_INFINITY
    var minY = Float.POSITIVE_INFINITY
    var maxX = Float.NEGATIVE_INFINITY
    var maxY = Float.NEGATIVE_INFINITY
    var anyPoint = false
    val xs = doubleArrayOf(bounds.min.x, bounds.max.x)
    val ys = doubleArrayOf(bounds.min.y, bounds.max.y)
    val zs = doubleArrayOf(bounds.min.z, bounds.max.z)
    for (px in xs) {
      for (py in ys) {
        for (pz in zs) {
          val filamentPoint = ScenePoint(px, py, pz)
          val projected = project(filamentPoint) ?: continue
          anyPoint = true
          if (projected.x < minX) minX = projected.x
          if (projected.y < minY) minY = projected.y
          if (projected.x > maxX) maxX = projected.x
          if (projected.y > maxY) maxY = projected.y
        }
      }
    }
    if (!anyPoint) return false
    return x >= minX - tolerance &&
      x <= maxX + tolerance &&
      y >= minY - tolerance &&
      y <= maxY + tolerance
  }

  fun pickByCameraRay(
    camera: Camera?,
    x: Float,
    y: Float,
    visibleKinds: Set<String>,
  ): Long? {
    if (camera == null || width <= 1 || height <= 1) return null
    val projection = camera.getProjectionMatrix(DoubleArray(16)).map { it.toFloat() }.toFloatArray()
    val view = camera.getViewMatrix(DoubleArray(16)).map { it.toFloat() }.toFloatArray()
    val viewProjection = FloatArray(16)
    val inverse = FloatArray(16)
    Matrix.multiplyMM(viewProjection, 0, projection, 0, view, 0)
    if (!Matrix.invertM(inverse, 0, viewProjection, 0)) return null
    val clipX = x / width.toFloat() * 2f - 1f
    val clipY = 1f - y / height.toFloat() * 2f
    fun unproject(clipZ: Float): ScenePoint? {
      val point = FloatArray(4)
      Matrix.multiplyMV(point, 0, inverse, 0, floatArrayOf(clipX, clipY, clipZ, 1f), 0)
      if (kotlin.math.abs(point[3]) < 1e-7f) return null
      return ScenePoint(
        (point[0] / point[3]).toDouble(),
        (point[1] / point[3]).toDouble(),
        (point[2] / point[3]).toDouble(),
      )
    }
    // Filament camera matrices use the 0…1 device-depth convention on both
    // mobile backends. Using OpenGL's legacy -1 near depth creates a ray
    // behind the near plane on several Android drivers, so every real 3D
    // touch misses even when its screen coordinate is correct.
    val near = unproject(0f) ?: return null
    val far = unproject(1f) ?: return null
    val direction = normalize(ScenePoint(far.x - near.x, far.y - near.y, far.z - near.z))
    var nearestDistance = Double.POSITIVE_INFINITY
    var nearestId: Long? = null
    var nearestOpeningDistance = Double.POSITIVE_INFINITY
    var nearestOpeningId: Long? = null
    for (objectData in allObjects) {
      val id = objectData.elementId ?: continue
      if (!objectData.selectable || (visibleKinds.isNotEmpty() && !visibleKinds.contains(objectData.kind))) continue
      if (topDown && activeLevelId != null) {
        val objLevel = objectData.metadata["level_id"]?.toLongOrNull()
        if (objLevel != null && objLevel != activeLevelId) continue
      }
      val isOpening = objectData.kind == "door" || objectData.kind == "window"
      val maxDistance = if (isOpening) {
        nearestOpeningDistance
      } else {
        max(nearestDistance + 0.35, nearestOpeningDistance)
      }
      if (!rayIntersectsBounds(near, direction, objectData.bounds, maxDistance)) continue
      for (triangle in objectData.triangles) {
        val first = objectData.points.getOrNull(triangle[0]) ?: continue
        val second = objectData.points.getOrNull(triangle[1]) ?: continue
        val third = objectData.points.getOrNull(triangle[2]) ?: continue
        val distance = rayTriangleDistance(near, direction, first, second, third) ?: continue
        if (isOpening) {
          if (distance < nearestOpeningDistance) {
            nearestOpeningDistance = distance
            nearestOpeningId = id
          }
        } else if (distance < nearestDistance) {
          nearestDistance = distance
          nearestId = id
        }
      }
    }
    return preferredOpeningHit(
      nearestId,
      nearestDistance,
      nearestOpeningId,
      nearestOpeningDistance,
    )
  }

  /// Builds the same ray as [RenderSceneFilamentHostView.updateOrbitCamera]
  /// directly from the renderer's live orbit state. Some Android GLES drivers
  /// expose camera matrices with a backend-specific depth transform, making
  /// generic matrix unprojection miss every triangle despite a valid touch.
  fun liveCameraRay(x: Float, y: Float): NativeCameraRay? {
    if (width <= 1 || height <= 1) return null
    val cosPitch = kotlin.math.cos(pitchRadians)
    val eye = ScenePoint(
      center.x + distance * cosPitch * kotlin.math.cos(yawRadians),
      center.y + distance * kotlin.math.sin(pitchRadians),
      center.z + distance * cosPitch * kotlin.math.sin(yawRadians),
    )
    val forward = normalize(ScenePoint(center.x - eye.x, center.y - eye.y, center.z - eye.z))
    val worldUp = ScenePoint(0.0, 1.0, 0.0)
    val right = normalize(cross(forward, worldUp))
    val up = normalize(cross(right, forward))
    val normalizedX = (x / width.toFloat()).toDouble() * 2.0 - 1.0
    val normalizedY = 1.0 - (y / height.toFloat()).toDouble() * 2.0
    val aspect = width.toDouble() / height.toDouble()

    val origin: ScenePoint
    val direction: ScenePoint
    if (perspective) {
      val tangent = kotlin.math.tan(Math.toRadians(45.0) * 0.5)
      origin = eye
      direction = normalize(ScenePoint(
        forward.x + right.x * normalizedX * tangent * aspect + up.x * normalizedY * tangent,
        forward.y + right.y * normalizedX * tangent * aspect + up.y * normalizedY * tangent,
        forward.z + right.z * normalizedX * tangent * aspect + up.z * normalizedY * tangent,
      ))
    } else {
      val halfHeight = if (topDown) topDownZoom else kotlin.math.max(distance * 0.6, 2.0)
      val halfWidth = halfHeight * aspect
      origin = ScenePoint(
        eye.x + right.x * normalizedX * halfWidth + up.x * normalizedY * halfHeight,
        eye.y + right.y * normalizedX * halfWidth + up.y * normalizedY * halfHeight,
        eye.z + right.z * normalizedX * halfWidth + up.z * normalizedY * halfHeight,
      )
      direction = forward
    }
    return NativeCameraRay(origin, direction)
  }

  fun pickByLiveCameraRay(x: Float, y: Float, visibleKinds: Set<String>): Long? {
    val ray = liveCameraRay(x, y) ?: return null
    return nearestTriangleHit(ray.origin, ray.direction, visibleKinds)
  }

  private fun nearestTriangleHit(
    origin: ScenePoint,
    direction: ScenePoint,
    visibleKinds: Set<String>,
  ): Long? {
    var nearestDistance = Double.POSITIVE_INFINITY
    var nearestId: Long? = null
    var nearestOpeningDistance = Double.POSITIVE_INFINITY
    var nearestOpeningId: Long? = null
    for (objectData in allObjects) {
      val id = objectData.elementId ?: continue
      if (!objectData.selectable || (visibleKinds.isNotEmpty() && !visibleKinds.contains(objectData.kind))) continue
      if (topDown && activeLevelId != null) {
        val objLevel = objectData.metadata["level_id"]?.toLongOrNull()
        if (objLevel != null && objLevel != activeLevelId) continue
      }
      val isOpening = objectData.kind == "door" || objectData.kind == "window"
      val maxDistance = if (isOpening) {
        nearestOpeningDistance
      } else {
        max(nearestDistance + 0.35, nearestOpeningDistance)
      }
      if (!rayIntersectsBounds(origin, direction, objectData.bounds, maxDistance)) continue
      for (triangle in objectData.triangles) {
        val first = objectData.points.getOrNull(triangle[0]) ?: continue
        val second = objectData.points.getOrNull(triangle[1]) ?: continue
        val third = objectData.points.getOrNull(triangle[2]) ?: continue
        val hitDistance = rayTriangleDistance(origin, direction, first, second, third) ?: continue
        if (isOpening) {
          if (hitDistance < nearestOpeningDistance) {
            nearestOpeningDistance = hitDistance
            nearestOpeningId = id
          }
        } else if (hitDistance < nearestDistance) {
          nearestDistance = hitDistance
          nearestId = id
        }
      }
    }
    return preferredOpeningHit(
      nearestId,
      nearestDistance,
      nearestOpeningId,
      nearestOpeningDistance,
    )
  }

  private fun rayIntersectsBounds(
    origin: ScenePoint,
    direction: ScenePoint,
    bounds: SceneBounds,
    maxDistance: Double,
  ): Boolean {
    var tMin = 0.0
    var tMax = maxDistance
    val pad = 0.02
    fun checkAxis(orig: Double, dir: Double, bMin: Double, bMax: Double): Boolean {
      val minVal = bMin - pad
      val maxVal = bMax + pad
      if (kotlin.math.abs(dir) < 1e-9) {
        return orig in minVal..maxVal
      }
      val inv = 1.0 / dir
      var t0 = (minVal - orig) * inv
      var t1 = (maxVal - orig) * inv
      if (t0 > t1) {
        val tmp = t0
        t0 = t1
        t1 = tmp
      }
      if (t0 > tMin) tMin = t0
      if (t1 < tMax) tMax = t1
      return tMin <= tMax
    }
    return checkAxis(origin.x, direction.x, bounds.min.x, bounds.max.x) &&
      checkAxis(origin.y, direction.y, bounds.min.y, bounds.max.y) &&
      checkAxis(origin.z, direction.z, bounds.min.z, bounds.max.z)
  }

  private fun preferredOpeningHit(
    nearestId: Long?,
    nearestDistance: Double,
    openingId: Long?,
    openingDistance: Double,
  ): Long? {
    // Opening panels are intentionally slightly inset in their host wall.
    // The simplified wall mesh retains its face for rendering robustness, so
    // a literal nearest-triangle test would always return the wall. Prefer a
    // door/window when it is on the same touched surface (within 35 cm along
    // the ray), but never select an unrelated opening deep behind a wall.
    if (openingId != null && openingDistance <= nearestDistance + 0.35) {
      return openingId
    }
    return nearestId
  }

  private fun rayTriangleDistance(
    origin: ScenePoint,
    direction: ScenePoint,
    first: ScenePoint,
    second: ScenePoint,
    third: ScenePoint,
  ): Double? {
    val edgeOneX = second.x - first.x
    val edgeOneY = second.y - first.y
    val edgeOneZ = second.z - first.z
    val edgeTwoX = third.x - first.x
    val edgeTwoY = third.y - first.y
    val edgeTwoZ = third.z - first.z
    val pX = direction.y * edgeTwoZ - direction.z * edgeTwoY
    val pY = direction.z * edgeTwoX - direction.x * edgeTwoZ
    val pZ = direction.x * edgeTwoY - direction.y * edgeTwoX
    val determinant = edgeOneX * pX + edgeOneY * pY + edgeOneZ * pZ
    if (kotlin.math.abs(determinant) < 1e-9) return null
    val inverse = 1.0 / determinant
    val tX = origin.x - first.x
    val tY = origin.y - first.y
    val tZ = origin.z - first.z
    val u = (tX * pX + tY * pY + tZ * pZ) * inverse
    if (u < -1e-7 || u > 1.0000001) return null
    val qX = tY * edgeOneZ - tZ * edgeOneY
    val qY = tZ * edgeOneX - tX * edgeOneZ
    val qZ = tX * edgeOneY - tY * edgeOneX
    val v = (direction.x * qX + direction.y * qY + direction.z * qZ) * inverse
    if (v < -1e-7 || u + v > 1.0000001) return null
    val distance = (edgeTwoX * qX + edgeTwoY * qY + edgeTwoZ * qZ) * inverse
    return distance.takeIf { it > 1e-6 }
  }

  private fun pointInTriangle(point: PointF, a: PointF, b: PointF, c: PointF): Boolean {
    fun sign(first: PointF, second: PointF, third: PointF): Float =
      (first.x - third.x) * (second.y - third.y) - (second.x - third.x) * (first.y - third.y)
    val first = sign(point, a, b)
    val second = sign(point, b, c)
    val third = sign(point, c, a)
    return !((first < 0f || second < 0f || third < 0f) &&
      (first > 0f || second > 0f || third > 0f))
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
    this.visualViewProjection = viewProjection?.copyOf()
    invalidate()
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
    val surface = draftSurface ?: return
    if (surface.points.isEmpty()) return
    val density = context.resources.displayMetrics.density
    val projected = surface.points.mapNotNull { project(it) }
    if (projected.isEmpty()) return

    val isBoundarySketch = surface.boundarySketch
    val strokeColor = if (isBoundarySketch) {
      Color.rgb(225, 29, 114)
    } else {
      when (surface.kind) {
        "room-valid" -> Color.rgb(2, 132, 199)
        "room-invalid" -> Color.rgb(220, 38, 38)
        "ceiling" -> Color.rgb(37, 99, 235)
        "roof" -> Color.rgb(217, 119, 6)
        else -> Color.argb(230, 37, 99, 235)
      }
    }

    if (projected.size == 1) {
      if (isBoundarySketch) {
        val p = projected.first()
        draftVertexFillPaint.color = strokeColor
        canvas.drawCircle(p.x, p.y, 6f * density, draftVertexFillPaint)
        draftVertexStrokePaint.color = Color.WHITE
        draftVertexStrokePaint.strokeWidth = 2f * density
        canvas.drawCircle(p.x, p.y, 6f * density, draftVertexStrokePaint)
      }
      return
    }

    val fillColor = if (isBoundarySketch) {
      Color.argb(71, 255, 209, 228)
    } else {
      when (surface.kind) {
        "room-valid" -> Color.argb(64, 14, 165, 233)
        "room-invalid" -> Color.argb(56, 239, 68, 68)
        "ceiling" -> Color.argb(46, 96, 165, 250)
        "roof" -> Color.argb(46, 245, 158, 11)
        else -> Color.argb(26, 37, 99, 235)
      }
    }

    val committedCount = (surface.committedPointCount ?: projected.size).coerceIn(0, projected.size)
    val committed = projected.take(committedCount)

    val path = Path().apply {
      moveTo(projected.first().x, projected.first().y)
      for (i in 1 until projected.size) {
        lineTo(projected[i].x, projected[i].y)
      }
    }

    if (surface.closed && projected.size >= 3) {
      path.close()
      draftFillPaint.color = fillColor
      canvas.drawPath(path, draftFillPaint)

      if (surface.kind == "room-valid") {
        draftStrokePaint.color = strokeColor
        draftStrokePaint.strokeWidth = 2.5f * density
        draftStrokePaint.strokeJoin = Paint.Join.ROUND
        draftStrokePaint.strokeCap = Paint.Cap.ROUND
        canvas.drawPath(path, draftStrokePaint)

        var minX = Float.POSITIVE_INFINITY
        var minY = Float.POSITIVE_INFINITY
        var maxX = Float.NEGATIVE_INFINITY
        var maxY = Float.NEGATIVE_INFINITY
        for (p in projected) {
          minX = minOf(minX, p.x)
          minY = minOf(minY, p.y)
          maxX = maxOf(maxX, p.x)
          maxY = maxOf(maxY, p.y)
        }
        if (minX.isFinite() && maxX.isFinite() && minY.isFinite() && maxY.isFinite()) {
          canvas.save()
          canvas.clipPath(path)
          draftCandidatePaint.color = Color.argb(115, Color.red(strokeColor), Color.green(strokeColor), Color.blue(strokeColor))
          draftCandidatePaint.strokeWidth = 1.5f * density
          canvas.drawLine(minX, minY, maxX, maxY, draftCandidatePaint)
          canvas.drawLine(minX, maxY, maxX, minY, draftCandidatePaint)
          canvas.restore()
        }
      }
    }

    if (isBoundarySketch && !surface.closed && committed.size >= 2) {
      val committedPath = Path().apply {
        moveTo(committed.first().x, committed.first().y)
        for (i in 1 until committed.size) {
          lineTo(committed[i].x, committed[i].y)
        }
      }
      draftStrokePaint.color = strokeColor
      draftStrokePaint.strokeWidth = 3f * density
      draftStrokePaint.strokeCap = Paint.Cap.ROUND
      draftStrokePaint.strokeJoin = Paint.Join.ROUND
      canvas.drawPath(committedPath, draftStrokePaint)

      if (projected.size > committed.size) {
        draftCandidatePaint.color = Color.argb(158, Color.red(strokeColor), Color.green(strokeColor), Color.blue(strokeColor))
        draftCandidatePaint.strokeWidth = 3f * density
        draftCandidatePaint.strokeCap = Paint.Cap.ROUND
        canvas.drawLine(committed.last().x, committed.last().y, projected.last().x, projected.last().y, draftCandidatePaint)
      }
    } else {
      draftStrokePaint.color = strokeColor
      draftStrokePaint.strokeWidth = (if (isBoundarySketch) 3f else 2.2f) * density
      draftStrokePaint.strokeCap = Paint.Cap.ROUND
      draftStrokePaint.strokeJoin = Paint.Join.ROUND
      canvas.drawPath(path, draftStrokePaint)
    }

    for ((index, point) in projected.withIndex()) {
      if (isBoundarySketch && index >= committedCount) {
        draftVertexStrokePaint.color = Color.argb(191, Color.red(strokeColor), Color.green(strokeColor), Color.blue(strokeColor))
        draftVertexStrokePaint.strokeWidth = 2f * density
        canvas.drawCircle(point.x, point.y, 8f * density, draftVertexStrokePaint)

        canvas.drawCircle(point.x, point.y, 4.5f * density, draftVertexWhitePaint)

        draftVertexStrokePaint.color = strokeColor
        draftVertexStrokePaint.strokeWidth = 2f * density
        canvas.drawCircle(point.x, point.y, 4.5f * density, draftVertexStrokePaint)
      } else if (surface.kind != "room-valid") {
        draftVertexFillPaint.color = strokeColor
        canvas.drawCircle(point.x, point.y, (if (isBoundarySketch) 5.5f else 4.5f) * density, draftVertexFillPaint)
      }
    }

    if (isBoundarySketch && !surface.closed && projected.size >= 3) {
      val firstPt = projected.first()
      draftVertexStrokePaint.color = Color.argb(166, Color.red(strokeColor), Color.green(strokeColor), Color.blue(strokeColor))
      draftVertexStrokePaint.strokeWidth = 2f * density
      canvas.drawCircle(firstPt.x, firstPt.y, 10f * density, draftVertexStrokePaint)
    }
  }

  private fun drawSectionBox(canvas: Canvas) {
    if (!sectionBoxEnabled || topDown) return
    val corners = listOf(
      ScenePoint(sectionBoxMin.x, sectionBoxMin.y, sectionBoxMin.z),
      ScenePoint(sectionBoxMax.x, sectionBoxMin.y, sectionBoxMin.z),
      ScenePoint(sectionBoxMax.x, sectionBoxMax.y, sectionBoxMin.z),
      ScenePoint(sectionBoxMin.x, sectionBoxMax.y, sectionBoxMin.z),
      ScenePoint(sectionBoxMin.x, sectionBoxMin.y, sectionBoxMax.z),
      ScenePoint(sectionBoxMax.x, sectionBoxMin.y, sectionBoxMax.z),
      ScenePoint(sectionBoxMax.x, sectionBoxMax.y, sectionBoxMax.z),
      ScenePoint(sectionBoxMin.x, sectionBoxMax.y, sectionBoxMax.z),
    ).map(::project)
    if (corners.any { it == null }) return
    val points = corners.filterNotNull()
    val faces = listOf(
      intArrayOf(0, 1, 2, 3), intArrayOf(4, 5, 6, 7),
      intArrayOf(0, 1, 5, 4), intArrayOf(1, 2, 6, 5),
      intArrayOf(2, 3, 7, 6), intArrayOf(3, 0, 4, 7),
    )
    for (face in faces) {
      val path = android.graphics.Path()
      path.moveTo(points[face[0]].x, points[face[0]].y)
      for (index in 1 until face.size) path.lineTo(points[face[index]].x, points[face[index]].y)
      path.close()
      canvas.drawPath(path, sectionFill)
    }
    val edges = listOf(
      0 to 1, 1 to 2, 2 to 3, 3 to 0, 4 to 5, 5 to 6, 6 to 7, 7 to 4,
      0 to 4, 1 to 5, 2 to 6, 3 to 7,
    )
    for ((first, second) in edges) {
      canvas.drawLine(points[first].x, points[first].y, points[second].x, points[second].y, sectionStroke)
    }
    val radius = resources.displayMetrics.density * 6.5f
    for (point in sectionFaceCenters().values.mapNotNull(::project)) {
      canvas.drawCircle(point.x, point.y, radius, sectionHandle)
    }
  }

  private fun drawAuthoringEdges(canvas: Canvas) {
    if (width <= 1 || height <= 1) return
    if (topDown) {
      drawPlanWallContours(canvas)
      // In 2D floor plan mode, architectural walls, openings, stairs and symbols are
      // rendered via dedicated 2D paths. Bypassing 3D object edge loops stops CPU lag.
      if (selectedIds.isEmpty()) return
    }
    for (objectData in objects) {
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
      if (!wireframe && !selected && (!externalMesh || !showObjectEdges)) continue
      // Do not project sampled geometry for the normal path. Filament already
      // owns the batched architectural edges; this Android overlay is only
      // needed for wireframe or selected-object feedback.
      val projected = objectData.points.map(::project)
      val edgePaint = when {
        selected -> selectedOutline
        externalMesh -> externalOutline
        else -> outline
      }
      for (edge in objectData.featureEdges) {
        if (!wireframe && !selected && !externalMesh && !isVisibleSolidEdge(objectData, edge)) continue
        val first = projected.getOrNull(edge.first)
        val second = projected.getOrNull(edge.second)
        if (first != null && second != null) {
          canvas.drawLine(first.x, first.y, second.x, second.y, edgePaint)
        }
      }
    }
    if (showNativeLevels && !topDown) {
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
    val joinedPath = joinedPlanWallPath ?: return
    val origin = project(ScenePoint(0.0, 0.0, 0.0))
    val unitX = project(ScenePoint(1.0, 0.0, 0.0))
    val unitZ = project(ScenePoint(0.0, 0.0, 1.0))
    if (origin == null || unitX == null || unitZ == null) return
    val modelToScreen = android.graphics.Matrix().apply {
      setValues(floatArrayOf(
        unitX.x - origin.x, unitZ.x - origin.x, origin.x,
        unitX.y - origin.y, unitZ.y - origin.y, origin.y,
        0f, 0f, 1f,
      ))
    }
    val screenPath = Path()
    joinedPath.transform(modelToScreen, screenPath)

    // Revit-style architectural 2D floor plan directional ambient shadows:
    // In Revit Floor Plans, cut walls cast a prominent, solid directional shadow volume
    // towards Azimuth 135 deg (Top-Left to Bottom-Right) across the floor and ground.
    // Composited via hardware-accelerated saveLayer to form a 100% solid, continuous,
    // gap-free architectural shadow volume proportional to the building scale.
    if (shadowsEnabled && !wireframe) {
      val density = context.resources.displayMetrics.density
      val pxPerM = kotlin.math.abs(unitX.x - origin.x).coerceAtLeast(10f)
      val shadowDistance = (1.4f * pxPerM).coerceIn(24f * density, 55f * density)
      val dx = shadowDistance * 0.7071f
      val dy = shadowDistance * 0.7071f

      val layerPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.argb(65, 15, 23, 42)
        maskFilter = android.graphics.BlurMaskFilter(3.5f * density, android.graphics.BlurMaskFilter.Blur.NORMAL)
      }
      val stepPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.FILL
        color = Color.BLACK
      }

      val count = 16
      canvas.saveLayer(null, layerPaint)
      for (i in 1..count) {
        val t = i.toFloat() / count
        canvas.save()
        canvas.translate(dx * t, dy * t)
        canvas.drawPath(screenPath, stepPaint)
        canvas.restore()
      }
      canvas.restore()
    }

    if (!wireframe) {
      canvas.drawPath(screenPath, planWallFill)
    }
    canvas.drawPath(screenPath, planWallOutline)
  }

  private fun rebuildPlanWallPath() {
    planWallPathDirty = false
    joinedPlanWallPath = null
    cachedWallProfiles.clear()
    if (visibleKinds.isNotEmpty() && !visibleKinds.contains("wall")) return

    // Build one model-space cut path for the active wall network. Drawing a
    // separate screen-space polygon for every wall makes coincident join
    // edges get rasterized repeatedly; at thin zoom levels those doubled
    // pixels shimmer while the plan camera moves. The semantic wall objects
    // remain separate for picking/editing, but the documentation contour is
    // painted once after a model-space union.
    val joinedPath = Path()
    var hasJoinedPath = false

    fun addFootprint(profile: List<ScenePoint>): Boolean {
      if (profile.size < 2) return false
      cachedWallProfiles.add(profile)
      val wallPath = Path().apply {
        // Plan points are stored as ScenePoint(x, elevation, -sourceY). Keep
        // the boolean operation in that bounded model coordinate system;
        // only transform the already-unioned path to screen pixels below.
        moveTo(profile.first().x.toFloat(), profile.first().z.toFloat())
        for (point in profile.drop(1)) lineTo(point.x.toFloat(), point.z.toFloat())
        if (profile.size >= 3) close()
      }
      if (!hasJoinedPath) {
        joinedPath.set(wallPath)
        hasJoinedPath = true
      } else if (!joinedPath.op(wallPath, Path.Op.UNION)) {
        // Android's path boolean can reject a numerically degenerate polygon
        // at an extreme zoom. Keep that rare wall visible without allowing a
        // failed union to erase the already accumulated network.
        joinedPath.addPath(wallPath)
      }
      return true
    }

    for (objectData in allObjects) {
      if (normalizeKind(objectData.kind) != "wall") continue
      val rawProfile = objectData.metadata["profile_corners"]
      val profile = rawProfile
        ?.split(';')
        ?.mapNotNull { pair ->
          val coordinates = pair.split(',', limit = 2)
          if (coordinates.size != 2) return@mapNotNull null
          val x = coordinates[0].trim().toDoubleOrNull()
          val y = coordinates[1].trim().toDoubleOrNull()
          if (x == null || y == null || !x.isFinite() || !y.isFinite()) null
          else sourcePlanPoint(x, y)
        }
        ?.filter { it.x.isFinite() && it.z.isFinite() }
        ?: emptyList()
      if (profile.size >= 2) {
        addFootprint(profile)
        continue
      }

      // Legacy/cache snapshots may not carry profile_corners. Their scalar
      // axis metadata is still enough to recover the two wall-face lines.
      val startX = objectData.metadata["start_x"]?.toDoubleOrNull() ?: continue
      val startY = objectData.metadata["start_y"]?.toDoubleOrNull() ?: continue
      val endX = objectData.metadata["end_x"]?.toDoubleOrNull() ?: continue
      val endY = objectData.metadata["end_y"]?.toDoubleOrNull() ?: continue
      val thickness = objectData.metadata["thickness_meters"]?.toDoubleOrNull()
        ?.takeIf { it > 0.0 } ?: continue
      val dx = endX - startX
      val dy = endY - startY
      val length = kotlin.math.hypot(dx, dy)
      if (!length.isFinite() || length <= 1.0e-8) continue
      val nx = -dy / length * thickness * 0.5
      val ny = dx / length * thickness * 0.5
      addFootprint(
        listOf(
          sourcePlanPoint(startX + nx, startY + ny),
          sourcePlanPoint(endX + nx, endY + ny),
          sourcePlanPoint(endX - nx, endY - ny),
          sourcePlanPoint(startX - nx, startY - ny),
        ),
      )
    }
    if (hasJoinedPath) joinedPlanWallPath = joinedPath
  }

  private fun familyModelPaths(svg: String?): List<Path> {
    val rawSvg = svg?.trim().orEmpty()
    if (rawSvg.isEmpty()) return emptyList()
    return familyPathCache.getOrPut(rawSvg) {
      val paths = mutableListOf<Path>()
      val symbolCommands = familyPlanPaths(rawSvg)
      for (commands in symbolCommands) {
        val p = Path()
        var hasPoint = false
        for (cmd in commands) {
          when (cmd.kind) {
            'M' -> {
              p.moveTo(cmd.x.toFloat(), -cmd.y.toFloat())
              hasPoint = true
            }
            'L' -> {
              p.lineTo(cmd.x.toFloat(), -cmd.y.toFloat())
              hasPoint = true
            }
            'Z' -> if (hasPoint) p.close()
          }
        }
        if (hasPoint) paths.add(p)
      }
      paths
    }
  }

  private fun drawPlanFamilySymbols(canvas: Canvas) {
    if (!topDown || width <= 1 || height <= 1) return
    val aspect = width.toDouble() / max(height, 1).toDouble()
    val halfHeight = max(topDownZoom, 0.001)
    val halfWidth = halfHeight * aspect
    val pixelsPerMeter = (height.toDouble() / (2.0 * halfHeight)).toFloat()
    if (pixelsPerMeter <= 1e-4f) return
    val density = resources.displayMetrics.density
    val strokeWidthScaled = (density * 1.15f) / pixelsPerMeter
    val selectedStrokeWidthScaled = (density * 2.4f) / pixelsPerMeter
    val strokeWidthScreen = density * 1.15f
    val selectedStrokeWidthScreen = density * 2.4f

    for (objectData in allObjects) {
      val isFamily = objectData.kind in setOf("column", "proxy", "furniture", "fixture", "casework", "generic") ||
        !objectData.metadata["family_asset_id"].isNullOrBlank() ||
        !objectData.metadata["property.family_asset_id"].isNullOrBlank() ||
        !objectData.metadata["family_plan_svg"].isNullOrBlank()
      if (!isFamily) continue
      if (visibleKinds.isNotEmpty() && !visibleKinds.contains(objectData.kind)) continue
      if (activeLevelId != null) {
        val objLevel = objectData.metadata["level_id"]?.toLongOrNull()
        if (objLevel != null && objLevel != activeLevelId) continue
      }
      val centerObj = ScenePoint(
        (objectData.bounds.min.x + objectData.bounds.max.x) * 0.5 +
          if (objectData.elementId == movePreviewId ||
              (objectData.elementId != null && NativeBimCacheBridge.virtualIfcPartSourceId(objectData.elementId) == movePreviewId)) movePreviewDx else 0.0,
        0.0,
        (objectData.bounds.min.z + objectData.bounds.max.z) * 0.5 -
          if (objectData.elementId == movePreviewId ||
              (objectData.elementId != null && NativeBimCacheBridge.virtualIfcPartSourceId(objectData.elementId) == movePreviewId)) movePreviewDy else 0.0,
      )

      val screenX = (((centerObj.x - center.x) / halfWidth * 0.5 + 0.5) * width).toFloat()
      val screenY = (((centerObj.z - center.z) / halfHeight * 0.5 + 0.5) * height).toFloat()

      if (screenX < -200f || screenX > width + 200f || screenY < -200f || screenY > height + 200f) {
        continue
      }

      val selected = objectData.elementId != null && (selectedIds.contains(objectData.elementId) ||
        NativeBimCacheBridge.virtualIfcPartSourceId(objectData.elementId)?.let { selectedIds.contains(it) } == true)
      val fillPaint = if (selected) familySelectedFill else familyNormalFill
      val strokePaint = if (selected) familySelectedStroke else familyNormalStroke

      val rotDeg = objectData.metadata["rotation_degrees"]?.toFloatOrNull()
        ?: objectData.metadata["rotation_radians"]?.toFloatOrNull()?.let { Math.toDegrees(it.toDouble()).toFloat() }
        ?: 0f

      val modelPaths = familyModelPaths(objectData.metadata["family_plan_svg"])
      if (modelPaths.isNotEmpty()) {
        strokePaint.strokeWidth = if (selected) selectedStrokeWidthScaled else strokeWidthScaled
        canvas.save()
        canvas.translate(screenX, screenY)
        if (rotDeg != 0f) {
          canvas.rotate(rotDeg)
        }
        canvas.scale(pixelsPerMeter, pixelsPerMeter)
        for (p in modelPaths) {
          canvas.drawPath(p, fillPaint)
          canvas.drawPath(p, strokePaint)
        }
        canvas.restore()
        continue
      }

      strokePaint.strokeWidth = if (selected) selectedStrokeWidthScreen else strokeWidthScreen
      val widthM = objectData.metadata["width_meters"]?.toDoubleOrNull()
        ?.takeIf { it.isFinite() && it > 1.0e-6 }
        ?: (objectData.bounds.max.x - objectData.bounds.min.x).coerceAtLeast(0.1)
      val depthM = objectData.metadata["depth_meters"]?.toDoubleOrNull()
        ?.takeIf { it.isFinite() && it > 1.0e-6 }
        ?: (objectData.bounds.max.z - objectData.bounds.min.z).coerceAtLeast(0.1)
      val boxHalfW = (widthM * 0.5 * pixelsPerMeter).toFloat()
      val boxHalfD = (depthM * 0.5 * pixelsPerMeter).toFloat()

      canvas.save()
      canvas.translate(screenX, screenY)
      if (rotDeg != 0f) {
        canvas.rotate(rotDeg)
      }
      canvas.drawRect(-boxHalfW, -boxHalfD, boxHalfW, boxHalfD, fillPaint)
      canvas.drawRect(-boxHalfW, -boxHalfD, boxHalfW, boxHalfD, strokePaint)

      if (objectData.kind == "column") {
        canvas.drawLine(-boxHalfW, 0f, boxHalfW, 0f, strokePaint)
        canvas.drawLine(0f, -boxHalfD, 0f, boxHalfD, strokePaint)
      } else {
        val armW = (boxHalfW * 0.22f).coerceAtLeast(density * 2f)
        val backD = (boxHalfD * 0.28f).coerceAtLeast(density * 2f)
        canvas.drawLine(-boxHalfW, -boxHalfD + backD, boxHalfW, -boxHalfD + backD, strokePaint)
        canvas.drawLine(-boxHalfW + armW, -boxHalfD + backD, -boxHalfW + armW, boxHalfD, strokePaint)
        canvas.drawLine(boxHalfW - armW, -boxHalfD + backD, boxHalfW - armW, boxHalfD, strokePaint)
      }
      canvas.restore()
    }
  }

  private fun familyPlanPaths(svg: String?): List<List<NativePlanSymbolCommand>> {
    val rawSvg = svg?.trim().orEmpty()
    if (rawSvg.isEmpty()) return emptyList()
    return familySymbolCache.getOrPut(rawSvg) {
      val pathPattern = Regex("<path\\b[^>]*\\bd=\"([^\"]+)\"")
      val numberOrCommand = Regex("[MLZmlz]|[-+]?(?:\\d+(?:\\.\\d*)?|\\.\\d+)(?:[eE][-+]?\\d+)?")
      pathPattern.findAll(rawSvg).mapNotNull { match ->
        val commands = mutableListOf<NativePlanSymbolCommand>()
        val tokens = numberOrCommand.findAll(match.groupValues[1]).map { it.value }.toList()
        var index = 0
        var valid = true
        while (index < tokens.size) {
          when (val token = tokens[index++].uppercase()) {
            "M", "L" -> {
              if (index + 1 >= tokens.size) {
                valid = false
                break
              }
              val x = tokens[index++].toDoubleOrNull()
              val y = tokens[index++].toDoubleOrNull()
              if (x == null || y == null || !x.isFinite() || !y.isFinite()) {
                valid = false
                break
              }
              commands += NativePlanSymbolCommand(token[0], x, y)
            }
            "Z" -> commands += NativePlanSymbolCommand('Z')
            else -> {
              valid = false
              break
            }
          }
        }
        commands.takeIf { valid && it.isNotEmpty() }
      }.toList()
    }
  }

  private fun drawPlanOpeningSymbols(canvas: Canvas) {
    if (!topDown) return
    for (opening in planOpeningSpecs) {
      val startX = opening.startX
      val startY = opening.startY
      val endX = opening.endX
      val endY = opening.endY
      val offset = opening.offset
      val widthMeters = opening.widthMeters

      val dx = endX - startX
      val dy = endY - startY
      val axisLength = kotlin.math.sqrt(dx * dx + dy * dy)
      if (axisLength <= 1.0e-8) continue
      val ux = dx / axisLength
      val uy = dy / axisLength
      val nx = -uy
      val ny = ux
      val centerX = startX + ux * offset
      val centerY = startY + uy * offset
      val halfWidth = widthMeters * 0.5
      val start = sourcePlanPoint(centerX - ux * halfWidth, centerY - uy * halfWidth)
      val end = sourcePlanPoint(centerX + ux * halfWidth, centerY + uy * halfWidth)
      val halfThickness = opening.halfThickness
      val cutStart = project(
        sourcePlanPoint(
          centerX - ux * halfWidth + nx * halfThickness,
          centerY - uy * halfWidth + ny * halfThickness,
        ),
      ) ?: continue
      val cutEnd = project(
        sourcePlanPoint(
          centerX + ux * halfWidth + nx * halfThickness,
          centerY + uy * halfWidth + ny * halfThickness,
        ),
      ) ?: continue
      val cutEndBack = project(
        sourcePlanPoint(
          centerX + ux * halfWidth - nx * halfThickness,
          centerY + uy * halfWidth - ny * halfThickness,
        ),
      ) ?: continue
      val cutStartBack = project(
        sourcePlanPoint(
          centerX - ux * halfWidth - nx * halfThickness,
          centerY - uy * halfWidth - ny * halfThickness,
        ),
      ) ?: continue
      // The opening objects are hidden as full prisms in top-down mode. Clear
      // their host wall footprint here before drawing the familiar symbol so
      // the wall itself visibly contains the opening.
      reusableOpeningCutPath.reset()
      reusableOpeningCutPath.moveTo(cutStart.x, cutStart.y)
      reusableOpeningCutPath.lineTo(cutEnd.x, cutEnd.y)
      reusableOpeningCutPath.lineTo(cutEndBack.x, cutEndBack.y)
      reusableOpeningCutPath.lineTo(cutStartBack.x, cutStartBack.y)
      reusableOpeningCutPath.close()
      canvas.drawPath(reusableOpeningCutPath, openingCutPaint)
      val openEnd = sourcePlanPoint(
        centerX - ux * halfWidth + nx * widthMeters,
        centerY - uy * halfWidth + ny * widthMeters,
      )
      val first = project(start) ?: continue
      val second = project(end) ?: continue
      val open = project(openEnd) ?: continue
      openingPaint.color = if (opening.elementId != null && selectedIds.contains(opening.elementId)) {
        Color.rgb(37, 99, 235)
      } else {
        Color.rgb(17, 24, 39)
      }
      if (opening.kind == "window") {
        val selected = opening.elementId != null && selectedIds.contains(opening.elementId)
        val strokeColor = if (selected) Color.rgb(37, 99, 235) else Color.rgb(30, 41, 59)
        windowPaint.color = strokeColor
        windowPaint.strokeWidth = context.resources.displayMetrics.density * (if (selected) 2.2f else 1.35f)

        // 1. Wall cut jambs: openings cut through host wall
        canvas.drawLine(cutStart.x, cutStart.y, cutStartBack.x, cutStartBack.y, windowPaint)
        canvas.drawLine(cutEnd.x, cutEnd.y, cutEndBack.x, cutEndBack.y, windowPaint)

        // 2. Exterior and interior sill boundary lines (exterior extends 35mm)
        val sillExt = 0.035
        val sOuterStart = project(sourcePlanPoint(centerX - ux * (halfWidth + sillExt) + nx * (halfThickness + sillExt), centerY - uy * (halfWidth + sillExt) + ny * (halfThickness + sillExt)))
        val sOuterEnd = project(sourcePlanPoint(centerX + ux * (halfWidth + sillExt) + nx * (halfThickness + sillExt), centerY + uy * (halfWidth + sillExt) + ny * (halfThickness + sillExt)))
        windowSillPaint.color = if (selected) Color.rgb(59, 130, 246) else Color.rgb(100, 116, 139)
        if (sOuterStart != null && sOuterEnd != null) {
          canvas.drawLine(sOuterStart.x, sOuterStart.y, sOuterEnd.x, sOuterEnd.y, windowSillPaint)
        } else {
          canvas.drawLine(cutStart.x, cutStart.y, cutEnd.x, cutEnd.y, windowSillPaint)
        }
        canvas.drawLine(cutStartBack.x, cutStartBack.y, cutEndBack.x, cutEndBack.y, windowSillPaint)

        // 3. Window jamb frame boxes on both sides (50-55mm)
        val frameWidth = kotlin.math.min(widthMeters * 0.08, 0.055)
        val f1B = project(sourcePlanPoint(centerX - ux * (halfWidth - frameWidth) + nx * halfThickness, centerY - uy * (halfWidth - frameWidth) + ny * halfThickness))
        val f1C = project(sourcePlanPoint(centerX - ux * (halfWidth - frameWidth) - nx * halfThickness, centerY - uy * (halfWidth - frameWidth) - ny * halfThickness))
        if (f1B != null && f1C != null) {
          canvas.drawLine(f1B.x, f1B.y, f1C.x, f1C.y, windowPaint)
        }
        val f2A = project(sourcePlanPoint(centerX + ux * (halfWidth - frameWidth) + nx * halfThickness, centerY + uy * (halfWidth - frameWidth) + ny * halfThickness))
        val f2D = project(sourcePlanPoint(centerX + ux * (halfWidth - frameWidth) - nx * halfThickness, centerY + uy * (halfWidth - frameWidth) - ny * halfThickness))
        if (f2A != null && f2D != null) {
          canvas.drawLine(f2A.x, f2A.y, f2D.x, f2D.y, windowPaint)
        }

        // 4. Double glazing lines with subtle translucent blue glass fill
        val glassOffset = kotlin.math.min(opening.halfThickness * 0.22, 0.03)
        val g1Start = project(sourcePlanPoint(centerX - ux * (halfWidth - frameWidth) + nx * glassOffset, centerY - uy * (halfWidth - frameWidth) + ny * glassOffset))
        val g1End = project(sourcePlanPoint(centerX + ux * (halfWidth - frameWidth) + nx * glassOffset, centerY + uy * (halfWidth - frameWidth) + ny * glassOffset))
        val g2Start = project(sourcePlanPoint(centerX - ux * (halfWidth - frameWidth) - nx * glassOffset, centerY - uy * (halfWidth - frameWidth) - ny * glassOffset))
        val g2End = project(sourcePlanPoint(centerX + ux * (halfWidth - frameWidth) - nx * glassOffset, centerY + uy * (halfWidth - frameWidth) - ny * glassOffset))
        if (g1Start != null && g1End != null && g2Start != null && g2End != null) {
          reusableGlassPath.reset()
          reusableGlassPath.moveTo(g1Start.x, g1Start.y)
          reusableGlassPath.lineTo(g1End.x, g1End.y)
          reusableGlassPath.lineTo(g2End.x, g2End.y)
          reusableGlassPath.lineTo(g2Start.x, g2Start.y)
          reusableGlassPath.close()
          windowGlassFillPaint.color = if (selected) Color.argb(60, 37, 99, 235) else Color.argb(40, 56, 189, 248)
          canvas.drawPath(reusableGlassPath, windowGlassFillPaint)

          val glassLinePaint = if (selected) windowPaint else windowSillPaint
          canvas.drawLine(g1Start.x, g1Start.y, g1End.x, g1End.y, glassLinePaint)
          canvas.drawLine(g2Start.x, g2Start.y, g2End.x, g2End.y, glassLinePaint)
        }

        // 5. Type-specific window vectors:
        val clearWidth = kotlin.math.max(0.05, widthMeters - 2 * frameWidth)
        if (opening.openingType == "sliding") {
          // Sliding window: two overlapping glazed sashes with slide arrows
          val overlap = kotlin.math.min(clearWidth * 0.12, 0.06)
          val sashLen = (clearWidth + overlap) * 0.5
          val s1Start = project(sourcePlanPoint(centerX - ux * (halfWidth - frameWidth) + nx * (glassOffset * 0.7), centerY - uy * (halfWidth - frameWidth) + ny * (glassOffset * 0.7)))
          val s1End = project(sourcePlanPoint(centerX - ux * (halfWidth - frameWidth) + ux * sashLen + nx * (glassOffset * 0.7), centerY - uy * (halfWidth - frameWidth) + uy * sashLen + ny * (glassOffset * 0.7)))
          val s2Start = project(sourcePlanPoint(centerX + ux * (halfWidth - frameWidth) - ux * sashLen - nx * (glassOffset * 0.7), centerY + uy * (halfWidth - frameWidth) - uy * sashLen - ny * (glassOffset * 0.7)))
          val s2End = project(sourcePlanPoint(centerX + ux * (halfWidth - frameWidth) - nx * (glassOffset * 0.7), centerY + uy * (halfWidth - frameWidth) - ny * (glassOffset * 0.7)))
          if (s1Start != null && s1End != null) {
            canvas.drawLine(s1Start.x, s1Start.y, s1End.x, s1End.y, windowPaint)
            drawPlanSlideArrow(canvas, s1End.x, s1End.y, s1Start.x, s1Start.y, windowPaint)
          }
          if (s2Start != null && s2End != null) {
            canvas.drawLine(s2Start.x, s2Start.y, s2End.x, s2End.y, windowPaint)
            drawPlanSlideArrow(canvas, s2Start.x, s2Start.y, s2End.x, s2End.y, windowPaint)
          }
        } else if (opening.openingType == "singleSwing") {
          // Single casement window: outward-opening sash from left jamb with clean arc
          val swingAngle = 0.70 // ~40 degrees
          val cosA = kotlin.math.cos(swingAngle)
          val sinA = kotlin.math.sin(swingAngle)
          val lHingeX = centerX - ux * (halfWidth - frameWidth)
          val lHingeY = centerY - uy * (halfWidth - frameWidth)
          val lTipX = lHingeX + (ux * cosA + nx * sinA) * clearWidth
          val lTipY = lHingeY + (uy * cosA + ny * sinA) * clearWidth
          val lHingeProj = project(sourcePlanPoint(lHingeX, lHingeY))
          val lTipProj = project(sourcePlanPoint(lTipX, lTipY))
          if (lHingeProj != null && lTipProj != null) {
            windowSwingPaint.color = if (selected) Color.rgb(37, 99, 235) else Color.rgb(59, 130, 246)
            canvas.drawLine(lHingeProj.x, lHingeProj.y, lTipProj.x, lTipProj.y, windowSwingPaint)
            val sashR = kotlin.math.hypot((lTipProj.x - lHingeProj.x).toDouble(), (lTipProj.y - lHingeProj.y).toDouble()).toFloat()
            if (sashR > 2.0f) {
              val closedX = centerX + ux * (halfWidth - frameWidth)
              val closedY = centerY + uy * (halfWidth - frameWidth)
              val closedProj = project(sourcePlanPoint(closedX, closedY))
              if (closedProj != null) {
                val aStart = Math.toDegrees(atan2((closedProj.y - lHingeProj.y).toDouble(), (closedProj.x - lHingeProj.x).toDouble())).toFloat()
                val aEnd = Math.toDegrees(atan2((lTipProj.y - lHingeProj.y).toDouble(), (lTipProj.x - lHingeProj.x).toDouble())).toFloat()
                var sw = aEnd - aStart
                while (sw > 180f) sw -= 360f
                while (sw < -180f) sw += 360f
                reusableArcRect.set(lHingeProj.x - sashR, lHingeProj.y - sashR, lHingeProj.x + sashR, lHingeProj.y + sashR)
                canvas.drawArc(reusableArcRect, aStart, sw, false, windowSwingArcPaint)
              }
            }
          }
        } else if (opening.openingType == "doubleSwing") {
          // Double casement window: two outward-opening sashes meeting at center with twin arcs
          val sashLength = clearWidth * 0.5
          val swingAngle = 0.65 // ~37 degrees
          val cosA = kotlin.math.cos(swingAngle)
          val sinA = kotlin.math.sin(swingAngle)

          // Left sash
          val lHingeX = centerX - ux * (halfWidth - frameWidth)
          val lHingeY = centerY - uy * (halfWidth - frameWidth)
          val lTipX = lHingeX + (ux * cosA + nx * sinA) * sashLength
          val lTipY = lHingeY + (uy * cosA + ny * sinA) * sashLength
          val lHingeProj = project(sourcePlanPoint(lHingeX, lHingeY))
          val lTipProj = project(sourcePlanPoint(lTipX, lTipY))
          val midProj = project(sourcePlanPoint(centerX, centerY))

          if (lHingeProj != null && lTipProj != null) {
            windowSwingPaint.color = if (selected) Color.rgb(37, 99, 235) else Color.rgb(59, 130, 246)
            canvas.drawLine(lHingeProj.x, lHingeProj.y, lTipProj.x, lTipProj.y, windowSwingPaint)
            val sashR = kotlin.math.hypot((lTipProj.x - lHingeProj.x).toDouble(), (lTipProj.y - lHingeProj.y).toDouble()).toFloat()
            if (sashR > 2.0f && midProj != null) {
              val aStart = Math.toDegrees(atan2((midProj.y - lHingeProj.y).toDouble(), (midProj.x - lHingeProj.x).toDouble())).toFloat()
              val aEnd = Math.toDegrees(atan2((lTipProj.y - lHingeProj.y).toDouble(), (lTipProj.x - lHingeProj.x).toDouble())).toFloat()
              var sw = aEnd - aStart
              while (sw > 180f) sw -= 360f
              while (sw < -180f) sw += 360f
              reusableArcRect.set(lHingeProj.x - sashR, lHingeProj.y - sashR, lHingeProj.x + sashR, lHingeProj.y + sashR)
              canvas.drawArc(reusableArcRect, aStart, sw, false, windowSwingArcPaint)
            }
          }

          // Right sash
          val rHingeX = centerX + ux * (halfWidth - frameWidth)
          val rHingeY = centerY + uy * (halfWidth - frameWidth)
          val rTipX = rHingeX + (-ux * cosA + nx * sinA) * sashLength
          val rTipY = rHingeY + (-uy * cosA + ny * sinA) * sashLength
          val rHingeProj = project(sourcePlanPoint(rHingeX, rHingeY))
          val rTipProj = project(sourcePlanPoint(rTipX, rTipY))
          if (rHingeProj != null && rTipProj != null) {
            windowSwingPaint.color = if (selected) Color.rgb(37, 99, 235) else Color.rgb(59, 130, 246)
            canvas.drawLine(rHingeProj.x, rHingeProj.y, rTipProj.x, rTipProj.y, windowSwingPaint)
            val sashR = kotlin.math.hypot((rTipProj.x - rHingeProj.x).toDouble(), (rTipProj.y - rHingeProj.y).toDouble()).toFloat()
            if (sashR > 2.0f && midProj != null) {
              val aStart = Math.toDegrees(atan2((midProj.y - rHingeProj.y).toDouble(), (midProj.x - rHingeProj.x).toDouble())).toFloat()
              val aEnd = Math.toDegrees(atan2((rTipProj.y - rHingeProj.y).toDouble(), (rTipProj.x - rHingeProj.x).toDouble())).toFloat()
              var sw = aEnd - aStart
              while (sw > 180f) sw -= 360f
              while (sw < -180f) sw += 360f
              reusableArcRect.set(rHingeProj.x - sashR, rHingeProj.y - sashR, rHingeProj.x + sashR, rHingeProj.y + sashR)
              canvas.drawArc(reusableArcRect, aStart, sw, false, windowSwingArcPaint)
            }
          }

          // Center mullion divider
          val mTop = project(sourcePlanPoint(centerX + nx * halfThickness, centerY + ny * halfThickness))
          val mBot = project(sourcePlanPoint(centerX - nx * halfThickness, centerY - ny * halfThickness))
          if (mTop != null && mBot != null) {
            canvas.drawLine(mTop.x, mTop.y, mBot.x, mBot.y, windowPaint)
          }
        } else {
          // Fixed window: intermediate mullions if wide
          if (widthMeters > 1.4) {
            val bayCount = if (widthMeters > 2.6) 3 else 2
            for (i in 1 until bayCount) {
              val mX = centerX - ux * halfWidth + ux * (widthMeters * i / bayCount)
              val mY = centerY - uy * halfWidth + uy * (widthMeters * i / bayCount)
              val mTop = project(sourcePlanPoint(mX + nx * halfThickness, mY + ny * halfThickness))
              val mBot = project(sourcePlanPoint(mX - nx * halfThickness, mY - ny * halfThickness))
              if (mTop != null && mBot != null) {
                canvas.drawLine(mTop.x, mTop.y, mBot.x, mBot.y, windowPaint)
              }
            }
          }
        }

        continue
      }

      // Architectural Door representation:
      if (opening.openingType == "sliding" || opening.openingType == "pocket") {
        // Sliding / Pocket door: overlapping panels with slide arrows
        val overlap = 0.06
        val panelLen = (widthMeters + overlap) * 0.5
        val panelThick = kotlin.math.min(halfThickness * 0.35, 0.035)

        val p1Start = project(sourcePlanPoint(centerX - ux * halfWidth + nx * (panelThick * 0.6), centerY - uy * halfWidth + ny * (panelThick * 0.6)))
        val p1End = project(sourcePlanPoint(centerX - ux * halfWidth + ux * panelLen + nx * (panelThick * 0.6), centerY - uy * halfWidth + uy * panelLen + ny * (panelThick * 0.6)))
        val p2Start = project(sourcePlanPoint(centerX + ux * halfWidth - ux * panelLen - nx * (panelThick * 0.6), centerY + uy * halfWidth - uy * panelLen - ny * (panelThick * 0.6)))
        val p2End = project(sourcePlanPoint(centerX + ux * halfWidth - nx * (panelThick * 0.6), centerY + uy * halfWidth - ny * (panelThick * 0.6)))

        if (p1Start != null && p1End != null) {
          canvas.drawLine(p1Start.x, p1Start.y, p1End.x, p1End.y, openingPaint)
          drawPlanSlideArrow(canvas, p1End.x, p1End.y, p1Start.x, p1Start.y, openingPaint)
        }
        if (p2Start != null && p2End != null) {
          canvas.drawLine(p2Start.x, p2Start.y, p2End.x, p2End.y, openingPaint)
          drawPlanSlideArrow(canvas, p2Start.x, p2Start.y, p2End.x, p2End.y, openingPaint)
        }
      } else if (opening.openingType == "doubleSwing") {
        // Double swing door: two leaves meeting at center with twin quarter-circle arcs
        val halfDoorWidth = widthMeters * 0.5
        val lOpenEnd = sourcePlanPoint(
          centerX - ux * halfWidth + nx * halfDoorWidth,
          centerY - uy * halfWidth + ny * halfDoorWidth,
        )
        val rOpenEnd = sourcePlanPoint(
          centerX + ux * halfWidth + nx * halfDoorWidth,
          centerY + uy * halfWidth + ny * halfDoorWidth,
        )
        val lOpen = project(lOpenEnd)
        val rOpen = project(rOpenEnd)
        val midProj = project(sourcePlanPoint(centerX, centerY))

        if (lOpen != null && midProj != null) {
          canvas.drawLine(first.x, first.y, lOpen.x, lOpen.y, openingPaint)
          val radius = kotlin.math.hypot((midProj.x - first.x).toDouble(), (midProj.y - first.y).toDouble()).toFloat()
          if (radius > 1.0f) {
            val startAngle = Math.toDegrees(atan2((midProj.y - first.y).toDouble(), (midProj.x - first.x).toDouble())).toFloat()
            val endAngle = Math.toDegrees(atan2((lOpen.y - first.y).toDouble(), (lOpen.x - first.x).toDouble())).toFloat()
            var sweep = endAngle - startAngle
            while (sweep > 180f) sweep -= 360f
            while (sweep < -180f) sweep += 360f
            if (kotlin.math.abs(sweep) < 5f) sweep = if (sweep < 0f) -90f else 90f
            reusableArcRect.set(first.x - radius, first.y - radius, first.x + radius, first.y + radius)
            canvas.drawArc(reusableArcRect, startAngle, sweep, false, openingPaint)
          }
        }

        if (rOpen != null && midProj != null) {
          canvas.drawLine(second.x, second.y, rOpen.x, rOpen.y, openingPaint)
          val radius = kotlin.math.hypot((midProj.x - second.x).toDouble(), (midProj.y - second.y).toDouble()).toFloat()
          if (radius > 1.0f) {
            val startAngle = Math.toDegrees(atan2((midProj.y - second.y).toDouble(), (midProj.x - second.x).toDouble())).toFloat()
            val endAngle = Math.toDegrees(atan2((rOpen.y - second.y).toDouble(), (rOpen.x - second.x).toDouble())).toFloat()
            var sweep = endAngle - startAngle
            while (sweep > 180f) sweep -= 360f
            while (sweep < -180f) sweep += 360f
            if (kotlin.math.abs(sweep) < 5f) sweep = if (sweep < 0f) -90f else 90f
            reusableArcRect.set(second.x - radius, second.y - radius, second.x + radius, second.y + radius)
            canvas.drawArc(reusableArcRect, startAngle, sweep, false, openingPaint)
          }
        }
      } else {
        // Standard single swing door: leaf + single quarter-circle arc
        canvas.drawLine(first.x, first.y, open.x, open.y, openingPaint)
        val radius = kotlin.math.hypot((second.x - first.x).toDouble(), (second.y - first.y).toDouble()).toFloat()
        if (radius > 1.0f) {
          val startAngle = Math.toDegrees(atan2((second.y - first.y).toDouble(), (second.x - first.x).toDouble())).toFloat()
          val endAngle = Math.toDegrees(atan2((open.y - first.y).toDouble(), (open.x - first.x).toDouble())).toFloat()
          var sweep = endAngle - startAngle
          while (sweep > 180f) sweep -= 360f
          while (sweep < -180f) sweep += 360f
          if (kotlin.math.abs(sweep) < 5f) sweep = if (sweep < 0f) -90f else 90f
          reusableArcRect.set(first.x - radius, first.y - radius, first.x + radius, first.y + radius)
          canvas.drawArc(
            reusableArcRect,
            startAngle,
            sweep,
            false,
            openingPaint,
          )
        }
      }
    }
  }

  private fun drawPlanSlideArrow(
    canvas: Canvas,
    x1: Float,
    y1: Float,
    x2: Float,
    y2: Float,
    paint: Paint,
  ) {
    canvas.drawLine(x1, y1, x2, y2, paint)
    val dx = x2 - x1
    val dy = y2 - y1
    val len = kotlin.math.hypot(dx.toDouble(), dy.toDouble()).toFloat()
    if (len < 2.0f) return
    val ux = dx / len
    val uy = dy / len
    val arrowSize = context.resources.displayMetrics.density * 3.5f
    val p1x = x2 - ux * arrowSize - uy * (arrowSize * 0.6f)
    val p1y = y2 - uy * arrowSize + ux * (arrowSize * 0.6f)
    val p2x = x2 - ux * arrowSize + uy * (arrowSize * 0.6f)
    val p2y = y2 - uy * arrowSize - ux * (arrowSize * 0.6f)
    canvas.drawLine(x2, y2, p1x, p1y, paint)
    canvas.drawLine(x2, y2, p2x, p2y, paint)
  }

  private fun buildPlanOpeningSpecs(value: List<NativeVisualObject>): List<PlanOpeningSpec> {
    val wallsById = value.asSequence()
      .filter { it.kind == "wall" }
      .mapNotNull { wall -> wall.elementId?.let { it to wall } }
      .toMap()
    return value.asSequence()
      .filter { it.kind == "door" || it.kind == "window" }
      .mapNotNull { opening ->
        val hostId = opening.metadata["host_wall_id"]?.toLongOrNull() ?: return@mapNotNull null
        val host = wallsById[hostId] ?: return@mapNotNull null
        val startX = host.metadata["start_x"]?.toDoubleOrNull() ?: return@mapNotNull null
        val startY = host.metadata["start_y"]?.toDoubleOrNull() ?: return@mapNotNull null
        val endX = host.metadata["end_x"]?.toDoubleOrNull() ?: return@mapNotNull null
        val endY = host.metadata["end_y"]?.toDoubleOrNull() ?: return@mapNotNull null
        val offset = opening.metadata["offset_meters"]?.toDoubleOrNull() ?: return@mapNotNull null
        val widthMeters = opening.metadata["width_meters"]?.toDoubleOrNull() ?: return@mapNotNull null
        if (widthMeters <= 1.0e-6) return@mapNotNull null
        val thickness = host.metadata["thickness_meters"]?.toDoubleOrNull() ?: 0.20

        val typeStr = (opening.metadata["opening_type"]
          ?: opening.metadata["type"]
          ?: opening.metadata["opening_preset_id"]
          ?: opening.metadata["preset_id"]
          ?: opening.metadata["style"]
          ?: opening.metadata["subtype"]
          ?: "").lowercase()
        val nameStr = (opening.metadata["name"] ?: "").lowercase()
        val isSliding = typeStr.contains("sliding") || typeStr.contains("surilma") || nameStr.contains("sliding") || nameStr.contains("surilma")
        val isPocket = typeStr.contains("pocket") || typeStr.contains("kasseta") || nameStr.contains("pocket")
        val isDouble = typeStr.contains("double") || typeStr.contains("ikki") || nameStr.contains("double") || nameStr.contains("ikki") ||
          (!isSliding && !isPocket && widthMeters >= (if (opening.kind == "window") 1.25 else 1.45))
        val isFixed = typeStr.contains("fixed") || typeStr.contains("picture") || typeStr.contains("panoramic") || typeStr.contains("vitraj") ||
          nameStr.contains("panoramic") || nameStr.contains("vitraj") || (opening.kind == "window" && widthMeters >= 2.05)

        val resolvedType = when {
          isSliding -> "sliding"
          isPocket -> "pocket"
          isFixed -> "fixed"
          isDouble -> "doubleSwing"
          else -> "singleSwing"
        }

        PlanOpeningSpec(
          kind = opening.kind,
          elementId = opening.elementId,
          startX = startX,
          startY = startY,
          endX = endX,
          endY = endY,
          offset = offset,
          widthMeters = widthMeters,
          halfThickness = thickness * 0.5,
          openingType = resolvedType,
        )
      }
      .toList()
  }

  private data class PlanOpeningSpec(
    val kind: String,
    val elementId: Long?,
    val startX: Double,
    val startY: Double,
    val endX: Double,
    val endY: Double,
    val offset: Double,
    val widthMeters: Double,
    val halfThickness: Double,
    val openingType: String = "singleSwing",
  )

  private data class PlanPoint2D(val x: Double, val y: Double) {
    fun distanceTo(other: PlanPoint2D): Double = kotlin.math.hypot(other.x - x, other.y - y)
  }

  private data class PlanStairFlightGeom(
    val start: PlanPoint2D,
    val end: PlanPoint2D,
    val run: Double,
    val rise: Double,
    val stepCount: Int,
    val width: Double,
    val cutStepIndex: Int,
    val outline: List<PlanPoint2D>,
    val treadLines: List<Pair<PlanPoint2D, PlanPoint2D>>,
  )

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
    val dx = x2 - x1
    val dy = y2 - y1
    val dist = kotlin.math.hypot(dx.toDouble(), dy.toDouble()).toFloat()
    if (dist <= 1f) return
    val density = context.resources.displayMetrics.density
    val dashLen = density * dashDp
    val gapLen = density * gapDp
    val ux = dx / dist
    val uy = dy / dist
    var cursor = 0f
    while (cursor < dist) {
      val segEnd = minOf(cursor + dashLen, dist)
      canvas.drawLine(x1 + ux * cursor, y1 + uy * cursor, x1 + ux * segEnd, y1 + uy * segEnd, paint)
      cursor += dashLen + gapLen
    }
  }

  private fun rebuildPlanStairsCache() {
    val results = mutableListOf<CachedStairPlan>()
    for (objectData in allObjects) {
      if (normalizeKind(objectData.kind) != "stair") continue

      val width = objectData.metadata["width_meters"]?.toDoubleOrNull()
        ?.takeIf { it.isFinite() && it > 1.0e-6 }
        ?: run {
          val w = objectData.bounds.max.x - objectData.bounds.min.x
          val d = objectData.bounds.max.z - objectData.bounds.min.z
          if (w > 0.05 && d > 0.05) minOf(w, d) else 1.0
        }
      val totalRun = objectData.metadata["total_run_meters"]?.toDoubleOrNull()
        ?.takeIf { it.isFinite() && it > 1.0e-6 }
        ?: run {
          val w = objectData.bounds.max.x - objectData.bounds.min.x
          val d = objectData.bounds.max.z - objectData.bounds.min.z
          if (w > 0.05 && d > 0.05) maxOf(w, d) else 2.5
        }
      val totalRise = objectData.metadata["total_rise_meters"]?.toDoubleOrNull()
        ?.takeIf { it.isFinite() && it > 1.0e-6 } ?: 3.0
      val treadCountRaw = objectData.metadata["tread_count"]?.toIntOrNull()
      val riserCountRaw = objectData.metadata["riser_count"]?.toIntOrNull()
      val calculatedTreads = (totalRun / 0.28).toInt().coerceIn(8, 24)
      val treadCount = treadCountRaw ?: (riserCountRaw?.let { maxOf(1, it - 1) } ?: calculatedTreads)

      val rawPath = objectData.metadata["path_points"]
      val pathPoints = mutableListOf<PlanPoint2D>()
      if (!rawPath.isNullOrBlank()) {
        for (token in rawPath.split(';')) {
          val coords = token.split(',')
          if (coords.size != 2) continue
          val px = coords[0].trim().toDoubleOrNull()
          val py = coords[1].trim().toDoubleOrNull()
          if (px != null && py != null && px.isFinite() && py.isFinite()) {
            pathPoints.add(PlanPoint2D(px, py))
          }
        }
      }

      val flights = mutableListOf<PlanStairFlightGeom>()
      val landings = mutableListOf<List<PlanPoint2D>>()
      val halfWidth = width * 0.5
      val cutBreakSegments = mutableListOf<Pair<PlanPoint2D, PlanPoint2D>>()

      fun buildFlightGeom(
        start: PlanPoint2D,
        end: PlanPoint2D,
        run: Double,
        rise: Double,
        stepCount: Int,
        flightWidth: Double,
        cutStepIndex: Int,
      ): PlanStairFlightGeom {
        val len = if (run > 1e-6) run else 1.0
        val ux = (end.x - start.x) / len
        val uy = (end.y - start.y) / len
        val nx = -uy
        val ny = ux
        val hw = flightWidth * 0.5

        val c1 = PlanPoint2D(start.x - nx * hw, start.y - ny * hw)
        val c2 = PlanPoint2D(start.x + nx * hw, start.y + ny * hw)
        val c3 = PlanPoint2D(end.x + nx * hw, end.y + ny * hw)
        val c4 = PlanPoint2D(end.x - nx * hw, end.y - ny * hw)

        val treadLines = mutableListOf<Pair<PlanPoint2D, PlanPoint2D>>()
        val treadRun = len / stepCount
        for (s in 0..stepCount) {
          val dist = treadRun * s
          val tx = start.x + ux * dist
          val ty = start.y + uy * dist
          val left = PlanPoint2D(tx - nx * hw, ty - ny * hw)
          val right = PlanPoint2D(tx + nx * hw, ty + ny * hw)
          treadLines.add(left to right)
        }
        return PlanStairFlightGeom(
          start = start,
          end = end,
          run = run,
          rise = rise,
          stepCount = stepCount,
          width = flightWidth,
          cutStepIndex = cutStepIndex,
          outline = listOf(c1, c2, c3, c4),
          treadLines = treadLines,
        )
      }

      if (pathPoints.size >= 2) {
        if (pathPoints.size == 2) {
          val s = pathPoints[0]
          val e = pathPoints[1]
          val run = s.distanceTo(e)
          val cutIdx = (treadCount * 0.45).toInt().coerceIn(2, maxOf(2, treadCount - 2))
          val fGeom = buildFlightGeom(s, e, run, totalRise, treadCount, width, cutIdx)
          flights.add(fGeom)
          if (fGeom.treadLines.size > cutIdx) {
            val pair = fGeom.treadLines[cutIdx]
            val ux = (e.x - s.x) / if (run > 1e-4) run else 1.0
            val uy = (e.y - s.y) / if (run > 1e-4) run else 1.0
            val b1 = PlanPoint2D(pair.first.x - ux * 0.08, pair.first.y - uy * 0.08)
            val b2 = PlanPoint2D(pair.second.x + ux * 0.08, pair.second.y + uy * 0.08)
            cutBreakSegments.add(b1 to b2)
          }
        } else {
          var totalPath = 0.0
          for (i in 1 until pathPoints.size) {
            totalPath += pathPoints[i - 1].distanceTo(pathPoints[i])
          }
          if (totalPath <= 1e-6) totalPath = totalRun

          var stepsUsed = 0
          for (i in 1 until pathPoints.size) {
            val pPrev = pathPoints[i - 1]
            val pCurr = pathPoints[i]
            val runSeg = pPrev.distanceTo(pCurr)
            if (runSeg <= 1e-4) continue

            val uInX = (pCurr.x - pPrev.x) / runSeg
            val uInY = (pCurr.y - pPrev.y) / runSeg
            val nInX = -uInY
            val nInY = uInX

            val flightStart = if (i == 1) pPrev else PlanPoint2D(pPrev.x + uInX * halfWidth, pPrev.y + uInY * halfWidth)
            val flightEnd = if (i == pathPoints.size - 1) pCurr else PlanPoint2D(pCurr.x - uInX * halfWidth, pCurr.y - uInY * halfWidth)
            val actualFlightRun = flightStart.distanceTo(flightEnd)

            val remainingFlights = pathPoints.size - 1 - i
            val propSteps = (treadCount * (runSeg / totalPath)).toInt()
            val stepsLeft = treadCount - stepsUsed
            val flightSteps = if (i + 1 == pathPoints.size) {
              maxOf(1, stepsLeft)
            } else {
              maxOf(1, minOf(propSteps, stepsLeft - remainingFlights))
            }
            val flightRise = totalRise * (runSeg / totalPath)
            val cutIdx = if (i == 1) (flightSteps * 0.55).toInt().coerceIn(2, maxOf(2, flightSteps - 1)) else 0

            val fGeom = buildFlightGeom(flightStart, flightEnd, actualFlightRun, flightRise, flightSteps, width, if (i == 1) cutIdx else 0)
            flights.add(fGeom)
            stepsUsed += flightSteps

            if (i == 1 && fGeom.treadLines.size > cutIdx) {
              val pair = fGeom.treadLines[cutIdx]
              val b1 = PlanPoint2D(pair.first.x - uInX * 0.08, pair.first.y - uInY * 0.08)
              val b2 = PlanPoint2D(pair.second.x + uInX * 0.08, pair.second.y + uInY * 0.08)
              cutBreakSegments.add(b1 to b2)
            }

            if (i < pathPoints.size - 1) {
              val pNext = pathPoints[i + 1]
              val runNext = pCurr.distanceTo(pNext)
              if (runNext > 1e-4) {
                val uOutX = (pNext.x - pCurr.x) / runNext
                val uOutY = (pNext.y - pCurr.y) / runNext
                val cross = uInX * uOutY - uInY * uOutX
                val turnsLeft = cross > 0
                val fullW = halfWidth * 2.0
                val landingCorners = if (!turnsLeft) {
                  listOf(
                    PlanPoint2D(pCurr.x - uInX * halfWidth - nInX * halfWidth, pCurr.y - uInY * halfWidth - nInY * halfWidth),
                    PlanPoint2D(pCurr.x - uInX * halfWidth + nInX * halfWidth, pCurr.y - uInY * halfWidth + nInY * halfWidth),
                    PlanPoint2D(pCurr.x - uInX * halfWidth + nInX * halfWidth + uInX * fullW, pCurr.y - uInY * halfWidth + nInY * halfWidth + uInY * fullW),
                    PlanPoint2D(pCurr.x + uOutX * halfWidth + (-uOutY) * halfWidth, pCurr.y + uOutY * halfWidth + uOutX * halfWidth),
                  )
                } else {
                  listOf(
                    PlanPoint2D(pCurr.x - uInX * halfWidth + nInX * halfWidth, pCurr.y - uInY * halfWidth + nInY * halfWidth),
                    PlanPoint2D(pCurr.x - uInX * halfWidth - nInX * halfWidth, pCurr.y - uInY * halfWidth - nInY * halfWidth),
                    PlanPoint2D(pCurr.x - uInX * halfWidth - nInX * halfWidth + uInX * fullW, pCurr.y - uInY * halfWidth - nInY * halfWidth + uInY * fullW),
                    PlanPoint2D(pCurr.x + uOutX * halfWidth - (-uOutY) * halfWidth, pCurr.y + uOutY * halfWidth - uOutX * halfWidth),
                  )
                }
                landings.add(landingCorners)
              }
            }
          }
        }
      } else {
        val dx = objectData.bounds.max.x - objectData.bounds.min.x
        val dz = objectData.bounds.max.z - objectData.bounds.min.z
        val s: PlanPoint2D
        val e: PlanPoint2D
        if (dx >= dz) {
          s = PlanPoint2D(objectData.bounds.min.x, (objectData.bounds.min.z + objectData.bounds.max.z) * 0.5)
          e = PlanPoint2D(objectData.bounds.max.x, (objectData.bounds.min.z + objectData.bounds.max.z) * 0.5)
        } else {
          s = PlanPoint2D((objectData.bounds.min.x + objectData.bounds.max.x) * 0.5, objectData.bounds.min.z)
          e = PlanPoint2D((objectData.bounds.min.x + objectData.bounds.max.x) * 0.5, objectData.bounds.max.z)
        }
        val run = s.distanceTo(e)
        val cutIdx = (treadCount * 0.45).toInt().coerceIn(2, maxOf(2, treadCount - 2))
        val fGeom = buildFlightGeom(s, e, run, totalRise, maxOf(1, treadCount), width, cutIdx)
        flights.add(fGeom)
        if (fGeom.treadLines.size > cutIdx) {
          val pair = fGeom.treadLines[cutIdx]
          val ux = (e.x - s.x) / if (run > 1e-4) run else 1.0
          val uy = (e.y - s.y) / if (run > 1e-4) run else 1.0
          val b1 = PlanPoint2D(pair.first.x - ux * 0.08, pair.first.y - uy * 0.08)
          val b2 = PlanPoint2D(pair.second.x + ux * 0.08, pair.second.y + uy * 0.08)
          cutBreakSegments.add(b1 to b2)
        }
      }

      if (flights.isEmpty()) continue

      val fullWalkline = mutableListOf<PlanPoint2D>()
      for (i in flights.indices) {
        if (i == 0) fullWalkline.add(flights[i].start)
        fullWalkline.add(flights[i].end)
        if (i < landings.size && i + 1 < pathPoints.size) {
          fullWalkline.add(pathPoints[i + 1])
          if (i + 1 < flights.size) fullWalkline.add(flights[i + 1].start)
        }
      }

      results.add(CachedStairPlan(
        elementId = objectData.elementId,
        landings = landings,
        flights = flights,
        cutBreakSegments = cutBreakSegments,
        fullWalkline = fullWalkline,
      ))
    }
    cachedStairPlans = results
    cachedStairsDirty = false
  }

  private fun drawPlanStairs(canvas: Canvas) {
    if (!topDown) return
    if (visibleKinds.isNotEmpty() && !visibleKinds.contains("stair")) return
    if (cachedStairsDirty || cachedStairPlans == null) {
      rebuildPlanStairsCache()
    }
    val stairs = cachedStairPlans ?: return
    for (stair in stairs) {
      val selected = stair.elementId != null && (selectedIds.contains(stair.elementId) ||
        NativeBimCacheBridge.virtualIfcPartSourceId(stair.elementId)?.let { selectedIds.contains(it) } == true)
      val flights = stair.flights
      val landings = stair.landings
      val cutBreakSegments = stair.cutBreakSegments
      val fullWalkline = stair.fullWalkline

      // 1. Draw Landings
      for (landing in landings) {
        val screenPts = landing.mapNotNull { pt -> project(sourcePlanPoint(pt.x, pt.y)) }
        if (screenPts.size < 3) continue
        val landPath = Path().apply {
          moveTo(screenPts.first().x, screenPts.first().y)
          for (pt in screenPts.drop(1)) lineTo(pt.x, pt.y)
          close()
        }
        canvas.drawPath(landPath, if (selected) planStairFillSelected else planStairFill)
        for (k in screenPts.indices) {
          val p1 = screenPts[k]
          val p2 = screenPts[(k + 1) % screenPts.size]
          drawDashedLine(canvas, p1.x, p1.y, p2.x, p2.y, planStairDashedStringer)
        }
      }

      // 2. Draw Flights
      for (fIdx in flights.indices) {
        val flight = flights[fIdx]
        val screenCorners = flight.outline.mapNotNull { pt -> project(sourcePlanPoint(pt.x, pt.y)) }
        if (screenCorners.size < 4 || flight.treadLines.isEmpty()) continue

        val flightPath = Path().apply {
          moveTo(screenCorners.first().x, screenCorners.first().y)
          for (pt in screenCorners.drop(1)) lineTo(pt.x, pt.y)
          close()
        }
        canvas.drawPath(flightPath, if (selected) planStairFillSelected else planStairFill)

        val cutIdx = flight.cutStepIndex
        val startL = project(sourcePlanPoint(flight.treadLines.first().first.x, flight.treadLines.first().first.y)) ?: continue
        val startR = project(sourcePlanPoint(flight.treadLines.first().second.x, flight.treadLines.first().second.y)) ?: continue
        val endL = project(sourcePlanPoint(flight.treadLines.last().first.x, flight.treadLines.last().first.y)) ?: continue
        val endR = project(sourcePlanPoint(flight.treadLines.last().second.x, flight.treadLines.last().second.y)) ?: continue

        if (fIdx == 0 && cutIdx >= 0 && cutIdx < flight.treadLines.size) {
          val cutL = project(sourcePlanPoint(flight.treadLines[cutIdx].first.x, flight.treadLines[cutIdx].first.y)) ?: continue
          val cutR = project(sourcePlanPoint(flight.treadLines[cutIdx].second.x, flight.treadLines[cutIdx].second.y)) ?: continue

          // Start tread nosing (solid)
          canvas.drawLine(startL.x, startL.y, startR.x, startR.y, planStairSolidStringer)
          // Left stringer: solid below cut, dashed above cut
          canvas.drawLine(startL.x, startL.y, cutL.x, cutL.y, planStairSolidStringer)
          drawDashedLine(canvas, cutL.x, cutL.y, endL.x, endL.y, planStairDashedStringer)
          // Right stringer: solid below cut, dashed above cut
          canvas.drawLine(startR.x, startR.y, cutR.x, cutR.y, planStairSolidStringer)
          drawDashedLine(canvas, cutR.x, cutR.y, endR.x, endR.y, planStairDashedStringer)
          // End tread nosing (dashed)
          drawDashedLine(canvas, endL.x, endL.y, endR.x, endR.y, planStairDashedStringer)
        } else {
          // Upper flight: completely dashed outline
          drawDashedLine(canvas, startL.x, startL.y, startR.x, startR.y, planStairDashedStringer)
          drawDashedLine(canvas, startL.x, startL.y, endL.x, endL.y, planStairDashedStringer)
          drawDashedLine(canvas, startR.x, startR.y, endR.x, endR.y, planStairDashedStringer)
          drawDashedLine(canvas, endL.x, endL.y, endR.x, endR.y, planStairDashedStringer)
        }

        // Tread nosing lines
        for (s in flight.treadLines.indices) {
          val pair = flight.treadLines[s]
          val pA = project(sourcePlanPoint(pair.first.x, pair.first.y)) ?: continue
          val pB = project(sourcePlanPoint(pair.second.x, pair.second.y)) ?: continue
          val isDashed = cutIdx >= 0 && (fIdx > 0 || s > cutIdx)
          if (!isDashed) {
            canvas.drawLine(pA.x, pA.y, pB.x, pB.y, planStairSolidTread)
          } else {
            drawDashedLine(canvas, pA.x, pA.y, pB.x, pB.y, planStairDashedTread)
          }
        }
      }

      // 3. Draw Cut Break Line (sharp architectural zigzag)
      for (seg in cutBreakSegments) {
        val s1 = project(sourcePlanPoint(seg.first.x, seg.first.y)) ?: continue
        val s2 = project(sourcePlanPoint(seg.second.x, seg.second.y)) ?: continue
        val midX = (s1.x + s2.x) * 0.5f
        val midY = (s1.y + s2.y) * 0.5f
        val dx = s2.x - s1.x
        val dy = s2.y - s1.y
        val dist = kotlin.math.hypot(dx.toDouble(), dy.toDouble()).toFloat()
        if (dist > 1f) {
          val ux = dx / dist
          val uy = dy / dist
          val nx = -uy
          val ny = ux
          val density = context.resources.displayMetrics.density
          val cutPath = Path().apply {
            moveTo(s1.x, s1.y)
            lineTo(midX - ux * (density * 8f), midY - uy * (density * 8f))
            lineTo(midX - ux * (density * 3f) + nx * (density * 6f), midY - uy * (density * 3f) + ny * (density * 6f))
            lineTo(midX + ux * (density * 3f) - nx * (density * 6f), midY + ux * (density * 3f) - ny * (density * 6f))
            lineTo(midX + ux * (density * 8f), midY + uy * (density * 8f))
            lineTo(s2.x, s2.y)
          }
          canvas.drawPath(cutPath, planStairCutBreak)
        }
      }

      // 4. Draw Walkline with start circle, dashed line, arrowhead and UP label
      if (fullWalkline.size >= 2) {
        val startScreen = project(sourcePlanPoint(fullWalkline.first().x, fullWalkline.first().y))
        val endScreen = project(sourcePlanPoint(fullWalkline.last().x, fullWalkline.last().y))
        if (startScreen != null && endScreen != null) {
          val density = context.resources.displayMetrics.density
          canvas.drawCircle(startScreen.x, startScreen.y, density * 3.5f, planStairWalklineArrow)

          for (i in 1 until fullWalkline.size) {
            val pPrev = project(sourcePlanPoint(fullWalkline[i - 1].x, fullWalkline[i - 1].y)) ?: continue
            val pCurr = project(sourcePlanPoint(fullWalkline[i].x, fullWalkline[i].y)) ?: continue
            if (i == 1) {
              val f0 = flights.first()
              if (f0.cutStepIndex >= 0 && f0.cutStepIndex < f0.treadLines.size) {
                val midTread = f0.treadLines[f0.cutStepIndex]
                val midX = (midTread.first.x + midTread.second.x) * 0.5
                val midY = (midTread.first.y + midTread.second.y) * 0.5
                val pCut = project(sourcePlanPoint(midX, midY))
                if (pCut != null) {
                  canvas.drawLine(pPrev.x, pPrev.y, pCut.x, pCut.y, planStairWalklineSolid)
                  drawDashedLine(canvas, pCut.x, pCut.y, pCurr.x, pCurr.y, planStairWalklineDashed)
                } else {
                  canvas.drawLine(pPrev.x, pPrev.y, pCurr.x, pCurr.y, planStairWalklineSolid)
                }
              } else {
                canvas.drawLine(pPrev.x, pPrev.y, pCurr.x, pCurr.y, planStairWalklineSolid)
              }
            } else {
              drawDashedLine(canvas, pPrev.x, pPrev.y, pCurr.x, pCurr.y, planStairWalklineDashed)
            }
          }

          val lastSegStart = project(sourcePlanPoint(fullWalkline[fullWalkline.size - 2].x, fullWalkline[fullWalkline.size - 2].y))
          if (lastSegStart != null) {
            val adx = endScreen.x - lastSegStart.x
            val ady = endScreen.y - lastSegStart.y
            val adist = kotlin.math.hypot(adx.toDouble(), ady.toDouble()).toFloat()
            if (adist > 1e-3f) {
              val aux = adx / adist
              val auy = ady / adist
              val anx = -auy
              val any = aux
              val arrowLen = density * 10f
              val arrowWidth = density * 5.5f

              val leftWingX = endScreen.x - aux * arrowLen + anx * arrowWidth
              val leftWingY = endScreen.y - auy * arrowLen + any * arrowWidth
              val rightWingX = endScreen.x - aux * arrowLen - anx * arrowWidth
              val rightWingY = endScreen.y - auy * arrowLen - any * arrowWidth

              val arrowPath = Path().apply {
                moveTo(endScreen.x, endScreen.y)
                lineTo(leftWingX, leftWingY)
                lineTo(rightWingX, rightWingY)
                close()
              }
              canvas.drawPath(arrowPath, planStairWalklineArrow)

              val labelX = endScreen.x + aux * (density * 6f) + anx * (density * 7f)
              val labelY = endScreen.y + auy * (density * 6f) + any * (density * 7f)
              canvas.drawText("UP", labelX, labelY, planStairWalklineText)
            }
          }
        }
      }
    }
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
