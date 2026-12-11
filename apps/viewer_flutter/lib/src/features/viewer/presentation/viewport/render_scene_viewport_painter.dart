import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../../app/settings/app_settings_model.dart';
import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../core/domain/disciplines/bim_discipline.dart';
import '../../../../core/domain/units/project_unit_settings.dart';
import '../../../../plugins/object_pattern_style/object_pattern_style_plugin.dart';
import 'painters/fallback_3d_scene_renderer.dart';
import 'painters/fallback_scene_grid_and_handles_mixin.dart';
import 'painters/fallback_scene_overlay_mixin.dart';
import 'painters/plan_annotations_mixin.dart';
import 'painters/plan_grids_mixin.dart';
import 'painters/plan_openings_mixin.dart';
import 'painters/plan_rooms_mixin.dart';
import 'painters/plan_scene_mixin.dart';
import 'painters/plan_stairs_mixin.dart';
import 'painters/plan_structural_mixin.dart';
import 'painters/plan_surfaces_mixin.dart';
import 'painters/plan_symbols_mixin.dart';
import 'painters/plan_walls_mixin.dart';
import 'plan_scene_picture_cache.dart';
import 'render_scene_spatial_index_2d.dart';
import 'render_scene_viewport_controller.dart';
import 'render_scene_viewport_planar.dart';
import 'render_scene_viewport_projection.dart';
import 'render_scene_viewport_types.dart';

export 'painters/geometry_diagnostics_painter.dart';

