import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_models.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_spatial_index_2d.dart';

void main() {
  group('BimSpatialIndex2D', () {
    RenderSceneObject createObject({
      required int id,
      required String kindKey,
      required double minX,
      required double minY,
      required double maxX,
      required double maxY,
    }) {
      return RenderSceneObject(
        elementId: id,
        kind: kindKey,
        levelId: 1,
        selectable: true,
        visibleByDefault: true,
        revision: 1,
        materialCategory: 'masonry',
        mesh: RenderSceneMesh.empty(),
        bounds: RenderSceneBounds(
          min: RenderScenePoint(x: minX, y: minY, z: 0),
          max: RenderScenePoint(x: maxX, y: maxY, z: 3),
        ),
      );
    }

    RenderScene createScene({
      required List<RenderSceneObject> objects,
      required RenderSceneBounds bounds,
    }) {
      return RenderScene(
        sceneVersion: 1,
        units: 'meters',
        coordinateSystem: 'X/Y plan, Z up',
        objectCount: objects.length,
        vertexCount: 0,
        indexCount: 0,
        bounds: bounds,
        objects: objects,
        levels: const [],
        materials: const [],
        sections: const [],
        source: 'test',
        diagnostics: RenderSceneDiagnostics.empty,
      );
    }

    test('builds empty index for empty scene', () {
      final scene = createScene(
        objects: const [],
        bounds: const RenderSceneBounds(
          min: RenderScenePoint(x: -10, y: -10, z: 0),
          max: RenderScenePoint(x: 10, y: 10, z: 3),
        ),
      );
      final index = BimSpatialIndex2D.forScene(scene);

      expect(index.totalObjects, equals(0));
      final queried = index.queryVisible(
        minX: -10,
        minY: -10,
        maxX: 10,
        maxY: 10,
      );
      expect(queried, isEmpty);
    });

    test('indexes and culls off-screen objects correctly', () {
      final objects = <RenderSceneObject>[
        // Inside room 1 (0..10, 0..10)
        createObject(id: 1, kindKey: 'wall', minX: 0, minY: 0, maxX: 10, maxY: 0.3),
        createObject(id: 2, kindKey: 'wall', minX: 0, minY: 0, maxX: 0.3, maxY: 10),
        createObject(id: 3, kindKey: 'furniture', minX: 2, minY: 2, maxX: 3, maxY: 3),

        // Far away room 2 (100..110, 100..110)
        createObject(id: 4, kindKey: 'wall', minX: 100, minY: 100, maxX: 110, maxY: 100.3),
        createObject(id: 5, kindKey: 'door', minX: 104, minY: 100, maxX: 105, maxY: 100.3),

        // Another distant building (-80..-70, -80..-70)
        createObject(id: 6, kindKey: 'stair', minX: -80, minY: -80, maxX: -75, maxY: -75),
      ];

      final scene = createScene(
        objects: objects,
        bounds: const RenderSceneBounds(
          min: RenderScenePoint(x: -100, y: -100, z: 0),
          max: RenderScenePoint(x: 120, y: 120, z: 10),
        ),
      );

      final index = BimSpatialIndex2D.forScene(scene);
      expect(index.totalObjects, equals(6));

      // Querying only Room 1 (viewport: -2..12, -2..12)
      final room1Results = index.queryVisible(
        minX: -2,
        minY: -2,
        maxX: 12,
        maxY: 12,
      );

      final room1Ids = room1Results.map((o) => o.elementId).toSet();
      expect(room1Ids, containsAll([1, 2, 3]));
      expect(room1Ids, isNot(contains(4)));
      expect(room1Ids, isNot(contains(5)));
      expect(room1Ids, isNot(contains(6)));

      // Querying only Room 2 with visibleKinds filter
      final room2Doors = index.queryVisible(
        minX: 95,
        minY: 95,
        maxX: 115,
        maxY: 115,
        visibleKinds: {'door'},
      );
      expect(room2Doors.length, equals(1));
      expect(room2Doors.first.elementId, equals(5));

      // Querying point near furniture
      final pointHits = index.queryPoint(x: 2.5, y: 2.5, radius: 1.0);
      expect(pointHits.map((o) => o.elementId), contains(3));
      expect(pointHits.map((o) => o.elementId), isNot(contains(4)));
    });

    test('caches index per immutable scene instance', () {
      final scene = createScene(
        objects: const [],
        bounds: const RenderSceneBounds(
          min: RenderScenePoint(x: -10, y: -10, z: 0),
          max: RenderScenePoint(x: 10, y: 10, z: 3),
        ),
      );
      final index1 = BimSpatialIndex2D.forScene(scene);
      final index2 = BimSpatialIndex2D.forScene(scene);

      expect(identical(index1, index2), isTrue);
    });
  });
}
