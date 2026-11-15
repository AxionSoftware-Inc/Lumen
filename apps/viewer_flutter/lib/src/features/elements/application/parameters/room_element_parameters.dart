import '../../../../core/application/render_scene/render_scene_models.dart';
import '../element_parameter_values.dart';

/// Typed compatibility read-model for derived room quantities.
final class RoomElementParameters {
  const RoomElementParameters({
    this.name = '',
    this.number = '',
    required this.areaSquareMeters,
    required this.perimeterMeters,
    this.heightMeters,
    this.volumeCubicMeters,
    this.boundaryWallCount = 0,
  });

  factory RoomElementParameters.fromObject(RenderSceneObject object) {
    var area = elementParameterDouble(object, 'area_m2');
    var perimeter = elementParameterDouble(object, 'perimeter_m');
    final height = elementParameterDouble(object, 'height_m');
    var volume = elementParameterDouble(object, 'volume_m3');
    final rawPolygon = object.metadata['boundary_polygon'];
    List<RenderScenePoint>? polygon;
    if (rawPolygon is List) {
      polygon = rawPolygon
          .map(RenderScenePoint.fromJson)
          .whereType<RenderScenePoint>()
          .toList(growable: false);
    } else if (rawPolygon is String && rawPolygon.isNotEmpty) {
      polygon = rawPolygon
          .split(';')
          .map((entry) {
            final coordinates = entry.split(',');
            if (coordinates.length != 2) return null;
            final x = double.tryParse(coordinates[0].trim());
            final y = double.tryParse(coordinates[1].trim());
            if (x == null || y == null) return null;
            return RenderScenePoint(x: x, y: y, z: object.bounds.min.z);
          })
          .whereType<RenderScenePoint>()
          .toList(growable: false);
    }

    if ((area == null || area <= 0.0) && polygon != null && polygon.length >= 3) {
      var sum = 0.0;
      for (var i = 0; i < polygon.length; i++) {
        final current = polygon[i];
        final next = polygon[(i + 1) % polygon.length];
        sum += (current.x * next.y) - (next.x * current.y);
      }
      area = (sum * 0.5).abs();
    }

    if ((perimeter == null || perimeter <= 0.0) && polygon != null && polygon.length >= 3) {
      var sum = 0.0;
      for (var i = 0; i < polygon.length; i++) {
        final current = polygon[i];
        final next = polygon[(i + 1) % polygon.length];
        sum += current.distanceTo(next);
      }
      perimeter = sum;
    }

    final rawWallIds = object.metadata['boundary_wall_ids'];
    var wallCount = 0;
    if (rawWallIds is List) {
      wallCount = rawWallIds.length;
    } else if (rawWallIds is String && rawWallIds.isNotEmpty) {
      wallCount = rawWallIds.split(',').where((id) => id.trim().isNotEmpty).length;
    }

    if ((volume == null || volume <= 0.0) && area != null && area > 0.0) {
      volume = area * (height ?? 3.0);
    }

    final name = object.metadata['name']?.toString() ??
        object.metadata['room_name']?.toString() ??
        'Room ${object.elementId ?? ''}'.trim();
    final number = object.metadata['room_number']?.toString() ??
        object.elementId?.toString() ??
        '';

    return RoomElementParameters(
      name: name,
      number: number,
      areaSquareMeters: area,
      perimeterMeters: perimeter,
      heightMeters: height,
      volumeCubicMeters: volume,
      boundaryWallCount: wallCount,
    );
  }

  final String name;
  final String number;
  final double? areaSquareMeters;
  final double? perimeterMeters;
  final double? heightMeters;
  final double? volumeCubicMeters;
  final int boundaryWallCount;
}
