import 'package:flutter/material.dart';

import 'pattern_type.dart';

/// Immutable visual style defining the surface color, texture pattern,
/// and line graphics for an individual BIM element or category.
@immutable
class ObjectPatternStyle {
  const ObjectPatternStyle({
    this.fillColor,
    this.patternType = ArchitecturalPatternType.none,
    this.patternColor,
    this.scale = 1.0,
    this.strokeWidth = 1.0,
    this.opacity = 1.0,
    this.angleDegrees = 0.0,
  });

  /// Base solid surface color.
  final Color? fillColor;

  /// Architectural hatch or texture pattern type.
  final ArchitecturalPatternType patternType;

  /// Color used for pattern strokes, ticks, or dots.
  /// If null, a contrasting tint derived from [fillColor] or theme is used.
  final Color? patternColor;

  /// Density and physical spacing scale factor (0.25x to 4.0x).
  /// 1.0 is standard architectural scale (e.g., 250mm brick, 600mm tile).
  final double scale;

  /// Stroke width for pattern lines in device pixels.
  final double strokeWidth;

  /// Surface transparency (0.0 fully transparent to 1.0 fully opaque).
  final double opacity;

  /// Custom rotation angle in degrees for the hatch lines.
  final double angleDegrees;

  /// Whether a visible hatch pattern is configured.
  bool get hasPattern => patternType != ArchitecturalPatternType.none;

  /// Resolves the pattern stroke color relative to the given base background color.
  Color resolvePatternColor([Color? fallbackBackground]) {
    if (patternColor != null) {
      return patternColor!;
    }
    final bg = fillColor ?? fallbackBackground ?? const Color(0xFFE2E8F0);
    // If background is dark, use light lines; if light, use dark lines.
    final luminance = bg.computeLuminance();
    if (luminance > 0.5) {
      return const Color(0x772D3748);
    } else {
      return const Color(0x88F8FAFC);
    }
  }

  /// Preset: Qizil pishiq g'isht (Red Clay Brickwork)
  static const ObjectPatternStyle redBrick = ObjectPatternStyle(
    fillColor: Color(0xFFB94A3E),
    patternType: ArchitecturalPatternType.brick,
    patternColor: Color(0x884A1C16),
    scale: 1.0,
    strokeWidth: 1.0,
  );

  /// Preset: Oq sanitariya kafeli / plitka (White Ceramic Tile Grid)
  static const ObjectPatternStyle whiteTile = ObjectPatternStyle(
    fillColor: Color(0xFFF1F5F9),
    patternType: ArchitecturalPatternType.tileGrid,
    patternColor: Color(0x6664748B),
    scale: 1.2,
    strokeWidth: 0.9,
  );

  /// Preset: Eman parketi / laminat (Warm Oak Wood Parquet)
  static const ObjectPatternStyle oakParquet = ObjectPatternStyle(
    fillColor: Color(0xFFC8965E),
    patternType: ArchitecturalPatternType.woodPlank,
    patternColor: Color(0x665C3814),
    scale: 1.1,
    strokeWidth: 1.0,
  );

  /// Preset: To'q kulrang shifer tom (Dark Slate Shifer Roof)
  static const ObjectPatternStyle slateShifer = ObjectPatternStyle(
    fillColor: Color(0xFF334155),
    patternType: ArchitecturalPatternType.roofRibbed,
    patternColor: Color(0x9994A3B8),
    scale: 1.0,
    strokeWidth: 1.2,
  );

  /// Preset: Moviy metall profnastil (Corrugated Blue Metal Sheet)
  static const ObjectPatternStyle blueProfnastil = ObjectPatternStyle(
    fillColor: Color(0xFF1E3A8A),
    patternType: ArchitecturalPatternType.roofRibbed,
    patternColor: Color(0x9993C5FD),
    scale: 0.85,
    strokeWidth: 1.1,
  );

