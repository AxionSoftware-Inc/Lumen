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

class QuantityScheduleWorkspace extends StatelessWidget {
  const QuantityScheduleWorkspace({
    super.key,
    required this.scene,
    required this.kind,
    required this.csvExportService,
  });

  final RenderScene scene;
  final ProjectScheduleKind kind;
  final ScheduleCsvExportService csvExportService;

  @override
  Widget build(BuildContext context) {
    final title = switch (kind) {
      ProjectScheduleKind.rooms => 'Room schedule',
      ProjectScheduleKind.quantities => 'Quantity takeoff',
      ProjectScheduleKind.doors => 'Door schedule',
      ProjectScheduleKind.windows => 'Window schedule',
      ProjectScheduleKind.walls => 'Wall schedule',
    };
    final icon = switch (kind) {
      ProjectScheduleKind.rooms => Icons.meeting_room_outlined,
      ProjectScheduleKind.quantities => Icons.calculate_outlined,
      ProjectScheduleKind.doors => Icons.door_front_door_outlined,
      ProjectScheduleKind.windows => Icons.window_outlined,
      ProjectScheduleKind.walls => Icons.view_column_outlined,
    };
    return Material(
      color: Theme.of(context).colorScheme.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Container(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 12),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerLow,
              border: Border(
                bottom: BorderSide(
                  color: Theme.of(context).colorScheme.outlineVariant,
                ),
              ),
            ),
            child: Row(
              children: <Widget>[
                Icon(icon),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(title,
                          style: Theme.of(context).textTheme.titleMedium),
                      Text(
                        'BIM Schedule · Calculated on demand in the background',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                FilledButton.tonalIcon(
                  onPressed: () => exportProjectScheduleCsv(
                    context,
                    scene: scene,
                    kind: kind,
                    service: csvExportService,
                  ),
                  icon: const Icon(Icons.file_download_outlined, size: 18),
                  label: const Text('Export CSV'),
                ),
              ],
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Card(
                clipBehavior: Clip.antiAlias,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: _ScheduleFutureBody(scene: scene, kind: kind),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ScheduleFutureBody extends StatelessWidget {
  const _ScheduleFutureBody({required this.scene, required this.kind});

  final RenderScene scene;
  final ProjectScheduleKind kind;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<QuantityScheduleResult>(
      future: QuantityScheduleService.forScene(scene),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(
            child: SelectableText(
                'Schedule calculation failed: ${snapshot.error}'),
          );
        }
        final result = snapshot.data;
        if (result == null) {
          return const Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                CircularProgressIndicator(),
                SizedBox(height: 12),
                Text('Calculating BIM schedule in background…'),
              ],
            ),
          );
        }
        return switch (kind) {
          ProjectScheduleKind.rooms =>
            _RoomScheduleTable(scene: result.detectedScene),
          ProjectScheduleKind.quantities =>
            _QuantityScheduleTable(summary: result.summary),
          ProjectScheduleKind.doors => _DoorScheduleTable(scene: scene),
          ProjectScheduleKind.windows => _WindowScheduleTable(scene: scene),
          ProjectScheduleKind.walls => _WallScheduleTable(scene: scene),
        };
      },
    );
  }
}

Future<void> exportProjectScheduleCsv(
  BuildContext context, {
  required RenderScene scene,
  required ProjectScheduleKind kind,
  required ScheduleCsvExportService service,
}) async {
  try {
    final location = await service.export(scene: scene, kind: kind);
    if (location == null) return;
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('CSV exported: $location')),
      );
    }
  } catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('CSV export failed: $error')),
      );
    }
  }
}

class QuantityScheduleDialog extends StatelessWidget {
  const QuantityScheduleDialog({
    super.key,
    required this.scene,
    required this.kind,
  });

  final RenderScene scene;
  final ProjectScheduleKind kind;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Row(
        children: <Widget>[
          Icon(kind == ProjectScheduleKind.rooms
              ? Icons.meeting_room_outlined
              : Icons.table_chart_outlined),
          const SizedBox(width: 10),
          Text(kind == ProjectScheduleKind.rooms
              ? 'Room schedule'
              : 'Quantity takeoff'),
        ],
      ),
      content: SizedBox(
        width: 760,
        height: 520,
        child: _ScheduleFutureBody(scene: scene, kind: kind),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

class _RoomScheduleTable extends StatefulWidget {
  const _RoomScheduleTable({required this.scene});

  final RenderScene scene;

  @override
  State<_RoomScheduleTable> createState() => _RoomScheduleTableState();
}

class _RoomScheduleTableState extends State<_RoomScheduleTable> {
  late List<RenderSceneObject> _rooms;
  late _RoomScheduleDataSource _source;

  @override
  void initState() {
    super.initState();
    _rebuildSource();
  }

  @override
  void didUpdateWidget(covariant _RoomScheduleTable oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.scene, widget.scene)) {
      _source.dispose();
      _rebuildSource();
    }
  }

