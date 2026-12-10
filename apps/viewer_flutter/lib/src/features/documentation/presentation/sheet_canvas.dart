import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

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
    this.onOpenView,
  });

  final SheetWorkspaceController controller;
  final RenderScene fallbackScene;
  final Map<String, RenderScene> resolvedScenes;
  final SheetViewDropCallback onPlaceView;
  final VoidCallback onClose;
  final VoidCallback onOpenPdf;
  final ValueChanged<SheetViewReference>? onOpenView;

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
          color: const Color(0xFF1E293B),
          child: Column(
            children: <Widget>[
              RepaintBoundary(
                child: _SheetContextBar(
                  sheet: sheet,
                  controller: controller,
                  onClose: onClose,
                  onOpenPdf: onOpenPdf,
                  onAddView: showAddView,
                  onEditSheet: showEditSheet,
                ),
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
                    final aspect = sheet.aspectRatio;
                    final width = math.min(
                      availableWidth,
                      availableHeight * aspect,
                    );
                    final height = width / aspect;
                    return InteractiveViewer(
                      minScale: 0.65,
                      maxScale: 5.0,
                      boundaryMargin: const EdgeInsets.all(140),
                      child: Center(
                        child: Container(
                          width: width,
                          height: height,
                          decoration: const BoxDecoration(
                            boxShadow: <BoxShadow>[
                              BoxShadow(
                                color: Color(0x55000000),
                                blurRadius: 28,
                                offset: Offset(0, 10),
                              ),
                            ],
                          ),
                          child: _SheetPaper(
                            sheet: sheet,
                            controller: controller,
                            fallbackScene: fallbackScene,
                            resolvedScenes: resolvedScenes,
                            onPlaceView: onPlaceView,
                            onAddView: showAddView,
                            onEditSheet: showEditSheet,
                            onClose: onClose,
                            onOpenView: onOpenView,
                          ),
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
    required this.controller,
    required this.onClose,
    required this.onOpenPdf,
    required this.onAddView,
    required this.onEditSheet,
  });

  final ProjectSheet sheet;
  final SheetWorkspaceController controller;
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
            const SizedBox(width: 8),
            IconButton(
              tooltip: 'Varaqni yopish (Close)',
              onPressed: onClose,
              icon: const Icon(Icons.arrow_back),
            ),
            const SizedBox(width: 4),
            Icon(Icons.description_outlined, color: theme.colorScheme.primary),
            const SizedBox(width: 8),
            Expanded(
              child: InkWell(
                onTap: onEditSheet,
                borderRadius: BorderRadius.circular(6),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Flexible(
                            child: Text(
                              '${sheet.number} · ${sheet.title}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                          Icon(
                            Icons.edit_outlined,
                            size: 14,
                            color: theme.colorScheme.primary,
                          ),
                        ],
                      ),
                      Text(
                        '${sheet.formatLabel} · ${sheet.placements.length} view',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: const Color(0xFF64748B),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            // Paper format quick button
            ActionChip(
              visualDensity: VisualDensity.compact,
              avatar: const Icon(Icons.aspect_ratio_outlined, size: 14),
              label: Text(
                sheet.formatLabel,
                style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w600),
              ),
              onPressed: () => _showPaperFormatPicker(
                context: context,
                sheet: sheet,
                controller: controller,
              ),
            ),
            const SizedBox(width: 4),
            // Grid toggle
            IconButton(
              tooltip: 'Chizma setkasi (Grid)',
              visualDensity: VisualDensity.compact,
              icon: Icon(
                controller.showGrid ? Icons.grid_on : Icons.grid_off_outlined,
                size: 19,
                color: controller.showGrid ? theme.colorScheme.primary : null,
              ),
              onPressed: controller.toggleGrid,
            ),
            // Snap toggle
            IconButton(
              tooltip: 'Setkaga bog\'lash (Snap)',
              visualDensity: VisualDensity.compact,
              icon: Icon(
                controller.snapToGrid ? Icons.grain : Icons.grain_outlined,
                size: 19,
                color: controller.snapToGrid ? theme.colorScheme.primary : null,
              ),
              onPressed: controller.toggleSnap,
            ),
            const SizedBox(width: 4),
            FilledButton.tonalIcon(
              onPressed: onAddView,
              icon: const Icon(Icons.add_to_photos_outlined, size: 18),
              label: const Text('View qo\'shish'),
            ),
            const SizedBox(width: 4),
            TextButton.icon(
              onPressed: onOpenPdf,
              icon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
              label: const Text('PDF'),
            ),
            // More actions popup
            PopupMenuButton<String>(
              tooltip: 'Varaq amallari',
              icon: const Icon(Icons.more_vert),
              onSelected: (action) {
                switch (action) {
                  case 'edit':
                    onEditSheet();
                    break;
                  case 'duplicate':
                    controller.duplicateSheet(sheet.id);
                    break;
                  case 'delete':
                    _showDeleteSheetDialog(
                      context: context,
                      sheet: sheet,
                      controller: controller,
                      onClose: onClose,
                    );
                    break;
                }
              },
              itemBuilder: (context) => const <PopupMenuEntry<String>>[
                PopupMenuItem(
                  value: 'edit',
                  child: Row(
                    children: <Widget>[
                      Icon(Icons.edit_note_outlined, size: 18),
                      SizedBox(width: 8),
                      Text('Shtamp va parametrlarni tahrirlash'),
                    ],
                  ),
                ),
                PopupMenuItem(
                  value: 'duplicate',
                  child: Row(
                    children: <Widget>[
                      Icon(Icons.copy_outlined, size: 18),
                      SizedBox(width: 8),
                      Text('Varaqdan nusxa olish (Duplicate)'),
                    ],
                  ),
                ),
                PopupMenuDivider(),
                PopupMenuItem(
                  value: 'delete',
                  child: Row(
                    children: <Widget>[
                      Icon(Icons.delete_outline, size: 18, color: Color(0xFFDC2626)),
                      SizedBox(width: 8),
                      Text('Varaqni o\'chirish', style: TextStyle(color: Color(0xFFDC2626))),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(width: 8),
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
    required this.onClose,
    this.onOpenView,
  });

  final ProjectSheet sheet;
  final SheetWorkspaceController controller;
  final RenderScene fallbackScene;
  final Map<String, RenderScene> resolvedScenes;
  final SheetViewDropCallback onPlaceView;
  final VoidCallback onAddView;
  final VoidCallback onEditSheet;
  final VoidCallback onClose;
  final ValueChanged<SheetViewReference>? onOpenView;

  @override
  State<_SheetPaper> createState() => _SheetPaperState();
}

class _SheetPaperState extends State<_SheetPaper> {
  final GlobalKey _paperKey = GlobalKey();
  bool _dragHover = false;
  String? _selectedPlacementId;
  final Map<String, RenderScene> _localSceneCache = <String, RenderScene>{};
  RenderScene? _lastFallbackScene;

  RenderScene _resolvePlacementScene(SheetViewportPlacement placement) {
    final cached = widget.resolvedScenes[placement.view.id];
    if (cached != null) return cached;
    if (widget.fallbackScene != _lastFallbackScene) {
      _localSceneCache.clear();
      _lastFallbackScene = widget.fallbackScene;
    }
    return _localSceneCache.putIfAbsent(
      placement.view.id,
      () => _sceneForReference(widget.fallbackScene, placement.view),
    );
  }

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
            return GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: () {
                if (_selectedPlacementId != null) {
                  setState(() => _selectedPlacementId = null);
                }
              },
              child: Material(
                color: Colors.white,
                elevation: 0,
                child: Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  // Grid overlay wrapped in RepaintBoundary for lag-free paper dragging
                  if (widget.controller.showGrid)
                    const Positioned.fill(
                      child: RepaintBoundary(
                        child: IgnorePointer(
                          child: CustomPaint(
                            painter: _SheetGridPainter(),
                          ),
                        ),
                      ),
                    ),
                  // Revit-style architectural drawing margin frame
                  Positioned.fill(
                    left: 10,
                    top: 10,
                    right: 10,
                    bottom: 10,
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          border: Border.all(
                            color: _dragHover
                                ? Theme.of(context).colorScheme.primary
                                : const Color(0xFF111827),
                            width: _dragHover ? 3 : 1.4,
                          ),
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
                  // General Notes card on sheet
                  if (widget.sheet.generalNotes.isNotEmpty)
                    Positioned(
                      left: 14,
                      bottom: 70,
                      child: Container(
                        constraints: const BoxConstraints(maxWidth: 240, maxHeight: 110),
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          border: Border.all(color: const Color(0xFF1E293B), width: 1.0),
                          boxShadow: const <BoxShadow>[
                            BoxShadow(color: Color(0x12000000), blurRadius: 4, offset: Offset(0, 1)),
                          ],
                        ),
                        child: SingleChildScrollView(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              const Text(
                                'UMUMIY QAYDLAR',
                                style: TextStyle(
                                  fontSize: 8.5,
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFF0F172A),
                                  letterSpacing: 0.5,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                widget.sheet.generalNotes,
                                style: const TextStyle(
                                  fontSize: 8,
                                  color: Color(0xFF334155),
                                  height: 1.25,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  _SheetTitleBlock(
                    sheet: widget.sheet,
                    onTap: widget.onEditSheet,
                  ),
                ],
              ),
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
    final scene = _resolvePlacementScene(placement);
    final paperPixelsPerMm = paperSize.width / widget.sheet.widthMm;
    return Positioned(
      key: ValueKey(placement.id),
      left: placement.left * paperSize.width,
      top: placement.top * paperSize.height,
      width: placement.width * paperSize.width,
      height: placement.height * paperSize.height,
      child: RepaintBoundary(
        child: _PlacedSheetViewport(
          key: ValueKey('viewport-body-${placement.id}'),
          placement: placement,
          scene: scene,
          isSelected: _selectedPlacementId == placement.id,
          onSelect: () {
            if (_selectedPlacementId != placement.id) {
              setState(() => _selectedPlacementId = placement.id);
            }
          },
          paperPixelsPerMm: paperPixelsPerMm,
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
          onScaleChanged: (scale) =>
              widget.controller.updatePlacementScale(placement.id, scale),
          onAlign: (alignment) =>
              widget.controller.alignPlacement(placement.id, alignment),
          onBringToFront: () =>
              widget.controller.reorderPlacement(placement.id, bringToFront: true),
          onOpenView: widget.onOpenView != null
              ? () => widget.onOpenView!(placement.view)
              : null,
          onPanModel: (deltaX, deltaY) => widget.controller.panPlacementModel(
            placement.id,
            deltaX,
            deltaY,
          ),
          onResetPan: () => widget.controller.resetPlacementPan(placement.id),
        ),
      ),
    );
  }
}

class _SheetGridPainter extends CustomPainter {
  const _SheetGridPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final linePaint = Paint()
      ..color = const Color(0x1F0284C7)
      ..strokeWidth = 0.8;
    const stepFraction = 0.04;
    for (double x = size.width * stepFraction; x < size.width; x += size.width * stepFraction) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), linePaint);
    }
    for (double y = size.height * stepFraction; y < size.height; y += size.height * stepFraction) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), linePaint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

