import 'package:flutter/material.dart';
import '../../core/domain/assemblies/wall_type_catalog.dart';

/// Physical and thermal characteristics of a BIM material layer.
class LayerPhysicalProperties {
  const LayerPhysicalProperties({
    this.densityKgM3 = 1800.0,
    this.thermalConductivityW_mK = 0.81, // Lambda λ (W/m·K)
    this.specificHeatCapacityJ_kgK = 880.0,
    this.fireResistanceClass = 'EI 60',
    this.embodiedCarbonKgCO2_kg = 0.24,
  });

  /// Density in kg/m³
  final double densityKgM3;

  /// Thermal conductivity λ (W/m·K)
  final double thermalConductivityW_mK;

  /// Specific heat capacity (J/kg·K)
  final double specificHeatCapacityJ_kgK;

  /// Fire rating / resistance class (e.g. EI 30, EI 60, REI 120, Non-combustible A1)
  final String fireResistanceClass;

  /// Embodied carbon (kg CO2e per kg) for green building sustainability analysis
  final double embodiedCarbonKgCO2_kg;

  /// Thermal resistance R = d / λ (m²·K/W) for layer of thickness d meters
  double calculateRValue(double thicknessMeters) {
    if (thermalConductivityW_mK <= 0) return 0.0;
    return thicknessMeters / thermalConductivityW_mK;
  }

  /// Mass per square meter (kg/m²) = density * thickness
  double calculateMassPerArea(double thicknessMeters) {
    return densityKgM3 * thicknessMeters;
  }

  LayerPhysicalProperties copyWith({
    double? densityKgM3,
    double? thermalConductivityW_mK,
    double? specificHeatCapacityJ_kgK,
    String? fireResistanceClass,
    double? embodiedCarbonKgCO2_kg,
  }) {
    return LayerPhysicalProperties(
      densityKgM3: densityKgM3 ?? this.densityKgM3,
      thermalConductivityW_mK:
          thermalConductivityW_mK ?? this.thermalConductivityW_mK,
      specificHeatCapacityJ_kgK:
          specificHeatCapacityJ_kgK ?? this.specificHeatCapacityJ_kgK,
      fireResistanceClass: fireResistanceClass ?? this.fireResistanceClass,
      embodiedCarbonKgCO2_kg:
          embodiedCarbonKgCO2_kg ?? this.embodiedCarbonKgCO2_kg,
    );
  }

  Map<String, dynamic> toJson() => {
        'density_kg_m3': densityKgM3,
        'thermal_conductivity_w_mk': thermalConductivityW_mK,
        'specific_heat_capacity_j_kgk': specificHeatCapacityJ_kgK,
        'fire_resistance_class': fireResistanceClass,
        'embodied_carbon_kg_co2_kg': embodiedCarbonKgCO2_kg,
      };

  factory LayerPhysicalProperties.fromJson(Map<String, dynamic> json) {
    return LayerPhysicalProperties(
      densityKgM3: (json['density_kg_m3'] as num?)?.toDouble() ?? 1800.0,
      thermalConductivityW_mK:
          (json['thermal_conductivity_w_mk'] as num?)?.toDouble() ?? 0.81,
      specificHeatCapacityJ_kgK:
          (json['specific_heat_capacity_j_kgk'] as num?)?.toDouble() ?? 880.0,
      fireResistanceClass:
          json['fire_resistance_class']?.toString() ?? 'EI 60',
      embodiedCarbonKgCO2_kg:
          (json['embodied_carbon_kg_co2_kg'] as num?)?.toDouble() ?? 0.24,
    );
  }
}

/// Semantic BIM wall layer description for authoring and multi-layer assemblies.
class WallLayerItem {
  WallLayerItem({
    required this.id,
    required this.name,
    required this.materialId,
    required this.materialName,
    required this.thicknessMeters,
    required this.function,
    this.color = const Color(0xFFBDBDBD),
    this.structural = false,
    this.wrapsOpenings = true,
    this.wrapsEnds = true,
    this.physicalProperties = const LayerPhysicalProperties(),
  });

