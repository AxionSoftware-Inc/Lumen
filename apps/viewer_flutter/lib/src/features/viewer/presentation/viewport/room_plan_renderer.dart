import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../authoring/application/scene/render_scene_editor.dart';
import '../../../elements/application/parameters/room_element_parameters.dart';
import 'render_scene_viewport_projection.dart';

class RoomPlanGeometry {
  const RoomPlanGeometry({
    required this.polygon,
    required this.centroid,
  });

  final List<RenderScenePoint> polygon;
  final RenderScenePoint centroid;
}

class RoomTagBadge {
  RoomTagBadge({
    required this.namePainter,
    required this.numberPainter,
    required this.areaPainter,
    this.finishPainter,
    required this.numberPillWidth,
    required this.numberPillHeight,
    required this.badgeWidth,
    required this.badgeHeight,
    this.isWarning = false,
  });

  final TextPainter namePainter;
  final TextPainter numberPainter;
  final TextPainter? areaPainter;
  final TextPainter? finishPainter;
  final double numberPillWidth;
  final double numberPillHeight;
  final double badgeWidth;
  final double badgeHeight;
  final bool isWarning;
}

abstract final class RoomPlanRenderer {
  static final Expando<RoomPlanGeometry> _roomPlanGeometryCache =
      Expando<RoomPlanGeometry>('roomPlanGeometryCache');

  static final Expando<Map<int, Map<int, Map<bool, RoomTagBadge>>>> _roomTagBadgeCache =
      Expando<Map<int, Map<int, Map<bool, RoomTagBadge>>>>('roomTagBadgeCache');

  static final Expando<List<RenderSceneObject>> _detectedPlanRoomsCache =
      Expando<List<RenderSceneObject>>('detectedPlanRoomsCache');

  static bool hasRooms(RenderScene scene) {
    if (scene.objects.any((o) => o.kindKey == 'room')) return true;
    final cached = _detectedPlanRoomsCache[scene];
    if (cached != null) return cached.isNotEmpty;
    final wallCount = scene.objects.where((o) => o.kindKey == 'wall').length;
    if (wallCount < 3) return false;
    final detected = RenderSceneEditor.detectRooms(scene)
        .objects
        .where((o) => o.kindKey == 'room')
        .toList(growable: false);
    _detectedPlanRoomsCache[scene] = detected;
    return detected.isNotEmpty;
  }

  static Iterable<RenderSceneObject> effectivePlanRooms(
    RenderScene scene,
    Iterable<RenderSceneObject> objects,
  ) {
    final direct = objects.where((object) => object.kindKey == 'room').toList();
    if (direct.isNotEmpty) return direct;
    final cached = _detectedPlanRoomsCache[scene];
    if (cached != null) return cached;
    final wallCount = scene.objects.where((o) => o.kindKey == 'wall').length;
    if (wallCount < 3) return const <RenderSceneObject>[];
    final detected = RenderSceneEditor.detectRooms(scene)
        .objects
        .where((object) => object.kindKey == 'room')
        .toList(growable: false);
    _detectedPlanRoomsCache[scene] = detected;
    return detected;
  }

