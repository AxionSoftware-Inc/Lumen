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


mixin PlanSceneMixin {
  RenderScene get scene;
  Set<String> get selectedElementIds;
  String? get highlightedElementId;
  int? get selectedLevelId;
  RenderSceneDisplayStyle get displayStyle;
  ObjectStyleRegistry? get effectiveStyleRegistry;
  Color materialColor(String value);
  Color floorSurfaceColor(RenderSceneObject object);
  RenderSceneObjectMoveDraft? get draftObjectMove;
  ProjectUnitSettings get units;
  ViewerAppSettings get settings;
  RenderSceneInteractionMode get interactionMode;
  RenderSceneSurfaceDraft? get draftSurface;
  RenderSceneSection? get draftSection;
  bool get shadowsEnabled;
  int get scaleDenominator;


  List<RenderScenePoint> _authoritativeWallFootprint(
    RenderSceneObject wall,
  ) {
    final cached = authoritativeWallFootprintCache[wall];
    if (cached != null) return cached;

    final raw =
        wall.metadata['profile_corners'] ?? wall.metadata['profileCorners'];
    if (raw is List) {
      final points = raw
          .map(RenderScenePoint.fromJson)
          .whereType<RenderScenePoint>()
          .where((point) => point.x.isFinite && point.y.isFinite)
          .toList(growable: false);
      if (points.length >= 3) {
        authoritativeWallFootprintCache[wall] = points;
        return points;
      }
    }
    if (raw is String && raw.trim().isNotEmpty) {
      final points = raw
          .split(';')
          .map((token) {
            final coordinates = token.split(',');
            if (coordinates.length != 2) return null;
            final x = double.tryParse(coordinates[0].trim());
            final y = double.tryParse(coordinates[1].trim());
            if (x == null || y == null || !x.isFinite || !y.isFinite) {
              return null;
            }
            return RenderScenePoint(x: x, y: y, z: 0.0);
          })
          .whereType<RenderScenePoint>()
          .toList(growable: false);
      if (points.length >= 3) {
        authoritativeWallFootprintCache[wall] = points;
        return points;
      }
    }
    const empty = <RenderScenePoint>[];
    authoritativeWallFootprintCache[wall] = empty;
    return empty;
  }



  CachedWallPlanGeometry? resolveWallPlanGeometry(RenderSceneObject wall) {
    final cached = wallPlanGeometryCache[wall];
    if (cached != null) return cached;

    final start = RenderSceneEditor.wallStartPoint(wall);
    final end = RenderSceneEditor.wallEndPoint(wall);
    final thickness = RenderSceneEditor.wallThickness(wall);
    if (start == null || end == null || thickness == null) return null;
    final centerline = RenderSceneEditor.wallCenterlinePoints(wall);
    if (centerline.length < 2) return null;
    final axis = end - start;
    var length = 0.0;
    for (var index = 0; index + 1 < centerline.length; index += 1) {
      length += (centerline[index + 1] - centerline[index])
          .distanceTo(RenderScenePoint.zero());
    }
    if (length <= 1e-8) {
      length = axis.distanceTo(RenderScenePoint.zero());
    }
    if (length <= 1e-8) return null;

    final half = thickness * 0.5;
    final authoritativeCorners = _authoritativeWallFootprint(wall);
    final curved =
        wall.metadata['curve_kind'] == 'arc' || centerline.length > 2;
    final corners = <RenderScenePoint>[];
    if (authoritativeCorners.length >= 3) {
      // The core has already resolved curved/straight mixed caps and tees.
      // Use that same polygon in the fallback painter so a renderer switch
      // cannot reintroduce a chord, a raw rectangle or a different join.
      corners.addAll(authoritativeCorners);
    } else if (curved) {
      final outside = <RenderScenePoint>[];
      final inside = <RenderScenePoint>[];
      for (var index = 0; index < centerline.length; index += 1) {
        final previous =
            index == 0 ? centerline[index] : centerline[index - 1];
        final next = index == centerline.length - 1
            ? centerline[index]
            : centerline[index + 1];
        final tangent = next - previous;
        final tangentLength = tangent.distanceTo(RenderScenePoint.zero());
        if (tangentLength <= 1e-8) continue;
        final normal = RenderScenePoint(
          x: -tangent.y / tangentLength * half,
          y: tangent.x / tangentLength * half,
          z: 0,
        );
        outside.add(centerline[index] + normal);
        inside.add(centerline[index] - normal);
      }
      if (outside.length < 2 || inside.length != outside.length) return null;
      corners.addAll(outside);
      corners.addAll(inside.reversed);
    } else {
      final normal = RenderScenePoint(
        x: -axis.y / length * half,
        y: axis.x / length * half,
        z: 0,
      );
      corners.addAll(<RenderScenePoint>[
        start + normal,
        end + normal,
        end - normal,
        start - normal,
      ]);
    }

    final profile = _parseLayerProfile(wall.metadata['layer_profile']);

    final layerBands = <(PlanLayerBandKey, List<RenderScenePoint>)>[];
    if (settings.wallCutPattern == 'layers' && !curved && profile.isNotEmpty) {
      final profileThickness = profile.fold<double>(
        0.0,
        (sum, layer) => sum + layer.thicknessMeters,
      );
      if (profileThickness > 1e-8) {
        final normalUnit = RenderScenePoint(
          x: -axis.y / length,
          y: axis.x / length,
          z: 0,
        );
        var offset = -half;
        for (var layerIndex = 0; layerIndex < profile.length; layerIndex += 1) {
          final layer = profile[layerIndex];
          final previousOffset = offset;
          offset +=
              (layer.thicknessMeters / profileThickness) * thickness;
          final layerStart = start +
              RenderScenePoint(
                x: normalUnit.x * previousOffset,
                y: normalUnit.y * previousOffset,
                z: 0,
              );
          final layerEnd = end +
              RenderScenePoint(
                x: normalUnit.x * previousOffset,
                y: normalUnit.y * previousOffset,
                z: 0,
              );
          final nextStart = start +
              RenderScenePoint(
                x: normalUnit.x * offset,
                y: normalUnit.y * offset,
                z: 0,
              );
          final nextEnd = end +
              RenderScenePoint(
                x: normalUnit.x * offset,
                y: normalUnit.y * offset,
                z: 0,
              );
          final key = PlanLayerBandKey(
            materialId: layer.materialId,
            layerIndex: layerIndex,
            layerCount: profile.length,
          );
          layerBands.add((
            key,
            <RenderScenePoint>[layerStart, layerEnd, nextEnd, nextStart],
          ));
        }
      }
    }

    final sideLines = <(RenderScenePoint, RenderScenePoint)>[];
    if (!curved) {
      final axisUnit = axis.scale(1.0 / length);
      final normalUnit = RenderScenePoint(
        x: -axisUnit.y,
        y: axisUnit.x,
        z: 0,
      );
      final endInset = math.min(
        length * 0.08,
        math.max(thickness * 1.25, 0.08),
      );
      if (length > endInset * 2.0) {
        for (final side in <double>[-1.0, 1.0]) {
          final edgeStart = start +
              normalUnit.scale(thickness * 0.5 * side) +
              axisUnit.scale(endInset);
          final edgeEnd = end +
              normalUnit.scale(thickness * 0.5 * side) -
              axisUnit.scale(endInset);
          sideLines.add((edgeStart, edgeEnd));
        }
      }
    }

    final result = CachedWallPlanGeometry(
      start: start,
      end: end,
      axis: axis,
      length: length,
      thickness: thickness,
      curved: curved,
      corners: corners,
      profile: profile,
      sideLines: sideLines,
      layerBands: layerBands,
    );
    wallPlanGeometryCache[wall] = result;
    return result;
  }

  void drawPlanWallFootprints(
    Canvas canvas,
    RenderSceneProjection projection,
    Iterable<RenderSceneObject> objects,
  ) {
    final footprints = <PlanWallFootprint>[];
    for (final wall in objects) {
      if (wall.kindKey != 'wall') continue;
      if (selectedLevelId != null &&
          wall.levelId != null &&
          wall.levelId != selectedLevelId) {
        continue;
      }
      final geom = resolveWallPlanGeometry(wall);
      if (geom == null || geom.corners.isEmpty) continue;

      final screen = geom.corners
          .map((point) => projection.project(point).screen)
          .toList(growable: false);
      if (screen.isEmpty) continue;

      final id = wall.elementId?.toString();
      final selected = id != null && selectedElementIds.contains(id);
      final highlighted = id != null && id == highlightedElementId;
      final path = Path()..moveTo(screen.first.dx, screen.first.dy);
      for (final point in screen.skip(1)) {
        path.lineTo(point.dx, point.dy);
      }
      path.close();
      footprints.add(
        PlanWallFootprint(
          path: path,
          geometry: geom,
          selected: selected,
          highlighted: highlighted,
          elementId: id,
          wall: wall,
        ),
      );
    }
    if (footprints.isEmpty) return;

    // A floor plan is one horizontal cut through the wall network, not a
    // stack of independent wall rectangles. Unioning the cut footprints
    // removes doubled outlines, square end caps and protruding corners at
    // miter, tee and cross joins while preserving the semantic wall objects
    // used for picking and editing.
    final joinedWallPath = _unionPaths(
      footprints.map((footprint) => footprint.path),
    );

    // Revit-style 2D floor plan directional ambient shadows:
    // When shadows are enabled in floor plans, cut walls cast crisp directional
    // shadows (Azimuth 135 deg: Top-Left to Bottom-Right) onto floors and ground.
    if (shadowsEnabled && displayStyle != RenderSceneDisplayStyle.wireframe) {
      final zoom = projection.planCamera.zoom;
      final shadowOffset = (zoom * 0.22).clamp(3.0, 14.0);

      // Single hardware-accelerated pass without expensive offscreen Gaussian blur buffers
      canvas.save();
      canvas.translate(shadowOffset, shadowOffset);
      canvas.drawPath(
        joinedWallPath,
        Paint()
          ..style = PaintingStyle.fill
          ..color = const Color(0x22000000),
      );
      canvas.restore();

      // Solid background underlay prevents shadow from darkening wall interior
      canvas.drawPath(
        joinedWallPath,
        Paint()
          ..style = PaintingStyle.fill
          ..color = const Color(0xFFFFFFFF),
      );
    }

    const wallColor = Color(0xFF334155);
    final wallFillAlpha =
        displayStyle == RenderSceneDisplayStyle.solid ? 1.0 : 0.28;
    canvas.drawPath(
      joinedWallPath,
      Paint()
        ..style = PaintingStyle.fill
        ..color = wallColor.withValues(alpha: wallFillAlpha),
    );

    if (settings.wallCutPattern == 'diagonal') {
      canvas.save();
      canvas.clipPath(joinedWallPath);
      drawHatchPattern(
        canvas,
        joinedWallPath,
        joinedWallPath.getBounds(),
        1,
        wallColor.withValues(alpha: 0.35),
      );
      canvas.restore();
    }

    // Render individual wall custom styles (material color and hatch patterns)
    for (final footprint in footprints) {
      var style = effectiveStyleRegistry?.getEffectiveStyle(
        elementId: footprint.elementId,
        kindKey: 'wall',
      );
      if (style == null || (!style.hasPattern && style.fillColor == null)) {
        final patternName = footprint.wall?.metadata['pattern_type']?.toString();
        if (patternName != null && patternName.isNotEmpty) {
          final patternType = ArchitecturalPatternType.values.where(
            (p) => p.name.toLowerCase() == patternName.toLowerCase(),
          ).firstOrNull;
          if (patternType != null && patternType != ArchitecturalPatternType.none) {
            final colorHex = footprint.wall?.metadata['material_color']?.toString();
            Color? matColor;
            if (colorHex != null && colorHex.startsWith('#')) {
              final hex = colorHex.replaceAll('#', '');
              final val = int.tryParse(hex, radix: 16);
              if (val != null) matColor = Color(hex.length <= 6 ? (0xFF000000 | val) : val);
            }
            style = ObjectPatternStyle(
              fillColor: matColor,
              patternType: patternType,
            );
          }
        }
      }
      if (style != null && (style.fillColor != null || style.hasPattern)) {
        final wallMin = footprint.wall?.bounds.min;
        final anchor = wallMin != null
            ? projection.project(RenderScenePoint(x: wallMin.x, y: wallMin.y, z: 0.0)).screen
            : footprint.path.getBounds().topLeft;
        const ArchitecturalPatternRasterizer().drawStyledSurface(
          canvas: canvas,
          path: footprint.path,
          style: style,
          zoomFactor: (projection.planCamera.zoom / 40.0).clamp(0.3, 4.0),
          anchor: anchor,
        );
      }
    }

    // Keep assembly geometry semantic and lightweight. Layer strips from
    // touching walls are unioned before paint, so their hatches continue
    // through corners instead of drawing a rectangular cap for every wall.
    // Skip expensive multi-pass layer hatch fills unless zoomed in close enough (> 16px screen thickness)
    final zoom = projection.planCamera.zoom;
    if (settings.wallCutPattern == 'layers' && footprints.length <= 1500) {
      final layerBands = <PlanLayerBandKey, List<Path>>{};
      for (final footprint in footprints) {
        if (footprint.elementId != null &&
            ((effectiveStyleRegistry?.hasCustomStyle(footprint.elementId!) ?? false) ||
                footprint.wall?.metadata['pattern_type'] != null)) {
          continue; // Don't overwrite the custom material pattern with default layer hatch
        }
        final geom = footprint.geometry;
        if (geom.curved || geom.layerBands.isEmpty) continue;
        if (geom.thickness * zoom < 16.0) continue;

        for (final band in geom.layerBands) {
          final pts = band.$2;
          final p0 = projection.project(pts[0]).screen;
          final p1 = projection.project(pts[1]).screen;
          final p2 = projection.project(pts[2]).screen;
          final p3 = projection.project(pts[3]).screen;
          final layerPath = Path()
            ..moveTo(p0.dx, p0.dy)
            ..lineTo(p1.dx, p1.dy)
            ..lineTo(p2.dx, p2.dy)
            ..lineTo(p3.dx, p3.dy)
            ..close();
          layerBands.putIfAbsent(band.$1, () => <Path>[]).add(layerPath);
        }
      }

      if (layerBands.isNotEmpty) {
        final orderedBands = layerBands.entries.toList(growable: false)
          ..sort((a, b) => a.key.layerIndex.compareTo(b.key.layerIndex));
        for (final entry in orderedBands) {
          final bandPath = _unionPaths(entry.value);
          final layerColor =
              materialColorForId(entry.key.materialId) ?? wallColor;
          canvas.save();
          canvas.clipPath(joinedWallPath);
          canvas.drawPath(
            bandPath,
            Paint()
              ..style = PaintingStyle.fill
              ..color = layerColor.withValues(alpha: 0.34),
          );
          drawHatchPattern(
            canvas,
            bandPath,
            bandPath.getBounds(),
            entry.key.layerIndex,
            layerColor.withValues(alpha: 0.34),
          );
          canvas.drawPath(
            bandPath,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 0.85
              ..strokeJoin = StrokeJoin.miter
              ..color = wallColor.withValues(alpha: 0.55),
          );
          canvas.restore();
        }
      }
    }

    // In Revit-style architectural floor plans, joined walls of the same network
    // form a continuous, seamless solid with clean outer and inner contours.
    // We intentionally do not draw cut-off side lines or artificial junction seam
    // lines across joined corners and T-intersections, allowing joinedWallPath to
    // render as one unified, monolithic architectural cut.

    // The network gets exactly one architectural cut outline. Selection is a
    // separate transient overlay and never reintroduces per-wall normal
    // outlines at unselected joins.
    canvas.drawPath(
      joinedWallPath,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = settings.thinLines ? 1.0 : 1.6
        ..strokeJoin = StrokeJoin.miter
        ..color = wallColor,
    );
    for (final footprint in footprints) {
      if (!footprint.selected && !footprint.highlighted) continue;
      final color = footprint.selected
          ? const Color(0xFF2563EB)
          : const Color(0xFFDC2626);
      canvas.drawPath(
        footprint.path,
        Paint()
          ..style = PaintingStyle.fill
          ..color = color.withValues(alpha: 0.22),
      );
      canvas.drawPath(
        footprint.path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.4
          ..strokeJoin = StrokeJoin.miter
          ..color = color,
      );
    }
  }

  CachedOpeningPlanGeometry? resolveOpeningPlanGeometry(
    RenderSceneObject opening,
    RenderSceneObject host,
  ) {
    final cached = openingPlanGeometryCache[opening];
    if (cached != null) return cached;

    final start = RenderSceneEditor.wallStartPoint(host);
    final end = RenderSceneEditor.wallEndPoint(host);
    final rawOffset = metadataDouble(opening, 'offset_meters') ??
        metadataDouble(opening, 'offsetMeters') ??
        metadataDouble(opening, 'offset');
    final rawWidth = metadataDouble(opening, 'width_meters') ??
        metadataDouble(opening, 'widthMeters') ??
        metadataDouble(opening, 'width');
    if (start == null || end == null) {
      return null;
    }
    final axis = end - start;
    final centerline = RenderSceneEditor.wallCenterlinePoints(host);
    var length = 0.0;
    for (var index = 0; index + 1 < centerline.length; index += 1) {
      length += (centerline[index + 1] - centerline[index])
          .distanceTo(RenderScenePoint.zero());
    }
    if (length <= 1e-8) {
      length = axis.distanceTo(RenderScenePoint.zero());
    }
    if (length <= 1e-8) return null;

    final width = rawWidth ??
        (opening.bounds.isFinite
            ? math.max(opening.bounds.width, opening.bounds.depth)
            : 0.9);
    if (width <= 1e-8) return null;

    double? projectedBoundsOffset() {
      if (!opening.bounds.isFinite || centerline.length < 2) return null;
      final target = opening.bounds.center;
      var bestDistSq = double.infinity;
      var bestAlong = 0.0;
      var cursor = 0.0;
      for (var index = 0; index + 1 < centerline.length; index += 1) {
        final a = centerline[index];
        final b = centerline[index + 1];
        final seg = b - a;
        final segLen = seg.distanceTo(RenderScenePoint.zero());
        if (segLen > 1e-8) {
          final t = (((target.x - a.x) * seg.x + (target.y - a.y) * seg.y) /
                  (segLen * segLen))
              .clamp(0.0, 1.0);
          final px = a.x + seg.x * t;
          final py = a.y + seg.y * t;
          final dx = target.x - px;
          final dy = target.y - py;
          final dSq = dx * dx + dy * dy;
          if (dSq < bestDistSq) {
            bestDistSq = dSq;
            bestAlong = cursor + segLen * t;
          }
        }
        cursor += segLen;
      }
      return bestDistSq.isFinite ? bestAlong.clamp(0.0, length) : null;
    }

    // Prefer the authoritative 3D bounds center projected onto the host
    // centerline so 2D openings never drift from 3D mesh positions when
    // metadata offset_meters uses a different origin or direction.
    final offset = projectedBoundsOffset() ?? rawOffset ?? (length * 0.5);

    RenderScenePoint pointAt(double distance) {
      if (centerline.length < 2) return start + axis.scale(distance / length);
      var cursor = 0.0;
      for (var index = 0; index + 1 < centerline.length; index += 1) {
        final segment = centerline[index + 1] - centerline[index];
        final segmentLength = segment.distanceTo(RenderScenePoint.zero());
        if (cursor + segmentLength >= distance ||
            index == centerline.length - 2) {
          final fraction = segmentLength <= 1e-8
              ? 0.0
              : ((distance - cursor) / segmentLength).clamp(0.0, 1.0);
          return centerline[index] + segment.scale(fraction);
        }
        cursor += segmentLength;
      }
      return centerline.last;
    }

    RenderScenePoint tangentAt(double distance) {
      final before = pointAt((distance - 0.02).clamp(0.0, length));
      final after = pointAt((distance + 0.02).clamp(0.0, length));
      final tangent = after - before;
      final tangentLength = tangent.distanceTo(RenderScenePoint.zero());
      return tangentLength <= 1e-8
          ? axis.scale(1.0 / length)
          : tangent.scale(1.0 / tangentLength);
    }

    final curved = centerline.length > 2;
    final axisUnit = curved ? tangentAt(offset) : axis.scale(1.0 / length);
    final normal = RenderScenePoint(
      x: -axisUnit.y,
      y: axisUnit.x,
      z: 0,
    );
    final halfWidth = width * 0.5;
    final center = curved ? pointAt(offset) : start + axisUnit.scale(offset);
    final first = curved
        ? pointAt((offset - halfWidth).clamp(0.0, length))
        : center - axisUnit.scale(halfWidth);
    final second = curved
        ? pointAt((offset + halfWidth).clamp(0.0, length))
        : center + axisUnit.scale(halfWidth);
    final hostThickness = RenderSceneEditor.wallThickness(host) ?? 0.20;
    final halfThickness = hostThickness * 0.5;
    final cutCorners = <RenderScenePoint>[
      first + normal.scale(halfThickness),
      second + normal.scale(halfThickness),
      second - normal.scale(halfThickness),
      first - normal.scale(halfThickness),
    ];
    final openEnd = first + normal.scale(width);
    final firstOuter = first + normal.scale(halfThickness);
    final firstInner = first - normal.scale(halfThickness);
    final secondOuter = second + normal.scale(halfThickness);
    final secondInner = second - normal.scale(halfThickness);
    final openingType = resolveOpeningVectorType(
      kind: opening.kindKey,
      widthMeters: width,
      name: opening.metadata['name']?.toString(),
      metadata: opening.metadata,
    );

    final isWindow = opening.kindKey == 'window';
    final glassLines = <(RenderScenePoint, RenderScenePoint)>[];
    RenderScenePoint? sillOuterStart;
    RenderScenePoint? sillOuterEnd;
    RenderScenePoint? sillInnerStart;
    RenderScenePoint? sillInnerEnd;
    final frameRectCorners = <List<RenderScenePoint>>[];
    final windowCasementSashes = <(RenderScenePoint, RenderScenePoint)>[];
    final windowCasementArcs = <(RenderScenePoint, RenderScenePoint, RenderScenePoint)>[];
    final doorLeaves = <(RenderScenePoint, RenderScenePoint)>[];
    final doorArcs = <(RenderScenePoint, RenderScenePoint, RenderScenePoint)>[];
    final slidingPanels = <List<RenderScenePoint>>[];
    final slidingArrows = <(RenderScenePoint, RenderScenePoint)>[];
    final mullionLines = <(RenderScenePoint, RenderScenePoint)>[];
    final glassPolygon = <RenderScenePoint>[];

    if (isWindow) {
      // Architectural Window representation:
      // 1. Exterior sill projection extending past wall face and jambs
      const sillExt = 0.035;
      sillOuterStart = firstOuter - axisUnit.scale(sillExt) + normal.scale(sillExt);
      sillOuterEnd = secondOuter + axisUnit.scale(sillExt) + normal.scale(sillExt);
      sillInnerStart = firstInner;
      sillInnerEnd = secondInner;

      // 2. Window jamb frame boxes on both sides
      final frameWidth = math.min(width * 0.08, 0.055);
      final f1A = firstOuter;
      final f1B = first + axisUnit.scale(frameWidth) + normal.scale(halfThickness);
      final f1C = first + axisUnit.scale(frameWidth) - normal.scale(halfThickness);
      final f1D = firstInner;
      frameRectCorners.add([f1A, f1B, f1C, f1D]);

      final f2A = second - axisUnit.scale(frameWidth) + normal.scale(halfThickness);
      final f2B = secondOuter;
      final f2C = secondInner;
      final f2D = second - axisUnit.scale(frameWidth) - normal.scale(halfThickness);
      frameRectCorners.add([f2A, f2B, f2C, f2D]);

      final leftJambInner = first + axisUnit.scale(frameWidth);
      final rightJambInner = second - axisUnit.scale(frameWidth);
      final clearWidth = math.max(0.05, width - 2 * frameWidth);

      // 3. Double glazing lines & glass polygon fill
      const glassSpacing = 0.024;
      final gOffset = math.min(halfThickness * 0.25, 0.03);
      final g1Start = leftJambInner + normal.scale(glassSpacing * 0.5);
      final g1End = rightJambInner + normal.scale(glassSpacing * 0.5);
      final g2Start = leftJambInner - normal.scale(glassSpacing * 0.5);
      final g2End = rightJambInner - normal.scale(glassSpacing * 0.5);
      glassLines.add((g1Start, g1End));
      glassLines.add((g2Start, g2End));
      glassPolygon.addAll([
        leftJambInner + normal.scale(gOffset),
        rightJambInner + normal.scale(gOffset),
        rightJambInner - normal.scale(gOffset),
        leftJambInner - normal.scale(gOffset),
      ]);

      // 4. Type-specific window vectors:
      if (openingType == OpeningPresetType.sliding) {
        // Sliding window: two overlapping glazed sashes sliding along horizontal tracks
        final overlap = math.min(clearWidth * 0.12, 0.06);
        final sashLen = (clearWidth + overlap) * 0.5;
        final sashThick = math.min(halfThickness * 0.28, 0.025);

        // Track 1 (interior)
        final s1Start = leftJambInner;
        final s1End = leftJambInner + axisUnit.scale(sashLen);
        slidingPanels.add([
          s1Start + normal.scale(sashThick * 1.0),
          s1End + normal.scale(sashThick * 1.0),
          s1End + normal.scale(sashThick * 0.1),
          s1Start + normal.scale(sashThick * 0.1),
        ]);
        final s1Mid = (s1Start + s1End).scale(0.5) + normal.scale(sashThick * 0.55);
        slidingArrows.add((s1Mid + axisUnit.scale(sashLen * 0.2), s1Mid - axisUnit.scale(sashLen * 0.2)));

        // Track 2 (exterior)
        final s2Start = rightJambInner - axisUnit.scale(sashLen);
        final s2End = rightJambInner;
        slidingPanels.add([
          s2Start - normal.scale(sashThick * 0.1),
          s2End - normal.scale(sashThick * 0.1),
          s2End - normal.scale(sashThick * 1.0),
          s2Start - normal.scale(sashThick * 1.0),
        ]);
        final s2Mid = (s2Start + s2End).scale(0.5) - normal.scale(sashThick * 0.55);
        slidingArrows.add((s2Mid - axisUnit.scale(sashLen * 0.2), s2Mid + axisUnit.scale(sashLen * 0.2)));
      } else if (openingType == OpeningPresetType.singleSwing) {
        // Single casement window: elegant outward opening sash with swing arc
        const swingAngle = 0.70; // ~40 degrees outward
        final cosA = math.cos(swingAngle);
        final sinA = math.sin(swingAngle);
        final sashTip = leftJambInner + (axisUnit.scale(cosA) + normal.scale(sinA)).scale(clearWidth);
        windowCasementSashes.add((leftJambInner, sashTip));
        windowCasementArcs.add((leftJambInner, rightJambInner, sashTip));
      } else if (openingType == OpeningPresetType.doubleSwing) {
        // Double casement window: two outward opening sashes meeting at center with twin swing arcs
        final sashLen = clearWidth * 0.5;
        final midPoint = (leftJambInner + rightJambInner).scale(0.5);
        const swingAngle = 0.65; // ~37 degrees outward
        final cosA = math.cos(swingAngle);
        final sinA = math.sin(swingAngle);

        // Left sash
        final leftTip = leftJambInner + (axisUnit.scale(cosA) + normal.scale(sinA)).scale(sashLen);
        windowCasementSashes.add((leftJambInner, leftTip));
        windowCasementArcs.add((leftJambInner, midPoint, leftTip));

        // Right sash
        final rightTip = rightJambInner + (axisUnit.scale(-cosA) + normal.scale(sinA)).scale(sashLen);
        windowCasementSashes.add((rightJambInner, rightTip));
        windowCasementArcs.add((rightJambInner, midPoint, rightTip));

        // Center mullion divider
        mullionLines.add((
          midPoint + normal.scale(halfThickness),
          midPoint - normal.scale(halfThickness),
        ));
      } else {
        // Fixed panoramic / picture window: architectural mullion grid without swing arcs
        final bayCount = width > 2.6 ? 3 : (width > 1.4 ? 2 : 1);
        for (var i = 1; i < bayCount; i++) {
          final mPt = leftJambInner + axisUnit.scale(clearWidth * (i / bayCount));
          mullionLines.add((
            mPt + normal.scale(halfThickness),
            mPt - normal.scale(halfThickness),
          ));
        }
      }
    } else {
      // Architectural Door representation:
      if (openingType == OpeningPresetType.doubleSwing) {
        // Double swing door: two leaves meeting at center with twin quarter-circle arcs
        final halfDoorWidth = width * 0.5;
        final midPoint = (first + second).scale(0.5);
        final leftOpen = first + normal.scale(halfDoorWidth);
        final rightOpen = second + normal.scale(halfDoorWidth);

        doorLeaves.add((first, leftOpen));
        doorLeaves.add((second, rightOpen));
        doorArcs.add((first, midPoint, leftOpen));
        doorArcs.add((second, midPoint, rightOpen));
      } else if (openingType == OpeningPresetType.sliding) {
        // Sliding door: two overlapping panels with slide direction arrows
        final overlap = 0.06;
        final panelLen = (width + overlap) * 0.5;
        final panelThick = math.min(halfThickness * 0.35, 0.035);

        // Panel 1 (left/interior)
        final p1Start = first;
        final p1End = first + axisUnit.scale(panelLen);
        slidingPanels.add([
          p1Start + normal.scale(panelThick * 1.1),
          p1End + normal.scale(panelThick * 1.1),
          p1End + normal.scale(panelThick * 0.1),
          p1Start + normal.scale(panelThick * 0.1),
        ]);
        final p1Mid = (p1Start + p1End).scale(0.5) + normal.scale(panelThick * 0.6);
        slidingArrows.add((p1Mid + axisUnit.scale(panelLen * 0.22), p1Mid - axisUnit.scale(panelLen * 0.22)));

        // Panel 2 (right/exterior)
        final p2Start = second - axisUnit.scale(panelLen);
        final p2End = second;
        slidingPanels.add([
          p2Start - normal.scale(panelThick * 0.1),
          p2End - normal.scale(panelThick * 0.1),
          p2End - normal.scale(panelThick * 1.1),
          p2Start - normal.scale(panelThick * 1.1),
        ]);
        final p2Mid = (p2Start + p2End).scale(0.5) - normal.scale(panelThick * 0.6);
        slidingArrows.add((p2Mid - axisUnit.scale(panelLen * 0.22), p2Mid + axisUnit.scale(panelLen * 0.22)));
      } else if (openingType == OpeningPresetType.pocket) {
        // Pocket door: panel sliding into host wall cavity
        final panelThick = math.min(halfThickness * 0.35, 0.035);
        final pStart = first - axisUnit.scale(width * 0.35);
        final pEnd = first + axisUnit.scale(width * 0.65);
        slidingPanels.add([
          pStart + normal.scale(panelThick * 0.5),
          pEnd + normal.scale(panelThick * 0.5),
          pEnd - normal.scale(panelThick * 0.5),
          pStart - normal.scale(panelThick * 0.5),
        ]);
        final pMid = (pStart + pEnd).scale(0.5);
        slidingArrows.add((pMid + axisUnit.scale(width * 0.2), pMid - axisUnit.scale(width * 0.2)));
      } else {
        // Standard single swing door: leaf + single quarter-circle swing arc
        doorLeaves.add((first, openEnd));
        doorArcs.add((first, second, openEnd));
      }
    }

    final result = CachedOpeningPlanGeometry(
      cutCorners: cutCorners,
      firstOuter: firstOuter,
      firstInner: firstInner,
      secondOuter: secondOuter,
      secondInner: secondInner,
      first: first,
      second: second,
      openEnd: openEnd,
      isWindow: isWindow,
      glassLines: glassLines,
      sillOuterStart: sillOuterStart,
      sillOuterEnd: sillOuterEnd,
      sillInnerStart: sillInnerStart,
      sillInnerEnd: sillInnerEnd,
      frameRectCorners: frameRectCorners,
      windowCasementSashes: windowCasementSashes,
      windowCasementArcs: windowCasementArcs,
      openingType: openingType,
      doorLeaves: doorLeaves,
      doorArcs: doorArcs,
      slidingPanels: slidingPanels,
      slidingArrows: slidingArrows,
      mullionLines: mullionLines,
      glassPolygon: glassPolygon,
    );
    openingPlanGeometryCache[opening] = result;
    return result;
  }


  double? metadataDouble(RenderSceneObject object, String key) {
    final value = object.metadata[key];
    if (value is num) return value.toDouble();
    return double.tryParse('$value');
  }

  Path _unionPaths(Iterable<Path> paths) {
    final iterator = paths.iterator;
    if (!iterator.moveNext()) return Path();
    var result = iterator.current;
    while (iterator.moveNext()) {
      try {
        result = Path.combine(PathOperation.union, result, iterator.current);
      } catch (_) {
        result.addPath(iterator.current, Offset.zero);
      }
    }
    return result;
  }

  void drawHatchPattern(
    Canvas canvas,
    Path clipPath,
    Rect bounds,
    int patternIndex,
    Color color,
  ) {
    if (bounds.width <= 0.5 || bounds.height <= 0.5) return;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.7
      ..color = color;
    canvas.save();
    canvas.clipPath(clipPath);
    final span = math.max(bounds.width, bounds.height);
    final spacing = math.max(14.0, span / 50.0);
    final hatchPath = Path();
    switch (patternIndex % 4) {
      case 0:
        for (var x = bounds.left - bounds.height;
            x <= bounds.right + bounds.height;
            x += spacing) {
          hatchPath.moveTo(x, bounds.bottom);
          hatchPath.lineTo(x + bounds.height, bounds.top);
        }
      case 1:
        for (var x = bounds.left - bounds.height;
            x <= bounds.right + bounds.height;
            x += spacing) {
          hatchPath.moveTo(x, bounds.top);
          hatchPath.lineTo(x + bounds.height, bounds.bottom);
        }
      case 2:
        for (var y = bounds.top; y <= bounds.bottom; y += spacing) {
          hatchPath.moveTo(bounds.left, y);
          hatchPath.lineTo(bounds.right, y);
        }
      case 3:
        for (var x = bounds.left; x <= bounds.right; x += spacing) {
          hatchPath.moveTo(x, bounds.top);
          hatchPath.lineTo(x, bounds.bottom);
        }
    }
    canvas.drawPath(hatchPath, paint);
    canvas.restore();
  }

  List<LayerProfileEntry> _parseLayerProfile(Object? raw) {
    if (raw is! String || raw.isEmpty) return const <LayerProfileEntry>[];
    final result = <LayerProfileEntry>[];
    for (final entry in raw.split(';')) {
      final parts = entry.split(':');
      if (parts.length != 2) continue;
      final materialId = int.tryParse(parts[0]);
      final thickness = double.tryParse(parts[1]);
      if (materialId == null || thickness == null || thickness <= 0) continue;
      result.add(
        LayerProfileEntry(materialId: materialId, thicknessMeters: thickness),
      );
    }
    return result;
  }

  Color? materialColorForId(int materialId) {
    final material = scene.materialById(materialId);
    return material == null ? null : materialColor(material.displayColor);
  }
}
