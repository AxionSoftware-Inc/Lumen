package com.example.viewer_flutter

import android.content.Context
import android.graphics.BlurMaskFilter
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PointF

/**
 * 2D architectural wall contour and directional ambient shadow rendering for top-down plan view.
 */
internal object NativePlanWallPainter {

  private val matrixValues = FloatArray(9)
  private val modelToScreenMatrix = android.graphics.Matrix()
  private val shadowPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.FILL
    color = Color.argb(95, 15, 23, 42)
  }

  fun drawPlanWallContours(
    canvas: Canvas,
    context: Context,
    joinedPath: Path?,
    shadowsEnabled: Boolean,
    wireframe: Boolean,
    planWallFill: Paint,
    planWallOutline: Paint,
    project: (ScenePoint) -> PointF?,
  ) {
    if (joinedPath == null) return
    val origin = project(ScenePoint(0.0, 0.0, 0.0))
    val unitX = project(ScenePoint(1.0, 0.0, 0.0))
    val unitZ = project(ScenePoint(0.0, 0.0, 1.0))
    if (origin == null || unitX == null || unitZ == null) return

    matrixValues[0] = unitX.x - origin.x
    matrixValues[1] = unitZ.x - origin.x
    matrixValues[2] = origin.x
    matrixValues[3] = unitX.y - origin.y
    matrixValues[4] = unitZ.y - origin.y
    matrixValues[5] = origin.y
    matrixValues[6] = 0f
    matrixValues[7] = 0f
    matrixValues[8] = 1f
    modelToScreenMatrix.setValues(matrixValues)

    val pxPerM = kotlin.math.hypot(
      (unitX.x - origin.x).toDouble(),
      (unitX.y - origin.y).toDouble(),
    ).toFloat().coerceAtLeast(1e-4f)

    canvas.save()
    canvas.concat(modelToScreenMatrix)

    val baseOutlineWidth = planWallOutline.strokeWidth
    planWallOutline.strokeWidth = baseOutlineWidth / pxPerM

    if (shadowsEnabled && !wireframe) {
      val density = context.resources.displayMetrics.density
      val shadowDistance = (0.55f * pxPerM).coerceIn(10f * density, 24f * density) / pxPerM
      val sDx = shadowDistance * 0.7071f
      val sDy = shadowDistance * 0.7071f

      canvas.save()
      canvas.translate(sDx, sDy)
      canvas.drawPath(joinedPath, shadowPaint)
      canvas.restore()
    }

    if (!wireframe) {
      canvas.drawPath(joinedPath, planWallFill)
    }
    canvas.drawPath(joinedPath, planWallOutline)

    planWallOutline.strokeWidth = baseOutlineWidth
    canvas.restore()
  }

  fun rebuildPlanWallPath(
    allObjects: List<NativeVisualObject>,
    visibleKinds: Set<String>,
    activeLevelId: Long? = null,
    cachedWallProfiles: MutableList<List<ScenePoint>>,
    sourcePlanPoint: (Double, Double) -> ScenePoint,
  ): Path? {
    cachedWallProfiles.clear()
    if (visibleKinds.isNotEmpty() && !visibleKinds.contains("wall")) return null

    val joinedPath = Path().apply {
      fillType = Path.FillType.WINDING
    }
    var hasJoinedPath = false

    fun addFootprint(profile: List<ScenePoint>): Boolean {
      if (profile.size < 2) return false
      cachedWallProfiles.add(profile)
      val wallPath = Path().apply {
        moveTo(profile.first().x.toFloat(), profile.first().z.toFloat())
        for (point in profile.drop(1)) lineTo(point.x.toFloat(), point.z.toFloat())
        if (profile.size >= 3) close()
      }
      joinedPath.addPath(wallPath)
      hasJoinedPath = true
      return true
    }

    for (objectData in allObjects) {
      if (resolveVisualKind(objectData.kind, objectData.metadata) != "wall") continue
      if (activeLevelId != null) {
        val objLevel = objectData.levelId ?: objectData.metadata["level_id"]?.toLongOrNull()
        if (objLevel != null && objLevel != activeLevelId) continue
      }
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

      val startX = (objectData.metadata["start_x"] ?: objectData.metadata["startX"] ?: objectData.metadata["axis_start_x"])?.toDoubleOrNull() ?: continue
      val startY = (objectData.metadata["start_y"] ?: objectData.metadata["startY"] ?: objectData.metadata["axis_start_y"])?.toDoubleOrNull() ?: continue
      val endX = (objectData.metadata["end_x"] ?: objectData.metadata["endX"] ?: objectData.metadata["axis_end_x"])?.toDoubleOrNull() ?: continue
      val endY = (objectData.metadata["end_y"] ?: objectData.metadata["endY"] ?: objectData.metadata["axis_end_y"])?.toDoubleOrNull() ?: continue
      val thickness = (objectData.metadata["thickness_meters"] ?: objectData.metadata["thicknessMeters"] ?: objectData.metadata["thickness"])?.toDoubleOrNull()
        ?.takeIf { it > 0.0 } ?: 0.25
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
    return if (hasJoinedPath) joinedPath else null
  }
}
