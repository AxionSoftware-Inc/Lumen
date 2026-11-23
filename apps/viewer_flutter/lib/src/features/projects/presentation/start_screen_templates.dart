part of 'start_screen.dart';

enum _TemplateCardAction { open, rename, restoreName, remove }

class _TemplateDefinition {
  const _TemplateDefinition(this.template, this.title, this.icon);

  final ProjectTemplate template;
  final String title;
  final IconData icon;
}

const _allTemplateDefinitions = <_TemplateDefinition>[
  _TemplateDefinition(
    ProjectTemplate.default3,
    'Default building',
    Icons.apartment_outlined,
  ),
  _TemplateDefinition(
    ProjectTemplate.tower9,
    'Residential tower',
    Icons.location_city_outlined,
  ),
  _TemplateDefinition(
    ProjectTemplate.campus6x9,
    'Residential campus',
    Icons.grid_view_rounded,
  ),
  _TemplateDefinition(
    ProjectTemplate.town9,
    'Meadow town',
    Icons.location_city_rounded,
  ),
  _TemplateDefinition(
    ProjectTemplate.megatown100x9,
    'Megatown 100×9',
    Icons.holiday_village_outlined,
  ),
  _TemplateDefinition(
    ProjectTemplate.megacity100x90,
    'Megacity 100×90',
    Icons.domain_add_outlined,
  ),
  _TemplateDefinition(
    ProjectTemplate.modern3,
    'Modern glass house',
    Icons.house_siding_outlined,
  ),
  _TemplateDefinition(
    ProjectTemplate.glassTower9,
    'Glass residential tower',
    Icons.business_outlined,
  ),
  _TemplateDefinition(
    ProjectTemplate.glassCampus6x9,
    'Glass courtyard campus',
    Icons.account_balance_outlined,
  ),
  _TemplateDefinition(
    ProjectTemplate.professionalHouse,
    'Professional courtyard villa',
    Icons.home_work_outlined,
  ),
  _TemplateDefinition(
    ProjectTemplate.structuralFrame,
    'Structural concrete frame',
    Icons.architecture_outlined,
  ),
  _TemplateDefinition(
    ProjectTemplate.structuralPlusWalls,
    'Structure + Infill walls',
    Icons.domain_verification_outlined,
  ),
];

class _TemplateCard extends StatelessWidget {
  const _TemplateCard({
    required this.template,
    required this.title,
    required this.icon,
    this.projectPreview,
    required this.onPressed,
    this.onLongPress,
    this.onAction,
  });

  final ProjectTemplate template;
  final String title;
  final IconData icon;
  final StartScreenProjectPreview? projectPreview;
  final VoidCallback? onPressed;
  final VoidCallback? onLongPress;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return _StartProjectCard(
      title: title,
      icon: icon,
      onPressed: onPressed,
      onLongPress: onLongPress,
      onAction: onAction,
      preview: _TemplatePreview(
        template: template,
        primary: colors.primary,
        secondary: colors.tertiary,
        surface: colors.surfaceContainerHighest,
        projectPreview: projectPreview,
      ),
    );
  }
}

class _TemplatePreview extends StatelessWidget {
  const _TemplatePreview({
    required this.template,
    required this.primary,
    required this.secondary,
    required this.surface,
    this.projectPreview,
  });

  final ProjectTemplate template;
  final Color primary;
  final Color secondary;
  final Color surface;
  final StartScreenProjectPreview? projectPreview;

  @override
  Widget build(BuildContext context) {
    final savedPreview = projectPreview;
    final hasSavedImage =
        savedPreview != null && savedPreview.imageBytes.isNotEmpty;

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 240),
      child: hasSavedImage
          ? Image.memory(
              Uint8List.fromList(savedPreview.imageBytes),
              key: ValueKey<String>(
                'template_${template.name}_${savedPreview.capturedAt.millisecondsSinceEpoch}',
              ),
              fit: BoxFit.cover,
              gaplessPlayback: true,
              filterQuality: FilterQuality.low,
              cacheWidth: 640,
              cacheHeight: 360,
              errorBuilder: (context, error, stackTrace) => _fallbackPreview(),
            )
          : KeyedSubtree(
              key: ValueKey<String>('template_fallback_${template.name}'),
              child: _fallbackPreview(),
            ),
    );
  }

  Widget _fallbackPreview() {
    return CustomPaint(
      painter: _TemplatePreviewPainter(
        template: template,
        primary: primary,
        secondary: secondary,
        surface: surface,
      ),
      child: const SizedBox.expand(),
    );
  }
}

class _TemplatePreviewPainter extends CustomPainter {
  const _TemplatePreviewPainter({
    required this.template,
    required this.primary,
    required this.secondary,
    required this.surface,
  });

