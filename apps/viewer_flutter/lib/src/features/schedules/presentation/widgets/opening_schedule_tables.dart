import 'package:flutter/material.dart';

import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../elements/application/opening_element_parameters.dart';
import 'schedule_data_table_shell.dart';

/// Clean door schedule table showing only the data table.
class DoorScheduleTable extends StatelessWidget {
  const DoorScheduleTable({
    super.key,
    required this.scene,
  });

  final RenderScene scene;

  @override
  Widget build(BuildContext context) {
    final doors = scene.objects.where((o) => o.kindKey == 'door').toList()
      ..sort((a, b) => (a.levelId ?? 0).compareTo(b.levelId ?? 0));

    if (doors.isEmpty) {
      return const Center(
        child: Text('Eshiklar topilmadi.'),
      );
    }

    return ScheduleDataTableShell(
      columns: const <DataColumn>[
        DataColumn(label: Text('Mark')),
        DataColumn(label: Text('Qavat')),
        DataColumn(label: Text('Kenglik (mm)')),
        DataColumn(label: Text('Balandlik (mm)')),
        DataColumn(label: Text('Maydoni (m²)')),
        DataColumn(label: Text('Yong\'inga chidamlilik')),
        DataColumn(label: Text('Asosiy devor')),
      ],
      rows: <DataRow>[
        for (var i = 0; i < doors.length; i++)
          _buildDoorRow(context, doors[i], i + 1),
      ],
    );
  }

  DataRow _buildDoorRow(BuildContext context, RenderSceneObject d, int index) {
    final params = OpeningElementParameters.fromObject(d);
    final w =
        ((params.widthMeters ?? d.bounds.width) * 1000).toStringAsFixed(0);
    final h =
        ((params.heightMeters ?? d.bounds.height) * 1000).toStringAsFixed(0);
    final a = ((params.widthMeters ?? d.bounds.width) *
            (params.heightMeters ?? d.bounds.height))
        .toStringAsFixed(2);
    final fire = d.metadata['property.FireRating'] ??
        d.metadata['FireRating'] ??
        'EI 30';
    final mark = d.metadata['mark']?.toString().isNotEmpty == true
        ? d.metadata['mark'].toString()
        : 'D-${index.toString().padLeft(2, '0')}';
    final levelName = scene.levelById(d.levelId)?.name ?? 'Unassigned';

    return DataRow(
      cells: <DataCell>[
        DataCell(Text(mark, style: const TextStyle(fontWeight: FontWeight.w500))),
        DataCell(Text(levelName)),
        DataCell(Text(w)),
        DataCell(Text(h)),
        DataCell(Text(a)),
        DataCell(Text('$fire')),
        DataCell(Text('${params.hostWallId ?? '-'}')),
      ],
    );
  }
}

/// Clean window schedule table showing only the data table.
class WindowScheduleTable extends StatelessWidget {
  const WindowScheduleTable({
    super.key,
    required this.scene,
  });

  final RenderScene scene;

  @override
  Widget build(BuildContext context) {
    final windows = scene.objects.where((o) => o.kindKey == 'window').toList()
      ..sort((a, b) => (a.levelId ?? 0).compareTo(b.levelId ?? 0));

    if (windows.isEmpty) {
      return const Center(
        child: Text('Oynalar topilmadi.'),
      );
    }

    return ScheduleDataTableShell(
      columns: const <DataColumn>[
        DataColumn(label: Text('Mark')),
        DataColumn(label: Text('Qavat')),
        DataColumn(label: Text('Kenglik (mm)')),
        DataColumn(label: Text('Balandlik (mm)')),
        DataColumn(label: Text('Tokcha (mm)')),
        DataColumn(label: Text('Maydoni (m²)')),
        DataColumn(label: Text('Asosiy devor')),
      ],
      rows: <DataRow>[
        for (var i = 0; i < windows.length; i++)
          _buildWindowRow(context, windows[i], i + 1),
      ],
    );
  }

  DataRow _buildWindowRow(
    BuildContext context,
    RenderSceneObject win,
    int index,
  ) {
    final params = OpeningElementParameters.fromObject(win);
    final w =
        ((params.widthMeters ?? win.bounds.width) * 1000).toStringAsFixed(0);
    final h =
        ((params.heightMeters ?? win.bounds.height) * 1000).toStringAsFixed(0);
    final sill =
        ((params.sillHeightMeters ?? 0.8) * 1000).toStringAsFixed(0);
    final a = ((params.widthMeters ?? win.bounds.width) *
            (params.heightMeters ?? win.bounds.height))
        .toStringAsFixed(2);
    final mark = win.metadata['mark']?.toString().isNotEmpty == true
        ? win.metadata['mark'].toString()
        : 'W-${index.toString().padLeft(2, '0')}';
    final levelName = scene.levelById(win.levelId)?.name ?? 'Unassigned';

    return DataRow(
      cells: <DataCell>[
        DataCell(Text(mark, style: const TextStyle(fontWeight: FontWeight.w500))),
        DataCell(Text(levelName)),
        DataCell(Text(w)),
        DataCell(Text(h)),
        DataCell(Text(sill)),
        DataCell(Text(a)),
        DataCell(Text('${params.hostWallId ?? '-'}')),
      ],
    );
  }
}
