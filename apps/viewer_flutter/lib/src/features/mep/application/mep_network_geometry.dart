import 'dart:math' as math;

import '../../../core/application/render_scene/render_scene_models.dart';

/// Describes a 3D move + connected-network stretch plan for an MEP curve
/// (`Pipe`, `Duct`, `CableTray`, `Conduit`, `FlexPipe`, `FlexDuct`).
final class MepMovePlan {
  const MepMovePlan({
    required this.targetId,
    required this.delta,
    required this.curveEndpoints,
    required this.translatedFittingIds,
  });

  final int targetId;
  final RenderScenePoint delta;

  /// Updated 3D centerline endpoints (`start`, `end`) keyed by `elementId`.
  /// Includes the dragged curve itself and any connected neighbor curves that
  /// stretch or shrink to stay joined.
  final Map<int, ({RenderScenePoint start, RenderScenePoint end})>
      curveEndpoints;

  /// Attached fittings/accessories (`pipefitting`, `ductfitting`, etc.) that
  /// translate rigidly with the moved curve.
  final Set<int> translatedFittingIds;

  int get stretchedNeighborCount =>
      curveEndpoints.keys.where((id) => id != targetId).length;
}

/// 3D MEP connectivity, centerline extraction, and rubber-band stretch solver.
///
/// Works with both explicit Revit-exported `axis_start_*` / `mep_connected_ids`
/// metadata and legacy `.tbe.bin` meshes via PCA centerline extraction and
/// 3D spatial proximity matching.
abstract final class MepNetworkGeometry {
  static const Set<String> _curveKinds = <String>{
    'pipe',
    'pipecurve',
    'flexpipe',
    'duct',
    'ductcurve',
    'flexduct',
    'cabletray',
    'conduit',
  };

  static const Set<String> _fittingKinds = <String>{
    'pipefitting',
    'ductfitting',
    'cabletrayfitting',
    'conduitfitting',
    'pipeaccessory',
    'ductaccessory',
    'valve',
    'damper',
  };

  static bool isMepCurve(RenderSceneObject object) {
    if (isMepFitting(object)) return false;
    final rawKind = object.kind.trim().toLowerCase().replaceAll(' ', '');
    if (_curveKinds.contains(rawKind)) return true;
    final cat = _revitCategoryLower(object);
    if (cat.contains('pipe curves') ||
        cat.contains('duct curves') ||
        cat.contains('flex pipe') ||
        cat.contains('flex duct') ||
        cat == 'pipes' ||
        cat == 'ducts' ||
        cat == 'cable trays' ||
        cat == 'conduits') {
      return true;
    }
    final kind = object.kindKey;
    return kind == 'pipe' || kind == 'duct';
  }

  static bool isMepFitting(RenderSceneObject object) {
    final rawKind = object.kind.trim().toLowerCase().replaceAll(' ', '');
    if (_fittingKinds.contains(rawKind) ||
        rawKind.contains('fitting') ||
        rawKind.contains('accessory') ||
        rawKind.contains('terminal') ||
        rawKind.contains('sprinkler')) {
      return true;
    }
    final cat = _revitCategoryLower(object);
    return cat.contains('fitting') ||
        cat.contains('accessor') ||
        cat.contains('terminal') ||
        cat.contains('sprinkler');
  }

  static bool isContextReadOnly(RenderSceneObject object) {
    return object.metadata['is_context_underlay']
                ?.toString()
                .toLowerCase() ==
            'true' ||
        object.metadata['read_only']?.toString().toLowerCase() == 'true';
  }

  static String _revitCategoryLower(RenderSceneObject object) {
    final raw = object.metadata['revit_category'] ??
        object.metadata['Category'] ??
        object.metadata['category'] ??
        '';
    return raw.toString().trim().toLowerCase();
  }

