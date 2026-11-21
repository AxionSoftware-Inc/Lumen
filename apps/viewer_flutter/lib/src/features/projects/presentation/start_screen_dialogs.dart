part of 'start_screen.dart';

class _HelpDocumentationDialog extends StatelessWidget {
  const _HelpDocumentationDialog();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return AlertDialog(
      title: Row(
        children: <Widget>[
          Icon(Icons.menu_book_rounded, color: colors.primary),
          ArvelaSpacing.hGapSm,
          const Expanded(child: Text('Arvela BIM Documentation')),
        ],
      ),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              _helpSection(
                title: '3D Viewport & Navigation',
                icon: Icons.threed_rotation_outlined,
                body:
                    '• 1-Finger / Left Click: Select elements or draw geometry.\n'
                    '• 2-Fingers / Right Click + Drag: Orbit and pan camera.\n'
                    '• Pinch / Scroll Wheel: Zoom in and out smoothly.\n'
                    '• ViewCube: Tap faces (Top, Front, Right) or corners to snap to standard views.',
                colors: colors,
                theme: theme,
              ),
              ArvelaSpacing.vGapMd,
              _helpSection(
                title: 'BIM Authoring Tools',
                icon: Icons.architecture_outlined,
                body:
                    '• Walls: Create exterior and interior partitions with real-time length snapping.\n'
                    '• Openings: Hosted doors and windows cut CSG voids automatically into walls.\n'
                    '• Multi-Level: Add and manage stories with independent floor plans.\n'
                    '• Families: Author custom parametric furniture and architectural components.',
                colors: colors,
                theme: theme,
              ),
              ArvelaSpacing.vGapMd,
              _helpSection(
                title: 'Projects & Auto-Recovery',
                icon: Icons.save_outlined,
                body:
                    '• Built-in Templates: Kickstart residential, tower, and campus projects.\n'
                    '• Autosave & Recovery: Work is continuously backed up locally.\n'
                    '• Formats: Native high-performance JSON format and open IFC support.',
                colors: colors,
                theme: theme,
              ),
            ],
          ),
        ),
      ),
      actions: <Widget>[
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }

  static Widget _helpSection({
    required String title,
    required IconData icon,
    required String body,
    required ColorScheme colors,
    required ThemeData theme,
  }) {
    final isDark = theme.brightness == Brightness.dark;
    return Container(
      padding: ArvelaSpacing.paddingMd,
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: ArvelaRadius.borderMd,
        border: Border.fromBorderSide(
          isDark ? ArvelaBorders.sideDark : ArvelaBorders.sideLight,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(icon, size: 18, color: colors.primary),
              ArvelaSpacing.hGapSm,
              Text(
                title,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          ArvelaSpacing.vGapXs,
          Text(
            body,
            style: theme.textTheme.bodySmall?.copyWith(
              height: 1.45,
              color: colors.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _LicenseStatusDialog extends StatelessWidget {
  const _LicenseStatusDialog();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return AlertDialog(
      title: Row(
        children: <Widget>[
          Icon(Icons.verified_outlined, color: colors.primary),
          ArvelaSpacing.hGapSm,
          const Text('License & Workspace'),
        ],
      ),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: ArvelaColors.successContainer.withValues(alpha: 0.35),
                borderRadius: ArvelaRadius.borderMd,
                border: Border.all(
                  color: ArvelaColors.success.withValues(alpha: 0.35),
                ),
              ),
              child: Row(
                children: <Widget>[
                  const Icon(
                    Icons.check_circle_rounded,
                    size: 18,
                    color: ArvelaColors.success,
                  ),
                  ArvelaSpacing.hGapSm,
                  Text(
                    'Active License — Commercial Professional',
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: ArvelaColors.onSuccessContainer,
                    ),
                  ),
                ],
              ),
            ),
            ArvelaSpacing.vGapBase,
            _infoRow(theme, 'Edition', 'Arvela Native BIM Client'),
            _infoRow(theme, 'Version', '${ArvelaBrand.releaseVersion} (Release)'),
            _infoRow(theme, 'Core Engine', 'Native C++ High-Performance CSG'),
            _infoRow(theme, 'Workspace', 'Offline-First Device Storage'),
            _infoRow(theme, 'Cloud Sync', 'Ready (Conflict-free synchronization)'),
          ],
        ),
      ),
      actions: <Widget>[
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('OK'),
        ),
      ],
    );
  }

  static Widget _infoRow(ThemeData theme, String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: <Widget>[
          Text(
            label,
            style: theme.textTheme.bodySmall?.copyWith(
              fontWeight: FontWeight.w500,
            ),
          ),
          Text(
            value,
            style: ArvelaTypography.mono.copyWith(
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _UserProfileDialog extends StatelessWidget {
  const _UserProfileDialog();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    return AlertDialog(
      title: Row(
        children: <Widget>[
          CircleAvatar(
            radius: 18,
            backgroundColor: colors.primaryContainer,
            child: Text(
              'AR',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: colors.onPrimaryContainer,
              ),
            ),
          ),
          ArvelaSpacing.hGapMd,
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text('Project Architect', style: theme.textTheme.titleMedium),
              Text(
                'architect@arvela.local',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ],
      ),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Divider(height: 1),
            ArvelaSpacing.vGapSm,
            _LicenseStatusDialog._infoRow(theme, 'Role', 'Lead Modeler / Admin'),
            _LicenseStatusDialog._infoRow(theme, 'Organization', 'Arvela Studio'),
            _LicenseStatusDialog._infoRow(theme, 'Access', 'Full Read & Write'),
            ArvelaSpacing.vGapSm,
            Container(
              padding: ArvelaSpacing.paddingSm,
              decoration: BoxDecoration(
                color: colors.surfaceContainerHighest.withValues(alpha: 0.5),
                borderRadius: ArvelaRadius.borderMd,
                border: Border.fromBorderSide(
                  isDark ? ArvelaBorders.sideDark : ArvelaBorders.sideLight,
                ),
              ),
              child: Row(
                children: <Widget>[
                  Icon(
                    Icons.cloud_done_outlined,
                    size: 16,
                    color: colors.primary,
                  ),
                  ArvelaSpacing.hGapSm,
                  Expanded(
                    child: Text(
                      'All local projects backed up to disk',
                      style: theme.textTheme.labelSmall,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}
