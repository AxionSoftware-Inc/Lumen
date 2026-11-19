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

    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        if (hasSavedImage)
          Image.memory(
            Uint8List.fromList(savedPreview.imageBytes),
            fit: BoxFit.cover,
            gaplessPlayback: true,
            filterQuality: FilterQuality.low,
            cacheWidth: 640,
            cacheHeight: 360,
            errorBuilder: (context, error, stackTrace) => _fallbackPreview(),
          )
        else
          _fallbackPreview(),

        // 3D Viewport Top-Right: Mini ViewCube
        const Positioned(
          top: 6,
          right: 6,
          child: _MiniViewCubeIndicator(),
        ),

        // 3D Viewport Bottom-Left: Camera / View Mode Badge
        Positioned(
          left: 6,
          bottom: 6,
          child: _ViewportCameraBadge(
            label: hasSavedImage && savedPreview.viewLabel.trim().isNotEmpty
                ? savedPreview.viewLabel.trim()
                : '{3D} Default View',
            isSaved: hasSavedImage && savedPreview.viewKind != null,
          ),
        ),
      ],
    );
  }

  Widget _fallbackPreview() {
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        CustomPaint(
          painter: _TemplatePreviewPainter(
            template: template,
            primary: primary,
            secondary: secondary,
            surface: surface,
          ),
          child: const SizedBox.expand(),
        ),
        Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: surface.withValues(alpha: 0.78),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: primary.withValues(alpha: 0.22),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(
                  Icons.videocam_outlined,
                  size: 13,
                  color: primary,
                ),
                const SizedBox(width: 6),
                Text(
                  '3D Camera View',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: primary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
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
      padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 24),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: colors.outlineVariant.withValues(alpha: 0.8),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Container(
            width: 68,
            height: 68,
            decoration: BoxDecoration(
              color: colors.primaryContainer.withValues(alpha: 0.35),
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(height: 18),
          Text(
            'All project templates are hidden',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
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
          const SizedBox(height: 24),
          Wrap(
            spacing: 12,
            runSpacing: 10,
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
