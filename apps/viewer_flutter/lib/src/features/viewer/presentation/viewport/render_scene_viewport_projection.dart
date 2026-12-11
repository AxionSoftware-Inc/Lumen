import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../core/application/render_scene/render_scene_models.dart';
import 'render_scene_spatial_index_2d.dart';
import 'render_scene_viewport_planar.dart';
import 'render_scene_viewport_types.dart';

@immutable
class RenderSceneProjectedPoint {
  const RenderSceneProjectedPoint({
    required this.screen,
    required this.depth,
  });

  final Offset screen;
  final double depth;
}

@immutable
class RenderSceneCameraBasis {
  const RenderSceneCameraBasis({
    required this.eye,
    required this.forward,
    required this.right,
    required this.up,
  });

  final RenderScenePoint eye;
  final RenderScenePoint forward;
  final RenderScenePoint right;
  final RenderScenePoint up;
}

class RenderSceneProjection {
  RenderSceneProjection({
    required this.sceneBounds,
    required this.canvasSize,
    required this.projectionMode,
    required this.orbitProjectionStyle,
    required this.planCamera,
    required this.camera,
    required this.padding,
  }) {
    if (!projectionMode.is3D) {
      projectedBounds = Rect.fromLTWH(
        padding,
        padding,
        math.max(canvasSize.width - padding * 2, 1),
        math.max(canvasSize.height - padding * 2, 1),
      );
      screenScale = 1.0;
      screenOffset = Offset.zero;
      return;
    }

    projectedBounds = Rect.fromLTWH(0, 0, canvasSize.width, canvasSize.height);
    screenScale = math.max(canvasSize.height, 1.0);
    screenOffset = viewportCenter;
  }

  final RenderSceneBounds sceneBounds;
  final Size canvasSize;
  final RenderSceneProjectionMode projectionMode;
  final RenderSceneOrbitProjectionStyle orbitProjectionStyle;
  final RenderScenePlanCameraState planCamera;
  final RenderSceneCameraState camera;
  final double padding;

  late final Rect projectedBounds;
  late final double screenScale;
  late final Offset screenOffset;
  late final RenderSceneCameraBasis _cameraBasis = buildCameraBasis(
    center: camera.center,
    yawRadians: camera.yawRadians,
    pitchRadians: camera.pitchRadians,
    distance: camera.distance,
  );

  RenderSceneCameraBasis get cameraBasis => _cameraBasis;

  Offset get viewportCenter =>
      Offset(canvasSize.width * 0.5, canvasSize.height * 0.5);

  RenderSceneProjectedPoint project(RenderScenePoint point) {
    final raw = _projectRawPoint(point);
    return RenderSceneProjectedPoint(
      screen: projectionMode.isPlanar
          ? raw.screen
          : Offset(
              screenOffset.dx + raw.screen.dx * screenScale,
              screenOffset.dy + raw.screen.dy * screenScale,
            ),
      depth: raw.depth,
    );
  }