  static RoomPlanGeometry? resolveRoomPlanGeometry(
    RenderScene scene,
    RenderSceneObject room,
  ) {
    final cached = _roomPlanGeometryCache[room];
    if (cached != null) return cached;

    var polygon = RenderSceneEditor.roomBoundaryPolygon(scene, room);
    if ((polygon == null || polygon.length < 3) &&
        room.mesh.positions.length >= 3) {
      final pts = <RenderScenePoint>[];
      for (final p in room.mesh.positions) {
        if (!pts.any((existing) =>
            (existing.x - p.x).abs() < 1e-4 &&
            (existing.y - p.y).abs() < 1e-4)) {
          pts.add(p);
        }
      }
      if (pts.length >= 3) polygon = pts;
    }
    if (polygon == null || polygon.length < 3) {
      if (room.bounds.width > 0.2 && room.bounds.depth > 0.2) {
        polygon = [
          RenderScenePoint(
              x: room.bounds.min.x,
              y: room.bounds.min.y,
              z: room.bounds.min.z),
          RenderScenePoint(
              x: room.bounds.max.x,
              y: room.bounds.min.y,
              z: room.bounds.min.z),
          RenderScenePoint(
              x: room.bounds.max.x,
              y: room.bounds.max.y,
              z: room.bounds.min.z),
          RenderScenePoint(
              x: room.bounds.min.x,
              y: room.bounds.max.y,
              z: room.bounds.min.z),
        ];
      }
    }
    if (polygon == null || polygon.length < 3) return null;

    var sumA = 0.0;
    var sumX = 0.0;
    var sumY = 0.0;
    for (var i = 0; i < polygon.length; i++) {
      final a = polygon[i];
      final b = polygon[(i + 1) % polygon.length];
      final factor = (a.x * b.y) - (b.x * a.y);
      sumA += factor;
      sumX += (a.x + b.x) * factor;
      sumY += (a.y + b.y) * factor;
    }
    final double cx;
    final double cy;
    if (sumA.abs() > 1e-6) {
      cx = sumX / (3.0 * sumA);
      cy = sumY / (3.0 * sumA);
    } else {
      cx = room.bounds.center.x;
      cy = room.bounds.center.y;
    }

    final centroid = RenderScenePoint(x: cx, y: cy, z: room.bounds.min.z);
    final result = RoomPlanGeometry(polygon: polygon, centroid: centroid);
    _roomPlanGeometryCache[room] = result;
    return result;
  }

