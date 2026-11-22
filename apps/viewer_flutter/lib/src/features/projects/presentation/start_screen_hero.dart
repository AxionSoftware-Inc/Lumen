part of 'start_screen.dart';

class _StartHeader extends StatelessWidget {
  const _StartHeader({
    required this.busy,
    required this.onSettings,
  });

  final bool busy;
  final VoidCallback onSettings;

  void _showHelpDialog(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (context) => const _HelpDocumentationDialog(),
    );
  }

  void _showLicenseDialog(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (context) => const _LicenseStatusDialog(),
    );
  }

  void _showProfileDialog(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (context) => const _UserProfileDialog(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    return LayoutBuilder(
      builder: (context, constraints) {
        final isNarrow = constraints.maxWidth < 640;
        return Row(
          children: <Widget>[
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: <Color>[
                    Color(0xFF2563EB),
                    Color(0xFF1E3A8A),
                  ],
                ),
                borderRadius: BorderRadius.circular(8),
                boxShadow: const <BoxShadow>[
                  BoxShadow(
                    color: Color(0x331E40AF),
                    blurRadius: 8,
                    offset: Offset(0, 2),
                  ),
                ],
              ),
              child: const Center(
                child: Icon(
                  Icons.view_in_ar_rounded,
                  color: Colors.white,
                  size: 20,
                ),
              ),
            ),
            ArvelaSpacing.hGapSm,
            Text(
              ArvelaBrand.name,
              style: theme.textTheme.headlineSmall?.copyWith(
                fontFamily: ArvelaBrand.displayFontFamily,
                fontFamilyFallback: ArvelaBrand.fontFallback,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.3,
              ),
            ),
            ArvelaSpacing.hGapSm,
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
              decoration: BoxDecoration(
                color: colors.surfaceContainerHighest.withValues(alpha: 0.7),
                borderRadius: ArvelaRadius.borderSm,
                border: Border.fromBorderSide(
                  isDark ? ArvelaBorders.sideDark : ArvelaBorders.sideLight,
                ),
              ),
              child: Text(
                ArvelaBrand.releaseVersion,
                style: ArvelaTypography.dimensionBadge.copyWith(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: colors.onSurfaceVariant,
                ),
              ),
            ),
            if (!isNarrow) ...<Widget>[
              ArvelaSpacing.hGapSm,
              InkWell(
                onTap: () => _showLicenseDialog(context),
                borderRadius: ArvelaRadius.borderSm,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: isDark
                        ? ArvelaColors.proBadgeContainer.withValues(alpha: 0.15)
                        : ArvelaColors.proBadgeContainer,
                    borderRadius: ArvelaRadius.borderSm,
                    border: Border.all(
                      color: isDark
                          ? ArvelaColors.proBadgeBorder.withValues(alpha: 0.3)
                          : ArvelaColors.proBadgeBorder,
                      width: 0.8,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Container(
                        width: 6,
                        height: 6,
                        decoration: const BoxDecoration(
                          color: ArvelaColors.proBadge,
                          shape: BoxShape.circle,
                        ),
                      ),
                      ArvelaSpacing.hGapXs,
                      Text(
                        'Professional',
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: isDark ? ArvelaColors.accentDark : ArvelaColors.proBadge,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            const Spacer(),
            if (isNarrow)
              IconButton(
                tooltip: 'Documentation & Help',
                onPressed: busy ? null : () => _showHelpDialog(context),
                icon: const Icon(Icons.help_outline_rounded),
              )
            else
              OutlinedButton.icon(
                onPressed: busy ? null : () => _showHelpDialog(context),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 34),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  side: isDark ? ArvelaBorders.sideDark : ArvelaBorders.sideLight,
                  shape: ArvelaRadius.shapeMd,
                ),
                icon: const Icon(Icons.help_outline_rounded, size: 16),
                label: const Text('Help', style: TextStyle(fontSize: 13)),
              ),
            ArvelaSpacing.hGapXs,
            IconButton(
              tooltip: 'Settings',
              onPressed: busy ? null : onSettings,
              icon: const Icon(Icons.settings_outlined),
            ),
            ArvelaSpacing.hGapXs,
            Tooltip(
              message: 'Workspace Profile',
              child: InkWell(
                onTap: () => _showProfileDialog(context),
                borderRadius: BorderRadius.circular(18),
                child: CircleAvatar(
                  radius: 16,
                  backgroundColor: colors.primaryContainer,
                  child: Text(
                    'AR',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: colors.onPrimaryContainer,
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _StartHero extends StatelessWidget {
  const _StartHero({
    required this.busy,
    required this.onOpen,
    required this.onCreate,
    this.onCreateFamily,
  });

  final bool busy;
  final VoidCallback onOpen;
  final VoidCallback onCreate;
  final VoidCallback? onCreateFamily;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    return Container(
      width: double.infinity,
      padding: ArvelaSpacing.paddingBase,
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: ArvelaRadius.borderLg,
        border: Border.fromBorderSide(
          isDark ? ArvelaBorders.sideDark : ArvelaBorders.sideLight,
        ),
        boxShadow: ArvelaShadows.subtle,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final actions = Wrap(
            spacing: ArvelaSpacing.sm,
            runSpacing: ArvelaSpacing.sm,
            children: <Widget>[
              FilledButton.icon(
                onPressed: busy ? null : onCreate,
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 40),
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: ArvelaRadius.shapeMd,
                ),
                icon: const Icon(Icons.add_box_outlined, size: 18),
                label: const Text('Create project'),
              ),
              if (onCreateFamily != null)
                OutlinedButton.icon(
                  onPressed: busy ? null : onCreateFamily,
                  style: _startActionButtonStyle(colors.primary),
                  icon: const Icon(Icons.category_outlined, size: 18),
                  label: const Text('Create family'),
                ),
              OutlinedButton.icon(
                onPressed: busy ? null : onOpen,
                style: _startActionButtonStyle(
                  isDark ? ArvelaColors.borderDark : ArvelaColors.borderLight,
                ),
                icon: const Icon(Icons.folder_open_outlined, size: 18),
                label: const Text('Open project'),
              ),
            ],
          );
          final title = Text(
            'Start a project',
            style: theme.textTheme.titleLarge?.copyWith(
              fontFamily: ArvelaBrand.displayFontFamily,
              fontFamilyFallback: ArvelaBrand.fontFallback,
              fontWeight: FontWeight.w700,
              color: colors.onSurface,
            ),
          );
          if (constraints.maxWidth < 620) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[title, ArvelaSpacing.vGapMd, actions],
            );
          }
          return Row(
            children: <Widget>[
              Expanded(child: title),
              actions,
            ],
          );
        },
      ),
    );
  }
}

ButtonStyle _startActionButtonStyle(Color borderColor) {
  return OutlinedButton.styleFrom(
    minimumSize: const Size(0, 40),
    padding: const EdgeInsets.symmetric(horizontal: 16),
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    shape: ArvelaRadius.shapeMd,
    side: BorderSide(color: borderColor),
  );
}