  void _rebuildSource() {
    _rooms = widget.scene.objects
        .where((object) => object.kindKey == 'room')
        .toList()
      ..sort((a, b) => (a.levelId ?? 0).compareTo(b.levelId ?? 0));
    _source = _RoomScheduleDataSource(widget.scene, _rooms);
  }

  @override
  void dispose() {
    _source.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_rooms.isEmpty) {
      return const Center(
        child: Text(
            'No closed room boundaries found. Use the Room tool after closing the walls.'),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          '${_rooms.length} room(s) · rows are built page-by-page',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 10),
        Expanded(
          child: SingleChildScrollView(
            child: PaginatedDataTable(
              header: const Text('Rooms'),
              showFirstLastButtons: true,
              showEmptyRows: false,
              rowsPerPage: 25,
              columns: const <DataColumn>[
                DataColumn(label: Text('#')),
                DataColumn(label: Text('Level')),
                DataColumn(label: Text('Area (m²)')),
                DataColumn(label: Text('Perimeter (m)')),
                DataColumn(label: Text('Boundary walls')),
              ],
              source: _source,
            ),
          ),
        ),
      ],
    );
  }
}

class _RoomScheduleDataSource extends DataTableSource {
  _RoomScheduleDataSource(this.scene, this.rooms);

  final RenderScene scene;
  final List<RenderSceneObject> rooms;

  @override
  DataRow? getRow(int index) {
    if (index < 0 || index >= rooms.length) return null;
    final room = rooms[index];
    final parameters = RoomElementParameters.fromObject(room);
    final area =
        parameters.areaSquareMeters ?? room.bounds.width * room.bounds.depth;
    final perimeter = parameters.perimeterMeters ??
        (room.bounds.width + room.bounds.depth) * 2.0;
    final level = scene.levelById(room.levelId)?.name ?? 'Unassigned';
    return DataRow.byIndex(
      index: index,
      cells: <DataCell>[
        DataCell(Text('${index + 1}')),
        DataCell(Text(level)),
        DataCell(Text(area.toStringAsFixed(2))),
        DataCell(Text(perimeter.toStringAsFixed(2))),
        DataCell(Text(
          RenderSceneEditor.roomBoundaryWallIds(room).length.toString(),
        )),
      ],
    );
  }

  @override
  bool get isRowCountApproximate => false;

  @override
  int get rowCount => rooms.length;

  @override
  int get selectedRowCount => 0;
}

class _QuantityScheduleTable extends StatelessWidget {
  const _QuantityScheduleTable({required this.summary});

  final RenderSceneEstimateSummary summary;

  @override
  Widget build(BuildContext context) {
    final rows = <({String label, String quantity, String unit})>[
      (label: 'Rooms', quantity: summary.roomCount.toString(), unit: 'pcs'),
      (
        label: 'Room area',
        quantity: summary.totalRoomArea.toStringAsFixed(2),
        unit: 'm²'
      ),
      (label: 'Walls', quantity: summary.wallCount.toString(), unit: 'pcs'),
      (
        label: 'Net wall volume',
        quantity: summary.wallNetVolume.toStringAsFixed(2),
        unit: 'm³'
      ),
      (
        label: 'Brick masonry',
        quantity: summary.brickCount.toString(),
        unit: 'pcs'
      ),
      (label: 'Floors', quantity: summary.floorCount.toString(), unit: 'pcs'),
      (
        label: 'Floor area',
        quantity: summary.floorArea.toStringAsFixed(2),
        unit: 'm²'
      ),
      (
        label: 'Concrete',
        quantity: summary.floorConcreteVolume.toStringAsFixed(2),
        unit: 'm³'
      ),
      (
        label: 'Ceilings',
        quantity: summary.ceilingCount.toString(),
        unit: 'pcs'
      ),
      (
        label: 'Ceiling area',
        quantity: summary.ceilingArea.toStringAsFixed(2),
        unit: 'm²'
      ),
      (label: 'Doors', quantity: summary.doorCount.toString(), unit: 'pcs'),
      (label: 'Windows', quantity: summary.windowCount.toString(), unit: 'pcs'),
      (
        label: 'Opening area',
        quantity: summary.openingArea.toStringAsFixed(2),
        unit: 'm²'
      ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text('Live quantities from the requested model snapshot',
            style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 10),
        Expanded(
          child: SingleChildScrollView(
            child: DataTable(
              columns: const <DataColumn>[
                DataColumn(label: Text('Category')),
                DataColumn(label: Text('Quantity')),
                DataColumn(label: Text('Unit')),
              ],
              rows: <DataRow>[
                for (final row in rows)
                  DataRow(cells: <DataCell>[
                    DataCell(Text(row.label)),
                    DataCell(Text(row.quantity)),
                    DataCell(Text(row.unit)),
                  ]),
              ],
            ),
          ),
        ),
        const Divider(),
        Align(
          alignment: Alignment.centerRight,
          child: Text(
              'Estimated total: \$${summary.totalCost.toStringAsFixed(2)}',
              style: Theme.of(context).textTheme.titleMedium),
        ),
      ],
    );
  }
}

