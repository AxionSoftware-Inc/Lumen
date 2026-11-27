import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_models.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_room_analysis.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_wall_metrics.dart';
import 'package:viewer_flutter/src/features/schedules/application/quantity_schedule_service.dart';

RenderScene _buildFourWallRoomScene() {
  Map<String, Object?> wall(int id, double x1, double y1, double x2, double y2) {
    return <String, Object?>{
      'element_id': id,
      'kind': 'Wall',
      'level_id': 1,
      'selectable': true,
      'visible_by_default': true,
      'revision': 1,
      'bounds': <String, Object?>{
        'min': <String, double>{
          'x': x1 < x2 ? x1 : x2,
          'y': y1 < y2 ? y1 : y2,
          'z': 0.0,
        },
        'max': <String, double>{
          'x': x1 > x2 ? x1 : x2,
          'y': y1 > y2 ? y1 : y2,
          'z': 3.0,
        },
      },
      'mesh': <String, Object?>{
        'positions': const <Object?>[],
        'indices': const <int>[],
      },
      'material_category': 'structural',
      'metadata': <String, Object?>{
        'start_x': x1.toString(),
        'start_y': y1.toString(),
        'end_x': x2.toString(),
        'end_y': y2.toString(),
        'thickness_meters': '0.2',
        'height_meters': '3.0',
        'base_level_id': '1',
      },
    };
  }

  final parsed = parseRenderSceneJson(
    jsonEncode(<String, Object?>{
      'scene_version': 1,
      'units': 'metric',
      'coordinate_system': 'X/Y plan, Z up',
      'object_count': 4,
      'vertex_count': 0,
      'index_count': 0,
      'bounds': <String, Object?>{
        'min': <String, double>{'x': 0, 'y': 0, 'z': 0},
        'max': <String, double>{'x': 4, 'y': 3, 'z': 3},
      },
      'levels': <Object?>[
        <String, Object?>{
          'level_id': 1,
          'name': 'Level 1',
          'elevation_meters': 0.0,
          'default_wall_height_meters': 3.0,
        },
      ],
      'materials': const <Object?>[],
      'sections': const <Object?>[],
      'objects': <Object?>[
        wall(1, 0, 0, 4, 0),
        wall(2, 4, 0, 4, 3),
        wall(3, 4, 3, 0, 3),
        wall(4, 0, 3, 0, 0),
      ],
    }),
    source: 'room analysis test',
  );
  return parsed.scene!;
}

void main() {
  test('RenderSceneWallMetrics reads axis length and thickness from metadata',
      () {
    final scene = _buildFourWallRoomScene();
    final firstWall = scene.objects.first;
    expect(RenderSceneWallMetrics.wallLength(firstWall), closeTo(4.0, 1e-6));
    expect(RenderSceneWallMetrics.wallThickness(firstWall), closeTo(0.2, 1e-6));
  });

  test(
      'RenderSceneRoomDetector detects closed room and QuantityScheduleService summarizes it',
      () async {
    final scene = _buildFourWallRoomScene();
    expect(scene.objects.where((o) => o.kindKey == 'room'), isEmpty);

    final detected = RenderSceneRoomDetector.detectRooms(scene);
    final rooms = detected.objects.where((o) => o.kindKey == 'room').toList();
    expect(rooms, hasLength(1));
    expect(
      RenderSceneRoomDetector.roomBoundaryWallIds(rooms.first),
      unorderedEquals(<int>[1, 2, 3, 4]),
    );

    final schedule = await QuantityScheduleService.forScene(scene);
    expect(schedule.summary.roomCount, 1);
    expect(schedule.summary.totalRoomArea, closeTo(12.0, 1e-3));
    expect(schedule.summary.wallCount, 4);
  });
}
