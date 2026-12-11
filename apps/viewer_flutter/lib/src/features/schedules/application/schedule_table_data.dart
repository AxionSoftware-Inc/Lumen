import 'model_quantity_rows.dart';

import '../../../core/application/render_scene/render_scene_models.dart';
import '../../../core/application/render_scene/render_scene_room_analysis.dart';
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
  final quantities = ModelQuantityRows(scene);
  bool matchesFilter(RenderSceneObject o, [String? extraText]) {
    if (filterLevelId != null && o.levelId != filterLevelId) {
      return false;
    }
    if (includedElementIds != null && includedElementIds.isNotEmpty) {
      if (!includedElementIds.contains(o.elementId)) {
        return false;
      }
    }
    if (searchQuery != null && searchQuery.trim().isNotEmpty) {
      final q = searchQuery.trim().toLowerCase();
      final name = (o.metadata['name'] ??
              o.metadata['room_name'] ??
              o.metadata['mark'] ??
              '')
          .toString()
          .toLowerCase();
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
          .where((o) =>
              o.kindKey == 'door' &&
              ModelQuantityRows.isModelOpening(o) &&
              matchesFilter(o))
          .toList()
        ..sort((a, b) => (a.levelId ?? 0).compareTo(b.levelId ?? 0));
      final headers = <String>[
        'Mark',
        'Level',
        'Size (mm)',
        'Area',
        'Fire Rating',
        'Holati (Status)'
      ];
      final rows = <List<String>>[];
      var includedCount = 0;
      var totalArea = 0.0;
      for (var i = 0; i < doors.length; i++) {
        final d = doors[i];
        final isExcluded = d.elementId != null &&
            (excludedElementIds?.contains(d.elementId) ?? false);
        final w = ModelQuantityRows.positive(d, 'width_meters');
        final h = ModelQuantityRows.positive(d, 'height_meters');
        final area = ModelQuantityRows.openingArea(d);
        if (!isExcluded) {
          includedCount += 1;
          totalArea += area ?? 0;
        }
        final fire = d.metadata['property.FireRating'] ??
            d.metadata['FireRating'] ??
            '—';
        final mark = d.metadata['mark']?.toString().trim().isNotEmpty == true
            ? d.metadata['mark'].toString()
            : 'D-${(i + 1).toString().padLeft(2, '0')}';
        rows.add(<String>[
          mark,
          scene.levelById(d.levelId)?.name ?? 'Level',
          w == null || h == null
              ? '—'
              : '${(w * 1000).toStringAsFixed(0)} × ${(h * 1000).toStringAsFixed(0)}',
          area == null ? '—' : '${area.toStringAsFixed(2)} m²',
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
          .where((o) =>
              o.kindKey == 'window' &&
              ModelQuantityRows.isModelOpening(o) &&
              matchesFilter(o))
          .toList()
        ..sort((a, b) => (a.levelId ?? 0).compareTo(b.levelId ?? 0));
      final headers = <String>[
        'Mark',
        'Level',
        'Size (mm)',
        'Sill',
        'Area',
        'Holati (Status)'
      ];
      final rows = <List<String>>[];
      var includedCount = 0;
      var totalArea = 0.0;
      for (var i = 0; i < windows.length; i++) {
        final win = windows[i];
        final isExcluded = win.elementId != null &&
            (excludedElementIds?.contains(win.elementId) ?? false);
        final w = ModelQuantityRows.positive(win, 'width_meters');
        final h = ModelQuantityRows.positive(win, 'height_meters');
        final sill =
            _metaDouble(win.metadata, 'sill_height_meters', double.nan);
        final area = ModelQuantityRows.openingArea(win);
        if (!isExcluded) {
          includedCount += 1;
          totalArea += area ?? 0;
        }
        final mark = win.metadata['mark']?.toString().trim().isNotEmpty == true
            ? win.metadata['mark'].toString()
            : 'W-${(i + 1).toString().padLeft(2, '0')}';
        rows.add(<String>[
          mark,
          scene.levelById(win.levelId)?.name ?? 'Level',
          w == null || h == null
              ? '—'
              : '${(w * 1000).toStringAsFixed(0)} × ${(h * 1000).toStringAsFixed(0)}',
          sill.isFinite ? '${(sill * 1000).toStringAsFixed(0)} mm' : '—',
          area == null ? '—' : '${area.toStringAsFixed(2)} m²',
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
      return ScheduleTableData(
        title: 'Devorlar',
        headers: const [
          'Devor',
          'Qavat',
          'Qalinlik (mm)',
          'Yalpi maydon (m²)',
          'Sof maydon (m²)',
          'Sof hajm (m³)',
          'Holati'
        ],
        rows: [
          for (final wall in walls)
            [
              '#${wall.elementId ?? '—'}',
              scene.levelById(wall.levelId)?.name ?? '—',
              _decimal(_scaled(
                  ModelQuantityRows.positive(wall, 'thickness_meters'), 1000)),
              _decimal(quantities.wallArea(wall)),
              _decimal(quantities.netWallArea(wall)),
              _decimal(_product(quantities.netWallArea(wall),
                  ModelQuantityRows.positive(wall, 'thickness_meters'))),
              excludedElementIds?.contains(wall.elementId) == true
                  ? 'Istisno qilingan'
                  : 'Hisobda',
            ],
        ],
      );

    case ProjectScheduleKind.rooms:
      var rooms = scene.objects.where((o) => o.kindKey == 'room').toList();
      if (rooms.isEmpty) {
        rooms = RenderSceneRoomDetector.detectRooms(scene)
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
        final roomNumber =
            params.number.isNotEmpty ? params.number : '${i + 1}';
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
            '—';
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
          'JAMI MAYDON / HISOBGA OLINGAN ($includedCount ta xona)',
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
      return ScheduleTableData(
        title: 'Miqdor va materiallar',
        headers: const ['Ko‘rsatkich', 'Miqdor', 'Birlik', 'Holati'],
        rows: quantities.build(scene.objects.where((object) =>
            matchesFilter(object) &&
            excludedElementIds?.contains(object.elementId) != true)),
      );
  }
}

String _decimal(double? value) => value?.toStringAsFixed(3) ?? '—';
double? _scaled(double? value, double scale) =>
    value == null ? null : value * scale;
double? _product(double? a, double? b) => a == null || b == null ? null : a * b;
