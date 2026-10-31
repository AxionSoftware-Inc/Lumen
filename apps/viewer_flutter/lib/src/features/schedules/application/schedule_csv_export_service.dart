import '../../../core/application/render_scene/render_scene_models.dart';
import '../../authoring/application/scene/render_scene_editor.dart';
import '../../elements/application/opening_element_parameters.dart';
import '../../elements/application/parameters/room_element_parameters.dart';
import '../../elements/application/wall_element_parameters.dart';
import 'quantity_schedule_service.dart';
import 'render_scene_estimator.dart';
import '../domain/project_schedule_kind.dart';

/// Platform-neutral boundary for exporting a generated schedule document.
///
/// The schedule feature owns the CSV content and use-case. File pickers,
/// Android document providers and desktop filesystem details stay below this
/// port in infrastructure.
abstract interface class ScheduleCsvExportPort {
  Future<String?> saveTextFile({
    required String suggestedName,
    required String contents,
  });
}

final class ScheduleCsvExportService {
  const ScheduleCsvExportService(this._exportPort);

  final ScheduleCsvExportPort _exportPort;

  Future<String?> export({
    required RenderScene scene,
    required ProjectScheduleKind kind,
  }) async {
    final result = await QuantityScheduleService.forScene(scene);
    final suggestedName = switch (kind) {
      ProjectScheduleKind.rooms => 'room_schedule.csv',
      ProjectScheduleKind.quantities => 'quantity_takeoff.csv',
      ProjectScheduleKind.doors => 'door_schedule.csv',
      ProjectScheduleKind.windows => 'window_schedule.csv',
      ProjectScheduleKind.walls => 'wall_schedule.csv',
    };
    final contents = switch (kind) {
      ProjectScheduleKind.rooms => _roomScheduleCsv(result.detectedScene),
      ProjectScheduleKind.quantities => _quantityScheduleCsv(result.summary),
      ProjectScheduleKind.doors => _doorScheduleCsv(scene),
      ProjectScheduleKind.windows => _windowScheduleCsv(scene),
      ProjectScheduleKind.walls => _wallScheduleCsv(scene),
    };
    return _exportPort.saveTextFile(
      suggestedName: suggestedName,
      contents: contents,
    );
  }
}

String _csvCell(Object? value) {
  final text = value?.toString() ?? '';
  return '"${text.replaceAll('"', '""')}"';
}

String _doorScheduleCsv(RenderScene scene) {
  final doors = scene.objects
      .where((object) => object.kindKey == 'door')
      .toList()
    ..sort((a, b) => (a.levelId ?? 0).compareTo(b.levelId ?? 0));
  final lines = <String>[
    <String>['Mark', 'Level', 'Width (mm)', 'Height (mm)', 'Area (m2)', 'Fire Rating', 'Host Wall']
        .map(_csvCell)
        .join(','),
  ];
  for (var index = 0; index < doors.length; index += 1) {
    final door = doors[index];
    final params = OpeningElementParameters.fromObject(door);
    final w = (params.widthMeters ?? door.bounds.width) * 1000;
    final h = (params.heightMeters ?? door.bounds.height) * 1000;
    final area = (params.widthMeters ?? door.bounds.width) * (params.heightMeters ?? door.bounds.height);
    final fire = door.metadata['property.FireRating'] ?? door.metadata['FireRating'] ?? 'EI 30';
    lines.add(<Object?>[
      'D-${(index + 1).toString().padLeft(2, '0')}',
      scene.levelById(door.levelId)?.name ?? 'Unassigned',
      w.toStringAsFixed(0),
      h.toStringAsFixed(0),
      area.toStringAsFixed(2),
      fire,
      params.hostWallId?.toString() ?? '-',
    ].map(_csvCell).join(','));
  }
  return '${lines.join('\r\n')}\r\n';
}

String _windowScheduleCsv(RenderScene scene) {
  final windows = scene.objects
      .where((object) => object.kindKey == 'window')
      .toList()
    ..sort((a, b) => (a.levelId ?? 0).compareTo(b.levelId ?? 0));
  final lines = <String>[
    <String>['Mark', 'Level', 'Width (mm)', 'Height (mm)', 'Sill Height (mm)', 'Area (m2)', 'Host Wall']
        .map(_csvCell)
        .join(','),
  ];
  for (var index = 0; index < windows.length; index += 1) {
    final win = windows[index];
    final params = OpeningElementParameters.fromObject(win);
    final w = (params.widthMeters ?? win.bounds.width) * 1000;
    final h = (params.heightMeters ?? win.bounds.height) * 1000;
    final sill = (params.sillHeightMeters ?? 0.8) * 1000;
    final area = (params.widthMeters ?? win.bounds.width) * (params.heightMeters ?? win.bounds.height);
    lines.add(<Object?>[
      'W-${(index + 1).toString().padLeft(2, '0')}',
      scene.levelById(win.levelId)?.name ?? 'Unassigned',
      w.toStringAsFixed(0),
      h.toStringAsFixed(0),
      sill.toStringAsFixed(0),
      area.toStringAsFixed(2),
      params.hostWallId?.toString() ?? '-',
    ].map(_csvCell).join(','));
  }
  return '${lines.join('\r\n')}\r\n';
}

