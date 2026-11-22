import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_models.dart';
import 'package:viewer_flutter/src/app/workspace/active_view_runtime_synchronizer.dart';
import 'package:viewer_flutter/src/features/annotations/application/annotation_document_controller.dart';
import 'package:viewer_flutter/src/features/annotations/application/annotation_reactive_tracker.dart';
import 'package:viewer_flutter/src/features/annotations/application/annotation_workspace_runtime.dart';
import 'package:viewer_flutter/src/features/annotations/application/dynamic_tag_resolver.dart';
import 'package:viewer_flutter/src/features/annotations/domain/annotative_scale.dart';
import 'package:viewer_flutter/src/features/viewer/application/workspace/opened_view_tab.dart';
import 'package:viewer_flutter/src/features/viewer/application/workspace/view_workspace_store.dart';

const _testDiagnostics = RenderSceneDiagnostics(
  source: 'test',
  objectCount: 1,
  selectableObjectCount: 1,
  visibleObjectCount: 1,
  vertexCount: 0,
  indexCount: 0,
  triangleCount: 0,
  levelCount: 1,
  missingGeometryCount: 0,
  invalidBoundsCount: 0,
  invalidIndexCount: 0,
  kindCounts: <String, int>{},
  warnings: <String>[],
  errors: <String>[],
);

RenderScene _testScene({
  int version = 1,
  required RenderSceneBounds bounds,
  required List<RenderSceneObject> objects,
}) {
  return RenderScene(
    sceneVersion: version,
    units: 'meters',
    coordinateSystem: 'X/Y plan, Z up',
    objectCount: objects.length,
    vertexCount: 0,
    indexCount: 0,
    bounds: bounds,
    levels: const <RenderSceneLevel>[],
    materials: const <RenderSceneMaterial>[],
    sections: const <RenderSceneSection>[],
    source: 'test',
    diagnostics: _testDiagnostics,
    objects: objects,
  );
}

