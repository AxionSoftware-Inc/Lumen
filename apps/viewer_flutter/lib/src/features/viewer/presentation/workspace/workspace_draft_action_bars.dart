import 'package:flutter/material.dart';

import '../../../../core/presentation/design_system/arvela_brand.dart';
import '../viewport/render_scene_viewport_types.dart';

/// Shared floating action bar shell used during active viewport drafting.
class WorkspaceDraftActionBarShell extends StatelessWidget {
  const WorkspaceDraftActionBarShell({
    super.key,
    required this.icon,
    required this.statusLabel,
    required this.canConfirm,
    required this.onConfirm,
    required this.onCancel,
    this.leadingActions = const <Widget>[],
  });

  final IconData icon;
  final String statusLabel;
  final bool canConfirm;
  final VoidCallback onConfirm;
  final VoidCallback onCancel;
  final List<Widget> leadingActions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Material(
      elevation: 6,
      borderRadius: BorderRadius.circular(ArvelaRadius.sm),
      color: isDark ? ArvelaColors.slate900 : ArvelaColors.white,
      shadowColor: Colors.black.withValues(alpha: 0.35),
      child: Container(
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(ArvelaRadius.sm),
          border: Border.all(
            color: isDark ? ArvelaColors.slate700 : ArvelaColors.slate300,
            width: 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: isDark ? ArvelaColors.slate800 : ArvelaColors.slate100,
                borderRadius: BorderRadius.circular(ArvelaRadius.xs),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(
                    icon,
                    size: 16,
                    color: isDark
                        ? ArvelaColors.accentDark
                        : ArvelaColors.primary,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    statusLabel,
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: isDark
                          ? ArvelaColors.slate200
                          : ArvelaColors.slate800,
                    ),
                  ),
                ],
              ),
            ),
            ...leadingActions,
            if (canConfirm) ...<Widget>[
              const SizedBox(width: 6),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  backgroundColor: ArvelaColors.primary,
                  foregroundColor: ArvelaColors.white,
                ),
                icon: const Icon(Icons.check, size: 15),
                label: const Text(
                  'Yakunlash',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                ),
                onPressed: onConfirm,
              ),
            ],
            const SizedBox(width: 4),
            Tooltip(
              message: 'Bekor qilish (Esc)',
              child: InkWell(
                borderRadius: BorderRadius.circular(ArvelaRadius.xs),
                onTap: onCancel,
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: Icon(
                    Icons.close_rounded,
                    size: 18,
                    color: isDark
                        ? ArvelaColors.slate400
                        : ArvelaColors.slate500,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Floating action bar for floor, ceiling, and roof boundary drafting.
class SurfaceDraftActionBar extends StatelessWidget {
  const SurfaceDraftActionBar({
    super.key,
    required this.drawMode,
    required this.boundaryClosed,
    required this.pointsCount,
    required this.wallCount,
    required this.canUndo,
    required this.canClose,
    required this.canConfirm,
    required this.onUndo,
    required this.onCloseBoundary,
    required this.onConfirm,
    required this.onCancel,
  });

  final RenderSceneSurfaceDrawMode drawMode;
  final bool boundaryClosed;
  final int pointsCount;
  final int wallCount;
  final bool canUndo;
  final bool canClose;
  final bool canConfirm;
  final VoidCallback onUndo;
  final VoidCallback onCloseBoundary;
  final VoidCallback onConfirm;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final statusLabel = switch (drawMode) {
      RenderSceneSurfaceDrawMode.polyline => boundaryClosed
          ? 'Yopiq · $pointsCount nuqta'
          : 'Nuqtalar: $pointsCount',
      RenderSceneSurfaceDrawMode.pickWalls => 'Devorlar: $wallCount',
      _ => 'To‘rtburchak',
    };

    return WorkspaceDraftActionBarShell(
      icon: boundaryClosed
          ? Icons.check_circle_outline
          : Icons.polyline_outlined,
      statusLabel: statusLabel,
      canConfirm: canConfirm,
      onConfirm: onConfirm,
      onCancel: onCancel,
      leadingActions: <Widget>[
        const SizedBox(width: 6),
        Tooltip(
          message: 'Oxirgi nuqtani bekor qilish (Ctrl+Z)',
          child: InkWell(
            borderRadius: BorderRadius.circular(ArvelaRadius.xs),
            onTap: canUndo ? onUndo : null,
            child: Padding(
              padding: const EdgeInsets.all(6),
              child: Icon(
                Icons.undo_rounded,
                size: 18,
                color: canUndo
                    ? (isDark ? ArvelaColors.slate200 : ArvelaColors.slate700)
                    : (isDark ? ArvelaColors.slate600 : ArvelaColors.slate400),
              ),
            ),
          ),
        ),
        if (drawMode == RenderSceneSurfaceDrawMode.polyline &&
            !boundaryClosed) ...<Widget>[
          const SizedBox(width: 4),
          TextButton.icon(
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            icon: const Icon(Icons.polyline, size: 15),
            label: const Text('Yopish', style: TextStyle(fontSize: 12)),
            onPressed: canClose ? onCloseBoundary : null,
          ),
        ],
      ],
    );
  }
}