  final String id;
  String name;
  int materialId;
  String materialName;
  double thicknessMeters;
  AssemblyLayerFunction function;
  Color color;
  bool structural;
  bool wrapsOpenings;
  bool wrapsEnds;
  LayerPhysicalProperties physicalProperties;

  double get thicknessMm => thicknessMeters * 1000.0;
  set thicknessMm(double mm) => thicknessMeters = mm / 1000.0;

  /// R-Value of this individual layer (m²·K/W)
  double get rValue => physicalProperties.calculateRValue(thicknessMeters);

  /// Weight per square meter (kg/m²)
  double get weightKgM2 => physicalProperties.calculateMassPerArea(thicknessMeters);

  AssemblyLayerDefinition toAssemblyLayerDefinition() {
    return AssemblyLayerDefinition(
      materialId: materialId > 0 ? materialId : 1,
      thicknessMeters: thicknessMeters,
      function: function,
      priority: structural ? 100 : 50,
      structural: structural,
      side: function == AssemblyLayerFunction.interiorFinish
          ? AssemblyLayerSide.interior
          : (function == AssemblyLayerFunction.exteriorFinish
              ? AssemblyLayerSide.exterior
              : AssemblyLayerSide.unspecified),
      wrapsOpenings: wrapsOpenings,
      wrapsEnds: wrapsEnds,
    );
  }

  WallLayerItem copyWith({
    String? name,
    int? materialId,
    String? materialName,
    double? thicknessMeters,
    AssemblyLayerFunction? function,
    Color? color,
    bool? structural,
    bool? wrapsOpenings,
    bool? wrapsEnds,
    LayerPhysicalProperties? physicalProperties,
  }) {
    return WallLayerItem(
      id: id,
      name: name ?? this.name,
      materialId: materialId ?? this.materialId,
      materialName: materialName ?? this.materialName,
      thicknessMeters: thicknessMeters ?? this.thicknessMeters,
      function: function ?? this.function,
      color: color ?? this.color,
      structural: structural ?? this.structural,
      wrapsOpenings: wrapsOpenings ?? this.wrapsOpenings,
      wrapsEnds: wrapsEnds ?? this.wrapsEnds,
      physicalProperties: physicalProperties ?? this.physicalProperties,
    );
  }
}

/// Standard architectural compound wall templates adhering to GOST and Eurocode BIM standards.
class StandardWallAssemblyTemplates {
  const StandardWallAssemblyTemplates._();

  /// 1. Standart g'ishtli ko'p qatlamli devor (390 mm)
  static List<WallLayerItem> brickInsulated() {
    return [
      WallLayerItem(
        id: 'layer_ext_finish',
        name: 'Tashqi fasad suvoq',
        materialId: 1,
        materialName: 'Fasad suvoq',
        thicknessMeters: 0.02, // 20 mm
        function: AssemblyLayerFunction.exteriorFinish,
        color: const Color(0xFFE0E0E0),
        physicalProperties: const LayerPhysicalProperties(
          densityKgM3: 1600.0,
          thermalConductivityW_mK: 0.70,
          fireResistanceClass: 'A1 (Yonmaydi)',
        ),
      ),
      WallLayerItem(
        id: 'layer_insulation',
        name: 'Mineral paxta (Bazalt izolyatsiya)',
        materialId: 2,
        materialName: 'Bazalt minvata',
        thicknessMeters: 0.10, // 100 mm
        function: AssemblyLayerFunction.insulation,
        color: const Color(0xFFFFD54F), // Yellow insulation
        physicalProperties: const LayerPhysicalProperties(
          densityKgM3: 120.0,
          thermalConductivityW_mK: 0.038, // high thermal efficiency
          fireResistanceClass: 'A1 (Yonmaydi)',
        ),
      ),
      WallLayerItem(
        id: 'layer_brick_core',
        name: 'Pishiq g\'isht (Asosiy devor)',
        materialId: 3,
        materialName: 'Pishiq qizil g\'isht',
        thicknessMeters: 0.25, // 250 mm
        function: AssemblyLayerFunction.core,
        color: const Color(0xFFD32F2F), // Brick red
        structural: true,
        physicalProperties: const LayerPhysicalProperties(
          densityKgM3: 1800.0,
          thermalConductivityW_mK: 0.81,
          fireResistanceClass: 'REI 120',
        ),
      ),
      WallLayerItem(
        id: 'layer_int_finish',
        name: 'Ichki gips suvoq',
        materialId: 4,
        materialName: 'Gipsli suvoq',
        thicknessMeters: 0.02, // 20 mm
        function: AssemblyLayerFunction.interiorFinish,
        color: const Color(0xFFF5F5F5),
        physicalProperties: const LayerPhysicalProperties(
          densityKgM3: 1000.0,
          thermalConductivityW_mK: 0.35,
          fireResistanceClass: 'EI 30',
        ),
      ),
    ];
  }