  /// Extracts the 3D centerline (`start`, `end`) of an MEP curve.
  ///
  /// Uses `axis_start_x/y/z` & `axis_end_x/y/z` when exported by the Revit
  /// plugin, falling back to dominant-axis PCA over `mesh.positions` (or
  /// bounding box principal axis) for existing `.tbe.bin` scenes.
  static ({RenderScenePoint start, RenderScenePoint end})? curveEndpoints(
    RenderSceneObject object,
  ) {
    final sx = _metaDouble(object.metadata, 'axis_start_x');
    final sy = _metaDouble(object.metadata, 'axis_start_y');
    final sz = _metaDouble(object.metadata, 'axis_start_z');
    final ex = _metaDouble(object.metadata, 'axis_end_x');
    final ey = _metaDouble(object.metadata, 'axis_end_y');
    final ez = _metaDouble(object.metadata, 'axis_end_z');
    if (sx != null &&
        sy != null &&
        sz != null &&
        ex != null &&
        ey != null &&
        ez != null) {
      return (
        start: RenderScenePoint(x: sx, y: sy, z: sz),
        end: RenderScenePoint(x: ex, y: ey, z: ez),
      );
    }

    final pts = object.mesh.positions;
    if (pts.length >= 2) {
      var mx = 0.0, my = 0.0, mz = 0.0;
      for (final p in pts) {
        mx += p.x;
        my += p.y;
        mz += p.z;
      }
      final invN = 1.0 / pts.length;
      mx *= invN;
      my *= invN;
      mz *= invN;

      // 3x3 covariance matrix for principal direction via power iteration.
      var cxx = 0.0, cxy = 0.0, cxz = 0.0;
      var cyy = 0.0, cyz = 0.0, czz = 0.0;
      for (final p in pts) {
        final dx = p.x - mx;
        final dy = p.y - my;
        final dz = p.z - mz;
        cxx += dx * dx;
        cxy += dx * dy;
        cxz += dx * dz;
        cyy += dy * dy;
        cyz += dy * dz;
        czz += dz * dz;
      }

      var vx = object.bounds.width >= object.bounds.depth &&
              object.bounds.width >= object.bounds.height
          ? 1.0
          : 0.25;
      var vy = object.bounds.depth >= object.bounds.width &&
              object.bounds.depth >= object.bounds.height
          ? 1.0
          : 0.25;
      var vz = object.bounds.height >= object.bounds.width &&
              object.bounds.height >= object.bounds.depth
          ? 1.0
          : 0.25;
      for (var iter = 0; iter < 10; iter++) {
        final nx = cxx * vx + cxy * vy + cxz * vz;
        final ny = cxy * vx + cyy * vy + cyz * vz;
        final nz = cxz * vx + cyz * vy + czz * vz;
        final nLen = math.sqrt(nx * nx + ny * ny + nz * nz);
        if (nLen <= 1e-12) break;
        vx = nx / nLen;
        vy = ny / nLen;
        vz = nz / nLen;
      }

      var minProj = double.infinity;
      var maxProj = -double.infinity;
      for (final p in pts) {
        final proj = (p.x - mx) * vx + (p.y - my) * vy + (p.z - mz) * vz;
        if (proj < minProj) minProj = proj;
        if (proj > maxProj) maxProj = proj;
      }
      if (minProj.isFinite && maxProj.isFinite && (maxProj - minProj) > 1e-4) {
        return (
          start: RenderScenePoint(
            x: mx + vx * minProj,
            y: my + vy * minProj,
            z: mz + vz * minProj,
          ),
          end: RenderScenePoint(
            x: mx + vx * maxProj,
            y: my + vy * maxProj,
            z: mz + vz * maxProj,
          ),
        );
      }
    }

    if (!object.bounds.isFinite) return null;
    final b = object.bounds;
    final c = b.center;
    if (b.width >= b.depth && b.width >= b.height) {
      return (
        start: RenderScenePoint(x: b.min.x, y: c.y, z: c.z),
        end: RenderScenePoint(x: b.max.x, y: c.y, z: c.z),
      );
    }
    if (b.depth >= b.width && b.depth >= b.height) {
      return (
        start: RenderScenePoint(x: c.x, y: b.min.y, z: c.z),
        end: RenderScenePoint(x: c.x, y: b.max.y, z: c.z),
      );
    }
    return (
      start: RenderScenePoint(x: c.x, y: c.y, z: b.min.z),
      end: RenderScenePoint(x: c.x, y: c.y, z: b.max.z),
    );
  }

  static Set<int> _connectedMetadataIds(RenderSceneObject object) {
    final raw = object.metadata['mep_connected_ids']?.toString();
    if (raw == null || raw.isEmpty) return const <int>{};
    final out = <int>{};
    for (final part in raw.split(',')) {
      final parsed = int.tryParse(part.trim());
      if (parsed != null) out.add(parsed);
    }
    return out;
  }

