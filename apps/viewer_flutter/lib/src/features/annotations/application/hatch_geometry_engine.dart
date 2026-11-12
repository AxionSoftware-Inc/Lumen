import 'dart:math' as math;
import 'package:flutter/material.dart';

import '../domain/hatch_pattern.dart';

/// A 2D line segment representing a hatch stroke.
final class HatchLineSegment {
  const HatchLineSegment(this.start, this.end);

  final Offset start;
  final Offset end;
}

/// A 2D hatch rendering outcome containing computed strokes and details.
final class HatchGeometryResult {
  const HatchGeometryResult({
    required this.segments,
    this.points = const <Offset>[],
    this.triangles = const <List<Offset>>[],
    this.wavyPaths = const <Path>[],
  });

  final List<HatchLineSegment> segments;
  final List<Offset> points;
  final List<List<Offset>> triangles;
  final List<Path> wavyPaths;

  bool get isEmpty =>
      segments.isEmpty &&
      points.isEmpty &&
      triangles.isEmpty &&
      wavyPaths.isEmpty;
}

/// Pure geometric engine that calculates architectural hatching strokes
/// for any 2D polygon boundary (construction layer cross-sections, walls, slabs).
abstract final class HatchGeometryEngine {
  /// Generates hatching geometry for [polygon] according to [pattern].
  /// [polygon] must have at least 3 vertices in 2D space.
  static HatchGeometryResult generate({
    required List<Offset> polygon,
    required HatchPattern pattern,
    double scale = 1.0,
  }) {
    if (polygon.length < 3) {
      return const HatchGeometryResult(segments: <HatchLineSegment>[]);
    }

    final spacing = math.max(0.005, pattern.spacingMeters * scale);

    return switch (pattern.kind) {
      HatchPatternKind.diagonal => _generateParallelHatch(
          polygon,
          spacing,
          pattern.angleRadians,
        ),
      HatchPatternKind.crossHatch => _generateCrossHatch(
          polygon,
          spacing,
          pattern.angleRadians,
        ),
      HatchPatternKind.brick => _generateBrickHatch(
          polygon,
          spacing,
        ),
      HatchPatternKind.concrete => _generateConcreteHatch(
          polygon,
          spacing,
        ),
      HatchPatternKind.insulation => _generateInsulationHatch(
          polygon,
          spacing,
        ),
      HatchPatternKind.earth => _generateEarthHatch(
          polygon,
          spacing,
        ),
      HatchPatternKind.wood => _generateWoodHatch(
          polygon,
          spacing,
        ),
      HatchPatternKind.solid => const HatchGeometryResult(
          segments: <HatchLineSegment>[],
        ),
    };
  }

  // --- Parallel Line Hatching (e.g. Diagonal ANSI31) ---
  static HatchGeometryResult _generateParallelHatch(
    List<Offset> polygon,
    double spacing,
    double angle,
  ) {
    final segments = _computeHatchLines(polygon, spacing, angle);
    return HatchGeometryResult(segments: segments);
  }

  // --- Cross Hatching ---
  static HatchGeometryResult _generateCrossHatch(
    List<Offset> polygon,
    double spacing,
    double angle,
  ) {
    final lines1 = _computeHatchLines(polygon, spacing, angle);
    final lines2 = _computeHatchLines(
      polygon,
      spacing,
      angle + math.pi * 0.5,
    );
    return HatchGeometryResult(
      segments: <HatchLineSegment>[...lines1, ...lines2],
    );
  }

  // --- Brick Masonry Hatching ---
  static HatchGeometryResult _generateBrickHatch(
    List<Offset> polygon,
    double courseHeight,
  ) {
    final horizontalLines = _computeHatchLines(polygon, courseHeight, 0.0);
    final segments = <HatchLineSegment>[...horizontalLines];

    // Add alternating vertical header joints between bed joints
    final brickLength = courseHeight * 2.5;
    final bounds = _polygonBounds(polygon);

    var rowIndex = 0;
    for (var y = bounds.top; y <= bounds.bottom; y += courseHeight) {
      final shift = (rowIndex % 2) * (brickLength * 0.5);
      final yTop = y;
      final yBottom = y + courseHeight;
      for (var x = bounds.left - brickLength;
          x <= bounds.right + brickLength;
          x += brickLength) {
        final xPos = x + shift;
        final mid = Offset(xPos, (yTop + yBottom) * 0.5);
        if (_pointInPolygon(mid, polygon)) {
          segments.add(
            HatchLineSegment(Offset(xPos, yTop), Offset(xPos, yBottom)),
          );
        }
      }
      rowIndex++;
    }

    return HatchGeometryResult(segments: segments);
  }

