import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/application/render_scene/render_scene_models.dart';
import '../../projects/presentation/browser/project_browser_views.dart';
import '../../schedules/application/schedule_table_data.dart';
import '../../schedules/domain/project_schedule_kind.dart';
import '../../viewer/application/workspace/view_workspace_store.dart';
import '../../viewer/presentation/viewport/render_scene_viewport_painter.dart';
import '../../viewer/presentation/viewport/render_scene_viewport_planar.dart';
import '../../viewer/presentation/viewport/render_scene_viewport_types.dart';
import '../application/document_models.dart';
import 'sheet_workspace_controller.dart';

part 'sheet_canvas_dialogs.dart';
part 'sheet_canvas_viewport_widgets.dart';
part 'sheet_canvas_title_block.dart';

typedef SheetViewDropCallback = Future<bool> Function(
  SheetViewReference view,
  double normalizedX,
  double normalizedY,
);

/// Main-workspace A3 canvas used while composing documentation sheets.
class SheetCanvas extends StatelessWidget {
  const SheetCanvas({
    super.key,
    required this.controller,
    required this.fallbackScene,
    required this.resolvedScenes,
    required this.onPlaceView,
    required this.onClose,
    required this.onOpenPdf,
  });

  final SheetWorkspaceController controller;
  final RenderScene fallbackScene;
  final Map<String, RenderScene> resolvedScenes;
  final SheetViewDropCallback onPlaceView;
  final VoidCallback onClose;
  final VoidCallback onOpenPdf;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final sheet = controller.activeSheet;
        if (sheet == null) return const SizedBox.shrink();

        void showAddView() {
          _showAddViewModal(
            context: context,
            sheet: sheet,
            scene: fallbackScene,
            controller: controller,
            onPlaceView: onPlaceView,
          );
        }

        void showEditSheet() {
          _showEditSheetDialog(
            context: context,
            sheet: sheet,
            controller: controller,
          );
        }

