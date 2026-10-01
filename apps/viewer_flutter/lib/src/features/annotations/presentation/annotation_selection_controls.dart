import 'package:flutter/material.dart';

import '../domain/annotation_store.dart';

/// Compact touch-first command bar for the currently selected view annotation.
///
/// The bar owns no document state. All mutations are callbacks into the
/// annotation command boundary so BIM geometry/native-cache history stays
/// completely independent.
class AnnotationSelectionControls extends StatelessWidget {
  const AnnotationSelectionControls({
    super.key,
    required this.visible,
    required this.kind,
    required this.moveArmed,
    required this.onMove,
    required this.onDelete,
    required this.onClear,
    this.onEditLabel,
    this.onDuplicate,
  });

  final bool visible;
  final AnnotationKind? kind;
  final bool moveArmed;
  final VoidCallback onMove;
  final VoidCallback onDelete;
  final VoidCallback onClear;
  final VoidCallback? onEditLabel;
  final VoidCallback? onDuplicate;

  String get _kindLabel => switch (kind) {
        AnnotationKind.text => 'Text',
        AnnotationKind.linearDimension => 'Dimension',
        AnnotationKind.tag => 'Tag',
        AnnotationKind.detailLine => 'Detail line',
        AnnotationKind.symbol => 'Symbol',
        AnnotationKind.leaderNote => 'Leader note',
        AnnotationKind.spotElevation => 'Spot elevation',
        AnnotationKind.revisionCloud => 'Revision cloud',
        null => 'Annotation',
      };

  IconData get _kindIcon => switch (kind) {
        AnnotationKind.text => Icons.text_fields_outlined,
        AnnotationKind.linearDimension => Icons.straighten_outlined,
        AnnotationKind.tag => Icons.label_outline,
        AnnotationKind.detailLine => Icons.timeline_outlined,
        AnnotationKind.symbol => Icons.place_outlined,
        AnnotationKind.leaderNote => Icons.arrow_outward_outlined,
        AnnotationKind.spotElevation => Icons.height_outlined,
        AnnotationKind.revisionCloud => Icons.cloud_outlined,
        null => Icons.edit_note_outlined,
      };

  @override
  Widget build(BuildContext context) {
    if (!visible) return const SizedBox.shrink();
    final colors = Theme.of(context).colorScheme;
    return Align(
      alignment: Alignment.bottomCenter,
      child: SafeArea(
        minimum: const EdgeInsets.fromLTRB(12, 12, 12, 18),
        child: Material(
          elevation: 6,
          color: colors.surface.withValues(alpha: 0.96),
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        _kindIcon,
                        size: 20,
                        color: colors.primary,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        _kindLabel,
                        style: Theme.of(context).textTheme.labelLarge?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 4),
                if (onEditLabel != null)
                  IconButton(
                    constraints:
                        const BoxConstraints(minWidth: 48, minHeight: 48),
                    tooltip: 'Edit label',
                    onPressed: onEditLabel,
                    icon: const Icon(Icons.edit_outlined),
                  ),
                if (onDuplicate != null)
                  IconButton(
                    constraints:
                        const BoxConstraints(minWidth: 48, minHeight: 48),
                    tooltip: 'Duplicate annotation',
                    onPressed: onDuplicate,
                    icon: const Icon(Icons.control_point_duplicate_outlined),
                  ),
                IconButton(
                  constraints:
                      const BoxConstraints(minWidth: 48, minHeight: 48),
                  tooltip: moveArmed
                      ? 'Cancel annotation move'
                      : 'Move annotation',
                  isSelected: moveArmed,
                  onPressed: onMove,
                  icon: Icon(
                    moveArmed ? Icons.close : Icons.open_with_outlined,
                  ),
                ),
                IconButton(
                  constraints:
                      const BoxConstraints(minWidth: 48, minHeight: 48),
                  tooltip: 'Delete annotation',
                  onPressed: onDelete,
                  icon: const Icon(Icons.delete_outline),
                ),
                IconButton(
                  constraints:
                      const BoxConstraints(minWidth: 48, minHeight: 48),
                  tooltip: 'Clear annotation selection',
                  onPressed: onClear,
                  icon: const Icon(Icons.deselect_outlined),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
