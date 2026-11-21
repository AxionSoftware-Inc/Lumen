package com.example.viewer_flutter

import android.content.res.Resources
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.PointF

/**
 * Section box boundary handles, hit testing, and 3D wireframe drawing.
 */
internal object NativeSectionBoxHelper {

  fun sectionFaceCenters(minPoint: ScenePoint, maxPoint: ScenePoint): Map<String, ScenePoint> {
    val midX = (minPoint.x + maxPoint.x) * 0.5
    val midY = (minPoint.y + maxPoint.y) * 0.5
    val midZ = (minPoint.z + maxPoint.z) * 0.5
    return mapOf(
      "xMin" to ScenePoint(minPoint.x, midY, midZ),
      "xMax" to ScenePoint(maxPoint.x, midY, midZ),
      "yMin" to ScenePoint(midX, minPoint.y, midZ),
      "yMax" to ScenePoint(midX, maxPoint.y, midZ),
      "zMin" to ScenePoint(midX, midY, minPoint.z),
      "zMax" to ScenePoint(midX, midY, maxPoint.z),
    )
  }

  fun hitSectionHandle(
    x: Float,
    y: Float,
    enabled: Boolean,
    topDown: Boolean,
    density: Float,
    minPoint: ScenePoint,
    maxPoint: ScenePoint,
    project: (ScenePoint) -> PointF?,
  ): String? {
    if (!enabled || topDown) return null
    val touch = PointF(x, y)
    val radius = density * 48f
    return sectionFaceCenters(minPoint, maxPoint).mapNotNull { (name, point) ->
      val projected = project(point) ?: return@mapNotNull null
      name to kotlin.math.hypot((projected.x - touch.x).toDouble(), (projected.y - touch.y).toDouble())
    }.filter { it.second <= radius }.minByOrNull { it.second }?.first
  }

  fun sectionAxisDelta(
    handle: String,
    dx: Float,
    dy: Float,
    minPoint: ScenePoint,
    maxPoint: ScenePoint,
    project: (ScenePoint) -> PointF?,
  ): Double {
    val centerPoint = sectionFaceCenters(minPoint, maxPoint)[handle] ?: return 0.0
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

  fun drawSectionBox(
    canvas: Canvas,
    enabled: Boolean,
    topDown: Boolean,
    resources: Resources,
    minPoint: ScenePoint,
    maxPoint: ScenePoint,
    sectionFill: Paint,
    sectionStroke: Paint,
    sectionHandle: Paint,
    project: (ScenePoint) -> PointF?,
  ) {
    if (!enabled || topDown) return
    val corners = listOf(
      ScenePoint(minPoint.x, minPoint.y, minPoint.z),
      ScenePoint(maxPoint.x, minPoint.y, minPoint.z),
      ScenePoint(maxPoint.x, maxPoint.y, minPoint.z),
      ScenePoint(minPoint.x, maxPoint.y, minPoint.z),
      ScenePoint(minPoint.x, minPoint.y, maxPoint.z),
      ScenePoint(maxPoint.x, minPoint.y, maxPoint.z),
      ScenePoint(maxPoint.x, maxPoint.y, maxPoint.z),
      ScenePoint(minPoint.x, maxPoint.y, maxPoint.z),
    ).map(project)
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
    for (point in sectionFaceCenters(minPoint, maxPoint).values.mapNotNull(project)) {
      canvas.drawCircle(point.x, point.y, radius, sectionHandle)
    }
  }
}
