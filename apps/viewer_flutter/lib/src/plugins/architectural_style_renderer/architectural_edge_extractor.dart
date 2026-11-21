import 'dart:math' as math;
import 'package:flutter/foundation.dart';

/// Renderer-neutral 3D point used within the style pipeline.
@immutable
class StyleVector3D {
  const StyleVector3D(this.x, this.y, this.z);

  final double x;
  final double y;
  final double z;

  StyleVector3D operator +(StyleVector3D o) =>
      StyleVector3D(x + o.x, y + o.y, z + o.z);

  StyleVector3D operator -(StyleVector3D o) =>
      StyleVector3D(x - o.x, y - o.y, z - o.z);

  StyleVector3D scale(double s) => StyleVector3D(x * s, y * s, z * s);

  double dot(StyleVector3D o) => x * o.x + y * o.y + z * o.z;

  StyleVector3D cross(StyleVector3D o) => StyleVector3D(
        y * o.z - z * o.y,
        z * o.x - x * o.z,
        x * o.y - y * o.x,
      );

  double get length => math.sqrt(x * x + y * y + z * z);

  StyleVector3D normalized() {
    final len = length;
    if (len <= 0.000001) return const StyleVector3D(0, 0, 1);
    return StyleVector3D(x / len, y / len, z / len);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is StyleVector3D &&
          other.x == x &&
          other.y == y &&
          other.z == z;

  @override
  int get hashCode => Object.hash(x, y, z);
}

/// Extracted architectural feature edge segment in 3D.
@immutable
class StylizedEdge3D {
  const StylizedEdge3D({
    required this.start,
    required this.end,
    this.isBoundary = false,
    this.dihedralAngleDegrees = 0.0,
    this.normalA,
    this.normalB,
  });

  final StyleVector3D start;
  final StyleVector3D end;
  final bool isBoundary;
  final double dihedralAngleDegrees;
  final StyleVector3D? normalA;
  final StyleVector3D? normalB;

  double get length => (end - start).length;
}

class _EdgeAdjacency {
  int faceCount = 0;
  StyleVector3D? normalA;
  StyleVector3D? normalB;
}

/// Fast feature edge, silhouette, and crease extraction engine.
///
/// Filters out flat coplanar triangle joints while preserving crisp
/// architectural corners (doors, windows, wall joins, stairs, slabs).
class ArchitecturalEdgeExtractor {
  const ArchitecturalEdgeExtractor();

  /// Global cache to ensure extraction happens only once per mesh reference.
  static final Expando<List<StylizedEdge3D>> _edgeCache =
      Expando<List<StylizedEdge3D>>('ArchitecturalEdgeExtractor.cache');

