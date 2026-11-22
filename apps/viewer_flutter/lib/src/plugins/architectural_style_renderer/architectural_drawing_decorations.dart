import 'package:flutter/material.dart';

class ArchitecturalDrawingDecorations {
  const ArchitecturalDrawingDecorations();

  void drawBlueprintGrid(Canvas canvas, Size size) {
    final scale = (size.height / 1080.0).clamp(1.0, 8.0);
    final gridPaint = Paint()
      ..color = const Color(0x187DD3FC)
      ..strokeWidth = 1.0 * scale;

    final step = 48.0 * scale;
    for (var x = 0.0; x <= size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), gridPaint);
    }
    for (var y = 0.0; y <= size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    // Outer border
    final borderPaint = Paint()
      ..color = const Color(0x447DD3FC)
      ..strokeWidth = 1.5 * scale
      ..style = PaintingStyle.stroke;
    canvas.drawRect(
      Rect.fromLTWH(18 * scale, 18 * scale, size.width - 36 * scale, size.height - 36 * scale),
      borderPaint,
    );
  }

  void drawSubtlePaperBorder(Canvas canvas, Size size) {
    final scale = (size.height / 1080.0).clamp(1.0, 8.0);
    final borderPaint = Paint()
      ..color = const Color(0x18000000)
      ..strokeWidth = 1.0 * scale
      ..style = PaintingStyle.stroke;
    canvas.drawRect(
      Rect.fromLTWH(16 * scale, 16 * scale, size.width - 32 * scale, size.height - 32 * scale),
      borderPaint,
    );
  }

  void drawArchitecturalTitleBlock({
    required Canvas canvas,
    required Size size,
    required String projectName,
    required String cameraLabel,
    required String styleModeLabel,
    required bool isDark,
  }) {
    final scale = (size.height / 1080.0).clamp(1.0, 8.0);
    final cardWidth = 320.0 * scale;
    final cardHeight = 72.0 * scale;
    final right = size.width - (24.0 * scale);
    final bottom = size.height - (24.0 * scale);
    final rect = Rect.fromLTRB(right - cardWidth, bottom - cardHeight, right, bottom);

    // Card background
    final bgPaint = Paint()
      ..color = isDark
          ? const Color(0xDD0B192C)
          : const Color(0xEEFFFFFF)
      ..style = PaintingStyle.fill;
    final borderPaint = Paint()
      ..color = isDark
          ? const Color(0x4438BDF8)
          : const Color(0x330F172A)
      ..strokeWidth = 1.2 * scale
      ..style = PaintingStyle.stroke;

    final rrect = RRect.fromRectAndRadius(rect, Radius.circular(6 * scale));
    canvas.drawRRect(rrect, bgPaint);
    canvas.drawRRect(rrect, borderPaint);

    final titleStyle = TextStyle(
      color: isDark ? const Color(0xFF38BDF8) : const Color(0xFF0F172A),
      fontSize: 12.0 * scale,
      fontWeight: FontWeight.bold,
      letterSpacing: 0.6 * scale,
    );

    final subtitleStyle = TextStyle(
      color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569),
      fontSize: 10.0 * scale,
      fontWeight: FontWeight.w500,
    );

    final tp1 = TextPainter(
      text: TextSpan(
        text: 'TECTON • ARXITEKTURA RENDERI',
        style: titleStyle,
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: cardWidth - (20 * scale));

    final tp2 = TextPainter(
      text: TextSpan(
        text: '$projectName • $cameraLabel\nUslub: $styleModeLabel',
        style: subtitleStyle,
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: cardWidth - (20 * scale));

    tp1.paint(canvas, Offset(rect.left + (12 * scale), rect.top + (8 * scale)));
    tp2.paint(canvas, Offset(rect.left + (12 * scale), rect.top + (28 * scale)));
  }

  Color parseMaterialColor(String? colorStr) {
    if (colorStr == null || colorStr.isEmpty) return const Color(0xFFCBD5E1);
    final hex = colorStr.replaceAll('#', '').trim();
    if (hex.length == 6) {
      final val = int.tryParse(hex, radix: 16);
      if (val != null) return Color(0xFF000000 | val);
    }
    return const Color(0xFFCBD5E1);
  }

  Color fallbackObjectColor(String kind) {
    return switch (kind) {
      'wall' => const Color(0xFFE2E8F0),
      'door' => const Color(0xFFD97706),
      'window' => const Color(0xFFBAE6FD),
      'floor' || 'slab' => const Color(0xFFCBD5E1),
      'roof' => const Color(0xFF94A3B8),
      'stair' => const Color(0xFFE2E8F0),
      'column' || 'beam' => const Color(0xFF94A3B8),
      'furniture' || 'casework' => const Color(0xFFD97706),
      'proxy' => const Color(0xFF64748B),
      'genericmodel' => const Color(0xFF475569),
      'plumbingfixture' => const Color(0xFFF1F5F9),
      'lightingfixture' => const Color(0xFFFDE047),
      'site' || 'ground' => const Color(0xFFDCE1E3),
      _ => const Color(0xFFCBD5E1),
    };
  }
}
