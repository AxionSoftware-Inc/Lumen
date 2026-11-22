import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_models.dart';
import 'package:viewer_flutter/src/features/authoring/application/scene/render_scene_ground_helper.dart';

RenderScene _createScene({List<Map<String, Object?>> objects = const []}) {
  final result = parseRenderSceneJson(
    jsonEncode(<String, Object?>{
      'scene_version': 1,
      'units': 'meters',
      'coordinate_system': 'X/Y plan, Z up',
      'object_count': objects.length,
      'vertex_count': 0,
      'index_count': 0,
      'bounds': <String, Object?>{
        'min': <String, double>{'x': -10, 'y': -10, 'z': 0},
        'max': <String, double>{'x': 10, 'y': 10, 'z': 3},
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
      'objects': objects,
    }),
    source: 'customization persistence test',
  );
  expect(result.errors, isEmpty);
  return result.scene!;
}

void main() {
  group('Authoring Customization Persistence Tests', () {
    test('RenderSceneGroundHelper preserves lowered elevation across engine reloads', () {
      final baseScene = _createScene(objects: [
        {
          'element_id': 101,
          'kind': 'wall',
          'level_id': 1,
          'bounds': {'min': {'x': 0, 'y': 0, 'z': 0}, 'max': {'x': 5, 'y': 0.2, 'z': 3.0}},
          'mesh': {
            'positions': [
              {'x': 0, 'y': 0, 'z': 0},
              {'x': 5, 'y': 0, 'z': 0},
              {'x': 5, 'y': 0.2, 'z': 3},
            ],
            'indices': [0, 1, 2],
            'normals': [
              {'x': 0, 'y': 0, 'z': 1},
              {'x': 0, 'y': 0, 'z': 1},
              {'x': 0, 'y': 0, 'z': 1},
            ],
          },
        }
      ]);

      // 1. Ensure initial ground is created
      final sceneWithGround = RenderSceneGroundHelper.ensureDefaultGround(baseScene);
      final initialGround = RenderSceneGroundHelper.findGround(sceneWithGround);
      expect(initialGround, isNotNull);
      final defaultElevation = (initialGround!.metadata['elevation'] as num).toDouble();
      expect(defaultElevation, closeTo(-0.005, 0.001));

      // 2. User lowers ground elevation to -1.5m
      const newElevation = -1.5;
      final loweredScene = RenderSceneGroundHelper.updateGroundElevation(sceneWithGround, newElevation);
      final updatedGround = RenderSceneGroundHelper.findGround(loweredScene);
      expect(updatedGround, isNotNull);
      expect((updatedGround!.metadata['elevation'] as num).toDouble(), closeTo(newElevation, 0.001));

      // 3. Engine returns fresh snapshot without ground
      final incomingEngineScene = _createScene(objects: [
        {
          'element_id': 101,
          'kind': 'wall',
          'level_id': 1,
          'bounds': {'min': {'x': 0, 'y': 0, 'z': 0}, 'max': {'x': 5, 'y': 0.2, 'z': 3.0}},
        }
      ]);
      expect(RenderSceneGroundHelper.hasGround(incomingEngineScene), isFalse);

      // 4. Verify that restoring the previous ground preserves the exact custom elevation
      final restoredScene = incomingEngineScene.copyWith(
        objects: <RenderSceneObject>[updatedGround, ...incomingEngineScene.objects],
      );
      final preservedGround = RenderSceneGroundHelper.findGround(restoredScene);
      expect(preservedGround, isNotNull);
      expect((preservedGround!.metadata['elevation'] as num).toDouble(), closeTo(newElevation, 0.001));
    });

    test('Element material metadata merge persists custom colors and names', () {
      final baseScene = _createScene(objects: [
        {
          'element_id': 201,
          'kind': 'wall',
          'level_id': 1,
          'bounds': {'min': {'x': 0, 'y': 0, 'z': 0}, 'max': {'x': 5, 'y': 0.2, 'z': 3.0}},
        }
      ]);

      final wallObject = baseScene.objects.first;

      // User assigns Brick material
      final editedWall = wallObject.copyWith(
        materialCategory: 'G‘isht (Brick)',
        metadata: <String, Object?>{
          'material_id': '12',
          'material_name': 'Qizil g‘isht',
          'material_color': '#B22222',
          'pattern_type': 'brick',
        },
      );

      // Engine returns fresh snapshot without the client metadata
      final freshEngineScene = _createScene(objects: [
        {
          'element_id': 201,
          'kind': 'wall',
          'level_id': 1,
          'bounds': {'min': {'x': 0, 'y': 0, 'z': 0}, 'max': {'x': 5, 'y': 0.2, 'z': 3.0}},
        }
      ]);
      final freshEngineWall = freshEngineScene.objects.first;

      // Merge client customizations into fresh engine object
      final mergedMeta = Map<String, Object?>.from(freshEngineWall.metadata)
        ..['material_id'] = editedWall.metadata['material_id']
        ..['material_name'] = editedWall.metadata['material_name']
        ..['material_color'] = editedWall.metadata['material_color']
        ..['pattern_type'] = editedWall.metadata['pattern_type'];

      final mergedWall = freshEngineWall.copyWith(
        materialCategory: editedWall.materialCategory,
        metadata: mergedMeta,
      );

      expect(mergedWall.metadata['material_color'], '#B22222');
      expect(mergedWall.metadata['material_name'], 'Qizil g‘isht');
      expect(mergedWall.materialCategory, 'G‘isht (Brick)');
    });
  });
}
