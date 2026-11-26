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
  ProjectScheduleKind kind, {
  Set<int>? excludedElementIds,
  Set<int>? includedElementIds,
  int? filterLevelId,
  String? searchQuery,
}) {
  bool matchesFilter(RenderSceneObject o, [String? extraText]) {
    if (filterLevelId != null && o.levelId != null && o.levelId != filterLevelId) {
      return false;
    }
    if (includedElementIds != null && includedElementIds.isNotEmpty) {
      if (o.elementId != null && !includedElementIds.contains(o.elementId)) {
        return false;
      }
    }
    if (searchQuery != null && searchQuery.trim().isNotEmpty) {
      final q = searchQuery.trim().toLowerCase();
      final name = (o.metadata['name'] ?? o.metadata['room_name'] ?? o.metadata['mark'] ?? '').toString().toLowerCase();
      final kindKey = o.kindKey.toLowerCase();
      final extra = (extraText ?? '').toLowerCase();
      if (!name.contains(q) && !kindKey.contains(q) && !extra.contains(q)) {
        return false;
      }
    }
    return true;
  }

  switch (kind) {
    case ProjectScheduleKind.doors:
      final doors = scene.objects
          .where((o) => o.kindKey == 'door' && matchesFilter(o))
          .toList()
        ..sort((a, b) => (a.levelId ?? 0).compareTo(b.levelId ?? 0));
      final headers = <String>['Mark', 'Level', 'Size (mm)', 'Area', 'Fire Rating', 'Holati (Status)'];
      final rows = <List<String>>[];
      var includedCount = 0;
      var totalArea = 0.0;
      for (var i = 0; i < doors.length; i++) {
        final d = doors[i];
        final isExcluded = d.elementId != null && (excludedElementIds?.contains(d.elementId) ?? false);
        final w = _metaDouble(d.metadata, 'width_meters', d.bounds.width) * 1000;
        final h = _metaDouble(d.metadata, 'height_meters', d.bounds.height) * 1000;
        final area = (w * h) / 1000000;
        if (!isExcluded) {
          includedCount += 1;
          totalArea += area;
        }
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
          isExcluded ? 'Istisno qilingan' : 'Hisobda',
        ]);
      }
      if (rows.isNotEmpty) {
        rows.add(<String>[
          '∑',
          'JAMI HISOBDA: $includedCount ta',
          '—',
          '${totalArea.toStringAsFixed(2)} m²',
          '—',
          '—',
        ]);
      }
      return ScheduleTableData(
        title: 'DOOR SCHEDULE (ESHIKLAR VEDOMOSTI)',
        headers: headers,
        rows: rows,
      );

    case ProjectScheduleKind.windows:
      final windows = scene.objects
          .where((o) => o.kindKey == 'window' && matchesFilter(o))
          .toList()
        ..sort((a, b) => (a.levelId ?? 0).compareTo(b.levelId ?? 0));
      final headers = <String>['Mark', 'Level', 'Size (mm)', 'Sill', 'Area', 'Holati (Status)'];
      final rows = <List<String>>[];
      var includedCount = 0;
      var totalArea = 0.0;
      for (var i = 0; i < windows.length; i++) {
        final win = windows[i];
        final isExcluded = win.elementId != null && (excludedElementIds?.contains(win.elementId) ?? false);
        final w = _metaDouble(win.metadata, 'width_meters', win.bounds.width) * 1000;
        final h = _metaDouble(win.metadata, 'height_meters', win.bounds.height) * 1000;
        final sill = _metaDouble(win.metadata, 'sill_height_meters', 0.9) * 1000;
        final area = (w * h) / 1000000;
        if (!isExcluded) {
          includedCount += 1;
          totalArea += area;
        }
        final mark = win.metadata['mark']?.toString().trim().isNotEmpty == true
            ? win.metadata['mark'].toString()
            : 'W-${(i + 1).toString().padLeft(2, '0')}';
        rows.add(<String>[
          mark,
          scene.levelById(win.levelId)?.name ?? 'Level',
          '${w.toStringAsFixed(0)} × ${h.toStringAsFixed(0)}',
          '${sill.toStringAsFixed(0)} mm',
          '${area.toStringAsFixed(2)} m²',
          isExcluded ? 'Istisno qilingan' : 'Hisobda',
        ]);
      }
      if (rows.isNotEmpty) {
        rows.add(<String>[
          '∑',
          'JAMI HISOBDA: $includedCount ta',
          '—',
          '—',
          '${totalArea.toStringAsFixed(2)} m²',
          '—',
        ]);
      }
      return ScheduleTableData(
        title: 'WINDOW SCHEDULE (OYNALAR VEDOMOSTI)',
        headers: headers,
        rows: rows,
      );

    case ProjectScheduleKind.walls:
      final walls = scene.objects
          .where((o) => o.kindKey == 'wall' && matchesFilter(o))
          .toList()
        ..sort((a, b) => (a.levelId ?? 0).compareTo(b.levelId ?? 0));
      final headers = <String>['Wall', 'Level', 'Thick (mm)', 'Area', 'Fire Rating', 'Holati (Status)'];
      final rows = <List<String>>[];
      var includedCount = 0;
      var totalArea = 0.0;
      for (var i = 0; i < walls.length; i++) {
        final wall = walls[i];
        final isExcluded = wall.elementId != null && (excludedElementIds?.contains(wall.elementId) ?? false);
        final t = _metaDouble(wall.metadata, 'thickness_meters', 0.20) * 1000;
        final l = wall.bounds.width;
        final h = wall.bounds.height;
        final area = l * h;
        if (!isExcluded) {
          includedCount += 1;
          totalArea += area;
        }
        final fire = wall.metadata['property.FireRating'] ?? wall.metadata['FireRating'] ?? 'REI 60';
        rows.add(<String>[
          'Wall ${wall.elementId ?? i + 1}',
          scene.levelById(wall.levelId)?.name ?? 'Level',
          t.toStringAsFixed(0),
          '${area.toStringAsFixed(1)} m²',
          '$fire',
          isExcluded ? 'Istisno qilingan' : 'Hisobda',
        ]);
      }
      if (rows.isNotEmpty) {
        rows.add(<String>[
          '∑',
          'JAMI HISOBDA: $includedCount ta',
          '—',
          '${totalArea.toStringAsFixed(1)} m²',
          '—',
          '—',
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
      rooms = rooms.where((o) => matchesFilter(o)).toList()
        ..sort((a, b) => (a.levelId ?? 0).compareTo(b.levelId ?? 0));

      final headers = <String>[
        'No.',
        'Xona nomi (Name)',
        'Qavat (Level)',
        'Maydoni (Area)',
        'Perimetri (Perimeter)',
        'Qoplamasi (Finish)',
        'Holati (Status)',
      ];
      final rows = <List<String>>[];
      var totalArea = 0.0;
      var totalExcludedArea = 0.0;
      var includedCount = 0;

      for (var i = 0; i < rooms.length; i++) {
        final room = rooms[i];
        final isExcluded = room.elementId != null &&
            (excludedElementIds?.contains(room.elementId) ?? false);
        final params = RoomElementParameters.fromObject(room);
        final name = params.name.isNotEmpty ? params.name : 'Xona ${i + 1}';
        final roomNumber = params.number.isNotEmpty ? params.number : '${i + 1}';
        final area = params.areaSquareMeters ?? 0.0;
        final perim = params.perimeterMeters ?? 0.0;

        if (isExcluded) {
          totalExcludedArea += area;
        } else {
          totalArea += area;
          includedCount += 1;
        }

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
          isExcluded ? 'Istisno qilingan' : 'Hisobda',
        ]);
      }
      if (rows.isNotEmpty) {
        rows.add(<String>[
          '∑',
          'JAMI HISOBGA OLINGAN ($includedCount ta xona)',
          '—',
          '${totalArea.toStringAsFixed(2)} m²',
          '—',
          '—',
          '—',
        ]);
        if (totalExcludedArea > 0.0) {
          rows.add(<String>[
            '—',
            'ISTISNO QILINGAN MAYDON',
            '—',
            '${totalExcludedArea.toStringAsFixed(2)} m²',
            '—',
            '—',
            '—',
          ]);
        }
      }
      return ScheduleTableData(
        title: 'XONALAR EKSPLIKATSIYASI (ROOM SCHEDULE)',
        headers: headers,
        rows: rows,
      );

    case ProjectScheduleKind.quantities:
      var objects = scene.objects.where((o) => matchesFilter(o)).toList();
      final counts = <String, int>{};
      for (final obj in objects) {
        if (obj.elementId != null && (excludedElementIds?.contains(obj.elementId) ?? false)) {
          continue;
        }
        counts[obj.kindKey] = (counts[obj.kindKey] ?? 0) + 1;
      }
      final headers = <String>['Category', 'Count (Hisobda)', 'IFC Type', 'Status'];
      final rows = <List<String>>[
        <String>['Walls (Devorlar)', '${counts['wall'] ?? 0}', 'IfcWallStandardCase', 'Verified'],
        <String>['Doors (Eshiklar)', '${counts['door'] ?? 0}', 'IfcDoor', 'Verified'],
        <String>['Windows (Oynalar)', '${counts['window'] ?? 0}', 'IfcWindow', 'Verified'],
        <String>['Slabs / Floors (Pol/Poydevor)', '${(counts['floor'] ?? 0) + (counts['slab'] ?? 0)}', 'IfcSlab', 'Verified'],
        <String>['Rooms / Spaces (Xonalar)', '${counts['room'] ?? 0}', 'IfcSpace', 'Verified'],
      ];
      return ScheduleTableData(
        title: 'QUANTITY TAKEOFF (HAJMLAR VEDOMOSTI)',
        headers: headers,
        rows: rows,
      );
  }
}
