import 'dart:math' as math;
import 'dart:typed_data';

/// Renderer-neutral point in the engine scene coordinate system.
class RenderScenePoint {
  const RenderScenePoint({
    required this.x,
    required this.y,
    required this.z,
  });

  final double x;
  final double y;
  final double z;

  bool get isFinite => x.isFinite && y.isFinite && z.isFinite;

  Map<String, Object?> toJson() => <String, Object?>{'x': x, 'y': y, 'z': z};

  static RenderScenePoint zero() => const RenderScenePoint(x: 0, y: 0, z: 0);

  static RenderScenePoint? fromJson(Object? value) {
    if (value is! Map) return null;
    final x = _toFiniteDouble(value['x']);
    final y = _toFiniteDouble(value['y']);
    final z = _toFiniteDouble(value['z']);
    if (x == null || y == null || z == null) return null;
    return RenderScenePoint(x: x, y: y, z: z);
  }

  RenderScenePoint operator +(RenderScenePoint other) => RenderScenePoint(
        x: x + other.x,
        y: y + other.y,
        z: z + other.z,
      );

  RenderScenePoint operator -(RenderScenePoint other) => RenderScenePoint(
        x: x - other.x,
        y: y - other.y,
        z: z - other.z,
      );

  RenderScenePoint scale(double factor) => RenderScenePoint(
        x: x * factor,
        y: y * factor,
        z: z * factor,
      );

  double distanceTo(RenderScenePoint other) {
    final dx = x - other.x;
    final dy = y - other.y;
    final dz = z - other.z;
    return math.sqrt(dx * dx + dy * dy + dz * dz);
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is RenderScenePoint &&
        other.x == x &&
        other.y == y &&
        other.z == z;
  }

  @override
  int get hashCode => Object.hash(x, y, z);
}

/// Semantic visual segment authored by the BIM engine.
class RenderSceneFeatureEdge {
  const RenderSceneFeatureEdge({
    required this.start,
    required this.end,
    required this.role,
  });

  final RenderScenePoint start;
  final RenderScenePoint end;
  final String role;

  bool get isFinite => start.isFinite && end.isFinite;

  Map<String, Object?> toJson() => <String, Object?>{
        'role': role,
        'start': start.toJson(),
        'end': end.toJson(),
      };

  static RenderSceneFeatureEdge? fromJson(Object? value) {
    if (value is! Map) return null;
    final start = RenderScenePoint.fromJson(value['start']);
    final end = RenderScenePoint.fromJson(value['end']);
    if (start == null || end == null) return null;
    return RenderSceneFeatureEdge(
      start: start,
      end: end,
      role: _sceneString(value['role'], fallback: 'silhouette'),
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is RenderSceneFeatureEdge &&
        other.start == start &&
        other.end == end &&
        other.role == role;
  }

  @override
  int get hashCode => Object.hash(start, end, role);
}

class RenderSceneBounds {
  const RenderSceneBounds({
    required this.min,
    required this.max,
  });

  final RenderScenePoint min;
  final RenderScenePoint max;

  RenderScenePoint get center => RenderScenePoint(
        x: (min.x + max.x) * 0.5,
        y: (min.y + max.y) * 0.5,
        z: (min.z + max.z) * 0.5,
      );

  double get width => (max.x - min.x).abs();
  double get depth => (max.y - min.y).abs();
  double get height => (max.z - min.z).abs();

  bool get isFinite => min.isFinite && max.isFinite;

  Map<String, Object?> toJson() => <String, Object?>{
        'min': min.toJson(),
        'max': max.toJson(),
      };

  static RenderSceneBounds zero() => RenderSceneBounds(
        min: RenderScenePoint.zero(),
        max: RenderScenePoint.zero(),
      );

  static RenderSceneBounds normalized({
    required RenderScenePoint min,
    required RenderScenePoint max,
  }) {
    return RenderSceneBounds(
      min: RenderScenePoint(
        x: min.x <= max.x ? min.x : max.x,
        y: min.y <= max.y ? min.y : max.y,
        z: min.z <= max.z ? min.z : max.z,
      ),
      max: RenderScenePoint(
        x: min.x >= max.x ? min.x : max.x,
        y: min.y >= max.y ? min.y : max.y,
        z: min.z >= max.z ? min.z : max.z,
      ),
    );
  }