  // --- Concrete Hatching (Aggregate triangles & stipple dots) ---
  static HatchGeometryResult _generateConcreteHatch(
    List<Offset> polygon,
    double spacing,
  ) {
    final bounds = _polygonBounds(polygon);
    final points = <Offset>[];
    final triangles = <List<Offset>>[];

    final rnd = math.Random(1337);
    final cols = math.max(1, (bounds.width / spacing).round());
    final rows = math.max(1, (bounds.height / spacing).round());

    for (var r = 0; r < rows; r++) {
      for (var c = 0; c < cols; c++) {
        final x = bounds.left + (c + rnd.nextDouble()) * spacing;
        final y = bounds.top + (r + rnd.nextDouble()) * spacing;
        final pt = Offset(x, y);

        if (_pointInPolygon(pt, polygon)) {
          if (rnd.nextDouble() < 0.25) {
            // Aggregate particle (small triangle)
            final triSize = spacing * 0.35;
            triangles.add(<Offset>[
              pt,
              pt + Offset(triSize, triSize * 0.5),
              pt + Offset(triSize * 0.2, triSize * 1.1),
            ]);
          } else {
            // Stipple dot
            points.add(pt);
          }
        }
      }
    }

    return HatchGeometryResult(
      segments: const <HatchLineSegment>[],
      points: points,
      triangles: triangles,
    );
  }

  // --- Thermal Insulation Hatching (Batt Wavy Curves) ---
  static HatchGeometryResult _generateInsulationHatch(
    List<Offset> polygon,
    double width,
  ) {
    final bounds = _polygonBounds(polygon);
    final path = Path();
    final step = width * 1.5;

    // Generate batt insulation S-loop spine through the centerline
    final centerY = (bounds.top + bounds.bottom) * 0.5;
    final amplitude = (bounds.height * 0.45).clamp(width * 0.5, width * 2.0);

    var currentX = bounds.left;
    var goingUp = true;
    path.moveTo(currentX, centerY);

    while (currentX < bounds.right) {
      final nextX = currentX + step;
      final targetY = goingUp ? centerY - amplitude : centerY + amplitude;
      path.quadraticBezierTo(
        currentX + step * 0.5,
        targetY,
        nextX,
        centerY,
      );
      currentX = nextX;
      goingUp = !goingUp;
    }

    return HatchGeometryResult(
      segments: const <HatchLineSegment>[],
      wavyPaths: <Path>[path],
    );
  }

  // --- Earth / Soil Hatching ---
  static HatchGeometryResult _generateEarthHatch(
    List<Offset> polygon,
    double spacing,
  ) {
    final bounds = _polygonBounds(polygon);
    final segments = <HatchLineSegment>[];
    final stepX = spacing * 2.0;
    final stepY = spacing * 1.5;

    var row = 0;
    for (var y = bounds.top; y <= bounds.bottom; y += stepY) {
      final offset = (row % 2) * (stepX * 0.5);
      for (var x = bounds.left - stepX; x <= bounds.right; x += stepX) {
        final origin = Offset(x + offset, y);
        if (_pointInPolygon(origin, polygon)) {
          // Triplet of short 45-deg angled strokes
          for (var i = 0; i < 3; i++) {
            final start = origin + Offset(i * spacing * 0.4, 0);
            final end = start + Offset(spacing * 0.6, spacing * 0.6);
            segments.add(HatchLineSegment(start, end));
          }
        }
      }
      row++;
    }

    return HatchGeometryResult(segments: segments);
  }