  /// Projects a triangle into screen coordinates, clipping against the near
  /// plane in 3D perspective mode so triangles straddling the near plane do
  /// not vanish or invert during orbit navigation.
  List<(RenderSceneProjectedPoint, RenderSceneProjectedPoint, RenderSceneProjectedPoint)>
      projectTriangle(List<RenderScenePoint> triangle) {
    if (triangle.length < 3) return const [];
    final p0 = triangle[0];
    final p1 = triangle[1];
    final p2 = triangle[2];

    if (!projectionMode.is3D ||
        orbitProjectionStyle == RenderSceneOrbitProjectionStyle.orthographic) {
      return [
        (project(p0), project(p1), project(p2)),
      ];
    }

    final basis = _cameraBasis;
    final d0 = dotPoint(subtractPoint(p0, basis.eye), basis.forward);
    final d1 = dotPoint(subtractPoint(p1, basis.eye), basis.forward);
    final d2 = dotPoint(subtractPoint(p2, basis.eye), basis.forward);

    final near = 0.15;
    final in0 = d0 >= near;
    final in1 = d1 >= near;
    final in2 = d2 >= near;
    final inCount = (in0 ? 1 : 0) + (in1 ? 1 : 0) + (in2 ? 1 : 0);

    if (inCount == 3) {
      return [
        (project(p0), project(p1), project(p2)),
      ];
    }

    if (inCount == 0) {
      return const [];
    }

    RenderScenePoint interpolate(
      RenderScenePoint a,
      RenderScenePoint b,
      double da,
      double db,
    ) {
      final span = db - da;
      final t = span.abs() > 1e-9 ? ((near - da) / span).clamp(0.0, 1.0) : 0.0;
      return addPoint(a, scalePoint(subtractPoint(b, a), t));
    }

    if (inCount == 1) {
      final RenderScenePoint vi;
      final double di;
      final RenderScenePoint vo1, vo2;
      final double do1, do2;
      if (in0) {
        vi = p0; di = d0; vo1 = p1; do1 = d1; vo2 = p2; do2 = d2;
      } else if (in1) {
        vi = p1; di = d1; vo1 = p0; do1 = d0; vo2 = p2; do2 = d2;
      } else {
        vi = p2; di = d2; vo1 = p0; do1 = d0; vo2 = p1; do2 = d1;
      }
      final i1 = interpolate(vi, vo1, di, do1);
      final i2 = interpolate(vi, vo2, di, do2);
      return [
        (project(vi), project(i1), project(i2)),
      ];
    }

    // inCount == 2
    final RenderScenePoint vi1, vi2;
    final double di1, di2;
    final RenderScenePoint vo;
    final double dOut;
    if (!in0) {
      vo = p0; dOut = d0; vi1 = p1; di1 = d1; vi2 = p2; di2 = d2;
    } else if (!in1) {
      vo = p1; dOut = d1; vi1 = p0; di1 = d0; vi2 = p2; di2 = d2;
    } else {
      vo = p2; dOut = d2; vi1 = p0; di1 = d0; vi2 = p1; di2 = d1;
    }
    final i1 = interpolate(vi1, vo, di1, dOut);
    final i2 = interpolate(vi2, vo, di2, dOut);
    return [
      (project(vi1), project(vi2), project(i2)),
      (project(vi1), project(i2), project(i1)),
    ];
  }

  RenderScenePoint? unprojectPlan(Offset localPosition) {
    final descriptor = projectionMode.planarDescriptor;
    if (descriptor == null) {
      return null;
    }
    return descriptor.screenToModel(
      localPosition: localPosition,
      viewportCenter: viewportCenter,
      cameraState: planCamera,
    );
  }

  RenderSceneProjectedPoint _projectRawPoint(RenderScenePoint point) {
    final descriptor = projectionMode.planarDescriptor;
    if (descriptor != null) {
      return RenderSceneProjectedPoint(
        screen: descriptor.modelToScreen(
          point: point,
          viewportCenter: viewportCenter,
          cameraState: planCamera,
        ),
        depth: descriptor.projectDepth(point),
      );
    }

    switch (projectionMode) {
      case RenderSceneProjectionMode.isometric:
        final basis = _cameraBasis;

        final relative = subtractPoint(point, basis.eye);
        final x = dotPoint(relative, basis.right);
        final y = dotPoint(relative, basis.up);
        final forwardDistance = dotPoint(relative, basis.forward);
        final depth = forwardDistance;

        // Architectural FOV matching settings and camera state
        final fovDegrees = camera.fovDegrees.clamp(20.0, 120.0);
        final halfFovRad = (fovDegrees / 2.0) * math.pi / 180.0;
        final fovFactor = 1.0 / (2.0 * math.tan(halfFovRad));
        final focalDistance = math.max(camera.distance, 1.0);

        if (orbitProjectionStyle ==
            RenderSceneOrbitProjectionStyle.orthographic) {
          final orthoScale = (camera.zoomScale * fovFactor) / focalDistance;
          return RenderSceneProjectedPoint(
            screen: Offset(x * orthoScale, -y * orthoScale),
            depth: depth,
          );
        }

        final near = 0.15;
        final safeDepth = math.max(near, depth);
        final perspectiveScale = (camera.zoomScale * fovFactor) / safeDepth;
        return RenderSceneProjectedPoint(
          screen: Offset(x * perspectiveScale, -y * perspectiveScale),
          depth: depth,
        );
      case RenderSceneProjectionMode.topDown:
      case RenderSceneProjectionMode.northElevation:
      case RenderSceneProjectionMode.southElevation:
      case RenderSceneProjectionMode.eastElevation:
      case RenderSceneProjectionMode.westElevation:
        throw StateError(
            'Planar projection modes must resolve via descriptor.');
    }
  }
}