  static RenderSceneBounds? fromJson(Object? value) {
    if (value is! Map) return null;
    final min = RenderScenePoint.fromJson(value['min']);
    final max = RenderScenePoint.fromJson(value['max']);
    if (min == null || max == null) return null;
    return RenderSceneBounds(min: min, max: max);
  }

  RenderSceneBounds include(RenderScenePoint point) {
    final minX = point.x < min.x ? point.x : min.x;
    final minY = point.y < min.y ? point.y : min.y;
    final minZ = point.z < min.z ? point.z : min.z;
    final maxX = point.x > max.x ? point.x : max.x;
    final maxY = point.y > max.y ? point.y : max.y;
    final maxZ = point.z > max.z ? point.z : max.z;
    return RenderSceneBounds(
      min: RenderScenePoint(x: minX, y: minY, z: minZ),
      max: RenderScenePoint(x: maxX, y: maxY, z: maxZ),
    );
  }

  static RenderSceneBounds union(
    Iterable<RenderSceneBounds> bounds, {
    RenderSceneBounds? fallback,
  }) {
    final iterator = bounds.iterator;
    if (!iterator.moveNext()) return fallback ?? zero();
    var current = iterator.current;
    while (iterator.moveNext()) {
      current = current._union(iterator.current);
    }
    return current;
  }

  RenderSceneBounds _union(RenderSceneBounds other) => RenderSceneBounds(
        min: RenderScenePoint(
          x: min.x < other.min.x ? min.x : other.min.x,
          y: min.y < other.min.y ? min.y : other.min.y,
          z: min.z < other.min.z ? min.z : other.min.z,
        ),
        max: RenderScenePoint(
          x: max.x > other.max.x ? max.x : other.max.x,
          y: max.y > other.max.y ? max.y : other.max.y,
          z: max.z > other.max.z ? max.z : other.max.z,
        ),
      );

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is RenderSceneBounds && other.min == min && other.max == max;
  }

  @override
  int get hashCode => Object.hash(min, max);
}

class RenderSceneMesh {
  const RenderSceneMesh({
    required this.positions,
    required this.indices,
    required this.normals,
    this.triangleMaterialIds = const <int>[],
    this.invalidIndexCount = 0,
    Float32List? flatPositionsCached,
  }) : _flatPositionsCached = flatPositionsCached;

  final List<RenderScenePoint> positions;
  final List<int> indices;
  final List<RenderScenePoint>? normals;
  final List<int> triangleMaterialIds;
  final int invalidIndexCount;
  final Float32List? _flatPositionsCached;

  int get triangleCount => indices.length ~/ 3;
  bool get hasGeometry => positions.isNotEmpty && indices.length >= 3;

  Float32List toFlatPositions() {
    final cached = _flatPositionsCached;
    if (cached != null) {
      return cached;
    }
    final list = Float32List(positions.length * 3);
    var offset = 0;
    for (var i = 0; i < positions.length; i++) {
      final p = positions[i];
      list[offset++] = p.x;
      list[offset++] = p.y;
      list[offset++] = p.z;
    }
    return list;
  }

  Int32List toInt32Indices() {
    if (indices is Int32List) {
      return indices as Int32List;
    }
    return Int32List.fromList(indices);
  }

  Map<String, Object?> toJson() => <String, Object?>{
        'positions': positions.map((point) => point.toJson()).toList(),
        'indices': indices,
        if (triangleMaterialIds.isNotEmpty)
          'triangle_material_ids': triangleMaterialIds,
        if (invalidIndexCount > 0) 'invalid_index_count': invalidIndexCount,
        if (normals != null)
          'normals': normals!.map((point) => point.toJson()).toList(),
      };

  static RenderSceneMesh empty() => const RenderSceneMesh(
        positions: <RenderScenePoint>[],
        indices: <int>[],
        normals: null,
        triangleMaterialIds: <int>[],
        invalidIndexCount: 0,
      );

