part of 'start_screen.dart';

class _StartSectionHeader extends StatelessWidget {
  const _StartSectionHeader({required this.title, this.trailing});

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        Container(
          width: 2.5,
          height: 15,
          decoration: BoxDecoration(
            color: isDark ? ArvelaColors.accentDark : ArvelaColors.primary,
            borderRadius: ArvelaRadius.borderFull,
          ),
        ),
        ArvelaSpacing.hGapSm,
        Text(
          title,
          style: theme.textTheme.titleMedium?.copyWith(
            fontFamily: ArvelaBrand.displayFontFamily,
            fontFamilyFallback: ArvelaBrand.fontFallback,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.1,
          ),
        ),
        ArvelaSpacing.hGapMd,
        Expanded(
          child: Container(
            height: 1,
            color: (isDark ? ArvelaColors.borderDark : ArvelaColors.borderLight)
                .withValues(alpha: 0.75),
          ),
        ),
        if (trailing != null) ...<Widget>[
          ArvelaSpacing.hGapMd,
          trailing!,
        ],
      ],
    );
  }
}

class _StartCardGrid extends StatelessWidget {
  const _StartCardGrid({
    required this.columnCount,
    required this.gap,
    required this.children,
  });

  final int columnCount;
  final double gap;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: children.length,
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: columnCount,
        crossAxisSpacing: gap,
        mainAxisSpacing: gap,
        mainAxisExtent: columnCount == 5 ? 204 : 228,
      ),
      itemBuilder: (context, index) => children[index],
    );
  }
}

class _StartProjectCard extends StatefulWidget {
  const _StartProjectCard({
    required this.title,
    this.subtitle,
    required this.icon,
    required this.onPressed,
    this.onLongPress,
    this.onAction,
    required this.preview,
  });

  final String title;
  final String? subtitle;
  final IconData icon;
  final VoidCallback? onPressed;
  final VoidCallback? onLongPress;
  final VoidCallback? onAction;
  final Widget preview;

  @override
  State<_StartProjectCard> createState() => _StartProjectCardState();
}

class _StartProjectCardState extends State<_StartProjectCard> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    final defaultBorderSide =
        isDark ? ArvelaBorders.sideDark : ArvelaBorders.sideLight;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          borderRadius: ArvelaRadius.borderLg,
          boxShadow: _isHovered ? ArvelaShadows.elevated : ArvelaShadows.subtle,
        ),
        child: Card(
          clipBehavior: Clip.antiAlias,
          margin: EdgeInsets.zero,
          elevation: 0,
          color: colors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: ArvelaRadius.borderLg,
            side: _isHovered ? ArvelaBorders.sideSelect : defaultBorderSide,
          ),
          child: InkWell(
            onTap: widget.onPressed,
            onLongPress: widget.onLongPress,
            borderRadius: ArvelaRadius.borderLg,
            child: Column(
              children: <Widget>[
                Expanded(
                  child: SizedBox(
                    width: double.infinity,
                    child: RepaintBoundary(child: widget.preview),
                  ),
                ),
                Divider(
                  height: 1.0,
                  thickness: 1.0,
                  color: isDark
                      ? ArvelaColors.borderDark
                      : ArvelaColors.borderLight,
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 8, 4, 8),
                  child: Row(
                    children: <Widget>[
                      Icon(
                        widget.icon,
                        size: 16,
                        color: _isHovered
                            ? ArvelaColors.bimSelect
                            : colors.primary,
                      ),
                      ArvelaSpacing.hGapSm,
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              widget.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                fontWeight: FontWeight.w600,
                                height: 1.15,
                              ),
                            ),
                            if (widget.subtitle != null) ...<Widget>[
                              ArvelaSpacing.vGapXxs,
                              Text(
                                widget.subtitle!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: ArvelaTypography.dimensionBadge.copyWith(
                                  color: colors.onSurfaceVariant,
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      if (widget.onAction != null)
                        IconButton(
                          iconSize: 16,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 26,
                            minHeight: 26,
                          ),
                          tooltip: 'Card options',
                          icon: Icon(
                            Icons.more_vert,
                            color: colors.onSurfaceVariant
                                .withValues(alpha: 0.75),
                          ),
                          onPressed: widget.onAction,
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SavedProjectCard extends StatelessWidget {
  const _SavedProjectCard({
    required this.entry,
    this.projectPreview,
    required this.onPressed,
    this.onDelete,
  });

  final SavedProjectSummary entry;
  final StartScreenProjectPreview? projectPreview;
  final VoidCallback? onPressed;
  final VoidCallback? onDelete;

  String _formatTime(DateTime date) {
    final now = DateTime.now();
    final diff = now.difference(date);
    if (diff.inMinutes < 1) return 'Hozirgina';
    if (diff.inHours < 1) return '${diff.inMinutes} daq oldin';
    if (diff.inDays < 1) return '${diff.inHours} soat oldin';
    if (diff.inDays < 7) return '${diff.inDays} kun oldin';
    return '${date.day}.${date.month.toString().padLeft(2, '0')}.${date.year}';
  }

  String _formatSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final savedPreview = projectPreview;
    final hasSavedImage =
        savedPreview != null && savedPreview.imageBytes.isNotEmpty;

    return _StartProjectCard(
      title: entry.name,
      subtitle:
          '${_formatTime(entry.modifiedAt)} · ${_formatSize(entry.fileSizeBytes)}',
      icon: Icons.business_center_outlined,
      onPressed: onPressed,
      onAction: onDelete == null
          ? null
          : () async {
              final confirm = await showDialog<bool>(
                context: context,
                builder: (ctx) => AlertDialog(
                  shape: ArvelaRadius.shapeXl,
                  title: const Text('Loyihani o‘chirish?'),
                  content: Text(
                    '“${entry.name}” loyihasi xotiradan butunlay o‘chiriladi.',
                  ),
                  actions: <Widget>[
                    TextButton(
                      style: TextButton.styleFrom(shape: ArvelaRadius.shapeMd),
                      onPressed: () => Navigator.of(ctx).pop(false),
                      child: const Text('Bekor qilish'),
                    ),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: ArvelaColors.danger,
                        foregroundColor: ArvelaColors.white,
                        shape: ArvelaRadius.shapeMd,
                      ),
                      onPressed: () => Navigator.of(ctx).pop(true),
                      child: const Text('O‘chirish'),
                    ),
                  ],
                ),
              );
              if (confirm == true) {
                onDelete?.call();
              }
            },
      preview: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 240),
            child: hasSavedImage
                ? Image.memory(
                    Uint8List.fromList(savedPreview.imageBytes),
                    key: ValueKey<String>(
                      'saved_${entry.id}_${savedPreview.capturedAt.millisecondsSinceEpoch}',
                    ),
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    filterQuality: FilterQuality.low,
                    cacheWidth: 640,
                    cacheHeight: 360,
                    errorBuilder: (_, __, ___) =>
                        _fallbackSavedPreview(theme, colors),
                  )
                : KeyedSubtree(
                    key: ValueKey<String>('saved_fallback_${entry.id}'),
                    child: _fallbackSavedPreview(theme, colors),
                  ),
          ),
          Positioned(
            bottom: 6,
            left: 6,
            child: _ViewportCameraBadge(
              label: savedPreview?.viewLabel ?? 'Saqlangan model',
              isSaved: true,
            ),
          ),
        ],
      ),
    );
  }

  Widget _fallbackSavedPreview(ThemeData theme, ColorScheme colors) {
    final isDark = theme.brightness == Brightness.dark;
    return CustomPaint(
      painter: _TemplatePreviewPainter(
        template: ProjectTemplate.professionalHouse,
        primary: colors.primary,
        secondary: colors.tertiary,
        surface: isDark
            ? ArvelaColors.surfaceDarkContainer
            : ArvelaColors.slate100,
      ),
      child: const SizedBox.expand(),
    );
  }
}