RenderSceneObject? pickObjectAt({
  required RenderScene scene,
  required Size size,
  required Offset localPosition,
  required RenderSceneProjectionMode projectionMode,
  required RenderSceneOrbitProjectionStyle orbitProjectionStyle,
  required RenderScenePlanCameraState planCamera,
  required RenderSceneCameraState camera,
  required Set<String> visibleKinds,
  required double padding,
  Set<String> allowedKinds = const <String>{},
  double additionalHitSlop = 0.0,
}) {
  final Iterable<RenderSceneObject> objects;
  if (projectionMode == RenderSceneProjectionMode.topDown &&
      scene.objects.length > 16) {
    final vpCenter = Offset(size.width * 0.5, size.height * 0.5);
    final modelPoint = const RenderScenePlanarDescriptor(
      horizontalAxis: RenderSceneAxis.x,
      verticalAxis: RenderSceneAxis.y,
      depthAxis: RenderSceneAxis.z,
    ).screenToModel(
      localPosition: localPosition,
      viewportCenter: vpCenter,
      cameraState: planCamera,
    );
    final hitRadius =
        (32.0 + additionalHitSlop) / math.max(planCamera.zoom, 0.001);
    final spatialIndex = BimSpatialIndex2D.forScene(scene);
    final queried = spatialIndex.queryPoint(
      x: modelPoint.x,
      y: modelPoint.y,
      radius: hitRadius,
      visibleKinds: visibleKinds,
    );
    objects = allowedKinds.isEmpty
        ? queried
        : queried.where((o) => allowedKinds.contains(o.kindKey));
  } else {
    objects = scene.objectsForKinds(visibleKinds).where((object) =>
        allowedKinds.isEmpty || allowedKinds.contains(object.kindKey));
  }
  if (objects.isEmpty) {
    return null;
  }

  final projection = RenderSceneProjection(
    sceneBounds: scene.bounds,
    canvasSize: size,
    projectionMode: projectionMode,
    orbitProjectionStyle: orbitProjectionStyle,
    planCamera: planCamera,
    camera: camera,
    padding: padding,
  );

  RenderSceneObject? bestObject;
  var bestScore = double.infinity;
  var bestDepth = -double.infinity;
  var bestPriority = 1 << 30;

  for (final object in objects) {
    if (object.metadata['is_context_underlay'] == 'true' ||
        object.metadata['read_only'] == 'true') {
      continue;
    }
    final hit = _pickScoreForObject(
      object: object,
      localPosition: localPosition,
      projection: projection,
      additionalHitSlop: additionalHitSlop,
    );
    if (hit == null) {
      continue;
    }

    final centerDistance = hit;
    final objectDepth = projectObjectDepth(object.bounds, projection);
    final score = centerDistance - objectDepth * 0.0001;
    final priority = _selectionPriorityForObject(object);

    // In plan views, elements with higher architectural priority (openings = 0,
    // families/fixtures = 1, walls = 2) always take precedence over ambient
    // room/floor/ceiling/roof plates (3, 4, 5).
    final hasHigherPriorityTier = priority < bestPriority;
    final scoresAreEquivalent = (score - bestScore).abs() <= 12.0;

    if (hasHigherPriorityTier ||
        (priority == bestPriority && score < bestScore - 4.0) ||
        (scoresAreEquivalent &&
            priority == bestPriority &&
            objectDepth > bestDepth)) {
      bestPriority = priority;
      bestScore = score;
      bestDepth = objectDepth;
      bestObject = object;
    }
  }

  return bestObject;
}