  /// Preset: Arxitektura betoni (Smooth Architectural Concrete)
  static const ObjectPatternStyle rawConcrete = ObjectPatternStyle(
    fillColor: Color(0xFFCBD5E1),
    patternType: ArchitecturalPatternType.concreteStipple,
    patternColor: Color(0x88475569),
    scale: 1.0,
    strokeWidth: 1.0,
  );

  /// Preset: 45° Chizma qiya shtrix (Architectural 45° Hatch)
  static const ObjectPatternStyle cadHatch = ObjectPatternStyle(
    fillColor: Color(0xFFF8FAFC),
    patternType: ArchitecturalPatternType.diagonalHatch,
    patternColor: Color(0x77334155),
    scale: 1.0,
    strokeWidth: 0.85,
    angleDegrees: 45.0,
  );

  /// Preset: Armstrong osma shift (Acoustic Ceiling Grid 60x60)
  static const ObjectPatternStyle armstrongCeiling = ObjectPatternStyle(
    fillColor: Color(0xFFF8FAFC),
    patternType: ArchitecturalPatternType.tileGrid,
    patternColor: Color(0x5594A3B8),
    scale: 1.5,
    strokeWidth: 0.8,
  );

  /// Preset: Archa parket (Herringbone Wood)
  static const ObjectPatternStyle herringboneWood = ObjectPatternStyle(
    fillColor: Color(0xFFB47846),
    patternType: ArchitecturalPatternType.herringbone,
    patternColor: Color(0x664A2608),
    scale: 1.0,
    strokeWidth: 1.0,
  );

  ObjectPatternStyle copyWith({
    Color? fillColor,
    ArchitecturalPatternType? patternType,
    Color? patternColor,
    double? scale,
    double? strokeWidth,
    double? opacity,
    double? angleDegrees,
    bool clearPattern = false,
  }) {
    return ObjectPatternStyle(
      fillColor: fillColor ?? this.fillColor,
      patternType:
          clearPattern ? ArchitecturalPatternType.none : (patternType ?? this.patternType),
      patternColor: patternColor ?? this.patternColor,
      scale: scale ?? this.scale,
      strokeWidth: strokeWidth ?? this.strokeWidth,
      opacity: opacity ?? this.opacity,
      angleDegrees: angleDegrees ?? this.angleDegrees,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
        if (fillColor != null) 'fill_color': fillColor!.toARGB32(),
        'pattern_type': patternType.name,
        if (patternColor != null) 'pattern_color': patternColor!.toARGB32(),
        'scale': scale,
        'stroke_width': strokeWidth,
        'opacity': opacity,
        'angle_degrees': angleDegrees,
      };

  static ObjectPatternStyle? fromJson(Object? json) {
    if (json is! Map) return null;
    final fillRaw = json['fill_color'];
    final patternRaw = json['pattern_color'];
    final typeName = json['pattern_type'] as String?;
    final scaleVal = (json['scale'] as num?)?.toDouble() ?? 1.0;
    final strokeVal = (json['stroke_width'] as num?)?.toDouble() ?? 1.0;
    final opacityVal = (json['opacity'] as num?)?.toDouble() ?? 1.0;
    final angleVal = (json['angle_degrees'] as num?)?.toDouble() ?? 0.0;

    final type = ArchitecturalPatternType.values.firstWhere(
      (e) => e.name == typeName,
      orElse: () => ArchitecturalPatternType.none,
    );

    return ObjectPatternStyle(
      fillColor: fillRaw is int ? Color(fillRaw) : null,
      patternType: type,
      patternColor: patternRaw is int ? Color(patternRaw) : null,
      scale: scaleVal,
      strokeWidth: strokeVal,
      opacity: opacityVal,
      angleDegrees: angleVal,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ObjectPatternStyle &&
        other.fillColor == fillColor &&
        other.patternType == patternType &&
        other.patternColor == patternColor &&
        other.scale == scale &&
        other.strokeWidth == strokeWidth &&
        other.opacity == opacity &&
        other.angleDegrees == angleDegrees;
  }

  @override
  int get hashCode => Object.hash(
        fillColor,
        patternType,
        patternColor,
        scale,
        strokeWidth,
        opacity,
        angleDegrees,
      );
}
