import 'dart:math' as math;

import '../../../../core/application/engine/viewer_project_session.dart';
import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../authoring/application/scene/render_scene_editor.dart';

/// Resolves 2D plan-view element picks with BIM category precedence
/// (openings > family fixtures > native hit-test > walls > rooms).
class WorkspacePlanPickResolver {
  const WorkspacePlanPickResolver._();

  static int selectionTierForObject(RenderSceneObject object) {
    final kind = object.kindKey;
    if (kind == 'door' || kind == 'window') return 0;
    if (kind == 'proxy' ||
        kind == 'column' ||
        kind == 'furniture' ||
        kind == 'fixture' ||
        kind == 'casework' ||
        kind == 'generic' ||
        kind == 'stair' ||
        object.materialCategory.toLowerCase() == 'furniture' ||
        object.metadata.containsKey('family_asset_id') ||
        object.metadata.containsKey('property.family_asset_id')) {
      return 1;
    }
    if (kind == 'wall' || kind == 'beam') return 2;
    if (kind == 'floor' || kind == 'ceiling' || kind == 'roof') return 3;
    if (kind == 'room') return 4;
    return 5;
  }

  static RenderSceneObject? resolvePlanPick({
    required RenderScene? scene,
    required ViewerEngineSession? engineSession,
    required bool engineBackedMode,
    required Set<String> visibleKinds,
    required int? activeLevelId,
    required RenderScenePoint point,
    required Set<String> allowedKinds,
    required double toleranceMeters,
  }) {
    if (scene == null) return null;
    try {
      // Plan symbols extend beyond the small opening mesh. Resolve them
      // before the native wall-body candidate so tapping a door swing or
      // window glazing line selects the hosted opening itself.
      if (allowedKinds.isEmpty) {
        final opening = RenderSceneQueries.openingAtPlanPoint(
          scene,
          point,
          toleranceMeters: math.max(toleranceMeters, 0.35),
          levelId: activeLevelId,
        );
        if (opening != null) return opening;
      }

      // Furniture and family fixtures take strict precedence in 2D plan view
      // over background slabs, ceilings, and floors.
      if (allowedKinds.isEmpty ||
          allowedKinds.contains('proxy') ||
          allowedKinds.contains('furniture')) {
        final nearbyFamily = findFamilyNearPlanPoint(
          scene,
          point,
          activeLevelId: activeLevelId,
          toleranceMeters: toleranceMeters.clamp(0.08, 0.25),
        );
        if (nearbyFamily != null) return nearbyFamily;
      }

      if (engineBackedMode && engineSession != null) {
        final candidates = engineSession.hitTest(
          point.x,
          point.y,
          toleranceMeters: toleranceMeters,
        );
        RenderSceneObject? bestCandidate;
        var bestTier = 9999;
        for (final candidate in candidates) {
          final object = scene.objectById(candidate.elementId);
          if (object == null) continue;
          if (visibleKinds.isNotEmpty &&
              !visibleKinds.contains(object.kindKey)) {
            continue;
          }
          if (allowedKinds.isNotEmpty &&
              !allowedKinds.contains(object.kindKey)) {
            continue;
          }
          final tier = selectionTierForObject(object);
          if (tier < bestTier) {
            bestTier = tier;
            bestCandidate = object;
            if (bestTier <= 1) break;
          }
        }
        if (bestCandidate != null) return bestCandidate;
      }

      if (allowedKinds.isEmpty || allowedKinds.contains('wall')) {
        final nearbyWall = findWallNearPlanPoint(
          scene,
          point,
          activeLevelId: activeLevelId,
          toleranceMeters: toleranceMeters,
        );
        if (nearbyWall != null &&
            (visibleKinds.isEmpty || visibleKinds.contains('wall'))) {
          return nearbyWall;
        }
      }

      // Tap inside room interior selects the room element.
      if (allowedKinds.isEmpty || allowedKinds.contains('room')) {
        final room = RenderSceneEditor.roomContainingPoint(
          scene,
          point,
          levelId: activeLevelId,
        );
        if (room != null &&
            (visibleKinds.isEmpty || visibleKinds.contains('room'))) {
          return room;
        }
      }
    } catch (_) {
      // The mesh picker remains a safe fallback while a project is loading or
      // when a legacy engine does not expose the spatial query.
    }
    return null;
  }

  static RenderSceneObject? findFamilyNearPlanPoint(
    RenderScene scene,
    RenderScenePoint point, {
    required int? activeLevelId,
    double toleranceMeters = 0.25,
  }) {
    RenderSceneObject? best;
    var bestDistance = double.infinity;
    for (final object in scene.objects) {
      if (activeLevelId != null &&
          object.levelId != null &&
          object.levelId != activeLevelId) {
        continue;
      }
      final isFamily = object.kindKey == 'proxy' ||
          object.kindKey == 'furniture' ||
          object.kindKey == 'fixture' ||
          object.kindKey == 'casework' ||
          object.kindKey == 'column' ||
          object.kindKey == 'stair' ||
          object.materialCategory.toLowerCase() == 'furniture' ||
          object.metadata.containsKey('family_asset_id') ||
          object.metadata.containsKey('property.family_asset_id');
      if (!isFamily) continue;

      final bounds = object.bounds;
      if (!bounds.isFinite) continue;

      final minX = math.min(bounds.min.x, bounds.max.x) - toleranceMeters;
      final maxX = math.max(bounds.min.x, bounds.max.x) + toleranceMeters;
      final minY = math.min(bounds.min.y, bounds.max.y) - toleranceMeters;
      final maxY = math.max(bounds.min.y, bounds.max.y) + toleranceMeters;

      if (point.x >= minX &&
          point.x <= maxX &&
          point.y >= minY &&
          point.y <= maxY) {
        final centerX = (bounds.min.x + bounds.max.x) * 0.5;
        final centerY = (bounds.min.y + bounds.max.y) * 0.5;
        final dx = point.x - centerX;
        final dy = point.y - centerY;
        final dist = dx * dx + dy * dy;
        if (dist < bestDistance) {
          bestDistance = dist;
          best = object;
        }
      }
    }
    return best;
  }

  static RenderSceneObject? findWallNearPlanPoint(
    RenderScene scene,
    RenderScenePoint point, {
    required int? activeLevelId,
    double toleranceMeters = 0.45,
  }) {
    RenderSceneObject? best;
    var bestDistance = double.infinity;
    for (final wall in scene.objects) {
      if (wall.kindKey != 'wall' ||
          (activeLevelId != null && wall.levelId != activeLevelId)) {
        continue;
      }
      final start = RenderSceneEditor.wallStartPoint(wall);
      final end = RenderSceneEditor.wallEndPoint(wall);
      if (start == null || end == null) continue;
      final axis = end - start;
      final lengthSquared = axis.x * axis.x + axis.y * axis.y;
      if (lengthSquared <= 1e-9) continue;
      final rawT =
          ((point.x - start.x) * axis.x + (point.y - start.y) * axis.y) /
              lengthSquared;
      final t = rawT.clamp(0.0, 1.0);
      final projected = RenderScenePoint(
        x: start.x + axis.x * t,
        y: start.y + axis.y * t,
        z: point.z,
      );
      final dx = projected.x - point.x;
      final dy = projected.y - point.y;
      final distance = math.sqrt(dx * dx + dy * dy);
      final wallTolerance = math.max(
        toleranceMeters,
        (RenderSceneEditor.wallThickness(wall) ?? 0.30) * 0.5 + 0.12,
      );
      if (distance <= wallTolerance && distance < bestDistance) {
        best = wall;
        bestDistance = distance;
      }
    }
    return best;
  }
}