double? _pickScoreForObject({
  required RenderSceneObject object,
  required Offset localPosition,
  required RenderSceneProjection projection,
  double additionalHitSlop = 0.0,
}) {
  // Broad-phase AABB rejection first: avoid projecting every triangle of an
  // object's mesh when the tap is outside its inflated projected bounding box.
  final pickInflation = switch (object.kindKey) {
        'door' || 'window' => 16.0,
        'stair' || 'column' || 'beam' => 14.0,
        'floor' || 'ceiling' || 'roof' || 'slab' => 12.0,
        _ => 10.0,
      } +
      additionalHitSlop;
  final rect =
      projectBoundsRect(object.bounds, projection).inflate(pickInflation);
  if (!rect.contains(localPosition)) {
    return null;
  }

  final isFamily = object.kindKey == 'proxy' ||
      object.kindKey == 'column' ||
      object.kindKey == 'furniture' ||
      object.kindKey == 'fixture' ||
      object.kindKey == 'equipment' ||
      object.kindKey == 'casework' ||
      object.materialCategory.toLowerCase() == 'furniture' ||
      object.metadata.containsKey('family_asset_id') ||
      object.metadata.containsKey('property.family_asset_id');
  if (isFamily) {
    if (rect.contains(localPosition)) {
      final centerDist = (rect.center - localPosition).distance;
      final sizeFactor = (rect.width * rect.height).clamp(100.0, 100000.0) / 100000.0;
      return centerDist * 0.5 + sizeFactor * 2.0;
    }
    return null;
  }

  final mesh = object.mesh;
  double? bestTriangleDistance;
  if (mesh.hasGeometry) {
    for (var i = 0; i + 2 < mesh.indices.length; i += 3) {
      final a = safeMeshPoint(mesh.positions, mesh.indices[i]);
      final b = safeMeshPoint(mesh.positions, mesh.indices[i + 1]);
      final c = safeMeshPoint(mesh.positions, mesh.indices[i + 2]);
      if (a == null || b == null || c == null) {
        continue;
      }
      final pa = projection.project(a).screen;
      final pb = projection.project(b).screen;
      final pc = projection.project(c).screen;
      final triangleBounds =
          Rect.fromPoints(pa, pb).expandToInclude(Rect.fromPoints(pa, pc));
      if (!triangleBounds
          .inflate(6 + additionalHitSlop)
          .contains(localPosition)) {
        continue;
      }
      if (_pointInTriangle(localPosition, pa, pb, pc)) {
        final centroid = Offset(
          (pa.dx + pb.dx + pc.dx) / 3.0,
          (pa.dy + pb.dy + pc.dy) / 3.0,
        );
        final distance = (centroid - localPosition).distance;
        if (bestTriangleDistance == null || distance < bestTriangleDistance) {
          bestTriangleDistance = distance;
        }
      }
    }
  }
  final envelopeDistance = (rect.center - localPosition).distance;
  if (bestTriangleDistance == null) {
    return envelopeDistance;
  }
  return math.min(bestTriangleDistance, envelopeDistance);
}

int _selectionPriorityForObject(RenderSceneObject object) {
  if (object.kindKey == 'door' || object.kindKey == 'window') return 0;
  if (object.kindKey == 'proxy' ||
      object.kindKey == 'furniture' ||
      object.kindKey == 'column' ||
      object.kindKey == 'stair' ||
      object.kindKey == 'fixture' ||
      object.kindKey == 'equipment' ||
      object.kindKey == 'casework' ||
      object.materialCategory.toLowerCase() == 'furniture' ||
      object.metadata.containsKey('family_asset_id') ||
      object.metadata.containsKey('property.family_asset_id')) {
    return 1;
  }
  return _selectionPriorityForKind(object.kindKey);
}

