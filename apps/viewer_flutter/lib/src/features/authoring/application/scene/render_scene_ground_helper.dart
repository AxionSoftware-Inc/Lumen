import 'dart:math' as math;
import '../../../../core/application/render_scene/render_scene_models.dart';

/// Manages the default selectable and deletable ground plane element in the BIM scene.
abstract final class RenderSceneGroundHelper {
  static const int defaultGroundElementId = 999999;
  static const String groundKind = 'site';

  /// Returns true if the scene contains a dedicated ground/site plane object.
  static bool hasGround(RenderScene scene) {
    return scene.objects.any((o) =>
        o.kindKey == groundKind ||
        o.elementId == defaultGroundElementId ||
        o.metadata['is_ground_plane'] == true);
  }

  /// Returns the ground object from the scene, if present.
  static RenderSceneObject? findGround(RenderScene scene) {
    return scene.objects.where((o) =>
        o.kindKey == groundKind ||
        o.elementId == defaultGroundElementId ||
        o.metadata['is_ground_plane'] == true).firstOrNull;
  }

  /// Creates a canonical default ground plane object fitted to the scene's geometry.
  static RenderSceneObject createDefaultGroundObject(
    RenderScene scene, {
    double? elevation,
    double? customMargin,
    String? materialColor,
  }) {
    final buildingObjects = scene.objects
        .where((o) =>
            o.kindKey != groundKind &&
            o.elementId != defaultGroundElementId &&
            o.metadata['is_ground_plane'] != true)
        .toList(growable: false);

    double minX = -20.0, maxX = 20.0, minY = -20.0, maxY = 20.0, minZ = 0.0, maxZ = 3.0;

    if (buildingObjects.isNotEmpty) {
      minX = buildingObjects.map((o) => o.bounds.min.x).reduce(math.min);
      maxX = buildingObjects.map((o) => o.bounds.max.x).reduce(math.max);
      minY = buildingObjects.map((o) => o.bounds.min.y).reduce(math.min);
      maxY = buildingObjects.map((o) => o.bounds.max.y).reduce(math.max);
      minZ = buildingObjects.map((o) => o.bounds.min.z).reduce(math.min);
      maxZ = buildingObjects.map((o) => o.bounds.max.z).reduce(math.max);
    }

    final buildingHeight = (maxZ - minZ).clamp(1.0, 500.0);
    final buildingSpan = math.max(maxX - minX, maxY - minY).clamp(2.0, 500.0);
    final margin = customMargin ?? math.max(30.0, math.max(buildingHeight * 2.5, buildingSpan * 0.75));

    final gMinX = minX - margin;
    final gMaxX = maxX + margin;
    final gMinY = minY - margin;
    final gMaxY = maxY + margin;
    final gZ = elevation ?? (minZ - 0.005);

    final p0 = RenderScenePoint(x: gMinX, y: gMinY, z: gZ);
    final p1 = RenderScenePoint(x: gMaxX, y: gMinY, z: gZ);
    final p2 = RenderScenePoint(x: gMaxX, y: gMaxY, z: gZ);
    final p3 = RenderScenePoint(x: gMinX, y: gMaxY, z: gZ);

    final positions = <RenderScenePoint>[p0, p1, p2, p3];
    // Two triangles, counter-clockwise viewed from above (+Z is normal)
    final indices = <int>[0, 1, 2, 0, 2, 3];
    final normals = <RenderScenePoint>[
      const RenderScenePoint(x: 0, y: 0, z: 1),
      const RenderScenePoint(x: 0, y: 0, z: 1),
      const RenderScenePoint(x: 0, y: 0, z: 1),
      const RenderScenePoint(x: 0, y: 0, z: 1),
    ];

    final edges = <RenderSceneFeatureEdge>[
      RenderSceneFeatureEdge(start: p0, end: p1, role: 'silhouette'),
      RenderSceneFeatureEdge(start: p1, end: p2, role: 'silhouette'),
      RenderSceneFeatureEdge(start: p2, end: p3, role: 'silhouette'),
      RenderSceneFeatureEdge(start: p3, end: p0, role: 'silhouette'),
    ];

    final mesh = RenderSceneMesh(
      positions: positions,
      indices: indices,
      normals: normals,
      triangleMaterialIds: const <int>[],
    );

    final bounds = RenderSceneBounds(
      min: RenderScenePoint(x: gMinX, y: gMinY, z: gZ - 0.05),
      max: RenderScenePoint(x: gMaxX, y: gMaxY, z: gZ + 0.02),
    );

    return RenderSceneObject(
      elementId: defaultGroundElementId,
      kind: groundKind,
      levelId: scene.levels.firstOrNull?.levelId ?? 0,
      selectable: true,
      visibleByDefault: true,
      revision: 1,
      bounds: bounds,
      mesh: mesh,
      materialCategory: 'ground',
      featureEdges: edges,
      metadata: <String, Object?>{
        'name': 'Yer (Ground)',
        'elevation': gZ,
        'margin': margin,
        'is_ground_plane': true,
        'material_name': 'Yer / Landshaft',
        'material_color': materialColor ?? '#DCE1E3',
      },
    );
  }

