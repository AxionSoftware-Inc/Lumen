import 'package:flutter/material.dart';

import '../object_pattern_style/pattern_type.dart';

/// Full BIM Material Definition compliant with architectural specifications,
/// graphics shading, procedural hatching, thermal physics, and cost estimation.
@immutable
class BimMaterialDefinition {
  const BimMaterialDefinition({
    required this.id,
    required this.name,
    required this.category,
    required this.color,
    this.opacity = 1.0,
    this.patternType = ArchitecturalPatternType.none,
    this.patternColor,
    this.patternScale = 1.0,
    this.patternAngle = 0.0,
    this.densityKgM3 = 1800.0,
    this.thermalConductivityW_mK = 0.70,
    this.fireResistanceClass = 'A1',
    this.manufacturer = '',
    this.costPerUnit = 0.0,
    this.unitType = 'm²',
    this.description = '',
    this.tags = const <String>[],
  });

  final int id;
  final String name;
  final String category;
  final Color color;
  final double opacity;
  final ArchitecturalPatternType patternType;
  final Color? patternColor;
  final double patternScale;
  final double patternAngle;
  final double densityKgM3;
  final double thermalConductivityW_mK;
  final String fireResistanceClass;
  final String manufacturer;
  final double costPerUnit;
  final String unitType;
  final String description;
  final List<String> tags;

  BimMaterialDefinition copyWith({
    int? id,
    String? name,
    String? category,
    Color? color,
    double? opacity,
    ArchitecturalPatternType? patternType,
    Color? patternColor,
    double? patternScale,
    double? patternAngle,
    double? densityKgM3,
    double? thermalConductivityW_mK,
    String? fireResistanceClass,
    String? manufacturer,
    double? costPerUnit,
    String? unitType,
    String? description,
    List<String>? tags,
  }) {
    return BimMaterialDefinition(
      id: id ?? this.id,
      name: name ?? this.name,
      category: category ?? this.category,
      color: color ?? this.color,
      opacity: opacity ?? this.opacity,
      patternType: patternType ?? this.patternType,
      patternColor: patternColor ?? this.patternColor,
      patternScale: patternScale ?? this.patternScale,
      patternAngle: patternAngle ?? this.patternAngle,
      densityKgM3: densityKgM3 ?? this.densityKgM3,
      thermalConductivityW_mK:
          thermalConductivityW_mK ?? this.thermalConductivityW_mK,
      fireResistanceClass: fireResistanceClass ?? this.fireResistanceClass,
      manufacturer: manufacturer ?? this.manufacturer,
      costPerUnit: costPerUnit ?? this.costPerUnit,
      unitType: unitType ?? this.unitType,
      description: description ?? this.description,
      tags: tags ?? this.tags,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'category': category,
        'color': color.toARGB32(),
        'opacity': opacity,
        'pattern_type': patternType.index,
        'pattern_color': patternColor?.toARGB32(),
        'pattern_scale': patternScale,
        'pattern_angle': patternAngle,
        'density_kg_m3': densityKgM3,
        'thermal_conductivity': thermalConductivityW_mK,
        'fire_resistance_class': fireResistanceClass,
        'manufacturer': manufacturer,
        'cost_per_unit': costPerUnit,
        'unit_type': unitType,
        'description': description,
        'tags': tags,
      };

  factory BimMaterialDefinition.fromJson(Map<String, dynamic> json) {
    return BimMaterialDefinition(
      id: json['id'] as int? ?? 1,
      name: json['name'] as String? ?? 'Yangi material',
      category: json['category'] as String? ?? 'General',
      color: json['color'] != null
          ? Color(json['color'] as int)
          : const Color(0xFFB0B7C3),
      opacity: (json['opacity'] as num?)?.toDouble() ?? 1.0,
      patternType: json['pattern_type'] != null &&
              (json['pattern_type'] as int) < ArchitecturalPatternType.values.length
          ? ArchitecturalPatternType.values[json['pattern_type'] as int]
          : ArchitecturalPatternType.none,
      patternColor: json['pattern_color'] != null
          ? Color(json['pattern_color'] as int)
          : null,
      patternScale: (json['pattern_scale'] as num?)?.toDouble() ?? 1.0,
      patternAngle: (json['pattern_angle'] as num?)?.toDouble() ?? 0.0,
      densityKgM3: (json['density_kg_m3'] as num?)?.toDouble() ?? 1800.0,
      thermalConductivityW_mK:
          (json['thermal_conductivity'] as num?)?.toDouble() ?? 0.70,
      fireResistanceClass:
          json['fire_resistance_class'] as String? ?? 'A1',
      manufacturer: json['manufacturer'] as String? ?? '',
      costPerUnit: (json['cost_per_unit'] as num?)?.toDouble() ?? 0.0,
      unitType: json['unit_type'] as String? ?? 'm²',
      description: json['description'] as String? ?? '',
      tags: (json['tags'] as List?)?.map((e) => e.toString()).toList() ??
          const <String>[],
    );
  }
}
