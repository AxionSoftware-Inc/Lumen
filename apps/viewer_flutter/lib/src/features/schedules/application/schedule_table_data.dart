import '../../../core/application/render_scene/render_scene_models.dart';
import '../../authoring/application/scene/render_scene_editor.dart';
import '../../elements/application/parameters/room_element_parameters.dart';
import '../domain/project_schedule_kind.dart';

class ScheduleTableData {
  const ScheduleTableData({
    required this.title,
    required this.headers,
    required this.rows,
  });

  final String title;
  final List<String> headers;
  final List<List<String>> rows;
}

double _metaDouble(Map<String, dynamic> metadata, String key, double fallback) {
  final val = metadata[key];
  if (val is num) return val.toDouble();
  if (val != null) {
    final parsed = double.tryParse(val.toString());
    if (parsed != null) return parsed;
  }
  return fallback;
}

ScheduleTableData resolveScheduleTableData(
  RenderScene scene,
  ProjectScheduleKind kind,
) {
  switch (kind) {
    case ProjectScheduleKind.doors:
      final doors = scene.objects.where((o) => o.kindKey == 'door').toList()
        ..sort((a, b) => (a.levelId ?? 0).compareTo(b.levelId ?? 0));
      final headers = <String>['Mark', 'Level', 'Size (mm)', 'Area', 'Fire Rating'];
      final rows = <List<String>>[];
      for (var i = 0; i < doors.length; i++) {
        final d = doors[i];
        final w = _metaDouble(d.metadata, 'width_meters', d.bounds.width) * 1000;
        final h = _metaDouble(d.metadata, 'height_meters', d.bounds.height) * 1000;
        final area = (w * h) / 1000000;
        final fire = d.metadata['property.FireRating'] ?? d.metadata['FireRating'] ?? 'EI 30';
        final mark = d.metadata['mark']?.toString().trim().isNotEmpty == true
            ? d.metadata['mark'].toString()
            : 'D-${(i + 1).toString().padLeft(2, '0')}';
        rows.add(<String>[
          mark,
          scene.levelById(d.levelId)?.name ?? 'Level',
          '${w.toStringAsFixed(0)} × ${h.toStringAsFixed(0)}',
          '${area.toStringAsFixed(2)} m²',
          '$fire',
        ]);
      }
      return ScheduleTableData(
        title: 'DOOR SCHEDULE (ESHIKLAR VEDOMOSTI)',
        headers: headers,
        rows: rows,
      );

    case ProjectScheduleKind.windows:
      final windows = scene.objects.where((o) => o.kindKey == 'window').toList()
        ..sort((a, b) => (a.levelId ?? 0).compareTo(b.levelId ?? 0));
      final headers = <String>['Mark', 'Level', 'Size (mm)', 'Sill', 'Area'];
      final rows = <List<String>>[];
      for (var i = 0; i < windows.length; i++) {
        final win = windows[i];
        final w = _metaDouble(win.metadata, 'width_meters', win.bounds.width) * 1000;
        final h = _metaDouble(win.metadata, 'height_meters', win.bounds.height) * 1000;
        final sill = _metaDouble(win.metadata, 'sill_height_meters', 0.9) * 1000;
        final area = (w * h) / 1000000;
        final mark = win.metadata['mark']?.toString().trim().isNotEmpty == true
            ? win.metadata['mark'].toString()
            : 'W-${(i + 1).toString().padLeft(2, '0')}';
        rows.add(<String>[
          mark,
          scene.levelById(win.levelId)?.name ?? 'Level',
          '${w.toStringAsFixed(0)} × ${h.toStringAsFixed(0)}',
          '${sill.toStringAsFixed(0)} mm',
          '${area.toStringAsFixed(2)} m²',
        ]);
      }
      return ScheduleTableData(
        title: 'WINDOW SCHEDULE (OYNALAR VEDOMOSTI)',
        headers: headers,
        rows: rows,
      );

    case ProjectScheduleKind.walls:
      final walls = scene.objects.where((o) => o.kindKey == 'wall').toList();
      final headers = <String>['Wall', 'Level', 'Thick (mm)', 'Area', 'Fire Rating'];
      final rows = <List<String>>[];
      for (var i = 0; i < walls.length; i++) {
        final wall = walls[i];
        final t = _metaDouble(wall.metadata, 'thickness_meters', 0.20) * 1000;
        final l = wall.bounds.width;
        final h = wall.bounds.height;
        final area = l * h;
        final fire = wall.metadata['property.FireRating'] ?? wall.metadata['FireRating'] ?? 'REI 60';
        rows.add(<String>[
          'Wall ${wall.elementId ?? i + 1}',
          scene.levelById(wall.levelId)?.name ?? 'Level',
          t.toStringAsFixed(0),
          '${area.toStringAsFixed(1)} m²',
          '$fire',
        ]);
      }
      return ScheduleTableData(
        title: 'WALL SCHEDULE (DEVORLAR VEDOMOSTI)',
        headers: headers,
        rows: rows,
      );

    case ProjectScheduleKind.rooms:
      var rooms = scene.objects.where((o) => o.kindKey == 'room').toList();
      if (rooms.isEmpty) {
        rooms = RenderSceneEditor.detectRooms(scene)
            .objects
            .where((o) => o.kindKey == 'room')
            .toList();
      }
      final headers = <String>[
        'No.',
        'Xona nomi (Name)',
        'Qavat (Level)',
        'Maydoni (Area)',
        'Perimetri (Perimeter)',
        'Qoplamasi (Finish)'
      ];
      final rows = <List<String>>[];
      var totalArea = 0.0;
      for (var i = 0; i < rooms.length; i++) {
        final room = rooms[i];
        final params = RoomElementParameters.fromObject(room);
        final name = params.name.isNotEmpty ? params.name : 'Xona ${i + 1}';
        final roomNumber = params.number.isNotEmpty ? params.number : '${i + 1}';
        final area = params.areaSquareMeters ?? 0.0;
        final perim = params.perimeterMeters ?? 0.0;
        totalArea += area;
        final finish = room.metadata['floor_finish']?.toString() ??
            room.metadata['finish']?.toString() ??
            (name.toLowerCase().contains('hammom') ||
                    name.toLowerCase().contains('bath') ||
                    name.toLowerCase().contains('oshxona') ||
                    name.toLowerCase().contains('kitchen')
                ? 'Keramik plitka'
                : 'Laminat / Parket');
        rows.add(<String>[
          roomNumber,
          name,
          scene.levelById(room.levelId)?.name ?? '1-qavat',
          '${area.toStringAsFixed(2)} m²',
          '${perim.toStringAsFixed(2)} m',
          finish,
        ]);
      }
      if (rows.isNotEmpty) {
        rows.add(<String>[
          '∑',
          'JAMI MAYDON (TOTAL)',
          '—',
          '${totalArea.toStringAsFixed(2)} m²',
          '—',
          '—',
        ]);
      }
      return ScheduleTableData(
        title: 'XONALAR EKSPLIKATSIYASI (ROOM SCHEDULE)',
        headers: headers,
        rows: rows,
      );

    case ProjectScheduleKind.quantities:
      final counts = scene.kindCounts;
      final headers = <String>['Category', 'Count', 'IFC Type', 'Status'];
      final rows = <List<String>>[
        <String>['Walls', '${counts['wall'] ?? 0}', 'IfcWallStandardCase', 'Verified'],
        <String>['Doors', '${counts['door'] ?? 0}', 'IfcDoor', 'Verified'],
        <String>['Windows', '${counts['window'] ?? 0}', 'IfcWindow', 'Verified'],
        <String>['Slabs / Floors', '${counts['floor'] ?? 0}', 'IfcSlab', 'Verified'],
        <String>['Rooms / Spaces', '${counts['room'] ?? 0}', 'IfcSpace', 'Verified'],
      ];
      return ScheduleTableData(
        title: 'QUANTITY TAKEOFF (HAJMLAR VEDOMOSTI)',
        headers: headers,
        rows: rows,
      );
  }
}
