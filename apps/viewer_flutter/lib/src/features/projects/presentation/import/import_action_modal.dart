import 'package:flutter/material.dart';

import '../../../../core/presentation/design_system/design_system.dart';

enum ImportActionChoice {
  model3D,
  cadAddToProject,
  cadOpenProject,
  imageAddToProject,
  imageOpenProject,
}

/// Minimalist tablet-optimized modal dialog / bottom sheet for importing
/// 3D models, CAD drawings (DWG/DXF), and reference underlay images.
class ImportActionModal extends StatelessWidget {
  const ImportActionModal({
    super.key,
    required this.hasActiveProject,
    required this.onSelect,
  });

  final bool hasActiveProject;
  final ValueChanged<ImportActionChoice> onSelect;

  static Future<ImportActionChoice?> show(
    BuildContext context, {
    required bool hasActiveProject,
  }) async {
    final isCompact = MediaQuery.of(context).size.width < 600;
    if (isCompact) {
      return showModalBottomSheet<ImportActionChoice>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(ArvelaRadius.xl),
          ),
        ),
        builder: (ctx) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    'Import',
                    style: Theme.of(ctx).textTheme.titleLarge?.copyWith(
                          fontFamily: ArvelaBrand.displayFontFamily,
                          fontFamilyFallback: ArvelaBrand.fontFallback,
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                ),
                ImportActionModal(
                  hasActiveProject: hasActiveProject,
                  onSelect: (choice) => Navigator.of(ctx).pop(choice),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return showDialog<ImportActionChoice>(
      context: context,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        return AlertDialog(
          shape: ArvelaRadius.shapeXl,
          titlePadding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
          contentPadding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
          title: Row(
            children: <Widget>[
              Text(
                'Import',
                style: theme.textTheme.titleLarge?.copyWith(
                  fontFamily: ArvelaBrand.displayFontFamily,
                  fontFamilyFallback: ArvelaBrand.fontFallback,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const Spacer(),
              IconButton(
                icon: const Icon(Icons.close, size: 20),
                tooltip: 'Yopish',
                onPressed: () => Navigator.of(ctx).pop(),
              ),
            ],
          ),
          content: SizedBox(
            width: 440,
            child: ImportActionModal(
              hasActiveProject: hasActiveProject,
              onSelect: (choice) => Navigator.of(ctx).pop(choice),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _ImportCategoryRow(
            icon: Icons.view_in_ar_outlined,
            title: '3D Model',
            formats: 'IFC · FBX · OBJ · glTF',
            actions: <Widget>[
              _ActionButton(
                label: 'Ochish',
                isPrimary: true,
                onPressed: () => onSelect(ImportActionChoice.model3D),
              ),
            ],
          ),
          ArvelaSpacing.vGapSm,
          _ImportCategoryRow(
            icon: Icons.architecture_outlined,
            title: 'CAD Chizma',
            formats: 'DWG · DXF',
            actions: <Widget>[
              if (hasActiveProject)
                _ActionButton(
                  label: 'Qavatga qo‘shish',
                  isPrimary: true,
                  onPressed: () => onSelect(ImportActionChoice.cadAddToProject),
                ),
              _ActionButton(
                label: hasActiveProject ? 'Yangi loyiha' : 'Ochish',
                isPrimary: !hasActiveProject,
                onPressed: () => onSelect(ImportActionChoice.cadOpenProject),
              ),
            ],
          ),
          ArvelaSpacing.vGapSm,
          _ImportCategoryRow(
            icon: Icons.image_outlined,
            title: 'Taglik rasm',
            formats: 'PNG · JPG · BMP',
            actions: <Widget>[
              if (hasActiveProject)
                _ActionButton(
                  label: 'Taglik qo‘shish',
                  isPrimary: true,
                  onPressed: () =>
                      onSelect(ImportActionChoice.imageAddToProject),
                ),
              _ActionButton(
                label: hasActiveProject ? 'Yangi loyiha' : 'Ochish',
                isPrimary: !hasActiveProject,
                onPressed: () => onSelect(ImportActionChoice.imageOpenProject),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ImportCategoryRow extends StatelessWidget {
  const _ImportCategoryRow({
    required this.icon,
    required this.title,
    required this.formats,
    required this.actions,
  });

  final IconData icon;
  final String title;
  final String formats;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: ArvelaRadius.borderLg,
        border: Border.all(color: colors.outline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(icon, size: 19, color: colors.primary),
              ArvelaSpacing.hGapSm,
              Expanded(
                child: Text(
                  title,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: colors.onSurface,
                  ),
                ),
              ),
              Text(
                formats,
                style: ArvelaTypography.dimensionBadge.copyWith(
                  fontSize: 10.5,
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
          ArvelaSpacing.vGapSm,
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: actions,
          ),
        ],
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.label,
    required this.onPressed,
    this.isPrimary = false,
  });

  final String label;
  final VoidCallback onPressed;
  final bool isPrimary;

  @override
  Widget build(BuildContext context) {
    if (isPrimary) {
      return FilledButton.tonal(
        onPressed: onPressed,
        style: FilledButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          minimumSize: Size.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          shape: ArvelaRadius.shapeMd,
        ),
        child: Text(label, style: const TextStyle(fontSize: 12.5)),
      );
    }

    return OutlinedButton(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        minimumSize: Size.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: ArvelaRadius.shapeMd,
      ),
      child: Text(label, style: const TextStyle(fontSize: 12.5)),
    );
  }
}