  static double _boundsDiagonal(RenderSceneBounds b) {
    final dx = b.max.x - b.min.x;
    final dy = b.max.y - b.min.y;
    final dz = b.max.z - b.min.z;
    return math.sqrt(dx * dx + dy * dy + dz * dz);
  }

  static bool _pointNearBounds(
    RenderScenePoint p,
    RenderSceneBounds b,
    double tol,
  ) {
    return p.x >= b.min.x - tol &&
        p.x <= b.max.x + tol &&
        p.y >= b.min.y - tol &&
        p.y <= b.max.y + tol &&
        p.z >= b.min.z - tol &&
        p.z <= b.max.z + tol;
  }

  /// Computes which attached fittings move with [target] and which connected
  /// neighbor pipes/ducts stretch or shrink in 3D when [target] is translated
  /// by [delta].
  static MepMovePlan computeMepMovePlan({
    required RenderScene scene,
    required RenderSceneObject target,
    required RenderScenePoint delta,
    double toleranceMeters = 0.25,
  }) {
    final targetId = target.elementId;
    final orig = curveEndpoints(target);
    if (targetId == null || orig == null) {
      return MepMovePlan(
        targetId: targetId ?? -1,
        delta: delta,
        curveEndpoints: const <int,
            ({RenderScenePoint start, RenderScenePoint end})>{},
        translatedFittingIds: const <int>{},
      );
    }

    final movedStart = orig.start + delta;
    final movedEnd = orig.end + delta;
    final updatedCurves = <int, ({RenderScenePoint start, RenderScenePoint end})>{
      targetId: (start: movedStart, end: movedEnd),
    };
    final movedFittings = <int>{};
    final targetConnIds = _connectedMetadataIds(target);

    // 1. Find fittings/accessories attached to `target`'s start or end.
    final startFittings = <RenderSceneObject>[];
    final endFittings = <RenderSceneObject>[];
    for (final obj in scene.objects) {
      final id = obj.elementId;
      if (id == null || id == targetId || isContextReadOnly(obj)) continue;
      if (!isMepFitting(obj)) continue;
      final fitBounds = obj.bounds;
      final fitTol = math.max(
        toleranceMeters,
        math.min(0.45, _boundsDiagonal(fitBounds) * 0.35),
      );
      final byMeta = targetConnIds.contains(id) ||
          _connectedMetadataIds(obj).contains(targetId);
      final nearStart = _pointNearBounds(orig.start, fitBounds, fitTol);
      final nearEnd = _pointNearBounds(orig.end, fitBounds, fitTol);
      if (nearStart && (!nearEnd || orig.start.distanceTo(fitBounds.center) <= orig.end.distanceTo(fitBounds.center))) {
        movedFittings.add(id);
        startFittings.add(obj);
      } else if (nearEnd) {
        movedFittings.add(id);
        endFittings.add(obj);
      } else if (byMeta) {
        movedFittings.add(id);
        if (orig.start.distanceTo(fitBounds.center) <=
            orig.end.distanceTo(fitBounds.center)) {
          startFittings.add(obj);
        } else {
          endFittings.add(obj);
        }
      }
    }

    final fittingConnIds = <int>{};
    for (final f in startFittings) {
      fittingConnIds.addAll(_connectedMetadataIds(f));
    }
    for (final f in endFittings) {
      fittingConnIds.addAll(_connectedMetadataIds(f));
    }

    // 2. Find connected neighbor MEP curves (either via an attached fitting or
    //    directly touching `target`'s endpoints) and stretch/shrink their
    //    connected endpoint by `delta`.
    for (final obj in scene.objects) {
      final id = obj.elementId;
      if (id == null || id == targetId || isContextReadOnly(obj)) continue;
      if (!isMepCurve(obj)) continue;
      final other = curveEndpoints(obj);
      if (other == null) continue;

      final otherConnIds = _connectedMetadataIds(obj);
      final linkedViaMeta = targetConnIds.contains(id) ||
          otherConnIds.contains(targetId) ||
          fittingConnIds.contains(id) ||
          otherConnIds.any(movedFittings.contains);

      bool touchesStartJunction(RenderScenePoint pt) {
        if (pt.distanceTo(orig.start) <= toleranceMeters) return true;
        for (final f in startFittings) {
          final fitTol = math.max(
            toleranceMeters,
            math.min(0.45, _boundsDiagonal(f.bounds) * 0.35),
          );
          if (_pointNearBounds(pt, f.bounds, fitTol)) return true;
        }
        return false;
      }

      bool touchesEndJunction(RenderScenePoint pt) {
        if (pt.distanceTo(orig.end) <= toleranceMeters) return true;
        for (final f in endFittings) {
          final fitTol = math.max(
            toleranceMeters,
            math.min(0.45, _boundsDiagonal(f.bounds) * 0.35),
          );
          if (_pointNearBounds(pt, f.bounds, fitTol)) return true;
        }
        return false;
      }

      var sConnected = touchesStartJunction(other.start) ||
          touchesEndJunction(other.start);
      var eConnected =
          touchesStartJunction(other.end) || touchesEndJunction(other.end);

      if (!sConnected && !eConnected && linkedViaMeta) {
        final dS = math.min(
          other.start.distanceTo(orig.start),
          other.start.distanceTo(orig.end),
        );
        final dE = math.min(
          other.end.distanceTo(orig.start),
          other.end.distanceTo(orig.end),
        );
        if (dS <= dE) {
          sConnected = true;
        } else {
          eConnected = true;
        }
      }

      if (!sConnected && !eConnected) continue;

      // If both endpoints are somehow near a huge fitting, pick the closer one.
      if (sConnected && eConnected) {
        final dS = math.min(
          other.start.distanceTo(orig.start),
          other.start.distanceTo(orig.end),
        );
        final dE = math.min(
          other.end.distanceTo(orig.start),
          other.end.distanceTo(orig.end),
        );
        if (dS <= dE) {
          eConnected = false;
        } else {
          sConnected = false;
        }
      }

      final nextStart = sConnected ? (other.start + delta) : other.start;
      final nextEnd = eConnected ? (other.end + delta) : other.end;
      if (nextStart.distanceTo(nextEnd) < 0.08) continue;

      updatedCurves[id] = (start: nextStart, end: nextEnd);
    }

    return MepMovePlan(
      targetId: targetId,
      delta: delta,
      curveEndpoints: updatedCurves,
      translatedFittingIds: movedFittings,
    );
  }

