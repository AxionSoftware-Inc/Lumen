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
    expect(geom, isNotNull);
    expect(geom!.flights.length, 2);
    expect(geom.landings.length, 1);
    expect(geom.cutBreakSegments, isNotEmpty);
  });

  test('short 3-step stair renders exactly 3 treads without cut break line', () {
    final shortStair = RenderSceneObject(
      elementId: 202,
      kind: 'stair',
      levelId: 1,
      selectable: true,
      visibleByDefault: true,
      revision: 1,
      materialCategory: 'structural',
      bounds: const RenderSceneBounds(
        min: RenderScenePoint(x: 1.0, y: 1.0, z: 0.0),
        max: RenderScenePoint(x: 1.84, y: 2.2, z: 0.525),
      ),
      mesh: const RenderSceneMesh(positions: [], normals: [], indices: []),
      metadata: const {
        'width_meters': '1.2',
        'total_run_meters': '0.84',
        'total_rise_meters': '0.525',
        'tread_count': '3',
        'riser_count': '3',
        'path_points': '1.0,1.6;1.84,1.6',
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
        objects: [shortStair],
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

    final geom = painter.resolveStairPlanGeometryForTest(shortStair);
    expect(geom, isNotNull);
    // Exactly 1 flight
    expect(geom!.flights.length, 1);
    final flight = geom.flights.first;
    // Exactly 3 treads
    expect(flight.stepCount, 3);
    // 4 nosing lines (start + 3 step lines)
    expect(flight.treadLines.length, 4);
    // No cut line because rise is only 0.525m (below cut plane)
    expect(flight.cutStepIndex, -1);
    expect(geom.cutBreakSegments, isEmpty);
    // Walkline connects start to end
    expect(geom.fullWalkline.length, 2);
    expect(geom.fullWalkline.first.x, closeTo(1.0, 0.01));
    expect(geom.fullWalkline.last.x, closeTo(1.84, 0.01));
  });
}
