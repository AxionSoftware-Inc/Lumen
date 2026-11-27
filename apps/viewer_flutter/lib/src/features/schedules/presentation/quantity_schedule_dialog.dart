import 'package:flutter/material.dart';

import '../../../core/application/render_scene/render_scene_models.dart';
import '../application/quantity_schedule_service.dart';
import '../application/render_scene_estimator.dart';
import '../application/schedule_csv_export_service.dart';
import '../domain/project_schedule_kind.dart';
import 'widgets/opening_schedule_tables.dart';
import 'widgets/quantity_schedule_modal.dart';
import 'widgets/quantity_schedule_table.dart';
import 'widgets/room_schedule_table.dart';
import 'widgets/schedule_catalog_settings_dialog.dart';
import 'widgets/schedule_workspace_chrome.dart';
import 'widgets/wall_schedule_table.dart';

export '../domain/project_schedule_kind.dart';
export 'widgets/quantity_schedule_modal.dart';

/// Dynamic interactive workspace for BIM Schedules and Quantity Takeoff.
///
/// Supports interactive scoping:
/// - Inverting/excluding specific rooms, walls, openings, or areas from calculations
/// - Filtering by building level (floor)
/// - Filtering by selection (only selected objects from 2D/3D viewport)
/// - Live instant recalculation of total areas, net volumes, materials, and costs
/// - Custom unit rate adjustments
/// - CSV export reflecting the active filter/exclusion state
class QuantityScheduleWorkspace extends StatefulWidget {
  const QuantityScheduleWorkspace({
    super.key,
    required this.scene,
    required this.kind,
    required this.csvExportService,
    this.selectedElementIds = const <int>{},
  });

  final RenderScene scene;
  final ProjectScheduleKind kind;
  final ScheduleCsvExportService csvExportService;
  final Set<int> selectedElementIds;

  @override
  State<QuantityScheduleWorkspace> createState() =>
      _QuantityScheduleWorkspaceState();
}

class _QuantityScheduleWorkspaceState extends State<QuantityScheduleWorkspace> {
  late ProjectScheduleKind _activeKind;
  int? _filterLevelId;
  String _searchQuery = '';
  final Set<int> _excludedElementIds = <int>{};
  bool _onlySelected = false;
  RenderSceneEstimateCatalog _catalog = const RenderSceneEstimateCatalog();

