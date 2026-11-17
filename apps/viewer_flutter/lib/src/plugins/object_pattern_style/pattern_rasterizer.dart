import 'dart:math' as math;
import 'package:flutter/material.dart';

import 'object_pattern_style.dart';
import 'pattern_type.dart';

/// High-performance 2D canvas rasterizer for architectural patterns and hatches.
///
/// Executes pure canvas vector operations inside clipped element footprints
/// (walls, floors, ceilings, roofs) at 60 FPS without allocating raster textures.
class ArchitecturalPatternRasterizer {
  const ArchitecturalPatternRasterizer();

  /// Renders both surface fill and hatch pattern for any 2D polygon or projected face.
  void drawStyledSurface({
    required Canvas canvas,
    required Path path,
    required ObjectPatternStyle style,
    Color? defaultFillColor,
    Rect? explicitBounds,
    double zoomFactor = 1.0,
  }) {
    final bounds = explicitBounds ?? path.getBounds();
    if (bounds.width <= 0.5 || bounds.height <= 0.5) return;

    // 1. Draw base surface fill
    final fill = style.fillColor ?? defaultFillColor;
    if (fill != null && fill.a > 0.0) {
      final fillPaint = Paint()
        ..style = PaintingStyle.fill
        ..color = fill.withValues(alpha: fill.a * style.opacity);
      canvas.drawPath(path, fillPaint);
    }

    // 2. Draw hatch pattern if configured
    if (style.hasPattern) {
      drawPattern(
        canvas: canvas,
        clipPath: path,
        bounds: bounds,
        style: style,
        zoomFactor: zoomFactor,
      );
    }
  }

  /// Draws only the hatch pattern lines inside the clipped boundary.
  void drawPattern({
    required Canvas canvas,
    required Path clipPath,
    required Rect bounds,
    required ObjectPatternStyle style,
    double zoomFactor = 1.0,
  }) {
    if (!style.hasPattern) return;

    final strokeColor = style.resolvePatternColor();
    final strokePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(0.6, style.strokeWidth * (zoomFactor > 1.5 ? 1.15 : 1.0))
      ..color = strokeColor.withValues(alpha: strokeColor.a * style.opacity)
      ..strokeCap = StrokeCap.square;

    canvas.save();
    canvas.clipPath(clipPath);

    // Architectural Rotation support: Rotate canvas around element center
    final Rect drawBounds;
    if (style.angleDegrees != 0.0) {
      final center = bounds.center;
      canvas.translate(center.dx, center.dy);
      canvas.rotate(style.angleDegrees * math.pi / 180.0);
      canvas.translate(-center.dx, -center.dy);
      // Expanding bounds to circumscribed circle ensures full coverage when rotated
      final maxDim = math.sqrt(bounds.width * bounds.width + bounds.height * bounds.height);
      drawBounds = Rect.fromCenter(center: center, width: maxDim * 1.5, height: maxDim * 1.5);
    } else {
      drawBounds = bounds;
    }

    // Architectural Zoom-aware scale calculation
    final effectiveScale = (style.scale * zoomFactor).clamp(0.2, 10.0);
    // LOD threshold: if lines would be closer than 2.5px, skip line drawing to avoid moiré & lag
    if (effectiveScale < 0.22) {
      canvas.restore();
      return;
    }

    switch (style.patternType) {
      case ArchitecturalPatternType.none:
        break;

      case ArchitecturalPatternType.brick:
        _drawBrickPattern(canvas, drawBounds, style, strokePaint, effectiveScale);

      case ArchitecturalPatternType.tileGrid:
        _drawTileGridPattern(canvas, drawBounds, style, strokePaint, effectiveScale);

      case ArchitecturalPatternType.woodPlank:
        _drawWoodPlankPattern(canvas, drawBounds, style, strokePaint, effectiveScale);

      case ArchitecturalPatternType.roofRibbed:
        _drawRibbedRoofPattern(canvas, drawBounds, style, strokePaint, effectiveScale);

      case ArchitecturalPatternType.diagonalHatch:
        _drawDiagonalHatchPattern(canvas, drawBounds, style, strokePaint, effectiveScale);

      case ArchitecturalPatternType.crossHatch:
        _drawCrossHatchPattern(canvas, drawBounds, style, strokePaint, effectiveScale);

      case ArchitecturalPatternType.concreteStipple:
        _drawConcreteStipplePattern(canvas, drawBounds, style, strokePaint, effectiveScale);

      case ArchitecturalPatternType.herringbone:
        _drawHerringbonePattern(canvas, drawBounds, style, strokePaint, effectiveScale);
    }

    canvas.restore();
  }