class _DoorScheduleTable extends StatelessWidget {
  const _DoorScheduleTable({required this.scene});

  final RenderScene scene;

  @override
  Widget build(BuildContext context) {
    final doors = scene.objects
        .where((o) => o.kindKey == 'door')
        .toList()
      ..sort((a, b) => (a.levelId ?? 0).compareTo(b.levelId ?? 0));

    if (doors.isEmpty) {
      return const Center(child: Text('No doors placed in project yet.'));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          '${doors.length} door(s) in project · BIM schedule',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 10),
        Expanded(
          child: SingleChildScrollView(
            child: DataTable(
              columns: const <DataColumn>[
                DataColumn(label: Text('Mark')),
                DataColumn(label: Text('Level')),
                DataColumn(label: Text('Width (mm)')),
                DataColumn(label: Text('Height (mm)')),
                DataColumn(label: Text('Area (m²)')),
                DataColumn(label: Text('Fire rating')),
                DataColumn(label: Text('Host wall')),
              ],
              rows: <DataRow>[
                for (var i = 0; i < doors.length; i++)
                  DataRow(
                    cells: <DataCell>[
                      DataCell(Text('D-${(i + 1).toString().padLeft(2, '0')}',
                          style: const TextStyle(fontWeight: FontWeight.w600))),
                      DataCell(Text(
                          scene.levelById(doors[i].levelId)?.name ?? 'Unassigned')),
                      DataCell(Text(
                        ((OpeningElementParameters.fromObject(doors[i]).widthMeters ??
                                    doors[i].bounds.width) *
                                1000)
                            .toStringAsFixed(0),
                      )),
                      DataCell(Text(
                        ((OpeningElementParameters.fromObject(doors[i]).heightMeters ??
                                    doors[i].bounds.height) *
                                1000)
                            .toStringAsFixed(0),
                      )),
                      DataCell(Text(
                        ((OpeningElementParameters.fromObject(doors[i]).widthMeters ??
                                    doors[i].bounds.width) *
                                (OpeningElementParameters.fromObject(doors[i])
                                        .heightMeters ??
                                    doors[i].bounds.height))
                            .toStringAsFixed(2),
                      )),
                      DataCell(Text(
                          '${doors[i].metadata['property.FireRating'] ?? doors[i].metadata['FireRating'] ?? 'EI 30'}')),
                      DataCell(Text(
                          '${OpeningElementParameters.fromObject(doors[i]).hostWallId ?? '-'}')),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _WindowScheduleTable extends StatelessWidget {
  const _WindowScheduleTable({required this.scene});

  final RenderScene scene;

  @override
  Widget build(BuildContext context) {
    final windows = scene.objects
        .where((o) => o.kindKey == 'window')
        .toList()
      ..sort((a, b) => (a.levelId ?? 0).compareTo(b.levelId ?? 0));

    if (windows.isEmpty) {
      return const Center(child: Text('No windows placed in project yet.'));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          '${windows.length} window(s) in project · BIM schedule',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 10),
        Expanded(
          child: SingleChildScrollView(
            child: DataTable(
              columns: const <DataColumn>[
                DataColumn(label: Text('Mark')),
                DataColumn(label: Text('Level')),
                DataColumn(label: Text('Width (mm)')),
                DataColumn(label: Text('Height (mm)')),
                DataColumn(label: Text('Sill (mm)')),
                DataColumn(label: Text('Area (m²)')),
                DataColumn(label: Text('Host wall')),
              ],
              rows: <DataRow>[
                for (var i = 0; i < windows.length; i++)
                  DataRow(
                    cells: <DataCell>[
                      DataCell(Text('W-${(i + 1).toString().padLeft(2, '0')}',
                          style: const TextStyle(fontWeight: FontWeight.w600))),
                      DataCell(Text(
                          scene.levelById(windows[i].levelId)?.name ?? 'Unassigned')),
                      DataCell(Text(
                        ((OpeningElementParameters.fromObject(windows[i]).widthMeters ??
                                    windows[i].bounds.width) *
                                1000)
                            .toStringAsFixed(0),
                      )),
                      DataCell(Text(
                        ((OpeningElementParameters.fromObject(windows[i]).heightMeters ??
                                    windows[i].bounds.height) *
                                1000)
                            .toStringAsFixed(0),
                      )),
                      DataCell(Text(
                        ((OpeningElementParameters.fromObject(windows[i])
                                        .sillHeightMeters ??
                                    0.8) *
                                1000)
                            .toStringAsFixed(0),
                      )),
                      DataCell(Text(
                        ((OpeningElementParameters.fromObject(windows[i]).widthMeters ??
                                    windows[i].bounds.width) *
                                (OpeningElementParameters.fromObject(windows[i])
                                        .heightMeters ??
                                    windows[i].bounds.height))
                            .toStringAsFixed(2),
                      )),
                      DataCell(Text(
                          '${OpeningElementParameters.fromObject(windows[i]).hostWallId ?? '-'}')),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _WallScheduleTable extends StatelessWidget {
  const _WallScheduleTable({required this.scene});

  final RenderScene scene;

  @override
  Widget build(BuildContext context) {
    final walls = scene.objects
        .where((o) => o.kindKey == 'wall')
        .toList()
      ..sort((a, b) => (a.levelId ?? 0).compareTo(b.levelId ?? 0));

    if (walls.isEmpty) {
      return const Center(child: Text('No walls placed in project yet.'));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          '${walls.length} wall(s) in project · BIM schedule',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 10),
        Expanded(
          child: SingleChildScrollView(
            child: DataTable(
              columns: const <DataColumn>[
                DataColumn(label: Text('#')),
                DataColumn(label: Text('Type')),
                DataColumn(label: Text('Level')),
                DataColumn(label: Text('Thickness (mm)')),
                DataColumn(label: Text('Length (m)')),
                DataColumn(label: Text('Height (m)')),
                DataColumn(label: Text('Gross area (m²)')),
                DataColumn(label: Text('Volume (m³)')),
              ],
              rows: <DataRow>[
                for (var i = 0; i < walls.length; i++)
                  DataRow(
                    cells: <DataCell>[
                      DataCell(Text('${walls[i].elementId ?? (i + 1)}')),
                      DataCell(Text(WallElementParameters.fromObject(walls[i])
                              .wallTypeCategory ??
                          'Standard Wall')),
                      DataCell(Text(
                          scene.levelById(walls[i].levelId)?.name ?? 'Unassigned')),
                      DataCell(Text((WallElementParameters.fromObject(walls[i])
                                  .thicknessMeters *
                              1000)
                          .toStringAsFixed(0))),
                      DataCell(Text(WallElementParameters.fromObject(walls[i])
                          .lengthMeters
                          .toStringAsFixed(2))),
                      DataCell(Text((WallElementParameters.fromObject(walls[i])
                                  .heightMeters ??
                              2.8)
                          .toStringAsFixed(2))),
                      DataCell(Text((WallElementParameters.fromObject(walls[i])
                                  .lengthMeters *
                              (WallElementParameters.fromObject(walls[i])
                                      .heightMeters ??
                                  2.8))
                          .toStringAsFixed(2))),
                      DataCell(Text((WallElementParameters.fromObject(walls[i])
                                  .lengthMeters *
                              (WallElementParameters.fromObject(walls[i])
                                      .heightMeters ??
                                  2.8) *
                              WallElementParameters.fromObject(walls[i])
                                  .thicknessMeters)
                          .toStringAsFixed(2))),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
