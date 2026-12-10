import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_models.dart';
import 'package:viewer_flutter/src/features/mep/application/mep_network_geometry.dart';

RenderSceneObject _boxPipe({
  required int id,
  required String kind,
  required RenderScenePoint start,
  required RenderScenePoint end,
  double halfThickness = 0.05,
  bool includeAxisMeta = true,
  List<int> connectedIds = const <int>[],
}) {
  final minX = (start.x < end.x ? start.x : end.x) - halfThickness;
  final maxX = (start.x > end.x ? start.x : end.x) + halfThickness;
  final minY = (start.y < end.y ? start.y : end.y) - halfThickness;
  final maxY = (start.y > end.y ? start.y : end.y) + halfThickness;
  final minZ = (start.z < end.z ? start.z : end.z) - halfThickness;
  final maxZ = (start.z > end.z ? start.z : end.z) + halfThickness;

  final positions = <RenderScenePoint>[
    RenderScenePoint(x: minX, y: minY, z: minZ),
    RenderScenePoint(x: maxX, y: minY, z: minZ),
    RenderScenePoint(x: maxX, y: maxY, z: minZ),
    RenderScenePoint(x: minX, y: maxY, z: minZ),
    RenderScenePoint(x: minX, y: minY, z: maxZ),
    RenderScenePoint(x: maxX, y: minY, z: maxZ),
    RenderScenePoint(x: maxX, y: maxY, z: maxZ),
    RenderScenePoint(x: minX, y: maxY, z: maxZ),
  ];

  final meta = <String, Object?>{};
  if (includeAxisMeta) {
    meta['axis_start_x'] = start.x.toString();
    meta['axis_start_y'] = start.y.toString();
    meta['axis_start_z'] = start.z.toString();
    meta['axis_end_x'] = end.x.toString();
    meta['axis_end_y'] = end.y.toString();
    meta['axis_end_z'] = end.z.toString();
  }
  if (connectedIds.isNotEmpty) {
    meta['mep_connected_ids'] = connectedIds.join(',');
  }

  return RenderSceneObject(
    elementId: id,
    kind: kind,
    levelId: 1,
    selectable: true,
    visibleByDefault: true,
    revision: 1,
    bounds: RenderSceneBounds(
      min: RenderScenePoint(x: minX, y: minY, z: minZ),
      max: RenderScenePoint(x: maxX, y: maxY, z: maxZ),
    ),
    mesh: RenderSceneMesh(
      positions: positions,
      indices: const <int>[0, 1, 2, 0, 2, 3],
      normals: const <RenderScenePoint>[],
    ),
    materialCategory: 'mep',
    metadata: meta,
  );
}

RenderScene _sceneWith(List<RenderSceneObject> objects) {
  return RenderScene(
    sceneVersion: 1,
    units: 'meters',
    coordinateSystem: 'z-up',
    objectCount: objects.length,
    vertexCount: objects.fold<int>(0, (sum, o) => sum + o.mesh.positions.length),
    indexCount: objects.fold<int>(0, (sum, o) => sum + o.mesh.indices.length),
    bounds: RenderSceneBounds(
      min: const RenderScenePoint(x: -10, y: -10, z: -10),
      max: const RenderScenePoint(x: 20, y: 20, z: 20),
    ),
    levels: const <RenderSceneLevel>[],
    objects: objects,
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
      levelCount: 0,
      missingGeometryCount: 0,
      invalidBoundsCount: 0,
      invalidIndexCount: 0,
      kindCounts: const <String, int>{},
      warnings: const <String>[],
      errors: const <String>[],
    ),
  );
}

void main() {
  test('moving horizontal pipe translates elbow and stretches connected pipe', () {
    final pipeX = _boxPipe(
      id: 1,
      kind: 'Pipe',
      start: const RenderScenePoint(x: 0, y: 0, z: 3),
      end: const RenderScenePoint(x: 4, y: 0, z: 3),
      connectedIds: const [2],
    );
    final elbow = _boxPipe(
      id: 2,
      kind: 'PipeFitting',
      start: const RenderScenePoint(x: 3.95, y: 0, z: 3),
      end: const RenderScenePoint(x: 4.05, y: 0.05, z: 3),
      halfThickness: 0.08,
      includeAxisMeta: false,
      connectedIds: const [1, 3],
    );
    final pipeY = _boxPipe(
      id: 3,
      kind: 'Pipe',
      start: const RenderScenePoint(x: 4, y: 0, z: 3),
      end: const RenderScenePoint(x: 4, y: 5, z: 3),
      connectedIds: const [2],
    );

    final scene = _sceneWith([pipeX, elbow, pipeY]);
    final result = MepNetworkGeometry.applyMepMove(
      scene: scene,
      target: pipeX,
      delta: const RenderScenePoint(x: 0, y: 1.5, z: 0),
    );

    expect(result.plan.translatedFittingIds, contains(2));
    expect(result.plan.stretchedNeighborCount, 1);

    final movedPipeX = result.scene.objects.firstWhere((o) => o.elementId == 1);
    final movedElbow = result.scene.objects.firstWhere((o) => o.elementId == 2);
    final stretchedPipeY = result.scene.objects.firstWhere((o) => o.elementId == 3);

    expect(movedPipeX.bounds.center.y, closeTo(1.5, 1e-3));
    expect(movedElbow.bounds.center.y, closeTo(1.525, 0.05));

    final yAxis = MepNetworkGeometry.curveEndpoints(stretchedPipeY)!;
    expect(yAxis.start.y, closeTo(1.5, 1e-3));
    expect(yAxis.end.y, closeTo(5.0, 1e-3));
  });

  test('moving horizontal duct up in 3D (Z) moves elbow and stretches vertical riser', () {
    final ductX = _boxPipe(
      id: 10,
      kind: 'Duct',
      start: const RenderScenePoint(x: 0, y: 2, z: 3),
      end: const RenderScenePoint(x: 5, y: 2, z: 3),
      includeAxisMeta: false,
    );
    final elbow = _boxPipe(
      id: 11,
      kind: 'DuctFitting',
      start: const RenderScenePoint(x: 4.95, y: 2, z: 2.95),
      end: const RenderScenePoint(x: 5.05, y: 2, z: 3.05),
      halfThickness: 0.12,
      includeAxisMeta: false,
    );
    final riserZ = _boxPipe(
      id: 12,
      kind: 'Duct',
      start: const RenderScenePoint(x: 5, y: 2, z: 0),
      end: const RenderScenePoint(x: 5, y: 2, z: 3),
      includeAxisMeta: false,
    );

    final scene = _sceneWith([ductX, elbow, riserZ]);
    final result = MepNetworkGeometry.applyMepMove(
      scene: scene,
      target: ductX,
      delta: const RenderScenePoint(x: 0, y: 0, z: 0.8),
    );

    expect(result.plan.translatedFittingIds, contains(11));
    expect(result.plan.stretchedNeighborCount, 1);

    final movedDuct = result.scene.objects.firstWhere((o) => o.elementId == 10);
    final movedElbow = result.scene.objects.firstWhere((o) => o.elementId == 11);
    final stretchedRiser = result.scene.objects.firstWhere((o) => o.elementId == 12);

    expect(movedDuct.bounds.center.z, closeTo(3.8, 1e-3));
    expect(movedElbow.bounds.center.z, closeTo(3.8, 1e-3));
    expect(stretchedRiser.bounds.min.z, closeTo(-0.05, 1e-3));
    expect(stretchedRiser.bounds.max.z, closeTo(3.85, 1e-3));
  });
}
