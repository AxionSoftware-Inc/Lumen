import 'package:flutter/material.dart';

import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../elements/application/wall_element_parameters.dart';
import 'schedule_data_table_shell.dart';

/// Interactive wall schedule table supporting inclusion/exclusion toggles.
class WallScheduleTable extends StatelessWidget {
  const WallScheduleTable({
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
    final walls = scene.objects.where((o) => o.kindKey == 'wall').toList();
    final filtered = walls.where((wall) {
      if (filterLevelId != null &&
          wall.levelId != null &&
          wall.levelId != filterLevelId) {
        return false;
      }
      final id = wall.elementId ?? wall.hashCode;
      if (includedElementIds != null && !includedElementIds!.contains(id)) {
        return false;
      }
      if (searchQuery.isNotEmpty) {
        final q = searchQuery.toLowerCase();
        final type =
            WallElementParameters.fromObject(wall).wallTypeCategory?.toLowerCase() ??
                '';
        final mark = (wall.elementId ?? '').toString();
        if (!type.contains(q) && !mark.contains(q)) return false;
      }
      return true;
    }).toList()
      ..sort((a, b) => (a.levelId ?? 0).compareTo(b.levelId ?? 0));

    if (filtered.isEmpty) {
      return const Center(
        child: Text('Ko\'rsatilgan filtr bo\'yicha devorlar topilmadi.'),
      );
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

    return ScheduleDataTableShell(
      headerText: '${filtered.length} ta devor ko\'rsatilmoqda',
      onIncludeAll: onIncludeAll,
      onExcludeAll: () => onExcludeAll(allIds),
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
      footer: Text(
        'HISOBGA OLINGAN JAMI: ${totalArea.toStringAsFixed(2)} m² devor maydoni · ${totalVolume.toStringAsFixed(2)} m³ hajm',
        style: Theme.of(context).textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.bold,
              color: Theme.of(context).colorScheme.primary,
            ),
      ),
    );
  }

  DataRow _buildWallRow(
    BuildContext context,
    RenderSceneObject wall,
    int index,
  ) {
    final id = wall.elementId ?? wall.hashCode;
    final isExcluded = excludedElementIds.contains(id);
    final params = WallElementParameters.fromObject(wall);
    final th = (params.thicknessMeters * 1000).toStringAsFixed(0);
    final l = params.lengthMeters.toStringAsFixed(2);
    final h = (params.heightMeters ?? 2.8).toStringAsFixed(2);
    final a = (params.lengthMeters * (params.heightMeters ?? 2.8))
        .toStringAsFixed(2);
    final v = (params.lengthMeters *
            (params.heightMeters ?? 2.8) *
            params.thicknessMeters)
        .toStringAsFixed(2);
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
        DataCell(Text('${wall.elementId ?? index}', style: textStyle)),
        DataCell(
          Text(params.wallTypeCategory ?? 'Standard Wall', style: textStyle),
        ),
        DataCell(
          Text(scene.levelById(wall.levelId)?.name ?? 'Unassigned',
              style: textStyle),
        ),
        DataCell(Text(th, style: textStyle)),
        DataCell(Text(l, style: textStyle)),
        DataCell(Text(h, style: textStyle)),
        DataCell(Text(a, style: textStyle)),
        DataCell(Text(v, style: textStyle)),
      ],
    );
  }
}
