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

Future<void> _showAddViewModal({
  required BuildContext context,
  required ProjectSheet sheet,
  required RenderScene scene,
  required SheetWorkspaceController controller,
  required SheetViewDropCallback onPlaceView,
}) async {
  final available = _buildAvailableViews(scene);
  final placedIds = sheet.placements.map((p) => p.view.id).toSet();
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (sheetContext) {
      final theme = Theme.of(sheetContext);
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Icon(Icons.add_to_photos_outlined, color: theme.colorScheme.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Varaqqa View joylashtirish',
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.of(sheetContext).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              const Text(
                'Quyidagi ko\'rinishlardan birini tanlang. U avtomatik varaqdagi bo\'sh o\'ringa joylashtiriladi.',
                style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
              ),
              const SizedBox(height: 12),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: available.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final view = available[index];
                    final isPlaced = placedIds.contains(view.id);
                    final icon = switch (view.kind) {
                      SheetViewKind.threeD => Icons.view_in_ar_outlined,
                      SheetViewKind.floorPlan => Icons.grid_4x4_outlined,
                      SheetViewKind.elevation => Icons.stacked_line_chart_outlined,
                      SheetViewKind.section => Icons.view_column_outlined,
                      SheetViewKind.schedule => Icons.table_chart_outlined,
                    };
                    return ListTile(
                      leading: Icon(icon, color: isPlaced ? Colors.grey : theme.colorScheme.primary),
                      title: Text(view.label, style: TextStyle(fontWeight: isPlaced ? FontWeight.normal : FontWeight.w600)),
                      subtitle: Text(
                        switch (view.kind) {
                          SheetViewKind.threeD => '3D Aksonometriya / Izometriya',
                          SheetViewKind.floorPlan => 'Qavat rejasi (Top-down plan)',
                          SheetViewKind.elevation => 'Fasad ko\'rinishi',
                          SheetViewKind.section => 'Arxitekturaviy qirqim',
                          SheetViewKind.schedule => 'BIM Vedomost va spetsifikatsiya jadvali',
                        },
                        style: const TextStyle(fontSize: 11),
                      ),
                      trailing: isPlaced
                          ? const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Icon(Icons.check_circle, size: 16, color: Color(0xFF10B981)),
                                SizedBox(width: 4),
                                Text('Joylashtirilgan', style: TextStyle(fontSize: 11, color: Color(0xFF10B981))),
                              ],
                            )
                          : FilledButton.tonal(
                              onPressed: () {
                                Navigator.of(sheetContext).pop();
                                final slot = controller.calculateOptimalPlacementSlot();
                                unawaited(onPlaceView(view, slot.$1, slot.$2));
                              },
                              child: const Text('Qo\'shish'),
                            ),
                      onTap: isPlaced
                          ? null
                          : () {
                              Navigator.of(sheetContext).pop();
                              final slot = controller.calculateOptimalPlacementSlot();
                              unawaited(onPlaceView(view, slot.$1, slot.$2));
                            },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

Future<void> _showEditSheetDialog({
  required BuildContext context,
  required ProjectSheet sheet,
  required SheetWorkspaceController controller,
}) async {
  final titleController = TextEditingController(text: sheet.title);
  final numberController = TextEditingController(text: sheet.number);
  final updated = await showDialog<bool>(
    context: context,
    builder: (dialogContext) {
      return AlertDialog(
        title: const Row(
          children: <Widget>[
            Icon(Icons.description_outlined),
            SizedBox(width: 8),
            Text('Varaq ma\'lumotlari'),
          ],
        ),
        content: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              TextField(
                controller: titleController,
                decoration: const InputDecoration(
                  labelText: 'Varaq nomi (Title)',
                  border: OutlineInputBorder(),
                ),
                autofocus: true,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: numberController,
                decoration: const InputDecoration(
                  labelText: 'Varaq raqami (Number)',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Bekor qilish'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Saqlash'),
          ),
        ],
      );
    },
  );
  if (updated == true) {
    controller.updateSheetMetadata(
      sheet.id,
      title: titleController.text.trim(),
      number: numberController.text.trim(),
    );
  }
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

class _EmptySheetHint extends StatelessWidget {
  const _EmptySheetHint({
    required this.active,
    this.onAddView,
  });

  final bool active;
  final VoidCallback? onAddView;

  @override
  Widget build(BuildContext context) {
    final color = active
        ? Theme.of(context).colorScheme.primary
        : const Color(0xFF64748B);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.06),
        border: Border.all(color: color, style: BorderStyle.solid),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(Icons.drag_indicator, color: color, size: 30),
          const SizedBox(height: 8),
          Text(
            active ? 'Release here' : 'Sheet is empty',
            style: TextStyle(color: color, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 4),
          Text(
            'Long-press a Floor Plan or Section in the browser\nand drag it onto this sheet.',
            textAlign: TextAlign.center,
            style: TextStyle(color: color, fontSize: 11),
          ),
          if (onAddView != null) ...<Widget>[
            const SizedBox(height: 12),
            FilledButton.tonalIcon(
              onPressed: onAddView,
              icon: const Icon(Icons.add_to_photos_outlined, size: 18),
              label: const Text('View tanlash va qo\'shish'),
            ),
          ],
        ],
      ),
    );
  }
}

