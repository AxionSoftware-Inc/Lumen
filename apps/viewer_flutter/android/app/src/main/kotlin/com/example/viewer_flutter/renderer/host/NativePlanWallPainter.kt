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
    val modelToScreen = android.graphics.Matrix().apply {
      setValues(floatArrayOf(
        unitX.x - origin.x, unitZ.x - origin.x, origin.x,
        unitX.y - origin.y, unitZ.y - origin.y, origin.y,
        0f, 0f, 1f,
      ))
    }
    val screenPath = Path()
    joinedPath.transform(modelToScreen, screenPath)

    if (shadowsEnabled && !wireframe) {
      val density = context.resources.displayMetrics.density
      val pxPerM = kotlin.math.abs(unitX.x - origin.x).coerceAtLeast(10f)
      val shadowDistance = (1.4f * pxPerM).coerceIn(24f * density, 55f * density)
      val dx = shadowDistance * 0.7071f
      val dy = shadowDistance * 0.7071f

      val layerPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.argb(65, 15, 23, 42)
        maskFilter = BlurMaskFilter(3.5f * density, BlurMaskFilter.Blur.NORMAL)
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

  fun rebuildPlanWallPath(
    allObjects: List<NativeVisualObject>,
    visibleKinds: Set<String>,
    cachedWallProfiles: MutableList<List<ScenePoint>>,
    sourcePlanPoint: (Double, Double) -> ScenePoint,
  ): Path? {
    cachedWallProfiles.clear()
    if (visibleKinds.isNotEmpty() && !visibleKinds.contains("wall")) return null

    val joinedPath = Path()
    var hasJoinedPath = false

    fun addFootprint(profile: List<ScenePoint>): Boolean {
      if (profile.size < 2) return false
      cachedWallProfiles.add(profile)
      val wallPath = Path().apply {
        moveTo(profile.first().x.toFloat(), profile.first().z.toFloat())
        for (point in profile.drop(1)) lineTo(point.x.toFloat(), point.z.toFloat())
        if (profile.size >= 3) close()
      }
      if (!hasJoinedPath) {
        joinedPath.set(wallPath)
        hasJoinedPath = true
      } else if (!joinedPath.op(wallPath, Path.Op.UNION)) {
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
    return if (hasJoinedPath) joinedPath else null
  }
}
