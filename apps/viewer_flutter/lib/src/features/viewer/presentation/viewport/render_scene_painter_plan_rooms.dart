part of 'render_scene_viewport_painter.dart';

mixin _FallbackScenePlanRoomsMixin on _FallbackScenePlanPainterMixin {
  _CachedRoomPlanGeometry? _resolveRoomPlanGeometry(RenderSceneObject room) {
    final cached = _roomPlanGeometryCache[room];
    if (cached != null) return cached;

    var polygon = RenderSceneEditor.roomBoundaryPolygon(scene, room);
    if ((polygon == null || polygon.length < 3) && room.mesh.positions.length >= 3) {
      final pts = <RenderScenePoint>[];
      for (final p in room.mesh.positions) {
        if (!pts.any((existing) => (existing.x - p.x).abs() < 1e-4 && (existing.y - p.y).abs() < 1e-4)) {
          pts.add(p);
        }
      }
      if (pts.length >= 3) polygon = pts;
    }
    if (polygon == null || polygon.length < 3) {
      if (room.bounds.width > 0.2 && room.bounds.depth > 0.2) {
        polygon = [
          RenderScenePoint(x: room.bounds.min.x, y: room.bounds.min.y, z: room.bounds.min.z),
          RenderScenePoint(x: room.bounds.max.x, y: room.bounds.min.y, z: room.bounds.min.z),
          RenderScenePoint(x: room.bounds.max.x, y: room.bounds.max.y, z: room.bounds.min.z),
          RenderScenePoint(x: room.bounds.min.x, y: room.bounds.max.y, z: room.bounds.min.z),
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
    final result = _CachedRoomPlanGeometry(polygon: polygon, centroid: centroid);
    _roomPlanGeometryCache[room] = result;
    return result;
  }

  _CachedRoomTagBadge _resolveRoomTagBadge(
    RenderSceneObject room,
    bool isSelected,
  ) {
    var map = _roomTagBadgeCache[room];
    if (map == null) {
      map = <bool, _CachedRoomTagBadge>{};
      _roomTagBadgeCache[room] = map;
    }
    final cached = map[isSelected];
    if (cached != null) return cached;

    final params = RoomElementParameters.fromObject(room);
    final roomName = params.name.isNotEmpty ? params.name : 'Xona';
    final roomNumber = params.number.isNotEmpty
        ? params.number
        : '${room.elementId ?? ''}';
    final areaM2 = params.areaSquareMeters;
    final areaStr = areaM2 != null && areaM2 > 0 ? '${areaM2.toStringAsFixed(1)} m²' : '';
    final finishStr = room.metadata['floor_finish']?.toString() ??
        room.metadata['finish']?.toString() ??
        '';

    final numberSpan = TextSpan(
      text: roomNumber,
      style: TextStyle(
        fontSize: 10,
        fontWeight: FontWeight.w800,
        color: isSelected ? const Color(0xFF1E3A8A) : const Color(0xFF0369A1),
      ),
    );
    final numberPainter = TextPainter(
      text: numberSpan,
      textDirection: TextDirection.ltr,
    )..layout();

    final nameSpan = TextSpan(
      text: roomName,
      style: TextStyle(
        fontSize: 11.5,
        fontWeight: FontWeight.bold,
        color: isSelected
            ? const Color(0xFF1D4ED8)
            : const Color(0xFF0F172A),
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
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          color: isSelected ? const Color(0xFF2563EB) : const Color(0xFF0284C7),
        ),
      );
      areaPainter = TextPainter(
        text: areaSpan,
        textDirection: TextDirection.ltr,
      )..layout();
    }

    TextPainter? finishPainter;
    if (finishStr.isNotEmpty) {
      final finishSpan = TextSpan(
        text: finishStr,
        style: const TextStyle(
          fontSize: 8.5,
          fontWeight: FontWeight.w500,
          color: Color(0xFF64748B),
        ),
      );
      finishPainter = TextPainter(
        text: finishSpan,
        textDirection: TextDirection.ltr,
      )..layout();
    }

    final numberPillWidth = numberPainter.width + 12.0;
    final numberPillHeight = numberPainter.height + 4.0;

    final maxContentWidth = math.max(
      namePainter.width,
      math.max(
        numberPillWidth,
        math.max(areaPainter?.width ?? 0.0, finishPainter?.width ?? 0.0),
      ),
    );

    const paddingH = 9.0;
    const paddingV = 7.0;
    final badgeWidth = math.max(maxContentWidth + paddingH * 2.0, 68.0);
    final totalHeight = numberPillHeight +
        4.0 +
        namePainter.height +
        (areaPainter != null ? areaPainter.height + 6.0 : 0.0) +
        (finishPainter != null ? finishPainter.height + 3.0 : 0.0) +
        paddingV * 2.0;

    final badge = _CachedRoomTagBadge(
      namePainter: namePainter,
      numberPainter: numberPainter,
      areaPainter: areaPainter,
      finishPainter: finishPainter,
      numberPillWidth: numberPillWidth,
      numberPillHeight: numberPillHeight,
      badgeWidth: badgeWidth,
      badgeHeight: totalHeight,
    );
    map[isSelected] = badge;
    return badge;
  }

  Iterable<RenderSceneObject> _effectivePlanRooms(Iterable<RenderSceneObject> objects) {
    final direct = objects.where((object) => object.kindKey == 'room').toList();
    if (direct.isNotEmpty) return direct;
    final cached = _detectedPlanRoomsCache[scene];
    if (cached != null) return cached;
    final detected = RenderSceneEditor.detectRooms(scene)
        .objects
        .where((object) => object.kindKey == 'room')
        .toList(growable: false);
    _detectedPlanRoomsCache[scene] = detected;
    return detected;
  }

  void _drawPlanRooms(
    Canvas canvas,
    RenderSceneProjection projection,
    Iterable<RenderSceneObject> objects,
  ) {
    final visibleBounds = (Offset.zero & projection.canvasSize).inflate(80.0);
    for (final object in _effectivePlanRooms(objects)) {
      if (selectedLevelId != null && object.levelId != selectedLevelId) {
        continue;
      }

      final pMin = projection.project(object.bounds.min).screen;
      final pMax = projection.project(object.bounds.max).screen;
      if (!Rect.fromPoints(pMin, pMax).overlaps(visibleBounds)) continue;

      final geometry = _resolveRoomPlanGeometry(object);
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

      // 1. Fill and outline colors
      final Color fillColor;
      final Color strokeColor;
      final double strokeWidth;
      if (isSelected) {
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

      // 2. Revit-style clipped "X" reference crosshair
      final bounds = path.getBounds();
      if (bounds.width > 12 && bounds.height > 12) {
        canvas.save();
        canvas.clipPath(path);
        final crossPaint = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = isSelected || isHighlighted ? 1.4 : 0.8
          ..color = isSelected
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

  void _drawPlanRoomTags(
    Canvas canvas,
    RenderSceneProjection projection,
    Iterable<RenderSceneObject> objects,
  ) {
    final visibleBounds = (Offset.zero & projection.canvasSize).inflate(80.0);
    for (final object in _effectivePlanRooms(objects)) {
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
      if ((pMax.dx - pMin.dx).abs() < 24.0 ||
          (pMax.dy - pMin.dy).abs() < 24.0) {
        continue;
      }

      final geometry = _resolveRoomPlanGeometry(object);
      if (geometry == null || geometry.polygon.length < 3) continue;

      final centerScreen = projection.project(geometry.centroid).screen;

      final idStr = object.elementId?.toString();
      final isSelected = idStr != null && selectedElementIds.contains(idStr);
      final isHighlighted = idStr != null && idStr == highlightedElementId;

      final badge = _resolveRoomTagBadge(object, isSelected);

      final badgeBorderColor = isSelected
          ? const Color(0xFF2563EB)
          : isHighlighted
              ? const Color(0xFFDC2626)
              : const Color(0xFF94A3B8);

      final badgeBgColor = isSelected
          ? const Color(0xFFEFF6FF)
          : const Color(0xF8FFFFFF);

      final badgeRect = Rect.fromCenter(
        center: centerScreen,
        width: badge.badgeWidth,
        height: badge.badgeHeight,
      );

      // Subtle drop shadow
      canvas.drawRRect(
        RRect.fromRectAndRadius(badgeRect.shift(const Offset(0, 1.5)), const Radius.circular(6)),
        Paint()..color = const Color(0x18000000),
      );

      // Card Background
      canvas.drawRRect(
        RRect.fromRectAndRadius(badgeRect, const Radius.circular(6)),
        Paint()
          ..style = PaintingStyle.fill
          ..color = badgeBgColor,
      );

      // Card Border
      canvas.drawRRect(
        RRect.fromRectAndRadius(badgeRect, const Radius.circular(6)),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = isSelected || isHighlighted ? 1.8 : 1.0
          ..color = badgeBorderColor,
      );

      var yOffset = badgeRect.top + 6.0;

      // 1. Room Number Pill at top
      final pillRect = Rect.fromCenter(
        center: Offset(badgeRect.center.dx, yOffset + badge.numberPillHeight * 0.5),
        width: badge.numberPillWidth,
        height: badge.numberPillHeight,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(pillRect, const Radius.circular(10)),
        Paint()
          ..style = PaintingStyle.fill
          ..color = isSelected ? const Color(0xFFDBEAFE) : const Color(0xFFE0F2FE),
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(pillRect, const Radius.circular(10)),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.8
          ..color = isSelected ? const Color(0xFF93C5FD) : const Color(0xFFBAE6FD),
      );
      badge.numberPainter.paint(
        canvas,
        Offset(badgeRect.center.dx - badge.numberPainter.width * 0.5, yOffset + 2.0),
      );
      yOffset += badge.numberPillHeight + 4.0;

      // 2. Room Name
      badge.namePainter.paint(
        canvas,
        Offset(badgeRect.center.dx - badge.namePainter.width * 0.5, yOffset),
      );
      yOffset += badge.namePainter.height + 3.0;

      // 3. Divider Line
      if (badge.areaPainter != null) {
        canvas.drawLine(
          Offset(badgeRect.left + 8.0, yOffset),
          Offset(badgeRect.right - 8.0, yOffset),
          Paint()
            ..color = const Color(0xFFE2E8F0)
            ..strokeWidth = 0.8,
        );
        yOffset += 3.0;

        // 4. Area
        badge.areaPainter!.paint(
          canvas,
          Offset(badgeRect.center.dx - badge.areaPainter!.width * 0.5, yOffset),
        );
        yOffset += badge.areaPainter!.height + 2.0;
      }

      // 5. Floor Finish (optional)
      if (badge.finishPainter != null) {
        badge.finishPainter!.paint(
          canvas,
          Offset(badgeRect.center.dx - badge.finishPainter!.width * 0.5, yOffset),
        );
      }
    }
  }

  void _drawPlanUnderlays(
    Canvas canvas,
    RenderSceneProjection projection,
    Iterable<RenderSceneObject> objects,
  ) {
    for (final object in objects) {
      if (object.kindKey != 'proxy') continue;
      final format = object.metadata['source_format']?.toString().toLowerCase() ?? '';
      final imagePath = object.metadata['image_path']?.toString() ?? '';
      final isImage = format == 'image' ||
          imagePath.isNotEmpty ||
          object.metadata['ifc_entity'] == 'IMAGE_MODEL';

      if (isImage && imagePath.isNotEmpty) {
        final img = UnderlayImageCache.getImage(imagePath);
        final p1 = projection.project(RenderScenePoint(x: object.bounds.min.x, y: object.bounds.max.y, z: object.bounds.min.z)).screen;
        final p2 = projection.project(RenderScenePoint(x: object.bounds.max.x, y: object.bounds.min.y, z: object.bounds.min.z)).screen;
        final rect = Rect.fromPoints(p1, p2);

        if (img != null) {
          final srcRect = Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble());
          canvas.drawImageRect(
            img,
            srcRect,
            rect,
            Paint()..filterQuality = FilterQuality.medium,
          );
        } else {
          canvas.drawRect(
            rect,
            Paint()
              ..style = PaintingStyle.fill
              ..color = const Color(0x1A64748B),
          );
          canvas.drawRect(
            rect,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.0
              ..color = const Color(0xFF64748B),
          );
        }

        final id = object.elementId?.toString();
        if (id != null && selectedElementIds.contains(id)) {
          canvas.drawRect(
            rect,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 2.0
              ..color = const Color(0xFF2563EB),
          );
        }
      }
    }
  }

}