  static RoomTagBadge resolveRoomTagBadge(
    RenderSceneObject room,
    bool isSelected,
    int scaleDenominator, [
    double zoomMultiplier = 1.0,
  ]) {
    var scaleMap = _roomTagBadgeCache[room];
    if (scaleMap == null) {
      scaleMap = <int, Map<int, Map<bool, RoomTagBadge>>>{};
      _roomTagBadgeCache[room] = scaleMap;
    }
    final safeScale = scaleDenominator > 0 ? scaleDenominator : 100;
    var zoomMap = scaleMap[safeScale];
    if (zoomMap == null) {
      zoomMap = <int, Map<bool, RoomTagBadge>>{};
      scaleMap[safeScale] = zoomMap;
    }
    final zoomBucket = (zoomMultiplier * 10).round().clamp(5, 20);
    var map = zoomMap[zoomBucket];
    if (map == null) {
      map = <bool, RoomTagBadge>{};
      zoomMap[zoomBucket] = map;
    }
    final cached = map[isSelected];
    if (cached != null) return cached;

    final isUnbounded = room.metadata['unbounded'] == true ||
        room.metadata['valid'] == false;
    final params = RoomElementParameters.fromObject(room);
    final roomName = params.name.isNotEmpty
        ? params.name
        : (isUnbounded ? 'Yopiq emas' : 'Xona');
    final roomNumber = params.number.isNotEmpty
        ? params.number
        : '${room.elementId ?? ''}';
    final areaM2 = params.areaSquareMeters;
    final areaStr = isUnbounded
        ? 'Not Enclosed'
        : (areaM2 != null && areaM2 > 0
            ? '${areaM2.toStringAsFixed(1)} m²'
            : '');
    final finishStr = room.metadata['floor_finish']?.toString() ??
        room.metadata['finish']?.toString() ??
        '';

    final scaleMultiplier = math.sqrt(100.0 / safeScale).clamp(0.6, 2.0);
    final effectiveMultiplier =
        (scaleMultiplier * (zoomBucket / 10.0)).clamp(0.45, 1.8);

    final numberSpan = TextSpan(
      text: isUnbounded ? '⚠️' : roomNumber,
      style: TextStyle(
        fontSize: (9.0 * effectiveMultiplier).clamp(5.5, 14.0),
        fontWeight: FontWeight.w800,
        color: isUnbounded
            ? const Color(0xFFB45309)
            : (isSelected
                ? const Color(0xFF1E3A8A)
                : const Color(0xFF0369A1)),
      ),
    );
    final numberPainter = TextPainter(
      text: numberSpan,
      textDirection: TextDirection.ltr,
    )..layout();

    final nameSpan = TextSpan(
      text: roomName,
      style: TextStyle(
        fontSize: (10.5 * effectiveMultiplier).clamp(6.5, 16.0),
        fontWeight: FontWeight.w700,
        color: isUnbounded
            ? const Color(0xFF92400E)
            : (isSelected
                ? const Color(0xFF1D4ED8)
                : const Color(0xFF0F172A)),
        shadows: const [
          Shadow(color: Color(0xE6FFFFFF), blurRadius: 4.0),
          Shadow(color: Color(0xE6FFFFFF), blurRadius: 4.0),
        ],
      ),
    );
    final namePainter = TextPainter(
      text: nameSpan,
      textDirection: TextDirection.ltr,
    )..layout();

    TextPainter? areaPainter;
    if (areaStr.isNotEmpty) {
      final areaSpan = TextSpan(
        text: areaStr,
        style: TextStyle(
          fontSize: (9.0 * effectiveMultiplier).clamp(5.5, 13.0),
          fontWeight: FontWeight.w600,
          color: isUnbounded
              ? const Color(0xFFD97706)
              : (isSelected
                  ? const Color(0xFF2563EB)
                  : const Color(0xFF0284C7)),
          shadows: const [
            Shadow(color: Color(0xE6FFFFFF), blurRadius: 3.0),
            Shadow(color: Color(0xE6FFFFFF), blurRadius: 3.0),
          ],
        ),
      );
      areaPainter = TextPainter(
        text: areaSpan,
        textDirection: TextDirection.ltr,
      )..layout();
    }

    TextPainter? finishPainter;
    if (finishStr.isNotEmpty && !isUnbounded) {
      final finishSpan = TextSpan(
        text: finishStr,
        style: TextStyle(
          fontSize: (7.5 * effectiveMultiplier).clamp(5.0, 11.0),
          fontWeight: FontWeight.w500,
          color: const Color(0xFF64748B),
          shadows: const [
            Shadow(color: Color(0xE6FFFFFF), blurRadius: 3.0),
          ],
        ),
      );
      finishPainter = TextPainter(
        text: finishSpan,
        textDirection: TextDirection.ltr,
      )..layout();
    }

    final numberPillWidth = numberPainter.width + 10.0;
    final numberPillHeight = numberPainter.height + 4.0;

    final maxContentWidth = math.max(
      namePainter.width,
      math.max(
        numberPillWidth,
        math.max(areaPainter?.width ?? 0.0, finishPainter?.width ?? 0.0),
      ),
    );

    const paddingH = 6.0;
    const paddingV = 4.0;
    final badgeWidth = math.max(maxContentWidth + paddingH * 2.0, 48.0);
    final totalHeight = numberPillHeight +
        2.0 +
        namePainter.height +
        (areaPainter != null ? areaPainter.height + 2.0 : 0.0) +
        (finishPainter != null ? finishPainter.height + 2.0 : 0.0) +
        paddingV * 2.0;

    final badge = RoomTagBadge(
      namePainter: namePainter,
      numberPainter: numberPainter,
      areaPainter: areaPainter,
      finishPainter: finishPainter,
      numberPillWidth: numberPillWidth,
      numberPillHeight: numberPillHeight,
      badgeWidth: badgeWidth,
      badgeHeight: totalHeight,
      isWarning: isUnbounded,
    );
    map[isSelected] = badge;
    return badge;
  }

