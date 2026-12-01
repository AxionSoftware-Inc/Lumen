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
  data class PlanShadowPaths(
    val tallPath: Path?,
    val mediumPath: Path?,
    val lowPath: Path?,
  )

  private val shadowPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.FILL
    color = Color.argb(95, 15, 23, 42)
  }
  private val wallUnderlayPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.FILL
    color = Color.WHITE
  }

  fun drawPlanWallContours(
    canvas: Canvas,
    context: Context,
    joinedPath: Path?,
    shadowPaths: PlanShadowPaths? = null,
    shadowsEnabled: Boolean,
    wireframe: Boolean,
    sunAzimuthDegrees: Double = 135.0,
    sunAltitudeDegrees: Double = 45.0,
    shadowIntensity: Double = 0.38,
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
      val azRad = Math.toRadians(sunAzimuthDegrees)
      val altRad = Math.toRadians(sunAltitudeDegrees.coerceIn(15.0, 80.0))
      val cotAlt = (kotlin.math.cos(altRad) / kotlin.math.max(kotlin.math.sin(altRad), 0.15))
        .coerceIn(0.25, 2.2)
      val shadowDistance = (0.55f * cotAlt.toFloat() * pxPerM)
        .coerceIn(8f * density, 32f * density) / pxPerM
      val sDx = shadowDistance * kotlin.math.cos(azRad).toFloat()
      val sDy = shadowDistance * kotlin.math.sin(azRad).toFloat()
      shadowPaint.color = Color.argb(
        (shadowIntensity * 255.0).toInt().coerceIn(20, 180),
        15,
        23,
        42,
      )

      fun drawTierShadow(path: Path?, scale: Float) {
        if (path == null) return
        canvas.save()
        canvas.translate(sDx * scale, sDy * scale)
        canvas.drawPath(path, shadowPaint)
        canvas.restore()
      }

      drawTierShadow(shadowPaths?.lowPath, 0.25f)
      drawTierShadow(shadowPaths?.mediumPath, 0.55f)
      drawTierShadow(shadowPaths?.tallPath ?: joinedPath, 1.0f)

      // Solid background underlay prevents shadows from darkening wall interiors
      canvas.drawPath(joinedPath, wallUnderlayPaint)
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

  fun rebuildPlanShadowPaths(
    allObjects: List<NativeVisualObject>,
    visibleKinds: Set<String>,
    activeLevelId: Long? = null,
    wallPath: Path?,
  ): PlanShadowPaths {
    val tallPath = Path().apply { fillType = Path.FillType.WINDING }
    val mediumPath = Path().apply { fillType = Path.FillType.WINDING }
    val lowPath = Path().apply { fillType = Path.FillType.WINDING }
    var hasTall = false
    var hasMedium = false
    var hasLow = false

    if (wallPath != null) {
      tallPath.addPath(wallPath)
      hasTall = true
    }

    for (objectData in allObjects) {
      val kind = resolveVisualKind(objectData.kind, objectData.metadata)
      if (kind == "wall" || kind == "floor" || kind == "slab" || kind == "ceiling" || kind == "roof" || kind == "site" || kind == "room") {
        continue
      }
      if (visibleKinds.isNotEmpty() && !visibleKinds.contains(kind)) continue
      if (activeLevelId != null) {
        val objLevel = objectData.levelId ?: objectData.metadata["level_id"]?.toLongOrNull()
        if (objLevel != null && objLevel != activeLevelId) continue
      }
      val minX = objectData.bounds.min.x.toFloat()
      val maxX = objectData.bounds.max.x.toFloat()
      val minZ = objectData.bounds.min.z.toFloat()
      val maxZ = objectData.bounds.max.z.toFloat()
      if (!minX.isFinite() || !maxX.isFinite() || !minZ.isFinite() || !maxZ.isFinite()) continue
      if (maxX - minX < 0.02f || maxZ - minZ < 0.02f) continue

      when (kind) {
        "column" -> {
          tallPath.addRect(minX, minZ, maxX, maxZ, Path.Direction.CW)
          hasTall = true
        }
        "stair" -> {
          mediumPath.addRect(minX, minZ, maxX, maxZ, Path.Direction.CW)
          hasMedium = true
        }
        "furniture", "casework", "equipment", "fixture" -> {
          lowPath.addRect(minX, minZ, maxX, maxZ, Path.Direction.CW)
          hasLow = true
        }
      }
    }

    return PlanShadowPaths(
      tallPath = if (hasTall) tallPath else null,
      mediumPath = if (hasMedium) mediumPath else null,
      lowPath = if (hasLow) lowPath else null,
    )
  }
}