String _wallScheduleCsv(RenderScene scene) {
  final walls = scene.objects
      .where((object) => object.kindKey == 'wall')
      .toList()
    ..sort((a, b) => (a.levelId ?? 0).compareTo(b.levelId ?? 0));
  final lines = <String>[
    <String>['Wall #', 'Type', 'Level', 'Thickness (mm)', 'Length (m)', 'Height (m)', 'Gross Area (m2)', 'Volume (m3)', 'Structural']
        .map(_csvCell)
        .join(','),
  ];
  for (var index = 0; index < walls.length; index += 1) {
    final wall = walls[index];
    final params = WallElementParameters.fromObject(wall);
    final th = params.thicknessMeters * 1000;
    final l = params.lengthMeters;
    final h = params.heightMeters ?? 2.8;
    final area = l * h;
    final vol = area * params.thicknessMeters;
    final typeName = params.wallTypeCategory ?? 'Standard Wall';
    lines.add(<Object?>[
      wall.elementId ?? (index + 1),
      typeName,
      scene.levelById(wall.levelId)?.name ?? 'Unassigned',
      th.toStringAsFixed(0),
      l.toStringAsFixed(2),
      h.toStringAsFixed(2),
      area.toStringAsFixed(2),
      vol.toStringAsFixed(2),
      'Yes',
    ].map(_csvCell).join(','));
  }
  return '${lines.join('\r\n')}\r\n';
}

String _roomScheduleCsv(RenderScene scene) {
  var rooms = scene.objects
      .where((object) => object.kindKey == 'room')
      .toList();
  if (rooms.isEmpty) {
    rooms = RenderSceneEditor.detectRooms(scene)
        .objects
        .where((object) => object.kindKey == 'room')
        .toList();
  }
  rooms.sort((a, b) => (a.levelId ?? 0).compareTo(b.levelId ?? 0));
  final lines = <String>[
    <String>['No.', 'Name', 'Level', 'Area (m2)', 'Perimeter (m)', 'Boundary walls']
        .map(_csvCell)
        .join(','),
  ];
  for (var index = 0; index < rooms.length; index += 1) {
    final room = rooms[index];
    final parameters = RoomElementParameters.fromObject(room);
    final name = parameters.name.isNotEmpty ? parameters.name : 'Room ${index + 1}';
    final number = parameters.number.isNotEmpty ? parameters.number : '${index + 1}';
    final area =
        parameters.areaSquareMeters ?? (room.bounds.width * room.bounds.depth);
    final perimeter = parameters.perimeterMeters ??
        ((room.bounds.width + room.bounds.depth) * 2.0);
    lines.add(<Object?>[
      number,
      name,
      scene.levelById(room.levelId)?.name ?? 'Unassigned',
      area.toStringAsFixed(2),
      perimeter.toStringAsFixed(2),
      RenderSceneEditor.roomBoundaryWallIds(room).length,
    ].map(_csvCell).join(','));
  }
  return '${lines.join('\r\n')}\r\n';
}

String _quantityScheduleCsv(RenderSceneEstimateSummary summary) {
  final lines = <String>[
    <String>['Category', 'Quantity', 'Unit', 'Unit cost', 'Total cost']
        .map(_csvCell)
        .join(','),
  ];
  for (final item in summary.lineItems) {
    lines.add(<Object?>[
      item.label,
      item.quantity.toStringAsFixed(item.unit == 'pcs' ? 0 : 2),
      item.unit,
      item.unitCost.toStringAsFixed(2),
      item.totalCost.toStringAsFixed(2),
    ].map(_csvCell).join(','));
  }
  lines.add(<Object?>[
    'Estimated total',
    '',
    '',
    '',
    summary.totalCost.toStringAsFixed(2),
  ].map(_csvCell).join(','));
  return '${lines.join('\r\n')}\r\n';
}