  /// Applies a 3D MEP move + connected stretch to [scene], updating meshes,
  /// bounds, feature edges, and axis metadata on all affected objects.
  static ({RenderScene scene, MepMovePlan plan}) applyMepMove({
    required RenderScene scene,
    required RenderSceneObject target,
    required RenderScenePoint delta,
    double toleranceMeters = 0.25,
  }) {
    final plan = computeMepMovePlan(
      scene: scene,
      target: target,
      delta: delta,
      toleranceMeters: toleranceMeters,
    );
    if (plan.curveEndpoints.isEmpty && plan.translatedFittingIds.isEmpty) {
      return (scene: scene, plan: plan);
    }

    final updatedObjects = <RenderSceneObject>[];
    for (final obj in scene.objects) {
      final id = obj.elementId;
      if (id == null) {
        updatedObjects.add(obj);
        continue;
      }
      if (id == plan.targetId || plan.translatedFittingIds.contains(id)) {
        updatedObjects.add(_translateObject(obj, delta));
        continue;
      }
      final nextAxis = plan.curveEndpoints[id];
      if (nextAxis != null) {
        final oldAxis = curveEndpoints(obj);
        if (oldAxis != null) {
          updatedObjects.add(
            _stretchCurveObject(
              obj,
              oldStart: oldAxis.start,
              oldEnd: oldAxis.end,
              newStart: nextAxis.start,
              newEnd: nextAxis.end,
            ),
          );
          continue;
        }
      }
      updatedObjects.add(obj);
    }

    final nextBounds = _computeSceneBounds(updatedObjects, fallback: scene.bounds);
    return (
      scene: scene.copyWith(objects: updatedObjects, bounds: nextBounds),
      plan: plan,
    );
  }