  final ProjectTemplate template;
  final Color primary;
  final Color secondary;
  final Color surface;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final gradient = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: <Color>[
        surface.withValues(alpha: 0.35),
        surface.withValues(alpha: 0.65),
      ],
    );
    canvas.drawRect(rect, Paint()..shader = gradient.createShader(rect));
    _drawViewportGroundGrid(canvas, size);
    _drawArchitecturalModel(canvas, size);
  }

  void _drawViewportGroundGrid(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = primary.withValues(alpha: 0.10)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.85;

    final centerY = size.height * 0.70;
    final startY = size.height * 0.44;
    final endY = size.height * 0.94;
    final vanishingX = size.width * 0.50;

    for (var i = -5; i <= 5; i++) {
      final spread = i * (size.width * 0.16);
      canvas.drawLine(
        Offset(vanishingX + spread * 0.22, startY),
        Offset(vanishingX + spread, endY),
        gridPaint,
      );
    }

    for (var step = 0; step < 4; step++) {
      final y = centerY + (step - 1.5) * (size.height * 0.085);
      if (y > startY && y < size.height) {
        final factor = 0.45 + (y - startY) / (endY - startY) * 0.55;
        final halfW = size.width * 0.46 * factor;
        canvas.drawLine(
          Offset(vanishingX - halfW, y),
          Offset(vanishingX + halfW, y),
          gridPaint,
        );
      }
    }
  }

  void _drawArchitecturalModel(Canvas canvas, Size size) {
    const cos30 = 0.866025;
    const sin30 = 0.5;

    Offset iso(double cx, double cy, double x, double y, double z) {
      final screenX = cx + (x - y) * cos30;
      final screenY = cy - (x + y) * sin30 - z;
      return Offset(screenX, screenY);
    }

    void drawIsoPolygon(List<Offset> points, Paint fill, [Paint? stroke]) {
      if (points.isEmpty) return;
      final path = Path()..moveTo(points.first.dx, points.first.dy);
      for (var i = 1; i < points.length; i++) {
        path.lineTo(points[i].dx, points[i].dy);
      }
      path.close();
      canvas.drawPath(path, fill);
      if (stroke != null) canvas.drawPath(path, stroke);
    }

    void drawBuildingMass({
      required double cx,
      required double cy,
      required double ox,
      required double oy,
      required double oz,
      required double width,
      required double depth,
      required double height,
      required Color leftColor,
      required Color rightColor,
      required Color topColor,
      Color? strokeColor,
    }) {
      final stroke = strokeColor == null
          ? null
          : (Paint()
            ..color = strokeColor
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.85);

      final leftFill = Paint()..color = leftColor;
      drawIsoPolygon(<Offset>[
        iso(cx, cy, ox, oy, oz),
        iso(cx, cy, ox, oy + depth, oz),
        iso(cx, cy, ox, oy + depth, oz + height),
        iso(cx, cy, ox, oy, oz + height),
      ], leftFill, stroke);

      final rightFill = Paint()..color = rightColor;
      drawIsoPolygon(<Offset>[
        iso(cx, cy, ox, oy, oz),
        iso(cx, cy, ox + width, oy, oz),
        iso(cx, cy, ox + width, oy, oz + height),
        iso(cx, cy, ox, oy, oz + height),
      ], rightFill, stroke);

      final topFill = Paint()..color = topColor;
      drawIsoPolygon(<Offset>[
        iso(cx, cy, ox, oy, oz + height),
        iso(cx, cy, ox + width, oy, oz + height),
        iso(cx, cy, ox + width, oy + depth, oz + height),
        iso(cx, cy, ox, oy + depth, oz + height),
      ], topFill, stroke);
    }

    void drawPitchedGableRoof({
      required double cx,
      required double cy,
      required double ox,
      required double oy,
      required double oz,
      required double width,
      required double depth,
      required double height,
      required double roofHeight,
      required Color leftSlopeColor,
      required Color rightSlopeColor,
      required Color gableColor,
      double overhang = 3.0,
      Color? strokeColor,
    }) {
      final stroke = strokeColor == null
          ? null
          : (Paint()
            ..color = strokeColor
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.85);

      final eavesZ = oz + height;
      final ridgeZ = eavesZ + roofHeight;
      final midX = ox + width * 0.5;

      final gableFill = Paint()..color = gableColor;
      drawIsoPolygon(<Offset>[
        iso(cx, cy, ox, oy, eavesZ),
        iso(cx, cy, ox + width, oy, eavesZ),
        iso(cx, cy, midX, oy, ridgeZ),
      ], gableFill, stroke);

      final leftFill = Paint()..color = leftSlopeColor;
      drawIsoPolygon(<Offset>[
        iso(cx, cy, ox - overhang, oy - overhang, eavesZ),
        iso(cx, cy, ox - overhang, oy + depth + overhang, eavesZ),
        iso(cx, cy, midX, oy + depth + overhang, ridgeZ),
        iso(cx, cy, midX, oy - overhang, ridgeZ),
      ], leftFill, stroke);

      final rightFill = Paint()..color = rightSlopeColor;
      drawIsoPolygon(<Offset>[
        iso(cx, cy, midX, oy - overhang, ridgeZ),
        iso(cx, cy, midX, oy + depth + overhang, ridgeZ),
        iso(cx, cy, ox + width + overhang, oy + depth + overhang, eavesZ),
        iso(cx, cy, ox + width + overhang, oy - overhang, eavesZ),
      ], rightFill, stroke);

      final ridgePaint = Paint()
        ..color = Colors.white.withValues(alpha: 0.35)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0;
      canvas.drawLine(
        iso(cx, cy, midX, oy - overhang, ridgeZ),
        iso(cx, cy, midX, oy + depth + overhang, ridgeZ),
        ridgePaint,
      );
    }

    void drawHippedRoof({
      required double cx,
      required double cy,
      required double ox,
      required double oy,
      required double oz,
      required double width,
      required double depth,
      required double height,
      required double roofHeight,
      required Color leftSlopeColor,
      required Color rightSlopeColor,
      required Color frontSlopeColor,
      double overhang = 3.0,
      Color? strokeColor,
    }) {
      final stroke = strokeColor == null
          ? null
          : (Paint()
            ..color = strokeColor
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.85);

      final eavesZ = oz + height;
      final ridgeZ = eavesZ + roofHeight;
      final midX = ox + width * 0.5;
      final insetY = math.min(width * 0.35, depth * 0.35);

      final r1 = iso(cx, cy, midX, oy + insetY, ridgeZ);
      final r2 = iso(cx, cy, midX, oy + depth - insetY, ridgeZ);

      drawIsoPolygon(<Offset>[
        iso(cx, cy, ox - overhang, oy - overhang, eavesZ),
        iso(cx, cy, ox + width + overhang, oy - overhang, eavesZ),
        r1,
      ], Paint()..color = frontSlopeColor, stroke);

      drawIsoPolygon(<Offset>[
        iso(cx, cy, ox - overhang, oy - overhang, eavesZ),
        iso(cx, cy, ox - overhang, oy + depth + overhang, eavesZ),
        r2,
        r1,
      ], Paint()..color = leftSlopeColor, stroke);

      drawIsoPolygon(<Offset>[
        r1,
        r2,
        iso(cx, cy, ox + width + overhang, oy + depth + overhang, eavesZ),
        iso(cx, cy, ox + width + overhang, oy - overhang, eavesZ),
      ], Paint()..color = rightSlopeColor, stroke);
    }

    void drawFacadeWindows({
      required double cx,
      required double cy,
      required double ox,
      required double oy,
      required double oz,
      required double wallSpan,
      required double wallHeight,
      required int floors,
      required int bays,
      bool isRightFace = true,
      Color? glassColor,
      Color? frameColor,
    }) {
      final glass = glassColor ?? const Color(0xFF7DD3FC);
      final frame = frameColor ?? const Color(0xFF1E293B);
      final glassPaint = Paint()..color = glass.withValues(alpha: 0.85);
      final framePaint = Paint()
        ..color = frame.withValues(alpha: 0.65)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.75;
      final reflectionPaint = Paint()
        ..color = Colors.white.withValues(alpha: 0.45)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.6;

      final floorHeight = wallHeight / floors;
      final bayWidth = wallSpan / (bays + 1);
      final winW = bayWidth * 0.68;
      final winH = floorHeight * 0.52;

      for (var f = 0; f < floors; f++) {
        final bz = oz + f * floorHeight + floorHeight * 0.24;
        for (var b = 0; b < bays; b++) {
          final spanPos = (b + 0.6) * bayWidth;
          if (isRightFace) {
            final p1 = iso(cx, cy, ox + spanPos, oy, bz);
            final p2 = iso(cx, cy, ox + spanPos + winW, oy, bz);
            final p3 = iso(cx, cy, ox + spanPos + winW, oy, bz + winH);
            final p4 = iso(cx, cy, ox + spanPos, oy, bz + winH);
            drawIsoPolygon(<Offset>[p1, p2, p3, p4], glassPaint, framePaint);
            canvas.drawLine(
              Offset(p1.dx * 0.75 + p2.dx * 0.25, p1.dy * 0.75 + p2.dy * 0.25),
              Offset(p3.dx * 0.25 + p4.dx * 0.75, p3.dy * 0.25 + p4.dy * 0.75),
              reflectionPaint,
            );
          } else {
            final p1 = iso(cx, cy, ox, oy + spanPos, bz);
            final p2 = iso(cx, cy, ox, oy + spanPos + winW, bz);
            final p3 = iso(cx, cy, ox, oy + spanPos + winW, bz + winH);
            final p4 = iso(cx, cy, ox, oy + spanPos, bz + winH);
            drawIsoPolygon(<Offset>[p1, p2, p3, p4], glassPaint, framePaint);
            canvas.drawLine(
              Offset(p1.dx * 0.75 + p2.dx * 0.25, p1.dy * 0.75 + p2.dy * 0.25),
              Offset(p3.dx * 0.25 + p4.dx * 0.75, p3.dy * 0.25 + p4.dy * 0.75),
              reflectionPaint,
            );
          }
        }
      }
    }

    void drawEntrance({
      required double cx,
      required double cy,
      required double ox,
      required double oy,
      required double oz,
      required double width,
      required double height,
      bool isRightFace = true,
      Color? doorColor,
    }) {
      final doorPaint = Paint()
        ..color = (doorColor ?? const Color(0xFF1E293B)).withValues(alpha: 0.92);
      final framePaint = Paint()
        ..color = Colors.white.withValues(alpha: 0.5)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.75;
      final canopyFill = Paint()
        ..color = const Color(0xFF334155).withValues(alpha: 0.85);

      if (isRightFace) {
        final p1 = iso(cx, cy, ox, oy, oz);
        final p2 = iso(cx, cy, ox + width, oy, oz);
        final p3 = iso(cx, cy, ox + width, oy, oz + height);
        final p4 = iso(cx, cy, ox, oy, oz + height);
        drawIsoPolygon(<Offset>[p1, p2, p3, p4], doorPaint, framePaint);

        final c1 = iso(cx, cy, ox - 1.5, oy, oz + height + 1.0);
        final c2 = iso(cx, cy, ox + width + 1.5, oy, oz + height + 1.0);
        final c3 = iso(cx, cy, ox + width + 1.5, oy - 4.5, oz + height + 1.0);
        final c4 = iso(cx, cy, ox - 1.5, oy - 4.5, oz + height + 1.0);
        drawIsoPolygon(<Offset>[c1, c2, c3, c4], canopyFill);
      } else {
        final p1 = iso(cx, cy, ox, oy, oz);
        final p2 = iso(cx, cy, ox, oy + width, oz);
        final p3 = iso(cx, cy, ox, oy + width, oz + height);
        final p4 = iso(cx, cy, ox, oy, oz + height);
        drawIsoPolygon(<Offset>[p1, p2, p3, p4], doorPaint, framePaint);

        final c1 = iso(cx, cy, ox, oy - 1.5, oz + height + 1.0);
        final c2 = iso(cx, cy, ox, oy + width + 1.5, oz + height + 1.0);
        final c3 = iso(cx, cy, ox - 4.5, oy + width + 1.5, oz + height + 1.0);
        final c4 = iso(cx, cy, ox - 4.5, oy - 1.5, oz + height + 1.0);
        drawIsoPolygon(<Offset>[c1, c2, c3, c4], canopyFill);
      }
    }

    void drawCurtainWall({
      required double cx,
      required double cy,
      required double ox,
      required double oy,
      required double oz,
      required double span,
      required double height,
      required int vPanels,
      required int hPanels,
      bool isRightFace = true,
      Color? tintColor,
    }) {
      final tint = tintColor ?? const Color(0xFF38BDF8);
      final fill = Paint()..color = tint.withValues(alpha: 0.55);
      final mullion = Paint()
        ..color = Colors.white.withValues(alpha: 0.65)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.7;
      final border = Paint()
        ..color = const Color(0xFF0284C7)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0;

      if (isRightFace) {
        final p1 = iso(cx, cy, ox, oy, oz);
        final p2 = iso(cx, cy, ox + span, oy, oz);
        final p3 = iso(cx, cy, ox + span, oy, oz + height);
        final p4 = iso(cx, cy, ox, oy, oz + height);
        drawIsoPolygon(<Offset>[p1, p2, p3, p4], fill, border);

        for (var i = 1; i < vPanels; i++) {
          final x = ox + span * (i / vPanels);
          canvas.drawLine(
            iso(cx, cy, x, oy, oz),
            iso(cx, cy, x, oy, oz + height),
            mullion,
          );
        }
        for (var j = 1; j < hPanels; j++) {
          final z = oz + height * (j / hPanels);
          canvas.drawLine(
            iso(cx, cy, ox, oy, z),
            iso(cx, cy, ox + span, oy, z),
            mullion,
          );
        }
      } else {
        final p1 = iso(cx, cy, ox, oy, oz);
        final p2 = iso(cx, cy, ox, oy + span, oz);
        final p3 = iso(cx, cy, ox, oy + span, oz + height);
        final p4 = iso(cx, cy, ox, oy, oz + height);
        drawIsoPolygon(<Offset>[p1, p2, p3, p4], fill, border);

        for (var i = 1; i < vPanels; i++) {
          final y = oy + span * (i / vPanels);
          canvas.drawLine(
            iso(cx, cy, ox, y, oz),
            iso(cx, cy, ox, y, oz + height),
            mullion,
          );
        }
        for (var j = 1; j < hPanels; j++) {
          final z = oz + height * (j / hPanels);
          canvas.drawLine(
            iso(cx, cy, ox, oy, z),
            iso(cx, cy, ox, oy + span, z),
            mullion,
          );
        }
      }
    }

    void drawBalcony({
      required double cx,
      required double cy,
      required double ox,
      required double oy,
      required double oz,
      required double width,
      required double proj,
      bool isRightFace = true,
      Color? slabColor,
      Color? railingColor,
    }) {
      final slabPaint = Paint()..color = slabColor ?? const Color(0xFFE2E8F0);
      final railPaint = Paint()
        ..color = railingColor ?? const Color(0xFF64748B)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8;
      final glassRail =
          Paint()..color = const Color(0xFFBAE6FD).withValues(alpha: 0.6);

      if (isRightFace) {
        final b1 = iso(cx, cy, ox, oy, oz);
        final b2 = iso(cx, cy, ox + width, oy, oz);
        final b3 = iso(cx, cy, ox + width, oy - proj, oz);
        final b4 = iso(cx, cy, ox, oy - proj, oz);
        drawIsoPolygon(<Offset>[b1, b2, b3, b4], slabPaint);

        const railH = 5.0;
        final r1 = iso(cx, cy, ox, oy - proj, oz);
        final r2 = iso(cx, cy, ox + width, oy - proj, oz);
        final r3 = iso(cx, cy, ox + width, oy - proj, oz + railH);
        final r4 = iso(cx, cy, ox, oy - proj, oz + railH);
        drawIsoPolygon(<Offset>[r1, r2, r3, r4], glassRail, railPaint);
      } else {
        final b1 = iso(cx, cy, ox, oy, oz);
        final b2 = iso(cx, cy, ox, oy + width, oz);
        final b3 = iso(cx, cy, ox - proj, oy + width, oz);
        final b4 = iso(cx, cy, ox - proj, oy, oz);
        drawIsoPolygon(<Offset>[b1, b2, b3, b4], slabPaint);

        const railH = 5.0;
        final r1 = iso(cx, cy, ox - proj, oy, oz);
        final r2 = iso(cx, cy, ox - proj, oy + width, oz);
        final r3 = iso(cx, cy, ox - proj, oy + width, oz + railH);
        final r4 = iso(cx, cy, ox - proj, oy, oz + railH);
        drawIsoPolygon(<Offset>[r1, r2, r3, r4], glassRail, railPaint);
      }
    }

    void drawPlinthAndLawn({
      required double cx,
      required double cy,
      required double width,
      required double depth,
      required Color grassColor,
      required Color patioColor,
    }) {
      final grassFill = Paint()..color = grassColor.withValues(alpha: 0.45);
      final patioFill = Paint()..color = patioColor.withValues(alpha: 0.65);
      final stroke = Paint()
        ..color = Colors.white.withValues(alpha: 0.2)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.7;

      final l1 = iso(cx, cy, -width * 0.35, -depth * 0.35, -1.0);
      final l2 = iso(cx, cy, width * 1.35, -depth * 0.35, -1.0);
      final l3 = iso(cx, cy, width * 1.35, depth * 1.35, -1.0);
      final l4 = iso(cx, cy, -width * 0.35, depth * 1.35, -1.0);
      drawIsoPolygon(<Offset>[l1, l2, l3, l4], grassFill, stroke);

      final p1 = iso(cx, cy, -3.0, -3.0, 0.0);
      final p2 = iso(cx, cy, width + 3.0, -3.0, 0.0);
      final p3 = iso(cx, cy, width + 3.0, depth + 3.0, 0.0);
      final p4 = iso(cx, cy, -3.0, depth + 3.0, 0.0);
      drawIsoPolygon(<Offset>[p1, p2, p3, p4], patioFill, stroke);
    }

    void drawArchitecturalTree({
      required double cx,
      required double cy,
      required double ox,
      required double oy,
      double height = 18.0,
      double radius = 7.0,
    }) {
      final base = iso(cx, cy, ox, oy, 0.0);
      final top = iso(cx, cy, ox, oy, height * 0.45);
      final trunkPaint = Paint()
        ..color = const Color(0xFF78350F)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4;
      canvas.drawLine(base, top, trunkPaint);

      final canopyCenter = iso(cx, cy, ox, oy, height * 0.75);
      final canopyFill =
          Paint()..color = const Color(0xFF15803D).withValues(alpha: 0.85);
      final canopyHighlight =
          Paint()..color = const Color(0xFF4ADE80).withValues(alpha: 0.6);
      canvas.drawCircle(canopyCenter, radius, canopyFill);
      canvas.drawCircle(
        Offset(canopyCenter.dx - radius * 0.25, canopyCenter.dy - radius * 0.25),
        radius * 0.55,
        canopyHighlight,
      );
    }

    final cx = size.width * 0.50;
    final baseY = size.height * 0.72;

    const wallOffWhiteLeft = Color(0xFFE2E8F0);
    const wallOffWhiteRight = Color(0xFFCBD5E1);
    const wallOffWhiteTop = Color(0xFFF1F5F9);

    const roofSlateLeft = Color(0xFF475569);
    const roofSlateRight = Color(0xFF334155);
    const roofTerracottaLeft = Color(0xFFEA580C);
    const roofTerracottaRight = Color(0xFFC2410C);

    const grassGreen = Color(0xFF22C55E);
    const patioSlate = Color(0xFF94A3B8);

    switch (template) {
      case ProjectTemplate.default3:
        drawPlinthAndLawn(
          cx: cx,
          cy: baseY,
          width: 36,
          depth: 36,
          grassColor: grassGreen,
          patioColor: patioSlate,
        );
        drawArchitecturalTree(cx: cx, cy: baseY, ox: -14, oy: 22, height: 16);
        drawBuildingMass(
          cx: cx,
          cy: baseY,
          ox: 0,
          oy: 0,
          oz: 0,
          width: 36,
          depth: 36,
          height: 42,
          leftColor: wallOffWhiteLeft,
          rightColor: wallOffWhiteRight,
          topColor: wallOffWhiteTop,
          strokeColor: const Color(0xFF94A3B8),
        );
        drawPitchedGableRoof(
          cx: cx,
          cy: baseY,
          ox: 0,
          oy: 0,
          oz: 0,
          width: 36,
          depth: 36,
          height: 42,
          roofHeight: 18,
          leftSlopeColor: roofSlateLeft,
          rightSlopeColor: roofSlateRight,
          gableColor: wallOffWhiteRight,
          strokeColor: const Color(0xFF1E293B),
        );
        drawFacadeWindows(
          cx: cx,
          cy: baseY,
          ox: 0,
          oy: 0,
          oz: 0,
          wallSpan: 36,
          wallHeight: 42,
          floors: 3,
          bays: 2,
          isRightFace: true,
        );
        drawFacadeWindows(
          cx: cx,
          cy: baseY,
          ox: 0,
          oy: 0,
          oz: 0,
          wallSpan: 36,
          wallHeight: 42,
          floors: 3,
          bays: 2,
          isRightFace: false,
        );
        drawEntrance(
          cx: cx,
          cy: baseY,
          ox: 8,
          oy: 0,
          oz: 0,
          width: 8,
          height: 12,
          isRightFace: true,
        );
        drawBalcony(
          cx: cx,
          cy: baseY,
          ox: 22,
          oy: 0,
          oz: 15,
          width: 10,
          proj: 4.5,
          isRightFace: true,
        );

      case ProjectTemplate.tower9:
        drawPlinthAndLawn(
          cx: cx,
          cy: baseY + 8,
          width: 28,
          depth: 28,
          grassColor: grassGreen,
          patioColor: patioSlate,
        );
        drawBuildingMass(
          cx: cx,
          cy: baseY + 8,
          ox: 0,
          oy: 0,
          oz: 0,
          width: 28,
          depth: 28,
          height: 84,
          leftColor: wallOffWhiteLeft,
          rightColor: wallOffWhiteRight,
          topColor: wallOffWhiteTop,
          strokeColor: const Color(0xFF64748B),
        );
        // Penthouse rooftop crown
        drawBuildingMass(
          cx: cx,
          cy: baseY + 8,
          ox: 4,
          oy: 4,
          oz: 84,
          width: 20,
          depth: 20,
          height: 8,
          leftColor: const Color(0xFF334155),
          rightColor: const Color(0xFF1E293B),
          topColor: const Color(0xFF475569),
          strokeColor: const Color(0xFF0F172A),
        );
        drawFacadeWindows(
          cx: cx,
          cy: baseY + 8,
          ox: 0,
          oy: 0,
          oz: 14,
          wallSpan: 28,
          wallHeight: 70,
          floors: 7,
          bays: 2,
          isRightFace: true,
        );
        drawFacadeWindows(
          cx: cx,
          cy: baseY + 8,
          ox: 0,
          oy: 0,
          oz: 14,
          wallSpan: 28,
          wallHeight: 70,
          floors: 7,
          bays: 2,
          isRightFace: false,
        );
        // Double-height glazed entrance
        drawCurtainWall(
          cx: cx,
          cy: baseY + 8,
          ox: 2,
          oy: 0,
          oz: 0,
          span: 24,
          height: 12,
          vPanels: 4,
          hPanels: 2,
          isRightFace: true,
        );
        drawBalcony(
          cx: cx,
          cy: baseY + 8,
          ox: 14,
          oy: 0,
          oz: 36,
          width: 10,
          proj: 4.0,
          isRightFace: true,
        );
        drawBalcony(
          cx: cx,
          cy: baseY + 8,
          ox: 14,
          oy: 0,
          oz: 58,
          width: 10,
          proj: 4.0,
          isRightFace: true,
        );

      case ProjectTemplate.campus6x9:
        drawPlinthAndLawn(
          cx: cx,
          cy: baseY,
          width: 56,
          depth: 44,
          grassColor: grassGreen,
          patioColor: patioSlate,
        );
        drawArchitecturalTree(cx: cx, cy: baseY, ox: 8, oy: 10, height: 18);
        // Building 1 (6-story)
        drawBuildingMass(
          cx: cx,
          cy: baseY - 6,
          ox: -26,
          oy: 4,
          oz: 0,
          width: 22,
          depth: 22,
          height: 52,
          leftColor: wallOffWhiteLeft,
          rightColor: wallOffWhiteRight,
          topColor: wallOffWhiteTop,
          strokeColor: const Color(0xFF64748B),
        );
        drawFacadeWindows(
          cx: cx,
          cy: baseY - 6,
          ox: -26,
          oy: 4,
          oz: 0,
          wallSpan: 22,
          wallHeight: 52,
          floors: 5,
          bays: 2,
          isRightFace: true,
        );
        // Building 2 (9-story)
        drawBuildingMass(
          cx: cx,
          cy: baseY + 8,
          ox: 18,
          oy: -2,
          oz: 0,
          width: 24,
          depth: 24,
          height: 72,
          leftColor: const Color(0xFFE2E8F0),
          rightColor: const Color(0xFFCBD5E1),
          topColor: const Color(0xFFF8FAFC),
          strokeColor: const Color(0xFF64748B),
        );
        drawFacadeWindows(
          cx: cx,
          cy: baseY + 8,
          ox: 18,
          oy: -2,
          oz: 0,
          wallSpan: 24,
          wallHeight: 72,
          floors: 7,
          bays: 2,
          isRightFace: true,
        );
        // Glazed skybridge
        drawBuildingMass(
          cx: cx,
          cy: baseY,
          ox: -4,
          oy: 6,
          oz: 26,
          width: 22,
          depth: 8,
          height: 10,
          leftColor: const Color(0xFF38BDF8).withValues(alpha: 0.65),
          rightColor: const Color(0xFF0284C7).withValues(alpha: 0.65),
          topColor: const Color(0xFFBAE6FD).withValues(alpha: 0.8),
          strokeColor: const Color(0xFF0369A1),
        );

      case ProjectTemplate.town9:
        drawPlinthAndLawn(
          cx: cx,
          cy: baseY,
          width: 60,
          depth: 32,
          grassColor: grassGreen,
          patioColor: patioSlate,
        );
        drawArchitecturalTree(cx: cx, cy: baseY, ox: -28, oy: 18, height: 14);
        drawArchitecturalTree(cx: cx, cy: baseY, ox: 40, oy: 18, height: 14);
        // Townhouse 1 (Left, 3 floors)
        drawBuildingMass(
          cx: cx,
          cy: baseY - 10,
          ox: -32,
          oy: 0,
          oz: 0,
          width: 18,
          depth: 22,
          height: 32,
          leftColor: const Color(0xFFFDE68A),
          rightColor: const Color(0xFFF59E0B),
          topColor: const Color(0xFFFEF3C7),
          strokeColor: const Color(0xFFB45309),
        );
        drawPitchedGableRoof(
          cx: cx,
          cy: baseY - 10,
          ox: -32,
          oy: 0,
          oz: 0,
          width: 18,
          depth: 22,
          height: 32,
          roofHeight: 12,
          leftSlopeColor: roofTerracottaLeft,
          rightSlopeColor: roofTerracottaRight,
          gableColor: const Color(0xFFF59E0B),
        );
        drawFacadeWindows(
          cx: cx,
          cy: baseY - 10,
          ox: -32,
          oy: 0,
          oz: 0,
          wallSpan: 18,
          wallHeight: 32,
          floors: 3,
          bays: 1,
          isRightFace: true,
        );
        // Townhouse 2 (Center, 4 floors)
        drawBuildingMass(
          cx: cx,
          cy: baseY,
          ox: -8,
          oy: 0,
          oz: 0,
          width: 20,
          depth: 22,
          height: 44,
          leftColor: wallOffWhiteLeft,
          rightColor: wallOffWhiteRight,
          topColor: wallOffWhiteTop,
          strokeColor: const Color(0xFF64748B),
        );
        drawPitchedGableRoof(
          cx: cx,
          cy: baseY,
          ox: -8,
          oy: 0,
          oz: 0,
          width: 20,
          depth: 22,
          height: 44,
          roofHeight: 14,
          leftSlopeColor: roofSlateLeft,
          rightSlopeColor: roofSlateRight,
          gableColor: wallOffWhiteRight,
        );
        drawFacadeWindows(
          cx: cx,
          cy: baseY,
          ox: -8,
          oy: 0,
          oz: 0,
          wallSpan: 20,
          wallHeight: 44,
          floors: 4,
          bays: 2,
          isRightFace: true,
        );
        // Townhouse 3 (Right, 3 floors)
        drawBuildingMass(
          cx: cx,
          cy: baseY + 8,
          ox: 18,
          oy: 0,
          oz: 0,
          width: 18,
          depth: 22,
          height: 36,
          leftColor: const Color(0xFFE2E8F0),
          rightColor: const Color(0xFFCBD5E1),
          topColor: const Color(0xFFF8FAFC),
          strokeColor: const Color(0xFF94A3B8),
        );
        drawPitchedGableRoof(
          cx: cx,
          cy: baseY + 8,
          ox: 18,
          oy: 0,
          oz: 0,
          width: 18,
          depth: 22,
          height: 36,
          roofHeight: 12,
          leftSlopeColor: const Color(0xFF1E293B),
          rightSlopeColor: const Color(0xFF0F172A),
          gableColor: const Color(0xFFCBD5E1),
        );
        drawFacadeWindows(
          cx: cx,
          cy: baseY + 8,
          ox: 18,
          oy: 0,
          oz: 0,
          wallSpan: 18,
          wallHeight: 36,
          floors: 3,
          bays: 1,
          isRightFace: true,
        );

      case ProjectTemplate.megatown100x9:
        drawPlinthAndLawn(
          cx: cx,
          cy: baseY,
          width: 70,
          depth: 50,
          grassColor: grassGreen,
          patioColor: patioSlate,
        );
        final blocks = <(double, double, double, double, double)>[
          (-38, 14, 18, 18, 42),
          (-12, 10, 22, 22, 60),
          (18, 4, 20, 20, 50),
          (44, -2, 16, 16, 36),
        ];
        for (final b in blocks) {
          drawBuildingMass(
            cx: cx,
            cy: baseY,
            ox: b.$1,
            oy: b.$2,
            oz: 0,
            width: b.$3,
            depth: b.$4,
            height: b.$5,
            leftColor: wallOffWhiteLeft,
            rightColor: wallOffWhiteRight,
            topColor: const Color(0xFF4ADE80), // rooftop garden
            strokeColor: const Color(0xFF64748B),
          );
          drawFacadeWindows(
            cx: cx,
            cy: baseY,
            ox: b.$1,
            oy: b.$2,
            oz: 0,
            wallSpan: b.$3,
            wallHeight: b.$5,
            floors: (b.$5 / 10).round(),
            bays: 2,
            isRightFace: true,
          );
        }

      case ProjectTemplate.megacity100x90:
        drawPlinthAndLawn(
          cx: cx,
          cy: baseY,
          width: 60,
          depth: 44,
          grassColor: const Color(0xFF1E293B),
          patioColor: const Color(0xFF334155),
        );
        // Tower 1 (Left)
        drawCurtainWall(
          cx: cx,
          cy: baseY - 6,
          ox: -28,
          oy: 4,
          oz: 0,
          span: 20,
          height: 75,
          vPanels: 4,
          hPanels: 14,
          isRightFace: true,
          tintColor: const Color(0xFF38BDF8),
        );
        drawCurtainWall(
          cx: cx,
          cy: baseY - 6,
          ox: -28,
          oy: 4,
          oz: 0,
          span: 20,
          height: 75,
          vPanels: 4,
          hPanels: 14,
          isRightFace: false,
          tintColor: const Color(0xFF0284C7),
        );
        // Tower 2 (Center Landmark)
        drawCurtainWall(
          cx: cx,
          cy: baseY + 8,
          ox: 0,
          oy: -2,
          oz: 0,
          span: 24,
          height: 96,
          vPanels: 5,
          hPanels: 18,
          isRightFace: true,
          tintColor: const Color(0xFF0EA5E9),
        );
        drawCurtainWall(
          cx: cx,
          cy: baseY + 8,
          ox: 0,
          oy: -2,
          oz: 0,
          span: 24,
          height: 96,
          vPanels: 5,
          hPanels: 18,
          isRightFace: false,
          tintColor: const Color(0xFF0369A1),
        );
        // Spires / crowns
        final topCenter = iso(cx, baseY + 8, 12, 10, 114);
        final baseTop1 = iso(cx, baseY + 8, 4, 2, 96);
        final baseTop2 = iso(cx, baseY + 8, 20, 18, 96);
        canvas.drawLine(
          baseTop1,
          topCenter,
          Paint()
            ..color = Colors.white
            ..strokeWidth = 1.4,
        );
        canvas.drawLine(
          baseTop2,
          topCenter,
          Paint()
            ..color = Colors.white
            ..strokeWidth = 1.4,
        );
        // Tower 3 (Right)
        drawCurtainWall(
          cx: cx,
          cy: baseY,
          ox: 28,
          oy: -6,
          oz: 0,
          span: 20,
          height: 78,
          vPanels: 4,
          hPanels: 15,
          isRightFace: true,
          tintColor: const Color(0xFF38BDF8),
        );
        drawCurtainWall(
          cx: cx,
          cy: baseY,
          ox: 28,
          oy: -6,
          oz: 0,
          span: 20,
          height: 78,
          vPanels: 4,
          hPanels: 15,
          isRightFace: false,
          tintColor: const Color(0xFF0284C7),
        );

      case ProjectTemplate.modern3:
        drawPlinthAndLawn(
          cx: cx,
          cy: baseY + 4,
          width: 44,
          depth: 34,
          grassColor: grassGreen,
          patioColor: const Color(0xFF38BDF8), // pool & patio
        );
        drawArchitecturalTree(cx: cx, cy: baseY + 4, ox: -12, oy: 24, height: 15);
        // Low pavilion cantilevered villa
        drawBuildingMass(
          cx: cx,
          cy: baseY + 4,
          ox: -16,
          oy: 0,
          oz: 0,
          width: 40,
          depth: 26,
          height: 30,
          leftColor: const Color(0xFF334155),
          rightColor: const Color(0xFF1E293B),
          topColor: const Color(0xFF475569),
          strokeColor: const Color(0xFF0F172A),
        );
        // Full glass facade
        drawCurtainWall(
          cx: cx,
          cy: baseY + 4,
          ox: -16,
          oy: 0,
          oz: 0,
          span: 40,
          height: 30,
          vPanels: 6,
          hPanels: 3,
          isRightFace: true,
          tintColor: const Color(0xFF38BDF8),
        );
        // Cantilevered flat roof plane overhang
        drawBuildingMass(
          cx: cx,
          cy: baseY + 4,
          ox: -20,
          oy: -4,
          oz: 30,
          width: 48,
          depth: 34,
          height: 3,
          leftColor: const Color(0xFF0F172A),
          rightColor: const Color(0xFF020617),
          topColor: const Color(0xFF334155),
        );

      case ProjectTemplate.glassTower9:
        drawPlinthAndLawn(
          cx: cx,
          cy: baseY + 10,
          width: 30,
          depth: 30,
          grassColor: grassGreen,
          patioColor: patioSlate,
        );
        drawCurtainWall(
          cx: cx,
          cy: baseY + 10,
          ox: 0,
          oy: 0,
          oz: 0,
          span: 28,
          height: 88,
          vPanels: 5,
          hPanels: 16,
          isRightFace: true,
          tintColor: const Color(0xFF38BDF8),
        );
        drawCurtainWall(
          cx: cx,
          cy: baseY + 10,
          ox: 0,
          oy: 0,
          oz: 0,
          span: 28,
          height: 88,
          vPanels: 5,
          hPanels: 16,
          isRightFace: false,
          tintColor: const Color(0xFF0284C7),
        );
        // Crown capping
        drawBuildingMass(
          cx: cx,
          cy: baseY + 10,
          ox: -1,
          oy: -1,
          oz: 88,
          width: 30,
          depth: 30,
          height: 4,
          leftColor: const Color(0xFF0284C7),
          rightColor: const Color(0xFF0369A1),
          topColor: Colors.white,
        );

      case ProjectTemplate.glassCampus6x9:
        drawPlinthAndLawn(
          cx: cx,
          cy: baseY,
          width: 52,
          depth: 44,
          grassColor: grassGreen,
          patioColor: patioSlate,
        );
        drawArchitecturalTree(cx: cx, cy: baseY, ox: 0, oy: 12, height: 16);
        // Pavilion A (Glazed, 6 floors)
        drawCurtainWall(
          cx: cx,
          cy: baseY - 4,
          ox: -24,
          oy: 2,
          oz: 0,
          span: 24,
          height: 56,
          vPanels: 4,
          hPanels: 10,
          isRightFace: true,
          tintColor: const Color(0xFF38BDF8),
        );
        drawCurtainWall(
          cx: cx,
          cy: baseY - 4,
          ox: -24,
          oy: 2,
          oz: 0,
          span: 24,
          height: 56,
          vPanels: 4,
          hPanels: 10,
          isRightFace: false,
          tintColor: const Color(0xFF0284C7),
        );
        // Pavilion B (Glazed, 9 floors)
        drawCurtainWall(
          cx: cx,
          cy: baseY + 8,
          ox: 16,
          oy: -4,
          oz: 0,
          span: 24,
          height: 76,
          vPanels: 4,
          hPanels: 14,
          isRightFace: true,
          tintColor: const Color(0xFF0EA5E9),
        );
        drawCurtainWall(
          cx: cx,
          cy: baseY + 8,
          ox: 16,
          oy: -4,
          oz: 0,
          span: 24,
          height: 76,
          vPanels: 4,
          hPanels: 14,
          isRightFace: false,
          tintColor: const Color(0xFF0369A1),
        );

      case ProjectTemplate.professionalHouse:
        drawPlinthAndLawn(
          cx: cx,
          cy: baseY + 6,
          width: 44,
          depth: 40,
          grassColor: grassGreen,
          patioColor: patioSlate,
        );
        drawArchitecturalTree(cx: cx, cy: baseY + 6, ox: -16, oy: 26, height: 18);
        drawArchitecturalTree(cx: cx, cy: baseY + 6, ox: 26, oy: 26, height: 15);
        // Main residential wing
        drawBuildingMass(
          cx: cx,
          cy: baseY + 6,
          ox: -18,
          oy: 0,
          oz: 0,
          width: 36,
          depth: 26,
          height: 30,
          leftColor: wallOffWhiteLeft,
          rightColor: wallOffWhiteRight,
          topColor: wallOffWhiteTop,
          strokeColor: const Color(0xFF94A3B8),
        );
        drawHippedRoof(
          cx: cx,
          cy: baseY + 6,
          ox: -18,
          oy: 0,
          oz: 0,
          width: 36,
          depth: 26,
          height: 30,
          roofHeight: 16,
          leftSlopeColor: roofSlateLeft,
          rightSlopeColor: roofSlateRight,
          frontSlopeColor: const Color(0xFF1E293B),
        );
        // Side courtyard wing
        drawBuildingMass(
          cx: cx,
          cy: baseY - 6,
          ox: 16,
          oy: 0,
          oz: 0,
          width: 22,
          depth: 36,
          height: 38,
          leftColor: wallOffWhiteLeft,
          rightColor: wallOffWhiteRight,
          topColor: wallOffWhiteTop,
          strokeColor: const Color(0xFF94A3B8),
        );
        drawHippedRoof(
          cx: cx,
          cy: baseY - 6,
          ox: 16,
          oy: 0,
          oz: 0,
          width: 22,
          depth: 36,
          height: 38,
          roofHeight: 15,
          leftSlopeColor: roofSlateLeft,
          rightSlopeColor: roofSlateRight,
          frontSlopeColor: const Color(0xFF1E293B),
        );
        drawFacadeWindows(
          cx: cx,
          cy: baseY + 6,
          ox: -18,
          oy: 0,
          oz: 0,
          wallSpan: 36,
          wallHeight: 30,
          floors: 2,
          bays: 3,
          isRightFace: true,
        );
        drawEntrance(
          cx: cx,
          cy: baseY + 6,
          ox: -2,
          oy: 0,
          oz: 0,
          width: 8,
          height: 12,
          isRightFace: true,
        );

      case ProjectTemplate.structuralFrame:
        // Concrete structural skeleton (columns, beams, slabs)
        final strokeConcrete = Paint()
          ..color = const Color(0xFF64748B)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2;
        final slabFill = Paint()
          ..color = const Color(0xFF94A3B8).withValues(alpha: 0.35);

        const w = 36.0;
        const d = 36.0;
        const h = 56.0;
        const floors = 4;

        // Ground slab
        drawIsoPolygon(<Offset>[
          iso(cx, baseY, 0, 0, 0),
          iso(cx, baseY, w, 0, 0),
          iso(cx, baseY, w, d, 0),
          iso(cx, baseY, 0, d, 0),
        ], slabFill, strokeConcrete);

        // Columns at grid intersections (3x3 grid)
        for (var i = 0; i <= 2; i++) {
          final x = i * (w / 2);
          for (var j = 0; j <= 2; j++) {
            final y = j * (d / 2);
            canvas.drawLine(
              iso(cx, baseY, x, y, 0),
              iso(cx, baseY, x, y, h),
              strokeConcrete,
            );
          }
        }
        // Floor slabs and perimeter beams
        for (var f = 1; f <= floors; f++) {
          final z = f * (h / floors);
          drawIsoPolygon(<Offset>[
            iso(cx, baseY, 0, 0, z),
            iso(cx, baseY, w, 0, z),
            iso(cx, baseY, w, d, z),
            iso(cx, baseY, 0, d, z),
          ], slabFill, strokeConcrete);
        }

      case ProjectTemplate.structuralPlusWalls:
        // Concrete frame with brick infill walls
        final strokeConcrete = Paint()
          ..color = const Color(0xFF475569)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2;
        final masonryFill = Paint()
          ..color = const Color(0xFFB45309).withValues(alpha: 0.55);

        const w = 34.0;
        const d = 34.0;
        const h = 54.0;

        // Slabs
        for (var f = 0; f <= 3; f++) {
          final z = f * (h / 3);
          drawIsoPolygon(<Offset>[
            iso(cx, baseY, 0, 0, z),
            iso(cx, baseY, w, 0, z),
            iso(cx, baseY, w, d, z),
            iso(cx, baseY, 0, d, z),
          ], Paint()..color = const Color(0xFF94A3B8).withValues(alpha: 0.4), strokeConcrete);
        }
        // Columns
        for (var i = 0; i <= 2; i++) {
          final x = i * (w / 2);
          for (var j = 0; j <= 2; j++) {
            final y = j * (d / 2);
            canvas.drawLine(
              iso(cx, baseY, x, y, 0),
              iso(cx, baseY, x, y, h),
              strokeConcrete,
            );
          }
        }
        // Infill walls on right face and left face with window openings
        for (var f = 0; f < 3; f++) {
          final z = f * (h / 3);
          const fH = h / 3;
          // Infill wall right
          final rw1 = iso(cx, baseY, 2, 0, z);
          final rw2 = iso(cx, baseY, w - 2, 0, z);
          final rw3 = iso(cx, baseY, w - 2, 0, z + fH);
          final rw4 = iso(cx, baseY, 2, 0, z + fH);
          drawIsoPolygon(<Offset>[rw1, rw2, rw3, rw4], masonryFill);
          // Window cutout
          final ow1 = iso(cx, baseY, 8, 0, z + fH * 0.25);
          final ow2 = iso(cx, baseY, 14, 0, z + fH * 0.25);
          final ow3 = iso(cx, baseY, 14, 0, z + fH * 0.75);
          final ow4 = iso(cx, baseY, 8, 0, z + fH * 0.75);
          drawIsoPolygon(<Offset>[ow1, ow2, ow3, ow4], Paint()..color = const Color(0xFF38BDF8).withValues(alpha: 0.7));

          // Infill wall left
          final lw1 = iso(cx, baseY, 0, 2, z);
          final lw2 = iso(cx, baseY, 0, d - 2, z);
          final lw3 = iso(cx, baseY, 0, d - 2, z + fH);
          final lw4 = iso(cx, baseY, 0, 2, z + fH);
          drawIsoPolygon(<Offset>[lw1, lw2, lw3, lw4], masonryFill);
          final low1 = iso(cx, baseY, 0, 8, z + fH * 0.25);
          final low2 = iso(cx, baseY, 0, 14, z + fH * 0.25);
          final low3 = iso(cx, baseY, 0, 14, z + fH * 0.75);
          final low4 = iso(cx, baseY, 0, 8, z + fH * 0.75);
          drawIsoPolygon(<Offset>[low1, low2, low3, low4], Paint()..color = const Color(0xFF38BDF8).withValues(alpha: 0.7));
        }
    }
  }

  @override
  bool shouldRepaint(_TemplatePreviewPainter oldDelegate) =>
      oldDelegate.template != template ||
      oldDelegate.primary != primary ||
      oldDelegate.secondary != secondary ||
      oldDelegate.surface != surface;
}

