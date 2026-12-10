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
              width: 28,
              height: 28,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: isDark
                    ? ArvelaColors.hankoAccent.withValues(alpha: 0.14)
                    : ArvelaColors.hankoContainer,
                borderRadius: ArvelaRadius.borderXs,
                border: Border.all(
                  color: ArvelaColors.hankoAccent.withValues(alpha: 0.7),
                  width: 1.1,
                ),
              ),
              child: Text(
                ArvelaBrand.japaneseMark,
                style: TextStyle(
                  fontFamily: ArvelaBrand.displayFontFamily,
                  fontFamilyFallback: ArvelaBrand.fontFallback,
                  color: ArvelaColors.hankoAccent,
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  height: 1.0,
                ),
              ),
            ),
            ArvelaSpacing.hGapSm,
            Text(
              ArvelaBrand.name,
              style: TextStyle(
                fontFamily: ArvelaBrand.displayFontFamily,
                fontFamilyFallback: ArvelaBrand.fontFallback,
                color: colors.onSurface,
                fontSize: 25,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.4,
                height: 1.05,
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
            ValueListenableBuilder<GoogleSignInAccount?>(
              valueListenable: GoogleAuthService.instance.currentUser,
              builder: (context, user, _) {
                final photoUrl = user?.photoUrl;
                final initials = GoogleAuthService.initialsFor(user);
                return Tooltip(
                  message: user == null
                      ? 'Sign in with Google'
                      : (user.displayName ?? user.email),
                  child: InkWell(
                    onTap: () => _showProfileDialog(context),
                    borderRadius: BorderRadius.circular(18),
                    child: CircleAvatar(
                      radius: 16,
                      backgroundColor: colors.primaryContainer,
                      backgroundImage: (photoUrl != null && photoUrl.isNotEmpty)
                          ? NetworkImage(photoUrl)
                          : null,
                      child: (photoUrl == null || photoUrl.isEmpty)
                          ? Text(
                              initials,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: colors.onPrimaryContainer,
                              ),
                            )
                          : null,
                    ),
                  ),
                );
              },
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
    this.onOpenGoogleDrive,
  });

  final bool busy;
  final VoidCallback onOpen;
  final VoidCallback onCreate;
  final VoidCallback? onCreateFamily;
  final VoidCallback? onOpenGoogleDrive;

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
              if (onOpenGoogleDrive != null)
                OutlinedButton.icon(
                  onPressed: busy ? null : onOpenGoogleDrive,
                  style: _startActionButtonStyle(
                    isDark ? ArvelaColors.borderDark : ArvelaColors.borderLight,
                  ),
                  icon: const Icon(Icons.add_to_drive_rounded, size: 18),
                  label: const Text('Google Drive'),
                ),
            ],
          );
          final title = Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              Container(
                width: 3,
                height: 36,
                decoration: BoxDecoration(
                  color: ArvelaColors.hankoAccent.withValues(alpha: 0.85),
                  borderRadius: ArvelaRadius.borderFull,
                ),
              ),
              ArvelaSpacing.hGapMd,
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      'Start a project',
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontFamily: ArvelaBrand.displayFontFamily,
                        fontFamilyFallback: ArvelaBrand.fontFallback,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.2,
                        color: colors.onSurface,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Architectural BIM authoring · 2D & 3D studio',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                        letterSpacing: 0.1,
                      ),
                    ),
                  ],
                ),
              ),
            ],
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
              ArvelaSpacing.hGapBase,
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
