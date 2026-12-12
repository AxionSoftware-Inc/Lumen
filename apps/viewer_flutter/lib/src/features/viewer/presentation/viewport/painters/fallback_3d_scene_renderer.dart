import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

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

final Expando<_CachedGroundShadowBatch> _groundShadowBatchCache =
    Expando<_CachedGroundShadowBatch>('groundShadowBatchCache');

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
    this.viewportTheme = RenderSceneViewportTheme.light,
    this.shadowsEnabled = true,
    this.sunAzimuthDegrees = 215.0,
    this.sunAltitudeDegrees = 42.0,
    this.shadowIntensity = 0.45,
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
  final RenderSceneViewportTheme viewportTheme;
  final bool shadowsEnabled;
  final double sunAzimuthDegrees;
  final double sunAltitudeDegrees;
  final double shadowIntensity;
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
    final lighting = projectionMode == RenderSceneProjectionMode.isometric
        ? _buildLightingContext(projection)
        : null;

    if (lighting != null &&
        shadowsEnabled &&
        displayStyle != RenderSceneDisplayStyle.wireframe) {
      _paintGroundShadows(
        canvas: canvas,
        projection: projection,
        objects: filteredObjects,
        lighting: lighting,
      );
    }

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
            lighting: lighting,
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

    if (allTriangles.isNotEmpty) {
      if (displayStyle != RenderSceneDisplayStyle.wireframe) {
        final triangleCount = allTriangles.length;
        final positions = Float32List(triangleCount * 6);
        final colors = Int32List(triangleCount * 3);
        for (var i = 0; i < triangleCount; i++) {
          final triangle = allTriangles[i];
          final posOffset = i * 6;
          positions[posOffset] = triangle.a.dx;
          positions[posOffset + 1] = triangle.a.dy;
          positions[posOffset + 2] = triangle.b.dx;
          positions[posOffset + 3] = triangle.b.dy;
          positions[posOffset + 4] = triangle.c.dx;
          positions[posOffset + 5] = triangle.c.dy;

          final argb = triangle.fillColor.toARGB32();
          final colorOffset = i * 3;
          colors[colorOffset] = argb;
          colors[colorOffset + 1] = argb;
          colors[colorOffset + 2] = argb;
        }
        final vertices = ui.Vertices.raw(
          VertexMode.triangles,
          positions,
          colors: colors,
        );
        canvas.drawVertices(vertices, BlendMode.srcOver, Paint());
      } else {
        final wirePaint = Paint()..style = PaintingStyle.stroke;
        for (final triangle in allTriangles) {
          wirePaint
            ..strokeWidth = triangle.strokeWidth
            ..color = triangle.strokeColor;
          canvas.drawLine(triangle.a, triangle.b, wirePaint);
          canvas.drawLine(triangle.b, triangle.c, wirePaint);
          canvas.drawLine(triangle.c, triangle.a, wirePaint);
        }
      }
    }

    if (displayStyle == RenderSceneDisplayStyle.solid) {
      final outlinePaint = Paint()..style = PaintingStyle.stroke;
      for (final packet in packets) {
        if (packet.outlines.isEmpty) continue;
        outlinePaint
          ..strokeWidth = packet.outlineStrokeWidth
          ..color = packet.outlineColor;
        final points = Float32List(packet.outlines.length * 4);
        for (var i = 0; i < packet.outlines.length; i++) {
          final segment = packet.outlines[i];
          final offset = i * 4;
          points[offset] = segment.a.dx;
          points[offset + 1] = segment.a.dy;
          points[offset + 2] = segment.b.dx;
          points[offset + 3] = segment.b.dy;
        }
        canvas.drawRawPoints(ui.PointMode.lines, points, outlinePaint);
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
    required _Fallback3dLightingContext? lighting,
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

    final surfaceProfile = _materialSurfaceProfile(object);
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
                lighting: lighting,
                surfaceProfile: surfaceProfile,
              ),
              strokeColor: _shadeTriangleColor(
                baseColor:
                    materialColor?.withValues(alpha: strokeColor.a) ?? strokeColor,
                triangle: triangle,
                lighting: lighting,
                surfaceProfile: surfaceProfile,
                isStroke: true,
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

  _Fallback3dSurfaceProfile _materialSurfaceProfile(RenderSceneObject object) {
    final kind = object.kindKey;
    final matCat = object.materialCategory.toLowerCase();
    if (kind == 'window' || _isGlassWall(object) || matCat.contains('glass')) {
      return const _Fallback3dSurfaceProfile(
        shininess: 56.0,
        specularStrength: 0.42,
        fresnelStrength: 0.30,
      );
    }
    if (kind == 'pipe' ||
        kind == 'duct' ||
        kind == 'equipment' ||
        kind == 'fixture' ||
        kind == 'structural_column' ||
        kind == 'structural_beam' ||
        matCat.contains('metal') ||
        matCat.contains('steel') ||
        matCat.contains('alum')) {
      return const _Fallback3dSurfaceProfile(
        shininess: 28.0,
        specularStrength: 0.24,
        fresnelStrength: 0.08,
      );
    }
    return const _Fallback3dSurfaceProfile(
      shininess: 14.0,
      specularStrength: 0.08,
      fresnelStrength: 0.02,
    );
  }

  _Fallback3dLightingContext _buildLightingContext(
    RenderSceneProjection projection,
  ) {
    final azRad = sunAzimuthDegrees * math.pi / 180.0;
    final altRad = sunAltitudeDegrees.clamp(12.0, 82.0) * math.pi / 180.0;
    final cosAlt = math.cos(altRad);
    final sunDirection = normalizePoint(
      RenderScenePoint(
        x: cosAlt * math.cos(azRad),
        y: cosAlt * math.sin(azRad),
        z: math.sin(altRad),
      ),
    );
    final fillDirection = normalizePoint(
      RenderScenePoint(
        x: -sunDirection.x * 0.8,
        y: -sunDirection.y * 0.8,
        z: 0.58,
      ),
    );
    final basis = projection.cameraBasis;
    final groundZ = scene.bounds.min.z.isFinite ? scene.bounds.min.z : 0.0;
    final rawHeight = scene.bounds.max.z - groundZ;
    final sceneHeight =
        rawHeight.isFinite && rawHeight > 0.0 ? math.max(rawHeight, 1.0) : 3.0;
    return _Fallback3dLightingContext(
      sunDirection: sunDirection,
      fillDirection: fillDirection,
      eye: basis.eye,
      orthoViewDir: normalizePoint(
        RenderScenePoint(
          x: -basis.forward.x,
          y: -basis.forward.y,
          z: -basis.forward.z,
        ),
      ),
      isPerspective: projection.orbitProjectionStyle ==
          RenderSceneOrbitProjectionStyle.perspective,
      groundZ: groundZ,
      aoScaleHeight: math.min(sceneHeight, 6.0),
    );
  }

  void _paintGroundShadows({
    required Canvas canvas,
    required RenderSceneProjection projection,
    required List<RenderSceneObject> objects,
    required _Fallback3dLightingContext lighting,
  }) {
    final sunZ = lighting.sunDirection.z;
    if (sunZ <= 0.12) {
      return;
    }

    final kindsKey = (visibleKinds.toList()..sort()).join(',');
    var batch = _groundShadowBatchCache[scene];
    if (batch == null ||
        batch.sunAzimuthDegrees != sunAzimuthDegrees ||
        batch.sunAltitudeDegrees != sunAltitudeDegrees ||
        batch.objectCount != objects.length ||
        batch.visibleKindsKey != kindsKey) {
      batch = _buildGroundShadowBatch(
        objects: objects,
        lighting: lighting,
        visibleKindsKey: kindsKey,
      );
      _groundShadowBatchCache[scene] = batch;
    }

    if (batch.worldTriangleVertices.isEmpty) {
      return;
    }

    final baseAlpha = (shadowIntensity.clamp(0.05, 0.75) *
            (viewportTheme == RenderSceneViewportTheme.light ? 0.42 : 0.58))
        .clamp(0.0, 0.65);
    final shadowColorArgb =
        const Color(0xFF0F172A).withValues(alpha: baseAlpha).toARGB32();

    final vertexCount = batch.worldTriangleVertices.length;
    final shadowPositions = Float32List(vertexCount * 2);
    final shadowColors = Int32List(vertexCount);
    for (var i = 0; i < vertexCount; i++) {
      final screen = projection.project(batch.worldTriangleVertices[i]).screen;
      shadowPositions[i * 2] = screen.dx;
      shadowPositions[i * 2 + 1] = screen.dy;
      shadowColors[i] = shadowColorArgb;
    }

    final vertices = ui.Vertices.raw(
      VertexMode.triangles,
      shadowPositions,
      colors: shadowColors,
    );
    canvas.drawVertices(vertices, BlendMode.srcOver, Paint());
  }

  _CachedGroundShadowBatch _buildGroundShadowBatch({
    required List<RenderSceneObject> objects,
    required _Fallback3dLightingContext lighting,
    required String visibleKindsKey,
  }) {
    final invSunZ = 1.0 / lighting.sunDirection.z;
    final slopeX = lighting.sunDirection.x * invSunZ;
    final slopeY = lighting.sunDirection.y * invSunZ;
    final groundZ = lighting.groundZ;
    final worldTriangleVertices = <RenderScenePoint>[];

    for (final object in objects) {
      if (object.kindKey == 'room') {
        continue;
      }
      final b = object.bounds;
      if (!b.min.x.isFinite ||
          !b.min.y.isFinite ||
          !b.min.z.isFinite ||
          !b.max.x.isFinite ||
          !b.max.y.isFinite ||
          !b.max.z.isFinite ||
          b.max.z <= groundZ + 0.05) {
        continue;
      }
      if ((object.kindKey == 'floor' || object.kindKey == 'slab') &&
          b.max.z <= groundZ + 0.35) {
        continue;
      }

      final baseZ = math.max(b.min.z, groundZ);
      final dzBase = baseZ - groundZ;
      final dzTop = b.max.z - groundZ;
      final shiftBaseX = dzBase * slopeX;
      final shiftBaseY = dzBase * slopeY;
      final shiftTopX = dzTop * slopeX;
      final shiftTopY = dzTop * slopeY;

      final pts = <Offset>[
        Offset(b.min.x - shiftBaseX, b.min.y - shiftBaseY),
        Offset(b.max.x - shiftBaseX, b.min.y - shiftBaseY),
        Offset(b.max.x - shiftBaseX, b.max.y - shiftBaseY),
        Offset(b.min.x - shiftBaseX, b.max.y - shiftBaseY),
        Offset(b.min.x - shiftTopX, b.min.y - shiftTopY),
        Offset(b.max.x - shiftTopX, b.min.y - shiftTopY),
        Offset(b.max.x - shiftTopX, b.max.y - shiftTopY),
        Offset(b.min.x - shiftTopX, b.max.y - shiftTopY),
      ];

      final hull = _convexHull2D(pts);
      if (hull.length < 3) {
        continue;
      }
      final anchor = RenderScenePoint(
        x: hull[0].dx,
        y: hull[0].dy,
        z: groundZ,
      );
      for (var i = 1; i + 1 < hull.length; i++) {
        worldTriangleVertices.add(anchor);
        worldTriangleVertices.add(
          RenderScenePoint(x: hull[i].dx, y: hull[i].dy, z: groundZ),
        );
        worldTriangleVertices.add(
          RenderScenePoint(x: hull[i + 1].dx, y: hull[i + 1].dy, z: groundZ),
        );
      }
    }

    return _CachedGroundShadowBatch(
      sunAzimuthDegrees: sunAzimuthDegrees,
      sunAltitudeDegrees: sunAltitudeDegrees,
      objectCount: objects.length,
      visibleKindsKey: visibleKindsKey,
      worldTriangleVertices: worldTriangleVertices,
    );
  }

  List<Offset> _convexHull2D(List<Offset> points) {
    if (points.length < 3) {
      return points;
    }
    final sorted = List<Offset>.from(points)
      ..sort((a, b) {
        final cmp = a.dx.compareTo(b.dx);
        return cmp != 0 ? cmp : a.dy.compareTo(b.dy);
      });

    double cross(Offset o, Offset a, Offset b) {
      return (a.dx - o.dx) * (b.dy - o.dy) - (a.dy - o.dy) * (b.dx - o.dx);
    }

    final lower = <Offset>[];
    for (final p in sorted) {
      while (lower.length >= 2 &&
          cross(lower[lower.length - 2], lower[lower.length - 1], p) <= 0) {
        lower.removeLast();
      }
      lower.add(p);
    }

    final upper = <Offset>[];
    for (var i = sorted.length - 1; i >= 0; i--) {
      final p = sorted[i];
      while (upper.length >= 2 &&
          cross(upper[upper.length - 2], upper[upper.length - 1], p) <= 0) {
        upper.removeLast();
      }
      upper.add(p);
    }

    lower.removeLast();
    upper.removeLast();
    return <Offset>[...lower, ...upper];
  }

  Color _shadeTriangleColor({
    required Color baseColor,
    required List<RenderScenePoint> triangle,
    required _Fallback3dLightingContext? lighting,
    required _Fallback3dSurfaceProfile surfaceProfile,
    bool isStroke = false,
  }) {
    if (triangle.length < 3 ||
        lighting == null ||
        projectionMode != RenderSceneProjectionMode.isometric) {
      return baseColor;
    }

    final p0 = triangle[0];
    final p1 = triangle[1];
    final p2 = triangle[2];
    var normal = normalizePoint(crossPoint(p1 - p0, p2 - p0));

    final centroid = RenderScenePoint(
      x: (p0.x + p1.x + p2.x) / 3.0,
      y: (p0.y + p1.y + p2.y) / 3.0,
      z: (p0.z + p1.z + p2.z) / 3.0,
    );
    final viewDir = lighting.isPerspective
        ? normalizePoint(lighting.eye - centroid)
        : lighting.orthoViewDir;

    // Two-sided normal so single-sided walls/roofs still receive realistic shading.
    if (dotPoint(normal, viewDir) < 0.0) {
      normal = RenderScenePoint(x: -normal.x, y: -normal.y, z: -normal.z);
    }

    if (isStroke) {
      final lit = ((dotPoint(normal, lighting.sunDirection) + 1.0) * 0.5)
          .clamp(0.0, 1.0);
      final shade = 0.78 + 0.22 * lit;
      return Color.fromARGB(
        (baseColor.a * 255.0).round().clamp(0, 255),
        (baseColor.r * shade * 255.0).round().clamp(0, 255),
        (baseColor.g * shade * 255.0).round().clamp(0, 255),
        (baseColor.b * shade * 255.0).round().clamp(0, 255),
      );
    }

    // Hemisphere ambient: cool sky above, warm ground bounce below.
    final hemi = (normal.z * 0.5 + 0.5).clamp(0.0, 1.0);
    final ambR = 0.24 + 0.14 * hemi;
    final ambG = 0.23 + 0.16 * hemi;
    final ambB = 0.21 + 0.22 * hemi;

    // Warm direct sun with subtle wrap diffuse.
    final nDotL = dotPoint(normal, lighting.sunDirection);
    final directDiff = math.max(0.0, nDotL);
    final wrapDiff = ((nDotL + 0.25) / 1.25).clamp(0.0, 1.0) * 0.12;
    final sunTerm = directDiff * 0.68 + wrapDiff;

    // Cool sky fill from opposite azimuth.
    final fillDiff = math.max(0.0, dotPoint(normal, lighting.fillDirection)) * 0.18;

    // Blinn-Phong specular highlight.
    final halfVec = normalizePoint(lighting.sunDirection + viewDir);
    final nDotH = math.max(0.0, dotPoint(normal, halfVec));
    final spec = math.pow(nDotH, surfaceProfile.shininess).toDouble() *
        surfaceProfile.specularStrength *
        (0.35 + 0.65 * directDiff);

    // Grazing-angle Fresnel sky reflection (strongest on glass).
    final nDotV = math.max(0.0, dotPoint(normal, viewDir));
    final fresnel = math.pow(1.0 - nDotV, 3.0).toDouble() *
        surfaceProfile.fresnelStrength;

    // Subtle vertical contact AO near the ground plane.
    final heightRatio =
        ((centroid.z - lighting.groundZ) / lighting.aoScaleHeight)
            .clamp(0.0, 1.0);
    final ao = 0.87 + 0.13 * heightRatio;

    final outR = (baseColor.r * (ambR + sunTerm * 1.06 + fillDiff * 0.85) * ao +
            spec * 1.02 +
            fresnel * 0.72)
        .clamp(0.0, 1.0);
    final outG = (baseColor.g * (ambG + sunTerm * 1.01 + fillDiff * 0.92) * ao +
            spec * 0.99 +
            fresnel * 0.86)
        .clamp(0.0, 1.0);
    final outB = (baseColor.b * (ambB + sunTerm * 0.93 + fillDiff * 1.06) * ao +
            spec * 0.94 +
            fresnel * 1.00)
        .clamp(0.0, 1.0);

    return Color.fromARGB(
      (baseColor.a * 255.0).round().clamp(0, 255),
      (outR * 255.0).round().clamp(0, 255),
      (outG * 255.0).round().clamp(0, 255),
      (outB * 255.0).round().clamp(0, 255),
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
        return 0.36;
      }
      if (kind == 'window') {
        return 0.68;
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
        return _isGlassWall(object) ? 0.42 : 1.0;
      case 'door':
        return 0.96;
      case 'window':
        return 0.66;
      case 'room':
        return 0.22;
      default:
        return 0.96;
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
    return const Color(0xFF1E293B).withValues(alpha: 0.24);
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
    return 0.85;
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
    if (!denseModel &&
        (kind == 'wall' ||
            kind == 'roof' ||
            kind == 'floor' ||
            kind == 'slab' ||
            kind == 'door' ||
            kind == 'window' ||
            kind == 'stair')) {
      return true;
    }
    return kind == 'pipe' ||
        kind == 'duct' ||
        kind == 'equipment' ||
        kind == 'fixture';
  }
}

class _Fallback3dLightingContext {
  const _Fallback3dLightingContext({
    required this.sunDirection,
    required this.fillDirection,
    required this.eye,
    required this.orthoViewDir,
    required this.isPerspective,
    required this.groundZ,
    required this.aoScaleHeight,
  });

  final RenderScenePoint sunDirection;
  final RenderScenePoint fillDirection;
  final RenderScenePoint eye;
  final RenderScenePoint orthoViewDir;
  final bool isPerspective;
  final double groundZ;
  final double aoScaleHeight;
}

class _Fallback3dSurfaceProfile {
  const _Fallback3dSurfaceProfile({
    required this.shininess,
    required this.specularStrength,
    required this.fresnelStrength,
  });

  final double shininess;
  final double specularStrength;
  final double fresnelStrength;
}

class _CachedGroundShadowBatch {
  const _CachedGroundShadowBatch({
    required this.sunAzimuthDegrees,
    required this.sunAltitudeDegrees,
    required this.objectCount,
    required this.visibleKindsKey,
    required this.worldTriangleVertices,
  });

  final double sunAzimuthDegrees;
  final double sunAltitudeDegrees;
  final int objectCount;
  final String visibleKindsKey;
  final List<RenderScenePoint> worldTriangleVertices;
}
