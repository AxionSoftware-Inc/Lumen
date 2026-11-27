import 'package:flutter/material.dart';

import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../elements/application/wall_element_parameters.dart';
import 'schedule_data_table_shell.dart';

/// Clean wall schedule table showing only the data table.
class WallScheduleTable extends StatelessWidget {
  const WallScheduleTable({
    super.key,
    required this.scene,
  });

  final RenderScene scene;

  @override
  Widget build(BuildContext context) {
    final walls = scene.objects.where((o) => o.kindKey == 'wall').toList()
      ..sort((a, b) => (a.levelId ?? 0).compareTo(b.levelId ?? 0));

    if (walls.isEmpty) {
      return const Center(
        child: Text('Devorlar topilmadi.'),
      );
    }

    return ScheduleDataTableShell(
      columns: const <DataColumn>[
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
        for (var i = 0; i < walls.length; i++)
          _buildWallRow(context, walls[i], i + 1),
      ],
    );
  }

  DataRow _buildWallRow(
    BuildContext context,
    RenderSceneObject wall,
    int index,
  ) {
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

    final levelName = scene.levelById(wall.levelId)?.name ?? 'Unassigned';

    return DataRow(
      cells: <DataCell>[
        DataCell(Text('${wall.elementId ?? index}')),
        DataCell(Text(params.wallTypeCategory ?? 'Standard Wall',
            style: const TextStyle(fontWeight: FontWeight.w500))),
        DataCell(Text(levelName)),
        DataCell(Text(th)),
        DataCell(Text(l)),
        DataCell(Text(h)),
        DataCell(Text(a)),
        DataCell(Text(v)),
      ],
    );
  }
}
