import 'package:flutter/material.dart';

import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../core/application/render_scene/render_scene_room_analysis.dart';
import '../../../elements/application/parameters/room_element_parameters.dart';
import 'schedule_data_table_shell.dart';

/// Clean room schedule table showing only the data table.
class RoomScheduleTable extends StatelessWidget {
  const RoomScheduleTable({
    super.key,
    required this.scene,
  });

  final RenderScene scene;

  @override
  Widget build(BuildContext context) {
    var rooms = scene.objects.where((o) => o.kindKey == 'room').toList();
    if (rooms.isEmpty) {
      rooms = RenderSceneRoomDetector.detectRooms(scene)
          .objects
          .where((o) => o.kindKey == 'room')
          .toList();
    }

    if (rooms.isEmpty) {
      return const Center(
        child: Text('Xonalar topilmadi.'),
      );
    }

    final sortedRooms = List<RenderSceneObject>.from(rooms)
      ..sort((a, b) => (a.levelId ?? 0).compareTo(b.levelId ?? 0));

    return ScheduleDataTableShell(
      columns: const <DataColumn>[
        DataColumn(label: Text('No.')),
        DataColumn(label: Text('Xona nomi')),
        DataColumn(label: Text('Qavat')),
        DataColumn(label: Text('Maydoni (m²)')),
        DataColumn(label: Text('Perimetri (m)')),
        DataColumn(label: Text('Devorlar')),
        DataColumn(label: Text('Qoplamasi')),
      ],
      rows: <DataRow>[
        for (var i = 0; i < sortedRooms.length; i++)
          _buildRoomRow(context, sortedRooms[i], i + 1),
      ],
    );
  }

  DataRow _buildRoomRow(
    BuildContext context,
    RenderSceneObject room,
    int index,
  ) {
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

    final levelName = scene.levelById(room.levelId)?.name ?? '1-qavat';
    final wallCount =
        RenderSceneRoomDetector.roomBoundaryWallIds(room).length;

    return DataRow(
      cells: <DataCell>[
        DataCell(Text(number)),
        DataCell(Text(name, style: const TextStyle(fontWeight: FontWeight.w500))),
        DataCell(Text(levelName)),
        DataCell(Text(area.toStringAsFixed(2))),
        DataCell(Text(perimeter.toStringAsFixed(2))),
        DataCell(Text('$wallCount ta devor')),
        DataCell(Text(finish)),
      ],
    );
  }
}
