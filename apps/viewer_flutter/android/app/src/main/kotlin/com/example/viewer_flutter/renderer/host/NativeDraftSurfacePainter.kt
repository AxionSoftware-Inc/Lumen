package com.example.viewer_flutter

import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PointF

/**
 * Renders interactive draft boundary sketches (rooms, ceilings, roofs) on the canvas overlay.
 */
internal object NativeDraftSurfacePainter {

  fun drawDraftSurface(
    canvas: Canvas,
    context: Context,
    surface: NativeSurfaceDraft?,
    draftFillPaint: Paint,
    draftStrokePaint: Paint,
    draftCandidatePaint: Paint,
    draftVertexFillPaint: Paint,
    draftVertexStrokePaint: Paint,
    draftVertexWhitePaint: Paint,
    project: (ScenePoint) -> PointF?,
  ) {
    if (surface == null || surface.points.isEmpty()) return
    val density = context.resources.displayMetrics.density
    val projected = surface.points.mapNotNull { project(it) }
    if (projected.isEmpty()) return

    val isBoundarySketch = surface.boundarySketch
    val strokeColor = if (isBoundarySketch) {
      Color.rgb(225, 29, 114)
    } else {
      when (surface.kind) {
        "room-valid" -> Color.rgb(2, 132, 199)
        "room-invalid" -> Color.rgb(217, 119, 6)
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
        "room-invalid" -> Color.argb(68, 245, 158, 11)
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

      if (surface.kind == "room-valid" || surface.kind == "room-invalid") {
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
      } else if (surface.kind != "room-valid" && surface.kind != "room-invalid") {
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
}
