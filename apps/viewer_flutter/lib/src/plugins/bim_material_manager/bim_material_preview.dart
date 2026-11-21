import 'package:flutter/material.dart';

import '../object_pattern_style/object_pattern_style.dart';
import '../object_pattern_style/pattern_rasterizer.dart';
import '../object_pattern_style/pattern_type.dart';
import 'bim_material_models.dart';

/// Interactive visual surface preview for a BIM material.
/// Renders both solid tint and procedural vector hatch pattern.
class BimMaterialPreviewWidget extends StatelessWidget {
  const BimMaterialPreviewWidget({
    super.key,
    required this.material,
    this.width = double.infinity,
    this.height = 140.0,
  });

  final BimMaterialDefinition material;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final style = ObjectPatternStyle(
      fillColor: material.color,
      patternType: material.patternType,
      patternColor: material.patternColor,
      scale: material.patternScale,
      opacity: material.opacity,
      angleDegrees: material.patternAngle,
    );

    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.black26),
        boxShadow: const [
          BoxShadow(
            color: Color(0x1A000000),
            blurRadius: 6,
            offset: Offset(0, 2),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Checkerboard background for transparent/glass materials
          if (material.opacity < 1.0)
            const CustomPaint(painter: _CheckerboardPainter()),

          // Main procedural vector hatch and color fill
          CustomPaint(
            painter: _MaterialSurfacePainter(style: style),
          ),

          // Lighting sheen gradient (subtle top-left to bottom-right highlight)
          Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Colors.white.withValues(alpha: 0.18),
                  Colors.transparent,
                  Colors.black.withValues(alpha: 0.15),
                ],
              ),
            ),
          ),

          // Badge with name and pattern info (shown on normal/large cards)
          if (height >= 55)
            Positioned(
            bottom: 6,
            left: 6,
            right: 6,
            child: Row(
              children: [
                Expanded(
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.65),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          material.patternType.icon,
                          size: 12,
                          color: Colors.white,
                        ),
                        const SizedBox(width: 3),
                        Flexible(
                          child: Text(
                            material.patternType.shortLabel,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.65),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    '${(material.opacity * 100).round()}%',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 10,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MaterialSurfacePainter extends CustomPainter {
  const _MaterialSurfacePainter({required this.style});

  final ObjectPatternStyle style;
  static const _rasterizer = ArchitecturalPatternRasterizer();

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final path = Path()..addRect(rect);
    _rasterizer.drawStyledSurface(
      canvas: canvas,
      path: path,
      style: style,
      explicitBounds: rect,
    );
  }

  @override
  bool shouldRepaint(covariant _MaterialSurfacePainter oldDelegate) {
    return oldDelegate.style.fillColor != style.fillColor ||
        oldDelegate.style.patternType != style.patternType ||
        oldDelegate.style.patternColor != style.patternColor ||
        oldDelegate.style.scale != style.scale ||
        oldDelegate.style.opacity != style.opacity ||
        oldDelegate.style.angleDegrees != style.angleDegrees;
  }
}

class _CheckerboardPainter extends CustomPainter {
  const _CheckerboardPainter();

  @override
  void paint(Canvas canvas, Size size) {
    const squareSize = 12.0;
    final paint1 = Paint()..color = const Color(0xFFE0E0E0);
    final paint2 = Paint()..color = const Color(0xFFFFFFFF);

    for (double y = 0; y < size.height; y += squareSize) {
      for (double x = 0; x < size.width; x += squareSize) {
        final isEven =
            ((x / squareSize).floor() + (y / squareSize).floor()) % 2 == 0;
        canvas.drawRect(
          Rect.fromLTWH(x, y, squareSize, squareSize),
          isEven ? paint1 : paint2,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
