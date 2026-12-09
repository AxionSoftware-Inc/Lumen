package com.example.viewer_flutter

import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PointF
import android.graphics.RectF
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.sqrt

internal data class PlanOpeningSpec(
  val kind: String,
  val elementId: Long?,
  val levelId: Long? = null,
  val startX: Double,
  val startY: Double,
  val endX: Double,
  val endY: Double,
  val offset: Double,
  val widthMeters: Double,
  val halfThickness: Double,
  val openingType: String = "singleSwing",
)

/**
 * Renders 2D architectural opening symbols (doors, windows, swing arcs, slide arrows)
 * in top-down floor plan mode.
 */
internal object NativePlanOpeningPainter {

  fun buildPlanOpeningSpecs(value: List<NativeVisualObject>): List<PlanOpeningSpec> {
    fun getWallAxis(wall: NativeVisualObject): DoubleArray {
      val sx = (wall.metadata["start_x"] ?: wall.metadata["startX"] ?: wall.metadata["axis_start_x"])?.toDoubleOrNull()
      val sy = (wall.metadata["start_y"] ?: wall.metadata["startY"] ?: wall.metadata["axis_start_y"])?.toDoubleOrNull()
      val ex = (wall.metadata["end_x"] ?: wall.metadata["endX"] ?: wall.metadata["axis_end_x"])?.toDoubleOrNull()
      val ey = (wall.metadata["end_y"] ?: wall.metadata["endY"] ?: wall.metadata["axis_end_y"])?.toDoubleOrNull()
      if (sx != null && sy != null && ex != null && ey != null) {
        return doubleArrayOf(sx, sy, ex, ey)
      }
      val wLenX = wall.bounds.max.x - wall.bounds.min.x
      val wLenY = wall.bounds.max.z - wall.bounds.min.z
      val wCenterY = -((wall.bounds.min.z + wall.bounds.max.z) * 0.5)
      val wCenterX = (wall.bounds.min.x + wall.bounds.max.x) * 0.5
      return if (wLenX >= wLenY) {
        doubleArrayOf(wall.bounds.min.x, wCenterY, wall.bounds.max.x, wCenterY)
      } else {
        doubleArrayOf(wCenterX, -wall.bounds.max.z, wCenterX, -wall.bounds.min.z)
      }
    }

    fun getWallThickness(wall: NativeVisualObject): Double {
      val t = (wall.metadata["thickness_meters"]
        ?: wall.metadata["thicknessMeters"]
        ?: wall.metadata["thickness"])?.toDoubleOrNull()
      if (t != null && t > 0.01) return t
      val wLenX = wall.bounds.max.x - wall.bounds.min.x
      val wLenY = wall.bounds.max.z - wall.bounds.min.z
      return kotlin.math.min(wLenX, wLenY).coerceIn(0.1, 0.6)
    }

    val wallsById = value.asSequence()
      .filter { resolveVisualKind(it.kind, it.metadata) == "wall" }
      .mapNotNull { wall -> wall.elementId?.let { it to wall } }
      .toMap()
    val wallsList = value.filter { resolveVisualKind(it.kind, it.metadata) == "wall" }
    val wallSpatialBuckets = mutableMapOf<Long, MutableList<NativeVisualObject>>()
    for (wall in wallsList) {
      val minBx = (wall.bounds.min.x / 4.0).toInt()
      val maxBx = (wall.bounds.max.x / 4.0).toInt()
      val bimMinY = -wall.bounds.max.z
      val bimMaxY = -wall.bounds.min.z
      val minBy = (bimMinY / 4.0).toInt()
      val maxBy = (bimMaxY / 4.0).toInt()
      val (bMinX, bMaxX) = if (minBx <= maxBx) minBx to maxBx else maxBx to minBx
      val (bMinY, bMaxY) = if (minBy <= maxBy) minBy to maxBy else maxBy to minBy
      for (bx in bMinX..bMaxX) {
        for (by in bMinY..bMaxY) {
          val key = (bx.toLong() shl 32) or (by.toLong() and 0xFFFFFFFFL)
          wallSpatialBuckets.getOrPut(key) { mutableListOf() }.add(wall)
        }
      }
    }
    return value.asSequence()
      .filter {
        val k = resolveVisualKind(it.kind, it.metadata)
        k == "door" || k == "window"
      }
      .mapNotNull { opening ->
        val hostId = (opening.metadata["host_wall_id"]
          ?: opening.metadata["hostWallId"]
          ?: opening.metadata["property.host_wall_id"])?.toLongOrNull()
        val cx = (opening.bounds.min.x + opening.bounds.max.x) * 0.5
        val cy = -((opening.bounds.min.z + opening.bounds.max.z) * 0.5)
        val opLevel = opening.levelId ?: opening.metadata["level_id"]?.toLongOrNull()

        val host = (if (hostId != null) wallsById[hostId] else null) ?: run {
          val oKey = ((cx / 4.0).toInt().toLong() shl 32) or (((cy / 4.0).toInt().toLong()) and 0xFFFFFFFFL)
          val candidateWalls = wallSpatialBuckets[oKey] ?: wallsList
          var bestWall: NativeVisualObject? = null
          var bestDist = Double.MAX_VALUE
          for (wall in candidateWalls) {
            val wLevel = wall.levelId ?: wall.metadata["level_id"]?.toLongOrNull()
            if (opLevel != null && wLevel != null && opLevel != wLevel) continue
            val axis = getWallAxis(wall)
            val dx = axis[2] - axis[0]
            val dy = axis[3] - axis[1]
            val lenSq = dx * dx + dy * dy
            if (lenSq <= 1e-6) continue
            val t = ((cx - axis[0]) * dx + (cy - axis[1]) * dy) / lenSq
            val clampedT = t.coerceIn(0.0, 1.0)
            val projX = axis[0] + clampedT * dx
            val projY = axis[1] + clampedT * dy
            val dist = kotlin.math.hypot(cx - projX, cy - projY)
            val thickness = getWallThickness(wall)
            if (dist <= thickness * 0.5 + 0.35 && dist < bestDist) {
              bestDist = dist
              bestWall = wall
            }
          }
          bestWall
        } ?: return@mapNotNull null

        val axis = getWallAxis(host)
        val startX = axis[0]
        val startY = axis[1]
        val endX = axis[2]
        val endY = axis[3]
        val dx = endX - startX
        val dy = endY - startY
        val axisLength = kotlin.math.hypot(dx, dy)
        if (axisLength <= 1.0e-6) return@mapNotNull null

        val rawOffset = (opening.metadata["offset_meters"]
          ?: opening.metadata["offsetMeters"]
          ?: opening.metadata["offset"])?.toDoubleOrNull()
        val rawWidth = (opening.metadata["width_meters"]
          ?: opening.metadata["widthMeters"]
          ?: opening.metadata["width"])?.toDoubleOrNull()

        val widthMeters = if (rawWidth != null && rawWidth > 1.0e-6) {
          rawWidth
        } else {
          val bW = kotlin.math.max(
            opening.bounds.max.x - opening.bounds.min.x,
            opening.bounds.max.z - opening.bounds.min.z
          )
          if (bW > 1.0e-6) bW else 0.9
        }

        val offset = if (rawOffset != null) {
          rawOffset
        } else {
          val proj = ((cx - startX) * dx + (cy - startY) * dy) / (axisLength * axisLength)
          (proj * axisLength).coerceIn(0.0, axisLength)
        }

        val thickness = getWallThickness(host)
        val normalizedKind = resolveVisualKind(opening.kind, opening.metadata)
        val typeStr = (opening.metadata["opening_type"]
          ?: opening.metadata["type"]
          ?: opening.metadata["opening_preset_id"]
          ?: opening.metadata["preset_id"]
          ?: opening.metadata["style"]
          ?: opening.metadata["subtype"]
          ?: "").lowercase()
        val nameStr = (opening.metadata["name"] ?: opening.metadata["property.name"] ?: "").lowercase()
        val openingRole = (opening.metadata["opening_role"] ?: "").lowercase()
        val isWallOpening = normalizedKind == "opening" ||
          openingRole == "wall_opening" ||
          nameStr == "wall opening" ||
          nameStr.contains("wall opening")
        val isSliding = typeStr.contains("sliding") || typeStr.contains("surilma") || nameStr.contains("sliding") || nameStr.contains("surilma")
        val isPocket = typeStr.contains("pocket") || typeStr.contains("kasseta") || nameStr.contains("pocket")
        val isDouble = typeStr.contains("double") || typeStr.contains("ikki") || nameStr.contains("double") || nameStr.contains("ikki") ||
          (!isSliding && !isPocket && widthMeters >= (if (normalizedKind == "window") 1.25 else 1.45))
        val isFixed = typeStr.contains("fixed") || typeStr.contains("picture") || typeStr.contains("panoramic") || typeStr.contains("vitraj") ||
          nameStr.contains("panoramic") || nameStr.contains("vitraj") || (normalizedKind == "window" && widthMeters >= 2.05)

        val resolvedType = when {
          isWallOpening -> "wallOpening"
          isSliding -> "sliding"
          isPocket -> "pocket"
          isFixed -> "fixed"
          isDouble -> "doubleSwing"
          else -> "singleSwing"
        }

        PlanOpeningSpec(
          kind = normalizedKind,
          elementId = opening.elementId,
          levelId = opening.levelId ?: opening.metadata["level_id"]?.toLongOrNull(),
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

  fun drawPlanOpeningSymbols(
    canvas: Canvas,
    context: Context,
    planOpeningSpecs: List<PlanOpeningSpec>,
    selectedIds: Set<Long>,
    activeLevelId: Long? = null,
    reusableOpeningCutPath: Path,
    reusableGlassPath: Path,
    reusableArcRect: RectF,
    openingCutPaint: Paint,
    openingPaint: Paint,
    windowPaint: Paint,
    windowSillPaint: Paint,
    windowGlassFillPaint: Paint,
    windowSwingPaint: Paint,
    windowSwingArcPaint: Paint,
    sourcePlanPoint: (Double, Double) -> ScenePoint,
    project: (ScenePoint) -> PointF?,
  ) {
    val width = canvas.width.toFloat()
    val height = canvas.height.toFloat()
    for (opening in planOpeningSpecs) {
      if (activeLevelId != null && opening.levelId != null && opening.levelId != activeLevelId) continue
      val startX = opening.startX
      val startY = opening.startY
      val endX = opening.endX
      val endY = opening.endY
      val offset = opening.offset
      val widthMeters = opening.widthMeters

      val dx = endX - startX
      val dy = endY - startY
      val axisLength = sqrt(dx * dx + dy * dy)
      if (axisLength <= 1.0e-8) continue
      val ux = dx / axisLength
      val uy = dy / axisLength
      val nx = -uy
      val ny = ux
      val centerX = startX + ux * offset
      val centerY = startY + uy * offset

      if (width > 1f && height > 1f) {
        val centerProj = project(sourcePlanPoint(centerX, centerY))
        if (centerProj != null && (centerProj.x < -150f || centerProj.x > width + 150f ||
            centerProj.y < -150f || centerProj.y > height + 150f)) {
          continue
        }
      }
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
      if (opening.openingType == "wallOpening") {
        canvas.drawLine(cutStart.x, cutStart.y, cutStartBack.x, cutStartBack.y, openingPaint)
        canvas.drawLine(cutEnd.x, cutEnd.y, cutEndBack.x, cutEndBack.y, openingPaint)
        windowSillPaint.color = if (opening.elementId != null && selectedIds.contains(opening.elementId)) {
          Color.rgb(37, 99, 235)
        } else {
          Color.argb(120, 100, 116, 139)
        }
        canvas.drawLine(cutStart.x, cutStart.y, cutEnd.x, cutEnd.y, windowSillPaint)
        canvas.drawLine(cutStartBack.x, cutStartBack.y, cutEndBack.x, cutEndBack.y, windowSillPaint)
        continue
      }
      if (opening.kind == "window") {
        val selected = opening.elementId != null && selectedIds.contains(opening.elementId)
        val strokeColor = if (selected) Color.rgb(37, 99, 235) else Color.rgb(30, 41, 59)
        windowPaint.color = strokeColor
        windowPaint.strokeWidth = context.resources.displayMetrics.density * (if (selected) 2.2f else 1.35f)

        canvas.drawLine(cutStart.x, cutStart.y, cutStartBack.x, cutStartBack.y, windowPaint)
        canvas.drawLine(cutEnd.x, cutEnd.y, cutEndBack.x, cutEndBack.y, windowPaint)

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

        val frameWidth = min(widthMeters * 0.08, 0.055)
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

        val glassOffset = min(opening.halfThickness * 0.22, 0.03)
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

        val clearWidth = max(0.05, widthMeters - 2 * frameWidth)
        if (opening.openingType == "sliding") {
          val overlap = min(clearWidth * 0.12, 0.06)
          val sashLen = (clearWidth + overlap) * 0.5
          val s1Start = project(sourcePlanPoint(centerX - ux * (halfWidth - frameWidth) + nx * (glassOffset * 0.7), centerY - uy * (halfWidth - frameWidth) + ny * (glassOffset * 0.7)))
          val s1End = project(sourcePlanPoint(centerX - ux * (halfWidth - frameWidth) + ux * sashLen + nx * (glassOffset * 0.7), centerY - uy * (halfWidth - frameWidth) + uy * sashLen + ny * (glassOffset * 0.7)))
          val s2Start = project(sourcePlanPoint(centerX + ux * (halfWidth - frameWidth) - ux * sashLen - nx * (glassOffset * 0.7), centerY + uy * (halfWidth - frameWidth) - uy * sashLen - ny * (glassOffset * 0.7)))
          val s2End = project(sourcePlanPoint(centerX + ux * (halfWidth - frameWidth) - nx * (glassOffset * 0.7), centerY + uy * (halfWidth - frameWidth) - ny * (glassOffset * 0.7)))
          if (s1Start != null && s1End != null) {
            canvas.drawLine(s1Start.x, s1Start.y, s1End.x, s1End.y, windowPaint)
            drawPlanSlideArrow(canvas, context, s1End.x, s1End.y, s1Start.x, s1Start.y, windowPaint)
          }
          if (s2Start != null && s2End != null) {
            canvas.drawLine(s2Start.x, s2Start.y, s2End.x, s2End.y, windowPaint)
            drawPlanSlideArrow(canvas, context, s2Start.x, s2Start.y, s2End.x, s2End.y, windowPaint)
          }
        } else if (opening.openingType == "singleSwing") {
          val swingAngle = 0.70
          val cosA = cos(swingAngle)
          val sinA = sin(swingAngle)
          val lHingeX = centerX - ux * (halfWidth - frameWidth)
          val lHingeY = centerY - uy * (halfWidth - frameWidth)
          val lTipX = lHingeX + (ux * cosA + nx * sinA) * clearWidth
          val lTipY = lHingeY + (uy * cosA + ny * sinA) * clearWidth
          val lHingeProj = project(sourcePlanPoint(lHingeX, lHingeY))
          val lTipProj = project(sourcePlanPoint(lTipX, lTipY))
          if (lHingeProj != null && lTipProj != null) {
            windowSwingPaint.color = if (selected) Color.rgb(37, 99, 235) else Color.rgb(59, 130, 246)
            canvas.drawLine(lHingeProj.x, lHingeProj.y, lTipProj.x, lTipProj.y, windowSwingPaint)
            val sashR = hypot((lTipProj.x - lHingeProj.x).toDouble(), (lTipProj.y - lHingeProj.y).toDouble()).toFloat()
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
          val sashLength = clearWidth * 0.5
          val swingAngle = 0.65
          val cosA = cos(swingAngle)
          val sinA = sin(swingAngle)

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
            val sashR = hypot((lTipProj.x - lHingeProj.x).toDouble(), (lTipProj.y - lHingeProj.y).toDouble()).toFloat()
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

          val rHingeX = centerX + ux * (halfWidth - frameWidth)
          val rHingeY = centerY + uy * (halfWidth - frameWidth)
          val rTipX = rHingeX + (-ux * cosA + nx * sinA) * sashLength
          val rTipY = rHingeY + (-uy * cosA + ny * sinA) * sashLength
          val rHingeProj = project(sourcePlanPoint(rHingeX, rHingeY))
          val rTipProj = project(sourcePlanPoint(rTipX, rTipY))
          if (rHingeProj != null && rTipProj != null) {
            windowSwingPaint.color = if (selected) Color.rgb(37, 99, 235) else Color.rgb(59, 130, 246)
            canvas.drawLine(rHingeProj.x, rHingeProj.y, rTipProj.x, rTipProj.y, windowSwingPaint)
            val sashR = hypot((rTipProj.x - rHingeProj.x).toDouble(), (rTipProj.y - rHingeProj.y).toDouble()).toFloat()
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

          val mTop = project(sourcePlanPoint(centerX + nx * halfThickness, centerY + ny * halfThickness))
          val mBot = project(sourcePlanPoint(centerX - nx * halfThickness, centerY - ny * halfThickness))
          if (mTop != null && mBot != null) {
            canvas.drawLine(mTop.x, mTop.y, mBot.x, mBot.y, windowPaint)
          }
        } else {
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

      if (opening.openingType == "sliding" || opening.openingType == "pocket") {
        val overlap = 0.06
        val panelLen = (widthMeters + overlap) * 0.5
        val panelThick = min(halfThickness * 0.35, 0.035)

        val p1Start = project(sourcePlanPoint(centerX - ux * halfWidth + nx * (panelThick * 0.6), centerY - uy * halfWidth + ny * (panelThick * 0.6)))
        val p1End = project(sourcePlanPoint(centerX - ux * halfWidth + ux * panelLen + nx * (panelThick * 0.6), centerY - uy * halfWidth + uy * panelLen + ny * (panelThick * 0.6)))
        val p2Start = project(sourcePlanPoint(centerX + ux * halfWidth - ux * panelLen - nx * (panelThick * 0.6), centerY + uy * halfWidth - uy * panelLen - ny * (panelThick * 0.6)))
        val p2End = project(sourcePlanPoint(centerX + ux * halfWidth - nx * (panelThick * 0.6), centerY + uy * halfWidth - ny * (panelThick * 0.6)))

        if (p1Start != null && p1End != null) {
          canvas.drawLine(p1Start.x, p1Start.y, p1End.x, p1End.y, openingPaint)
          drawPlanSlideArrow(canvas, context, p1End.x, p1End.y, p1Start.x, p1Start.y, openingPaint)
        }
        if (p2Start != null && p2End != null) {
          canvas.drawLine(p2Start.x, p2Start.y, p2End.x, p2End.y, openingPaint)
          drawPlanSlideArrow(canvas, context, p2Start.x, p2Start.y, p2End.x, p2End.y, openingPaint)
        }
      } else if (opening.openingType == "doubleSwing") {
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
          val radius = hypot((midProj.x - first.x).toDouble(), (midProj.y - first.y).toDouble()).toFloat()
          if (radius > 1.0f) {
            val startAngle = Math.toDegrees(atan2((midProj.y - first.y).toDouble(), (midProj.x - first.x).toDouble())).toFloat()
            val endAngle = Math.toDegrees(atan2((lOpen.y - first.y).toDouble(), (lOpen.x - first.x).toDouble())).toFloat()
            var sweep = endAngle - startAngle
            while (sweep > 180f) sweep -= 360f
            while (sweep < -180f) sweep += 360f
            if (abs(sweep) < 5f) sweep = if (sweep < 0f) -90f else 90f
            reusableArcRect.set(first.x - radius, first.y - radius, first.x + radius, first.y + radius)
            canvas.drawArc(reusableArcRect, startAngle, sweep, false, openingPaint)
          }
        }

        if (rOpen != null && midProj != null) {
          canvas.drawLine(second.x, second.y, rOpen.x, rOpen.y, openingPaint)
          val radius = hypot((midProj.x - second.x).toDouble(), (midProj.y - second.y).toDouble()).toFloat()
          if (radius > 1.0f) {
            val startAngle = Math.toDegrees(atan2((midProj.y - second.y).toDouble(), (midProj.x - second.x).toDouble())).toFloat()
            val endAngle = Math.toDegrees(atan2((rOpen.y - second.y).toDouble(), (rOpen.x - second.x).toDouble())).toFloat()
            var sweep = endAngle - startAngle
            while (sweep > 180f) sweep -= 360f
            while (sweep < -180f) sweep += 360f
            if (abs(sweep) < 5f) sweep = if (sweep < 0f) -90f else 90f
            reusableArcRect.set(second.x - radius, second.y - radius, second.x + radius, second.y + radius)
            canvas.drawArc(reusableArcRect, startAngle, sweep, false, openingPaint)
          }
        }
      } else {
        canvas.drawLine(first.x, first.y, open.x, open.y, openingPaint)
        val radius = hypot((second.x - first.x).toDouble(), (second.y - first.y).toDouble()).toFloat()
        if (radius > 1.0f) {
          val startAngle = Math.toDegrees(atan2((second.y - first.y).toDouble(), (second.x - first.x).toDouble())).toFloat()
          val endAngle = Math.toDegrees(atan2((open.y - first.y).toDouble(), (open.x - first.x).toDouble())).toFloat()
          var sweep = endAngle - startAngle
          while (sweep > 180f) sweep -= 360f
          while (sweep < -180f) sweep += 360f
          if (abs(sweep) < 5f) sweep = if (sweep < 0f) -90f else 90f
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

  fun drawPlanSlideArrow(
    canvas: Canvas,
    context: Context,
    x1: Float,
    y1: Float,
    x2: Float,
    y2: Float,
    paint: Paint,
  ) {
    canvas.drawLine(x1, y1, x2, y2, paint)
    val dx = x2 - x1
    val dy = y2 - y1
    val len = hypot(dx.toDouble(), dy.toDouble()).toFloat()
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
}
