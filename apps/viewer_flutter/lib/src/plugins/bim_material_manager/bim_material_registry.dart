import 'dart:convert';
import 'package:flutter/material.dart';

import '../object_pattern_style/pattern_type.dart';
import 'bim_material_models.dart';

/// Central singleton registry for architectural BIM materials in the workspace.
class BimMaterialRegistry extends ChangeNotifier {
  BimMaterialRegistry._() {
    _initDefaults();
  }

  static final BimMaterialRegistry instance = BimMaterialRegistry._();

  final Map<int, BimMaterialDefinition> _materials = {};

  void _initDefaults() {
    final defaults = <BimMaterialDefinition>[
      const BimMaterialDefinition(
        id: 1,
        name: 'Qizil pishiq g‘isht M-150',
        category: 'G‘isht / Masonry',
        color: Color(0xFFB94A3E),
        patternType: ArchitecturalPatternType.brick,
        patternColor: Color(0x884A1C16),
        patternScale: 1.0,
        densityKgM3: 1800.0,
        thermalConductivityW_mK: 0.70,
        fireResistanceClass: 'REI 120',
        manufacturer: 'O‘zbekiston G‘isht Zavodi',
        costPerUnit: 120000.0,
        unitType: 'm²',
        description: 'Standart pishiq qizil g‘isht terilishi, qalinligi 250 mm.',
        tags: ['brick', 'masonry', 'structural', 'external'],
      ),
      const BimMaterialDefinition(
        id: 2,
        name: 'Mineral paxta (Minvata)',
        category: 'Izolyatsiya / Insulation',
        color: Color(0xFFFFD54F),
        patternType: ArchitecturalPatternType.diagonalHatch,
        patternColor: Color(0x99F57F17),
        patternScale: 1.1,
        densityKgM3: 120.0,
        thermalConductivityW_mK: 0.038,
        fireResistanceClass: 'A1 (Yonmaydi)',
        manufacturer: 'Knauf Insulation',
        costPerUnit: 45000.0,
        unitType: 'm²',
        description: 'Bazalt asosli yong‘inga chidamli issiqlik izolyatsiyasi.',
        tags: ['insulation', 'thermal', 'acoustic'],
      ),
      const BimMaterialDefinition(
        id: 3,
        name: 'Monolit temir-beton B25',
        category: 'Beton / Concrete',
        color: Color(0xFFB0BEC5),
        patternType: ArchitecturalPatternType.concreteStipple,
        patternColor: Color(0x6637474F),
        patternScale: 1.0,
        densityKgM3: 2400.0,
        thermalConductivityW_mK: 1.74,
        fireResistanceClass: 'REI 180',
        manufacturer: 'Toshkent Beton Markazi',
        costPerUnit: 850000.0,
        unitType: 'm³',
        description: 'Konstruktsion monolit armaturali og‘ir beton B25 (M350).',
        tags: ['concrete', 'structural', 'core'],
      ),
      const BimMaterialDefinition(
        id: 4,
        name: 'Gipsokarton va shpatlyovka',
        category: 'Ichki pardoz / Finishes',
        color: Color(0xFFF8FAFC),
        patternType: ArchitecturalPatternType.none,
        patternScale: 1.0,
        densityKgM3: 850.0,
        thermalConductivityW_mK: 0.25,
        fireResistanceClass: 'EI 30',
        manufacturer: 'Knauf Gips',
        costPerUnit: 32000.0,
        unitType: 'm²',
        description: 'Ichki devor va to‘siqlar uchun 12.5 mm gipsokarton listi.',
        tags: ['gypsum', 'finish', 'interior'],
      ),
      const BimMaterialDefinition(
        id: 5,
        name: 'Gazobeton blok D500',
        category: 'G‘isht / Masonry',
        color: Color(0xFFE2E8F0),
        patternType: ArchitecturalPatternType.concreteStipple,
        patternColor: Color(0x5564748B),
        patternScale: 1.2,
        densityKgM3: 500.0,
        thermalConductivityW_mK: 0.12,
        fireResistanceClass: 'REI 150',
        manufacturer: 'Ekopen Gazobeton',
        costPerUnit: 650000.0,
        unitType: 'm³',
        description: 'Energiya tejamkor avtoklav gazobeton bloklari.',
        tags: ['aerated', 'masonry', 'energy_efficient'],
      ),
      const BimMaterialDefinition(
        id: 6,
        name: 'Eman parketi / Laminat',
        category: 'Yog‘och / Wood',
        color: Color(0xFFC8965E),
        patternType: ArchitecturalPatternType.woodPlank,
        patternColor: Color(0x775D4037),
        patternScale: 1.0,
        densityKgM3: 720.0,
        thermalConductivityW_mK: 0.15,
        fireResistanceClass: 'B2',
        manufacturer: 'Tarkett Wood',
        costPerUnit: 220000.0,
        unitType: 'm²',
        description: 'Tabiiy eman teksturali pol qoplamasi.',
        tags: ['wood', 'parquet', 'floor'],
      ),
      const BimMaterialDefinition(
        id: 7,
        name: 'Shisha paket 24mm (Low-E)',
        category: 'Shisha / Glass',
        color: Color(0xFF339EEB),
        opacity: 0.35,
        patternType: ArchitecturalPatternType.none,
        densityKgM3: 2500.0,
        thermalConductivityW_mK: 1.10,
        fireResistanceClass: 'E 30',
        manufacturer: 'Artel Glass Systems',
        costPerUnit: 350000.0,
        unitType: 'm²',
        description: 'Ikki kamerali energiya tejamkor Low-E shisha paket va shisha devorlar.',
        tags: ['glass', 'window', 'wall', 'curtain_wall', 'transparent', 'shisha'],
      ),
      const BimMaterialDefinition(
        id: 8,
        name: 'Keramik kafel / Plitka',
        category: 'Ichki pardoz / Finishes',
        color: Color(0xFFECEFF1),
        patternType: ArchitecturalPatternType.tileGrid,
        patternColor: Color(0x6678909C),
        patternScale: 1.0,
        densityKgM3: 2000.0,
        thermalConductivityW_mK: 1.05,
        fireResistanceClass: 'A1',
        manufacturer: 'Kerama Marazzi',
        costPerUnit: 180000.0,
        unitType: 'm²',
        description: 'Sanitariya xonalari uchun 600x600 mm sirlangan plitka.',
        tags: ['tile', 'ceramic', 'finish'],
      ),
      const BimMaterialDefinition(
        id: 9,
        name: 'Konstruktsion po‘lat C245',
        category: 'Metall / Metal',
        color: Color(0xFF78909C),
        patternType: ArchitecturalPatternType.crossHatch,
        patternColor: Color(0x55263238),
        patternScale: 0.8,
        densityKgM3: 7850.0,
        thermalConductivityW_mK: 50.0,
        fireResistanceClass: 'R 15 (Himoyasiz)',
        manufacturer: 'Bekobod Metallurgiya Kombinati',
        costPerUnit: 14000000.0,
        unitType: 'm³',
        description: 'Bino karkasi, ustun va fermalar uchun qora prokat po‘lat.',
        tags: ['steel', 'metal', 'structural'],
      ),
      const BimMaterialDefinition(
        id: 10,
        name: 'Qum-sement suvoq (M-100)',
        category: 'Ichki pardoz / Finishes',
        color: Color(0xFFCFD8DC),
        patternType: ArchitecturalPatternType.concreteStipple,
        patternColor: Color(0x55546E7A),
        patternScale: 1.0,
        densityKgM3: 1600.0,
        thermalConductivityW_mK: 0.80,
        fireResistanceClass: 'A1',
        manufacturer: 'Mahalliy qorishma',
        costPerUnit: 18000.0,
        unitType: 'm²',
        description: 'Tashqi va ichki sirtlarni tekislash suvog‘i, 20 mm.',
        tags: ['plaster', 'cement', 'finish'],
      ),
    ];

    for (final mat in defaults) {
      _materials[mat.id] = mat;
    }
  }

