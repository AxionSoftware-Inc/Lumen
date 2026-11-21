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

    if (hasSavedImage) {
      return Image.memory(
        Uint8List.fromList(savedPreview.imageBytes),
        fit: BoxFit.cover,
        gaplessPlayback: true,
        filterQuality: FilterQuality.low,
        cacheWidth: 640,
        cacheHeight: 360,
        errorBuilder: (context, error, stackTrace) => _fallbackPreview(),
      );
    }
    return _fallbackPreview();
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
        surface.withValues(alpha: 0.32),
        surface.withValues(alpha: 0.60),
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

    void drawBox({
      required double cx,
      required double baseY,
      required double width,
      required double depth,
      required double height,
      required int floors,
      bool isGlass = false,
      bool isFrame = false,
      Color? accentColor,
    }) {
      final pFront = Offset(cx, baseY);
      final pRight = Offset(cx + depth * cos30, baseY - depth * sin30);
      final pLeft = Offset(cx - width * cos30, baseY - width * sin30);
      final pBack =
          Offset(cx + (depth - width) * cos30, baseY - (depth + width) * sin30);

      final pFrontTop = Offset(pFront.dx, pFront.dy - height);
      final pRightTop = Offset(pRight.dx, pRight.dy - height);
      final pLeftTop = Offset(pLeft.dx, pLeft.dy - height);
      final pBackTop = Offset(pBack.dx, pBack.dy - height);

      final accent =
          accentColor ?? (isGlass ? ArvelaColors.bimSelect : primary);
      final strokePaint = Paint()
        ..color = accent.withValues(alpha: 0.75)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0;

      final fillLeft = Paint()
        ..color = isGlass
            ? ArvelaColors.bimSnapLight.withValues(alpha: 0.65)
            : (isFrame
                ? accent.withValues(alpha: 0.12)
                : accent.withValues(alpha: 0.28));

      final fillRight = Paint()
        ..color = isGlass
            ? ArvelaColors.bimSnapLight.withValues(alpha: 0.45)
            : (isFrame
                ? accent.withValues(alpha: 0.08)
                : accent.withValues(alpha: 0.18));

      final fillTop = Paint()
        ..color = isGlass
            ? ArvelaColors.bimSnapLight.withValues(alpha: 0.85)
            : (isFrame
                ? accent.withValues(alpha: 0.18)
                : accent.withValues(alpha: 0.38));

      // Left face
      final pathLeft = Path()
        ..moveTo(pFront.dx, pFront.dy)
        ..lineTo(pLeft.dx, pLeft.dy)
        ..lineTo(pLeftTop.dx, pLeftTop.dy)
        ..lineTo(pFrontTop.dx, pFrontTop.dy)
        ..close();
      canvas.drawPath(pathLeft, fillLeft);
      canvas.drawPath(pathLeft, strokePaint);

      // Right face
      final pathRight = Path()
        ..moveTo(pFront.dx, pFront.dy)
        ..lineTo(pRight.dx, pRight.dy)
        ..lineTo(pRightTop.dx, pRightTop.dy)
        ..lineTo(pFrontTop.dx, pFrontTop.dy)
        ..close();
      canvas.drawPath(pathRight, fillRight);
      canvas.drawPath(pathRight, strokePaint);

      // Top face
      final pathTop = Path()
        ..moveTo(pFrontTop.dx, pFrontTop.dy)
        ..lineTo(pLeftTop.dx, pLeftTop.dy)
        ..lineTo(pBackTop.dx, pBackTop.dy)
        ..lineTo(pRightTop.dx, pRightTop.dy)
        ..close();
      canvas.drawPath(pathTop, fillTop);
      canvas.drawPath(pathTop, strokePaint);

      // Floors
      if (floors > 1) {
        final floorPaint = Paint()
          ..color = accent.withValues(alpha: 0.32)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.8;
        for (var f = 1; f < floors; f++) {
          final h = height * (f / floors);
          canvas.drawLine(
            Offset(pFront.dx, pFront.dy - h),
            Offset(pLeft.dx, pLeft.dy - h),
            floorPaint,
          );
          canvas.drawLine(
            Offset(pFront.dx, pFront.dy - h),
            Offset(pRight.dx, pRight.dy - h),
            floorPaint,
          );
        }
      }
    }

    final cx = size.width * 0.50;
    final baseY = size.height * 0.72;

    switch (template) {
      case ProjectTemplate.default3:
        drawBox(
            cx: cx,
            baseY: baseY,
            width: 34,
            depth: 34,
            height: 44,
            floors: 3);
      case ProjectTemplate.tower9:
        drawBox(
            cx: cx,
            baseY: baseY + 10,
            width: 26,
            depth: 26,
            height: 82,
            floors: 9);
      case ProjectTemplate.campus6x9:
        drawBox(
            cx: cx - 28,
            baseY: baseY - 6,
            width: 22,
            depth: 22,
            height: 50,
            floors: 6);
        drawBox(
            cx: cx + 22,
            baseY: baseY + 8,
            width: 24,
            depth: 24,
            height: 70,
            floors: 9);
      case ProjectTemplate.town9:
        drawBox(
            cx: cx - 36,
            baseY: baseY - 10,
            width: 18,
            depth: 18,
            height: 32,
            floors: 3);
        drawBox(
            cx: cx,
            baseY: baseY,
            width: 22,
            depth: 22,
            height: 48,
            floors: 5);
        drawBox(
            cx: cx + 34,
            baseY: baseY + 8,
            width: 20,
            depth: 20,
            height: 38,
            floors: 4);
      case ProjectTemplate.megatown100x9:
        drawBox(
            cx: cx - 42,
            baseY: baseY - 8,
            width: 18,
            depth: 18,
            height: 40,
            floors: 5);
        drawBox(
            cx: cx - 12,
            baseY: baseY - 2,
            width: 22,
            depth: 22,
            height: 60,
            floors: 7);
        drawBox(
            cx: cx + 22,
            baseY: baseY + 6,
            width: 20,
            depth: 20,
            height: 50,
            floors: 6);
        drawBox(
            cx: cx + 48,
            baseY: baseY + 12,
            width: 16,
            depth: 16,
            height: 36,
            floors: 4);
      case ProjectTemplate.megacity100x90:
        drawBox(
            cx: cx - 32,
            baseY: baseY - 6,
            width: 20,
            depth: 20,
            height: 75,
            floors: 12,
            isGlass: true);
        drawBox(
            cx: cx,
            baseY: baseY + 8,
            width: 24,
            depth: 24,
            height: 95,
            floors: 15,
            isGlass: true);
        drawBox(
            cx: cx + 30,
            baseY: baseY,
            width: 20,
            depth: 20,
            height: 80,
            floors: 13,
            isGlass: true);
      case ProjectTemplate.modern3:
        drawBox(
            cx: cx - 14,
            baseY: baseY + 4,
            width: 38,
            depth: 26,
            height: 32,
            floors: 2,
            isGlass: true);
        drawBox(
            cx: cx + 18,
            baseY: baseY - 4,
            width: 24,
            depth: 30,
            height: 46,
            floors: 3);
      case ProjectTemplate.glassTower9:
        drawBox(
            cx: cx,
            baseY: baseY + 10,
            width: 28,
            depth: 28,
            height: 86,
            floors: 9,
            isGlass: true);
      case ProjectTemplate.glassCampus6x9:
        drawBox(
            cx: cx - 26,
            baseY: baseY - 4,
            width: 24,
            depth: 24,
            height: 56,
            floors: 6,
            isGlass: true);
        drawBox(
            cx: cx + 20,
            baseY: baseY + 8,
            width: 24,
            depth: 24,
            height: 76,
            floors: 9,
            isGlass: true);
      case ProjectTemplate.professionalHouse:
        drawBox(
            cx: cx - 18,
            baseY: baseY + 6,
            width: 36,
            depth: 24,
            height: 28,
            floors: 2);
        drawBox(
            cx: cx + 16,
            baseY: baseY - 6,
            width: 22,
            depth: 36,
            height: 38,
            floors: 2);
      case ProjectTemplate.structuralFrame:
        drawBox(
            cx: cx,
            baseY: baseY,
            width: 36,
            depth: 36,
            height: 55,
            floors: 4,
            isFrame: true,
            accentColor: ArvelaColors.slate500);
      case ProjectTemplate.structuralPlusWalls:
        drawBox(
            cx: cx,
            baseY: baseY,
            width: 34,
            depth: 34,
            height: 55,
            floors: 4,
            isFrame: false,
            accentColor: ArvelaColors.slate600);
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
