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
      );
    }
  }

  /// Draws only the hatch pattern lines inside the clipped boundary.
  void drawPattern({
    required Canvas canvas,
    required Path clipPath,
    required Rect bounds,
    required ObjectPatternStyle style,
  }) {
    if (!style.hasPattern) return;

    final strokeColor = style.resolvePatternColor();
    final strokePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = style.strokeWidth
      ..color = strokeColor.withValues(alpha: strokeColor.a * style.opacity)
      ..strokeCap = StrokeCap.square;

    canvas.save();
    canvas.clipPath(clipPath);

    switch (style.patternType) {
      case ArchitecturalPatternType.none:
        break;

      case ArchitecturalPatternType.brick:
        _drawBrickPattern(canvas, bounds, style, strokePaint);

      case ArchitecturalPatternType.tileGrid:
        _drawTileGridPattern(canvas, bounds, style, strokePaint);

      case ArchitecturalPatternType.woodPlank:
        _drawWoodPlankPattern(canvas, bounds, style, strokePaint);

      case ArchitecturalPatternType.roofRibbed:
        _drawRibbedRoofPattern(canvas, bounds, style, strokePaint);

      case ArchitecturalPatternType.diagonalHatch:
        _drawDiagonalHatchPattern(canvas, bounds, style, strokePaint);

      case ArchitecturalPatternType.crossHatch:
        _drawCrossHatchPattern(canvas, bounds, style, strokePaint);

      case ArchitecturalPatternType.concreteStipple:
        _drawConcreteStipplePattern(canvas, bounds, style, strokePaint);

      case ArchitecturalPatternType.herringbone:
        _drawHerringbonePattern(canvas, bounds, style, strokePaint);
    }

    canvas.restore();
  }

  void _drawBrickPattern(
    Canvas canvas,
    Rect bounds,
    ObjectPatternStyle style,
    Paint strokePaint,
  ) {
    final rowHeight = math.max(6.0, 12.0 * style.scale);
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
  ) {
    final tileSize = math.max(8.0, 20.0 * style.scale);

    // Horizontal grid lines
    for (var y = bounds.top; y <= bounds.bottom; y += tileSize) {
      canvas.drawLine(
        Offset(bounds.left - 1, y),
        Offset(bounds.right + 1, y),
        strokePaint,
      );
    }

    // Vertical grid lines
    for (var x = bounds.left; x <= bounds.right; x += tileSize) {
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
  ) {
    final plankHeight = math.max(8.0, 16.0 * style.scale);
    final plankLength = plankHeight * 5.0;

    var row = 0;
    for (var y = bounds.top; y <= bounds.bottom; y += plankHeight) {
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
  ) {
    // 3D corrugated shifer effect: highlight rib line + shadow rib line
    final ribSpacing = math.max(6.0, 14.0 * style.scale);

    final highlightPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(0.75, style.strokeWidth * 0.8)
      ..color = Colors.white.withValues(alpha: 0.28);

    for (var x = bounds.left; x <= bounds.right; x += ribSpacing) {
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
  ) {
    final spacing = math.max(5.0, 12.0 * style.scale);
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
  ) {
    final spacing = math.max(6.0, 14.0 * style.scale);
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
  ) {
    final gridStep = math.max(8.0, 14.0 * style.scale);
    final dotPaint = Paint()
      ..style = PaintingStyle.fill
      ..color = strokePaint.color;

    // Deterministic hash to avoid random jitter between frames
    int hash2D(int x, int y) {
      var h = x * 374761393 + y * 668265263;
      h = (h ^ (h >> 13)) * 1274126177;
      return h ^ (h >> 16);
    }

    final radius = math.max(0.6, style.strokeWidth * 0.7);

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
  ) {
    final step = math.max(8.0, 16.0 * style.scale);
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