  /// Extracts sharp feature edges from typed [StyleVector3D] vertices and an index buffer.
  List<StylizedEdge3D> extractFromVertices({
    required Object cacheKey,
    required List<StyleVector3D> vertices,
    required List<int> indices,
    double creaseAngleDegrees = 32.0,
  }) {
    final cached = _edgeCache[cacheKey];
    if (cached != null) {
      return cached;
    }

    if (vertices.length < 3 || indices.length < 3) {
      return const <StylizedEdge3D>[];
    }

    // Pass 0: Spatial welding so split vertices on coplanar faces share topological edges
    final weldMap = List<int>.filled(vertices.length, 0);
    final posToWeldId = <int, int>{};
    final weldedVertices = <int, StyleVector3D>{};

    int spatialKey(StyleVector3D v) {
      // 0.5mm quantization (2000 units per meter)
      final qx = (v.x * 2000.0).round();
      final qy = (v.y * 2000.0).round();
      final qz = (v.z * 2000.0).round();
      return Object.hash(qx, qy, qz);
    }

    for (var i = 0; i < vertices.length; i++) {
      final v = vertices[i];
      final key = spatialKey(v);
      final existing = posToWeldId[key];
      if (existing != null) {
        weldMap[i] = existing;
      } else {
        posToWeldId[key] = i;
        weldMap[i] = i;
        weldedVertices[i] = v;
      }
    }

    final edgeMap = <int, _EdgeAdjacency>{};
    final cosThreshold = math.cos(creaseAngleDegrees * (math.pi / 180.0));

    // Fast 64-bit integer packing for unordered edge pairs (vA < vB)
    int packEdge(int a, int b) {
      final minV = a < b ? a : b;
      final maxV = a < b ? b : a;
      return (minV & 0xFFFFFFFF) | ((maxV & 0xFFFFFFFF) << 32);
    }

    // Pass 1: compute triangle normals and register edges
    for (var i = 0; i + 2 < indices.length; i += 3) {
      final iA = indices[i];
      final iB = indices[i + 1];
      final iC = indices[i + 2];

      if (iA >= vertices.length || iB >= vertices.length || iC >= vertices.length) {
        continue;
      }

      final uA = weldMap[iA];
      final uB = weldMap[iB];
      final uC = weldMap[iC];
      if (uA == uB || uB == uC || uC == uA) continue;

      final pA = vertices[iA];
      final pB = vertices[iB];
      final pC = vertices[iC];

      final cross = (pB - pA).cross(pC - pA);
      if (cross.length < 1e-6) continue;
      final normal = cross.normalized();

      void registerEdge(int u, int v) {
        final key = packEdge(u, v);
        final entry = edgeMap.putIfAbsent(key, _EdgeAdjacency.new);
        entry.faceCount++;
        if (entry.normalA == null) {
          entry.normalA = normal;
        } else {
          entry.normalB ??= normal;
        }
      }

      registerEdge(uA, uB);
      registerEdge(uB, uC);
      registerEdge(uC, uA);
    }

    // Pass 2: filter edges based on boundary and crease angle
    final result = <StylizedEdge3D>[];

    edgeMap.forEach((key, entry) {
      final vA = key & 0xFFFFFFFF;
      final vB = (key >> 32) & 0xFFFFFFFF;

      final pA = weldedVertices[vA] ?? (vA < vertices.length ? vertices[vA] : null);
      final pB = weldedVertices[vB] ?? (vB < vertices.length ? vertices[vB] : null);

      if (pA == null || pB == null) return;

      if (entry.faceCount == 1) {
        // Boundary / silhouette edge
        result.add(StylizedEdge3D(
          start: pA,
          end: pB,
          isBoundary: true,
          dihedralAngleDegrees: 180.0,
          normalA: entry.normalA,
          normalB: null,
        ));
      } else if (entry.faceCount == 2 &&
          entry.normalA != null &&
          entry.normalB != null) {
        // Internal edge between two faces
        final dotVal = entry.normalA!.dot(entry.normalB!).clamp(-1.0, 1.0);
        if (dotVal < cosThreshold) {
          final angleDeg = math.acos(dotVal) * (180.0 / math.pi);
          result.add(StylizedEdge3D(
            start: pA,
            end: pB,
            isBoundary: false,
            dihedralAngleDegrees: angleDeg,
            normalA: entry.normalA,
            normalB: entry.normalB,
          ));
        }
      } else if (entry.faceCount > 2) {
        // Non-manifold or complex intersection
        result.add(StylizedEdge3D(
          start: pA,
          end: pB,
          isBoundary: false,
          dihedralAngleDegrees: 90.0,
          normalA: entry.normalA,
          normalB: entry.normalB,
        ));
      }
    });

    _edgeCache[cacheKey] = result;
    return result;
  }

  /// Extracts sharp feature edges from flat coordinate list [x0, y0, z0, x1, y1, z1, ...].
  List<StylizedEdge3D> extractFromFlatCoordinates({
    required Object cacheKey,
    required List<double> coordinates,
    required List<int> indices,
    double creaseAngleDegrees = 32.0,
  }) {
    final verts = <StyleVector3D>[];
    for (var i = 0; i + 2 < coordinates.length; i += 3) {
      verts.add(StyleVector3D(
        coordinates[i],
        coordinates[i + 1],
        coordinates[i + 2],
      ));
    }
    return extractFromVertices(
      cacheKey: cacheKey,
      vertices: verts,
      indices: indices,
      creaseAngleDegrees: creaseAngleDegrees,
    );
  }

  /// Clears the cached extracted edges for a specific key.
  static void invalidateCache(Object key) {
    _edgeCache[key] = null;
  }
}