  List<BimMaterialDefinition> getAllMaterials() => _materials.values.toList();

  BimMaterialDefinition? getMaterial(int id) => _materials[id];

  List<String> getAllCategories() {
    final set = <String>{'Barchasi'};
    for (final m in _materials.values) {
      set.add(m.category);
    }
    return set.toList();
  }

  void addMaterial(BimMaterialDefinition material) {
    _materials[material.id] = material;
    notifyListeners();
  }

  void updateMaterial(BimMaterialDefinition material) {
    _materials[material.id] = material;
    notifyListeners();
  }

  BimMaterialDefinition duplicateMaterial(int sourceId, {String? newName}) {
    final source = _materials[sourceId] ?? _materials.values.first;
    final nextId = (_materials.keys.fold(0, (max, id) => id > max ? id : max)) + 1;
    final copy = source.copyWith(
      id: nextId,
      name: newName ?? '${source.name} (Nusxa)',
    );
    _materials[nextId] = copy;
    notifyListeners();
    return copy;
  }

  bool deleteMaterial(int id) {
    if (_materials.length <= 1) return false;
    final removed = _materials.remove(id) != null;
    if (removed) notifyListeners();
    return removed;
  }

  List<BimMaterialDefinition> search(String query, {String? category}) {
    final q = query.trim().toLowerCase();
    return _materials.values.where((m) {
      final matchesQuery = q.isEmpty ||
          m.name.toLowerCase().contains(q) ||
          m.category.toLowerCase().contains(q) ||
          m.tags.any((t) => t.toLowerCase().contains(q));
      final matchesCategory = category == null ||
          category == 'Barchasi' ||
          m.category.toLowerCase() == category.toLowerCase();
      return matchesQuery && matchesCategory;
    }).toList();
  }

  String exportToJson() {
    final list = _materials.values.map((m) => m.toJson()).toList();
    return const JsonEncoder.withIndent('  ').convert(list);
  }

  int importFromJson(String jsonString) {
    try {
      final decoded = jsonDecode(jsonString);
      if (decoded is! List) return 0;
      var count = 0;
      for (final item in decoded) {
        if (item is Map) {
          final mat = BimMaterialDefinition.fromJson(item.cast<String, dynamic>());
          _materials[mat.id] = mat;
          count++;
        }
      }
      if (count > 0) notifyListeners();
      return count;
    } catch (_) {
      return 0;
    }
  }
}