class _RecoveryBanner extends StatelessWidget {
  const _RecoveryBanner({
    required this.entry,
    required this.busy,
    required this.onRecover,
    required this.onDismiss,
  });

  final ProjectRecoverySummary entry;
  final bool busy;
  final VoidCallback? onRecover;
  final VoidCallback? onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
      decoration: BoxDecoration(
        color: isDark
            ? ArvelaColors.surfaceDarkContainer
            : colors.primaryContainer.withValues(alpha: 0.25),
        borderRadius: ArvelaRadius.borderLg,
        border: Border.fromBorderSide(
          isDark ? ArvelaBorders.sideDark : ArvelaBorders.sideLight,
        ),
        boxShadow: ArvelaShadows.subtle,
      ),
      child: Row(
        children: <Widget>[
          Icon(Icons.restore_outlined, size: 20, color: colors.primary),
          ArvelaSpacing.hGapMd,
          Expanded(
            child: Text(
              'Unsaved recovery available · ${entry.projectName}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          TextButton(
            onPressed: busy ? null : onDismiss,
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 34),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              shape: ArvelaRadius.shapeMd,
            ),
            child: const Text('Dismiss'),
          ),
          ArvelaSpacing.hGapXs,
          FilledButton.tonal(
            onPressed: busy ? null : onRecover,
            style: FilledButton.styleFrom(
              minimumSize: const Size(0, 34),
              padding: const EdgeInsets.symmetric(horizontal: 14),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              shape: ArvelaRadius.shapeMd,
            ),
            child: const Text('Recover'),
          ),
        ],
      ),
    );
  }
}

class _StartError extends StatelessWidget {
  const _StartError({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: ArvelaSpacing.paddingBase,
      decoration: BoxDecoration(
        color: ArvelaColors.dangerContainer,
        borderRadius: ArvelaRadius.borderLg,
        border: Border.all(
          color: ArvelaColors.danger.withValues(alpha: 0.3),
        ),
      ),
      child: Text(
        message,
        style: const TextStyle(
          color: ArvelaColors.onDangerContainer,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }
}

class _ViewportCameraBadge extends StatelessWidget {
  const _ViewportCameraBadge({
    required this.label,
    required this.isSaved,
  });

  final String label;
  final bool isSaved;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isOrthographic = isSaved &&
        (label.contains('Level') ||
            label.contains('Floor') ||
            label.contains('Plan'));

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: (isDark ? ArvelaColors.slate950 : ArvelaColors.slate900)
            .withValues(alpha: 0.78),
        borderRadius: ArvelaRadius.borderXs,
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.18),
          width: 0.8,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(
            isOrthographic ? Icons.grid_on_outlined : Icons.videocam_outlined,
            size: 11,
            color: isSaved
                ? ArvelaColors.accentDark
                : Colors.white.withValues(alpha: 0.95),
          ),
          ArvelaSpacing.hGapXs,
          Text(
            label,
            style: ArvelaTypography.dimensionBadge.copyWith(
              fontSize: 9.5,
              fontWeight: FontWeight.w600,
              color: Colors.white,
              letterSpacing: 0.2,
            ),
          ),
        ],
      ),
    );
  }
}
