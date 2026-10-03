import 'package:flutter/material.dart';

enum ImportActionChoice {
  model3D,
  cadAddToProject,
  cadOpenProject,
  imageAddToProject,
  imageOpenProject,
}

/// Tablet-optimized modal dialog / bottom sheet for importing 3D models,
/// AutoCAD drawings (DWG/DXF), and reference underlay images.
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
        builder: (ctx) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: ImportActionModal(
              hasActiveProject: hasActiveProject,
              onSelect: (choice) => Navigator.of(ctx).pop(choice),
            ),
          ),
        ),
      );
    }

    return showDialog<ImportActionChoice>(
      context: context,
      builder: (ctx) => AlertDialog(
        titlePadding: const EdgeInsets.fromLTRB(24, 20, 24, 12),
        contentPadding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: const Color(0xFF2563EB).withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Icon(
                Icons.file_download_outlined,
                color: Color(0xFF2563EB),
                size: 24,
              ),
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Model, CAD va Rasm Importi',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                  Text(
                    'Kerakli format va import turini tanlang',
                    style: TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                ],
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: 480,
          child: ImportActionModal(
            hasActiveProject: hasActiveProject,
            onSelect: (choice) => Navigator.of(ctx).pop(choice),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 1. 3D BIM & Meshes
          _buildCategoryCard(
            context,
            icon: Icons.view_in_ar_rounded,
            iconColor: const Color(0xFF2563EB),
            title: '3D BIM Model (IFC, FBX, OBJ, glTF)',
            subtitle: 'To\'liq 3D modelni ochish (Zero-loss ierarxiya va meshlar)',
            actions: [
              _ActionButton(
                label: '3D Model Ochish',
                icon: Icons.file_open_outlined,
                isPrimary: true,
                onPressed: () => onSelect(ImportActionChoice.model3D),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // 2. CAD Drawing (DWG / DXF)
          _buildCategoryCard(
            context,
            icon: Icons.architecture_rounded,
            iconColor: const Color(0xFF0D9488),
            title: 'AutoCAD Chizma (DWG, DXF)',
            subtitle: '2D/3D CAD chizmasi (qavat plani, qatlamlar va chiziqlar)',
            actions: [
              if (hasActiveProject)
                _ActionButton(
                  label: 'Joriy qavatga qo\'shish (CAD Reference)',
                  icon: Icons.add_circle_outline,
                  isPrimary: true,
                  onPressed: () => onSelect(ImportActionChoice.cadAddToProject),
                ),
              _ActionButton(
                label: hasActiveProject ? 'Yangi loyiha sifatida ochish' : 'CAD Chizmani Ochish',
                icon: Icons.file_open_outlined,
                isPrimary: !hasActiveProject,
                onPressed: () => onSelect(ImportActionChoice.cadOpenProject),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // 3. Raster Reference Image (PNG, JPG, BMP)
          _buildCategoryCard(
            context,
            icon: Icons.image_outlined,
            iconColor: const Color(0xFFD97706),
            title: 'Taglik Rasm (PNG, JPG, BMP)',
            subtitle: 'Arxitektura eskizi, qavat plani yoki xarita tagligi (Underlay)',
            actions: [
              if (hasActiveProject)
                _ActionButton(
                  label: 'Joriy qavatga qo\'shish (Taglik Underlay)',
                  icon: Icons.add_photo_alternate_outlined,
                  isPrimary: true,
                  onPressed: () => onSelect(ImportActionChoice.imageAddToProject),
                ),
              _ActionButton(
                label: hasActiveProject ? 'Yangi loyiha sifatida ochish' : 'Rasmni Ochish',
                icon: Icons.file_open_outlined,
                isPrimary: !hasActiveProject,
                onPressed: () => onSelect(ImportActionChoice.imageOpenProject),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCategoryCard(
    BuildContext context, {
    required IconData icon,
    required Color iconColor,
    required String title,
    required String subtitle,
    required List<Widget> actions,
  }) {
    final theme = Theme.of(context);
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: theme.dividerColor.withValues(alpha: 0.15)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: iconColor.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(icon, color: iconColor, size: 22),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: theme.textTheme.bodySmall?.copyWith(color: Colors.grey.shade600),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: actions,
            ),
          ],
        ),
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.label,
    required this.icon,
    required this.onPressed,
    this.isPrimary = false,
  });

  final String label;
  final IconData icon;
  final VoidCallback onPressed;
  final bool isPrimary;

  @override
  Widget build(BuildContext context) {
    if (isPrimary) {
      return FilledButton.tonalIcon(
        onPressed: onPressed,
        icon: Icon(icon, size: 16),
        label: Text(label, style: const TextStyle(fontSize: 12)),
        style: FilledButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          minimumSize: Size.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
      );
    }

    return OutlinedButton.icon(
      onPressed: onPressed,
      icon: Icon(icon, size: 16),
      label: Text(label, style: const TextStyle(fontSize: 12)),
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        minimumSize: Size.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
    );
  }
}
