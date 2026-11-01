import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_models.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_painter.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_types.dart';

void main() {
  test('stair plan geometry debug', () {
    final stair = RenderSceneObject(
      elementId: 101,
      kind: 'stair',
      levelId: 1,
      selectable: true,
      visibleByDefault: true,
      revision: 1,
      materialCategory: 'structural',
      bounds: const RenderSceneBounds(
        min: RenderScenePoint(x: 4.075, y: 1.75, z: 0.0),
        max: RenderScenePoint(x: 6.45, y: 4.875, z: 3.2),
      ),
      mesh: const RenderSceneMesh(positions: [], normals: [], indices: []),
      metadata: const {
        'width_meters': '1.15',
        'total_run_meters': '4.35',
        'total_rise_meters': '3.2',
        'tread_count': '17',
        'riser_count': '18',
        'path_points': '4.65,1.75;4.65,4.30;6.45,4.30',
      },
    );

    final painter = FallbackRenderScenePainter(
      scene: RenderScene(
        sceneVersion: 1,
        units: 'meters',
        coordinateSystem: 'X/Y plan, Z up',
        objectCount: 1,
        vertexCount: 0,
        indexCount: 0,
        bounds: const RenderSceneBounds(
          min: RenderScenePoint(x: 0, y: 0, z: 0),
          max: RenderScenePoint(x: 10, y: 10, z: 3),
        ),
        objects: [stair],
        levels: const [],
        materials: const [],
        sections: const [],
        source: 'test',
        diagnostics: const RenderSceneDiagnostics(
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
        ),
      ),
      visibleKinds: const {'stair'},
      selectedElementIds: const {},
      activeElementId: null,
      selectedLevelId: null,
      highlightedElementId: null,
      projectionMode: RenderSceneProjectionMode.topDown,
      orbitProjectionStyle: RenderSceneOrbitProjectionStyle.orthographic,
      displayStyle: RenderSceneDisplayStyle.solid,
      camera: const RenderSceneCameraState(
        center: RenderScenePoint(x: 0, y: 0, z: 0),
        distance: 24,
        yawRadians: 0,
        pitchRadians: 0,
        zoomScale: 1,
      ),
      planCamera: const RenderScenePlanCameraState(
        center: RenderScenePoint(x: 0, y: 0, z: 0),
        zoom: 50,
      ),
      draftWallStart: null,
      draftWallEnd: null,
      draftOpening: null,
      draftSurface: null,
      draftWallThicknessMeters: 0.2,
      draftWallHeightMeters: 3,
      showObjectLabels: false,
      showReferenceGrid: false,
    );

    final geom = painter.resolveStairPlanGeometryForTest(stair);
    // print('DEBUG GEOM: flights=${geom?.flights.length}, landings=${geom?.landings.length}');
    if (geom != null) {
      for (var f = 0; f < geom.flights.length; f++) {
        final fl = geom.flights[f];
        // print('Flight $f: start=${fl.start}, end=${fl.end}, steps=${fl.stepCount}');
        for (var s = 0; s < fl.treadLines.length; s++) {
          // print('  step $s: (${fl.treadLines[s].$1.x.toStringAsFixed(3)}, ${fl.treadLines[s].$1.y.toStringAsFixed(3)}) -> (${fl.treadLines[s].$2.x.toStringAsFixed(3)}, ${fl.treadLines[s].$2.y.toStringAsFixed(3)})');
        }
      }
      for (var l = 0; l < geom.landings.length; l++) {
        final poly = geom.landings[l].map((p) => '(${p.x.toStringAsFixed(3)}, ${p.y.toStringAsFixed(3)})').join(', ');
        // print('Landing $l: [$poly]');
      }
      for (var w = 0; w < geom.fullWalkline.length; w++) {
        // print('Walkline $w: (${geom.fullWalkline[w].x.toStringAsFixed(3)}, ${geom.fullWalkline[w].y.toStringAsFixed(3)})');
      }
      for (var b = 0; b < geom.cutBreakSegments.length; b++) {
        // print('CutBreak $b: (${geom.cutBreakSegments[b].$1.x.toStringAsFixed(3)}, ${geom.cutBreakSegments[b].$1.y.toStringAsFixed(3)}) -> (${geom.cutBreakSegments[b].$2.x.toStringAsFixed(3)}, ${geom.cutBreakSegments[b].$2.y.toStringAsFixed(3)})');
      }
    }
  });
}
