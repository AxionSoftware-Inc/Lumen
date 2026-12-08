import 'package:flutter/material.dart';

import '../../../core/application/render_scene/render_scene_models.dart';
import '../application/quantity_schedule_service.dart';
import '../application/render_scene_estimator.dart';
import '../application/schedule_csv_export_service.dart';
import '../domain/project_schedule_kind.dart';
import 'widgets/opening_schedule_tables.dart';
import 'widgets/quantity_schedule_table.dart';
import 'widgets/revit_schedule_table.dart';
import 'widgets/room_schedule_table.dart';
import 'widgets/wall_schedule_table.dart';

export '../domain/project_schedule_kind.dart';
export 'widgets/opening_schedule_tables.dart';
export 'widgets/quantity_schedule_modal.dart';
export 'widgets/quantity_schedule_table.dart';
export 'widgets/room_schedule_table.dart';
export 'widgets/wall_schedule_table.dart';

/// Clean interactive workspace for BIM Schedules and Quantity Takeoff.
/// Renders purely the table for the requested schedule kind without nested tabs or clutter.
class QuantityScheduleWorkspace extends StatefulWidget {
  const QuantityScheduleWorkspace({
    super.key,
    required this.scene,
    required this.kind,
    this.csvExportService,
    this.selectedElementIds = const <int>{},
  });

  final RenderScene scene;
  final ProjectScheduleKind kind;
  final ScheduleCsvExportService? csvExportService;
  final Set<int> selectedElementIds;

  @override
  State<QuantityScheduleWorkspace> createState() =>
      _QuantityScheduleWorkspaceState();
}

class _QuantityScheduleWorkspaceState extends State<QuantityScheduleWorkspace> {
  RenderScene? _detectedScene;
  bool _isLoading = false;
  int _selectedImportedScheduleIndex = -1;

  @override
  void initState() {
    super.initState();
    _loadScene();
  }

  @override
  void didUpdateWidget(covariant QuantityScheduleWorkspace oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.scene, widget.scene)) {
      _loadScene();
    }
  }

  Future<void> _loadScene() async {
    final hasRooms = widget.scene.objects.any((o) => o.kindKey == 'room');
    if (hasRooms) {
      if (mounted) {
        setState(() {
          _detectedScene = widget.scene;
          _isLoading = false;
        });
      }
      return;
    }
    setState(() {
      _isLoading = true;
    });
    try {
      final result = await QuantityScheduleService.forScene(widget.scene);
      if (mounted) {
        setState(() {
          _detectedScene = result.detectedScene;
          _isLoading = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  RenderScene get _effectiveScene => _detectedScene ?? widget.scene;

  @override
  Widget build(BuildContext context) {
    final summary = RenderSceneEstimator.summarize(_effectiveScene);

    return Material(
      color: Theme.of(context).colorScheme.surface,
      child: Stack(
        children: <Widget>[
          Positioned.fill(
            child: _buildActiveTable(summary),
          ),
          if (_isLoading)
            const Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: LinearProgressIndicator(minHeight: 2),
            ),
        ],
      ),
    );
  }

  Widget _buildActiveTable(RenderSceneEstimateSummary summary) {
    final imported = _effectiveScene.importedSchedules;
    if (widget.kind != ProjectScheduleKind.quantities || imported.isEmpty) {
      return switch (widget.kind) {
        ProjectScheduleKind.rooms => RoomScheduleTable(scene: _effectiveScene),
        ProjectScheduleKind.quantities => QuantityScheduleTable(summary: summary),
        ProjectScheduleKind.walls => WallScheduleTable(scene: _effectiveScene),
        ProjectScheduleKind.doors => DoorScheduleTable(scene: _effectiveScene),
        ProjectScheduleKind.windows => WindowScheduleTable(scene: _effectiveScene),
      };
    }

    final activeIdx = _selectedImportedScheduleIndex >= imported.length
        ? -1
        : _selectedImportedScheduleIndex;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
          child: Row(
            children: <Widget>[
              ChoiceChip(
                label: const Text('Umumiy Miqdorlar'),
                selected: activeIdx == -1,
                onSelected: (_) =>
                    setState(() => _selectedImportedScheduleIndex = -1),
              ),
              const SizedBox(width: 8),
              for (var i = 0; i < imported.length; i++) ...<Widget>[
                ChoiceChip(
                  label: Text(imported[i].name),
                  selected: activeIdx == i,
                  onSelected: (_) =>
                      setState(() => _selectedImportedScheduleIndex = i),
                ),
                const SizedBox(width: 8),
              ],
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: activeIdx == -1
              ? QuantityScheduleTable(summary: summary)
              : RevitScheduleTable(schedule: imported[activeIdx]),
        ),
      ],
    );
  }
}
