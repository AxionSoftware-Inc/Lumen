import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_models.dart';
import 'package:viewer_flutter/src/features/authoring/application/scene/render_scene_editor.dart';
import 'package:viewer_flutter/src/features/authoring/presentation/tools/surface_tool_controller.dart';

RenderScene _sampleScene() {
  final result = parseRenderSceneJson(
    '''{
      "scene_version": 1,
      "objects": [
        {
          "element_id": 100,
          "kind": "Roof",
          "level_id": 1,
          "bounds": {"min": [0, 0, 0], "max": [5, 5, 0.3]},
          "mesh": {
            "positions": [0, 0, 0, 5, 0, 0, 5, 5, 0.3, 0, 5, 0.3],
            "indices": [0, 1, 2, 0, 2, 3]
          },
          "metadata": {"base_level_id": 1}
        }
      ],
      "levels": [
        {"level_id": 1, "name": "Level 1", "elevation_meters": 0.0, "default_wall_height_meters": 3.0},
        {"level_id": 2, "name": "Level 2", "elevation_meters": 3.2, "default_wall_height_meters": 3.0}
      ],
      "materials": [],
      "sections": []
    }''',
    source: 'roof level test',
  );
  expect(result.errors, isEmpty);
  return result.scene!;
}

void main() {
  group('Roof Level Selection & Editing Tests', () {
    test('RenderSceneEditor.setElementLevel shifts roof elevation and changes level_id', () {
      final scene = _sampleScene();
      final roof = scene.objectById(100);
      expect(roof, isNotNull);
      expect(roof!.levelId, 1);
      expect(roof.bounds.min.z, closeTo(0.0, 1e-4));
      expect(roof.bounds.max.z, closeTo(0.3, 1e-4));

      final updated = RenderSceneEditor.setElementLevel(
        scene: scene,
        object: roof,
        targetLevelId: 2,
      );

      final updatedRoof = updated.objectById(100);
      expect(updatedRoof, isNotNull);
      expect(updatedRoof!.levelId, 2);
      expect(updatedRoof.metadata['base_level_id'], '2');
      // Elevation of Level 2 is 3.2m, delta = +3.2m
      expect(updatedRoof.bounds.min.z, closeTo(3.2, 1e-4));
      expect(updatedRoof.mesh.positions[0].z, closeTo(3.2, 1e-4));
    });

    test('SurfaceToolController stores and updates roofLevelId', () {
      final controller = SurfaceToolController();
      expect(controller.roofLevelId, isNull);

      controller.roofLevelId = 2;
      expect(controller.roofLevelId, 2);

      controller.reset(levelElevation: 0.0, defaultHeight: 3.0);
      expect(controller.roofLevelId, isNull);
    });
  });
}
