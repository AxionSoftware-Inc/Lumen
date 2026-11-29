package com.example.viewer_flutter

import android.content.Context
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PointF
import kotlin.math.hypot

internal data class PlanPoint2D(val x: Double, val y: Double) {
  fun distanceTo(other: PlanPoint2D): Double = hypot(other.x - x, other.y - y)
}

internal data class PlanStairFlightGeom(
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

internal data class CachedStairPlan(
  val elementId: Long?,
  val levelId: Long? = null,
  val landings: List<List<PlanPoint2D>>,
  val flights: List<PlanStairFlightGeom>,
  val cutBreakSegments: List<Pair<PlanPoint2D, PlanPoint2D>>,
  val fullWalkline: List<PlanPoint2D>,
)

/**
 * Renders 2D architectural stairs, treads, walking lines, and breaklines in floor plan mode.
 */
internal object NativePlanStairPainter {

  fun drawDashedLine(
    canvas: Canvas,
    context: Context,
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
    val dist = hypot(dx.toDouble(), dy.toDouble()).toFloat()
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

  fun rebuildPlanStairsCache(allObjects: List<NativeVisualObject>): List<CachedStairPlan> {
    val results = mutableListOf<CachedStairPlan>()
    for (objectData in allObjects) {
      if (resolveVisualKind(objectData.kind, objectData.metadata) != "stair") continue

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
        val bimMinY = -objectData.bounds.max.z
        val bimMaxY = -objectData.bounds.min.z
        val bimCenterY = (bimMinY + bimMaxY) * 0.5
        val bimCenterX = (objectData.bounds.min.x + objectData.bounds.max.x) * 0.5
        val s: PlanPoint2D
        val e: PlanPoint2D
        if (dx >= dz) {
          s = PlanPoint2D(objectData.bounds.min.x, bimCenterY)
          e = PlanPoint2D(objectData.bounds.max.x, bimCenterY)
        } else {
          s = PlanPoint2D(bimCenterX, bimMinY)
          e = PlanPoint2D(bimCenterX, bimMaxY)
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
        levelId = objectData.levelId ?: objectData.metadata["level_id"]?.toLongOrNull(),
        landings = landings,
        flights = flights,
        cutBreakSegments = cutBreakSegments,
        fullWalkline = fullWalkline,
      ))
    }
    return results
  }

  fun drawPlanStairs(
    canvas: Canvas,
    context: Context,
    cachedStairPlans: List<CachedStairPlan>?,
    selectedIds: Set<Long>,
    activeLevelId: Long? = null,
    planStairFill: Paint,
    planStairFillSelected: Paint,
    planStairSolidStringer: Paint,
    planStairDashedStringer: Paint,
    planStairSolidTread: Paint,
    planStairDashedTread: Paint,
    planStairCutBreak: Paint,
    planStairWalklineSolid: Paint,
    planStairWalklineDashed: Paint,
    planStairWalklineArrow: Paint,
    planStairWalklineText: Paint,
    sourcePlanPoint: (Double, Double) -> ScenePoint,
    project: (ScenePoint) -> PointF?,
  ) {
    val stairs = cachedStairPlans ?: return
    for (stair in stairs) {
      if (activeLevelId != null && stair.levelId != null && stair.levelId != activeLevelId) {
        continue
      }
      val selected = stair.elementId != null && (selectedIds.contains(stair.elementId) ||
        NativeBimCacheBridge.virtualIfcPartSourceId(stair.elementId)?.let { selectedIds.contains(it) } == true)
      val flights = stair.flights
      val landings = stair.landings
      val cutBreakSegments = stair.cutBreakSegments
      val fullWalkline = stair.fullWalkline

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
          drawDashedLine(canvas, context, p1.x, p1.y, p2.x, p2.y, planStairDashedStringer)
        }
      }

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

          canvas.drawLine(startL.x, startL.y, startR.x, startR.y, planStairSolidStringer)
          canvas.drawLine(startL.x, startL.y, cutL.x, cutL.y, planStairSolidStringer)
          drawDashedLine(canvas, context, cutL.x, cutL.y, endL.x, endL.y, planStairDashedStringer)
          canvas.drawLine(startR.x, startR.y, cutR.x, cutR.y, planStairSolidStringer)
          drawDashedLine(canvas, context, cutR.x, cutR.y, endR.x, endR.y, planStairDashedStringer)
          drawDashedLine(canvas, context, endL.x, endL.y, endR.x, endR.y, planStairDashedStringer)
        } else {
          drawDashedLine(canvas, context, startL.x, startL.y, startR.x, startR.y, planStairDashedStringer)
          drawDashedLine(canvas, context, startL.x, startL.y, endL.x, endL.y, planStairDashedStringer)
          drawDashedLine(canvas, context, startR.x, startR.y, endR.x, endR.y, planStairDashedStringer)
          drawDashedLine(canvas, context, endL.x, endL.y, endR.x, endR.y, planStairDashedStringer)
        }

        for (s in flight.treadLines.indices) {
          val pair = flight.treadLines[s]
          val pA = project(sourcePlanPoint(pair.first.x, pair.first.y)) ?: continue
          val pB = project(sourcePlanPoint(pair.second.x, pair.second.y)) ?: continue
          val isDashed = cutIdx >= 0 && (fIdx > 0 || s > cutIdx)
          if (!isDashed) {
            canvas.drawLine(pA.x, pA.y, pB.x, pB.y, planStairSolidTread)
          } else {
            drawDashedLine(canvas, context, pA.x, pA.y, pB.x, pB.y, planStairDashedTread)
          }
        }
      }

      for (seg in cutBreakSegments) {
        val s1 = project(sourcePlanPoint(seg.first.x, seg.first.y)) ?: continue
        val s2 = project(sourcePlanPoint(seg.second.x, seg.second.y)) ?: continue
        val midX = (s1.x + s2.x) * 0.5f
        val midY = (s1.y + s2.y) * 0.5f
        val dx = s2.x - s1.x
        val dy = s2.y - s1.y
        val dist = hypot(dx.toDouble(), dy.toDouble()).toFloat()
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
                  drawDashedLine(canvas, context, pCut.x, pCut.y, pCurr.x, pCurr.y, planStairWalklineDashed)
                } else {
                  canvas.drawLine(pPrev.x, pPrev.y, pCurr.x, pCurr.y, planStairWalklineSolid)
                }
              } else {
                canvas.drawLine(pPrev.x, pPrev.y, pCurr.x, pCurr.y, planStairWalklineSolid)
              }
            } else {
              drawDashedLine(canvas, context, pPrev.x, pPrev.y, pCurr.x, pCurr.y, planStairWalklineDashed)
            }
          }

          val lastSegStart = project(sourcePlanPoint(fullWalkline[fullWalkline.size - 2].x, fullWalkline[fullWalkline.size - 2].y))
          if (lastSegStart != null) {
            val adx = endScreen.x - lastSegStart.x
            val ady = endScreen.y - lastSegStart.y
            val adist = hypot(adx.toDouble(), ady.toDouble()).toFloat()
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
}