class _EmptyTemplatesState extends StatelessWidget {
  const _EmptyTemplatesState({
    required this.busy,
    required this.onRestore,
    required this.onCreate,
  });

  final bool busy;
  final VoidCallback onRestore;
  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(
        vertical: ArvelaSpacing.section,
        horizontal: ArvelaSpacing.xl,
      ),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: ArvelaRadius.borderLg,
        border: Border.fromBorderSide(
          theme.brightness == Brightness.dark
              ? ArvelaBorders.sideDark
              : ArvelaBorders.sideLight,
        ),
        boxShadow: ArvelaShadows.subtle,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              color: colors.primaryContainer.withValues(alpha: 0.35),
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.dashboard_customize_outlined,
              size: 30,
              color: colors.primary,
            ),
          ),
          ArvelaSpacing.vGapLg,
          Text(
            'All project templates are hidden',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
            textAlign: TextAlign.center,
          ),
          ArvelaSpacing.vGapSm,
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Text(
              'You have hidden all project template cards from this screen. The built-in architectural templates are safe and can be restored at any time.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colors.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
          ),
          ArvelaSpacing.vGapXl,
          Wrap(
            spacing: ArvelaSpacing.md,
            runSpacing: ArvelaSpacing.sm,
            alignment: WrapAlignment.center,
            children: <Widget>[
              FilledButton.icon(
                onPressed: busy ? null : onRestore,
                icon: const Icon(Icons.restore_outlined, size: 18),
                label: const Text('Restore project cards'),
              ),
              OutlinedButton.icon(
                onPressed: busy ? null : onCreate,
                icon: const Icon(Icons.add_box_outlined, size: 18),
                label: const Text('Create blank project'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _TemplateActionList extends StatelessWidget {
  const _TemplateActionList({
    required this.definition,
    required this.title,
    required this.hasCustomName,
  });

  final _TemplateDefinition definition;
  final String title;
  final bool hasCustomName;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        ListTile(
          leading: Icon(definition.icon),
          title: Text(title),
          subtitle: const Text('Project card actions'),
        ),
        const Divider(height: 1),
        ListTile(
          leading: const Icon(Icons.open_in_new_outlined),
          title: const Text('Open project'),
          onTap: () => Navigator.of(context).pop(_TemplateCardAction.open),
        ),
        ListTile(
          leading: const Icon(Icons.drive_file_rename_outline),
          title: const Text('Rename card'),
          onTap: () => Navigator.of(context).pop(_TemplateCardAction.rename),
        ),
        if (hasCustomName)
          ListTile(
            leading: const Icon(Icons.restart_alt_outlined),
            title: const Text('Restore default name'),
            onTap: () =>
                Navigator.of(context).pop(_TemplateCardAction.restoreName),
          ),
        ListTile(
          leading: const Icon(Icons.visibility_off_outlined),
          title: const Text('Remove from start screen'),
          onTap: () => Navigator.of(context).pop(_TemplateCardAction.remove),
        ),
      ],
    );
  }
}
