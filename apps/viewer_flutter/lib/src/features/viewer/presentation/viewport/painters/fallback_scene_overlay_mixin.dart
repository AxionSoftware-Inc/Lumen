import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../../app/settings/app_settings_model.dart';
import '../../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../../core/domain/units/project_unit_settings.dart';
import '../../../../../plugins/object_pattern_style/object_pattern_style_plugin.dart';
import '../../../../annotations/domain/annotative_scale.dart';
import '../../../../authoring/application/geometry/wall_authoring_geometry.dart';
import '../../../../authoring/application/scene/render_scene_editor.dart';
import '../../../../elements/domain/types/opening_type_catalog.dart';
import '../../../../families/application/representation/family_plan_symbol.dart';
import '../../../../families/domain/document/family_document.dart';
import '../../../../families/presentation/runtime/family_runtime_scene_cache.dart';
import '../render_scene_level_overlay.dart';
import '../render_scene_native_overlay_painter.dart';
import '../render_scene_viewport_planar.dart';
import '../render_scene_viewport_projection.dart';
import '../render_scene_viewport_types.dart';
import '../room_plan_renderer.dart';
import '../underlay_image_cache.dart';
import 'viewport_painter_models.dart';


mixin FallbackSceneOverlayMixin {
  RenderScene get scene;
  Set<String> get selectedElementIds;
  String? get activeElementId;
  int? get selectedLevelId;
  String? get highlightedElementId;
  RenderSceneProjectionMode get projectionMode;
  RenderSceneInteractionMode get interactionMode;
  RenderSceneOrbitProjectionStyle get orbitProjectionStyle;
  RenderSceneDisplayStyle get displayStyle;
  RenderSceneViewportTheme get viewportTheme;
  ObjectStyleRegistry? get effectiveStyleRegistry;
  ProjectUnitSettings get units;
  RenderSceneOpeningDraft? get draftOpening;
  RenderSceneSurfaceDraft? get draftSurface;
  RenderSceneObjectMoveDraft? get draftObjectMove;
  RenderScenePoint? get draftWallStart;
  RenderScenePoint? get draftWallEnd;
  RenderSceneWallArcDraft? get draftWallArc;
  double get draftWallThicknessMeters;
  double get draftWallHeightMeters;
  int? get draftWallEditElementId;

  void drawDraftOverlay(Canvas canvas, RenderSceneProjection projection) {
    final objectMove = draftObjectMove;
    if (objectMove != null) {
      _drawObjectMovePreview(canvas, projection, objectMove);
    }
    final wallStart = draftWallStart;
    final wallEnd = draftWallEnd;
    final opening = draftOpening;
    final surface = draftSurface;

    NativeDraftOverlayPainter.paintDraftWallArc(
      canvas,
      projection,
      projectionMode: projectionMode,
      draftWallArc: draftWallArc,
    );

    if (interactionMode == RenderSceneInteractionMode.addStair &&
        wallStart != null &&
        wallEnd != null) {
      _paintDraftStair(canvas, projection, wallStart, wallEnd);
      return;
    }

    if (wallStart != null && wallEnd != null) {
      final wallLength = wallStart.distanceTo(wallEnd);
      if (wallLength > 1e-6 && projectionMode.supportsPlanFootprintEditing) {
        // Filled wall draft is intentionally plan-only. Elevation views reuse the
        // same planar projection pipeline, but wall creation preview there is a
        // line/elevation workflow rather than a thick footprint preview.
        final draftTriangles = _draftWallTriangles(wallStart, wallEnd);
        for (final triangle in draftTriangles) {
          final a = projection.project(triangle[0]).screen;
          final b = projection.project(triangle[1]).screen;
          final c = projection.project(triangle[2]).screen;
          final path = Path()
            ..moveTo(a.dx, a.dy)
            ..lineTo(b.dx, b.dy)
            ..lineTo(c.dx, c.dy)
            ..close();
          canvas.drawPath(
            path,
            Paint()
              ..style = PaintingStyle.fill
              ..color = const Color(0xFFEF4444).withValues(alpha: 0.18),
          );
          canvas.drawPath(
            path,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.2
              ..color = const Color(0xFFDC2626).withValues(alpha: 0.9),
          );
        }
      }

      final a = projection.project(wallStart).screen;
      final b = projection.project(wallEnd).screen;
      canvas.drawLine(
        a,
        b,
        Paint()
          ..color = const Color(0xFFB91C1C)
          ..strokeWidth = 1.8
          ..style = PaintingStyle.stroke,
      );
      canvas.drawCircle(a, 5, Paint()..color = const Color(0xFFEF4444));
      canvas.drawCircle(b, 5, Paint()..color = const Color(0xFFEF4444));
      NativeDraftOverlayPainter.paintWallLengthLabel(
        canvas,
        Offset((a.dx + b.dx) * 0.5, (a.dy + b.dy) * 0.5),
        WallAuthoringGeometry.formatWallLengthMeters(wallLength, units: units),
      );
      if (projectionMode == RenderSceneProjectionMode.topDown &&
          (interactionMode == RenderSceneInteractionMode.addWall ||
              draftWallEditElementId != null)) {
        NativeDraftOverlayPainter.paintDraftWallAngle(
          canvas,
          projection,
          wallStart,
          wallEnd,
          scene: scene,
          excludeWallId: draftWallEditElementId,
          levelId: selectedLevelId,
        );
      }
    }

    if (surface != null) {
      NativeDraftOverlayPainter.paintDraftSurface(
        canvas,
        projection,
        surface,
        nativePalette: false,
      );
    }

    if (opening == null || opening.hostWallId == null) {
      return;
    }

    final host = scene.objectById(opening.hostWallId);
    if (host == null) {
      return;
    }

    final hostStart = RenderSceneEditor.wallStartPoint(host);
    final hostEnd = RenderSceneEditor.wallEndPoint(host);
    final wallThickness = RenderSceneEditor.wallThickness(host);
    if (hostStart == null || hostEnd == null || wallThickness == null) {
      return;
    }

    final curved = host.metadata['curve_kind'] == 'arc' ||
        RenderSceneEditor.wallCenterlinePoints(host).length > 2;
    final RenderScenePoint center;
    final RenderScenePoint axisUnit;
    if (curved) {
      final curvePt =
          RenderSceneEditor.wallPointAtOffset(host, opening.offsetMeters);
      final curveTan =
          RenderSceneEditor.wallTangentAtOffset(host, opening.offsetMeters);
      center = curvePt ?? (hostStart + (hostEnd - hostStart).scale(0.5));
      final chord = hostEnd - hostStart;
      final chordLen = hostStart.distanceTo(hostEnd);
      axisUnit = curveTan ??
          (chordLen > 1e-9
              ? chord.scale(1.0 / chordLen)
              : const RenderScenePoint(x: 1, y: 0, z: 0));
    } else {
      final axis = hostEnd - hostStart;
      final axisLength = hostStart.distanceTo(hostEnd);
      if (axisLength <= 1e-9) {
        return;
      }
      axisUnit = axis.scale(1.0 / axisLength);
      center = hostStart + axisUnit.scale(opening.offsetMeters);
    }
    final normal = RenderScenePoint(x: -axisUnit.y, y: axisUnit.x, z: 0);
    final halfWidth = opening.widthMeters * 0.5;
    final startPoint = center - axisUnit.scale(halfWidth);
    final endPoint = center + axisUnit.scale(halfWidth);
    final halfThickness = wallThickness * 0.5;
    final lowerZ = hostStart.z + opening.sillHeightMeters;
    final upperZ = lowerZ + opening.heightMeters;

    final corners = <RenderScenePoint>[
      RenderScenePoint(
        x: startPoint.x + normal.x * halfThickness,
        y: startPoint.y + normal.y * halfThickness,
        z: lowerZ,
      ),
      RenderScenePoint(
        x: endPoint.x + normal.x * halfThickness,
        y: endPoint.y + normal.y * halfThickness,
        z: lowerZ,
      ),
      RenderScenePoint(
        x: endPoint.x - normal.x * halfThickness,
        y: endPoint.y - normal.y * halfThickness,
        z: lowerZ,
      ),
      RenderScenePoint(
        x: startPoint.x - normal.x * halfThickness,
        y: startPoint.y - normal.y * halfThickness,
        z: lowerZ,
      ),
      RenderScenePoint(
        x: startPoint.x + normal.x * halfThickness,
        y: startPoint.y + normal.y * halfThickness,
        z: upperZ,
      ),
      RenderScenePoint(
        x: endPoint.x + normal.x * halfThickness,
        y: endPoint.y + normal.y * halfThickness,
        z: upperZ,
      ),
      RenderScenePoint(
        x: endPoint.x - normal.x * halfThickness,
        y: endPoint.y - normal.y * halfThickness,
        z: upperZ,
      ),
      RenderScenePoint(
        x: startPoint.x - normal.x * halfThickness,
        y: startPoint.y - normal.y * halfThickness,
        z: upperZ,
      ),
    ];

    final projectedCorners = corners
        .map((point) => projection.project(point).screen)
        .toList(growable: false);
    final rect = Rect.fromPoints(projectedCorners.first, projectedCorners[2]);

    canvas.drawRect(
      rect,
      Paint()
        ..color = opening.valid
            ? const Color(0xFF22C55E).withValues(alpha: 0.24)
            : const Color(0xFFF59E0B).withValues(alpha: 0.28)
        ..style = PaintingStyle.fill,
    );
    canvas.drawRect(
      rect,
      Paint()
        ..color =
            opening.valid ? const Color(0xFF16A34A) : const Color(0xFFD97706)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );

    final messagePainter = TextPainter(
      text: TextSpan(
        text: opening.message,
        style: const TextStyle(
          color: Color(0xFF111827),
          fontSize: 10,
          fontWeight: FontWeight.w600,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 2,
    )..layout(maxWidth: 160);
    messagePainter.paint(canvas, rect.topLeft + const Offset(4, -18));
  }

  void _paintDraftStair(
    Canvas canvas,
    RenderSceneProjection projection,
    RenderScenePoint start,
    RenderScenePoint end,
  ) {
    final run = start.distanceTo(end);
    if (run < 1e-4) {
      final a = projection.project(start).screen;
      canvas.drawCircle(a, 6, Paint()..color = const Color(0xFF2563EB));
      return;
    }
    final width = draftWallThicknessMeters > 0.4
        ? draftWallThicknessMeters
        : 1.2;
    final halfWidth = width * 0.5;
    final ux = (end.x - start.x) / run;
    final uy = (end.y - start.y) / run;
    final nx = -uy;
    final ny = ux;

    final c1 = RenderScenePoint(x: start.x - nx * halfWidth, y: start.y - ny * halfWidth, z: start.z);
    final c2 = RenderScenePoint(x: start.x + nx * halfWidth, y: start.y + ny * halfWidth, z: start.z);
    final c3 = RenderScenePoint(x: end.x + nx * halfWidth, y: end.y + ny * halfWidth, z: end.z);
    final c4 = RenderScenePoint(x: end.x - nx * halfWidth, y: end.y - ny * halfWidth, z: end.z);

    final s1 = projection.project(c1).screen;
    final s2 = projection.project(c2).screen;
    final s3 = projection.project(c3).screen;
    final s4 = projection.project(c4).screen;

    final polyPath = Path()
      ..moveTo(s1.dx, s1.dy)
      ..lineTo(s2.dx, s2.dy)
      ..lineTo(s3.dx, s3.dy)
      ..lineTo(s4.dx, s4.dy)
      ..close();

    canvas.drawPath(
      polyPath,
      Paint()
        ..style = PaintingStyle.fill
        ..color = const Color(0xFF2563EB).withValues(alpha: 0.14),
    );
    canvas.drawPath(
      polyPath,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8
        ..color = const Color(0xFF2563EB),
    );

    final stepCount = math.max(1, (run / 0.28).round());
    final treadRun = run / stepCount;
    final treadPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..color = const Color(0xFF3B82F6);

    for (var i = 1; i < stepCount; i++) {
      final d = treadRun * i;
      final tx = start.x + ux * d;
      final ty = start.y + uy * d;
      final tLeft = projection.project(RenderScenePoint(x: tx - nx * halfWidth, y: ty - ny * halfWidth, z: start.z)).screen;
      final tRight = projection.project(RenderScenePoint(x: tx + nx * halfWidth, y: ty + ny * halfWidth, z: start.z)).screen;
      canvas.drawLine(tLeft, tRight, treadPaint);
    }

    final startScreen = projection.project(start).screen;
    final endScreen = projection.project(end).screen;
    canvas.drawLine(
      startScreen,
      endScreen,
      Paint()
        ..color = const Color(0xFF1D4ED8)
        ..strokeWidth = 1.6
        ..style = PaintingStyle.stroke,
    );
    canvas.drawCircle(
      startScreen,
      4.0,
      Paint()
        ..color = const Color(0xFF1D4ED8)
        ..style = PaintingStyle.fill,
    );

    final arrowDir = endScreen - startScreen;
    if (arrowDir.distance > 10.0) {
      final uA = arrowDir / arrowDir.distance;
      final nA = Offset(-uA.dy, uA.dx);
      final arrowPath = Path()
        ..moveTo(endScreen.dx, endScreen.dy)
        ..lineTo(endScreen.dx - uA.dx * 10.0 + nA.dx * 5.0, endScreen.dy - uA.dy * 10.0 + nA.dy * 5.0)
        ..lineTo(endScreen.dx - uA.dx * 10.0 - nA.dx * 5.0, endScreen.dy - uA.dy * 10.0 - nA.dy * 5.0)
        ..close();
      canvas.drawPath(
        arrowPath,
        Paint()
          ..color = const Color(0xFF1D4ED8)
          ..style = PaintingStyle.fill,
      );
    }

    final mid = Offset((startScreen.dx + endScreen.dx) * 0.5, (startScreen.dy + endScreen.dy) * 0.5);
    final labelText = '${WallAuthoringGeometry.formatWallLengthMeters(run, units: units)} · $stepCount pog\'ona';
    final textPainter = TextPainter(
      text: TextSpan(
        text: labelText,
        style: const TextStyle(
          color: Color(0xFF1E293B),
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();

    final pillRect = Rect.fromCenter(
      center: Offset(mid.dx, mid.dy - 16.0),
      width: textPainter.width + 14.0,
      height: textPainter.height + 6.0,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(pillRect, const Radius.circular(6.0)),
      Paint()..color = const Color(0xFFFFFFFF),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(pillRect, const Radius.circular(6.0)),
      Paint()
        ..color = const Color(0xFF2563EB)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0,
    );
    textPainter.paint(
      canvas,
      Offset(pillRect.left + 7.0, pillRect.top + 3.0),
    );
  }

  void _drawObjectMovePreview(
    Canvas canvas,
    RenderSceneProjection projection,
    RenderSceneObjectMoveDraft draft,
  ) {
    final object = draft.object;
    final delta = draft.delta;
    const color = Color(0xFF2563EB);
    final isPlan = projectionMode == RenderSceneProjectionMode.topDown;
    final svg = object.metadata['family_plan_svg'];
    if (isPlan &&
        (object.kindKey == 'column' || object.kindKey == 'proxy') &&
        svg is String &&
        svg.isNotEmpty) {
      final center = object.bounds.center;
      for (final symbol in FamilyPlanSymbolPath.parse(svg)) {
        final path = Path();
        for (final command in symbol.commands) {
          if (command.isClose) {
            path.close();
            continue;
          }
          final point = projection
              .project(
                RenderScenePoint(
                  x: center.x + command.x + delta.x,
                  y: center.y + command.y + delta.y,
                  z: object.bounds.min.z,
                ),
              )
              .screen;
          if (command.kind == 'M') {
            path.moveTo(point.dx, point.dy);
          } else {
            path.lineTo(point.dx, point.dy);
          }
        }
        canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.fill
            ..color = color.withValues(alpha: 0.16),
        );
        canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.0
            ..strokeJoin = StrokeJoin.round
            ..color = color,
        );
      }
      return;
    }

    final corners = <RenderScenePoint>[
      RenderScenePoint(
        x: object.bounds.min.x + delta.x,
        y: object.bounds.min.y + delta.y,
        z: object.bounds.min.z,
      ),
      RenderScenePoint(
        x: object.bounds.max.x + delta.x,
        y: object.bounds.min.y + delta.y,
        z: object.bounds.min.z,
      ),
      RenderScenePoint(
        x: object.bounds.max.x + delta.x,
        y: object.bounds.max.y + delta.y,
        z: object.bounds.min.z,
      ),
      RenderScenePoint(
        x: object.bounds.min.x + delta.x,
        y: object.bounds.max.y + delta.y,
        z: object.bounds.min.z,
      ),
    ].map((point) => projection.project(point).screen).toList(growable: false);
    if (corners.length < 4) return;
    final path = Path()..moveTo(corners.first.dx, corners.first.dy);
    for (final point in corners.skip(1)) {
      path.lineTo(point.dx, point.dy);
    }
    path.close();
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.fill
        ..color = color.withValues(alpha: 0.14),
    );
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..strokeJoin = StrokeJoin.round
        ..color = color,
    );
  }

  List<List<RenderScenePoint>> _draftWallTriangles(
    RenderScenePoint start,
    RenderScenePoint end,
  ) {
    final axis = end - start;
    final length = start.distanceTo(end);
    if (length <= 1e-6) {
      return const <List<RenderScenePoint>>[];
    }

    final axisUnit = axis.scale(1.0 / length);
    final normal = RenderScenePoint(x: -axisUnit.y, y: axisUnit.x, z: 0).scale(
      draftWallThicknessMeters * 0.5,
    );
    final lower0 = start + normal;
    final lower1 = end + normal;
    final lower2 = end - normal;
    final lower3 = start - normal;
    final upper0 =
        RenderScenePoint(x: lower0.x, y: lower0.y, z: draftWallHeightMeters);
    final upper1 =
        RenderScenePoint(x: lower1.x, y: lower1.y, z: draftWallHeightMeters);
    final upper2 =
        RenderScenePoint(x: lower2.x, y: lower2.y, z: draftWallHeightMeters);
    final upper3 =
        RenderScenePoint(x: lower3.x, y: lower3.y, z: draftWallHeightMeters);

    return <List<RenderScenePoint>>[
      <RenderScenePoint>[lower0, lower2, lower1],
      <RenderScenePoint>[lower0, lower3, lower2],
      <RenderScenePoint>[upper0, upper1, upper2],
      <RenderScenePoint>[upper0, upper2, upper3],
      <RenderScenePoint>[lower0, lower1, upper1],
      <RenderScenePoint>[lower0, upper1, upper0],
      <RenderScenePoint>[lower1, lower2, upper2],
      <RenderScenePoint>[lower1, upper2, upper1],
      <RenderScenePoint>[lower2, lower3, upper3],
      <RenderScenePoint>[lower2, upper3, upper2],
      <RenderScenePoint>[lower3, lower0, upper0],
      <RenderScenePoint>[lower3, upper0, upper3],
    ];
  }

  void drawLabels(
    Canvas canvas,
    RenderSceneProjection projection,
    List<RenderSceneObject> objects,
  ) {
    if (objects.length > 220) {
      return;
    }

    for (final object in objects) {
      final elementId = object.elementId?.toString();
      final isSelected =
          elementId != null && selectedElementIds.contains(elementId);
      final isHighlighted =
          elementId == highlightedElementId && highlightedElementId != null;
      if (!isSelected && !isHighlighted) {
        continue;
      }

      final anchor = projectionMode.useBoundsCenterLabelAnchor
          ? object.bounds.center
          : object.bounds.max;
      final projected = projection.project(anchor);
      final label = '${prettySceneKind(object.kind)} ${object.elementId ?? ''}';
      if (projectionMode.isElevation && !isSelected && !isHighlighted) {
        continue;
      }
      final painter = TextPainter(
        text: TextSpan(
          text: label,
          style: TextStyle(
            color: isSelected || isHighlighted
                ? const Color(0xFF111827)
                : const Color(0xFF374151),
            fontSize: isSelected || isHighlighted ? 11 : 9,
            fontWeight:
                isSelected || isHighlighted ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout(maxWidth: 160);
      painter.paint(canvas, projected.screen + const Offset(5, -16));
    }
  }

  void drawGrid(Canvas canvas, RenderSceneProjection projection) {
    if (!projectionMode.showGrid) {
      return;
    }
    final bounds = scene.bounds;
    final descriptor = projectionMode.planarDescriptor;
    final primaryExtent = descriptor != null
        ? math.max(descriptor.boundsWidth(bounds), 0.001)
        : math.max(bounds.width, 0.001);
    final secondaryExtent = descriptor != null
        ? math.max(descriptor.boundsHeight(bounds), 0.001)
        : math.max(bounds.depth, 0.001);
    final maxExtent = math.max(primaryExtent, secondaryExtent);

    final spacing = niceGridSpacing(maxExtent);

    final paint = Paint()
      ..color = (viewportTheme == RenderSceneViewportTheme.light
              ? const Color(0xFFD1D5DB)
              : const Color(0xFFCBD5E1))
          .withValues(
        alpha: viewportTheme == RenderSceneViewportTheme.light
            ? (projectionMode.isElevation ? 0.42 : 0.75)
            : (projectionMode.isElevation ? 0.18 : 0.28),
      )
      ..strokeWidth = 0.7;

    if (descriptor == null) {
      return;
    }

    final pTopLeft = projection.unprojectPlan(Offset.zero);
    final pBottomRight = projection.unprojectPlan(
      Offset(projection.canvasSize.width, projection.canvasSize.height),
    );

    double visMinH = double.negativeInfinity;
    double visMaxH = double.infinity;
    double visMinV = double.negativeInfinity;
    double visMaxV = double.infinity;

    if (pTopLeft != null && pBottomRight != null) {
      final h0 = descriptor.axisValue(pTopLeft, descriptor.horizontalAxis);
      final h1 = descriptor.axisValue(pBottomRight, descriptor.horizontalAxis);
      final v0 = descriptor.axisValue(pTopLeft, descriptor.verticalAxis);
      final v1 = descriptor.axisValue(pBottomRight, descriptor.verticalAxis);
      visMinH = math.min(h0, h1);
      visMaxH = math.max(h0, h1);
      visMinV = math.min(v0, v1);
      visMaxV = math.max(v0, v1);
    }

    final modelMinH = descriptor.minAxis(bounds, descriptor.horizontalAxis);
    final modelMaxH = descriptor.maxAxis(bounds, descriptor.horizontalAxis);
    final modelMinV = descriptor.minAxis(bounds, descriptor.verticalAxis);
    final modelMaxV = descriptor.maxAxis(bounds, descriptor.verticalAxis);

    final margin = spacing * 2.0;
    final clampedMinH = math.max(modelMinH, visMinH - margin);
    final clampedMaxH = math.min(modelMaxH, visMaxH + margin);
    final clampedMinV = math.max(modelMinV, visMinV - margin);
    final clampedMaxV = math.min(modelMaxV, visMaxV + margin);

    if (clampedMinH > clampedMaxH || clampedMinV > clampedMaxV) {
      return;
    }

    final minHorizontal =
        (clampedMinH / spacing).floor() * spacing;
    final maxHorizontal =
        (clampedMaxH / spacing).ceil() * spacing;
    final minVertical =
        (clampedMinV / spacing).floor() * spacing;
    final maxVertical =
        (clampedMaxV / spacing).ceil() * spacing;

    for (var h = minHorizontal; h <= maxHorizontal; h += spacing) {
      final a = projection.project(
        descriptor.pointOnPlane(
          bounds: bounds,
          horizontalValue: h,
          verticalValue: minVertical,
        ),
      );
      final b = projection.project(
        descriptor.pointOnPlane(
          bounds: bounds,
          horizontalValue: h,
          verticalValue: maxVertical,
        ),
      );
      canvas.drawLine(a.screen, b.screen, paint);
    }
    for (var v = minVertical; v <= maxVertical; v += spacing) {
      final a = projection.project(
        descriptor.pointOnPlane(
          bounds: bounds,
          horizontalValue: minHorizontal,
          verticalValue: v,
        ),
      );
      final b = projection.project(
        descriptor.pointOnPlane(
          bounds: bounds,
          horizontalValue: maxHorizontal,
          verticalValue: v,
        ),
      );
      canvas.drawLine(a.screen, b.screen, paint);
    }
  }

  void drawSelectedWallHandles(
    Canvas canvas,
    RenderSceneProjection projection,
  ) {
    NativeDraftOverlayPainter.paintSelectedWallHandles(
      canvas,
      projection,
      scene: scene,
      projectionMode: projectionMode,
      activeElementId: activeElementId,
      draftWallArc: draftWallArc,
      radius: 6.5,
    );
    NativeDraftOverlayPainter.paintSelectedWallDimensions(
      canvas,
      projection,
      scene: scene,
      projectionMode: projectionMode,
      activeElementId: activeElementId,
      units: units,
    );
  }

  void drawActiveObjectGizmo(
    Canvas canvas,
    RenderSceneProjection projection,
  ) {
    final id = activeElementId;
    if (id == null || projectionMode == RenderSceneProjectionMode.topDown) {
      return;
    }
    final object = scene.objectByStableId(id);
    if (object == null) {
      return;
    }
    final center = projection.project(object.bounds.center).screen;
    const radius = 10.0;
    final halo = Paint()
      ..style = PaintingStyle.fill
      ..color = const Color(0x332563EB);
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..color = const Color(0xFF2563EB);
    canvas.drawCircle(center, radius, halo);
    canvas.drawCircle(center, radius, stroke);
    canvas.drawLine(
        center + const Offset(-16, 0), center + const Offset(16, 0), stroke);
    canvas.drawLine(
        center + const Offset(0, -16), center + const Offset(0, 16), stroke);
  }

  void drawAxes(Canvas canvas, RenderSceneProjection projection) {
    if (!projectionMode.showAxes) {
      return;
    }
    final origin = projection.project(const RenderScenePoint(x: 0, y: 0, z: 0));
    final xAxis = projection.project(const RenderScenePoint(x: 1, y: 0, z: 0));
    final yAxis = projection.project(const RenderScenePoint(x: 0, y: 1, z: 0));
    final zAxis = projection.project(const RenderScenePoint(x: 0, y: 0, z: 1));

    canvas.drawLine(
      origin.screen,
      xAxis.screen,
      Paint()
        ..color = const Color(0xFFDC2626)
        ..strokeWidth = 2,
    );
    canvas.drawLine(
      origin.screen,
      yAxis.screen,
      Paint()
        ..color = const Color(0xFF16A34A)
        ..strokeWidth = 2,
    );
    canvas.drawLine(
      origin.screen,
      zAxis.screen,
      Paint()
        ..color = const Color(0xFF2563EB)
        ..strokeWidth = 2,
    );
  }

  void drawLevels(Canvas canvas, RenderSceneProjection projection) {
    paintLevelOverlayEntries(
      canvas: canvas,
      scene: scene,
      projectionMode: projectionMode,
      projection: projection,
      selectedLevelId: selectedLevelId,
      units: units,
    );
  }

  double niceGridSpacing(double maxExtent) {
    if (maxExtent <= 10) return 1;
    if (maxExtent <= 30) return 2;
    if (maxExtent <= 80) return 5;
    if (maxExtent <= 180) return 10;
    if (maxExtent <= 400) return 20;
    return 50;
  }

  Color materialColor(String value) {
    final normalized = value.trim().replaceFirst('#', '');
    final parsed = int.tryParse(normalized, radix: 16);
    if (parsed == null) return const Color(0xFFB0B7C3);
    if (normalized.length == 6) return Color(0xFF000000 | parsed);
    if (normalized.length == 8) return Color(parsed);
    return const Color(0xFFB0B7C3);
  }

  Color floorSurfaceColor(RenderSceneObject object) {
    final custom = effectiveStyleRegistry?.getEffectiveStyle(
      elementId: object.elementId?.toString(),
      kindKey: object.kindKey,
    );
    if (custom?.fillColor != null) {
      return custom!.fillColor!;
    }
    final value = (object.metadata['floor_type'] ??
            object.metadata['floor_type_name'] ??
            object.materialCategory)
        .toString()
        .toLowerCase();
    if (value.contains('asphalt') || value.contains('bitumen')) {
      return const Color(0xFF4B5563);
    }
    if (value.contains('wood') ||
        value.contains('timber') ||
        value.contains('laminate') ||
        value.contains('parquet')) {
      return const Color(0xFFB77945);
    }
    if (value.contains('concrete') || value.contains('cement')) {
      return const Color(0xFF9CA3AF);
    }
    if (value.contains('grass') ||
        value.contains('lawn') ||
        value.contains('landscape')) {
      return const Color(0xFF6F9B62);
    }
    if (value.contains('paving') ||
        value.contains('walkway') ||
        value.contains('sidewalk') ||
        value.contains('paver')) {
      return const Color(0xFFB8B2A6);
    }
    return const Color(0xFFD1BFA3);
  }

  Color kindColor(String kind) {
    switch (kind) {
      case 'wall':
        return const Color(0xFF9CA3AF);
      case 'door':
        return const Color(0xFF2563EB);
      case 'window':
        return const Color(0xFF0284C7);
      case 'slab':
      case 'floor':
        return const Color(0xFFE2D6B5);
      case 'ceiling':
        return const Color(0xFFE7EEF6);
      case 'roof':
        return const Color(0xFFD6C1A3);
      case 'column':
        return const Color(0xFFE7E5E4);
      case 'beam':
        return const Color(0xFFD6D3D1);
      case 'stair':
        return const Color(0xFFE9D5FF);
      case 'room':
        return const Color(0xFFD1FAE5);
      default:
        return const Color(0xFFE2E8F0);
    }
  }
}
