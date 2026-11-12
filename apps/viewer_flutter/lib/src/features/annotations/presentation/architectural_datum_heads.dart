import 'dart:math' as math;
import 'package:flutter/material.dart';

import '../../../core/domain/units/project_unit_settings.dart';
import '../domain/annotative_scale.dart';

/// Style options for architectural grid heads.
enum GridHeadShape { circle, hexagon }

/// Production-ready architectural datum renderer (Grid Lines & Level Heads).
/// Complies with ISO / AIA construction drawing standards.
abstract final class ArchitecturalDatumRenderer {
  /// Draws an architectural center/dash-dot grid line.
  static void drawGridLine({
    required Canvas canvas,
    required Offset start,
    required Offset end,
    required Color color,
    double lineWeight = 1.0,
  }) {
    final delta = end - start;
    final totalLen = delta.distance;
    if (totalLen <= 1e-4) return;

    final unit = delta / totalLen;
    final paint = Paint()
      ..color = color
      ..strokeWidth = math.max(lineWeight, 1.0)
      ..style = PaintingStyle.stroke;

    // Centerline pattern: 16px dash, 4px gap, 3px dot, 4px gap
    const dashLen = 16.0;
    const gap1 = 4.0;
    const dotLen = 3.0;
    const gap2 = 4.0;
    const patternLen = dashLen + gap1 + dotLen + gap2;

    var cursor = 0.0;
    while (cursor < totalLen) {
      // 1. Dash
      final dEnd = math.min(cursor + dashLen, totalLen);
      canvas.drawLine(start + unit * cursor, start + unit * dEnd, paint);
      cursor += dashLen + gap1;
      if (cursor >= totalLen) break;

      // 2. Dot
      final dotEnd = math.min(cursor + dotLen, totalLen);
      canvas.drawLine(start + unit * cursor, start + unit * dotEnd, paint);
      cursor += dotLen + gap2;
    }
  }

  /// Draws a standard circular or hexagonal architectural Grid Head (Bubble).
  static void drawGridHead({
    required Canvas canvas,
    required Offset center,
    required String label,
    required Color strokeColor,
    required Color textColor,
    Color backgroundColor = Colors.white,
    double radius = 14.0,
    GridHeadShape shape = GridHeadShape.circle,
  }) {
    final fillPaint = Paint()
      ..color = backgroundColor
      ..style = PaintingStyle.fill;
    final strokePaint = Paint()
      ..color = strokeColor
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke;

    if (shape == GridHeadShape.circle) {
      canvas.drawCircle(center, radius, fillPaint);
      canvas.drawCircle(center, radius, strokePaint);
    } else {
      // Hexagon
      final path = Path();
      for (var i = 0; i < 6; i++) {
        final angle = i * (math.pi / 3.0);
        final x = center.dx + radius * math.cos(angle);
        final y = center.dy + radius * math.sin(angle);
        if (i == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      path.close();
      canvas.drawPath(path, fillPaint);
      canvas.drawPath(path, strokePaint);
    }

    final painter = TextPainter(
      text: TextSpan(
        text: label,
        style: TextStyle(
          color: textColor,
          fontSize: radius * 0.95,
          fontWeight: FontWeight.bold,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();

    painter.paint(
      canvas,
      center - Offset(painter.width * 0.5, painter.height * 0.5),
    );
  }

  /// Draws a classic architectural Level Datum Head (Benchmark / Target triangle symbol)
  /// with elevation readout and level name.
  static void drawLevelHead({
    required Canvas canvas,
    required Offset origin,
    required String levelName,
    required double elevationMeters,
    required Color color,
    required Color textColor,
    Color backgroundColor = Colors.white,
    bool pointUp = true,
    ProjectUnitSettings units = const ProjectUnitSettings.defaults(),
    AnnotativeScale annotativeScale = AnnotativeScale.scale1_100,
  }) {
    const symbolSize = 12.0;

    final fillPaint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;
    final strokePaint = Paint()
      ..color = color
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke;

    // Benchmark symbol: triangle pointing to line
    final path = Path();
    if (pointUp) {
      path.moveTo(origin.dx, origin.dy);
      path.lineTo(origin.dx - symbolSize, origin.dy - symbolSize * 1.2);
      path.lineTo(origin.dx + symbolSize, origin.dy - symbolSize * 1.2);
      path.close();
    } else {
      path.moveTo(origin.dx, origin.dy);
      path.lineTo(origin.dx - symbolSize, origin.dy + symbolSize * 1.2);
      path.lineTo(origin.dx + symbolSize, origin.dy + symbolSize * 1.2);
      path.close();
    }

    // Half-shaded quadrant
    canvas.drawPath(path, strokePaint);
    final shadedHalf = Path();
    if (pointUp) {
      shadedHalf.moveTo(origin.dx, origin.dy);
      shadedHalf.lineTo(origin.dx, origin.dy - symbolSize * 1.2);
      shadedHalf.lineTo(origin.dx + symbolSize, origin.dy - symbolSize * 1.2);
      shadedHalf.close();
    } else {
      shadedHalf.moveTo(origin.dx, origin.dy);
      shadedHalf.lineTo(origin.dx, origin.dy + symbolSize * 1.2);
      shadedHalf.lineTo(origin.dx + symbolSize, origin.dy + symbolSize * 1.2);
      shadedHalf.close();
    }
    canvas.drawPath(shadedHalf, fillPaint);

    // Format elevation: ±0.000 m, +3.000 m, -0.450 m
    final sign = elevationMeters.abs() < 1e-4
        ? '±'
        : (elevationMeters > 0 ? '+' : '');
    final elevFormatted = '$sign${units.formatLength(elevationMeters)}';

    final textPainter = TextPainter(
      text: TextSpan(
        children: <TextSpan>[
          TextSpan(
            text: '$levelName\n',
            style: TextStyle(
              color: textColor,
              fontSize: 11,
              fontWeight: FontWeight.bold,
            ),
          ),
          TextSpan(
            text: elevFormatted,
            style: TextStyle(
              color: textColor.withValues(alpha: 0.85),
              fontSize: 10,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
      textDirection: TextDirection.ltr,
    )..layout();

    final textX = origin.dx + symbolSize + 6;
    final textY = origin.dy - textPainter.height * 0.5;

    // Small datum horizontal shelf line
    canvas.drawLine(
      origin,
      Offset(textX + textPainter.width + 4, origin.dy),
      strokePaint,
    );

    textPainter.paint(canvas, Offset(textX, textY));
  }
}
