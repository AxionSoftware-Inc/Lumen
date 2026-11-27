import 'package:flutter/material.dart';

import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../elements/application/opening_element_parameters.dart';
import 'schedule_data_table_shell.dart';

List<RenderSceneObject> _filterOpenings({
  required RenderScene scene,
  required String kindKey,
  required int? filterLevelId,
  required String searchQuery,
  required Set<int>? includedElementIds,
}) {
  return scene.objects.where((obj) {
    if (obj.kindKey != kindKey) return false;
    if (filterLevelId != null &&
        obj.levelId != null &&
        obj.levelId != filterLevelId) {
      return false;
    }
    final id = obj.elementId ?? obj.hashCode;
    if (includedElementIds != null && !includedElementIds.contains(id)) {
      return false;
    }
    if (searchQuery.isNotEmpty) {
      final q = searchQuery.toLowerCase();
      final mark = (obj.metadata['mark'] ?? '').toString().toLowerCase();
      if (!mark.contains(q)) return false;
    }
    return true;
  }).toList()
    ..sort((a, b) => (a.levelId ?? 0).compareTo(b.levelId ?? 0));
}

/// Interactive door schedule table.
class DoorScheduleTable extends StatelessWidget {
  const DoorScheduleTable({
    super.key,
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
    final filtered = _filterOpenings(
      scene: scene,
      kindKey: 'door',
      filterLevelId: filterLevelId,
      searchQuery: searchQuery,
      includedElementIds: includedElementIds,
    );

    if (filtered.isEmpty) {
      return const Center(
        child: Text('Ko\'rsatilgan filtr bo\'yicha eshiklar topilmadi.'),
      );
    }

    final allIds = <int>[];
    var count = 0;
    var totalArea = 0.0;
    for (final d in filtered) {
      final id = d.elementId ?? d.hashCode;
      allIds.add(id);
      final params = OpeningElementParameters.fromObject(d);
      final a = (params.widthMeters ?? d.bounds.width) *
          (params.heightMeters ?? d.bounds.height);
      if (!excludedElementIds.contains(id)) {
        count += 1;
        totalArea += a;
      }
    }

    return ScheduleDataTableShell(
      headerText: '${filtered.length} ta eshik',
      onIncludeAll: onIncludeAll,
      onExcludeAll: () => onExcludeAll(allIds),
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
      footer: Text(
        'HISOBGA OLINGAN JAMI: $count ta eshik · ${totalArea.toStringAsFixed(2)} m²',
        style: Theme.of(context).textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.bold,
              color: Theme.of(context).colorScheme.primary,
            ),
      ),
    );
  }

  DataRow _buildDoorRow(BuildContext context, RenderSceneObject d, int index) {
    final id = d.elementId ?? d.hashCode;
    final isExcluded = excludedElementIds.contains(id);
    final params = OpeningElementParameters.fromObject(d);
    final w = ((params.widthMeters ?? d.bounds.width) * 1000).toStringAsFixed(0);
    final h =
        ((params.heightMeters ?? d.bounds.height) * 1000).toStringAsFixed(0);
    final a = ((params.widthMeters ?? d.bounds.width) *
            (params.heightMeters ?? d.bounds.height))
        .toStringAsFixed(2);
    final fire = d.metadata['property.FireRating'] ?? d.metadata['FireRating'] ?? 'EI 30';
    final mark = d.metadata['mark']?.toString().isNotEmpty == true
        ? d.metadata['mark'].toString()
        : 'D-${index.toString().padLeft(2, '0')}';
    final textStyle = ScheduleDataTableShell.excludedTextStyle(
      context,
      isExcluded,
    );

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
        DataCell(
          Text(scene.levelById(d.levelId)?.name ?? 'Unassigned',
              style: textStyle),
        ),
        DataCell(Text(w, style: textStyle)),
        DataCell(Text(h, style: textStyle)),
        DataCell(Text(a, style: textStyle)),
        DataCell(Text('$fire', style: textStyle)),
        DataCell(Text('${params.hostWallId ?? '-'}', style: textStyle)),
      ],
    );
  }
}

/// Interactive window schedule table.
class WindowScheduleTable extends StatelessWidget {
  const WindowScheduleTable({
    super.key,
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
    final filtered = _filterOpenings(
      scene: scene,
      kindKey: 'window',
      filterLevelId: filterLevelId,
      searchQuery: searchQuery,
      includedElementIds: includedElementIds,
    );

    if (filtered.isEmpty) {
      return const Center(
        child: Text('Ko\'rsatilgan filtr bo\'yicha oynalar topilmadi.'),
      );
    }

    final allIds = <int>[];
    var count = 0;
    var totalArea = 0.0;
    for (final win in filtered) {
      final id = win.elementId ?? win.hashCode;
      allIds.add(id);
      final params = OpeningElementParameters.fromObject(win);
      final a = (params.widthMeters ?? win.bounds.width) *
          (params.heightMeters ?? win.bounds.height);
      if (!excludedElementIds.contains(id)) {
        count += 1;
        totalArea += a;
      }
    }

    return ScheduleDataTableShell(
      headerText: '${filtered.length} ta oyna',
      onIncludeAll: onIncludeAll,
      onExcludeAll: () => onExcludeAll(allIds),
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
      footer: Text(
        'HISOBGA OLINGAN JAMI: $count ta oyna · ${totalArea.toStringAsFixed(2)} m²',
        style: Theme.of(context).textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.bold,
              color: Theme.of(context).colorScheme.primary,
            ),
      ),
    );
  }

  DataRow _buildWindowRow(
    BuildContext context,
    RenderSceneObject win,
    int index,
  ) {
    final id = win.elementId ?? win.hashCode;
    final isExcluded = excludedElementIds.contains(id);
    final params = OpeningElementParameters.fromObject(win);
    final w =
        ((params.widthMeters ?? win.bounds.width) * 1000).toStringAsFixed(0);
    final h =
        ((params.heightMeters ?? win.bounds.height) * 1000).toStringAsFixed(0);
    final sill = ((params.sillHeightMeters ?? 0.8) * 1000).toStringAsFixed(0);
    final a = ((params.widthMeters ?? win.bounds.width) *
            (params.heightMeters ?? win.bounds.height))
        .toStringAsFixed(2);
    final mark = win.metadata['mark']?.toString().isNotEmpty == true
        ? win.metadata['mark'].toString()
        : 'W-${index.toString().padLeft(2, '0')}';
    final textStyle = ScheduleDataTableShell.excludedTextStyle(
      context,
      isExcluded,
    );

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
        DataCell(
          Text(scene.levelById(win.levelId)?.name ?? 'Unassigned',
              style: textStyle),
        ),
        DataCell(Text(w, style: textStyle)),
        DataCell(Text(h, style: textStyle)),
        DataCell(Text(sill, style: textStyle)),
        DataCell(Text(a, style: textStyle)),
        DataCell(Text('${params.hostWallId ?? '-'}', style: textStyle)),
      ],
    );
  }
}