        return ColoredBox(
          color: const Color(0xFFE8ECEA),
          child: Column(
            children: <Widget>[
              _SheetContextBar(
                sheet: sheet,
                onClose: onClose,
                onOpenPdf: onOpenPdf,
                onAddView: showAddView,
                onEditSheet: showEditSheet,
              ),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    const outerPadding = 28.0;
                    final availableWidth =
                        math.max(1.0, constraints.maxWidth - outerPadding * 2);
                    final availableHeight = math.max(
                      1.0,
                      constraints.maxHeight - outerPadding * 2,
                    );
                    const aspect = 420 / 297;
                    final width = math.min(
                      availableWidth,
                      availableHeight * aspect,
                    );
                    final height = width / aspect;
                    return Center(
                      child: SizedBox(
                        width: width,
                        height: height,
                        child: _SheetPaper(
                          sheet: sheet,
                          controller: controller,
                          fallbackScene: fallbackScene,
                          resolvedScenes: resolvedScenes,
                          onPlaceView: onPlaceView,
                          onAddView: showAddView,
                          onEditSheet: showEditSheet,
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _SheetContextBar extends StatelessWidget {
  const _SheetContextBar({
    required this.sheet,
    required this.onClose,
    required this.onOpenPdf,
    required this.onAddView,
    required this.onEditSheet,
  });

  final ProjectSheet sheet;
  final VoidCallback onClose;
  final VoidCallback onOpenPdf;
  final VoidCallback onAddView;
  final VoidCallback onEditSheet;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surface,
      elevation: 1,
      child: SizedBox(
        height: 54,
        child: Row(
          children: <Widget>[
            const SizedBox(width: 12),
            IconButton(
              tooltip: 'Close sheet',
              onPressed: onClose,
              icon: const Icon(Icons.arrow_back),
            ),
            const SizedBox(width: 4),
            Icon(Icons.description_outlined, color: theme.colorScheme.primary),
            const SizedBox(width: 10),
            Expanded(
              child: InkWell(
                onTap: onEditSheet,
                borderRadius: BorderRadius.circular(6),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Text(
                            '${sheet.number} · ${sheet.title}',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Icon(
                            Icons.edit_outlined,
                            size: 14,
                            color: theme.colorScheme.primary,
                          ),
                        ],
                      ),
                      Text(
                        'Teginib tahrirlang yoki View qo\'shing (A3 landscape)',
                        style: theme.textTheme.labelSmall,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            FilledButton.tonalIcon(
              onPressed: onAddView,
              icon: const Icon(Icons.add_to_photos_outlined, size: 18),
              label: const Text('View qo\'shish'),
            ),
            const SizedBox(width: 8),
            TextButton.icon(
              onPressed: onOpenPdf,
              icon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
              label: const Text('PDF'),
            ),
            const SizedBox(width: 12),
          ],
        ),
      ),
    );
  }
}

List<SheetViewReference> _buildAvailableViews(RenderScene scene) {
  final views = <SheetViewReference>[
    SheetViewReference(
      id: ViewWorkspaceStore.threeDViewId,
      label: '3D Ko\'rinish',
      kind: SheetViewKind.threeD,
      projectionMode: RenderSceneProjectionMode.isometric,
    ),
  ];

  for (final level in scene.levels) {
    views.add(
      SheetViewReference(
        id: ViewWorkspaceStore.floorPlanId(level.levelId),
        label: '${level.name} plan',
        kind: SheetViewKind.floorPlan,
        projectionMode: RenderSceneProjectionMode.topDown,
        levelId: level.levelId,
      ),
    );
  }

  for (final mode in <RenderSceneProjectionMode>[
    RenderSceneProjectionMode.northElevation,
    RenderSceneProjectionMode.southElevation,
    RenderSceneProjectionMode.eastElevation,
    RenderSceneProjectionMode.westElevation,
  ]) {
    views.add(
      SheetViewReference(
        id: 'elevation-${mode.name}',
        label: '${mode.shortLabel} Elevation',
        kind: SheetViewKind.elevation,
        projectionMode: mode,
      ),
    );
  }

  for (final section in projectBrowserSections(scene)) {
    views.add(
      SheetViewReference(
        id: 'section-${section.name}',
        label: section.name,
        kind: SheetViewKind.section,
        projectionMode: projectionModeForSection(section),
        section: section,
      ),
    );
  }

  for (final kind in ProjectScheduleKind.values) {
    views.add(
      SheetViewReference(
        id: 'schedule-${kind.name}',
        label: switch (kind) {
          ProjectScheduleKind.rooms => 'Xonalar eksplikatsiyasi (Rooms)',
          ProjectScheduleKind.quantities => 'Hajmlar vedomosti (Quantities)',
          ProjectScheduleKind.doors => 'Eshiklar vedomosti (Doors)',
          ProjectScheduleKind.windows => 'Oynalar vedomosti (Windows)',
          ProjectScheduleKind.walls => 'Devorlar vedomosti (Walls)',
        },
        kind: SheetViewKind.schedule,
        scheduleKind: kind,
      ),
    );
  }

  return views;
}


class _SheetPaper extends StatefulWidget {
  const _SheetPaper({
    required this.sheet,
    required this.controller,
    required this.fallbackScene,
    required this.resolvedScenes,
    required this.onPlaceView,
    required this.onAddView,
    required this.onEditSheet,
  });

  final ProjectSheet sheet;
  final SheetWorkspaceController controller;
  final RenderScene fallbackScene;
  final Map<String, RenderScene> resolvedScenes;
  final SheetViewDropCallback onPlaceView;
  final VoidCallback onAddView;
  final VoidCallback onEditSheet;

  @override
  State<_SheetPaper> createState() => _SheetPaperState();
}

class _SheetPaperState extends State<_SheetPaper> {
  final GlobalKey _paperKey = GlobalKey();
  bool _dragHover = false;

  Future<void> _acceptDrop(
      DragTargetDetails<SheetViewReference> details) async {
    final box = _paperKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final local = box.globalToLocal(details.offset);
    final accepted = await widget.onPlaceView(
      details.data,
      (local.dx / box.size.width).clamp(0.0, 1.0),
      (local.dy / box.size.height).clamp(0.0, 1.0),
    );
    if (!mounted || accepted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('${details.data.label} bu sheetda allaqachon bor.'),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final paperSize = constraints.biggest;
        return DragTarget<SheetViewReference>(
          key: _paperKey,
          onWillAcceptWithDetails: (_) {
            setState(() => _dragHover = true);
            return true;
          },
          onLeave: (_) => setState(() => _dragHover = false),
          onAcceptWithDetails: (details) {
            setState(() => _dragHover = false);
            unawaited(_acceptDrop(details));
          },
          builder: (context, candidates, rejected) {
            return Material(
              color: Colors.white,
              elevation: 8,
              shadowColor: Colors.black26,
              child: Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border.all(
                          color: _dragHover
                              ? Theme.of(context).colorScheme.primary
                              : const Color(0xFF111827),
                          width: _dragHover ? 3 : 1,
                        ),
                      ),
                    ),
                  ),
                  if (widget.sheet.placements.isEmpty)
                    Center(
                      child: _EmptySheetHint(
                        active: _dragHover,
                        onAddView: widget.onAddView,
                      ),
                    ),
                  for (final placement in widget.sheet.placements)
                    _buildPlacement(placement, paperSize),
                  _SheetTitleBlock(
                    sheet: widget.sheet,
                    onTap: widget.onEditSheet,
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildPlacement(
    SheetViewportPlacement placement,
    Size paperSize,
  ) {
    final scene = widget.resolvedScenes[placement.view.id] ??
        _sceneForReference(widget.fallbackScene, placement.view);
    return Positioned(
      left: placement.left * paperSize.width,
      top: placement.top * paperSize.height,
      width: placement.width * paperSize.width,
      height: placement.height * paperSize.height,
      child: _PlacedSheetViewport(
        placement: placement,
        scene: scene,
        onMove: (delta) => widget.controller.movePlacement(
          placement.id,
          delta.dx / paperSize.width,
          delta.dy / paperSize.height,
        ),
        onResize: (delta) => widget.controller.resizePlacement(
          placement.id,
          delta.dx / paperSize.width,
          delta.dy / paperSize.height,
        ),
        onRemove: () => widget.controller.removePlacement(placement.id),
        onPreset: (preset) =>
            widget.controller.applyPlacementPreset(placement.id, preset),
      ),
    );
  }
}

