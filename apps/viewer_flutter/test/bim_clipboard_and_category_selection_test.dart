import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_models.dart';
import 'package:viewer_flutter/src/features/authoring/presentation/clipboard/bim_clipboard_service.dart';

RenderScene _createTestScene() {
  const level1 = RenderSceneLevel(
    levelId: 1,
    name: 'Level 1',
    elevationMeters: 0.0,
    defaultWallHeightMeters: 3.0,
  );
  const level2 = RenderSceneLevel(
    levelId: 2,
    name: 'Level 2',
    elevationMeters: 3.0,
    defaultWallHeightMeters: 3.0,
  );
  const level3 = RenderSceneLevel(
    levelId: 3,
    name: 'Level 3',
    elevationMeters: 6.0,
    defaultWallHeightMeters: 3.0,
  );

  final wall1 = RenderSceneObject(
    elementId: 101,
    kind: 'Wall',
    levelId: 1,
    selectable: true,
    visibleByDefault: true,
    revision: 1,
    bounds: RenderSceneBounds.zero(),
    mesh: RenderSceneMesh.empty(),
    materialCategory: 'generic',
    metadata: <String, Object?>{'wall_type': 'Generic 200mm'},
  );

  final wall2 = RenderSceneObject(
    elementId: 102,
    kind: 'Wall',
    levelId: 1,
    selectable: true,
    visibleByDefault: true,
    revision: 1,
    bounds: RenderSceneBounds.zero(),
    mesh: RenderSceneMesh.empty(),
    materialCategory: 'generic',
    metadata: <String, Object?>{'wall_type': 'Interior 100mm'},
  );

  final door1 = RenderSceneObject(
    elementId: 103,
    kind: 'Door',
    levelId: 1,
    selectable: true,
    visibleByDefault: true,
    revision: 1,
    bounds: RenderSceneBounds.zero(),
    mesh: RenderSceneMesh.empty(),
    materialCategory: 'wood',
    metadata: <String, Object?>{'family': 'Single Flush', 'type': '900x2100'},
  );

  final window1 = RenderSceneObject(
    elementId: 104,
    kind: 'Window',
    levelId: 1,
    selectable: true,
    visibleByDefault: true,
    revision: 1,
    bounds: RenderSceneBounds.zero(),
    mesh: RenderSceneMesh.empty(),
    materialCategory: 'glass',
    metadata: <String, Object?>{'family': 'Fixed Window'},
  );

  final columnL2 = RenderSceneObject(
    elementId: 201,
    kind: 'Column',
    levelId: 2,
    selectable: true,
    visibleByDefault: true,
    revision: 1,
    bounds: RenderSceneBounds.zero(),
    mesh: RenderSceneMesh.empty(),
    materialCategory: 'concrete',
    metadata: <String, Object?>{'family': 'Concrete Round'},
  );

  return RenderScene(
    sceneVersion: 1,
    units: 'm',
    coordinateSystem: 'z-up',
    objectCount: 5,
    vertexCount: 0,
    indexCount: 0,
    bounds: RenderSceneBounds.zero(),
    objects: <RenderSceneObject>[wall1, wall2, door1, window1, columnL2],
    levels: <RenderSceneLevel>[level1, level2, level3],
    materials: const <RenderSceneMaterial>[],
    sections: const <RenderSceneSection>[],
    source: 'test',
    diagnostics: const RenderSceneDiagnostics(
      source: 'test',
      objectCount: 5,
      selectableObjectCount: 5,
      visibleObjectCount: 5,
      vertexCount: 0,
      indexCount: 0,
      triangleCount: 0,
      levelCount: 3,
      missingGeometryCount: 0,
      invalidBoundsCount: 0,
      invalidIndexCount: 0,
      kindCounts: <String, int>{},
      warnings: <String>[],
      errors: <String>[],
    ),
  );
}

void main() {
  group('BimClipboardService Tests', () {
    test('copySelection stores elements, computes kind counts and Uzbek summary', () {
      final clipboard = BimClipboardService();
      final scene = _createTestScene();

      expect(clipboard.hasData, isFalse);

      clipboard.copySelection(
        elementIds: <int>[101, 102, 103],
        scene: scene,
        activeLevelId: 1,
      );

      expect(clipboard.hasData, isTrue);
      expect(clipboard.data?.totalCount, 3);
      expect(clipboard.data?.sourceLevelId, 1);
      expect(clipboard.data?.sourceLevelName, 'Level 1');
      expect(clipboard.data?.isEntireLevel, isFalse);
      expect(clipboard.data?.countsByKind['Wall'], 2);
      expect(clipboard.data?.countsByKind['Door'], 1);

      final summary = clipboard.data?.summaryUz;
      expect(summary, contains('2 ta devor'));
      expect(summary, contains('1 ta eshik'));

      clipboard.clear();
      expect(clipboard.hasData, isFalse);
      expect(clipboard.data, isNull);
    });

    test('copyEntireLevel stores all elements for specified level', () {
      final clipboard = BimClipboardService();
      final scene = _createTestScene();

      clipboard.copyEntireLevel(levelId: 1, scene: scene);

      expect(clipboard.hasData, isTrue);
      expect(clipboard.data?.isEntireLevel, isTrue);
      expect(clipboard.data?.sourceLevelId, 1);
      expect(clipboard.data?.totalCount, 4); // 2 walls, 1 door, 1 window
      expect(clipboard.data?.countsByKind['Wall'], 2);
      expect(clipboard.data?.countsByKind['Door'], 1);
      expect(clipboard.data?.countsByKind['Window'], 1);

      final summary = clipboard.data?.summaryUz;
      expect(summary, contains('Level 1 to\'liq nusxalandi'));
      expect(summary, contains('4 ta element'));
    });
  });

  group('Category and Level filtering logic tests', () {
    test('Filter elements by active level vs all levels', () {
      final scene = _createTestScene();

      // Active level 1 only
      final level1Elements = scene.objects
          .where((o) => o.selectable && o.elementId != null && o.levelId == 1)
          .toList();
      expect(level1Elements.length, 4);

      // All levels
      final allElements = scene.objects
          .where((o) => o.selectable && o.elementId != null)
          .toList();
      expect(allElements.length, 5);

      // Doors in active level
      final doorsInL1 = level1Elements.where((o) => o.kind == 'Door').map((o) => o.elementId!).toList();
      expect(doorsInL1, <int>[103]);

      // Upper levels calculation for Level 1 (elevation 0.0)
      final upperLevels = scene.levels.where((l) => l.levelId != 1 && l.elevationMeters > 0.0).toList();
      expect(upperLevels.map((l) => l.name), <String>['Level 2', 'Level 3']);
    });
  });
}
