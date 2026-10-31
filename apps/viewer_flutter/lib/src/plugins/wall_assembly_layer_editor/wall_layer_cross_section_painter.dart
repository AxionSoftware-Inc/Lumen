import 'package:flutter/material.dart';
import '../../core/domain/assemblies/wall_type_catalog.dart';
import 'wall_layer_models.dart';
import 'wall_layer_controller.dart';

/// Interactive cross-section diagram painter for compound wall layers.
///
/// Draws architectural layer strips with real proportional thicknesses,
/// material colors, core boundary markers, and dimensional callouts.
class WallLayerCrossSectionPainter extends CustomPainter {
  WallLayerCrossSectionPainter({
    required this.controller,
    this.selectedLayerIndex,
  }) : super(repaint: controller);

  final WallLayerController controller;
  final int? selectedLayerIndex;

  @override
  void paint(Canvas canvas, Size size) {
    final layers = controller.layers;
    if (layers.isEmpty) return;

    final totalThickness = controller.totalThicknessMeters;
    if (totalThickness <= 0) return;

    // Available drawing area
    const horizontalPadding = 32.0;
    const topPadding = 28.0;
    const bottomPadding = 40.0;

    final drawWidth = size.width - (horizontalPadding * 2);
    final drawHeight = size.height - topPadding - bottomPadding;

    if (drawWidth <= 10 || drawHeight <= 10) return;

    double currentX = horizontalPadding;

    // Exterior label
    _drawLabel(
      canvas: canvas,
      text: '◀ Tashqi yuz (Exterior)',
      pos: const Offset(horizontalPadding, 10),
      align: TextAlign.left,
      color: Colors.blueGrey.shade800,
    );

    // Interior label
    _drawLabel(
      canvas: canvas,
      text: 'Ichki yuz (Interior) ▶',
      pos: Offset(size.width - horizontalPadding, 10),
      align: TextAlign.right,
      color: Colors.blueGrey.shade800,
    );

    // Draw layers
    for (int i = 0; i < layers.length; i++) {
      final layer = layers[i];
      final layerFraction = layer.thicknessMeters / totalThickness;
      final layerWidth = drawWidth * layerFraction;

      final layerRect = Rect.fromLTWH(
        currentX,
        topPadding,
        layerWidth,
        drawHeight,
      );

      // Layer fill
      final fillPaint = Paint()
        ..color = layer.color
        ..style = PaintingStyle.fill;
      canvas.drawRect(layerRect, fillPaint);

      // Layer outline
      final isSelected = (i == selectedLayerIndex);
      final borderPaint = Paint()
        ..color = isSelected ? Colors.blue.shade700 : Colors.black45
        ..style = PaintingStyle.stroke
        ..strokeWidth = isSelected ? 2.5 : 1.0;
      canvas.drawRect(layerRect, borderPaint);

      // Core boundary indication
      if (layer.function == AssemblyLayerFunction.core) {
        final coreLinePaint = Paint()
          ..color = Colors.blue.shade900
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0;
        canvas.drawLine(
          Offset(layerRect.left, topPadding - 4),
          Offset(layerRect.left, topPadding + drawHeight + 4),
          coreLinePaint,
        );
        canvas.drawLine(
          Offset(layerRect.right, topPadding - 4),
          Offset(layerRect.right, topPadding + drawHeight + 4),
          coreLinePaint,
        );
      }

      // Layer label inside strip (if space permits)
      if (layerWidth >= 28) {
        _drawRotatedLayerText(
          canvas: canvas,
          text: '${layer.thicknessMm.toStringAsFixed(0)} mm',
          center: layerRect.center,
          color: _contrastingTextColor(layer.color),
        );
      }

      currentX += layerWidth;
    }

    // Overall dimension line at bottom
    _drawDimensionLine(
      canvas: canvas,
      startX: horizontalPadding,
      endX: size.width - horizontalPadding,
      y: topPadding + drawHeight + 18,
      label: 'Jami qalinlik: ${controller.totalThicknessMm.toStringAsFixed(0)} mm',
    );
  }

  void _drawLabel({
    required Canvas canvas,
    required String text,
    required Offset pos,
    required TextAlign align,
    required Color color,
  }) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontSize: 10.5,
          fontWeight: FontWeight.bold,
        ),
      ),
      textDirection: TextDirection.ltr,
      textAlign: align,
    )..layout();

    final dx = align == TextAlign.right ? pos.dx - tp.width : pos.dx;
    tp.paint(canvas, Offset(dx, pos.dy));
  }

  void _drawRotatedLayerText({
    required Canvas canvas,
    required String text,
    required Offset center,
    required Color color,
  }) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontSize: 10.0,
          fontWeight: FontWeight.bold,
        ),
      ),
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.center,
    )..layout();

    tp.paint(canvas, Offset(center.dx - (tp.width / 2), center.dy - (tp.height / 2)));
  }

  void _drawDimensionLine({
    required Canvas canvas,
    required double startX,
    required double endX,
    required double y,
    required String label,
  }) {
    final linePaint = Paint()
      ..color = Colors.blueGrey.shade700
      ..strokeWidth = 1.2;

    // Horizontal line
    canvas.drawLine(Offset(startX, y), Offset(endX, y), linePaint);

    // End ticks
    canvas.drawLine(Offset(startX, y - 5), Offset(startX, y + 5), linePaint);
    canvas.drawLine(Offset(endX, y - 5), Offset(endX, y + 5), linePaint);

    // Dimension label
    final tp = TextPainter(
      text: TextSpan(
        text: label,
        style: TextStyle(
          color: Colors.blueGrey.shade900,
          fontSize: 11,
          fontWeight: FontWeight.bold,
        ),
      ),
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.center,
    )..layout();

    final center = (startX + endX) / 2;
    tp.paint(canvas, Offset(center - (tp.width / 2), y + 4));
  }

  Color _contrastingTextColor(Color background) {
    final luminance = background.computeLuminance();
    return luminance > 0.5 ? Colors.black87 : Colors.white;
  }

  @override
  bool shouldRepaint(covariant WallLayerCrossSectionPainter oldDelegate) => true;
}
