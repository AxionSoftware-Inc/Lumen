import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../../core/domain/disciplines/bim_discipline.dart';
import '../../../../../plugins/object_pattern_style/object_pattern_style_plugin.dart';
import '../../../application/viewport/viewer_viewport_scene_policy.dart';
import '../render_scene_viewport_planar.dart';
import '../render_scene_viewport_projection.dart';
import '../render_scene_viewport_types.dart';

import 'fallback_3d_render_models.dart';

final Expando<List<SubdividedTriangleGroup>> _subdividedObjectTrianglesCache =
    Expando<List<SubdividedTriangleGroup>>('subdividedObjectTrianglesCache');

/// Renders 3D orbit/isometric and elevation/section fallback meshes onto a
/// Flutter [Canvas] using painter's algorithm depth sorting.
class Fallback3dSceneRenderer {
  const Fallback3dSceneRenderer({
    required this.scene,
    required this.visibleKinds,
    required this.selectedElementIds,
    required this.highlightedElementId,
    required this.projectionMode,
    required this.displayStyle,
    this.activeDiscipline = BimDiscipline.architecture,
    required this.showObjectLabels,
    required this.draftObjectMove,
    required this.effectiveStyleRegistry,
    required this.materialColor,
    required this.floorSurfaceColor,
    required this.kindColor,
    required this.drawSectionLayerSeparators,
    required this.drawLabels,
  });

  final RenderScene scene;
  final Set<String> visibleKinds;
  final Set<String> selectedElementIds;
  final String? highlightedElementId;
  final RenderSceneProjectionMode projectionMode;
  final RenderSceneDisplayStyle displayStyle;
  final BimDiscipline activeDiscipline;
  final bool showObjectLabels;
  final RenderSceneObjectMoveDraft? draftObjectMove;
  final ObjectStyleRegistry? effectiveStyleRegistry;
  final Color Function(String value) materialColor;
  final Color Function(RenderSceneObject object) floorSurfaceColor;
  final Color Function(String kind) kindColor;
  final void Function(
    Canvas canvas,
    RenderSceneProjection projection,
    List<RenderSceneObject> objects,
  ) drawSectionLayerSeparators;
  final void Function(
    Canvas canvas,
    RenderSceneProjection projection,
    List<RenderSceneObject> objects,
  ) drawLabels;

