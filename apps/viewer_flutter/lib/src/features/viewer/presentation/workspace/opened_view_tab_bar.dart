import 'package:flutter/material.dart';

import '../../application/workspace/opened_view_tab.dart';

/// Revit-like persistent view strip displayed above the viewport.
///
/// This widget is intentionally side-effect free. Active-view runtime state is
/// synchronized by the application workspace store when the active tab changes,
/// never from a Flutter build method.
class OpenedViewTabBar extends StatelessWidget {
  const OpenedViewTabBar({
    super.key,
    required this.tabs,
    required this.activeTabId,
    required this.enabled,
    required this.onSelect,
    required this.onClose,
  });

  final List<OpenedViewTab> tabs;
  final String? activeTabId;
  final bool enabled;
  final ValueChanged<String> onSelect;
  final ValueChanged<String> onClose;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: SizedBox(
        height: 38,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
          itemCount: tabs.length,
          separatorBuilder: (_, __) => const SizedBox(width: 6),
          itemBuilder: (context, index) {
            final tab = tabs[index];
            final selected = tab.id == activeTabId;
            return _OpenedViewTabItem(
              tab: tab,
              selected: selected,
              enabled: enabled,
              onSelect: () => onSelect(tab.id),
              onClose: () => onClose(tab.id),
            );
          },
        ),
      ),
    );
  }
}

class _OpenedViewTabItem extends StatelessWidget {
  const _OpenedViewTabItem({
    required this.tab,
    required this.selected,
    required this.enabled,
    required this.onSelect,
    required this.onClose,
  });

  final OpenedViewTab tab;
  final bool selected;
  final bool enabled;
  final VoidCallback onSelect;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    // Translucent floating pill styling over the viewport
    final backgroundColor = selected
        ? colors.surface.withValues(alpha: 0.94)
        : colors.surface.withValues(alpha: 0.78);

    final borderColor = selected
        ? colors.primary.withValues(alpha: 0.85)
        : colors.outlineVariant.withValues(alpha: 0.45);

    final iconColor = selected
        ? colors.primary
        : colors.onSurfaceVariant.withValues(alpha: 0.85);

    final textColor = selected ? colors.onSurface : colors.onSurfaceVariant;

    return Material(
      color: backgroundColor,
      elevation: selected ? 2.5 : 1.0,
      shadowColor: Colors.black.withValues(alpha: 0.25),
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: enabled ? onSelect : null,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          constraints: const BoxConstraints(minWidth: 110, maxWidth: 220),
          padding: const EdgeInsets.only(left: 10, right: 4),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: borderColor,
              width: selected ? 1.4 : 0.8,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(
                tab.isCameraView
                    ? Icons.photo_camera_outlined
                    : _openedViewIcon(tab.kind),
                size: 16,
                color: iconColor,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  tab.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: textColor,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              InkResponse(
                radius: 12,
                onTap: enabled ? onClose : null,
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Icon(
                    Icons.close,
                    size: 14,
                    color: selected
                        ? colors.onSurfaceVariant
                        : colors.outline,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

IconData _openedViewIcon(OpenedViewKind kind) => switch (kind) {
      OpenedViewKind.threeD => Icons.view_in_ar_outlined,
      OpenedViewKind.floorPlan => Icons.grid_4x4_outlined,
      OpenedViewKind.elevation => Icons.straighten,
      OpenedViewKind.section => Icons.content_cut_outlined,
      OpenedViewKind.sheet => Icons.insert_drive_file_outlined,
      OpenedViewKind.schedule => Icons.table_chart_outlined,
    };
