/// Architectural 2D Hatching (Shtrixlash) patterns for construction layers.
enum HatchPatternKind {
  /// Standard ANSI 45-degree diagonal lines.
  diagonal,

  /// Cross-hatching (diagonal grid) for structural masonry/tiles.
  crossHatch,

  /// Brick masonry pattern (running bond lines).
  brick,

  /// Concrete pattern (speckles / stipple and small aggregate triangles).
  concrete,

  /// Thermal / acoustic batt insulation (scalloped S-curves).
  insulation,

  /// Earth / soil pattern (grouped diagonal dashes).
  earth,

  /// Wood cut grain (long parallel lines with annual ring undulations).
  wood,

  /// Solid color tint fill.
  solid,
}

/// Description of a 2D hatch pattern.
final class HatchPattern {
  const HatchPattern({
    required this.kind,
    this.spacingMeters = 0.05,
    this.angleRadians = 0.785398, // 45 degrees
    this.lineWeight = 1,
    this.colorHex = 0xFF64748B,
  });

  final HatchPatternKind kind;
  final double spacingMeters;
  final double angleRadians;
  final int lineWeight;
  final int colorHex;

  static const HatchPattern brick = HatchPattern(
    kind: HatchPatternKind.brick,
    spacingMeters: 0.065,
    angleRadians: 0.0,
  );

  static const HatchPattern concrete = HatchPattern(
    kind: HatchPatternKind.concrete,
    spacingMeters: 0.04,
  );

  static const HatchPattern insulation = HatchPattern(
    kind: HatchPatternKind.insulation,
    spacingMeters: 0.05,
    angleRadians: 0.0,
  );

  static const HatchPattern earth = HatchPattern(
    kind: HatchPatternKind.earth,
    spacingMeters: 0.08,
  );

  static const HatchPattern wood = HatchPattern(
    kind: HatchPatternKind.wood,
    spacingMeters: 0.03,
  );

  static const HatchPattern diagonal = HatchPattern(
    kind: HatchPatternKind.diagonal,
    spacingMeters: 0.05,
    angleRadians: 0.785398, // 45 deg
  );

  static const HatchPattern crossHatch = HatchPattern(
    kind: HatchPatternKind.crossHatch,
    spacingMeters: 0.05,
  );
}