int _selectionPriorityForKind(String kind) {
  switch (normalizePointLikeKind(kind)) {
    case 'door':
    case 'window':
      return 0;
    case 'proxy':
    case 'furniture':
    case 'fixture':
    case 'casework':
    case 'equipment':
    case 'column':
    case 'stair':
      return 1;
    case 'wall':
    case 'beam':
      return 2;
    case 'roof':
    case 'slab':
    case 'floor':
    case 'ceiling':
      return 3;
    case 'room':
      return 4;
    default:
      return 5;
  }
}

String normalizePointLikeKind(String value) {
  return value.trim().toLowerCase().replaceAll(' ', '_');
}

bool _pointInTriangle(Offset p, Offset a, Offset b, Offset c) {
  final denominator =
      ((b.dy - c.dy) * (a.dx - c.dx)) + ((c.dx - b.dx) * (a.dy - c.dy));
  if (denominator.abs() <= 1e-9) {
    return false;
  }
  final alpha =
      (((b.dy - c.dy) * (p.dx - c.dx)) + ((c.dx - b.dx) * (p.dy - c.dy))) /
          denominator;
  final beta =
      (((c.dy - a.dy) * (p.dx - c.dx)) + ((a.dx - c.dx) * (p.dy - c.dy))) /
          denominator;
  final gamma = 1.0 - alpha - beta;
  const epsilon = -1e-6;
  return alpha >= epsilon && beta >= epsilon && gamma >= epsilon;
}

Rect projectBoundsRect(
    RenderSceneBounds bounds, RenderSceneProjection projection) {
  if (projection.projectionMode.isPlanar) {
    final pMin = projection.project(bounds.min).screen;
    final pMax = projection.project(bounds.max).screen;
    return Rect.fromLTRB(
      math.min(pMin.dx, pMax.dx),
      math.min(pMin.dy, pMax.dy),
      math.max(pMin.dx, pMax.dx),
      math.max(pMin.dy, pMax.dy),
    );
  }

  var minX = double.infinity;
  var minY = double.infinity;
  var maxX = -double.infinity;
  var maxY = -double.infinity;

  final min = bounds.min;
  final max = bounds.max;
  for (var mask = 0; mask < 8; mask++) {
    final point = RenderScenePoint(
      x: (mask & 1) == 0 ? min.x : max.x,
      y: (mask & 2) == 0 ? min.y : max.y,
      z: (mask & 4) == 0 ? min.z : max.z,
    );
    final screen = projection.project(point).screen;
    if (screen.dx < minX) minX = screen.dx;
    if (screen.dy < minY) minY = screen.dy;
    if (screen.dx > maxX) maxX = screen.dx;
    if (screen.dy > maxY) maxY = screen.dy;
  }

  return Rect.fromLTRB(minX, minY, maxX, maxY);
}

double projectObjectDepth(
    RenderSceneBounds bounds, RenderSceneProjection projection) {
  return projection.project(bounds.center).depth;
}

List<RenderScenePoint> boundsCorners(RenderSceneBounds bounds) {
  return <RenderScenePoint>[
    RenderScenePoint(x: bounds.min.x, y: bounds.min.y, z: bounds.min.z),
    RenderScenePoint(x: bounds.max.x, y: bounds.min.y, z: bounds.min.z),
    RenderScenePoint(x: bounds.max.x, y: bounds.max.y, z: bounds.min.z),
    RenderScenePoint(x: bounds.min.x, y: bounds.max.y, z: bounds.min.z),
    RenderScenePoint(x: bounds.min.x, y: bounds.min.y, z: bounds.max.z),
    RenderScenePoint(x: bounds.max.x, y: bounds.min.y, z: bounds.max.z),
    RenderScenePoint(x: bounds.max.x, y: bounds.max.y, z: bounds.max.z),
    RenderScenePoint(x: bounds.min.x, y: bounds.max.y, z: bounds.max.z),
  ];
}

