package com.example.viewer_flutter

import android.content.res.Resources
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Path
import kotlin.math.max

/**
 * 2D architectural family symbol rendering (columns, furniture, casework, custom SVGs) for top-down plan view.
 */
internal object NativePlanFamilyPainter {

  fun familyModelPaths(
    svg: String?,
    familyPathCache: MutableMap<String, List<Path>>,
    familySymbolCache: MutableMap<String, List<List<NativePlanSymbolCommand>>>,
  ): List<Path> {
    val rawSvg = svg?.trim().orEmpty()
    if (rawSvg.isEmpty()) return emptyList()
    return familyPathCache.getOrPut(rawSvg) {
      val paths = mutableListOf<Path>()
      val symbolCommands = familyPlanPaths(rawSvg, familySymbolCache)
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

  fun familyPlanPaths(
    svg: String?,
    familySymbolCache: MutableMap<String, List<List<NativePlanSymbolCommand>>>,
  ): List<List<NativePlanSymbolCommand>> {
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

  fun drawPlanFamilySymbols(
    canvas: Canvas,
    topDown: Boolean,
    width: Int,
    height: Int,
    topDownZoom: Double,
    resources: Resources,
    allObjects: List<NativeVisualObject>,
    visibleKinds: Set<String>,
    activeLevelId: Long?,
    center: ScenePoint,
    movePreviewId: Long?,
    movePreviewDx: Double,
    movePreviewDy: Double,
    selectedIds: Set<Long>,
    familyNormalFill: Paint,
    familySelectedFill: Paint,
    familyNormalStroke: Paint,
    familySelectedStroke: Paint,
    familyPathCache: MutableMap<String, List<Path>>,
    familySymbolCache: MutableMap<String, List<List<NativePlanSymbolCommand>>>,
  ) {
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
      val kind = resolveVisualKind(objectData.kind, objectData.metadata)
      val category = objectData.metadata["category"]?.trim()?.lowercase() ?: ""
      val famName = objectData.metadata["family_name"]?.trim()?.lowercase() ?: ""
      val hasPlanSvg = !objectData.metadata["family_plan_svg"].isNullOrBlank()
      val hasFamilyAsset = !objectData.metadata["family_asset_id"].isNullOrBlank() ||
        !objectData.metadata["property.family_asset_id"].isNullOrBlank()
      val isExplicitFurniture = kind == "furniture" || kind == "casework" ||
        category.contains("furniture") || category.contains("casework") ||
        category.contains("chair") || category.contains("table") || category.contains("desk") ||
        famName.contains("furniture") || famName.contains("table") || famName.contains("desk") || famName.contains("chair")
      val isColumn = kind == "column" || category.contains("column") || famName.contains("column")

      val isFamily = hasPlanSvg || hasFamilyAsset || isColumn || isExplicitFurniture
      if (!isFamily) continue
      if (visibleKinds.isNotEmpty() && !visibleKinds.contains(kind)) continue
      if (activeLevelId != null) {
        val objLevel = objectData.levelId ?: objectData.metadata["level_id"]?.toLongOrNull()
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

      val modelPaths = familyModelPaths(objectData.metadata["family_plan_svg"], familyPathCache, familySymbolCache)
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

      if (isColumn) {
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
}