  static RenderSceneMesh fromJson(Object? value, List<String> warnings) {
    if (value is! Map) {
      warnings.add('Mesh payload is missing or invalid.');
      return RenderSceneMesh.empty();
    }

    final positions = <RenderScenePoint>[];
    Float32List? cachedFlat;
    final flatPositions = value['flat_positions'];
    if (flatPositions is List && flatPositions.isNotEmpty) {
      cachedFlat = Float32List(flatPositions.length);
      var validCount = 0;
      for (var i = 0; i <= flatPositions.length - 3; i += 3) {
        final x = _toFiniteDouble(flatPositions[i]);
        final y = _toFiniteDouble(flatPositions[i + 1]);
        final z = _toFiniteDouble(flatPositions[i + 2]);
        if (x != null && y != null && z != null) {
          cachedFlat[validCount * 3] = x;
          cachedFlat[validCount * 3 + 1] = y;
          cachedFlat[validCount * 3 + 2] = z;
          positions.add(RenderScenePoint(x: x, y: y, z: z));
          validCount++;
        }
      }
      if (validCount * 3 != cachedFlat.length) {
        cachedFlat = cachedFlat.sublist(0, validCount * 3);
      }
    } else {
      final rawPositions = value['positions'];
      if (rawPositions is List && rawPositions.isNotEmpty) {
        final first = rawPositions.first;
        if (first is num) {
          for (var i = 0; i <= rawPositions.length - 3; i += 3) {
            final x = _toFiniteDouble(rawPositions[i]);
            final y = _toFiniteDouble(rawPositions[i + 1]);
            final z = _toFiniteDouble(rawPositions[i + 2]);
            if (x != null && y != null && z != null) {
              positions.add(RenderScenePoint(x: x, y: y, z: z));
            }
          }
        } else {
          for (final entry in rawPositions) {
            final point = RenderScenePoint.fromJson(entry);
            if (point != null) positions.add(point);
          }
        }
      } else {
        warnings.add('Mesh positions were missing.');
      }
    }

    final indices = <int>[];
    var invalidIndexCount = 0;
    final rawIndices = value['indices'];
    if (rawIndices is List) {
      if (rawIndices is List<int>) {
        indices.addAll(rawIndices);
      } else {
        for (final entry in rawIndices) {
          if (entry is int) {
            indices.add(entry);
          } else {
            final parsed = _toFiniteDouble(entry);
            if (parsed != null) {
              indices.add(parsed.floor());
            } else {
              invalidIndexCount += 1;
            }
          }
        }
      }
    } else {
      warnings.add('Mesh indices were missing.');
    }

    List<RenderScenePoint>? normals;
    final flatNormals = value['flat_normals'];
    if (flatNormals is List && flatNormals.isNotEmpty) {
      final parsedNormals = <RenderScenePoint>[];
      for (var i = 0; i <= flatNormals.length - 3; i += 3) {
        final x = _toFiniteDouble(flatNormals[i]);
        final y = _toFiniteDouble(flatNormals[i + 1]);
        final z = _toFiniteDouble(flatNormals[i + 2]);
        if (x != null && y != null && z != null) {
          parsedNormals.add(RenderScenePoint(x: x, y: y, z: z));
        }
      }
      normals = parsedNormals.isEmpty ? null : parsedNormals;
    } else {
      final rawNormals = value['normals'];
      if (rawNormals is List) {
        final parsedNormals = <RenderScenePoint>[];
        for (final entry in rawNormals) {
          final point = RenderScenePoint.fromJson(entry);
          if (point != null) parsedNormals.add(point);
        }
        normals = parsedNormals.isEmpty ? null : parsedNormals;
      }
    }

    final triangleMaterialIds = <int>[];
    final rawMaterialIds = value['triangle_material_ids'];
    if (rawMaterialIds is List) {
      for (final entry in rawMaterialIds) {
        final parsed = _toFiniteDouble(entry);
        if (parsed != null) triangleMaterialIds.add(parsed.floor());
      }
    }

    return RenderSceneMesh(
      positions: positions,
      indices: indices,
      normals: normals,
      triangleMaterialIds: triangleMaterialIds,
      invalidIndexCount: invalidIndexCount,
      flatPositionsCached: cachedFlat,
    );
  }
}

String _sceneString(Object? value, {required String fallback}) {
  if (value is String && value.isNotEmpty) return value;
  return fallback;
}

double? _toFiniteDouble(Object? value) {
  if (value is double && value.isFinite) return value;
  if (value is int) return value.toDouble();
  if (value is num && value.isFinite) return value.toDouble();
  if (value is String) return double.tryParse(value);
  return null;
}