  static RenderSceneObject _translateObject(
    RenderSceneObject obj,
    RenderScenePoint delta,
  ) {
    final nextPositions = <RenderScenePoint>[
      for (final p in obj.mesh.positions) p + delta,
    ];
    final nextEdges = <RenderSceneFeatureEdge>[
      for (final e in obj.featureEdges)
        RenderSceneFeatureEdge(
          start: e.start + delta,
          end: e.end + delta,
          role: e.role,
        ),
    ];
    final nextBounds = obj.bounds.isFinite
        ? RenderSceneBounds(
            min: obj.bounds.min + delta,
            max: obj.bounds.max + delta,
          )
        : _boundsFromPositions(nextPositions);
    final nextMeta = Map<String, Object?>.from(obj.metadata);
    final oldAxis = curveEndpoints(obj);
    if (oldAxis != null &&
        nextMeta.containsKey('axis_start_x') &&
        nextMeta.containsKey('axis_end_x')) {
      _writeAxisMetadata(
        nextMeta,
        oldAxis.start + delta,
        oldAxis.end + delta,
      );
    }
    return obj.copyWith(
      revision: obj.revision + 1,
      bounds: nextBounds,
      mesh: RenderSceneMesh(
        positions: nextPositions,
        indices: obj.mesh.indices,
        normals: obj.mesh.normals,
        triangleMaterialIds: obj.mesh.triangleMaterialIds,
        invalidIndexCount: obj.mesh.invalidIndexCount,
      ),
      featureEdges: nextEdges,
      metadata: nextMeta,
    );
  }

  static RenderSceneObject _stretchCurveObject(
    RenderSceneObject obj, {
    required RenderScenePoint oldStart,
    required RenderScenePoint oldEnd,
    required RenderScenePoint newStart,
    required RenderScenePoint newEnd,
  }) {
    final oldVec = oldEnd - oldStart;
    final oldLen = math.sqrt(
      oldVec.x * oldVec.x + oldVec.y * oldVec.y + oldVec.z * oldVec.z,
    );
    final newVec = newEnd - newStart;
    final newLen = math.sqrt(
      newVec.x * newVec.x + newVec.y * newVec.y + newVec.z * newVec.z,
    );
    if (oldLen <= 1e-6 || newLen <= 1e-6) {
      return obj;
    }

    final uOld = RenderScenePoint(
      x: oldVec.x / oldLen,
      y: oldVec.y / oldLen,
      z: oldVec.z / oldLen,
    );
    final uNew = RenderScenePoint(
      x: newVec.x / newLen,
      y: newVec.y / newLen,
      z: newVec.z / newLen,
    );

    RenderScenePoint remapPoint(RenderScenePoint p) {
      final rel = p - oldStart;
      final axialDist = rel.x * uOld.x + rel.y * uOld.y + rel.z * uOld.z;
      final t = (axialDist / oldLen).clamp(-0.05, 1.05);
      final radial = RenderScenePoint(
        x: rel.x - uOld.x * axialDist,
        y: rel.y - uOld.y * axialDist,
        z: rel.z - uOld.z * axialDist,
      );
      final rotatedRadial = _rotateVectorBetween(radial, uOld, uNew);
      return RenderScenePoint(
        x: newStart.x + newVec.x * t + rotatedRadial.x,
        y: newStart.y + newVec.y * t + rotatedRadial.y,
        z: newStart.z + newVec.z * t + rotatedRadial.z,
      );
    }

    final nextPositions = <RenderScenePoint>[
      for (final p in obj.mesh.positions) remapPoint(p),
    ];
    final nextEdges = <RenderSceneFeatureEdge>[
      for (final e in obj.featureEdges)
        RenderSceneFeatureEdge(
          start: remapPoint(e.start),
          end: remapPoint(e.end),
          role: e.role,
        ),
    ];
    final nextBounds = _boundsFromPositions(nextPositions);
    final nextMeta = Map<String, Object?>.from(obj.metadata);
    _writeAxisMetadata(nextMeta, newStart, newEnd);
    nextMeta['Length'] = '${newLen.toStringAsFixed(3)} m';

    return obj.copyWith(
      revision: obj.revision + 1,
      bounds: nextBounds.isFinite ? nextBounds : obj.bounds,
      mesh: RenderSceneMesh(
        positions: nextPositions,
        indices: obj.mesh.indices,
        normals: obj.mesh.normals,
        triangleMaterialIds: obj.mesh.triangleMaterialIds,
        invalidIndexCount: obj.mesh.invalidIndexCount,
      ),
      featureEdges: nextEdges,
      metadata: nextMeta,
    );
  }

