import 'package:flutter/material.dart';

import '../../elements/application/opening_element_parameters.dart';
import '../../elements/application/parameters/room_element_parameters.dart';
import '../../elements/application/wall_element_parameters.dart';
import '../../authoring/application/scene/render_scene_editor.dart';
import '../application/render_scene_estimator.dart';
import '../application/schedule_csv_export_service.dart';
import '../../../core/application/render_scene/render_scene_models.dart';
import '../application/quantity_schedule_service.dart';
import '../domain/project_schedule_kind.dart';

export '../domain/project_schedule_kind.dart';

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
      builder: (context) => _CatalogSettingsDialog(current: _catalog),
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
          // Top Bar with Title, Kind Selector & Export
          _buildTopBar(theme),

          // Dynamic Filter & Scope Control Bar
          _buildFilterBar(theme, levels),

          // Live Metrics Badges
          _buildMetricsBar(theme, summary),

          // Progress indicator when lazy recalculation/room-detection runs
          if (_isLoading)
            const LinearProgressIndicator(minHeight: 2),

          // Main Table Content
          Expanded(
            child: _loadError != null && _effectiveScene.objects.isEmpty
                ? Center(
                    child: SelectableText(
                        'Hisob-kitobda xatolik yuz berdi: $_loadError'),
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

  Widget _buildTopBar(ThemeData theme) {
    final title = switch (_activeKind) {
      ProjectScheduleKind.rooms => 'Xonalar eksplikattsiyasi (Room schedule)',
      ProjectScheduleKind.quantities => 'Hajmlar va smeta (Quantity takeoff)',
      ProjectScheduleKind.doors => 'Eshiklar vedomosti (Door schedule)',
      ProjectScheduleKind.windows => 'Oynalar vedomosti (Window schedule)',
      ProjectScheduleKind.walls => 'Devorlar vedomosti (Wall schedule)',
    };
    final icon = switch (_activeKind) {
      ProjectScheduleKind.rooms => Icons.meeting_room_outlined,
      ProjectScheduleKind.quantities => Icons.calculate_outlined,
      ProjectScheduleKind.doors => Icons.door_front_door_outlined,
      ProjectScheduleKind.windows => Icons.window_outlined,
      ProjectScheduleKind.walls => Icons.view_column_outlined,
    };

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        border: Border(
          bottom: BorderSide(color: theme.colorScheme.outlineVariant),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(icon, color: theme.colorScheme.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      title,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      'Dinamik hisob-kitob · Elementlarni tanlash va maydonlarni kiritish/chiqarish',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: _openCatalogSettingsDialog,
                icon: const Icon(Icons.tune_outlined, size: 16),
                label: const Text('Birlik narxlari'),
              ),
              const SizedBox(width: 8),
              FilledButton.tonalIcon(
                onPressed: () => exportProjectScheduleCsv(
                  context,
                  scene: _effectiveScene,
                  kind: _activeKind,
                  service: widget.csvExportService,
                  excludedElementIds: _excludedElementIds,
                  includedElementIds: _effectiveIncludedIds,
                  filterLevelId: _filterLevelId,
                  catalog: _catalog,
                ),
                icon: const Icon(Icons.file_download_outlined, size: 18),
                label: const Text('CSV Eksport'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SegmentedButton<ProjectScheduleKind>(
              segments: const <ButtonSegment<ProjectScheduleKind>>[
                ButtonSegment(
                  value: ProjectScheduleKind.rooms,
                  label: Text('Xonalar'),
                  icon: Icon(Icons.meeting_room_outlined, size: 16),
                ),
                ButtonSegment(
                  value: ProjectScheduleKind.quantities,
                  label: Text('Smeta / Hajmlar'),
                  icon: Icon(Icons.calculate_outlined, size: 16),
                ),
                ButtonSegment(
                  value: ProjectScheduleKind.walls,
                  label: Text('Devorlar'),
                  icon: Icon(Icons.view_column_outlined, size: 16),
                ),
                ButtonSegment(
                  value: ProjectScheduleKind.doors,
                  label: Text('Eshiklar'),
                  icon: Icon(Icons.door_front_door_outlined, size: 16),
                ),
                ButtonSegment(
                  value: ProjectScheduleKind.windows,
                  label: Text('Oynalar'),
                  icon: Icon(Icons.window_outlined, size: 16),
                ),
              ],
              selected: <ProjectScheduleKind>{_activeKind},
              onSelectionChanged: (selected) {
                if (selected.isNotEmpty) {
                  setState(() => _activeKind = selected.first);
                }
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterBar(ThemeData theme, List<RenderSceneLevel> levels) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
        border: Border(
          bottom: BorderSide(color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5)),
        ),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            // Level Dropdown Filter
            const Icon(Icons.layers_outlined, size: 18),
            const SizedBox(width: 6),
            DropdownButton<int?>(
              value: _filterLevelId,
              underline: const SizedBox.shrink(),
              hint: const Text('Barcha qavatlar'),
              items: <DropdownMenuItem<int?>>[
                const DropdownMenuItem<int?>(
                  value: null,
                  child: Text('Barcha qavatlar (Hammasi)'),
                ),
                for (final level in levels)
                  DropdownMenuItem<int?>(
                    value: level.levelId,
                    child: Text('${level.name} (Z: ${level.elevationMeters.toStringAsFixed(1)}m)'),
                  ),
              ],
              onChanged: (val) {
                setState(() => _filterLevelId = val);
              },
            ),
            const SizedBox(width: 16),
            // Search Box
            SizedBox(
              width: 260,
              height: 36,
              child: TextField(
                decoration: InputDecoration(
                  hintText: 'Qidirish (nom, marka, tur)…',
                  prefixIcon: const Icon(Icons.search, size: 18),
                  suffixIcon: _searchQuery.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear, size: 16),
                          onPressed: () => setState(() => _searchQuery = ''),
                        )
                      : null,
                  contentPadding: const EdgeInsets.symmetric(vertical: 0, horizontal: 10),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: BorderSide(color: theme.colorScheme.outlineVariant),
                  ),
                ),
                onChanged: (val) => setState(() => _searchQuery = val),
              ),
            ),
            const SizedBox(width: 12),
            // Viewport Selection Filter
            if (widget.selectedElementIds.isNotEmpty)
              FilterChip(
                avatar: const Icon(Icons.filter_center_focus_outlined, size: 16),
                label: Text('Tanlanganlar (${widget.selectedElementIds.length})'),
                selected: _onlySelected,
                onSelected: (val) => setState(() => _onlySelected = val),
              ),
            const SizedBox(width: 8),
            // Reset Exclusions button
            if (_excludedElementIds.isNotEmpty)
              ActionChip(
                avatar: const Icon(Icons.refresh, size: 16),
                label: Text('Istisnolarni tozalash (${_excludedElementIds.length})'),
                onPressed: _includeAllCurrentKind,
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildMetricsBar(ThemeData theme, RenderSceneEstimateSummary summary) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      color: theme.colorScheme.surfaceContainerLow,
      child: Wrap(
        spacing: 12,
        runSpacing: 6,
        children: <Widget>[
          _MetricBadge(
            icon: Icons.square_foot_outlined,
            label: 'Hisoblangan maydon',
            value: '${summary.totalRoomArea.toStringAsFixed(2)} m²',
            subtext: summary.excludedRoomCount > 0
                ? 'Istisno: ${summary.excludedRoomArea.toStringAsFixed(2)} m² (${summary.excludedRoomCount} xona)'
                : '${summary.roomCount} ta xona hisobda',
            highlight: summary.excludedRoomCount > 0,
          ),
          _MetricBadge(
            icon: Icons.view_column_outlined,
            label: 'Devorlar hajmi',
            value: '${summary.wallNetVolume.toStringAsFixed(2)} m³',
            subtext: summary.excludedWallCount > 0
                ? 'Istisno: ${summary.excludedWallCount} ta devor'
                : '${summary.wallCount} ta devor (${summary.wallNetArea.toStringAsFixed(1)} m²)',
            highlight: summary.excludedWallCount > 0,
          ),
          _MetricBadge(
            icon: Icons.window_outlined,
            label: 'Teshiklar (Eshik/Oyna)',
            value: '${summary.doorCount} eshik, ${summary.windowCount} oyna',
            subtext: 'Umumiy o\'yiq maydoni: ${summary.openingArea.toStringAsFixed(2)} m²',
          ),
          _MetricBadge(
            icon: Icons.attach_money_outlined,
            label: 'Taxminiy jami qiymat',
            value: '\$${summary.totalCost.toStringAsFixed(2)}',
            subtext: 'Barcha hisoblangan materiallar va pardozlash',
            isPrimary: true,
          ),
        ],
      ),
    );
  }

  Widget _buildActiveTable(RenderSceneEstimateSummary summary) {
    return switch (_activeKind) {
      ProjectScheduleKind.rooms => _RoomScheduleTable(
          scene: _effectiveScene,
          filterLevelId: _filterLevelId,
          searchQuery: _searchQuery,
          excludedElementIds: _excludedElementIds,
          includedElementIds: _effectiveIncludedIds,
          onToggleExclusion: _toggleExclusion,
          onIncludeAll: _includeAllCurrentKind,
          onExcludeAll: _excludeAllCurrentKind,
        ),
      ProjectScheduleKind.quantities => _QuantityScheduleTable(
          summary: summary,
          catalog: _catalog,
          onOpenCatalogSettings: _openCatalogSettingsDialog,
        ),
      ProjectScheduleKind.walls => _WallScheduleTable(
          scene: _effectiveScene,
          filterLevelId: _filterLevelId,
          searchQuery: _searchQuery,
          excludedElementIds: _excludedElementIds,
          includedElementIds: _effectiveIncludedIds,
          onToggleExclusion: _toggleExclusion,
          onIncludeAll: _includeAllCurrentKind,
          onExcludeAll: _excludeAllCurrentKind,
        ),
      ProjectScheduleKind.doors => _DoorScheduleTable(
          scene: _effectiveScene,
          filterLevelId: _filterLevelId,
          searchQuery: _searchQuery,
          excludedElementIds: _excludedElementIds,
          includedElementIds: _effectiveIncludedIds,
          onToggleExclusion: _toggleExclusion,
          onIncludeAll: _includeAllCurrentKind,
          onExcludeAll: _excludeAllCurrentKind,
        ),
      ProjectScheduleKind.windows => _WindowScheduleTable(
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

class _MetricBadge extends StatelessWidget {
  const _MetricBadge({
    required this.icon,
    required this.label,
    required this.value,
    required this.subtext,
    this.highlight = false,
    this.isPrimary = false,
  });

  final IconData icon;
  final String label;
  final String value;
  final String subtext;
  final bool highlight;
  final bool isPrimary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bgColor = isPrimary
        ? theme.colorScheme.primaryContainer
        : highlight
            ? theme.colorScheme.tertiaryContainer
            : theme.colorScheme.surfaceContainerHighest;
    final fgColor = isPrimary
        ? theme.colorScheme.onPrimaryContainer
        : highlight
            ? theme.colorScheme.onTertiaryContainer
            : theme.colorScheme.onSurface;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(icon, size: 20, color: fgColor),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                label,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: fgColor.withValues(alpha: 0.8),
                ),
              ),
              Text(
                value,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: fgColor,
                ),
              ),
              Text(
                subtext,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontSize: 10,
                  color: fgColor.withValues(alpha: 0.7),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Dialog for customizing unit rates and takeoff constants.
class _CatalogSettingsDialog extends StatefulWidget {
  const _CatalogSettingsDialog({required this.current});

  final RenderSceneEstimateCatalog current;

  @override
  State<_CatalogSettingsDialog> createState() => _CatalogSettingsDialogState();
}

class _CatalogSettingsDialogState extends State<_CatalogSettingsDialog> {
  late final TextEditingController _brickUnitCostCtrl;
  late final TextEditingController _bricksPerM3Ctrl;
  late final TextEditingController _concreteCostCtrl;
  late final TextEditingController _floorFinishCostCtrl;
  late final TextEditingController _ceilingCostCtrl;
  late final TextEditingController _doorCostCtrl;
  late final TextEditingController _windowCostCtrl;

  @override
  void initState() {
    super.initState();
    _brickUnitCostCtrl =
        TextEditingController(text: widget.current.brickUnitCost.toString());
    _bricksPerM3Ctrl = TextEditingController(
        text: widget.current.bricksPerCubicMeter.toStringAsFixed(0));
    _concreteCostCtrl = TextEditingController(
        text: widget.current.concreteCostPerCubicMeter.toString());
    _floorFinishCostCtrl = TextEditingController(
        text: widget.current.floorFinishCostPerSquareMeter.toString());
    _ceilingCostCtrl = TextEditingController(
        text: widget.current.ceilingCostPerSquareMeter.toString());
    _doorCostCtrl =
        TextEditingController(text: widget.current.doorUnitCost.toString());
    _windowCostCtrl =
        TextEditingController(text: widget.current.windowUnitCost.toString());
  }

  @override
  void dispose() {
    _brickUnitCostCtrl.dispose();
    _bricksPerM3Ctrl.dispose();
    _concreteCostCtrl.dispose();
    _floorFinishCostCtrl.dispose();
    _ceilingCostCtrl.dispose();
    _doorCostCtrl.dispose();
    _windowCostCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Row(
        children: <Widget>[
          Icon(Icons.tune_outlined),
          SizedBox(width: 8),
          Text('Birlik narxlari va sarf me\'yorlari'),
        ],
      ),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              _buildNumberField(_brickUnitCostCtrl, 'G\'isht donasi narxi (\$ / dona)'),
              const SizedBox(height: 10),
              _buildNumberField(_bricksPerM3Ctrl, '1 m³ devordagi g\'isht me\'yori (dona)'),
              const SizedBox(height: 10),
              _buildNumberField(_concreteCostCtrl, 'Beton narxi (\$ / m³)'),
              const SizedBox(height: 10),
              _buildNumberField(_floorFinishCostCtrl, 'Pol qoplamasi (\$ / m²)'),
              const SizedBox(height: 10),
              _buildNumberField(_ceilingCostCtrl, 'Shift pardozlash (\$ / m²)'),
              const SizedBox(height: 10),
              _buildNumberField(_doorCostCtrl, 'Eshik o\'rtacha narxi (\$ / dona)'),
              const SizedBox(height: 10),
              _buildNumberField(_windowCostCtrl, 'Oyna o\'rtacha narxi (\$ / dona)'),
            ],
          ),
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Bekor qilish'),
        ),
        FilledButton(
          onPressed: () {
            final updated = RenderSceneEstimateCatalog(
              brickUnitCost: double.tryParse(_brickUnitCostCtrl.text) ??
                  widget.current.brickUnitCost,
              bricksPerCubicMeter: double.tryParse(_bricksPerM3Ctrl.text) ??
                  widget.current.bricksPerCubicMeter,
              concreteCostPerCubicMeter: double.tryParse(_concreteCostCtrl.text) ??
                  widget.current.concreteCostPerCubicMeter,
              floorFinishCostPerSquareMeter:
                  double.tryParse(_floorFinishCostCtrl.text) ??
                      widget.current.floorFinishCostPerSquareMeter,
              ceilingCostPerSquareMeter:
                  double.tryParse(_ceilingCostCtrl.text) ??
                      widget.current.ceilingCostPerSquareMeter,
              doorUnitCost: double.tryParse(_doorCostCtrl.text) ??
                  widget.current.doorUnitCost,
              windowUnitCost: double.tryParse(_windowCostCtrl.text) ??
                  widget.current.windowUnitCost,
            );
            Navigator.of(context).pop(updated);
          },
          child: const Text('Saqlash va hisoblash'),
        ),
      ],
    );
  }

  Widget _buildNumberField(TextEditingController ctrl, String label) {
    return TextField(
      controller: ctrl,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Dynamic Room Schedule Table
// ---------------------------------------------------------------------------
class _RoomScheduleTable extends StatelessWidget {
  const _RoomScheduleTable({
    required this.scene,
    required this.filterLevelId,
    required this.searchQuery,
    required this.excludedElementIds,
    required this.includedElementIds,
    required this.onToggleExclusion,
    required this.onIncludeAll,
    required this.onExcludeAll,
  });

  final RenderScene scene;
  final int? filterLevelId;
  final String searchQuery;
  final Set<int> excludedElementIds;
  final Set<int>? includedElementIds;
  final ValueChanged<int> onToggleExclusion;
  final VoidCallback onIncludeAll;
  final ValueChanged<List<int>> onExcludeAll;

  @override
  Widget build(BuildContext context) {
    var rooms = scene.objects.where((o) => o.kindKey == 'room').toList();
    if (rooms.isEmpty) {
      rooms = RenderSceneEditor.detectRooms(scene)
          .objects
          .where((o) => o.kindKey == 'room')
          .toList();
    }

    final filteredRooms = rooms.where((room) {
      if (filterLevelId != null && room.levelId != null && room.levelId != filterLevelId) {
        return false;
      }
      final elementId = room.elementId ?? room.hashCode;
      if (includedElementIds != null && !includedElementIds!.contains(elementId)) {
        return false;
      }
      if (searchQuery.isNotEmpty) {
        final q = searchQuery.toLowerCase();
        final params = RoomElementParameters.fromObject(room);
        final name = params.name.toLowerCase();
        final num = params.number.toLowerCase();
        if (!name.contains(q) && !num.contains(q)) return false;
      }
      return true;
    }).toList()
      ..sort((a, b) => (a.levelId ?? 0).compareTo(b.levelId ?? 0));

    if (filteredRooms.isEmpty) {
      return const Center(
        child: Text('Ko\'rsatilgan filtr bo\'yicha xonalar topilmadi.'),
      );
    }

    var totalIncludedArea = 0.0;
    var totalExcludedArea = 0.0;
    final allIds = <int>[];

    for (final room in filteredRooms) {
      final id = room.elementId ?? room.hashCode;
      allIds.add(id);
      final params = RoomElementParameters.fromObject(room);
      final area = params.areaSquareMeters ?? (room.bounds.width * room.bounds.depth);
      if (excludedElementIds.contains(id)) {
        totalExcludedArea += area;
      } else {
        totalIncludedArea += area;
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        // Sub-toolbar with quick selection
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  '${filteredRooms.length} ta xona ko\'rsatilmoqda · Maydonni hisoblash yoki hisobdan chiqarish uchun katakchani bosing',
                  style: Theme.of(context).textTheme.bodySmall,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              TextButton.icon(
                icon: const Icon(Icons.check_box_outlined, size: 16),
                label: const Text('Barchasini kiritish'),
                onPressed: onIncludeAll,
              ),
              TextButton.icon(
                icon: const Icon(Icons.check_box_outline_blank, size: 16),
                label: const Text('Barchasini chiqarish'),
                onPressed: () => onExcludeAll(allIds),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.vertical,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                columns: const <DataColumn>[
                  DataColumn(label: Text('Hisobda?')),
                  DataColumn(label: Text('No.')),
                  DataColumn(label: Text('Xona nomi')),
                  DataColumn(label: Text('Qavat')),
                  DataColumn(label: Text('Maydoni (m²)')),
                  DataColumn(label: Text('Perimetri (m)')),
                  DataColumn(label: Text('Devorlar')),
                  DataColumn(label: Text('Qoplamasi')),
                ],
                rows: <DataRow>[
                  for (var i = 0; i < filteredRooms.length; i++)
                    _buildRoomRow(context, filteredRooms[i], i + 1),
                ],
              ),
            ),
          ),
        ),
        // Live Bottom Subtotal Bar
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            border: Border(top: BorderSide(color: Theme.of(context).colorScheme.outlineVariant)),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              Text(
                'HISOBGA OLINGAN JAMI MAYDON: ${totalIncludedArea.toStringAsFixed(2)} m²',
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: Theme.of(context).colorScheme.primary,
                    ),
              ),
              if (totalExcludedArea > 0.0)
                Text(
                  'Istisno qilingan maydon: ${totalExcludedArea.toStringAsFixed(2)} m²',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: Theme.of(context).colorScheme.error,
                        fontWeight: FontWeight.w600,
                      ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  DataRow _buildRoomRow(BuildContext context, RenderSceneObject room, int index) {
    final id = room.elementId ?? room.hashCode;
    final isExcluded = excludedElementIds.contains(id);
    final params = RoomElementParameters.fromObject(room);
    final name = params.name.isNotEmpty ? params.name : 'Xona $index';
    final number = params.number.isNotEmpty ? params.number : '$index';
    final area = params.areaSquareMeters ?? (room.bounds.width * room.bounds.depth);
    final perimeter = params.perimeterMeters ?? ((room.bounds.width + room.bounds.depth) * 2.0);
    final finish = room.metadata['floor_finish']?.toString() ??
        room.metadata['finish']?.toString() ??
        (name.toLowerCase().contains('hammom') ||
                name.toLowerCase().contains('bath') ||
                name.toLowerCase().contains('oshxona') ||
                name.toLowerCase().contains('kitchen')
            ? 'Keramik plitka'
            : 'Laminat / Parket');

    final textStyle = isExcluded
        ? TextStyle(
            color: Theme.of(context).colorScheme.outline,
            decoration: TextDecoration.lineThrough,
          )
        : null;

    return DataRow(
      selected: !isExcluded,
      cells: <DataCell>[
        DataCell(
          Checkbox(
            value: !isExcluded,
            onChanged: (_) => onToggleExclusion(id),
          ),
        ),
        DataCell(Text(number, style: textStyle)),
        DataCell(
          Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(name, style: textStyle),
              if (isExcluded) ...<Widget>[
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.errorContainer,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    'Hisobdan chiqarildi',
                    style: TextStyle(
                      fontSize: 10,
                      color: Theme.of(context).colorScheme.onErrorContainer,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        DataCell(Text(scene.levelById(room.levelId)?.name ?? '1-qavat', style: textStyle)),
        DataCell(Text(area.toStringAsFixed(2), style: textStyle)),
        DataCell(Text(perimeter.toStringAsFixed(2), style: textStyle)),
        DataCell(Text('${RenderSceneEditor.roomBoundaryWallIds(room).length}', style: textStyle)),
        DataCell(Text(finish, style: textStyle)),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Dynamic Wall Schedule Table
// ---------------------------------------------------------------------------
class _WallScheduleTable extends StatelessWidget {
  const _WallScheduleTable({
    required this.scene,
    required this.filterLevelId,
    required this.searchQuery,
    required this.excludedElementIds,
    required this.includedElementIds,
    required this.onToggleExclusion,
    required this.onIncludeAll,
    required this.onExcludeAll,
  });

  final RenderScene scene;
  final int? filterLevelId;
  final String searchQuery;
  final Set<int> excludedElementIds;
  final Set<int>? includedElementIds;
  final ValueChanged<int> onToggleExclusion;
  final VoidCallback onIncludeAll;
  final ValueChanged<List<int>> onExcludeAll;

  @override
  Widget build(BuildContext context) {
    final walls = scene.objects.where((o) => o.kindKey == 'wall').toList();
    final filtered = walls.where((wall) {
      if (filterLevelId != null && wall.levelId != null && wall.levelId != filterLevelId) {
        return false;
      }
      final id = wall.elementId ?? wall.hashCode;
      if (includedElementIds != null && !includedElementIds!.contains(id)) {
        return false;
      }
      if (searchQuery.isNotEmpty) {
        final q = searchQuery.toLowerCase();
        final type = WallElementParameters.fromObject(wall).wallTypeCategory?.toLowerCase() ?? '';
        final mark = (wall.elementId ?? '').toString();
        if (!type.contains(q) && !mark.contains(q)) return false;
      }
      return true;
    }).toList()
      ..sort((a, b) => (a.levelId ?? 0).compareTo(b.levelId ?? 0));

    if (filtered.isEmpty) {
      return const Center(child: Text('Ko\'rsatilgan filtr bo\'yicha devorlar topilmadi.'));
    }

    var totalArea = 0.0;
    var totalVolume = 0.0;
    final allIds = <int>[];

    for (final wall in filtered) {
      final id = wall.elementId ?? wall.hashCode;
      allIds.add(id);
      final params = WallElementParameters.fromObject(wall);
      final l = params.lengthMeters;
      final h = params.heightMeters ?? 2.8;
      final a = l * h;
      final v = a * params.thicknessMeters;
      if (!excludedElementIds.contains(id)) {
        totalArea += a;
        totalVolume += v;
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  '${filtered.length} ta devor ko\'rsatilmoqda',
                  style: Theme.of(context).textTheme.bodySmall,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              TextButton.icon(
                icon: const Icon(Icons.check_box_outlined, size: 16),
                label: const Text('Barchasini kiritish'),
                onPressed: onIncludeAll,
              ),
              TextButton.icon(
                icon: const Icon(Icons.check_box_outline_blank, size: 16),
                label: const Text('Barchasini chiqarish'),
                onPressed: () => onExcludeAll(allIds),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.vertical,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                columns: const <DataColumn>[
                  DataColumn(label: Text('Hisobda?')),
                  DataColumn(label: Text('#')),
                  DataColumn(label: Text('Turi')),
                  DataColumn(label: Text('Qavat')),
                  DataColumn(label: Text('Qalinlik (mm)')),
                  DataColumn(label: Text('Uzunlik (m)')),
                  DataColumn(label: Text('Balandlik (m)')),
                  DataColumn(label: Text('Maydoni (m²)')),
                  DataColumn(label: Text('Hajmi (m³)')),
                ],
                rows: <DataRow>[
                  for (var i = 0; i < filtered.length; i++)
                    _buildWallRow(context, filtered[i], i + 1),
                ],
              ),
            ),
          ),
        ),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            border: Border(top: BorderSide(color: Theme.of(context).colorScheme.outlineVariant)),
          ),
          child: Text(
            'HISOBGA OLINGAN JAMI: ${totalArea.toStringAsFixed(2)} m² devor maydoni · ${totalVolume.toStringAsFixed(2)} m³ hajm',
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: Theme.of(context).colorScheme.primary,
                ),
          ),
        ),
      ],
    );
  }

  DataRow _buildWallRow(BuildContext context, RenderSceneObject wall, int index) {
    final id = wall.elementId ?? wall.hashCode;
    final isExcluded = excludedElementIds.contains(id);
    final params = WallElementParameters.fromObject(wall);
    final th = (params.thicknessMeters * 1000).toStringAsFixed(0);
    final l = params.lengthMeters.toStringAsFixed(2);
    final h = (params.heightMeters ?? 2.8).toStringAsFixed(2);
    final a = (params.lengthMeters * (params.heightMeters ?? 2.8)).toStringAsFixed(2);
    final v = (params.lengthMeters * (params.heightMeters ?? 2.8) * params.thicknessMeters).toStringAsFixed(2);
    final textStyle = isExcluded
        ? TextStyle(
            color: Theme.of(context).colorScheme.outline,
            decoration: TextDecoration.lineThrough,
          )
        : null;

    return DataRow(
      selected: !isExcluded,
      cells: <DataCell>[
        DataCell(
          Checkbox(
            value: !isExcluded,
            onChanged: (_) => onToggleExclusion(id),
          ),
        ),
        DataCell(Text('${wall.elementId ?? index}', style: textStyle)),
        DataCell(Text(params.wallTypeCategory ?? 'Standard Wall', style: textStyle)),
        DataCell(Text(scene.levelById(wall.levelId)?.name ?? 'Unassigned', style: textStyle)),
        DataCell(Text(th, style: textStyle)),
        DataCell(Text(l, style: textStyle)),
        DataCell(Text(h, style: textStyle)),
        DataCell(Text(a, style: textStyle)),
        DataCell(Text(v, style: textStyle)),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Dynamic Door Schedule Table
// ---------------------------------------------------------------------------
class _DoorScheduleTable extends StatelessWidget {
  const _DoorScheduleTable({
    required this.scene,
    required this.filterLevelId,
    required this.searchQuery,
    required this.excludedElementIds,
    required this.includedElementIds,
    required this.onToggleExclusion,
    required this.onIncludeAll,
    required this.onExcludeAll,
  });

  final RenderScene scene;
  final int? filterLevelId;
  final String searchQuery;
  final Set<int> excludedElementIds;
  final Set<int>? includedElementIds;
  final ValueChanged<int> onToggleExclusion;
  final VoidCallback onIncludeAll;
  final ValueChanged<List<int>> onExcludeAll;

  @override
  Widget build(BuildContext context) {
    final doors = scene.objects.where((o) => o.kindKey == 'door').toList();
    final filtered = doors.where((d) {
      if (filterLevelId != null && d.levelId != null && d.levelId != filterLevelId) {
        return false;
      }
      final id = d.elementId ?? d.hashCode;
      if (includedElementIds != null && !includedElementIds!.contains(id)) {
        return false;
      }
      if (searchQuery.isNotEmpty) {
        final q = searchQuery.toLowerCase();
        final mark = (d.metadata['mark'] ?? '').toString().toLowerCase();
        if (!mark.contains(q)) return false;
      }
      return true;
    }).toList()
      ..sort((a, b) => (a.levelId ?? 0).compareTo(b.levelId ?? 0));

    if (filtered.isEmpty) {
      return const Center(child: Text('Ko\'rsatilgan filtr bo\'yicha eshiklar topilmadi.'));
    }

    final allIds = <int>[];
    var count = 0;
    var totalArea = 0.0;
    for (final d in filtered) {
      final id = d.elementId ?? d.hashCode;
      allIds.add(id);
      final params = OpeningElementParameters.fromObject(d);
      final a = (params.widthMeters ?? d.bounds.width) * (params.heightMeters ?? d.bounds.height);
      if (!excludedElementIds.contains(id)) {
        count += 1;
        totalArea += a;
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  '${filtered.length} ta eshik',
                  style: Theme.of(context).textTheme.bodySmall,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              TextButton.icon(
                icon: const Icon(Icons.check_box_outlined, size: 16),
                label: const Text('Barchasini kiritish'),
                onPressed: onIncludeAll,
              ),
              TextButton.icon(
                icon: const Icon(Icons.check_box_outline_blank, size: 16),
                label: const Text('Barchasini chiqarish'),
                onPressed: () => onExcludeAll(allIds),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.vertical,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                columns: const <DataColumn>[
                  DataColumn(label: Text('Hisobda?')),
                  DataColumn(label: Text('Mark')),
                  DataColumn(label: Text('Qavat')),
                  DataColumn(label: Text('Kenglik (mm)')),
                  DataColumn(label: Text('Balandlik (mm)')),
                  DataColumn(label: Text('Maydoni (m²)')),
                  DataColumn(label: Text('Yong\'inga chidamlilik')),
                  DataColumn(label: Text('Asosiy devor')),
                ],
                rows: <DataRow>[
                  for (var i = 0; i < filtered.length; i++)
                    _buildDoorRow(context, filtered[i], i + 1),
                ],
              ),
            ),
          ),
        ),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            border: Border(top: BorderSide(color: Theme.of(context).colorScheme.outlineVariant)),
          ),
          child: Text(
            'HISOBGA OLINGAN JAMI: $count ta eshik · ${totalArea.toStringAsFixed(2)} m²',
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: Theme.of(context).colorScheme.primary,
                ),
          ),
        ),
      ],
    );
  }

  DataRow _buildDoorRow(BuildContext context, RenderSceneObject d, int index) {
    final id = d.elementId ?? d.hashCode;
    final isExcluded = excludedElementIds.contains(id);
    final params = OpeningElementParameters.fromObject(d);
    final w = ((params.widthMeters ?? d.bounds.width) * 1000).toStringAsFixed(0);
    final h = ((params.heightMeters ?? d.bounds.height) * 1000).toStringAsFixed(0);
    final a = ((params.widthMeters ?? d.bounds.width) * (params.heightMeters ?? d.bounds.height)).toStringAsFixed(2);
    final fire = d.metadata['property.FireRating'] ?? d.metadata['FireRating'] ?? 'EI 30';
    final mark = d.metadata['mark']?.toString().isNotEmpty == true
        ? d.metadata['mark'].toString()
        : 'D-${index.toString().padLeft(2, '0')}';
    final textStyle = isExcluded
        ? TextStyle(
            color: Theme.of(context).colorScheme.outline,
            decoration: TextDecoration.lineThrough,
          )
        : null;

    return DataRow(
      selected: !isExcluded,
      cells: <DataCell>[
        DataCell(
          Checkbox(
            value: !isExcluded,
            onChanged: (_) => onToggleExclusion(id),
          ),
        ),
        DataCell(Text(mark, style: textStyle)),
        DataCell(Text(scene.levelById(d.levelId)?.name ?? 'Unassigned', style: textStyle)),
        DataCell(Text(w, style: textStyle)),
        DataCell(Text(h, style: textStyle)),
        DataCell(Text(a, style: textStyle)),
        DataCell(Text('$fire', style: textStyle)),
        DataCell(Text('${params.hostWallId ?? '-'}', style: textStyle)),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Dynamic Window Schedule Table
// ---------------------------------------------------------------------------
class _WindowScheduleTable extends StatelessWidget {
  const _WindowScheduleTable({
    required this.scene,
    required this.filterLevelId,
    required this.searchQuery,
    required this.excludedElementIds,
    required this.includedElementIds,
    required this.onToggleExclusion,
    required this.onIncludeAll,
    required this.onExcludeAll,
  });

  final RenderScene scene;
  final int? filterLevelId;
  final String searchQuery;
  final Set<int> excludedElementIds;
  final Set<int>? includedElementIds;
  final ValueChanged<int> onToggleExclusion;
  final VoidCallback onIncludeAll;
  final ValueChanged<List<int>> onExcludeAll;

  @override
  Widget build(BuildContext context) {
    final windows = scene.objects.where((o) => o.kindKey == 'window').toList();
    final filtered = windows.where((win) {
      if (filterLevelId != null && win.levelId != null && win.levelId != filterLevelId) {
        return false;
      }
      final id = win.elementId ?? win.hashCode;
      if (includedElementIds != null && !includedElementIds!.contains(id)) {
        return false;
      }
      if (searchQuery.isNotEmpty) {
        final q = searchQuery.toLowerCase();
        final mark = (win.metadata['mark'] ?? '').toString().toLowerCase();
        if (!mark.contains(q)) return false;
      }
      return true;
    }).toList()
      ..sort((a, b) => (a.levelId ?? 0).compareTo(b.levelId ?? 0));

    if (filtered.isEmpty) {
      return const Center(child: Text('Ko\'rsatilgan filtr bo\'yicha oynalar topilmadi.'));
    }

    final allIds = <int>[];
    var count = 0;
    var totalArea = 0.0;
    for (final win in filtered) {
      final id = win.elementId ?? win.hashCode;
      allIds.add(id);
      final params = OpeningElementParameters.fromObject(win);
      final a = (params.widthMeters ?? win.bounds.width) * (params.heightMeters ?? win.bounds.height);
      if (!excludedElementIds.contains(id)) {
        count += 1;
        totalArea += a;
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  '${filtered.length} ta oyna',
                  style: Theme.of(context).textTheme.bodySmall,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              TextButton.icon(
                icon: const Icon(Icons.check_box_outlined, size: 16),
                label: const Text('Barchasini kiritish'),
                onPressed: onIncludeAll,
              ),
              TextButton.icon(
                icon: const Icon(Icons.check_box_outline_blank, size: 16),
                label: const Text('Barchasini chiqarish'),
                onPressed: () => onExcludeAll(allIds),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.vertical,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                columns: const <DataColumn>[
                  DataColumn(label: Text('Hisobda?')),
                  DataColumn(label: Text('Mark')),
                  DataColumn(label: Text('Qavat')),
                  DataColumn(label: Text('Kenglik (mm)')),
                  DataColumn(label: Text('Balandlik (mm)')),
                  DataColumn(label: Text('Tokcha (mm)')),
                  DataColumn(label: Text('Maydoni (m²)')),
                  DataColumn(label: Text('Asosiy devor')),
                ],
                rows: <DataRow>[
                  for (var i = 0; i < filtered.length; i++)
                    _buildWindowRow(context, filtered[i], i + 1),
                ],
              ),
            ),
          ),
        ),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            border: Border(top: BorderSide(color: Theme.of(context).colorScheme.outlineVariant)),
          ),
          child: Text(
            'HISOBGA OLINGAN JAMI: $count ta oyna · ${totalArea.toStringAsFixed(2)} m²',
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: Theme.of(context).colorScheme.primary,
                ),
          ),
        ),
      ],
    );
  }

  DataRow _buildWindowRow(BuildContext context, RenderSceneObject win, int index) {
    final id = win.elementId ?? win.hashCode;
    final isExcluded = excludedElementIds.contains(id);
    final params = OpeningElementParameters.fromObject(win);
    final w = ((params.widthMeters ?? win.bounds.width) * 1000).toStringAsFixed(0);
    final h = ((params.heightMeters ?? win.bounds.height) * 1000).toStringAsFixed(0);
    final sill = ((params.sillHeightMeters ?? 0.8) * 1000).toStringAsFixed(0);
    final a = ((params.widthMeters ?? win.bounds.width) * (params.heightMeters ?? win.bounds.height)).toStringAsFixed(2);
    final mark = win.metadata['mark']?.toString().isNotEmpty == true
        ? win.metadata['mark'].toString()
        : 'W-${index.toString().padLeft(2, '0')}';
    final textStyle = isExcluded
        ? TextStyle(
            color: Theme.of(context).colorScheme.outline,
            decoration: TextDecoration.lineThrough,
          )
        : null;

    return DataRow(
      selected: !isExcluded,
      cells: <DataCell>[
        DataCell(
          Checkbox(
            value: !isExcluded,
            onChanged: (_) => onToggleExclusion(id),
          ),
        ),
        DataCell(Text(mark, style: textStyle)),
        DataCell(Text(scene.levelById(win.levelId)?.name ?? 'Unassigned', style: textStyle)),
        DataCell(Text(w, style: textStyle)),
        DataCell(Text(h, style: textStyle)),
        DataCell(Text(sill, style: textStyle)),
        DataCell(Text(a, style: textStyle)),
        DataCell(Text('${params.hostWallId ?? '-'}', style: textStyle)),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Dynamic Quantity Takeoff / Cost Schedule Table
// ---------------------------------------------------------------------------
class _QuantityScheduleTable extends StatelessWidget {
  const _QuantityScheduleTable({
    required this.summary,
    required this.catalog,
    required this.onOpenCatalogSettings,
  });

  final RenderSceneEstimateSummary summary;
  final RenderSceneEstimateCatalog catalog;
  final VoidCallback onOpenCatalogSettings;

  @override
  Widget build(BuildContext context) {
    final rows = <({String label, String quantity, String unit, String unitCost, String totalCost})>[
      (
        label: 'Xonalar (Rooms count)',
        quantity: summary.roomCount.toString(),
        unit: 'ta',
        unitCost: '—',
        totalCost: '—',
      ),
      (
        label: 'Xonalar umumiy maydoni (Room area)',
        quantity: summary.totalRoomArea.toStringAsFixed(2),
        unit: 'm²',
        unitCost: '—',
        totalCost: '—',
      ),
      (
        label: 'Devorlar soni (Walls count)',
        quantity: summary.wallCount.toString(),
        unit: 'ta',
        unitCost: '—',
        totalCost: '—',
      ),
      (
        label: 'Devorlar toza hajmi (Net wall volume)',
        quantity: summary.wallNetVolume.toStringAsFixed(2),
        unit: 'm³',
        unitCost: '—',
        totalCost: '—',
      ),
      (
        label: 'G\'isht terish (Brick masonry)',
        quantity: summary.brickCount.toString(),
        unit: 'dona',
        unitCost: '\$${catalog.brickUnitCost.toStringAsFixed(2)}',
        totalCost: '\$${(summary.brickCount * catalog.brickUnitCost).toStringAsFixed(2)}',
      ),
      (
        label: 'Beton poydevor / orayopma (Concrete)',
        quantity: summary.floorConcreteVolume.toStringAsFixed(2),
        unit: 'm³',
        unitCost: '\$${catalog.concreteCostPerCubicMeter.toStringAsFixed(2)}',
        totalCost: '\$${(summary.floorConcreteVolume * catalog.concreteCostPerCubicMeter).toStringAsFixed(2)}',
      ),
      (
        label: 'Pol qoplamasi (Floor finish)',
        quantity: summary.floorArea.toStringAsFixed(2),
        unit: 'm²',
        unitCost: '\$${catalog.floorFinishCostPerSquareMeter.toStringAsFixed(2)}',
        totalCost: '\$${(summary.floorArea * catalog.floorFinishCostPerSquareMeter).toStringAsFixed(2)}',
      ),
      (
        label: 'Shift pardozlash (Ceiling finish)',
        quantity: summary.ceilingArea.toStringAsFixed(2),
        unit: 'm²',
        unitCost: '\$${catalog.ceilingCostPerSquareMeter.toStringAsFixed(2)}',
        totalCost: '\$${(summary.ceilingArea * catalog.ceilingCostPerSquareMeter).toStringAsFixed(2)}',
      ),
      (
        label: 'Eshiklar (Doors)',
        quantity: summary.doorCount.toString(),
        unit: 'dona',
        unitCost: '\$${catalog.doorUnitCost.toStringAsFixed(2)}',
        totalCost: '\$${(summary.doorCount * catalog.doorUnitCost).toStringAsFixed(2)}',
      ),
      (
        label: 'Oynalar (Windows)',
        quantity: summary.windowCount.toString(),
        unit: 'dona',
        unitCost: '\$${catalog.windowUnitCost.toStringAsFixed(2)}',
        totalCost: '\$${(summary.windowCount * catalog.windowUnitCost).toStringAsFixed(2)}',
      ),
      (
        label: 'O\'yiqlar maydoni (Opening area)',
        quantity: summary.openingArea.toStringAsFixed(2),
        unit: 'm²',
        unitCost: '—',
        totalCost: '—',
      ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  'Jonli smeta va materiallar hajmi · Istisno qilingan maydonlar hisobga kirmaydi',
                  style: Theme.of(context).textTheme.bodySmall,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              TextButton.icon(
                icon: const Icon(Icons.settings_outlined, size: 16),
                label: const Text('Birlik narxlarini sozlash'),
                onPressed: onOpenCatalogSettings,
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.vertical,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                columns: const <DataColumn>[
                  DataColumn(label: Text('Kategoriya (Material/Element)')),
                  DataColumn(label: Text('Hisoblangan miqdor')),
                  DataColumn(label: Text('Birlik')),
                  DataColumn(label: Text('Birlik narxi')),
                  DataColumn(label: Text('Jami narxi')),
                ],
                rows: <DataRow>[
                  for (final r in rows)
                    DataRow(cells: <DataCell>[
                      DataCell(Text(r.label, style: const TextStyle(fontWeight: FontWeight.w500))),
                      DataCell(Text(r.quantity)),
                      DataCell(Text(r.unit)),
                      DataCell(Text(r.unitCost)),
                      DataCell(Text(r.totalCost, style: const TextStyle(fontWeight: FontWeight.w600))),
                    ]),
                ],
              ),
            ),
          ),
        ),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.primaryContainer,
            border: Border(top: BorderSide(color: Theme.of(context).colorScheme.outlineVariant)),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              Text(
                'UMUMIY TAXMINIY SMETA BAHOSI:',
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: Theme.of(context).colorScheme.onPrimaryContainer,
                    ),
              ),
              Text(
                '\$${summary.totalCost.toStringAsFixed(2)}',
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: Theme.of(context).colorScheme.onPrimaryContainer,
                    ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// CSV Export & Modal Dialog Wrappers
// ---------------------------------------------------------------------------
Future<void> exportProjectScheduleCsv(
  BuildContext context, {
  required RenderScene scene,
  required ProjectScheduleKind kind,
  required ScheduleCsvExportService service,
  Set<int>? excludedElementIds,
  Set<int>? includedElementIds,
  int? filterLevelId,
  RenderSceneEstimateCatalog? catalog,
}) async {
  try {
    final location = await service.export(
      scene: scene,
      kind: kind,
      excludedElementIds: excludedElementIds,
      includedElementIds: includedElementIds,
      filterLevelId: filterLevelId,
      catalog: catalog,
    );
    if (location == null) return;
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('CSV eksport muvaffaqiyatli saqlandi: $location')),
      );
    }
  } catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('CSV eksportida xatolik: $error')),
      );
    }
  }
}

class QuantityScheduleDialog extends StatelessWidget {
  const QuantityScheduleDialog({
    super.key,
    required this.scene,
    required this.kind,
    this.selectedElementIds = const <int>{},
  });

  final RenderScene scene;
  final ProjectScheduleKind kind;
  final Set<int> selectedElementIds;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: SizedBox(
          width: 960,
          height: 640,
          child: Column(
            children: <Widget>[
              Expanded(
                child: QuantityScheduleWorkspace(
                  scene: scene,
                  kind: kind,
                  selectedElementIds: selectedElementIds,
                  csvExportService: const ScheduleCsvExportService(
                    _DummyScheduleCsvExportPort(),
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                color: Theme.of(context).colorScheme.surfaceContainerLow,
                alignment: Alignment.centerRight,
                child: FilledButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Yopish'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

final class _DummyScheduleCsvExportPort implements ScheduleCsvExportPort {
  const _DummyScheduleCsvExportPort();

  @override
  Future<String?> saveTextFile({
    required String suggestedName,
    required String contents,
  }) async {
    return suggestedName;
  }
}
