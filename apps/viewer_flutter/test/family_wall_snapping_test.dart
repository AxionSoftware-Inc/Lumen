import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_models.dart';
import 'package:viewer_flutter/src/features/authoring/application/geometry/family_wall_snapping.dart';

void main() {
  const dummyDiagnostics = RenderSceneDiagnostics(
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

  test('FamilyWallSnapping snaps furniture flush to horizontal wall', () {
    // Horizontal wall from (0, 10) to (10, 10), thickness = 0.20m
    // Inner wall face is at y = 9.90m
    final wall = RenderSceneObject(
      elementId: 101,
      kind: 'wall',
      levelId: 1,
      selectable: true,
      visibleByDefault: true,
      revision: 1,
      materialCategory: 'basic',
      bounds: const RenderSceneBounds(
        min: RenderScenePoint(x: 0, y: 9.9, z: 0),
        max: RenderScenePoint(x: 10, y: 10.1, z: 3),
      ),
      mesh: const RenderSceneMesh(positions: [], normals: [], indices: []),
      metadata: const {
        'start_x': '0.0',
        'start_y': '10.0',
        'start_z': '0.0',
        'end_x': '10.0',
        'end_y': '10.0',
        'end_z': '0.0',
        'thickness_meters': '0.20',
      },
    );

    // Sofa with width = 2.0m, depth = 0.9m
    // halfW = 1.0m, halfD = 0.45m
    final sofa = RenderSceneObject(
      elementId: 201,
      kind: 'proxy',
      levelId: 1,
      selectable: true,
      visibleByDefault: true,
      revision: 1,
      materialCategory: 'furniture',
      bounds: const RenderSceneBounds(
        min: RenderScenePoint(x: 4.0, y: 4.55, z: 0),
        max: RenderScenePoint(x: 6.0, y: 5.45, z: 0.8),
      ),
      mesh: const RenderSceneMesh(positions: [], normals: [], indices: []),
      metadata: const {
        'family_asset_id': 'builtin-sofa-3seat-v1',
        'width_meters': '2.0',
        'depth_meters': '0.9',
      },
    );

    final scene = RenderScene(
      sceneVersion: 1,
      units: 'meters',
      coordinateSystem: 'X/Y plan, Z up',
      objectCount: 2,
      vertexCount: 0,
      indexCount: 0,
      bounds: const RenderSceneBounds(
        min: RenderScenePoint(x: 0, y: 0, z: 0),
        max: RenderScenePoint(x: 20, y: 20, z: 10),
      ),
      levels: const [],
      materials: const [],
      sections: const [],
      objects: [wall, sofa],
      source: 'test',
      diagnostics: dummyDiagnostics,
    );

    // User grabs sofa at center (5.0, 5.0) and drags to near wall at (5.0, 9.35)
    // Distance to target center (9.45) is 0.10m, well within 0.40m tolerance
    final result = FamilyWallSnapping.snapPoint(
      scene: scene,
      target: sofa,
      rawPoint: const RenderScenePoint(x: 5.0, y: 9.35, z: 0),
      anchorPoint: const RenderScenePoint(x: 5.0, y: 5.0, z: 0),
    );

    expect(result.isSnappedToWall, isTrue);
    expect(result.snappedWall?.elementId, equals(101));

    // Snapped center should be at y = 9.45 (so back edge is at 9.45 + 0.45 = 9.90, exactly on wall face)
    expect(result.snappedDelta.y, closeTo(4.45, 1e-4));
    final snappedCenterY = sofa.bounds.center.y + result.snappedDelta.y;
    expect(snappedCenterY, closeTo(9.45, 1e-4));
    final backEdgeY = snappedCenterY + 0.45;
    expect(backEdgeY, closeTo(9.90, 1e-4)); // Exactly flush against wall face!
  });

  test('FamilyWallSnapping snaps furniture into L-corner between two walls', () {
    // Wall 1: horizontal along y = 10 from x=0 to x=10 (inner face y=9.90)
    final wall1 = RenderSceneObject(
      elementId: 101,
      kind: 'wall',
      levelId: 1,
      selectable: true,
      visibleByDefault: true,
      revision: 1,
      materialCategory: 'basic',
      bounds: const RenderSceneBounds(
        min: RenderScenePoint(x: 0, y: 9.9, z: 0),
        max: RenderScenePoint(x: 10, y: 10.1, z: 3),
      ),
      mesh: const RenderSceneMesh(positions: [], normals: [], indices: []),
      metadata: const {
        'start_x': '0.0',
        'start_y': '10.0',
        'start_z': '0.0',
        'end_x': '10.0',
        'end_y': '10.0',
        'end_z': '0.0',
        'thickness_meters': '0.20',
      },
    );

    // Wall 2: vertical along x = 0 from y=0 to y=10 (inner face x=0.10)
    final wall2 = RenderSceneObject(
      elementId: 102,
      kind: 'wall',
      levelId: 1,
      selectable: true,
      visibleByDefault: true,
      revision: 1,
      materialCategory: 'basic',
      bounds: const RenderSceneBounds(
        min: RenderScenePoint(x: -0.1, y: 0, z: 0),
        max: RenderScenePoint(x: 0.1, y: 10, z: 3),
      ),
      mesh: const RenderSceneMesh(positions: [], normals: [], indices: []),
      metadata: const {
        'start_x': '0.0',
        'start_y': '0.0',
        'start_z': '0.0',
        'end_x': '0.0',
        'end_y': '10.0',
        'end_z': '0.0',
        'thickness_meters': '0.20',
      },
    );

    // Wardrobe: width = 1.20m (halfW = 0.60m), depth = 0.60m (halfD = 0.30m)
    final wardrobe = RenderSceneObject(
      elementId: 202,
      kind: 'proxy',
      levelId: 1,
      selectable: true,
      visibleByDefault: true,
      revision: 1,
      materialCategory: 'furniture',
      bounds: const RenderSceneBounds(
        min: RenderScenePoint(x: 2.4, y: 2.7, z: 0),
        max: RenderScenePoint(x: 3.6, y: 3.3, z: 2.1),
      ),
      mesh: const RenderSceneMesh(positions: [], normals: [], indices: []),
      metadata: const {
        'family_asset_id': 'builtin-wardrobe-v1',
        'width_meters': '1.20',
        'depth_meters': '0.60',
      },
    );

    final scene = RenderScene(
      sceneVersion: 1,
      units: 'meters',
      coordinateSystem: 'X/Y plan, Z up',
      objectCount: 3,
      vertexCount: 0,
      indexCount: 0,
      bounds: const RenderSceneBounds(
        min: RenderScenePoint(x: 0, y: 0, z: 0),
        max: RenderScenePoint(x: 20, y: 20, z: 10),
      ),
      levels: const [],
      materials: const [],
      sections: const [],
      objects: [wall1, wall2, wardrobe],
      source: 'test',
      diagnostics: dummyDiagnostics,
    );

    // Drag wardrobe to near top-left corner
    final initialCenter = wardrobe.bounds.center; // (3.0, 3.0)
    final result = FamilyWallSnapping.snapPoint(
      scene: scene,
      target: wardrobe,
      rawPoint: const RenderScenePoint(x: 0.85, y: 9.45, z: 0),
      anchorPoint: initialCenter,
    );

    expect(result.isSnappedToWall, isTrue);
    final snappedCenter = initialCenter + result.snappedDelta;

    // Flush to Wall 1 (y = 9.90 - 0.30 = 9.60)
    expect(snappedCenter.y, closeTo(9.60, 1e-4));
    // Flush to Wall 2 (x = 0.10 + 0.60 = 0.70)
    expect(snappedCenter.x, closeTo(0.70, 1e-4));
  });
}
