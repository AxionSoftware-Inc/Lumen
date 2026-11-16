import 'package:flutter/material.dart';

import '../object_pattern_style/object_pattern_style.dart';
import '../object_pattern_style/pattern_type.dart';

/// Engineering discipline domain for the material.
enum BimMaterialDiscipline {
  architecture, // Me'moriy (AR)
  structure,    // Konstruktsion (STR)
  mep,          // Muhandislik (MEP)
  generic,      // Umumiy
}

/// Full BIM Material Definition compliant with architectural specifications,
/// graphics PBR shading, procedural hatching, structural mechanics,
/// MEP systems, and cost estimation.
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
    this.discipline = BimMaterialDiscipline.architecture,
    this.roughness = 0.5,
    this.metallic = 0.0,
    this.compressiveStrengthMpa,
    this.elasticModulusGpa,
    this.mepSystemType = '',
    this.nominalDiameterMm,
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

  /// Engineering discipline domain
  final BimMaterialDiscipline discipline;

  /// PBR Rendering Properties
  final double roughness;
  final double metallic;

  /// Structural & Solid Mechanics Properties
  final double? compressiveStrengthMpa;
  final double? elasticModulusGpa;

  /// MEP Domain Properties
  final String mepSystemType;
  final double? nominalDiameterMm;

  String get disciplineLabel => switch (discipline) {
        BimMaterialDiscipline.architecture => "Me'moriy (AR)",
        BimMaterialDiscipline.structure => "Konstruktsiya (STR)",
        BimMaterialDiscipline.mep => "Muhandislik (MEP)",
        BimMaterialDiscipline.generic => "Umumiy",
      };

  String get disciplineBadge => switch (discipline) {
        BimMaterialDiscipline.architecture => "AR",
        BimMaterialDiscipline.structure => "STR",
        BimMaterialDiscipline.mep => "MEP",
        BimMaterialDiscipline.generic => "GEN",
      };

  Color get disciplineBadgeColor => switch (discipline) {
        BimMaterialDiscipline.architecture => const Color(0xFF0288D1),
        BimMaterialDiscipline.structure => const Color(0xFFE65100),
        BimMaterialDiscipline.mep => const Color(0xFF2E7D32),
        BimMaterialDiscipline.generic => const Color(0xFF546E7A),
      };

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
    BimMaterialDiscipline? discipline,
    double? roughness,
    double? metallic,
    double? compressiveStrengthMpa,
    double? elasticModulusGpa,
    String? mepSystemType,
    double? nominalDiameterMm,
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
      discipline: discipline ?? this.discipline,
      roughness: roughness ?? this.roughness,
      metallic: metallic ?? this.metallic,
      compressiveStrengthMpa:
          compressiveStrengthMpa ?? this.compressiveStrengthMpa,
      elasticModulusGpa: elasticModulusGpa ?? this.elasticModulusGpa,
      mepSystemType: mepSystemType ?? this.mepSystemType,
      nominalDiameterMm: nominalDiameterMm ?? this.nominalDiameterMm,
    );
  }

  ObjectPatternStyle toPatternStyle() {
    return ObjectPatternStyle(
      fillColor: color,
      patternType: patternType,
      patternColor: patternColor,
      scale: patternScale,
      opacity: opacity,
      angleDegrees: patternAngle,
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
        'discipline': discipline.index,
        'roughness': roughness,
        'metallic': metallic,
        if (compressiveStrengthMpa != null)
          'compressive_strength_mpa': compressiveStrengthMpa,
        if (elasticModulusGpa != null)
          'elastic_modulus_gpa': elasticModulusGpa,
        'mep_system_type': mepSystemType,
        if (nominalDiameterMm != null)
          'nominal_diameter_mm': nominalDiameterMm,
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
      discipline: json['discipline'] != null &&
              (json['discipline'] as int) < BimMaterialDiscipline.values.length
          ? BimMaterialDiscipline.values[json['discipline'] as int]
          : BimMaterialDiscipline.architecture,
      roughness: (json['roughness'] as num?)?.toDouble() ?? 0.5,
      metallic: (json['metallic'] as num?)?.toDouble() ?? 0.0,
      compressiveStrengthMpa:
          (json['compressive_strength_mpa'] as num?)?.toDouble(),
      elasticModulusGpa: (json['elastic_modulus_gpa'] as num?)?.toDouble(),
      mepSystemType: json['mep_system_type'] as String? ?? '',
      nominalDiameterMm: (json['nominal_diameter_mm'] as num?)?.toDouble(),
    );
  }
}