class _PlacedSheetViewport extends StatelessWidget {
  const _PlacedSheetViewport({
    required this.placement,
    required this.scene,
    required this.onMove,
    required this.onResize,
    required this.onRemove,
    required this.onPreset,
  });

  final SheetViewportPlacement placement;
  final RenderScene scene;
  final ValueChanged<Offset> onMove;
  final ValueChanged<Offset> onResize;
  final VoidCallback onRemove;
  final ValueChanged<SheetViewportLayoutPreset> onPreset;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: const Color(0xFF94A3B8), width: 1.2),
        boxShadow: const <BoxShadow>[
          BoxShadow(
            color: Color(0x14000000),
            blurRadius: 4,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Stack(
        fit: StackFit.expand,
        clipBehavior: Clip.none,
        children: <Widget>[
          // Preview area
          Positioned.fill(
            bottom: 26,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanUpdate: (details) => onMove(details.delta),
              child: ClipRect(
                child: placement.view.kind == SheetViewKind.schedule
                    ? _SheetSchedulePreview(
                        scene: scene,
                        scheduleKind: placement.view.scheduleKind ??
                            ProjectScheduleKind.doors,
                      )
                    : _SheetViewPreview(
                        scene: scene,
                        reference: placement.view,
                      ),
              ),
            ),
          ),
          // Title / drag bar at bottom
          Positioned(
            left: 0,
            right: 36,
            bottom: 0,
            height: 26,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanUpdate: (details) => onMove(details.delta),
              child: DecoratedBox(
                decoration: const BoxDecoration(
                  color: Color(0xFFF8FAFC),
                  border: Border(top: BorderSide(color: Color(0xFF94A3B8), width: 1)),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Row(
                    children: <Widget>[
                      const Icon(Icons.drag_indicator, size: 14, color: Color(0xFF64748B)),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          placement.view.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: Color(0xFF1E293B)),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          // Preset layout button at top-left
          Positioned(
            left: 2,
            top: 2,
            child: PopupMenuButton<SheetViewportLayoutPreset>(
              tooltip: 'Format va joylashuv (Preset)',
              padding: EdgeInsets.zero,
              icon: Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.9),
                  shape: BoxShape.circle,
                  border: Border.all(color: const Color(0xFFCBD5E1)),
                ),
                child: const Icon(Icons.dashboard_customize_outlined, size: 14, color: Color(0xFF475569)),
              ),
              onSelected: onPreset,
              itemBuilder: (context) => const <PopupMenuEntry<SheetViewportLayoutPreset>>[
                PopupMenuItem(
                  value: SheetViewportLayoutPreset.center,
                  child: Row(
                    children: <Widget>[
                      Icon(Icons.crop_square_outlined, size: 18),
                      SizedBox(width: 8),
                      Text('Markaz (Standard)'),
                    ],
                  ),
                ),
                PopupMenuItem(
                  value: SheetViewportLayoutPreset.leftHalf,
                  child: Row(
                    children: <Widget>[
                      Icon(Icons.splitscreen_outlined, size: 18),
                      SizedBox(width: 8),
                      Text('Chap yarim'),
                    ],
                  ),
                ),
                PopupMenuItem(
                  value: SheetViewportLayoutPreset.rightHalf,
                  child: Row(
                    children: <Widget>[
                      Icon(Icons.splitscreen_outlined, size: 18),
                      SizedBox(width: 8),
                      Text('O\'ng yarim'),
                    ],
                  ),
                ),
                PopupMenuItem(
                  value: SheetViewportLayoutPreset.fullSheet,
                  child: Row(
                    children: <Widget>[
                      Icon(Icons.fullscreen_outlined, size: 18),
                      SizedBox(width: 8),
                      Text('Butun varaq'),
                    ],
                  ),
                ),
              ],
            ),
          ),
          // Close / Remove button at top-right (enlarged touch target >= 40dp)
          Positioned(
            right: -6,
            top: -6,
            width: 40,
            height: 40,
            child: Center(
              child: InkResponse(
                radius: 18,
                onTap: onRemove,
                child: Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    shape: BoxShape.circle,
                    border: Border.all(color: const Color(0xFFCBD5E1), width: 1.2),
                    boxShadow: const <BoxShadow>[
                      BoxShadow(color: Color(0x22000000), blurRadius: 4, offset: Offset(0, 1)),
                    ],
                  ),
                  child: const Icon(Icons.close, size: 15, color: Color(0xFFDC2626)),
                ),
              ),
            ),
          ),
          // Resize corner handle at bottom-right (generous 36x36 dp touch target)
          Positioned(
            right: 0,
            bottom: 0,
            width: 36,
            height: 36,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanUpdate: (details) => onResize(details.delta),
              child: Container(
                decoration: const BoxDecoration(
                  color: Color(0xFFF1F5F9),
                  border: Border(
                    top: BorderSide(color: Color(0xFF94A3B8), width: 1),
                    left: BorderSide(color: Color(0xFF94A3B8), width: 1),
                  ),
                ),
                child: const Center(
                  child: Icon(Icons.filter_none, size: 14, color: Color(0xFF475569)),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SheetViewPreview extends StatelessWidget {
  const _SheetViewPreview({
    required this.scene,
    required this.reference,
  });

  final RenderScene scene;
  final SheetViewReference reference;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        final planCamera = _fitPlanCamera(
          scene.bounds,
          reference.projectionMode,
          size,
        );
        final maxExtent = math.max(
          math.max(scene.bounds.width, scene.bounds.depth),
          scene.bounds.height,
        );
        final camera = RenderSceneCameraState(
          center: scene.bounds.center,
          distance: math.max(maxExtent * 2.6, 10),
          yawRadians: math.pi / 4,
          pitchRadians: math.pi / 5.2,
          // The fallback perspective projection is normalized by camera
          // distance. A sheet viewport has no interactive Fit command, so a
          // stable framing multiplier fills the placed rectangle directly.
          zoomScale: 4.2,
        );
        return CustomPaint(
          painter: FallbackRenderScenePainter(
            scene: scene,
            visibleKinds: const <String>{},
            selectedElementIds: const <String>{},
            activeElementId: null,
            selectedLevelId: reference.levelId,
            highlightedElementId: null,
            projectionMode: reference.projectionMode,
            orbitProjectionStyle: reference.orbitProjectionStyle,
            displayStyle: reference.displayStyle,
            camera: camera,
            planCamera: planCamera,
            draftWallStart: null,
            draftWallEnd: null,
            draftOpening: null,
            draftSurface: null,
            draftWallThicknessMeters: 0.2,
            draftWallHeightMeters: 3,
            showObjectLabels: false,
            showReferenceGrid: false,
          ),
          size: Size.infinite,
        );
      },
    );
  }
}

class _SheetSchedulePreview extends StatelessWidget {
  const _SheetSchedulePreview({
    required this.scene,
    required this.scheduleKind,
  });

  final RenderScene scene;
  final ProjectScheduleKind scheduleKind;

  @override
  Widget build(BuildContext context) {
    final tableData = resolveScheduleTableData(scene, scheduleKind);

    return Container(
      color: Colors.white,
      padding: const EdgeInsets.all(4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            color: const Color(0xFF0F766E),
            child: Text(
              tableData.title,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 9.5,
                fontWeight: FontWeight.bold,
                letterSpacing: 0.5,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(height: 2),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.vertical,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: DataTable(
                  headingRowHeight: 22,
                  dataRowMinHeight: 20,
                  dataRowMaxHeight: 24,
                  horizontalMargin: 8,
                  columnSpacing: 12,
                  headingRowColor: WidgetStateProperty.all(const Color(0xFFF1F5F9)),
                  columns: <DataColumn>[
                    for (final h in tableData.headers)
                      DataColumn(
                        label: Text(
                          h,
                          style: const TextStyle(
                            fontSize: 8.5,
                            fontWeight: FontWeight.bold,
                            color: Color(0xFF1E293B),
                          ),
                        ),
                      ),
                  ],
                  rows: <DataRow>[
                    for (var rIdx = 0; rIdx < tableData.rows.length; rIdx++)
                      DataRow(
                        color: WidgetStateProperty.all(
                          rIdx.isEven ? Colors.white : const Color(0xFFF8FAFC),
                        ),
                        cells: <DataCell>[
                          for (final cell in tableData.rows[rIdx])
                            DataCell(
                              Text(
                                cell,
                                style: const TextStyle(
                                  fontSize: 8,
                                  color: Color(0xFF334155),
                                ),
                              ),
                            ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SheetTitleBlock extends StatelessWidget {
  const _SheetTitleBlock({
    required this.sheet,
    this.onTap,
  });

  final ProjectSheet sheet;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: 8,
      right: 8,
      bottom: 8,
      height: 52,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const Expanded(
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border.fromBorderSide(
                  BorderSide(color: Color(0xFF111827)),
                ),
              ),
              child: Padding(
                padding: EdgeInsets.all(6),
                child: Align(
                  alignment: Alignment.bottomLeft,
                  child: Text(
                    'ARVELA · PROJECT DOCUMENTATION',
                    style: TextStyle(fontSize: 8, letterSpacing: 0.5),
                  ),
                ),
              ),
            ),
          ),
          SizedBox(
            width: 170,
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: onTap,
                child: DecoratedBox(
                  decoration: const BoxDecoration(
                    border: Border(
                      top: BorderSide(color: Color(0xFF111827)),
                      right: BorderSide(color: Color(0xFF111827)),
                      bottom: BorderSide(color: Color(0xFF111827)),
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                sheet.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 9,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const Text(
                                'Tahrirlash',
                                style: TextStyle(
                                  fontSize: 7,
                                  color: Color(0xFF2563EB),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          sheet.number,
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

RenderScene _sceneForReference(
  RenderScene scene,
  SheetViewReference reference,
) {
  if (reference.kind == SheetViewKind.floorPlan) {
    return scene.filteredByLevel(reference.levelId);
  }
  return scene;
}

RenderScenePlanCameraState _fitPlanCamera(
  RenderSceneBounds bounds,
  RenderSceneProjectionMode mode,
  Size size,
) {
  final descriptor = mode.planarDescriptor;
  if (descriptor == null) {
    return RenderScenePlanCameraState(center: bounds.center, zoom: 1);
  }
  final width = math.max(descriptor.boundsWidth(bounds), 0.25);
  final height = math.max(descriptor.boundsHeight(bounds), 0.25);
  final usableWidth = math.max(size.width - 20, 1);
  final usableHeight = math.max(size.height - 20, 1);
  return RenderScenePlanCameraState(
    center: bounds.center,
    zoom: math.min(usableWidth / width, usableHeight / height),
  );
}