  static void drawPlanRooms({
    required Canvas canvas,
    required RenderSceneProjection projection,
    required RenderScene scene,
    required Iterable<RenderSceneObject> objects,
    int? selectedLevelId,
    Set<String> selectedElementIds = const <String>{},
    String? highlightedElementId,
  }) {
    final visibleBounds = (Offset.zero & projection.canvasSize).inflate(80.0);
    for (final object in effectivePlanRooms(scene, objects)) {
      if (selectedLevelId != null && object.levelId != selectedLevelId) {
        continue;
      }

      final pMin = projection.project(object.bounds.min).screen;
      final pMax = projection.project(object.bounds.max).screen;
      if (!Rect.fromPoints(pMin, pMax).overlaps(visibleBounds)) continue;

      final geometry = resolveRoomPlanGeometry(scene, object);
      if (geometry == null || geometry.polygon.length < 3) continue;

      final screenPoints = geometry.polygon
          .map((p) => projection.project(p).screen)
          .toList(growable: false);
      if (screenPoints.length < 3) continue;

      final path = Path()..moveTo(screenPoints[0].dx, screenPoints[0].dy);
      for (var i = 1; i < screenPoints.length; i++) {
        path.lineTo(screenPoints[i].dx, screenPoints[i].dy);
      }
      path.close();

      final idStr = object.elementId?.toString();
      final isSelected = idStr != null && selectedElementIds.contains(idStr);
      final isHighlighted = idStr != null && idStr == highlightedElementId;
      final isUnbounded = object.metadata['unbounded'] == true ||
          object.metadata['valid'] == false;

      final Color fillColor;
      final Color strokeColor;
      final double strokeWidth;
      if (isUnbounded) {
        fillColor = const Color(0xFFF59E0B).withValues(alpha: 0.18);
        strokeColor = const Color(0xFFD97706);
        strokeWidth = 2.0;
      } else if (isSelected) {
        fillColor = const Color(0xFF2563EB).withValues(alpha: 0.22);
        strokeColor = const Color(0xFF2563EB);
        strokeWidth = 2.0;
      } else if (isHighlighted) {
        fillColor = const Color(0xFFDC2626).withValues(alpha: 0.22);
        strokeColor = const Color(0xFFDC2626);
        strokeWidth = 2.0;
      } else {
        fillColor = const Color(0xFF0284C7).withValues(alpha: 0.08);
        strokeColor = const Color(0xFF0284C7).withValues(alpha: 0.35);
        strokeWidth = 1.0;
      }

      // Draw Room Fill
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.fill
          ..color = fillColor,
      );

      // Draw Room Boundary Outline
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = strokeWidth
          ..color = strokeColor,
      );