class FallbackRenderScenePainter extends CustomPainter
    with
        PlanSceneMixin,
        PlanWallsMixin,
        PlanRoomsMixin,
        PlanSymbolsMixin,
        PlanSurfacesMixin,
        PlanOpeningsMixin,
        PlanGridsMixin,
        PlanAnnotationsMixin,
        PlanStairsMixin,
        PlanStructuralMixin,
        FallbackSceneOverlayMixin,
        FallbackSceneGridAndHandlesMixin {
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
    this.activeDiscipline = BimDiscipline.architecture,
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
    this.draftCamera,
    this.draftStair,
    required this.draftWallThicknessMeters,
    required this.draftWallHeightMeters,
    this.draftWallEditElementId,
    this.showObjectLabels = true,
    this.showReferenceGrid = true,
    this.isSheetViewport = false,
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
  final BimDiscipline activeDiscipline;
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
  final RenderSceneCameraDraft? draftCamera;
  final RenderSceneStairDraft? draftStair;
  @override
  final double draftWallThicknessMeters;
  @override
  final double draftWallHeightMeters;
  @override
  final int? draftWallEditElementId;
  final bool showObjectLabels;
  final bool showReferenceGrid;
  final bool isSheetViewport;
  @override
  final ProjectUnitSettings units;

  @override
  void paint(Canvas canvas, Size size) {
    final backgroundRect = Offset.zero & size;
    if (!isSheetViewport &&
        projectionMode == RenderSceneProjectionMode.isometric) {
      final gradientColors = switch (viewportTheme) {
        RenderSceneViewportTheme.light => const <Color>[
            Color(0xFFD5E3F0),
            Color(0xFFF1F5F9),
            Color(0xFFE3E7EC),
          ],
        RenderSceneViewportTheme.standardDark => const <Color>[
            Color(0xFF171D26),
            Color(0xFF232B36),
            Color(0xFF191F27),
          ],
        RenderSceneViewportTheme.amoledBlack => const <Color>[
            Color(0xFF000000),
            Color(0xFF0D131C),
            Color(0xFF020408),
          ],
      };
      canvas.drawRect(
        backgroundRect,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            stops: const <double>[0.0, 0.56, 1.0],
            colors: gradientColors,
          ).createShader(backgroundRect),
      );
    } else {
      canvas.drawRect(
        backgroundRect,
        Paint()
          ..color = isSheetViewport
              ? Colors.white
              : switch (viewportTheme) {
                  RenderSceneViewportTheme.light => const Color(0xFFF5F8F6),
                  RenderSceneViewportTheme.standardDark =>
                    const Color(0xFF202427),
                  RenderSceneViewportTheme.amoledBlack => Colors.black,
                },
      );
    }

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
      drawGrid(canvas, projection);
      drawAxes(canvas, projection);
    }
    if (projectionMode.isElevation) {
      drawLevels(canvas, projection);
    }
    if (projectionMode == RenderSceneProjectionMode.topDown) {
      drawSectionGuides(canvas, projection);
      drawElevationCallouts(canvas, projection);
    }

    if (projectionMode != RenderSceneProjectionMode.topDown) {
      Fallback3dSceneRenderer(
        scene: scene,
        visibleKinds: visibleKinds,
        selectedElementIds: selectedElementIds,
        highlightedElementId: highlightedElementId,
        projectionMode: projectionMode,
        displayStyle: displayStyle,
        activeDiscipline: activeDiscipline,
        viewportTheme: viewportTheme,
        shadowsEnabled: shadowsEnabled,
        sunAzimuthDegrees: settings.sunAzimuthDegrees,
        sunAltitudeDegrees: settings.sunAltitudeDegrees,
        shadowIntensity: settings.shadowIntensity,
        showObjectLabels: showObjectLabels,
        draftObjectMove: draftObjectMove,
        effectiveStyleRegistry: effectiveStyleRegistry,
        materialColor: materialColor,
        floorSurfaceColor: floorSurfaceColor,
        kindColor: kindColor,
        drawSectionLayerSeparators: drawSectionLayerSeparators,
        drawLabels: drawLabels,
      ).paint(canvas, projection);
    } else if (isSheetViewport) {
      // Sheet viewports record directly into a pure vector ui.Picture so zooming
      // on the sheet remains razor-sharp at any magnification.
      final halfWWorld = (size.width * 0.5) / math.max(planCamera.zoom, 1e-4);
      final halfHWorld = (size.height * 0.5) / math.max(planCamera.zoom, 1e-4);
      final spatialIndex = BimSpatialIndex2D.forScene(scene);
      final visibleObjects = spatialIndex.queryVisible(
        minX: planCamera.center.x - halfWWorld * 1.15,
        minY: planCamera.center.y - halfHWorld * 1.15,
        maxX: planCamera.center.x + halfWWorld * 1.15,
        maxY: planCamera.center.y + halfHWorld * 1.15,
        visibleKinds: visibleKinds,
      );
      _paintPlanLayers(canvas, projection, visibleObjects);
    } else {
      if (settings.showGrid) {
        drawPlanBackgroundGrid(canvas, projection, size);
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
        shadowsEnabled: shadowsEnabled,
        sunAzimuthDegrees: settings.sunAzimuthDegrees,
        sunAltitudeDegrees: settings.sunAltitudeDegrees,
        shadowIntensity: settings.shadowIntensity,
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
          _paintPlanLayers(recordCanvas, recProjection, recVisible);
        },
      );
    }

    if (projectionMode == RenderSceneProjectionMode.topDown &&
        (selectedElementIds.isNotEmpty ||
            activeElementId != null ||
            highlightedElementId != null)) {
      _drawPlanSelectionHighlights(canvas, projection);
    }

    drawActiveObjectGizmo(canvas, projection);
    drawSelectedWallHandles(canvas, projection);
    drawDraftOverlay(canvas, projection);
    if (draftStair != null && draftStair!.pathPoints.isNotEmpty) {
      final stairZ = scene.levelById(selectedLevelId)?.elevationMeters ?? 0.0;
      paintPlanStairDraft(canvas, projection, draftStair!, stairZ);
    }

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

    if (!isSheetViewport) {
      canvas.drawRect(
        Offset.zero & size,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = const Color(0xFFCBD5E1),
      );
    }
  }

  void _paintPlanLayers(
    Canvas targetCanvas,
    RenderSceneProjection targetProjection,
    List<RenderSceneObject> objects,
  ) {
    drawPlanUnderlays(targetCanvas, targetProjection, objects);
    drawFloorSurfacePatterns(targetCanvas, targetProjection, objects);
    drawPlanSurfaceOutlines(targetCanvas, targetProjection, objects);
    drawCustomElementPatterns(targetCanvas, targetProjection, objects);
    drawPlanRooms(targetCanvas, targetProjection, objects);
    drawPlanStairs(targetCanvas, targetProjection, objects);
    drawPlanWallFootprints(targetCanvas, targetProjection, objects);
    drawPlanStructuralElements(targetCanvas, targetProjection, objects);
    drawPlanOpeningSymbols(targetCanvas, targetProjection, objects);
    drawPlanFamilySymbols(targetCanvas, targetProjection, objects);
    drawPlanBuildingGrids(targetCanvas, targetProjection);
    if (settings.showRoomTags) {
      drawPlanRoomTags(targetCanvas, targetProjection, objects);
    }
    drawPlanOpeningTags(targetCanvas, targetProjection, objects);
    if (displayStyle == RenderSceneDisplayStyle.solid) {
      drawRoofSlopeLines(targetCanvas, targetProjection, objects);
    }
    if (showObjectLabels) {
      drawLabels(targetCanvas, targetProjection, objects);
    }
  }

  static final Expando<Map<String, RenderSceneObject>> _objectByIdCache =
      Expando<Map<String, RenderSceneObject>>('planObjectById');

  Map<String, RenderSceneObject> _objectIndexForScene(RenderScene target) {
    final cached = _objectByIdCache[target];
    if (cached != null) return cached;
    final map = <String, RenderSceneObject>{};
    for (final obj in target.objects) {
      final id = obj.elementId?.toString();
      if (id != null) {
        map[id] = obj;
      }
    }
    _objectByIdCache[target] = map;
    return map;
  }

  void _drawPlanSelectionHighlights(
    Canvas canvas,
    RenderSceneProjection projection,
  ) {
    final targetIds = <String>{
      ...selectedElementIds,
      if (activeElementId != null) activeElementId!,
      if (highlightedElementId != null) highlightedElementId!,
    };
    if (targetIds.isEmpty) return;

    final haloPaint = Paint()
      ..color = const Color(0x552563EB)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6.0
      ..strokeJoin = StrokeJoin.round;
    final strokePaint = Paint()
      ..color = const Color(0xFF2563EB)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.6
      ..strokeJoin = StrokeJoin.round;
    final fillPaint = Paint()
      ..color = const Color(0x2A2563EB)
      ..style = PaintingStyle.fill;

    final byId = _objectIndexForScene(scene);
    for (final id in targetIds) {
      final object = byId[id];
      if (object == null) continue;
      if (selectedLevelId != null &&
          object.levelId != null &&
          object.levelId != selectedLevelId) {
        continue;
      }
      if (visibleKinds.isNotEmpty && !visibleKinds.contains(object.kindKey)) {
        continue;
      }
      if (!object.bounds.isFinite) continue;

      if (object.kindKey == 'wall') {
        final geom = resolveWallPlanGeometry(object);
        if (geom != null && geom.corners.length >= 3) {
          final path = Path();
          final first = projection.project(geom.corners.first).screen;
          path.moveTo(first.dx, first.dy);
          for (final pt in geom.corners.skip(1)) {
            final p = projection.project(pt).screen;
            path.lineTo(p.dx, p.dy);
          }
          path.close();
          canvas.drawPath(path, fillPaint);
          canvas.drawPath(path, haloPaint);
          canvas.drawPath(path, strokePaint);
          continue;
        }
      }

      if (object.kindKey == 'floor' ||
          object.kindKey == 'slab' ||
          object.kindKey == 'ceiling' ||
          object.kindKey == 'roof') {
        final footprintPath = projectedSurfacePath(object, projection);
        if (!footprintPath.getBounds().isEmpty) {
          canvas.drawPath(footprintPath, fillPaint);
          canvas.drawPath(footprintPath, haloPaint);
          canvas.drawPath(footprintPath, strokePaint);
          continue;
        }
      }

      final proxyPath = buildCadProxyPlanPath(object, projection);
      if (proxyPath != null && !proxyPath.getBounds().isEmpty) {
        canvas.drawPath(proxyPath, haloPaint);
        canvas.drawPath(proxyPath, strokePaint);
        continue;
      }

      final pMin = projection.project(object.bounds.min).screen;
      final pMax = projection.project(object.bounds.max).screen;
      final rect = Rect.fromPoints(pMin, pMax).inflate(4.5);
      final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(4));
      canvas.drawRRect(rrect, fillPaint);
      canvas.drawRRect(rrect, haloPaint);
      canvas.drawRRect(rrect, strokePaint);
    }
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
        oldDelegate.draftCamera != draftCamera ||
        oldDelegate.draftStair != draftStair ||
        oldDelegate.draftWallThicknessMeters != draftWallThicknessMeters ||
        oldDelegate.draftWallHeightMeters != draftWallHeightMeters ||
        oldDelegate.draftWallEditElementId != draftWallEditElementId ||
        oldDelegate.showObjectLabels != showObjectLabels ||
        oldDelegate.shadowsEnabled != shadowsEnabled ||
        oldDelegate.settings.sunAzimuthDegrees != settings.sunAzimuthDegrees ||
        oldDelegate.settings.sunAltitudeDegrees != settings.sunAltitudeDegrees ||
        oldDelegate.settings.shadowIntensity != settings.shadowIntensity ||
        oldDelegate.showReferenceGrid != showReferenceGrid ||
        oldDelegate.scaleDenominator != scaleDenominator ||
        oldDelegate.styleRegistry != styleRegistry;
  }
}
