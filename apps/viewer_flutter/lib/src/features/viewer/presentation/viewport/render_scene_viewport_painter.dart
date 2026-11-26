import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../families/application/representation/family_plan_symbol.dart';
import '../../../families/domain/document/family_document.dart';
import '../../../families/presentation/runtime/family_runtime_scene_cache.dart';
import '../../../authoring/application/scene/render_scene_editor.dart';
import 'render_scene_level_overlay.dart';
import 'render_scene_native_overlay_painter.dart';
import 'plan_scene_picture_cache.dart';
import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../core/domain/units/project_unit_settings.dart';
import '../../../../app/settings/app_settings_model.dart';
import 'render_scene_viewport_controller.dart';
import 'render_scene_viewport_planar.dart';
import 'render_scene_viewport_projection.dart';
import 'render_scene_viewport_types.dart';
import '../../../authoring/application/geometry/wall_authoring_geometry.dart';
import '../../../elements/application/parameters/room_element_parameters.dart';
import 'underlay_image_cache.dart';
import 'render_scene_spatial_index_2d.dart';
import '../../../../plugins/object_pattern_style/object_pattern_style_plugin.dart';
import '../../../elements/domain/types/opening_type_catalog.dart';
import '../../../annotations/domain/annotative_scale.dart';
import 'room_plan_renderer.dart';

part 'render_scene_painter_plan_cache.dart';
part 'render_scene_painter_plan.dart';
part 'render_scene_painter_plan_rooms.dart';
part 'render_scene_painter_plan_symbols.dart';
part 'render_scene_painter_plan_surfaces.dart';
part 'render_scene_painter_plan_openings.dart';
part 'render_scene_painter_plan_grids.dart';
part 'render_scene_painter_plan_annotations.dart';
part 'render_scene_painter_plan_stairs.dart';
part 'render_scene_painter_render.dart';
part 'render_scene_painter_overlay.dart';

