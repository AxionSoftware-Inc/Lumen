import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_models.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/plan_scene_picture_cache.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_painter.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_types.dart';

RenderScene _makeTestScene({
  required RenderSceneBounds bounds,
  List<RenderSceneObject> objects = const <RenderSceneObject>[],
}) =>
    RenderScene(
      sceneVersion: 1,
      units: 'meters',
      coordinateSystem: 'X/Y plan, Z up',
      objectCount: objects.length,
      vertexCount: 0,
      indexCount: 0,
      bounds: bounds,
      objects: objects,
      levels: const <RenderSceneLevel>[
        RenderSceneLevel(
          levelId: 1,
          name: 'Level 1',
          elevationMeters: 0,
          defaultWallHeightMeters: 3,
        ),
      ],
      materials: const <RenderSceneMaterial>[],
      sections: const <RenderSceneSection>[],
      source: 'test',
      diagnostics: RenderSceneDiagnostics(
        source: 'test',
        objectCount: objects.length,
        selectableObjectCount: objects.length,
        visibleObjectCount: objects.length,
        vertexCount: 0,
        indexCount: 0,
        triangleCount: 0,
        levelCount: 1,
        missingGeometryCount: 0,
        invalidBoundsCount: 0,
        invalidIndexCount: 0,
        kindCounts: const <String, int>{},
        warnings: const <String>[],
        errors: const <String>[],
      ),
    );

void main() {
  test('PlanScenePictureCache reuses recorded picture across pan frames', () {
    PlanScenePictureCache.instance.invalidate();
    final scene = _makeTestScene(
      bounds: const RenderSceneBounds(
        min: RenderScenePoint(x: 0, y: 0, z: 0),
        max: RenderScenePoint(x: 10, y: 10, z: 3),
      ),
    );

    var recordCount = 0;
    for (var i = 0; i < 10; i++) {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      PlanScenePictureCache.instance.paintCachedPlan(
        canvas: canvas,
        viewportSize: const Size(800, 600),
        scene: scene,
        visibleKinds: const <String>{'wall', 'door', 'window', 'stair'},
        selectedLevelId: 1,
        selectedElementIds: const <String>{},
        highlightedElementId: null,
        displayStyle: RenderSceneDisplayStyle.solid,
        viewportTheme: RenderSceneViewportTheme.light,
        scaleDenominator: 100,
        showRoomTags: true,
        showObjectLabels: false,
        planCamera: RenderScenePlanCameraState(
          center: RenderScenePoint(x: 5.0 + i * 0.25, y: 5.0 + i * 0.15, z: 0),
          zoom: 40.0,
        ),
        recordCallback: (_, __, ___, ____, _____) {
          recordCount++;
        },
      );
      recorder.endRecording().dispose();
    }

    expect(recordCount, 1);
  });

  test('2D stair path_points outside bounds are translated into stair bounds', () {
    final stair = RenderSceneObject(
      elementId: 10,
      kind: 'stair',
      levelId: 1,
      selectable: true,
      visibleByDefault: true,
      revision: 1,
      bounds: const RenderSceneBounds(
        min: RenderScenePoint(x: 8.0, y: 5.0, z: 0.0),
        max: RenderScenePoint(x: 11.0, y: 6.2, z: 3.0),
      ),
      mesh: const RenderSceneMesh(
        positions: <RenderScenePoint>[],
        indices: <int>[],
        normals: <RenderScenePoint>[],
      ),
      materialCategory: 'Stairs',
      metadata: const <String, Object?>{
        'path_points': '0.0,0.0;3.0,0.0',
        'width_meters': 1.2,
      },
    );
    final scene = _makeTestScene(
      bounds: stair.bounds,
      objects: <RenderSceneObject>[stair],
    );
    final painter = FallbackRenderScenePainter(
      scene: scene,
      visibleKinds: const <String>{'stair'},
      selectedElementIds: const <String>{},
      activeElementId: null,
      selectedLevelId: 1,
      highlightedElementId: null,
      projectionMode: RenderSceneProjectionMode.topDown,
      orbitProjectionStyle: RenderSceneOrbitProjectionStyle.perspective,
      displayStyle: RenderSceneDisplayStyle.solid,
      draftWallStart: null,
      draftWallEnd: null,
      draftOpening: null,
      draftSurface: null,
      draftWallThicknessMeters: 0.2,
      draftWallHeightMeters: 3.0,
    );

    final geom = painter.resolveStairPlanGeometryForTest(stair);
    expect(geom, isNotNull);
    final flight = geom!.flights.first;
    expect(flight.walklineStart.x, closeTo(8.0, 0.01));
    expect(flight.walklineEnd.x, closeTo(11.0, 0.01));
    expect(flight.walklineStart.y, closeTo(5.6, 0.01));
  });
}