  void _drawBrickPattern(
    Canvas canvas,
    Rect bounds,
    ObjectPatternStyle style,
    Paint strokePaint,
    double effectiveScale,
  ) {
    final rowHeight = math.max(4.0, 12.0 * effectiveScale);
    final brickWidth = rowHeight * 2.5;

    var rowIndex = 0;
    for (var y = bounds.top; y <= bounds.bottom + rowHeight; y += rowHeight) {
      // Horizontal mortar line
      canvas.drawLine(
        Offset(bounds.left - 2, y),
        Offset(bounds.right + 2, y),
        strokePaint,
      );

      // Alternating vertical joints
      final rowOffset = (rowIndex % 2 == 0) ? 0.0 : brickWidth * 0.5;
      for (var x = bounds.left + rowOffset;
          x <= bounds.right + brickWidth;
          x += brickWidth) {
        canvas.drawLine(
          Offset(x, y),
          Offset(x, y + rowHeight),
          strokePaint,
        );
      }
      rowIndex++;
    }
  }

  void _drawTileGridPattern(
    Canvas canvas,
    Rect bounds,
    ObjectPatternStyle style,
    Paint strokePaint,
    double effectiveScale,
  ) {
    final tileSize = math.max(6.0, 20.0 * effectiveScale);

    // Horizontal grid lines
    for (var y = bounds.top; y <= bounds.bottom + tileSize; y += tileSize) {
      canvas.drawLine(
        Offset(bounds.left - 1, y),
        Offset(bounds.right + 1, y),
        strokePaint,
      );
    }

    // Vertical grid lines
    for (var x = bounds.left; x <= bounds.right + tileSize; x += tileSize) {
      canvas.drawLine(
        Offset(x, bounds.top - 1),
        Offset(x, bounds.bottom + 1),
        strokePaint,
      );
    }
  }

  void _drawWoodPlankPattern(
    Canvas canvas,
    Rect bounds,
    ObjectPatternStyle style,
    Paint strokePaint,
    double effectiveScale,
  ) {
    final plankHeight = math.max(6.0, 16.0 * effectiveScale);
    final plankLength = plankHeight * 5.0;

    var row = 0;
    for (var y = bounds.top; y <= bounds.bottom + plankHeight; y += plankHeight) {
      // Plank edge line
      canvas.drawLine(
        Offset(bounds.left - 2, y),
        Offset(bounds.right + 2, y),
        strokePaint,
      );

      // Staggered butt joints
      final stagger = (row % 3) * (plankLength / 3.0);
      for (var x = bounds.left + stagger;
          x <= bounds.right + plankLength;
          x += plankLength) {
        canvas.drawLine(
          Offset(x, y),
          Offset(x, y + plankHeight),
          strokePaint,
        );
      }
      row++;
    }
  }

  void _drawRibbedRoofPattern(
    Canvas canvas,
    Rect bounds,
    ObjectPatternStyle style,
    Paint strokePaint,
    double effectiveScale,
  ) {
    // 3D corrugated shifer effect: highlight rib line + shadow rib line
    final ribSpacing = math.max(5.0, 14.0 * effectiveScale);

    final highlightPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(0.75, strokePaint.strokeWidth * 0.8)
      ..color = Colors.white.withValues(alpha: 0.28);

    for (var x = bounds.left; x <= bounds.right + ribSpacing; x += ribSpacing) {
      // Shadow groove
      canvas.drawLine(
        Offset(x, bounds.top - 2),
        Offset(x, bounds.bottom + 2),
        strokePaint,
      );
      // Adjacent highlight ridge
      canvas.drawLine(
        Offset(x + (ribSpacing * 0.35), bounds.top - 2),
        Offset(x + (ribSpacing * 0.35), bounds.bottom + 2),
        highlightPaint,
      );
    }
  }