  RenderScene? _detectedScene;
  bool _isLoading = false;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    _activeKind = widget.kind;
    _loadScene();
  }

  @override
  void didUpdateWidget(covariant QuantityScheduleWorkspace oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.scene, widget.scene)) {
      _loadScene();
    }
    if (oldWidget.kind != widget.kind) {
      _activeKind = widget.kind;
    }
  }

  Future<void> _loadScene() async {
    final hasRooms = widget.scene.objects.any((o) => o.kindKey == 'room');
    if (hasRooms) {
      if (mounted) {
        setState(() {
          _detectedScene = widget.scene;
          _isLoading = false;
          _loadError = null;
        });
      }
      return;
    }
    setState(() {
      _isLoading = true;
      _loadError = null;
    });
    try {
      final result = await QuantityScheduleService.forScene(widget.scene);
      if (mounted) {
        setState(() {
          _detectedScene = result.detectedScene;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loadError = e.toString();
          _isLoading = false;
        });
      }
    }
  }

  RenderScene get _effectiveScene => _detectedScene ?? widget.scene;

  Set<int>? get _effectiveIncludedIds {
    if (_onlySelected && widget.selectedElementIds.isNotEmpty) {
      return widget.selectedElementIds;
    }
    return null;
  }

  RenderSceneEstimateSummary _calculateSummary() {
    return RenderSceneEstimator.summarize(
      _effectiveScene,
      catalog: _catalog,
      excludedElementIds: _excludedElementIds,
      includedElementIds: _effectiveIncludedIds,
      filterLevelId: _filterLevelId,
    );
  }

  void _toggleExclusion(int id) {
    setState(() {
      if (_excludedElementIds.contains(id)) {
        _excludedElementIds.remove(id);
      } else {
        _excludedElementIds.add(id);
      }
    });
  }

  void _includeAllCurrentKind() {
    setState(() {
      _excludedElementIds.clear();
    });
  }

  void _excludeAllCurrentKind(List<int> ids) {
    setState(() {
      _excludedElementIds.addAll(ids);
    });
  }

  Future<void> _openCatalogSettingsDialog() async {
    final updated = await showDialog<RenderSceneEstimateCatalog>(
      context: context,
      builder: (context) => ScheduleCatalogSettingsDialog(current: _catalog),
    );
    if (updated != null && mounted) {
      setState(() {
        _catalog = updated;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final levels = _effectiveScene.levels;
    final summary = _calculateSummary();

    return Material(
      color: theme.colorScheme.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          ScheduleTopBar(
            activeKind: _activeKind,
            onSelectKind: (kind) => setState(() => _activeKind = kind),
            onOpenCatalogSettings: _openCatalogSettingsDialog,
            onExportCsv: () => exportProjectScheduleCsv(
              context,
              scene: _effectiveScene,
              kind: _activeKind,
              service: widget.csvExportService,
              excludedElementIds: _excludedElementIds,
              includedElementIds: _effectiveIncludedIds,
              filterLevelId: _filterLevelId,
              catalog: _catalog,
            ),
          ),
          ScheduleFilterBar(
            levels: levels,
            filterLevelId: _filterLevelId,
            searchQuery: _searchQuery,
            selectedElementCount: widget.selectedElementIds.length,
            onlySelected: _onlySelected,
            excludedCount: _excludedElementIds.length,
            onLevelChanged: (val) => setState(() => _filterLevelId = val),
            onSearchChanged: (val) => setState(() => _searchQuery = val),
            onOnlySelectedChanged: (val) => setState(() => _onlySelected = val),
            onClearExclusions: _includeAllCurrentKind,
          ),
          ScheduleMetricsBar(summary: summary),
          if (_isLoading) const LinearProgressIndicator(minHeight: 2),
          Expanded(
            child: _loadError != null && _effectiveScene.objects.isEmpty
                ? Center(
                    child: SelectableText(
                      'Hisob-kitobda xatolik yuz berdi: $_loadError',
                    ),
                  )
                : Padding(
                    padding: const EdgeInsets.all(12),
                    child: Card(
                      clipBehavior: Clip.antiAlias,
                      child: _buildActiveTable(summary),
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildActiveTable(RenderSceneEstimateSummary summary) {
    return switch (_activeKind) {
      ProjectScheduleKind.rooms => RoomScheduleTable(
          scene: _effectiveScene,
          filterLevelId: _filterLevelId,
          searchQuery: _searchQuery,
          excludedElementIds: _excludedElementIds,
          includedElementIds: _effectiveIncludedIds,
          onToggleExclusion: _toggleExclusion,
          onIncludeAll: _includeAllCurrentKind,
          onExcludeAll: _excludeAllCurrentKind,
        ),
      ProjectScheduleKind.quantities => QuantityScheduleTable(
          summary: summary,
          catalog: _catalog,
          onOpenCatalogSettings: _openCatalogSettingsDialog,
        ),
      ProjectScheduleKind.walls => WallScheduleTable(
          scene: _effectiveScene,
          filterLevelId: _filterLevelId,
          searchQuery: _searchQuery,
          excludedElementIds: _excludedElementIds,
          includedElementIds: _effectiveIncludedIds,
          onToggleExclusion: _toggleExclusion,
          onIncludeAll: _includeAllCurrentKind,
          onExcludeAll: _excludeAllCurrentKind,
        ),
      ProjectScheduleKind.doors => DoorScheduleTable(
          scene: _effectiveScene,
          filterLevelId: _filterLevelId,
          searchQuery: _searchQuery,
          excludedElementIds: _excludedElementIds,
          includedElementIds: _effectiveIncludedIds,
          onToggleExclusion: _toggleExclusion,
          onIncludeAll: _includeAllCurrentKind,
          onExcludeAll: _excludeAllCurrentKind,
        ),
      ProjectScheduleKind.windows => WindowScheduleTable(
          scene: _effectiveScene,
          filterLevelId: _filterLevelId,
          searchQuery: _searchQuery,
          excludedElementIds: _excludedElementIds,
          includedElementIds: _effectiveIncludedIds,
          onToggleExclusion: _toggleExclusion,
          onIncludeAll: _includeAllCurrentKind,
          onExcludeAll: _excludeAllCurrentKind,
        ),
    };
  }
}
