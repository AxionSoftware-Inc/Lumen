import 'dart:math' as math;

import '../../../core/application/render_scene/render_scene_models.dart';

/// Calculation outcome of an automated room / area tag.
final class RoomAreaCalculationResult {
  const RoomAreaCalculationResult({
    required this.roomName,
    required this.roomNumber,
    required this.areaSquareMeters,
    required this.perimeterMeters,
    required this.center,
    required this.formattedTagText,
  });

  final String roomName;
  final String roomNumber;
  final double areaSquareMeters;
  final double perimeterMeters;
  final RenderScenePoint center;
  final String formattedTagText;
}

/// Automated room and floor area calculator for production architectural documentation.
abstract final class RoomAreaCalculator {
  /// Computes accurate surface area and perimeter from a 2D/3D polygon using Gauss's Shoelace formula.
  static double computePolygonArea(List<RenderScenePoint> vertices) {
    if (vertices.length < 3) return 0.0;
    var sum = 0.0;
    for (var i = 0; i < vertices.length; i++) {
      final next = (i + 1) % vertices.length;
      sum += (vertices[i].x * vertices[next].y) -
          (vertices[next].x * vertices[i].y);
    }
    return (sum.abs() * 0.5);
  }

  /// Computes perimeter from polygon boundary vertices.
  static double computePolygonPerimeter(List<RenderScenePoint> vertices) {
    if (vertices.length < 2) return 0.0;
    var perimeter = 0.0;
    for (var i = 0; i < vertices.length; i++) {
      final next = (i + 1) % vertices.length;
      final dx = vertices[next].x - vertices[i].x;
      final dy = vertices[next].y - vertices[i].y;
      perimeter += math.sqrt(dx * dx + dy * dy);
    }
    return perimeter;
  }

  /// Inspects [object] (Room, Floor, or Slab) and dynamically resolves room area,
  /// perimeter, and standard architectural tag text.
  static RoomAreaCalculationResult calculate({
    required RenderSceneObject object,
    String? preferredRoomName,
    String? preferredRoomNumber,
  }) {
    final meta = object.metadata;
    final bounds = object.bounds;

    final name = preferredRoomName ??
        meta['name']?.toString() ??
        meta['room_name']?.toString() ??
        meta['roomName']?.toString() ??
        _inferRoomNameFromDimensions(bounds);

    final number = preferredRoomNumber ??
        meta['number']?.toString() ??
        meta['room_number']?.toString() ??
        (object.elementId != null ? '10${object.elementId}' : '101');

    var area = 0.0;
    var perimeter = 0.0;

    // 1. First check authoritative area and perimeter from engine metadata
    final metaArea = meta['area_m2'] ??
        meta['area'] ??
        meta['area_sqm'] ??
        meta['floor_area'] ??
        meta['interior_area_square_meters'];
    final metaPerimeter = meta['perimeter_m'] ??
        meta['perimeter'] ??
        meta['interior_perimeter_meters'];

    if (metaArea is num && metaArea > 0) {
      area = metaArea.toDouble();
    }
    if (metaPerimeter is num && metaPerimeter > 0) {
      perimeter = metaPerimeter.toDouble();
    }

    // 2. Derive from ordered boundary polygon if available
    if (area <= 0.01) {
      final rawPolygon = meta['boundary_polygon'] ?? meta['interior_boundary_polygon'];
      List<RenderScenePoint>? polygon;
      if (rawPolygon is List) {
        polygon = rawPolygon
            .map(RenderScenePoint.fromJson)
            .whereType<RenderScenePoint>()
            .toList(growable: false);
      }
      if (polygon != null && polygon.length >= 3) {
        area = computePolygonArea(polygon);
        if (perimeter <= 0.01) {
          perimeter = computePolygonPerimeter(polygon);
        }
      }
    }

    // 3. Fallback to bounding area if neither metadata nor polygon is available
    if (area <= 0.01) {
      area = bounds.width * bounds.depth;
      perimeter = (bounds.width + bounds.depth) * 2.0;
    }

    final center = bounds.center;
    final areaFormatted = '${area.toStringAsFixed(1)} m²';
    final formattedTagText = '$name\n#$number\n$areaFormatted';

    return RoomAreaCalculationResult(
      roomName: name,
      roomNumber: number,
      areaSquareMeters: area,
      perimeterMeters: perimeter,
      center: center,
      formattedTagText: formattedTagText,
    );
  }

  static String _inferRoomNameFromDimensions(RenderSceneBounds bounds) {
    final w = bounds.width;
    final d = bounds.depth;
    final area = w * d;
    if (area > 30) return 'Living / Dining Room';
    if (area > 15) return 'Master Bedroom';
    if (area > 8) return 'Bedroom';
    if (area > 4) return 'Kitchen';
    return 'Bathroom';
  }
}