RenderSceneCameraBasis buildCameraBasis({
  required RenderScenePoint center,
  required double yawRadians,
  required double pitchRadians,
  required double distance,
}) {
  final eye = RenderScenePoint(
    x: center.x + distance * math.cos(pitchRadians) * math.cos(yawRadians),
    y: center.y - distance * math.cos(pitchRadians) * math.sin(yawRadians),
    z: center.z + distance * math.sin(pitchRadians),
  );

  final forward = normalizePoint(subtractPoint(center, eye));

  const worldUp = RenderScenePoint(x: 0, y: 0, z: 1);
  var right = crossPoint(forward, worldUp);
  if (lengthPoint(right) < 1e-8) {
    right = const RenderScenePoint(x: 1, y: 0, z: 0);
  } else {
    right = normalizePoint(right);
  }

  final up = normalizePoint(crossPoint(right, forward));

  return RenderSceneCameraBasis(
    eye: eye,
    forward: forward,
    right: right,
    up: up,
  );
}

RenderScenePoint addPoint(RenderScenePoint a, RenderScenePoint b) {
  return RenderScenePoint(x: a.x + b.x, y: a.y + b.y, z: a.z + b.z);
}

RenderScenePoint subtractPoint(RenderScenePoint a, RenderScenePoint b) {
  return RenderScenePoint(x: a.x - b.x, y: a.y - b.y, z: a.z - b.z);
}

RenderScenePoint scalePoint(RenderScenePoint point, double scale) {
  return RenderScenePoint(
    x: point.x * scale,
    y: point.y * scale,
    z: point.z * scale,
  );
}

double dotPoint(RenderScenePoint a, RenderScenePoint b) {
  return a.x * b.x + a.y * b.y + a.z * b.z;
}

RenderScenePoint crossPoint(RenderScenePoint a, RenderScenePoint b) {
  return RenderScenePoint(
    x: a.y * b.z - a.z * b.y,
    y: a.z * b.x - a.x * b.z,
    z: a.x * b.y - a.y * b.x,
  );
}

double lengthPoint(RenderScenePoint point) {
  return math.sqrt(point.x * point.x + point.y * point.y + point.z * point.z);
}

RenderScenePoint normalizePoint(RenderScenePoint point) {
  final length = lengthPoint(point);
  if (length <= 1e-9) {
    return const RenderScenePoint(x: 0, y: 0, z: 1);
  }

  return RenderScenePoint(
    x: point.x / length,
    y: point.y / length,
    z: point.z / length,
  );
}

double triangleArea(Offset a, Offset b, Offset c) {
  return ((b.dx - a.dx) * (c.dy - a.dy)) - ((b.dy - a.dy) * (c.dx - a.dx));
}

RenderScenePoint? safeMeshPoint(List<RenderScenePoint> positions, int index) {
  if (index < 0 || index >= positions.length) {
    return null;
  }

  final point = positions[index];
  if (!point.x.isFinite || !point.y.isFinite || !point.z.isFinite) {
    return null;
  }

  return point;
}

List<List<RenderScenePoint>> fallbackBoxTriangles(RenderSceneBounds bounds) {
  final corners = boundsCorners(bounds);

  return <List<RenderScenePoint>>[
    <RenderScenePoint>[corners[0], corners[1], corners[2]],
    <RenderScenePoint>[corners[0], corners[2], corners[3]],
    <RenderScenePoint>[corners[4], corners[6], corners[5]],
    <RenderScenePoint>[corners[4], corners[7], corners[6]],
    <RenderScenePoint>[corners[0], corners[5], corners[1]],
    <RenderScenePoint>[corners[0], corners[4], corners[5]],
    <RenderScenePoint>[corners[1], corners[6], corners[2]],
    <RenderScenePoint>[corners[1], corners[5], corners[6]],
    <RenderScenePoint>[corners[2], corners[7], corners[3]],
    <RenderScenePoint>[corners[2], corners[6], corners[7]],
    <RenderScenePoint>[corners[3], corners[4], corners[0]],
    <RenderScenePoint>[corners[3], corners[7], corners[4]],
  ];
}