class FallbackRenderScenePainter extends CustomPainter
    with
        _FallbackScenePlanPainterMixin,
        _FallbackScenePlanRoomsMixin,
        _FallbackScenePlanSymbolsMixin,
        _FallbackScenePlanSurfacesMixin,
        _FallbackScenePlanOpeningsMixin,
        _FallbackScenePlanGridsMixin,
        _FallbackScenePlanAnnotationsMixin,
        _FallbackScenePlanStairsMixin,
        _FallbackSceneRenderMixin,
        _FallbackSceneOverlayMixin {
  FallbackRenderScenePainter({
    this.controller,
    super.repaint,
    required this.scene,
    required this.visibleKinds,
    required this.selectedElementIds,
    required this.activeElementId,
    required this.selectedLevelId,
    this.selectionRect,
    required this.highlightedElementId,
    required this.projectionMode,
    this.interactionMode = RenderSceneInteractionMode.select,
    required this.orbitProjectionStyle,
    required this.displayStyle,
    this.viewportTheme = RenderSceneViewportTheme.light,
    RenderSceneCameraState? camera,
    RenderScenePlanCameraState? planCamera,
    required this.draftWallStart,
    required this.draftWallEnd,
    this.draftWallArc,
    required this.draftOpening,
    required this.draftSurface,
    this.draftObjectMove,
    this.draftSection,
    required this.draftWallThicknessMeters,
    required this.draftWallHeightMeters,
    this.draftWallEditElementId,
    this.showObjectLabels = true,
    this.showReferenceGrid = true,
    this.scaleDenominator = 100,
    this.units = const ProjectUnitSettings.defaults(),
    ViewerAppSettings? settings,
    this.styleRegistry,
  })  : _camera = camera,
        _planCamera = planCamera,
        _settings = settings;

  static const double padding = 48;

  final RenderSceneViewportController? controller;
  final ObjectStyleRegistry? styleRegistry;
  final ViewerAppSettings? _settings;

  @override
  ViewerAppSettings get settings =>
      controller?.settings ?? _settings ?? const ViewerAppSettings.defaults();

  @override
  ObjectStyleRegistry? get effectiveStyleRegistry =>
      styleRegistry ?? controller?.styleRegistry;

  @override
  bool get shadowsEnabled =>
      controller?.shadowsEnabled ?? _settings?.dynamicShadows ?? false;
  final RenderSceneCameraState? _camera;
  final RenderScenePlanCameraState? _planCamera;
  final int scaleDenominator;

  @override
  final RenderScene scene;
  final Set<String> visibleKinds;
  @override
  final Set<String> selectedElementIds;
  @override
  final String? activeElementId;
  @override
  final int? selectedLevelId;
  final Rect? selectionRect;
  @override
  final String? highlightedElementId;
  @override
  final RenderSceneProjectionMode projectionMode;
  @override
  final RenderSceneInteractionMode interactionMode;
  @override
  final RenderSceneOrbitProjectionStyle orbitProjectionStyle;
  @override
  final RenderSceneDisplayStyle displayStyle;
  @override
  final RenderSceneViewportTheme viewportTheme;
  @override
  RenderSceneCameraState get camera => controller?.camera ?? _camera!;
  RenderScenePlanCameraState get planCamera =>
      controller?.planCamera ?? _planCamera!;
  @override
  final RenderScenePoint? draftWallStart;
  @override
  final RenderScenePoint? draftWallEnd;
  @override
  final RenderSceneWallArcDraft? draftWallArc;
  @override
  final RenderSceneOpeningDraft? draftOpening;
  @override
  final RenderSceneSurfaceDraft? draftSurface;
  @override
  final RenderSceneObjectMoveDraft? draftObjectMove;
  @override
  final RenderSceneSection? draftSection;
  @override
  final double draftWallThicknessMeters;
  @override
  final double draftWallHeightMeters;
  @override
  final int? draftWallEditElementId;
  final bool showObjectLabels;
  final bool showReferenceGrid;
  @override
  final ProjectUnitSettings units;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..color = switch (viewportTheme) {
          RenderSceneViewportTheme.light => const Color(0xFFF5F8F6),
          RenderSceneViewportTheme.standardDark => const Color(0xFF202427),
          RenderSceneViewportTheme.amoledBlack => Colors.black,
        },
    );

    if (size.width <= 1 || size.height <= 1) {
      return;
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

    if (showReferenceGrid) {
      _drawGrid(canvas, projection);
      _drawAxes(canvas, projection);
    }
    // Level datums in elevation/section and architectural plan guides (sections & elevation markers)
    // belong to drawing presentation, preserved on sheets and clean views.
    if (projectionMode.isElevation) {
      _drawLevels(canvas, projection);
    }
    if (projectionMode == RenderSceneProjectionMode.topDown) {
      _drawSectionGuides(canvas, projection);
      _drawElevationCallouts(canvas, projection);
    }

    final packets = <_RenderPacket>[];
    final filteredObjects = scene.objectsForKinds(visibleKinds);
    final materialColors = <int, Color>{
      for (final material in scene.materials)
        material.id: _materialColor(material.displayColor),
    };
    // Keep structural/active silhouettes at city scale, but avoid drawing a
    // distracting soup of passive secondary edges.
    final denseModel = filteredObjects.length > 420 ||
        filteredObjects.fold<int>(
              0,
              (sum, object) => sum + object.mesh.triangleCount,
            ) >
            42000;
    final depthRange = projectionMode.isElevation
        ? _projectedObjectDepthRange(filteredObjects, projection)
        : null;
    final shouldCompute3dMeshPackets =
        projectionMode != RenderSceneProjectionMode.topDown;

    if (shouldCompute3dMeshPackets) {
      for (final object in filteredObjects) {
        if (draftObjectMove?.object.elementId != null &&
            draftObjectMove?.object.elementId == object.elementId) {
        // The transient overlay owns the moving footprint. Keeping the old
        // mesh in this pass would make a drag look like a duplicate object.
        continue;
      }
      if (projectionMode == RenderSceneProjectionMode.topDown &&
          _isFamilyPlanObject(object)) {
        // A floor plan owns a lightweight family symbol. Do not project the
        // family mesh into the plan pass; this keeps 2D independent from the
        // 3D family geometry and removes a large source of plan flicker.
        continue;
      }
      // A plan wall is already painted above as one joined horizontal cut.
      // Re-projecting the 3D wall mesh here draws its triangulation and its
      // unjoined end caps over the canonical footprint, producing diagonal
      // selection lines and dark spikes at otherwise valid wall corners.
      // Similarly, stairs, doors, and windows have professional 2D architectural
      // vector representations in plan view, so their 3D meshes should not be projected here.
      if (projectionMode == RenderSceneProjectionMode.topDown &&
          (object.kindKey == 'wall' ||
              object.kindKey == 'door' ||
              object.kindKey == 'window' ||
              object.kindKey == 'stair')) {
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
                  : _floorSurfaceColor(object)
              : _kindColor(object.kindKey));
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
      final fillAlpha = displayStyle == RenderSceneDisplayStyle.wireframe
          ? 0.0
          : _fillAlphaForObject(
              object: object,
              kind: object.kindKey,
              isSelected: isSelected,
              isHighlighted: isHighlighted,
            );

      packets.add(
        _RenderPacket(
          triangles: _buildObjectTriangles(
            object: object,
            projection: projection,
            fillColor: _withScaledAlpha(
              objectColor.withValues(alpha: fillAlpha),
              depthWeight,
            ),
            strokeColor: _withScaledAlpha(
              objectColor.withValues(alpha: 0.96),
              depthWeight,
            ),
            strokeWidth: strokeWidth,
            materialColors: materialColors,
            // Keep the architectural display colors stable in both Shaded
            // and Solid modes. Assembly/material colors are still used by
            // the lightweight layer hatch renderer below.
            honorMaterialColors: customStyle?.fillColor == null &&
                !isSelected &&
                !isHighlighted &&
                !isFloorSurface &&
                object.kindKey != 'wall' &&
                object.kindKey != 'door' &&
                object.kindKey != 'window',
          ),
          outlines: displayStyle == RenderSceneDisplayStyle.solid &&
                  _shouldDrawSolidOutline(
                    kind: object.kindKey,
                    isSelected: isSelected,
                    isHighlighted: isHighlighted,
                    denseModel: denseModel,
                  )
              ? _buildOutlineSegments(object, projection)
              : const <_OutlineSegment>[],
          outlineColor: _outlineColor(
            kind: object.kindKey,
            objectColor: objectColor,
            isSelected: isSelected,
            isHighlighted: isHighlighted,
            depthWeight: depthWeight,
          ),
          outlineStrokeWidth: _outlineStrokeWidth(
            kind: object.kindKey,
            isSelected: isSelected,
            isHighlighted: isHighlighted,
          ),
        ),
      );
    }

    final allTriangles = <_TriangleRender>[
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
  }

    final List<RenderSceneObject> planVisibleObjects;
    if (projectionMode == RenderSceneProjectionMode.topDown &&
        draftObjectMove != null) {
      final zoom = math.max(planCamera.zoom, 0.001);
      final center = planCamera.center;
      // Generous frustum margin (120 logical px) so line caps and tags don't pop
      final halfWidthWorld = (size.width * 0.5 + 120.0) / zoom;
      final halfHeightWorld = (size.height * 0.5 + 120.0) / zoom;
      final minX = center.x - halfWidthWorld;
      final maxX = center.x + halfWidthWorld;
      final minY = center.y - halfHeightWorld;
      final maxY = center.y + halfHeightWorld;

      final spatialIndex = BimSpatialIndex2D.forScene(scene);
      final culled = spatialIndex.queryVisible(
        minX: minX,
        minY: minY,
        maxX: maxX,
        maxY: maxY,
        visibleKinds: visibleKinds,
      );

      // Ensure any selected or highlighted objects are never dropped by culling
      if (selectedElementIds.isNotEmpty || highlightedElementId != null) {
        final culledSet = <int>{
          for (final o in culled)
            if (o.elementId != null) o.elementId!,
        };
        final extraObjects = <RenderSceneObject>[];
        for (final obj in filteredObjects) {
          final id = obj.elementId;
          if (id != null && !culledSet.contains(id)) {
            if (selectedElementIds.contains(id.toString()) ||
                highlightedElementId == id.toString()) {
              extraObjects.add(obj);
            }
          }
        }
        planVisibleObjects =
            extraObjects.isEmpty ? culled : [...culled, ...extraObjects];
      } else {
        planVisibleObjects = culled;
      }
    } else {
      planVisibleObjects = filteredObjects;
    }

    void paintPlanLayers(
      Canvas targetCanvas,
      RenderSceneProjection targetProjection,
      List<RenderSceneObject> objects,
    ) {
      _drawPlanUnderlays(targetCanvas, targetProjection, objects);
      _drawFloorSurfacePatterns(targetCanvas, targetProjection, objects);
      _drawCustomElementPatterns(targetCanvas, targetProjection, objects);
      _drawPlanRooms(targetCanvas, targetProjection, objects);
      _drawPlanStairs(targetCanvas, targetProjection, objects);
      _drawPlanWallFootprints(targetCanvas, targetProjection, objects);
      _drawPlanOpeningSymbols(targetCanvas, targetProjection, objects);
      _drawPlanFamilySymbols(targetCanvas, targetProjection, objects);
      _drawPlanBuildingGrids(targetCanvas, targetProjection);
      if (settings.showRoomTags) {
        _drawPlanRoomTags(targetCanvas, targetProjection, objects);
      }
      _drawPlanOpeningTags(targetCanvas, targetProjection, objects);
      if (displayStyle == RenderSceneDisplayStyle.solid) {
        _drawRoofSlopeLines(targetCanvas, targetProjection, objects);
      }
      if (showObjectLabels) {
        _drawLabels(targetCanvas, targetProjection, objects);
      }
    }

    if (projectionMode == RenderSceneProjectionMode.topDown &&
        draftObjectMove == null) {
      if (settings.showGrid) {
        _drawPlanBackgroundGrid(canvas, projection, size);
      }
      PlanScenePictureCache.instance.paintCachedPlan(
        canvas: canvas,
        viewportSize: size,
        scene: scene,
        visibleKinds: visibleKinds,
        selectedLevelId: selectedLevelId,
        selectedElementIds: selectedElementIds,
        highlightedElementId: highlightedElementId,
        displayStyle: displayStyle,
        viewportTheme: viewportTheme,
        scaleDenominator: scaleDenominator,
        showRoomTags: settings.showRoomTags,
        showObjectLabels: showObjectLabels,
        planCamera: planCamera,
        recordCallback:
            (recordCanvas, recordSize, refCenter, refZoom, coveredRect) {
          final recProjection = RenderSceneProjection(
            sceneBounds: scene.bounds,
            canvasSize: recordSize,
            projectionMode: projectionMode,
            orbitProjectionStyle: orbitProjectionStyle,
            planCamera: RenderScenePlanCameraState(
              center: refCenter,
              zoom: refZoom,
            ),
            camera: camera,
            padding: padding,
          );
          final spatialIndex = BimSpatialIndex2D.forScene(scene);
          final recVisible = spatialIndex.queryVisible(
            minX: coveredRect.left,
            minY: coveredRect.top,
            maxX: coveredRect.right,
            maxY: coveredRect.bottom,
            visibleKinds: visibleKinds,
          );
          paintPlanLayers(recordCanvas, recProjection, recVisible);
        },
      );
    } else if (projectionMode == RenderSceneProjectionMode.topDown) {
      if (settings.showGrid) {
        _drawPlanBackgroundGrid(canvas, projection, size);
      }
      paintPlanLayers(canvas, projection, planVisibleObjects);
    }

    if (projectionMode.isElevation) {
      _drawSectionLayerSeparators(canvas, projection, filteredObjects);
      if (showObjectLabels) {
        _drawLabels(canvas, projection, filteredObjects);
      }
    }
    _drawActiveObjectGizmo(canvas, projection);
    _drawSelectedWallHandles(canvas, projection);
    _drawDraftOverlay(canvas, projection);
    final rectangle = selectionRect;
    if (rectangle != null) {
      canvas.drawRect(rectangle, Paint()..color = const Color(0x332563EB));
      canvas.drawRect(
        rectangle,
        Paint()
          ..color = const Color(0xFF2563EB)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
    }

    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = const Color(0xFFCBD5E1),
    );
  }

  List<_OutlineSegment> _buildOutlineSegments(
    RenderSceneObject object,
    RenderSceneProjection projection,
  ) {
    final authoritative = object.featureEdges
        .where((edge) => edge.isFinite)
        .map(
          (edge) => _OutlineSegment(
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

  /// A projected edge that is smaller than a pixel cannot be represented
  /// consistently by the rasterizer: a tiny camera change makes it land on
  /// alternating pixel samples and look like it is blinking.  Drop those
  /// unresolved passive edges and deduplicate coincident projected segments;
  /// selected geometry still remains readable through its highlight overlay.
  List<_OutlineSegment> _stabilizeOutlineSegments(
    Iterable<_OutlineSegment> source,
  ) {
    const minimumLengthPixels = 0.75;
    final seen = <int>{};
    final stable = <_OutlineSegment>[];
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

  List<_OutlineSegment> _buildVisibleMeshOutlineSegments(
    RenderSceneObject object,
    RenderSceneProjection projection,
  ) {
    final positions = object.mesh.positions;
    final indices = object.mesh.indices;
    if (positions.isEmpty || indices.length < 3) {
      return const <_OutlineSegment>[];
    }

    final edgeMap = <int, List<_EdgeRecord>>{};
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
        edgeMap.putIfAbsent(key, () => <_EdgeRecord>[]).add(
              _EdgeRecord(start: start, end: end),
            );
      }

      addEdge(ia, ib, a, b);
      addEdge(ib, ic, b, c);
      addEdge(ic, ia, c, a);
    }

    final segments = <_OutlineSegment>[];
    for (final records in edgeMap.values) {
      if (records.isEmpty) {
        continue;
      }
      final first = records.first;
      if (records.length != 1) {
        continue;
      }
      segments.add(
        _OutlineSegment(
          a: projection.project(first.start).screen,
          b: projection.project(first.end).screen,
        ),
      );
    }
    return segments;
  }

  List<_OutlineSegment> _buildBoundsOutlineSegments(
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
          (pair) => _OutlineSegment(
            a: projected[pair[0]].screen,
            b: projected[pair[1]].screen,
          ),
        )
        .toList(growable: false);
  }

  @override
  List<_OutlineSegment> _buildProjectedBoundsRectOutlineSegments(
    RenderSceneBounds bounds,
    RenderSceneProjection projection,
  ) {
    final rect = projectBoundsRect(bounds, projection);
    if (rect.width <= 0.01 || rect.height <= 0.01) {
      return const <_OutlineSegment>[];
    }

    final topLeft = rect.topLeft;
    final topRight = rect.topRight;
    final bottomRight = rect.bottomRight;
    final bottomLeft = rect.bottomLeft;

    return <_OutlineSegment>[
      _OutlineSegment(a: topLeft, b: topRight),
      _OutlineSegment(a: topRight, b: bottomRight),
      _OutlineSegment(a: bottomRight, b: bottomLeft),
      _OutlineSegment(a: bottomLeft, b: topLeft),
    ];
  }

  @override
  bool shouldRepaint(covariant FallbackRenderScenePainter oldDelegate) {
    return oldDelegate.scene != scene ||
        oldDelegate.visibleKinds != visibleKinds ||
        !setEquals(oldDelegate.selectedElementIds, selectedElementIds) ||
        oldDelegate.activeElementId != activeElementId ||
        oldDelegate.selectedLevelId != selectedLevelId ||
        oldDelegate.selectionRect != selectionRect ||
        oldDelegate.highlightedElementId != highlightedElementId ||
        oldDelegate.projectionMode != projectionMode ||
        oldDelegate.interactionMode != interactionMode ||
        oldDelegate.orbitProjectionStyle != orbitProjectionStyle ||
        oldDelegate.displayStyle != displayStyle ||
        oldDelegate.viewportTheme != viewportTheme ||
        oldDelegate.units != units ||
        oldDelegate.camera != camera ||
        oldDelegate.planCamera != planCamera ||
        oldDelegate.draftWallStart != draftWallStart ||
        oldDelegate.draftWallEnd != draftWallEnd ||
        oldDelegate.draftWallArc != draftWallArc ||
        oldDelegate.draftOpening != draftOpening ||
        oldDelegate.draftSurface != draftSurface ||
        oldDelegate.draftObjectMove != draftObjectMove ||
        oldDelegate.draftSection != draftSection ||
        oldDelegate.draftWallThicknessMeters != draftWallThicknessMeters ||
        oldDelegate.draftWallHeightMeters != draftWallHeightMeters ||
        oldDelegate.draftWallEditElementId != draftWallEditElementId ||
        oldDelegate.showObjectLabels != showObjectLabels ||
        oldDelegate.showReferenceGrid != showReferenceGrid ||
        oldDelegate.scaleDenominator != scaleDenominator ||
        oldDelegate.styleRegistry != styleRegistry;
  }
}

/// Debug-only projection of semantic geometry supplied by the engine.
///
/// This deliberately reads only feature edges and wall axis metadata. It is a
/// diagnosis overlay, not an alternate renderer or a geometry reconstruction
/// path, so it can sit above both Flutter and Android/Filament viewports.
class RenderSceneGeometryDiagnosticsPainter extends CustomPainter {
  const RenderSceneGeometryDiagnosticsPainter({
    required this.scene,
    required this.visibleKinds,
    required this.projectionMode,
    required this.orbitProjectionStyle,
    required this.camera,
    required this.planCamera,
  });

  final RenderScene scene;
  final Set<String> visibleKinds;
  final RenderSceneProjectionMode projectionMode;
  final RenderSceneOrbitProjectionStyle orbitProjectionStyle;
  final RenderSceneCameraState camera;
  final RenderScenePlanCameraState planCamera;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 1 || size.height <= 1) return;
    final projection = RenderSceneProjection(
      sceneBounds: scene.bounds,
      canvasSize: size,
      projectionMode: projectionMode,
      orbitProjectionStyle: orbitProjectionStyle,
      planCamera: planCamera,
      camera: camera,
      padding: FallbackRenderScenePainter.padding,
    );
    final axisPaint = Paint()
      ..color = const Color(0xFF2563EB).withValues(alpha: 0.88)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;
    final silhouettePaint = Paint()
      ..color = const Color(0xFF9333EA).withValues(alpha: 0.78)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    final openingPaint = Paint()
      ..color = const Color(0xFF06B6D4).withValues(alpha: 0.98)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2;

    for (final object in scene.objectsForKinds(visibleKinds)) {
      for (final edge in object.featureEdges) {
        if (!edge.isFinite) continue;
        canvas.drawLine(
          projection.project(edge.start).screen,
          projection.project(edge.end).screen,
          edge.role == 'opening_contour' ? openingPaint : silhouettePaint,
        );
      }

      if (object.kindKey == 'wall') {
        final start = RenderSceneEditor.wallStartPoint(object);
        final end = RenderSceneEditor.wallEndPoint(object);
        if (start != null && end != null) {
          final a = projection.project(start).screen;
          final b = projection.project(end).screen;
          canvas.drawLine(a, b, axisPaint);
          // High-contrast, easy-to-spot endpoint handles for tablet & touch
          final haloPaint = Paint()..color = Colors.white;
          final borderPaint = Paint()
            ..color = const Color(0xFF1D4ED8)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.0;
          final fillPaint = Paint()..color = const Color(0xFF2563EB);
          for (final p in [a, b]) {
            canvas.drawCircle(p, 6.5, haloPaint);
            canvas.drawCircle(p, 5.0, fillPaint);
            canvas.drawCircle(p, 6.5, borderPaint);
          }
        }
      }

      final id = object.elementId;
      if (id != null) {
        final anchor = projection.project(object.bounds.center).screen;
        final label = TextPainter(
          text: TextSpan(
            text: '${object.kindKey} #$id',
            style: const TextStyle(
              color: Color(0xFF0F172A),
              fontSize: 10,
              fontWeight: FontWeight.w700,
              backgroundColor: Color(0xDDF8FAFC),
            ),
          ),
          textDirection: TextDirection.ltr,
          maxLines: 1,
        )..layout(maxWidth: 130);
        label.paint(canvas, anchor + const Offset(5, 5));
      }
    }

    final legend = TextPainter(
      text: const TextSpan(
        text: 'Blue: wall axis  Purple: silhouette  Cyan: opening contour',
        style: TextStyle(
          color: Color(0xFF0F172A),
          fontSize: 10,
          fontWeight: FontWeight.w600,
          backgroundColor: Color(0xDDF8FAFC),
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout(maxWidth: math.max(0, size.width - 24));
    legend.paint(canvas, Offset(12, math.max(12, size.height - 24)));
  }

  @override
  bool shouldRepaint(RenderSceneGeometryDiagnosticsPainter oldDelegate) =>
      scene != oldDelegate.scene ||
      visibleKinds != oldDelegate.visibleKinds ||
      projectionMode != oldDelegate.projectionMode ||
      orbitProjectionStyle != oldDelegate.orbitProjectionStyle ||
      camera != oldDelegate.camera ||
      planCamera != oldDelegate.planCamera;
}

class _LayerProfileEntry {
  const _LayerProfileEntry({
    required this.materialId,
    required this.thicknessMeters,
  });

  final int materialId;
  final double thicknessMeters;
}

class _PlanWallFootprint {
  const _PlanWallFootprint({
    required this.path,
    required this.geometry,
    required this.selected,
    required this.highlighted,
    this.elementId,
    this.wall,
  });

  final Path path;
  final _CachedWallPlanGeometry geometry;
  final bool selected;
  final bool highlighted;
  final String? elementId;
  final RenderSceneObject? wall;
}

class _PlanLayerBandKey {
  const _PlanLayerBandKey({
    required this.materialId,
    required this.layerIndex,
    required this.layerCount,
  });

  final int materialId;
  final int layerIndex;
  final int layerCount;

  @override
  bool operator ==(Object other) =>
      other is _PlanLayerBandKey &&
      materialId == other.materialId &&
      layerIndex == other.layerIndex &&
      layerCount == other.layerCount;

  @override
  int get hashCode => Object.hash(materialId, layerIndex, layerCount);
}

class _RenderPacket {
  const _RenderPacket({
    required this.triangles,
    required this.outlines,
    required this.outlineColor,
    required this.outlineStrokeWidth,
  });

  final List<_TriangleRender> triangles;
  final List<_OutlineSegment> outlines;
  final Color outlineColor;
  final double outlineStrokeWidth;

  double get depth {
    if (triangles.isEmpty) {
      return double.negativeInfinity;
    }
    return triangles.fold<double>(
          0,
          (sum, triangle) => sum + triangle.depth,
        ) /
        triangles.length;
  }
}

class _TriangleRender {
  const _TriangleRender({
    required this.a,
    required this.b,
    required this.c,
    required this.depth,
    required this.fillColor,
    required this.strokeColor,
    required this.strokeWidth,
  });

  final Offset a;
  final Offset b;
  final Offset c;
  final double depth;
  final Color fillColor;
  final Color strokeColor;
  final double strokeWidth;
}

class _OutlineSegment {
  const _OutlineSegment({
    required this.a,
    required this.b,
  });

  final Offset a;
  final Offset b;
}

class _EdgeRecord {
  const _EdgeRecord({
    required this.start,
    required this.end,
  });

  final RenderScenePoint start;
  final RenderScenePoint end;
}