  /// 2. Gazobeton blokli energiya tejamkor devor (385 mm)
  static List<WallLayerItem> aeratedConcrete() {
    return [
      WallLayerItem(
        id: 'layer_klinker',
        name: 'Klinker g\'isht / Fasad plitasi',
        materialId: 1,
        materialName: 'Klinker',
        thicknessMeters: 0.035, // 35 mm
        function: AssemblyLayerFunction.exteriorFinish,
        color: const Color(0xFFB71C1C),
        physicalProperties: const LayerPhysicalProperties(
          densityKgM3: 1900.0,
          thermalConductivityW_mK: 1.05,
          fireResistanceClass: 'A1',
        ),
      ),
      WallLayerItem(
        id: 'layer_insul',
        name: 'Issiqlik izolyatsiyasi (Penoizol)',
        materialId: 2,
        materialName: 'Issiqlik izolyatsiya',
        thicknessMeters: 0.05, // 50 mm
        function: AssemblyLayerFunction.insulation,
        color: const Color(0xFFFFCA28),
        physicalProperties: const LayerPhysicalProperties(
          densityKgM3: 35.0,
          thermalConductivityW_mK: 0.035,
          fireResistanceClass: 'B1',
        ),
      ),
      WallLayerItem(
        id: 'layer_aerated_core',
        name: 'Gazobeton D500 bloklari',
        materialId: 3,
        materialName: 'Gazobeton D500',
        thicknessMeters: 0.285, // 285 mm
        function: AssemblyLayerFunction.core,
        color: const Color(0xFFB0BEC5), // Light blue-grey
        structural: true,
        physicalProperties: const LayerPhysicalProperties(
          densityKgM3: 500.0,
          thermalConductivityW_mK: 0.12,
          fireResistanceClass: 'REI 180',
        ),
      ),
      WallLayerItem(
        id: 'layer_int_plaster',
        name: 'Ichki pardoz suvoq',
        materialId: 4,
        materialName: 'Suvoq',
        thicknessMeters: 0.015, // 15 mm
        function: AssemblyLayerFunction.interiorFinish,
        color: const Color(0xFFFAFAFA),
        physicalProperties: const LayerPhysicalProperties(
          densityKgM3: 1000.0,
          thermalConductivityW_mK: 0.35,
          fireResistanceClass: 'EI 30',
        ),
      ),
    ];
  }

  /// 3. Ichki xonalararo gipsokarton to'siq (100 mm)
  static List<WallLayerItem> drywallPartition() {
    return [
      WallLayerItem(
        id: 'layer_gkl_1',
        name: 'Gipsokarton (GKL) 12.5mm',
        materialId: 1,
        materialName: 'Gipsokarton',
        thicknessMeters: 0.0125, // 12.5 mm
        function: AssemblyLayerFunction.interiorFinish,
        color: const Color(0xFFE8EAF6),
        physicalProperties: const LayerPhysicalProperties(
          densityKgM3: 800.0,
          thermalConductivityW_mK: 0.25,
          fireResistanceClass: 'EI 30',
        ),
      ),
      WallLayerItem(
        id: 'layer_stud_cavity',
        name: 'Metall karkas + Akustik mineral paxta',
        materialId: 2,
        materialName: 'Akustik izolyatsiya',
        thicknessMeters: 0.075, // 75 mm
        function: AssemblyLayerFunction.core,
        color: const Color(0xFFFFF9C4),
        structural: false,
        physicalProperties: const LayerPhysicalProperties(
          densityKgM3: 45.0,
          thermalConductivityW_mK: 0.040,
          fireResistanceClass: 'A1',
        ),
      ),
      WallLayerItem(
        id: 'layer_gkl_2',
        name: 'Gipsokarton (GKL) 12.5mm',
        materialId: 1,
        materialName: 'Gipsokarton',
        thicknessMeters: 0.0125, // 12.5 mm
        function: AssemblyLayerFunction.interiorFinish,
        color: const Color(0xFFE8EAF6),
        physicalProperties: const LayerPhysicalProperties(
          densityKgM3: 800.0,
          thermalConductivityW_mK: 0.25,
          fireResistanceClass: 'EI 30',
        ),
      ),
    ];
  }