  void paint(Canvas canvas, RenderSceneProjection projection) {
    final packets = <Fallback3dRenderPacket>[];
    final filteredObjects = scene.objectsForKinds(visibleKinds);
    final materialColors = <int, Color>{
      for (final material in scene.materials)
        material.id: materialColor(material.displayColor),
    };
    final denseModel = filteredObjects.length > 420 ||
        filteredObjects.fold<int>(
              0,
              (sum, object) => sum + object.mesh.triangleCount,
            ) >
            42000;
    final depthRange = projectionMode.isElevation
        ? _projectedObjectDepthRange(filteredObjects, projection)
        : null;

    for (final object in filteredObjects) {
      if (draftObjectMove?.object.elementId != null &&
          draftObjectMove?.object.elementId == object.elementId) {
        continue;
      }
      final elementId = object.elementId?.toString();
      final isSelected =
          elementId != null && selectedElementIds.contains(elementId);
      final isHighlighted =
          elementId == highlightedElementId && highlightedElementId != null;
      final isFloorSurface =
          object.kindKey == 'floor' || object.kindKey == 'slab';
      final customStyle = effectiveStyleRegistry?.getEffectiveStyle(
        elementId: elementId,
        kindKey: object.kindKey,
      );
      final baseColor = customStyle?.fillColor ??
          (isFloorSurface
              ? displayStyle == RenderSceneDisplayStyle.solid
                  ? const Color(0xFFE5E7EB)
                  : floorSurfaceColor(object)
              : kindColor(object.kindKey));
      final objectColor = isSelected
          ? const Color(0xFF2563EB)
          : isHighlighted
              ? const Color(0xFFDC2626)
              : baseColor;
      final depthWeight = projectionMode.isElevation
          ? _depthVisualWeight(
              depth: projectObjectDepth(object.bounds, projection),
              minDepth: depthRange!.$1,
              maxDepth: depthRange.$2,
            )
          : 1.0;

      final strokeWidth = _triangleStrokeWidth(
        kind: object.kindKey,
        isSelected: isSelected,
        isHighlighted: isHighlighted,
      );
      final isMepContextUnderlay = !isSelected &&
          !isHighlighted &&
          ViewerViewportScenePolicy.isContextUnderlayObject(
            object,
            activeDiscipline,
          );

      final fillAlpha = isMepContextUnderlay
          ? (displayStyle == RenderSceneDisplayStyle.wireframe ? 0.0 : 0.44)
          : displayStyle == RenderSceneDisplayStyle.wireframe
              ? 0.0
              : _fillAlphaForObject(
                  object: object,
                  kind: object.kindKey,
                  isSelected: isSelected,
                  isHighlighted: isHighlighted,
                );

      final effectiveFillColor = isMepContextUnderlay
          ? const Color(0xFFF8FAFC).withValues(alpha: fillAlpha)
          : _withScaledAlpha(
              objectColor.withValues(alpha: fillAlpha),
              depthWeight,
            );
      final effectiveStrokeColor = isMepContextUnderlay
          ? const Color(0xFF64748B).withValues(alpha: 0.58)
          : _withScaledAlpha(
              objectColor.withValues(alpha: 0.96),
              depthWeight,
            );

      packets.add(
        Fallback3dRenderPacket(
          triangles: _buildObjectTriangles(
            object: object,
            projection: projection,
            fillColor: effectiveFillColor,
            strokeColor: effectiveStrokeColor,
            strokeWidth: isMepContextUnderlay ? 0.65 : strokeWidth,
            materialColors: materialColors,
            honorMaterialColors: !isMepContextUnderlay &&
                customStyle?.fillColor == null &&
                !isSelected &&
                !isHighlighted &&
                !isFloorSurface &&
                object.kindKey != 'wall' &&
                object.kindKey != 'door' &&
                object.kindKey != 'window',
          ),
          outlines: displayStyle == RenderSceneDisplayStyle.solid &&
                  (isMepContextUnderlay ||
                      _shouldDrawSolidOutline(
                        kind: object.kindKey,
                        isSelected: isSelected,
                        isHighlighted: isHighlighted,
                        denseModel: denseModel,
                      ))
              ? _buildOutlineSegments(object, projection)
              : const <Fallback3dOutlineSegment>[],
          outlineColor: isMepContextUnderlay
              ? const Color(0xFF64748B).withValues(alpha: 0.62)
              : _outlineColor(
                  kind: object.kindKey,
                  objectColor: objectColor,
                  isSelected: isSelected,
                  isHighlighted: isHighlighted,
                  depthWeight: depthWeight,
                ),
          outlineStrokeWidth: isMepContextUnderlay
              ? 0.75
              : _outlineStrokeWidth(
                  kind: object.kindKey,
                  isSelected: isSelected,
                  isHighlighted: isHighlighted,
                ),
        ),
      );
    }

    final allTriangles = <Fallback3dTriangleRender>[
      for (final packet in packets) ...packet.triangles,
    ]..sort((a, b) => b.depth.compareTo(a.depth));

    for (final triangle in allTriangles) {
      final path = Path()
        ..moveTo(triangle.a.dx, triangle.a.dy)
        ..lineTo(triangle.b.dx, triangle.b.dy)
        ..lineTo(triangle.c.dx, triangle.c.dy)
        ..close();

      if (displayStyle != RenderSceneDisplayStyle.wireframe) {
        canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.fill
            ..color = triangle.fillColor,
        );
      }

      if (displayStyle == RenderSceneDisplayStyle.wireframe) {
        canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = triangle.strokeWidth
            ..color = triangle.strokeColor,
        );
      }
    }

    if (displayStyle == RenderSceneDisplayStyle.solid) {
      for (final packet in packets) {
        for (final segment in packet.outlines) {
          canvas.drawLine(
            segment.a,
            segment.b,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = packet.outlineStrokeWidth
              ..color = packet.outlineColor,
          );
        }
      }
    }
    if (projectionMode.isElevation) {
      drawSectionLayerSeparators(canvas, projection, filteredObjects);
      if (showObjectLabels) {
        drawLabels(canvas, projection, filteredObjects);
      }
    }
  }

  List<Fallback3dOutlineSegment> _buildOutlineSegments(
    RenderSceneObject object,
    RenderSceneProjection projection,
  ) {
    final authoritative = object.featureEdges
        .where((edge) => edge.isFinite)
        .map(
          (edge) => Fallback3dOutlineSegment(
            a: projection.project(edge.start).screen,
            b: projection.project(edge.end).screen,
          ),
        )
        .toList(growable: false);
    if (authoritative.isNotEmpty) {
      return _stabilizeOutlineSegments(authoritative);
    }
    if (projectionMode.useProjectedBoundsOutline) {
      return _stabilizeOutlineSegments(
        _buildProjectedBoundsRectOutlineSegments(object.bounds, projection),
      );
    }

    final meshSegments = _buildVisibleMeshOutlineSegments(object, projection);
    if (meshSegments.isNotEmpty) {
      return _stabilizeOutlineSegments(meshSegments);
    }

    return _stabilizeOutlineSegments(
      _buildBoundsOutlineSegments(object.bounds, projection),
    );
  }

  List<Fallback3dOutlineSegment> _stabilizeOutlineSegments(
    Iterable<Fallback3dOutlineSegment> source,
  ) {
    const minimumLengthPixels = 0.75;
    final seen = <int>{};
    final stable = <Fallback3dOutlineSegment>[];
    for (final segment in source) {
      final dx = segment.b.dx - segment.a.dx;
      final dy = segment.b.dy - segment.a.dy;
      if (!dx.isFinite ||
          !dy.isFinite ||
          (dx * dx + dy * dy) < minimumLengthPixels * minimumLengthPixels) {
        continue;
      }
      int quantize(double value) => (value * 4.0).round() & 0xFFFF;
      final first = (quantize(segment.a.dx) << 16) | quantize(segment.a.dy);
      final second = (quantize(segment.b.dx) << 16) | quantize(segment.b.dy);
      final key =
          first <= second ? ((first << 32) | second) : ((second << 32) | first);
      if (seen.add(key)) {
        stable.add(segment);
      }
    }
    return stable;
  }

  List<Fallback3dOutlineSegment> _buildVisibleMeshOutlineSegments(
    RenderSceneObject object,
    RenderSceneProjection projection,
  ) {
    final positions = object.mesh.positions;
    final indices = object.mesh.indices;
    if (positions.isEmpty || indices.length < 3) {
      return const <Fallback3dOutlineSegment>[];
    }

    final edgeMap = <int, List<Fallback3dEdgeRecord>>{};
    for (var i = 0; i + 2 < indices.length; i += 3) {
      final ia = indices[i];
      final ib = indices[i + 1];
      final ic = indices[i + 2];
      final a = safeMeshPoint(positions, ia);
      final b = safeMeshPoint(positions, ib);
      final c = safeMeshPoint(positions, ic);
      if (a == null || b == null || c == null) {
        continue;
      }
      final triangle = <RenderScenePoint>[a, b, c];
      if (displayStyle == RenderSceneDisplayStyle.solid &&
          !_isTriangleVisible(triangle, projection)) {
        continue;
      }

      void addEdge(int startIndex, int endIndex, RenderScenePoint start,
          RenderScenePoint end) {
        final low = math.min(startIndex, endIndex);
        final high = math.max(startIndex, endIndex);
        final key = (low << 30) | high;
        edgeMap.putIfAbsent(key, () => <Fallback3dEdgeRecord>[]).add(
              Fallback3dEdgeRecord(start: start, end: end),
            );
      }

      addEdge(ia, ib, a, b);
      addEdge(ib, ic, b, c);
      addEdge(ic, ia, c, a);
    }

    final segments = <Fallback3dOutlineSegment>[];
    for (final records in edgeMap.values) {
      if (records.length != 1) {
        continue;
      }
      final first = records.first;
      segments.add(
        Fallback3dOutlineSegment(
          a: projection.project(first.start).screen,
          b: projection.project(first.end).screen,
        ),
      );
    }
    return segments;
  }

  List<Fallback3dOutlineSegment> _buildBoundsOutlineSegments(
    RenderSceneBounds bounds,
    RenderSceneProjection projection,
  ) {
    final corners = boundsCorners(bounds);
    final projected = corners.map(projection.project).toList(growable: false);
    const edgePairs = <List<int>>[
      <int>[0, 1],
      <int>[1, 2],
      <int>[2, 3],
      <int>[3, 0],
      <int>[4, 5],
      <int>[5, 6],
      <int>[6, 7],
      <int>[7, 4],
      <int>[0, 4],
      <int>[1, 5],
      <int>[2, 6],
      <int>[3, 7],
    ];

    return edgePairs
        .map(
          (pair) => Fallback3dOutlineSegment(
            a: projected[pair[0]].screen,
            b: projected[pair[1]].screen,
          ),
        )
        .toList(growable: false);
  }

  List<Fallback3dOutlineSegment> _buildProjectedBoundsRectOutlineSegments(
    RenderSceneBounds bounds,
    RenderSceneProjection projection,
  ) {
    final rect = projectBoundsRect(bounds, projection);
    if (rect.width <= 0.01 || rect.height <= 0.01) {
      return const <Fallback3dOutlineSegment>[];
    }

    return <Fallback3dOutlineSegment>[
      Fallback3dOutlineSegment(a: rect.topLeft, b: rect.topRight),
      Fallback3dOutlineSegment(a: rect.topRight, b: rect.bottomRight),
      Fallback3dOutlineSegment(a: rect.bottomRight, b: rect.bottomLeft),
      Fallback3dOutlineSegment(a: rect.bottomLeft, b: rect.topLeft),
    ];
  }

  List<Fallback3dTriangleRender> _buildObjectTriangles({
    required RenderSceneObject object,
    required RenderSceneProjection projection,
    required Color fillColor,
    required Color strokeColor,
    required double strokeWidth,
    required Map<int, Color> materialColors,
    required bool honorMaterialColors,
  }) {
    final mesh = object.mesh;
    final List<SubdividedTriangleGroup> groups;
    final cached = _subdividedObjectTrianglesCache[object];
    if (cached != null) {
      groups = cached;
    } else {
      final rawTriangles = <List<RenderScenePoint>>[];
      if (mesh.hasGeometry) {
        for (var i = 0; i + 2 < mesh.indices.length; i += 3) {
          final a = safeMeshPoint(mesh.positions, mesh.indices[i]);
          final b = safeMeshPoint(mesh.positions, mesh.indices[i + 1]);
          final c = safeMeshPoint(mesh.positions, mesh.indices[i + 2]);
          if (a != null && b != null && c != null) {
            rawTriangles.add(<RenderScenePoint>[a, b, c]);
          }
        }
      }

      if (rawTriangles.isEmpty) {
        rawTriangles.addAll(fallbackBoxTriangles(object.bounds));
      }

      final computedGroups = <SubdividedTriangleGroup>[];
      for (var triangleIndex = 0;
          triangleIndex < rawTriangles.length;
          triangleIndex += 1) {
        final origTriangle = rawTriangles[triangleIndex];
        final subTriangles = _subdivideTriangle(origTriangle);
        final materialId = triangleIndex < mesh.triangleMaterialIds.length
            ? mesh.triangleMaterialIds[triangleIndex]
            : null;
        computedGroups.add(SubdividedTriangleGroup(
          triangles: subTriangles,
          materialId: materialId,
        ));
      }
      groups = computedGroups;
      _subdividedObjectTrianglesCache[object] = groups;
    }

    final rendered = <Fallback3dTriangleRender>[];
    for (final group in groups) {
      final materialId = group.materialId;
      final materialColor = honorMaterialColors && materialId != null
          ? materialColors[materialId]
          : null;

      for (final triangle in group.triangles) {
        if (displayStyle != RenderSceneDisplayStyle.wireframe &&
            !_isTriangleVisible(triangle, projection)) {
          continue;
        }

        final projectedTriangles = projection.projectTriangle(triangle);
        for (final (a, b, c) in projectedTriangles) {
          final area = triangleArea(a.screen, b.screen, c.screen).abs();
          if (area < 0.25) {
            continue;
          }

          rendered.add(
            Fallback3dTriangleRender(
              a: a.screen,
              b: b.screen,
              c: c.screen,
              depth: (a.depth + b.depth + c.depth) / 3.0,
              fillColor: _shadeTriangleColor(
                baseColor:
                    materialColor?.withValues(alpha: fillColor.a) ?? fillColor,
                triangle: triangle,
              ),
              strokeColor: _shadeTriangleColor(
                baseColor:
                    materialColor?.withValues(alpha: strokeColor.a) ?? strokeColor,
                triangle: triangle,
                minShade: 0.82,
                maxShade: 1.0,
              ),
              strokeWidth: strokeWidth,
            ),
          );
        }
      }
    }
    rendered.sort((a, b) => b.depth.compareTo(a.depth));
    return rendered;
  }

  List<List<RenderScenePoint>> _subdivideTriangle(
    List<RenderScenePoint> tri, {
    int maxDepth = 2,
    double maxEdgeLength = 3.5,
  }) {
    if (maxDepth <= 0 || tri.length < 3) return [tri];
    final a = tri[0];
    final b = tri[1];
    final c = tri[2];
    if (a.distanceTo(b) <= maxEdgeLength &&
        b.distanceTo(c) <= maxEdgeLength &&
        c.distanceTo(a) <= maxEdgeLength) {
      return [tri];
    }
    final mAB = RenderScenePoint(
      x: (a.x + b.x) * 0.5,
      y: (a.y + b.y) * 0.5,
      z: (a.z + b.z) * 0.5,
    );
    final mBC = RenderScenePoint(
      x: (b.x + c.x) * 0.5,
      y: (b.y + c.y) * 0.5,
      z: (b.z + c.z) * 0.5,
    );
    final mCA = RenderScenePoint(
      x: (c.x + a.x) * 0.5,
      y: (c.y + a.y) * 0.5,
      z: (c.z + a.z) * 0.5,
    );
    return [
      ..._subdivideTriangle([a, mAB, mCA],
          maxDepth: maxDepth - 1, maxEdgeLength: maxEdgeLength),
      ..._subdivideTriangle([mAB, b, mBC],
          maxDepth: maxDepth - 1, maxEdgeLength: maxEdgeLength),
      ..._subdivideTriangle([mCA, mBC, c],
          maxDepth: maxDepth - 1, maxEdgeLength: maxEdgeLength),
      ..._subdivideTriangle([mAB, mBC, mCA],
          maxDepth: maxDepth - 1, maxEdgeLength: maxEdgeLength),
    ];
  }

  Color _shadeTriangleColor({
    required Color baseColor,
    required List<RenderScenePoint> triangle,
    double minShade = 0.72,
    double maxShade = 0.98,
  }) {
    if (triangle.length < 3 ||
        projectionMode != RenderSceneProjectionMode.isometric) {
      return baseColor;
    }
    final normal = normalizePoint(
        crossPoint(triangle[1] - triangle[0], triangle[2] - triangle[0]));
    final lightDirection = normalizePoint(
      const RenderScenePoint(x: 0.35, y: -0.25, z: 0.9),
    );
    final lit = ((dotPoint(normal, lightDirection) + 1.0) * 0.5)
        .clamp(0.0, 1.0)
        .toDouble();
    final shade = minShade + (maxShade - minShade) * lit;
    return Color.fromARGB(
      (baseColor.a * 255.0).round().clamp(0, 255),
      (baseColor.r * shade * 255.0).round().clamp(0, 255),
      (baseColor.g * shade * 255.0).round().clamp(0, 255),
      (baseColor.b * shade * 255.0).round().clamp(0, 255),
    );
  }

  bool _isTriangleVisible(
    List<RenderScenePoint> triangle,
    RenderSceneProjection projection,
  ) {
    return triangle.length >= 3;
  }

  double _fillAlphaForObject({
    required RenderSceneObject object,
    required String kind,
    required bool isSelected,
    required bool isHighlighted,
  }) {
    if (isSelected || isHighlighted) {
      return 0.84;
    }
    if (displayStyle == RenderSceneDisplayStyle.solid) {
      if (kind == 'wall' && _isGlassWall(object)) {
        return 0.10;
      }
      return kind == 'room' ? 0.22 : 1.0;
    }
    if (projectionMode.isElevation) {
      switch (kind) {
        case 'wall':
          return 0.12;
        case 'door':
          return 0.18;
        case 'window':
          return 0.30;
        case 'room':
          return 0.0;
        default:
          return 0.10;
      }
    }
    switch (kind) {
      case 'wall':
        return 1.0;
      case 'door':
      case 'window':
        return 0.96;
      case 'room':
        return 0.22;
      default:
        return 0.92;
    }
  }

  bool _isGlassWall(RenderSceneObject object) {
    if (object.kindKey != 'wall') {
      return false;
    }
    final values = <String>[
      object.metadata['wall_type_name']?.toString() ?? '',
      object.metadata['wall_type_category']?.toString() ?? '',
      object.materialCategory,
    ];
    return values.any((value) => value.toLowerCase().contains('glass'));
  }

  double _triangleStrokeWidth({
    required String kind,
    required bool isSelected,
    required bool isHighlighted,
  }) {
    if (isSelected || isHighlighted) {
      return 2.2;
    }
    if (projectionMode.isElevation) {
      switch (kind) {
        case 'wall':
          return 0.8;
        case 'door':
        case 'window':
          return 0.9;
        default:
          return 0.7;
      }
    }
    return 1.0;
  }

  Color _outlineColor({
    required String kind,
    required Color objectColor,
    required bool isSelected,
    required bool isHighlighted,
    required double depthWeight,
  }) {
    if (isSelected || isHighlighted) {
      return objectColor.withValues(alpha: 0.95);
    }
    if (projectionMode.isElevation) {
      final base = switch (kind) {
        'wall' => const Color(0xFF334155),
        'door' || 'window' => const Color(0xFF475569),
        'room' => const Color(0xFF64748B),
        _ => const Color(0xFF64748B),
      };
      final baseAlpha = switch (kind) {
        'wall' => 0.44 + depthWeight * 0.32,
        'door' || 'window' => 0.52 + depthWeight * 0.26,
        'room' => 0.08 + depthWeight * 0.08,
        _ => 0.22 + depthWeight * 0.22,
      };
      return base.withValues(alpha: baseAlpha.clamp(0.0, 1.0));
    }
    return const Color(0xFF000000);
  }

  double _outlineStrokeWidth({
    required String kind,
    required bool isSelected,
    required bool isHighlighted,
  }) {
    if (isSelected) {
      return 2.0;
    }
    if (isHighlighted) {
      return 1.6;
    }
    if (projectionMode.isElevation) {
      switch (kind) {
        case 'wall':
          return 1.25;
        case 'door':
        case 'window':
          return 1.05;
        case 'room':
          return 0.6;
        default:
          return 0.85;
      }
    }
    return 1.35;
  }

  (double, double) _projectedObjectDepthRange(
    List<RenderSceneObject> objects,
    RenderSceneProjection projection,
  ) {
    if (objects.isEmpty) {
      return (0.0, 1.0);
    }
    var minDepth = double.infinity;
    var maxDepth = double.negativeInfinity;
    for (final object in objects) {
      final depth = projectObjectDepth(object.bounds, projection);
      minDepth = math.min(minDepth, depth);
      maxDepth = math.max(maxDepth, depth);
    }
    if (!minDepth.isFinite || !maxDepth.isFinite) {
      return (0.0, 1.0);
    }
    return (minDepth, maxDepth);
  }

  double _depthVisualWeight({
    required double depth,
    required double minDepth,
    required double maxDepth,
  }) {
    final span = maxDepth - minDepth;
    if (span.abs() <= 1e-9) {
      return 1.0;
    }
    final normalized = ((depth - minDepth) / span).clamp(0.0, 1.0);
    return 0.45 + normalized * 0.55;
  }

  Color _withScaledAlpha(Color color, double scale) {
    return color.withValues(alpha: (color.a * scale).clamp(0.0, 1.0));
  }

  bool _shouldDrawSolidOutline({
    required String kind,
    required bool isSelected,
    required bool isHighlighted,
    required bool denseModel,
  }) {
    if (projectionMode.isPlanar || isSelected || isHighlighted) {
      return true;
    }
    return kind == 'pipe' ||
        kind == 'duct' ||
        kind == 'equipment' ||
        kind == 'fixture';
  }
}