  void _drawDiagonalHatchPattern(
    Canvas canvas,
    Rect bounds,
    ObjectPatternStyle style,
    Paint strokePaint,
    double effectiveScale,
  ) {
    final spacing = math.max(4.0, 12.0 * effectiveScale);
    final diagonalExtent = bounds.width + bounds.height;

    for (var d = -bounds.height; d <= bounds.width + bounds.height; d += spacing) {
      canvas.drawLine(
        Offset(bounds.left + d, bounds.top),
        Offset(bounds.left + d + diagonalExtent, bounds.top + diagonalExtent),
        strokePaint,
      );
    }
  }

  void _drawCrossHatchPattern(
    Canvas canvas,
    Rect bounds,
    ObjectPatternStyle style,
    Paint strokePaint,
    double effectiveScale,
  ) {
    final spacing = math.max(5.0, 14.0 * effectiveScale);
    final diagonalExtent = bounds.width + bounds.height;

    // +45 degree lines
    for (var d = -bounds.height; d <= bounds.width + bounds.height; d += spacing) {
      canvas.drawLine(
        Offset(bounds.left + d, bounds.top),
        Offset(bounds.left + d + diagonalExtent, bounds.top + diagonalExtent),
        strokePaint,
      );
    }

    // -45 degree lines
    for (var d = -bounds.height; d <= bounds.width + bounds.height; d += spacing) {
      canvas.drawLine(
        Offset(bounds.left + d + diagonalExtent, bounds.top),
        Offset(bounds.left + d, bounds.top + diagonalExtent),
        strokePaint,
      );
    }
  }

  void _drawConcreteStipplePattern(
    Canvas canvas,
    Rect bounds,
    ObjectPatternStyle style,
    Paint strokePaint,
    double effectiveScale,
  ) {
    final gridStep = math.max(6.0, 14.0 * effectiveScale);
    final dotPaint = Paint()
      ..style = PaintingStyle.fill
      ..color = strokePaint.color;

    // Deterministic hash to avoid random jitter between frames
    int hash2D(int x, int y) {
      var h = x * 374761393 + y * 668265263;
      h = (h ^ (h >> 13)) * 1274126177;
      return h ^ (h >> 16);
    }

    final radius = math.max(0.6, strokePaint.strokeWidth * 0.7);

    for (var y = bounds.top; y <= bounds.bottom; y += gridStep) {
      for (var x = bounds.left; x <= bounds.right; x += gridStep) {
        final h = hash2D(x.toInt(), y.toInt());
        final jx = ((h & 0xFF) / 255.0 - 0.5) * (gridStep * 0.7);
        final jy = (((h >> 8) & 0xFF) / 255.0 - 0.5) * (gridStep * 0.7);
        canvas.drawCircle(Offset(x + jx, y + jy), radius, dotPaint);
      }
    }
  }

  void _drawHerringbonePattern(
    Canvas canvas,
    Rect bounds,
    ObjectPatternStyle style,
    Paint strokePaint,
    double effectiveScale,
  ) {
    final step = math.max(6.0, 16.0 * effectiveScale);
    var col = 0;

    for (var x = bounds.left; x <= bounds.right + step; x += step) {
      final direction = (col % 2 == 0) ? 1.0 : -1.0;
      for (var y = bounds.top - step; y <= bounds.bottom + step; y += step) {
        canvas.drawLine(
          Offset(x, y),
          Offset(x + step, y + (step * direction)),
          strokePaint,
        );
      }
      col++;
    }
  }
}
