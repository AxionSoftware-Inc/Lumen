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
    Offset? anchor,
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
        anchor: anchor,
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
    Offset? anchor,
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
    final Offset effectiveAnchor = anchor ?? bounds.topLeft;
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
        _drawBrickPattern(canvas, drawBounds, style, strokePaint, effectiveScale, effectiveAnchor);

      case ArchitecturalPatternType.tileGrid:
        _drawTileGridPattern(canvas, drawBounds, style, strokePaint, effectiveScale, effectiveAnchor);

      case ArchitecturalPatternType.woodPlank:
        _drawWoodPlankPattern(canvas, drawBounds, style, strokePaint, effectiveScale, effectiveAnchor);

      case ArchitecturalPatternType.roofRibbed:
        _drawRibbedRoofPattern(canvas, drawBounds, style, strokePaint, effectiveScale, effectiveAnchor);

      case ArchitecturalPatternType.diagonalHatch:
        _drawDiagonalHatchPattern(canvas, drawBounds, style, strokePaint, effectiveScale, effectiveAnchor);

      case ArchitecturalPatternType.crossHatch:
        _drawCrossHatchPattern(canvas, drawBounds, style, strokePaint, effectiveScale, effectiveAnchor);

      case ArchitecturalPatternType.concreteStipple:
        _drawConcreteStipplePattern(canvas, drawBounds, style, strokePaint, effectiveScale, effectiveAnchor);

      case ArchitecturalPatternType.herringbone:
        _drawHerringbonePattern(canvas, drawBounds, style, strokePaint, effectiveScale, effectiveAnchor);
    }

    canvas.restore();
  }

  void _drawBrickPattern(
    Canvas canvas,
    Rect bounds,
    ObjectPatternStyle style,
    Paint strokePaint,
    double effectiveScale,
    Offset anchor,
  ) {
    final rowHeight = math.max(4.0, 12.0 * effectiveScale);
    if (rowHeight < 4.5) return;
    final brickWidth = rowHeight * 2.5;

    final startRow = math.max(
      ((bounds.top - anchor.dy) / rowHeight).floor() - 1,
      -100,
    );
    final endRow = math.min(
      ((bounds.bottom - anchor.dy) / rowHeight).ceil() + 1,
      startRow + 120,
    );
    final startCol = math.max(
      ((bounds.left - anchor.dx) / brickWidth).floor() - 1,
      -100,
    );
    final endCol = math.min(
      ((bounds.right - anchor.dx) / brickWidth).ceil() + 1,
      startCol + 120,
    );

    final path = Path();
    for (var r = startRow; r <= endRow; r++) {
      final y = anchor.dy + r * rowHeight;
      path.moveTo(bounds.left - 2, y);
      path.lineTo(bounds.right + 2, y);

      final rowOffset = (r % 2 == 0) ? 0.0 : brickWidth * 0.5;
      for (var c = startCol; c <= endCol; c++) {
        final x = anchor.dx + c * brickWidth + rowOffset;
        path.moveTo(x, y);
        path.lineTo(x, y + rowHeight);
      }
    }
    canvas.drawPath(path, strokePaint);
  }

  void _drawTileGridPattern(
    Canvas canvas,
    Rect bounds,
    ObjectPatternStyle style,
    Paint strokePaint,
    double effectiveScale,
    Offset anchor,
  ) {
    final tileSize = math.max(6.0, 20.0 * effectiveScale);
    if (tileSize < 5.0) return;
    final startRow = math.max(
      ((bounds.top - anchor.dy) / tileSize).floor() - 1,
      -100,
    );
    final endRow = math.min(
      ((bounds.bottom - anchor.dy) / tileSize).ceil() + 1,
      startRow + 120,
    );
    final startCol = math.max(
      ((bounds.left - anchor.dx) / tileSize).floor() - 1,
      -100,
    );
    final endCol = math.min(
      ((bounds.right - anchor.dx) / tileSize).ceil() + 1,
      startCol + 120,
    );

    final path = Path();
    for (var r = startRow; r <= endRow; r++) {
      final y = anchor.dy + r * tileSize;
      path.moveTo(bounds.left - 1, y);
      path.lineTo(bounds.right + 1, y);
    }

    for (var c = startCol; c <= endCol; c++) {
      final x = anchor.dx + c * tileSize;
      path.moveTo(x, bounds.top - 1);
      path.lineTo(x, bounds.bottom + 1);
    }
    canvas.drawPath(path, strokePaint);
  }

  void _drawWoodPlankPattern(
    Canvas canvas,
    Rect bounds,
    ObjectPatternStyle style,
    Paint strokePaint,
    double effectiveScale,
    Offset anchor,
  ) {
    final plankHeight = math.max(6.0, 16.0 * effectiveScale);
    if (plankHeight < 5.0) return;
    final plankLength = plankHeight * 5.0;

    final startRow = math.max(
      ((bounds.top - anchor.dy) / plankHeight).floor() - 1,
      -100,
    );
    final endRow = math.min(
      ((bounds.bottom - anchor.dy) / plankHeight).ceil() + 1,
      startRow + 120,
    );
    final startCol = math.max(
      ((bounds.left - anchor.dx) / plankLength).floor() - 1,
      -100,
    );
    final endCol = math.min(
      ((bounds.right - anchor.dx) / plankLength).ceil() + 1,
      startCol + 120,
    );

    final path = Path();
    for (var r = startRow; r <= endRow; r++) {
      final y = anchor.dy + r * plankHeight;
      path.moveTo(bounds.left - 2, y);
      path.lineTo(bounds.right + 2, y);

      final stagger = (r.abs() % 3) * (plankLength / 3.0);
      for (var c = startCol; c <= endCol; c++) {
        final x = anchor.dx + c * plankLength + stagger;
        path.moveTo(x, y);
        path.lineTo(x, y + plankHeight);
      }
    }
    canvas.drawPath(path, strokePaint);
  }

  void _drawRibbedRoofPattern(
    Canvas canvas,
    Rect bounds,
    ObjectPatternStyle style,
    Paint strokePaint,
    double effectiveScale,
    Offset anchor,
  ) {
    // 3D corrugated shifer effect: highlight rib line + shadow rib line
    final ribSpacing = math.max(5.0, 14.0 * effectiveScale);
    if (ribSpacing < 4.5) return;

    final highlightPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(0.75, strokePaint.strokeWidth * 0.8)
      ..color = Colors.white.withValues(alpha: 0.28);

    final startCol = math.max(
      ((bounds.left - anchor.dx) / ribSpacing).floor() - 1,
      -100,
    );
    final endCol = math.min(
      ((bounds.right - anchor.dx) / ribSpacing).ceil() + 1,
      startCol + 150,
    );

    final mainPath = Path();
    final highlightPath = Path();
    for (var c = startCol; c <= endCol; c++) {
      final x = anchor.dx + c * ribSpacing;
      mainPath.moveTo(x, bounds.top - 2);
      mainPath.lineTo(x, bounds.bottom + 2);

      final hx = x + (ribSpacing * 0.35);
      highlightPath.moveTo(hx, bounds.top - 2);
      highlightPath.lineTo(hx, bounds.bottom + 2);
    }
    canvas.drawPath(mainPath, strokePaint);
    canvas.drawPath(highlightPath, highlightPaint);
  }

  void _drawDiagonalHatchPattern(
    Canvas canvas,
    Rect bounds,
    ObjectPatternStyle style,
    Paint strokePaint,
    double effectiveScale,
    Offset anchor,
  ) {
    final spacing = math.max(4.0, 12.0 * effectiveScale);
    if (spacing < 4.0) return;
    final diagonalExtent = bounds.width + bounds.height;
    final baseOffset = anchor.dx - anchor.dy;
    final startI = math.max(
      ((bounds.left - bounds.height - baseOffset) / spacing).floor() - 1,
      -120,
    );
    final endI = math.min(
      ((bounds.width + bounds.height + bounds.left - baseOffset) / spacing).ceil() + 1,
      startI + 150,
    );

    final path = Path();
    for (var i = startI; i <= endI; i++) {
      final d = baseOffset + i * spacing;
      path.moveTo(d, bounds.top);
      path.lineTo(d + diagonalExtent, bounds.top + diagonalExtent);
    }
    canvas.drawPath(path, strokePaint);
  }

  void _drawCrossHatchPattern(
    Canvas canvas,
    Rect bounds,
    ObjectPatternStyle style,
    Paint strokePaint,
    double effectiveScale,
    Offset anchor,
  ) {
    final spacing = math.max(5.0, 14.0 * effectiveScale);
    if (spacing < 4.5) return;
    final diagonalExtent = bounds.width + bounds.height;
    final baseOffset1 = anchor.dx - anchor.dy;
    final baseOffset2 = anchor.dx + anchor.dy;

    final startI1 = math.max(
      ((bounds.left - bounds.height - baseOffset1) / spacing).floor() - 1,
      -120,
    );
    final endI1 = math.min(
      ((bounds.width + bounds.height + bounds.left - baseOffset1) / spacing).ceil() + 1,
      startI1 + 150,
    );
    final path = Path();
    for (var i = startI1; i <= endI1; i++) {
      final d = baseOffset1 + i * spacing;
      path.moveTo(d, bounds.top);
      path.lineTo(d + diagonalExtent, bounds.top + diagonalExtent);
    }

    final startI2 = math.max(
      ((bounds.left - bounds.height - baseOffset2) / spacing).floor() - 1,
      -120,
    );
    final endI2 = math.min(
      ((bounds.width + bounds.height + bounds.left - baseOffset2) / spacing).ceil() + 1,
      startI2 + 150,
    );
    for (var i = startI2; i <= endI2; i++) {
      final d = baseOffset2 + i * spacing;
      path.moveTo(d, bounds.top);
      path.lineTo(d - diagonalExtent, bounds.top + diagonalExtent);
    }
    canvas.drawPath(path, strokePaint);
  }

  void _drawConcreteStipplePattern(
    Canvas canvas,
    Rect bounds,
    ObjectPatternStyle style,
    Paint strokePaint,
    double effectiveScale,
    Offset anchor,
  ) {
    final gridStep = math.max(6.0, 14.0 * effectiveScale);
    if (gridStep < 5.0) return;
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
    final startRow = math.max(((bounds.top - anchor.dy) / gridStep).floor(), -80);
    final endRow = math.min(((bounds.bottom - anchor.dy) / gridStep).ceil(), startRow + 80);
    final startCol = math.max(((bounds.left - anchor.dx) / gridStep).floor(), -80);
    final endCol = math.min(((bounds.right - anchor.dx) / gridStep).ceil(), startCol + 80);

    final path = Path();
    for (var r = startRow; r <= endRow; r++) {
      final y = anchor.dy + r * gridStep;
      for (var c = startCol; c <= endCol; c++) {
        final x = anchor.dx + c * gridStep;
        final h = hash2D(c, r);
        final jx = ((h & 0xFF) / 255.0 - 0.5) * (gridStep * 0.7);
        final jy = (((h >> 8) & 0xFF) / 255.0 - 0.5) * (gridStep * 0.7);
        path.addOval(Rect.fromCircle(center: Offset(x + jx, y + jy), radius: radius));
      }
    }
    canvas.drawPath(path, dotPaint);
  }

  void _drawHerringbonePattern(
    Canvas canvas,
    Rect bounds,
    ObjectPatternStyle style,
    Paint strokePaint,
    double effectiveScale,
    Offset anchor,
  ) {
    final step = math.max(6.0, 16.0 * effectiveScale);
    if (step < 5.0) return;
    final startCol = math.max(((bounds.left - anchor.dx) / step).floor() - 1, -80);
    final endCol = math.min(((bounds.right - anchor.dx) / step).ceil() + 1, startCol + 100);
    final startRow = math.max(((bounds.top - anchor.dy) / step).floor() - 1, -80);
    final endRow = math.min(((bounds.bottom - anchor.dy) / step).ceil() + 1, startRow + 100);

    final path = Path();
    for (var c = startCol; c <= endCol; c++) {
      final x = anchor.dx + c * step;
      final direction = (c.abs() % 2 == 0) ? 1.0 : -1.0;
      for (var r = startRow; r <= endRow; r++) {
        final y = anchor.dy + r * step;
        path.moveTo(x, y);
        path.lineTo(x + step, y + (step * direction));
      }
    }
    canvas.drawPath(path, strokePaint);
  }
}