  // --- Wood Grain Hatching ---
  static HatchGeometryResult _generateWoodHatch(
    List<Offset> polygon,
    double spacing,
  ) {
    final bounds = _polygonBounds(polygon);
    final segments = <HatchLineSegment>[];

    for (var y = bounds.top; y <= bounds.bottom; y += spacing) {
      final line = _computeHatchLines(polygon, spacing, 0.0);
      segments.addAll(line);
    }
    return HatchGeometryResult(segments: segments);
  }

  // --- Geometric Core: Polygon-Ray Clipping ---
  static List<HatchLineSegment> _computeHatchLines(
    List<Offset> polygon,
    double spacing,
    double angle,
  ) {
    final bounds = _polygonBounds(polygon);
    final cosA = math.cos(angle);
    final sinA = math.sin(angle);
    final normalX = -sinA;
    final normalY = cosA;

    // Find min and max projection on normal
    var minProj = double.infinity;
    var maxProj = double.negativeInfinity;
    for (final pt in polygon) {
      final proj = pt.dx * normalX + pt.dy * normalY;
      if (proj < minProj) minProj = proj;
      if (proj > maxProj) maxProj = proj;
    }

    final segments = <HatchLineSegment>[];
    final diag = bounds.size.longestSide * 2.0;

    for (var p = minProj; p <= maxProj; p += spacing) {
      // Line point at distance p along normal
      final base = Offset(normalX * p, normalY * p);
      final dir = Offset(cosA, sinA);

      final rayStart = base - dir * diag;
      final rayEnd = base + dir * diag;

      final intersections = <double>[];
      for (var i = 0; i < polygon.length; i++) {
        final next = (i + 1) % polygon.length;
        final t = _lineIntersectionT(
          rayStart,
          rayEnd,
          polygon[i],
          polygon[next],
        );
        if (t != null) {
          intersections.add(t);
        }
      }

      intersections.sort();

      // Pairwise inner segments
      for (var i = 0; i + 1 < intersections.length; i += 2) {
        final t1 = intersections[i];
        final t2 = intersections[i + 1];
        if (t2 - t1 > 1e-4) {
          final pt1 = rayStart + (rayEnd - rayStart) * t1;
          final pt2 = rayStart + (rayEnd - rayStart) * t2;
          segments.add(HatchLineSegment(pt1, pt2));
        }
      }
    }

    return segments;
  }

  static double? _lineIntersectionT(
    Offset p1,
    Offset p2,
    Offset p3,
    Offset p4,
  ) {
    final d = (p2.dx - p1.dx) * (p4.dy - p3.dy) -
        (p2.dy - p1.dy) * (p4.dx - p3.dx);
    if (d.abs() < 1e-9) return null;

    final u = ((p3.dx - p1.dx) * (p4.dy - p3.dy) -
            (p3.dy - p1.dy) * (p4.dx - p3.dx)) /
        d;
    final v = ((p3.dx - p1.dx) * (p2.dy - p1.dy) -
            (p3.dy - p1.dy) * (p2.dx - p1.dx)) /
        d;

    if (u >= 0.0 && u <= 1.0 && v >= 0.0 && v <= 1.0) {
      return u;
    }
    return null;
  }

  static Rect _polygonBounds(List<Offset> polygon) {
    var minX = polygon.first.dx;
    var maxX = polygon.first.dx;
    var minY = polygon.first.dy;
    var maxY = polygon.first.dy;
    for (final pt in polygon) {
      if (pt.dx < minX) minX = pt.dx;
      if (pt.dx > maxX) maxX = pt.dx;
      if (pt.dy < minY) minY = pt.dy;
      if (pt.dy > maxY) maxY = pt.dy;
    }
    return Rect.fromLTRB(minX, minY, maxX, maxY);
  }

  static bool _pointInPolygon(Offset point, List<Offset> polygon) {
    var inside = false;
    for (var i = 0, j = polygon.length - 1; i < polygon.length; j = i++) {
      final xi = polygon[i].dx, yi = polygon[i].dy;
      final xj = polygon[j].dx, yj = polygon[j].dy;
      final intersect = ((yi > point.dy) != (yj > point.dy)) &&
          (point.dx < (xj - xi) * (point.dy - yi) / (yj - yi) + xi);
      if (intersect) inside = !inside;
    }
    return inside;
  }
}
