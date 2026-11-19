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
    return LayoutBuilder(
      builder: (context, constraints) {
        final isNarrow = constraints.maxWidth < 640;
        return Row(
          children: <Widget>[
            Text(
              ArvelaBrand.name,
              style: theme.textTheme.headlineSmall?.copyWith(
                fontFamily: ArvelaBrand.displayFontFamily,
                fontFamilyFallback: ArvelaBrand.fontFallback,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.35,
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
              decoration: BoxDecoration(
                color: colors.surfaceContainerHighest.withValues(alpha: 0.7),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: colors.outlineVariant.withValues(alpha: 0.6),
                  width: 0.8,
                ),
              ),
              child: Text(
                ArvelaBrand.releaseVersion,
                style: theme.textTheme.labelSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: colors.onSurfaceVariant,
                  letterSpacing: 0.2,
                ),
              ),
            ),
            if (!isNarrow) ...<Widget>[
              const SizedBox(width: 10),
              InkWell(
                onTap: () => _showLicenseDialog(context),
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: colors.primaryContainer.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: colors.primary.withValues(alpha: 0.3),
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
                          color: Color(0xFF2E7D32),
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 5),
                      Text(
                        'Professional',
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: colors.primary,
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
                  side: BorderSide(
                    color: colors.outlineVariant.withValues(alpha: 0.8),
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                icon: const Icon(Icons.help_outline_rounded, size: 16),
                label: const Text('Help', style: TextStyle(fontSize: 13)),
              ),
            const SizedBox(width: 6),
            IconButton(
              tooltip: 'Settings',
              onPressed: busy ? null : onSettings,
              icon: const Icon(Icons.settings_outlined),
            ),
            const SizedBox(width: 4),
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
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colors.outlineVariant.withValues(alpha: 0.9)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final actions = Wrap(
            spacing: 10,
            runSpacing: 10,
            children: <Widget>[
              FilledButton.icon(
                onPressed: busy ? null : onCreate,
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 40),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
                icon: const Icon(Icons.add_box_outlined),
                label: const Text('Create project'),
              ),
              if (onCreateFamily != null)
                OutlinedButton.icon(
                  onPressed: busy ? null : onCreateFamily,
                  style: _startActionButtonStyle(colors.primary),
                  icon: const Icon(Icons.category_outlined),
                  label: const Text('Create family'),
                ),
              OutlinedButton.icon(
                onPressed: busy ? null : onOpen,
                style: _startActionButtonStyle(colors.outline),
                icon: const Icon(Icons.folder_open_outlined),
                label: const Text('Open project'),
              ),
            ],
          );
          final title = Text(
            'Start a project',
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w700,
              color: colors.onSurface,
            ),
          );
          if (constraints.maxWidth < 620) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[title, const SizedBox(height: 14), actions],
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
    padding: const EdgeInsets.symmetric(horizontal: 14),
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
    side: BorderSide(color: borderColor.withValues(alpha: 0.8)),
  );
}
