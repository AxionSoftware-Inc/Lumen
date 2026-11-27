import 'package:flutter/material.dart';

import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../core/application/render_scene/render_scene_room_analysis.dart';
import '../../../elements/application/parameters/room_element_parameters.dart';
import 'schedule_data_table_shell.dart';

/// Interactive room schedule table supporting inclusion/exclusion toggles.
class RoomScheduleTable extends StatelessWidget {
  const RoomScheduleTable({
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
    var rooms = scene.objects.where((o) => o.kindKey == 'room').toList();
    if (rooms.isEmpty) {
      rooms = RenderSceneRoomDetector.detectRooms(scene)
          .objects
          .where((o) => o.kindKey == 'room')
          .toList();
    }

    final filteredRooms = rooms.where((room) {
      if (filterLevelId != null &&
          room.levelId != null &&
          room.levelId != filterLevelId) {
        return false;
      }
      final elementId = room.elementId ?? room.hashCode;
      if (includedElementIds != null &&
          !includedElementIds!.contains(elementId)) {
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
      final area =
          params.areaSquareMeters ?? (room.bounds.width * room.bounds.depth);
      if (excludedElementIds.contains(id)) {
        totalExcludedArea += area;
      } else {
        totalIncludedArea += area;
      }
    }

    return ScheduleDataTableShell(
      headerText:
          '${filteredRooms.length} ta xona ko\'rsatilmoqda · Maydonni hisoblash yoki hisobdan chiqarish uchun katakchani bosing',
      onIncludeAll: onIncludeAll,
      onExcludeAll: () => onExcludeAll(allIds),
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
      footer: Row(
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
    );
  }

  DataRow _buildRoomRow(
    BuildContext context,
    RenderSceneObject room,
    int index,
  ) {
    final id = room.elementId ?? room.hashCode;
    final isExcluded = excludedElementIds.contains(id);
    final params = RoomElementParameters.fromObject(room);
    final name = params.name.isNotEmpty ? params.name : 'Xona $index';
    final number = params.number.isNotEmpty ? params.number : '$index';
    final area =
        params.areaSquareMeters ?? (room.bounds.width * room.bounds.depth);
    final perimeter = params.perimeterMeters ??
        ((room.bounds.width + room.bounds.depth) * 2.0);
    final finish = room.metadata['floor_finish']?.toString() ??
        room.metadata['finish']?.toString() ??
        (name.toLowerCase().contains('hammom') ||
                name.toLowerCase().contains('bath') ||
                name.toLowerCase().contains('oshxona') ||
                name.toLowerCase().contains('kitchen')
            ? 'Keramik plitka'
            : 'Laminat / Parket');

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
        DataCell(Text(number, style: textStyle)),
        DataCell(
          Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(name, style: textStyle),
              if (isExcluded) ...<Widget>[
                const SizedBox(width: 6),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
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
        DataCell(
          Text(scene.levelById(room.levelId)?.name ?? '1-qavat',
              style: textStyle),
        ),
        DataCell(Text('${area.round()}', style: textStyle)),
        DataCell(Text(perimeter.toStringAsFixed(2), style: textStyle)),
        DataCell(
          Text(
            '${RenderSceneRoomDetector.roomBoundaryWallIds(room).length}',
            style: textStyle,
          ),
        ),
        DataCell(Text(finish, style: textStyle)),
      ],
    );
  }
}
