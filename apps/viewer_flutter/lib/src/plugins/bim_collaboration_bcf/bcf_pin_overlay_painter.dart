import 'package:flutter/material.dart';
import 'bcf_models.dart';
import 'bcf_collaboration_controller.dart';

/// Decoupled custom painter for rendering BCF 3D spatial pins and badges
/// on top of any 2D or 3D viewport canvas.
class BcfPinOverlayPainter extends CustomPainter {
  BcfPinOverlayPainter({
    required this.controller,
    required this.projectToScreen,
  }) : super(repaint: controller);

  final BcfCollaborationController controller;

  /// Transformation function projecting a 3D coordinate (x, y, z)
  /// into 2D canvas pixel coordinates (Offset).
  /// If the point is behind the camera or out of bounds, returns null.
  final Offset? Function(BcfVec3 worldPos) projectToScreen;

  @override
  void paint(Canvas canvas, Size size) {
    if (controller.topics.isEmpty) return;

    final selectedGuid = controller.selectedTopicGuid;

    for (final topic in controller.topics) {
      final isSelected = topic.guid == selectedGuid;
      final vp = topic.primaryViewpoint;
      if (vp == null || vp.pins.isEmpty) continue;

      for (final pin in vp.pins) {
        final screenPos = projectToScreen(pin.position);
        if (screenPos == null) continue;

        _drawPinMarker(
          canvas: canvas,
          pos: screenPos,
          index: topic.index,
          status: topic.topicStatus,
          priority: topic.priority,
          isSelected: isSelected,
          label: pin.label ?? topic.title,
        );
      }
    }
  }

  void _drawPinMarker({
    required Canvas canvas,
    required Offset pos,
    required int index,
    required BcfTopicStatus status,
    required BcfTopicPriority priority,
    required bool isSelected,
    required String label,
  }) {
    Color baseColor;
    switch (status) {
      case BcfTopicStatus.open:
      case BcfTopicStatus.reopened:
        baseColor = priority == BcfTopicPriority.critical
            ? const Color(0xFFD32F2F) // Dark Red
            : const Color(0xFFF57C00); // Orange
        break;
      case BcfTopicStatus.inProgress:
        baseColor = const Color(0xFF1976D2); // Blue
        break;
      case BcfTopicStatus.resolved:
        baseColor = const Color(0xFF388E3C); // Green
        break;
      case BcfTopicStatus.closed:
        baseColor = const Color(0xFF757575); // Grey
        break;
    }

    final radius = isSelected ? 16.0 : 13.0;

    // Outer glow for selected pin
    if (isSelected) {
      final glowPaint = Paint()
        ..color = baseColor.withOpacity(0.4)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 6.0;
      canvas.drawCircle(pos, radius + 4, glowPaint);
    }

    // Shadow
    final shadowPaint = Paint()
      ..color = Colors.black.withOpacity(0.35)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4.0);
    canvas.drawCircle(pos.translate(0, 2), radius, shadowPaint);

    // Main Circle
    final bgPaint = Paint()
      ..color = baseColor
      ..style = PaintingStyle.fill;
    canvas.drawCircle(pos, radius, bgPaint);

    // White outline
    final strokePaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;
    canvas.drawCircle(pos, radius, strokePaint);

    // Number text inside pin
    final textSpan = TextSpan(
      text: '$index',
      style: TextStyle(
        color: Colors.white,
        fontSize: isSelected ? 12.0 : 10.5,
        fontWeight: FontWeight.bold,
        height: 1.0,
      ),
    );
    final textPainter = TextPainter(
      text: textSpan,
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
    )..layout();

    final textOffset = Offset(
      pos.dx - (textPainter.width / 2),
      pos.dy - (textPainter.height / 2),
    );
    textPainter.paint(canvas, textOffset);

    // If selected, draw tooltip title above pin
    if (isSelected) {
      final titleSpan = TextSpan(
        text: ' #$index: $label ',
        style: const TextStyle(
          color: Colors.white,
          fontSize: 10.5,
          fontWeight: FontWeight.w600,
        ),
      );
      final titlePainter = TextPainter(
        text: titleSpan,
        textDirection: TextDirection.ltr,
      )..layout();

      final bubbleRect = RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(pos.dx, pos.dy - radius - 14),
          width: titlePainter.width + 12,
          height: titlePainter.height + 6,
        ),
        const Radius.circular(6.0),
      );

      final bubblePaint = Paint()..color = const Color(0xDD212121);
      canvas.drawRRect(bubbleRect, bubblePaint);
      titlePainter.paint(
        canvas,
        Offset(
          bubbleRect.left + 6,
          bubbleRect.top + 3,
        ),
      );
    }
  }

  @override
  bool shouldRepaint(covariant BcfPinOverlayPainter oldDelegate) => true;
}