  /// 4. 5 qatlamli zamonaviy kompozit devor (385 mm)
  /// Fasad suvoq va bo'yoq + Mineral paxta + Pishiq g'isht + Gipsokarton + Ichki akril bo'yoq
  static List<WallLayerItem> fiveLayerCompositeWall() {
    return [
      WallLayerItem(
        id: 'layer_ext_render_paint',
        name: 'Tashqi fasad suvoq va bo‘yoq',
        materialId: 21,
        materialName: 'Tashqi fasad suvoq va bo‘yoq',
        thicknessMeters: 0.02, // 20 mm
        function: AssemblyLayerFunction.exteriorFinish,
        color: const Color(0xFFCFD8DC),
        physicalProperties: const LayerPhysicalProperties(
          densityKgM3: 1600.0,
          thermalConductivityW_mK: 0.70,
          fireResistanceClass: 'A1 (Yonmaydi)',
        ),
      ),
      WallLayerItem(
        id: 'layer_minwool',
        name: 'Mineral paxta (Bazalt Minvata)',
        materialId: 2,
        materialName: 'Mineral paxta (Minvata)',
        thicknessMeters: 0.10, // 100 mm
        function: AssemblyLayerFunction.insulation,
        color: const Color(0xFFFFD54F),
        physicalProperties: const LayerPhysicalProperties(
          densityKgM3: 120.0,
          thermalConductivityW_mK: 0.038,
          fireResistanceClass: 'A1 (Yonmaydi)',
        ),
      ),
      WallLayerItem(
        id: 'layer_brick_structural',
        name: 'Qizil pishiq g‘isht M-150',
        materialId: 1,
        materialName: 'Qizil pishiq g‘isht M-150',
        thicknessMeters: 0.25, // 250 mm
        function: AssemblyLayerFunction.core,
        color: const Color(0xFFB94A3E),
        structural: true,
        physicalProperties: const LayerPhysicalProperties(
          densityKgM3: 1800.0,
          thermalConductivityW_mK: 0.70,
          fireResistanceClass: 'REI 120',
        ),
      ),
      WallLayerItem(
        id: 'layer_gypsum_board',
        name: 'Gipsokarton va shpatlyovka',
        materialId: 4,
        materialName: 'Gipsokarton va shpatlyovka',
        thicknessMeters: 0.0125, // 12.5 mm
        function: AssemblyLayerFunction.interiorFinish,
        color: const Color(0xFFF8FAFC),
        physicalProperties: const LayerPhysicalProperties(
          densityKgM3: 850.0,
          thermalConductivityW_mK: 0.25,
          fireResistanceClass: 'EI 30',
        ),
      ),
      WallLayerItem(
        id: 'layer_acrylic_paint',
        name: 'Ichki akril bo‘yoq',
        materialId: 17,
        materialName: 'Ichki akril bo‘yoq',
        thicknessMeters: 0.0025, // 2.5 mm
        function: AssemblyLayerFunction.interiorFinish,
        color: const Color(0xFFF1F5F9),
        physicalProperties: const LayerPhysicalProperties(
          densityKgM3: 1350.0,
          thermalConductivityW_mK: 0.28,
          fireResistanceClass: 'B1',
        ),
      ),
    ];
  }
}