  /// Ensures that the scene has a ground object, unless the user explicitly deleted it.
  static RenderScene ensureDefaultGround(
    RenderScene scene, {
    bool userDeletedGround = false,
  }) {
    if (userDeletedGround) return scene;
    if (hasGround(scene)) return scene;
    if (scene.objects.isEmpty) return scene;

    final ground = createDefaultGroundObject(scene);
    final nextObjects = <RenderSceneObject>[ground, ...scene.objects];
    return scene.copyWith(objects: nextObjects);
  }

  /// Updates the elevation level of the ground plane in the scene.
  static RenderScene updateGroundElevation(
    RenderScene scene,
    double newElevation,
  ) {
    final ground = findGround(scene);
    if (ground == null) {
      final newGround = createDefaultGroundObject(scene, elevation: newElevation);
      return scene.copyWith(objects: <RenderSceneObject>[newGround, ...scene.objects]);
    }

    final oldZ = (ground.metadata['elevation'] as num?)?.toDouble() ?? ground.bounds.max.z;
    final dz = newElevation - oldZ;

    final updatedPositions = ground.mesh.positions
        .map((p) => RenderScenePoint(x: p.x, y: p.y, z: p.z + dz))
        .toList(growable: false);

    final updatedEdges = ground.featureEdges
        .map((e) => RenderSceneFeatureEdge(
              start: RenderScenePoint(x: e.start.x, y: e.start.y, z: e.start.z + dz),
              end: RenderScenePoint(x: e.end.x, y: e.end.y, z: e.end.z + dz),
              role: e.role,
            ))
        .toList(growable: false);

    final updatedBounds = RenderSceneBounds(
      min: RenderScenePoint(x: ground.bounds.min.x, y: ground.bounds.min.y, z: ground.bounds.min.z + dz),
      max: RenderScenePoint(x: ground.bounds.max.x, y: ground.bounds.max.y, z: ground.bounds.max.z + dz),
    );

    final updatedMesh = RenderSceneMesh(
      positions: updatedPositions,
      indices: ground.mesh.indices,
      normals: ground.mesh.normals,
      triangleMaterialIds: ground.mesh.triangleMaterialIds,
    );

    final updatedMetadata = Map<String, Object?>.from(ground.metadata)
      ..['elevation'] = newElevation;

    final updatedGround = ground.copyWith(
      bounds: updatedBounds,
      mesh: updatedMesh,
      featureEdges: updatedEdges,
      metadata: updatedMetadata,
      revision: ground.revision + 1,
    );

    final nextObjects = scene.objects
        .map((o) => (o.elementId == ground.elementId || o.kindKey == groundKind) ? updatedGround : o)
        .toList(growable: false);

    return scene.copyWith(objects: nextObjects);
  }
}
