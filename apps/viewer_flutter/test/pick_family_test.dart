import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_models.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_projection.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_types.dart';

void main() {
  test('pickObjectAt picks family over floor slab and ceiling in topDown plan', () {
    final floor = RenderSceneObject(
      elementId: 10,
      kind: 'floor',
      levelId: 1,
      selectable: true,
      visibleByDefault: true,
      revision: 1,
      materialCategory: 'basic',
      bounds: const RenderSceneBounds(
        min: RenderScenePoint(x: 0, y: 0, z: 0),
        max: RenderScenePoint(x: 20, y: 20, z: 0.3),
      ),
      mesh: const RenderSceneMesh(
        positions: [
          RenderScenePoint(x: 0, y: 0, z: 0),
          RenderScenePoint(x: 20, y: 0, z: 0),
          RenderScenePoint(x: 20, y: 20, z: 0),
          RenderScenePoint(x: 0, y: 20, z: 0),
        ],
        normals: [],
        indices: [0, 1, 2, 0, 2, 3],
      ),
      metadata: const {},
    );

    final ceiling = RenderSceneObject(
      elementId: 61,
      kind: 'ceiling',
      levelId: 1,
      selectable: true,
      visibleByDefault: true,
      revision: 1,
      materialCategory: 'basic',
      bounds: const RenderSceneBounds(
        min: RenderScenePoint(x: 0, y: 0, z: 2.7),
        max: RenderScenePoint(x: 20, y: 20, z: 3.0),
      ),
      mesh: const RenderSceneMesh(
        positions: [
          RenderScenePoint(x: 0, y: 0, z: 2.8),
          RenderScenePoint(x: 20, y: 0, z: 2.8),
          RenderScenePoint(x: 20, y: 20, z: 2.8),
          RenderScenePoint(x: 0, y: 20, z: 2.8),
        ],
        normals: [],
        indices: [0, 1, 2, 0, 2, 3],
      ),
      metadata: const {},
    );

    final sofa = RenderSceneObject(
      elementId: 20,
      kind: 'proxy',
      levelId: 1,
      selectable: true,
      visibleByDefault: true,
      revision: 1,
      materialCategory: 'furniture',
      bounds: const RenderSceneBounds(
        min: RenderScenePoint(x: 4.0, y: 4.5, z: 0),
        max: RenderScenePoint(x: 6.0, y: 5.5, z: 0.8),
      ),
      mesh: const RenderSceneMesh(positions: [], normals: [], indices: []),
      metadata: const {
        'family_asset_id': 'builtin-sofa-3seat-v1',
      },
    );

    final scene = RenderScene(
      sceneVersion: 1,
      units: 'meters',
      coordinateSystem: 'X/Y plan, Z up',
      objectCount: 3,
      vertexCount: 8,
      indexCount: 12,
      bounds: const RenderSceneBounds(
        min: RenderScenePoint(x: 0, y: 0, z: 0),
        max: RenderScenePoint(x: 20, y: 20, z: 10),
      ),
      levels: const [],
      materials: const [],
      sections: const [],
      objects: [ceiling, floor, sofa],
      source: 'test',
      diagnostics: const RenderSceneDiagnostics(
        source: 'test',
        objectCount: 3,
        selectableObjectCount: 3,
        visibleObjectCount: 3,
        vertexCount: 8,
        indexCount: 12,
        triangleCount: 4,
        levelCount: 1,
        missingGeometryCount: 0,
        invalidBoundsCount: 0,
        invalidIndexCount: 0,
        kindCounts: <String, int>{},
        warnings: <String>[],
        errors: <String>[],
      ),
    );

    const size = Size(1000, 1000);
    final projection = RenderSceneProjection(
      sceneBounds: scene.bounds,
      canvasSize: size,
      projectionMode: RenderSceneProjectionMode.topDown,
      orbitProjectionStyle: RenderSceneOrbitProjectionStyle.perspective,
      planCamera: const RenderScenePlanCameraState(
        center: RenderScenePoint(x: 10, y: 10, z: 0),
        zoom: 40.0,
      ),
      camera: const RenderSceneCameraState(
        center: RenderScenePoint(x: 10, y: 10, z: 0),
        distance: 20.0,
        yawRadians: 0.0,
        pitchRadians: 0.5,
        zoomScale: 1.0,
      ),
      padding: 0.0,
    );

    // Tap slightly off-center on the sofa (at x=4.8, y=5.2)
    final tapScreen = projection.project(const RenderScenePoint(x: 4.8, y: 5.2, z: 0.0)).screen;

    final picked = pickObjectAt(
      scene: scene,
      size: size,
      localPosition: tapScreen,
      projectionMode: RenderSceneProjectionMode.topDown,
      orbitProjectionStyle: RenderSceneOrbitProjectionStyle.perspective,
      planCamera: const RenderScenePlanCameraState(
        center: RenderScenePoint(x: 10, y: 10, z: 0),
        zoom: 40.0,
      ),
      camera: const RenderSceneCameraState(
        center: RenderScenePoint(x: 10, y: 10, z: 0),
        distance: 20.0,
        yawRadians: 0.0,
        pitchRadians: 0.5,
        zoomScale: 1.0,
      ),
      visibleKinds: const {'floor', 'ceiling', 'proxy'},
      padding: 0.0,
    );

    expect(picked?.elementId, equals(20));
  });
}