      // Revit-style clipped "X" reference crosshair
      final bounds = path.getBounds();
      if (bounds.width > 12 && bounds.height > 12) {
        canvas.save();
        canvas.clipPath(path);
        final crossPaint = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = isSelected || isHighlighted ? 1.4 : 0.8
          ..color = isUnbounded
              ? const Color(0xFFD97706).withValues(alpha: 0.50)
              : isSelected
                  ? const Color(0xFF2563EB).withValues(alpha: 0.55)
                  : isHighlighted
                      ? const Color(0xFFDC2626).withValues(alpha: 0.55)
                      : const Color(0xFF0284C7).withValues(alpha: 0.22);

        canvas.drawLine(
          Offset(bounds.left, bounds.top),
          Offset(bounds.right, bounds.bottom),
          crossPaint,
        );
        canvas.drawLine(
          Offset(bounds.left, bounds.bottom),
          Offset(bounds.right, bounds.top),
          crossPaint,
        );
        canvas.restore();
      }
    }
  }

  static void drawPlanRoomTags({
    required Canvas canvas,
    required RenderSceneProjection projection,
    required RenderScene scene,
    required Iterable<RenderSceneObject> objects,
    int? selectedLevelId,
    Set<String> selectedElementIds = const <String>{},
    String? highlightedElementId,
    int scaleDenominator = 100,
  }) {
    final visibleBounds = (Offset.zero & projection.canvasSize).inflate(80.0);
    final zoom = projection.planCamera.zoom;
    final zoomMultiplier = zoom.clamp(0.65, 1.25);

    for (final object in effectivePlanRooms(scene, objects)) {
      if (selectedLevelId != null && object.levelId != selectedLevelId) {
        continue;
      }

      final pMin = projection.project(RenderScenePoint(
        x: object.bounds.min.x,
        y: object.bounds.min.y,
        z: object.bounds.min.z,
      )).screen;
      final pMax = projection.project(RenderScenePoint(
        x: object.bounds.max.x,
        y: object.bounds.max.y,
        z: object.bounds.min.z,
      )).screen;
      if (!Rect.fromPoints(pMin, pMax).overlaps(visibleBounds)) continue;

      final roomWidth = (pMax.dx - pMin.dx).abs();
      final roomHeight = (pMax.dy - pMin.dy).abs();
      final minRoomDim = math.min(roomWidth, roomHeight);

      // Revit Semantic LOD / Decluttering:
      // When zoomed out so far that a room's screen dimension is tiny (< 28px),
      // do not draw tags so the entire building footprint remains clear!
      if (minRoomDim < 28.0) continue;

      final geometry = resolveRoomPlanGeometry(scene, object);
      if (geometry == null || geometry.polygon.length < 3) continue;

      final centerScreen = projection.project(geometry.centroid).screen;

      final idStr = object.elementId?.toString();
      final isSelected = idStr != null && selectedElementIds.contains(idStr);
      final isHighlighted = idStr != null && idStr == highlightedElementId;

      final badge = resolveRoomTagBadge(
        object,
        isSelected,
        scaleDenominator,
        zoomMultiplier,
      );

      // Revit LOD Levels:
      // minRoomDim >= 80: Full Tag (Number Pill + Name + Area)
      // 52 <= minRoomDim < 80: Compact Tag (Number Pill + Name)
      // 28 <= minRoomDim < 52: Minimal Tag (Only Number Pill)
      final showName = minRoomDim >= 52.0;
      final showArea = minRoomDim >= 80.0 && badge.areaPainter != null;

      var totalContentH = badge.numberPillHeight;
      if (showName) totalContentH += 2.0 + badge.namePainter.height;
      if (showArea) totalContentH += 2.0 + badge.areaPainter!.height;

      var yOffset = centerScreen.dy - totalContentH * 0.5;

      // 1. Room Number Pill (Revit-style small architectural badge)
      final pillRect = Rect.fromCenter(
        center: Offset(centerScreen.dx, yOffset + badge.numberPillHeight * 0.5),
        width: badge.numberPillWidth,
        height: badge.numberPillHeight,
      );

      final Color pillBgColor = badge.isWarning
          ? const Color(0xFFFDE68A)
          : (isSelected
              ? const Color(0xFFDBEAFE)
              : const Color(0xF2FFFFFF));
      final Color pillStrokeColor = badge.isWarning
          ? const Color(0xFFF59E0B)
          : (isSelected
              ? const Color(0xFF2563EB)
              : const Color(0xFFBAE6FD));

      canvas.drawRRect(
        RRect.fromRectAndRadius(pillRect, const Radius.circular(8)),
        Paint()
          ..style = PaintingStyle.fill
          ..color = pillBgColor,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(pillRect, const Radius.circular(8)),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = isSelected || isHighlighted ? 1.4 : 0.8
          ..color = isHighlighted ? const Color(0xFFDC2626) : pillStrokeColor,
      );
      badge.numberPainter.paint(
        canvas,
        Offset(
          centerScreen.dx - badge.numberPainter.width * 0.5,
          yOffset + (badge.numberPillHeight - badge.numberPainter.height) * 0.5,
        ),
      );
      yOffset += badge.numberPillHeight + 2.0;

      // 2. Room Name (Transparent background, no card/box, crisp text with soft halo)
      if (showName) {
        badge.namePainter.paint(
          canvas,
          Offset(centerScreen.dx - badge.namePainter.width * 0.5, yOffset),
        );
        yOffset += badge.namePainter.height + 2.0;
      }

      // 3. Area (Transparent background, no card/box, crisp text with soft halo)
      if (showArea) {
        badge.areaPainter!.paint(
          canvas,
          Offset(centerScreen.dx - badge.areaPainter!.width * 0.5, yOffset),
        );
      }
    }
  }
}
