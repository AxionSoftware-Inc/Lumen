import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_models.dart';
import 'package:viewer_flutter/src/features/schedules/application/render_scene_estimator.dart';
import 'package:viewer_flutter/src/features/schedules/application/schedule_table_data.dart';
import 'package:viewer_flutter/src/features/schedules/application/schedule_csv_export_service.dart';
import 'package:viewer_flutter/src/features/schedules/domain/project_schedule_kind.dart';

void main() {
  late RenderScene scene;

  setUpAll(() {
    final parsed = parseRenderSceneJson(
      File('assets/render_scene.json').readAsStringSync(),
      source: 'assets/render_scene.json',
    );
    scene = parsed.scene!;
  });

  group('Dynamic BIM Estimator Scoping & Exclusion Tests', () {
    test('Missing fire rating and room finish are not invented', () async {
      final base = scene.objects.first;
      final door = base.copyWith(kind: 'Door', metadata: const {
        'width_meters': 0.9, 'height_meters': 2.0,
      });
      final room = base.copyWith(kind: 'Room', metadata: const {
        'name': 'Hammom', 'area_m2': 3.45, 'perimeter_meters': 8.0,
      });
      final testScene = scene.copyWith(objects: [door, room]);
      final doors = resolveScheduleTableData(testScene, ProjectScheduleKind.doors);
      final rooms = resolveScheduleTableData(testScene, ProjectScheduleKind.rooms);
      expect(doors.rows.first[4], '—');
      expect(rooms.rows.first[5], '—');
      expect(rooms.rows.first[3], '3.45 m²');
      final port = _MockScheduleCsvExportPort();
      await ScheduleCsvExportService(port).export(
        scene: testScene, kind: ProjectScheduleKind.doors,
      );
      expect(port.contents, isNot(contains('EI 30')));
    });
    test('Calculates full baseline summary with all elements included', () {
      final summary = RenderSceneEstimator.summarize(scene);
      expect(summary.wallCount, greaterThan(0));
      expect(summary.wallGrossVolume, greaterThan(0));
      expect(summary.totalCost, greaterThan(0));
      expect(summary.excludedRoomCount, 0);
      expect(summary.excludedRoomArea, 0.0);
      expect(summary.excludedWallCount, 0);
    });

    test('Excluding a specific wall reduces wall count and updates net volume', () {
      final base = RenderSceneEstimator.summarize(scene);
      final firstWall = scene.objects.firstWhere((o) => o.kindKey == 'wall');
      final firstWallId = firstWall.elementId!;

      final scoped = RenderSceneEstimator.summarize(
        scene,
        excludedElementIds: <int>{firstWallId},
      );

      expect(scoped.wallCount, base.wallCount - 1);
      expect(scoped.excludedWallCount, 1);
      expect(scoped.wallGrossVolume, lessThan(base.wallGrossVolume));
      expect(scoped.totalCost, lessThan(base.totalCost));
    });

    test('Excluding a room isolates area and updates excluded metrics correctly', () {
      final roomObjects = scene.objects.where((o) => o.kindKey == 'room').toList();
      if (roomObjects.isNotEmpty) {
        final targetRoom = roomObjects.first;
        final targetRoomId = targetRoom.elementId ?? targetRoom.hashCode;

        final base = RenderSceneEstimator.summarize(scene);
        final scoped = RenderSceneEstimator.summarize(
          scene,
          excludedElementIds: <int>{targetRoomId},
        );

        expect(scoped.roomCount, base.roomCount - 1);
        expect(scoped.excludedRoomCount, 1);
        expect(scoped.excludedRoomArea, greaterThan(0));
        expect(scoped.totalRoomArea, lessThan(base.totalRoomArea));
      }
    });

    test('Filtering by level scopes calculation only to that level', () {
      final levels = scene.levels;
      if (levels.isNotEmpty) {
        final targetLevelId = levels.first.levelId;
        final scoped = RenderSceneEstimator.summarize(
          scene,
          filterLevelId: targetLevelId,
        );
        expect(scoped.wallCount, lessThanOrEqualTo(RenderSceneEstimator.summarize(scene).wallCount));
      }
    });

    test('Dynamic table data marks excluded rooms and subtracts from total area', () {
      final roomObjects = scene.objects.where((o) => o.kindKey == 'room').toList();
      if (roomObjects.length >= 2) {
        final excludedId = roomObjects.first.elementId ?? roomObjects.first.hashCode;
        final tableData = resolveScheduleTableData(
          scene,
          ProjectScheduleKind.rooms,
          excludedElementIds: <int>{excludedId},
        );

        expect(tableData.rows.any((r) => r.contains('Istisno qilingan')), isTrue);
        expect(tableData.rows.any((r) => r.contains('ISTISNO QILINGAN MAYDON')), isTrue);
      }
    });

    test('CSV export includes exclusion status and dynamic subtotal summaries', () async {
      final port = _MockScheduleCsvExportPort();
      final service = ScheduleCsvExportService(port);

      final firstWall = scene.objects.firstWhere((o) => o.kindKey == 'wall');
      final firstWallId = firstWall.elementId!;

      await service.export(
        scene: scene,
        kind: ProjectScheduleKind.walls,
        excludedElementIds: <int>{firstWallId},
      );

      expect(port.contents, contains('"Status"'));
      expect(port.contents, contains('"Excluded"'));
      expect(port.contents, contains('"Included"'));
    });
  });
}

final class _MockScheduleCsvExportPort implements ScheduleCsvExportPort {
  String? contents;

  @override
  Future<String?> saveTextFile({
    required String suggestedName,
    required String contents,
  }) async {
    this.contents = contents;
    return 'content://test/$suggestedName';
  }
}