  /// Rotates [v] by the minimal rotation aligning unit vector [from] to [to].
  static RenderScenePoint _rotateVectorBetween(
    RenderScenePoint v,
    RenderScenePoint from,
    RenderScenePoint to,
  ) {
    final dot = (from.x * to.x + from.y * to.y + from.z * to.z).clamp(-1.0, 1.0);
    if (dot > 0.99999) return v;
    // Cross product k = from x to
    final kx = from.y * to.z - from.z * to.y;
    final ky = from.z * to.x - from.x * to.z;
    final kz = from.x * to.y - from.y * to.x;
    final kLen = math.sqrt(kx * kx + ky * ky + kz * kz);
    if (kLen <= 1e-6) return v;
    final ax = kx / kLen;
    final ay = ky / kLen;
    final az = kz / kLen;
    final cosA = dot;
    final sinA = kLen;
    // Rodrigues' rotation formula: v*cosA + (a x v)*sinA + a*(a.v)*(1 - cosA)
    final aDotV = ax * v.x + ay * v.y + az * v.z;
    final cx = ay * v.z - az * v.y;
    final cy = az * v.x - ax * v.z;
    final cz = ax * v.y - ay * v.x;
    return RenderScenePoint(
      x: v.x * cosA + cx * sinA + ax * aDotV * (1.0 - cosA),
      y: v.y * cosA + cy * sinA + ay * aDotV * (1.0 - cosA),
      z: v.z * cosA + cz * sinA + az * aDotV * (1.0 - cosA),
    );
  }

  static void _writeAxisMetadata(
    Map<String, Object?> meta,
    RenderScenePoint start,
    RenderScenePoint end,
  ) {
    meta['axis_start_x'] = start.x.toStringAsFixed(4);
    meta['axis_start_y'] = start.y.toStringAsFixed(4);
    meta['axis_start_z'] = start.z.toStringAsFixed(4);
    meta['axis_end_x'] = end.x.toStringAsFixed(4);
    meta['axis_end_y'] = end.y.toStringAsFixed(4);
    meta['axis_end_z'] = end.z.toStringAsFixed(4);
  }

  static double? _metaDouble(Map<String, Object?> meta, String key) {
    final raw = meta[key];
    if (raw is num) return raw.toDouble();
    if (raw is String) return double.tryParse(raw.trim());
    return null;
  }

  static RenderSceneBounds _boundsFromPositions(List<RenderScenePoint> pts) {
    if (pts.isEmpty) return RenderSceneBounds.zero();
    var minX = double.infinity, minY = double.infinity, minZ = double.infinity;
    var maxX = -double.infinity,
        maxY = -double.infinity,
        maxZ = -double.infinity;
    for (final p in pts) {
      if (p.x < minX) minX = p.x;
      if (p.y < minY) minY = p.y;
      if (p.z < minZ) minZ = p.z;
      if (p.x > maxX) maxX = p.x;
      if (p.y > maxY) maxY = p.y;
      if (p.z > maxZ) maxZ = p.z;
    }
    return RenderSceneBounds(
      min: RenderScenePoint(x: minX, y: minY, z: minZ),
      max: RenderScenePoint(x: maxX, y: maxY, z: maxZ),
    );
  }

  static RenderSceneBounds _computeSceneBounds(
    List<RenderSceneObject> objects, {
    required RenderSceneBounds fallback,
  }) {
    var minX = double.infinity, minY = double.infinity, minZ = double.infinity;
    var maxX = -double.infinity,
        maxY = -double.infinity,
        maxZ = -double.infinity;
    var any = false;
    for (final o in objects) {
      if (!o.bounds.isFinite) continue;
      any = true;
      if (o.bounds.min.x < minX) minX = o.bounds.min.x;
      if (o.bounds.min.y < minY) minY = o.bounds.min.y;
      if (o.bounds.min.z < minZ) minZ = o.bounds.min.z;
      if (o.bounds.max.x > maxX) maxX = o.bounds.max.x;
      if (o.bounds.max.y > maxY) maxY = o.bounds.max.y;
      if (o.bounds.max.z > maxZ) maxZ = o.bounds.max.z;
    }
    if (!any) return fallback;
    return RenderSceneBounds(
      min: RenderScenePoint(x: minX, y: minY, z: minZ),
      max: RenderScenePoint(x: maxX, y: maxY, z: maxZ),
    );
  }
}