void main() {
  group('Associative Dimensions & Reactive Geometry Tracking', () {
    test('moving a referenced wall automatically updates dimension endpoint and length', () {
      final document = AnnotationDocumentController();

      // Initial wall A (elementId: 101) at x=0
      final wallA1 = RenderSceneObject(
        elementId: 101,
        kind: 'Wall',
        levelId: 1,
        selectable: true,
        visibleByDefault: true,
        revision: 1,
        bounds: RenderSceneBounds(
          min: const RenderScenePoint(x: -0.1, y: -2, z: 0),
          max: const RenderScenePoint(x: 0.1, y: 2, z: 3),
        ),
        mesh: RenderSceneMesh.empty(),
        materialCategory: 'wall',
      );

      // Initial wall B (elementId: 102) at x=3.0
      final wallB1 = RenderSceneObject(
        elementId: 102,
        kind: 'Wall',
        levelId: 1,
        selectable: true,
        visibleByDefault: true,
        revision: 1,
        bounds: RenderSceneBounds(
          min: const RenderScenePoint(x: 2.9, y: -2, z: 0),
          max: const RenderScenePoint(x: 3.1, y: 2, z: 3),
        ),
        mesh: RenderSceneMesh.empty(),
        materialCategory: 'wall',
      );

      final scene1 = _testScene(
        version: 1,
        bounds: RenderSceneBounds(
          min: const RenderScenePoint(x: -1, y: -3, z: 0),
          max: const RenderScenePoint(x: 4, y: 3, z: 3),
        ),
        objects: <RenderSceneObject>[wallA1, wallB1],
      );

      // Place associative linear dimension between wall 101 and wall 102 (distance 3.0m)
      final dimId = document.addLinearDimension(
        viewId: 1,
        levelId: 1,
        anchorX: 1.5,
        anchorY: 0,
        anchorZ: 0,
        startX: 0.0,
        startY: 0.0,
        startZ: 0.0,
        endX: 3.0,
        endY: 0.0,
        endZ: 0.0,
        referenceAId: 101,
        referenceBId: 102,
      );

      expect(document.store.dimensions.startPoints[0], 0.0);
      expect(document.store.dimensions.endPoints[0], 3.0);

      // Now Wall B is moved by 0.5 meters to x=3.5
      final wallB2 = RenderSceneObject(
        elementId: 102,
        kind: 'Wall',
        levelId: 1,
        selectable: true,
        visibleByDefault: true,
        revision: 2,
        bounds: RenderSceneBounds(
          min: const RenderScenePoint(x: 3.4, y: -2, z: 0),
          max: const RenderScenePoint(x: 3.6, y: 2, z: 3),
        ),
        mesh: RenderSceneMesh.empty(),
        materialCategory: 'wall',
      );

      final scene2 = _testScene(
        version: 2,
        bounds: RenderSceneBounds(
          min: const RenderScenePoint(x: -1, y: -3, z: 0),
          max: const RenderScenePoint(x: 5, y: 3, z: 3),
        ),
        objects: <RenderSceneObject>[wallA1, wallB2],
      );

      // Trigger reactive sync
      final updated = AnnotationReactiveTracker.syncDocumentWithScene(
        documentController: document,
        currentScene: scene2,
        previousScene: scene1,
      );

      expect(updated, isTrue);

      // Dimension start remains at Wall A (x=0.0)
      expect(document.store.dimensions.startPoints[0], 0.0);
      // Dimension end has automatically shifted with Wall B to x=3.5 (from 3.00m to 3.50m)
      expect(document.store.dimensions.endPoints[0], 3.5);
      // Anchor has shifted to midpoint (0 + 3.5) / 2 = 1.75
      expect(document.store.anchors[0], 1.75);

      // Undo preserves historical state
      expect(document.undo(), isTrue);
      expect(document.store.dimensions.endPoints[0], 3.0);
    });

    test('single wall dimension stretches when wall endpoints are modified', () {
      final document = AnnotationDocumentController();

      final wallPrev = RenderSceneObject(
        elementId: 50,
        kind: 'Wall',
        levelId: 1,
        selectable: true,
        visibleByDefault: true,
        revision: 1,
        bounds: RenderSceneBounds(
          min: const RenderScenePoint(x: 0, y: 0, z: 0),
          max: const RenderScenePoint(x: 4, y: 0.2, z: 3),
        ),
        mesh: RenderSceneMesh.empty(),
        materialCategory: 'wall',
      );

      // Dimension measuring the length of wall 50 (from 0 to 4 meters)
      document.addLinearDimension(
        viewId: 1,
        levelId: 1,
        anchorX: 2.0,
        anchorY: 0.1,
        anchorZ: 0,
        startX: 0.0,
        startY: 0.1,
        startZ: 0.0,
        endX: 4.0,
        endY: 0.1,
        endZ: 0.0,
        referenceAId: 50,
        referenceBId: 50,
      );

      // Wall is lengthened from 4m to 6m (max.x becomes 6)
      final wallCur = RenderSceneObject(
        elementId: 50,
        kind: 'Wall',
        levelId: 1,
        selectable: true,
        visibleByDefault: true,
        revision: 2,
        bounds: RenderSceneBounds(
          min: const RenderScenePoint(x: 0, y: 0, z: 0),
          max: const RenderScenePoint(x: 6, y: 0.2, z: 3),
        ),
        mesh: RenderSceneMesh.empty(),
        materialCategory: 'wall',
      );

      final prevScene = _testScene(
        version: 1,
        bounds: wallPrev.bounds,
        objects: <RenderSceneObject>[wallPrev],
      );
      final curScene = _testScene(
        version: 2,
        bounds: wallCur.bounds,
        objects: <RenderSceneObject>[wallCur],
      );

      final syncResult = AnnotationReactiveTracker.computeSync(
        store: document.store,
        currentScene: curScene,
        previousScene: prevScene,
      );

      expect(syncResult.hasUpdates, isTrue);
      final update = syncResult.dimensionUpdates.values.single;
      expect(update.endX, 6.0);
    });
  });

  group('Dynamic Metadata Tags (Jonli Teglar)', () {
    test('extracts door parameters dynamically without asking user for static text', () {
      final door = RenderSceneObject(
        elementId: 201,
        kind: 'Door',
        levelId: 1,
        selectable: true,
        visibleByDefault: true,
        revision: 1,
        bounds: RenderSceneBounds(
          min: const RenderScenePoint(x: 1, y: 0, z: 0),
          max: const RenderScenePoint(x: 1.9, y: 0.2, z: 2.1),
        ),
        mesh: RenderSceneMesh.empty(),
        materialCategory: 'door',
        metadata: const <String, Object?>{
          'mark': 'D-01',
          'width_meters': 0.9,
          'height_meters': 2.1,
          'fire_rating': 'EI30',
        },
      );

      final label = DynamicTagResolver.resolveTagLabel(door);
      expect(label, '[D-01] 900x2100 mm | EI30');

      final markOnly = DynamicTagResolver.resolveTagLabel(
        door,
        style: DynamicTagStyle.markOnly,
      );
      expect(markOnly, 'D-01');
    });

    test('extracts window parameters including sill height', () {
      final window = RenderSceneObject(
        elementId: 202,
        kind: 'Window',
        levelId: 1,
        selectable: true,
        visibleByDefault: true,
        revision: 1,
        bounds: RenderSceneBounds(
          min: const RenderScenePoint(x: 3, y: 0, z: 0.9),
          max: const RenderScenePoint(x: 4.2, y: 0.2, z: 2.4),
        ),
        mesh: RenderSceneMesh.empty(),
        materialCategory: 'window',
        metadata: const <String, Object?>{
          'mark': 'W-02',
          'width_meters': 1.2,
          'height_meters': 1.5,
          'sill_height_meters': 0.9,
        },
      );

      final label = DynamicTagResolver.resolveTagLabel(window);
      expect(label, contains('[W-02] 1200x1500 mm (Sill: 0.90 m)'));
    });

    test('extracts wall type name and thickness', () {
      final wall = RenderSceneObject(
        elementId: 203,
        kind: 'Wall',
        levelId: 1,
        selectable: true,
        visibleByDefault: true,
        revision: 1,
        bounds: RenderSceneBounds(
          min: const RenderScenePoint(x: 0, y: 0, z: 0),
          max: const RenderScenePoint(x: 5, y: 0.2, z: 3),
        ),
        mesh: RenderSceneMesh.empty(),
        materialCategory: 'wall',
        metadata: const <String, Object?>{
          'wall_type_name': 'Exterior Brick 200mm',
          'thickness_meters': 0.20,
        },
      );

      final label = DynamicTagResolver.resolveTagLabel(wall);
      expect(label, 'Exterior Brick 200mm (200mm)');
    });

    test('extracts room name and area', () {
      final room = RenderSceneObject(
        elementId: 204,
        kind: 'Room',
        levelId: 1,
        selectable: true,
        visibleByDefault: true,
        revision: 1,
        bounds: RenderSceneBounds(
          min: const RenderScenePoint(x: 0, y: 0, z: 0),
          max: const RenderScenePoint(x: 5, y: 4, z: 3),
        ),
        mesh: RenderSceneMesh.empty(),
        materialCategory: 'room',
        metadata: const <String, Object?>{
          'name': 'Master Bedroom',
          'number': '104',
          'area_sqm': 20.0,
        },
      );

      final label = DynamicTagResolver.resolveTagLabel(room);
      expect(label, 'Master Bedroom · 20.0 m²');
    });

    test('dynamic tag label automatically updates when element properties change', () {
      final document = AnnotationDocumentController();

      final doorV1 = RenderSceneObject(
        elementId: 77,
        kind: 'Door',
        levelId: 1,
        selectable: true,
        visibleByDefault: true,
        revision: 1,
        bounds: RenderSceneBounds(
          min: const RenderScenePoint(x: 0, y: 0, z: 0),
          max: const RenderScenePoint(x: 0.8, y: 0.2, z: 2.1),
        ),
        mesh: RenderSceneMesh.empty(),
        materialCategory: 'door',
        metadata: const <String, Object?>{
          'mark': 'D-77',
          'width_meters': 0.8,
          'height_meters': 2.1,
        },
      );

      final tagId = document.addTag(
        viewId: 1,
        levelId: 1,
        x: 0.4,
        y: 0.1,
        z: 1.05,
        targetElementId: 77,
        label: DynamicTagResolver.resolveTagLabel(doorV1),
      );

      expect(document.store.strings[document.store.tags.labelStringIds[0]],
          '[D-77] 800x2100 mm');

      // Door width changes from 800mm to 900mm and receives fire rating
      final doorV2 = RenderSceneObject(
        elementId: 77,
        kind: 'Door',
        levelId: 1,
        selectable: true,
        visibleByDefault: true,
        revision: 2,
        bounds: RenderSceneBounds(
          min: const RenderScenePoint(x: 0, y: 0, z: 0),
          max: const RenderScenePoint(x: 0.9, y: 0.2, z: 2.1),
        ),
        mesh: RenderSceneMesh.empty(),
        materialCategory: 'door',
        metadata: const <String, Object?>{
          'mark': 'D-77',
          'width_meters': 0.9,
          'height_meters': 2.1,
          'fire_rating': 'EI60',
        },
      );

      final prev = _testScene(
        version: 1,
        bounds: doorV1.bounds,
        objects: <RenderSceneObject>[doorV1],
      );
      final cur = _testScene(
        version: 2,
        bounds: doorV2.bounds,
        objects: <RenderSceneObject>[doorV2],
      );

      AnnotationReactiveTracker.syncDocumentWithScene(
        documentController: document,
        currentScene: cur,
        previousScene: prev,
      );

      expect(document.store.strings[document.store.tags.labelStringIds[0]],
          '[D-77] 900x2100 mm | EI60');
    });
  });

  group('Annotative Scale (Masshtabga bog\'liqlik)', () {
    test('standard scale ratios compute correct model space text heights', () {
      const scale1_50 = AnnotativeScale.scale1_50;
      const scale1_100 = AnnotativeScale.scale1_100;
      const scale1_200 = AnnotativeScale.scale1_200;

      // Paper target is 2.5 mm
      expect(scale1_50.targetPaperTextHeightMm, 2.5);
      // At 1:50, model text height is 2.5mm * 50 = 125mm = 0.125m
      expect(scale1_50.modelTextHeightMeters, closeTo(0.125, 1e-4));
      // At 1:100, model text height is 2.5mm * 100 = 250mm = 0.250m
      expect(scale1_100.modelTextHeightMeters, closeTo(0.250, 1e-4));
      // At 1:200, model text height is 2.5mm * 200 = 500mm = 0.500m
      expect(scale1_200.modelTextHeightMeters, closeTo(0.500, 1e-4));
    });

    test('paper space text height remains constant regardless of drawing scale', () {
      const scale1_50 = AnnotativeScale.scale1_50;
      const scale1_100 = AnnotativeScale.scale1_100;

      // In paper space (sheet layout), target text height (2.5mm) renders at the same physical
      // paper pixel size whether the drawing inside the viewport is 1:50 or 1:100
      final size50 = scale1_50.computeScreenFontSize(isPaperSpace: true);
      final size100 = scale1_100.computeScreenFontSize(isPaperSpace: true);

      expect(size50, size100);
      expect(size50, greaterThanOrEqualTo(8.0));
    });

    test('viewport model text maintains clear legibility across scales', () {
      const scale1_50 = AnnotativeScale.scale1_50;
      const scale1_100 = AnnotativeScale.scale1_100;

      final fontSize50 = scale1_50.computeScreenFontSize(isPaperSpace: false);
      final fontSize100 = scale1_100.computeScreenFontSize(isPaperSpace: false);

      expect(fontSize50, greaterThanOrEqualTo(11.0));
      expect(fontSize100, greaterThanOrEqualTo(11.0));
    });

    test('ViewWorkspaceStore updates tab scale and notifies runtime synchronizer', () {
      OpenedViewTab? notifiedTab;
      final store = ViewWorkspaceStore.standard(
        onActiveViewChanged: (tab) {
          notifiedTab = tab;
          const ActiveViewRuntimeSynchronizer().sync(tab);
        },
      );

      final tab = OpenedViewTab(
        id: 'floor-plan-1',
        label: 'Level 1 plan',
        kind: OpenedViewKind.floorPlan,
        levelId: 1,
        scaleDenominator: 100,
      );
      store.addTab(tab);
      store.setActiveTab(tab.id);

      expect(AnnotationWorkspaceRuntime.annotativeScale, AnnotativeScale.scale1_100);
      expect(store.activeTab?.scaleDenominator, 100);

      // Now change view scale to 1:50
      final updated = store.updateTabScale(tab.id, 50);
      expect(updated, isTrue);
      expect(store.activeTab?.scaleDenominator, 50);
      expect(notifiedTab?.scaleDenominator, 50);
      expect(AnnotationWorkspaceRuntime.annotativeScale, AnnotativeScale.scale1_50);

      // Verify scale is preserved when restoring view presentation
      final restored = store.withSavedPresentation(tab);
      expect(restored.scaleDenominator, 50);
    });

    test('AnnotationWorkspaceRuntime.scale notifies listeners when scale changes', () {
      var listenerCallCount = 0;
      void onScaleChanged() {
        listenerCallCount++;
      }

      AnnotationWorkspaceRuntime.scale.addListener(onScaleChanged);
      try {
        AnnotationWorkspaceRuntime.annotativeScale = AnnotativeScale.scale1_200;
        expect(listenerCallCount, 1);
        expect(AnnotationWorkspaceRuntime.annotativeScale.ratio, 200);

        AnnotationWorkspaceRuntime.annotativeScale = AnnotativeScale.scale1_50;
        expect(listenerCallCount, 2);
        expect(AnnotationWorkspaceRuntime.annotativeScale.ratio, 50);
      } finally {
        AnnotationWorkspaceRuntime.scale.removeListener(onScaleChanged);
        AnnotationWorkspaceRuntime.annotativeScale = AnnotativeScale.scale1_100;
      }
    });
  });
}
