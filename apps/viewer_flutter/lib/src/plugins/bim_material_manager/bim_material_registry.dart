import 'dart:convert';
import 'package:flutter/material.dart';

import '../object_pattern_style/pattern_type.dart';
import 'bim_material_models.dart';

/// Central singleton registry for architectural, structural, and MEP BIM materials.
class BimMaterialRegistry extends ChangeNotifier {
  BimMaterialRegistry._() {
    _initDefaults();
  }

  static final BimMaterialRegistry instance = BimMaterialRegistry._();

  final Map<int, BimMaterialDefinition> _materials = {};

  void _initDefaults() {
    final defaults = <BimMaterialDefinition>[
      // 1. G'isht / Masonry (STR / AR)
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
        tags: ['brick', 'masonry', 'structural', 'external', 'g‘isht'],
        discipline: BimMaterialDiscipline.structure,
        compressiveStrengthMpa: 15.0,
        elasticModulusGpa: 2.5,
      ),

      // 2. Izolyatsiya / Thermal (AR)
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
        tags: ['insulation', 'thermal', 'acoustic', 'minvata'],
        discipline: BimMaterialDiscipline.architecture,
      ),

      // 3. Konstruksion Temir-beton B25 (STR)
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
        tags: ['concrete', 'structural', 'core', 'beton', 'b25'],
        discipline: BimMaterialDiscipline.structure,
        compressiveStrengthMpa: 25.0,
        elasticModulusGpa: 30.0,
      ),

      // 4. Gipsokarton (AR)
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
        discipline: BimMaterialDiscipline.architecture,
      ),

      // 5. Gazobeton D500 (STR / AR)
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
        discipline: BimMaterialDiscipline.structure,
        compressiveStrengthMpa: 3.5,
        elasticModulusGpa: 1.8,
      ),

      // 6. Yog'och / Parket (AR)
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
        discipline: BimMaterialDiscipline.architecture,
        elasticModulusGpa: 11.0,
      ),

      // 7. Shisha paket / Curtain wall (AR)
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
        discipline: BimMaterialDiscipline.architecture,
        roughness: 0.05,
      ),

      // 8. Keramik kafel (AR)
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
        discipline: BimMaterialDiscipline.architecture,
      ),

      // 9. Konstruktsion po‘lat C245 (STR)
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
        discipline: BimMaterialDiscipline.structure,
        compressiveStrengthMpa: 245.0,
        elasticModulusGpa: 206.0,
        metallic: 0.85,
      ),

      // 10. Suvoq / Plaster (AR)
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
        discipline: BimMaterialDiscipline.architecture,
      ),

      // 11. MEP - Polipropilen quvur PPR-PN20 (Issiq va sovuq suv ta'minoti)
      const BimMaterialDefinition(
        id: 11,
        name: 'PPR-PN20 Polipropilen quvur',
        category: 'Plastik / Santexnika',
        color: Color(0xFF43A047),
        patternType: ArchitecturalPatternType.none,
        densityKgM3: 910.0,
        thermalConductivityW_mK: 0.24,
        fireResistanceClass: 'B2',
        manufacturer: 'Akfa Piping Systems',
        costPerUnit: 15000.0,
        unitType: 'm',
        description: 'Ichki ichimlik va issiq suv tizimi uchun PN20 polipropilen quvur.',
        tags: ['mep', 'pipe', 'plumbing', 'water', 'ppr', 'santexnika'],
        discipline: BimMaterialDiscipline.mep,
        mepSystemType: 'Domestic Water (Suv ta’minoti)',
        nominalDiameterMm: 25.0,
      ),

      // 12. MEP - Ventilyatsiya tunuka kanali (HVAC Galvanized Steel Duct)
      const BimMaterialDefinition(
        id: 12,
        name: 'Galvanizatsiyalangan tunuka 0.7mm',
        category: 'Metall / HVAC',
        color: Color(0xFFB0BEC5),
        patternType: ArchitecturalPatternType.crossHatch,
        patternColor: Color(0x4437474F),
        densityKgM3: 7850.0,
        thermalConductivityW_mK: 52.0,
        fireResistanceClass: 'A1 (Yonmaydi)',
        manufacturer: 'Toshkent Ventzavod',
        costPerUnit: 95000.0,
        unitType: 'm²',
        description: 'Markaziy havo almashtirish va konditsionerlik havovodi (Ductwork).',
        tags: ['mep', 'hvac', 'duct', 'ventilation', 'ventilyatsiya'],
        discipline: BimMaterialDiscipline.mep,
        mepSystemType: 'HVAC Air Duct (Havovod)',
        metallic: 0.9,
        roughness: 0.2,
      ),

      // 13. MEP - PVX Kanalizatsiya quvuri Ø110
      const BimMaterialDefinition(
        id: 13,
        name: 'PVX Kanalizatsiya quvuri Ø110',
        category: 'Plastik / Santexnika',
        color: Color(0xFF78909C),
        patternType: ArchitecturalPatternType.none,
        densityKgM3: 1400.0,
        thermalConductivityW_mK: 0.16,
        fireResistanceClass: 'B1',
        manufacturer: 'Pikoplast',
        costPerUnit: 38000.0,
        unitType: 'm',
        description: 'Maishiy oqova va kanalizatsiya tarmog‘i quvurlari.',
        tags: ['mep', 'drainage', 'sewage', 'pvc', 'kanalizatsiya'],
        discipline: BimMaterialDiscipline.mep,
        mepSystemType: 'Sanitary Drainage (Kanalizatsiya)',
        nominalDiameterMm: 110.0,
      ),

      // 14. MEP - Sovitish mis quvurlari (Copper Refrigerant Line)
      const BimMaterialDefinition(
        id: 14,
        name: 'Mis quvur (Freon & VRF tizimi)',
        category: 'Metall / HVAC',
        color: Color(0xFFB87333),
        patternType: ArchitecturalPatternType.none,
        densityKgM3: 8960.0,
        thermalConductivityW_mK: 390.0,
        fireResistanceClass: 'A1',
        manufacturer: 'Halcor Copper',
        costPerUnit: 140000.0,
        unitType: 'm',
        description: 'Konditsioner freon va sovutish liniyalari uchun choksiz mis quvur.',
        tags: ['mep', 'copper', 'hvac', 'refrigerant', 'freon', 'mis'],
        discipline: BimMaterialDiscipline.mep,
        mepSystemType: 'HVAC Refrigerant (Sovutish)',
        nominalDiameterMm: 15.88,
        metallic: 0.95,
        roughness: 0.15,
      ),

      // 15. STR - Og'ir beton B30 (M400)
      const BimMaterialDefinition(
        id: 15,
        name: 'Og‘ir konstruksion beton B30 (M400)',
        category: 'Beton / Concrete',
        color: Color(0xFF90A4AE),
        patternType: ArchitecturalPatternType.concreteStipple,
        patternColor: Color(0x77263238),
        patternScale: 1.0,
        densityKgM3: 2450.0,
        thermalConductivityW_mK: 1.80,
        fireResistanceClass: 'REI 240',
        manufacturer: 'Toshkent Beton Markazi',
        costPerUnit: 980000.0,
        unitType: 'm³',
        description: 'Ko‘p qavatli binolar poydevori, monolit ustun va qavat plitalari betoni.',
        tags: ['concrete', 'structural', 'b30', 'm400', 'heavy_concrete'],
        discipline: BimMaterialDiscipline.structure,
        compressiveStrengthMpa: 30.0,
        elasticModulusGpa: 32.5,
      ),

      // 16. STR - Armatura A500C
      const BimMaterialDefinition(
        id: 16,
        name: 'Armatura po‘lati A500C',
        category: 'Metall / Metal',
        color: Color(0xFF37474F),
        patternType: ArchitecturalPatternType.crossHatch,
        patternColor: Color(0x66212121),
        patternScale: 0.6,
        densityKgM3: 7850.0,
        thermalConductivityW_mK: 48.0,
        fireResistanceClass: 'R 15',
        manufacturer: 'Bekobod Metallurgiya Kombinati',
        costPerUnit: 11500000.0,
        unitType: 't',
        description: 'Temir-beton konstruksiyalarini karkaslash davriy profilli armatura.',
        tags: ['steel', 'rebar', 'structural', 'armatura', 'a500c'],
        discipline: BimMaterialDiscipline.structure,
        compressiveStrengthMpa: 500.0,
        elasticModulusGpa: 200.0,
        metallic: 0.8,
      ),

      // 17. Ichki akril / dispersiyali bo‘yoq (AR)
      const BimMaterialDefinition(
        id: 17,
        name: 'Ichki akril bo‘yoq',
        category: 'Ichki pardoz / Finishes',
        color: Color(0xFFF1F5F9),
        patternType: ArchitecturalPatternType.none,
        densityKgM3: 1350.0,
        thermalConductivityW_mK: 0.28,
        fireResistanceClass: 'B1',
        manufacturer: 'Knauf Deco / Dulux',
        costPerUnit: 12500.0,
        unitType: 'm²',
        description: 'Devor va gipsokarton sirtlari uchun yuviladigan ichki suv-dispersiyali akril bo‘yoq.',
        tags: ['paint', 'finish', 'interior', 'bo‘yoq', 'akril'],
        discipline: BimMaterialDiscipline.architecture,
      ),

      // 18. Penopolistirol XPS / Penoplast (AR)
      const BimMaterialDefinition(
        id: 18,
        name: 'Penopolistirol XPS (Penoplast)',
        category: 'Izolyatsiya / Insulation',
        color: Color(0xFFFFB74D),
        patternType: ArchitecturalPatternType.diagonalHatch,
        patternColor: Color(0x66F57C00),
        densityKgM3: 35.0,
        thermalConductivityW_mK: 0.032,
        fireResistanceClass: 'G1 (Qiyin yonuvchi)',
        manufacturer: 'Penoplex Russia',
        costPerUnit: 68000.0,
        unitType: 'm²',
        description: 'Namlikka o‘ta chidamli ekstrudirovanniy penopolistirol (XPS) issiqlik izolyatsiya plitasi.',
        tags: ['xps', 'insulation', 'thermal', 'penoplast'],
        discipline: BimMaterialDiscipline.architecture,
      ),

      // 19. Fasad klinker g‘ishti (AR)
      const BimMaterialDefinition(
        id: 19,
        name: 'Fasad klinker g‘ishti',
        category: 'G‘isht / Masonry',
        color: Color(0xFF8D2B23),
        patternType: ArchitecturalPatternType.brick,
        patternColor: Color(0x774A140F),
        densityKgM3: 1950.0,
        thermalConductivityW_mK: 0.90,
        fireResistanceClass: 'A1 (Yonmaydi)',
        manufacturer: 'Eurobrick Klinker',
        costPerUnit: 185000.0,
        unitType: 'm²',
        description: 'Yuqori haroratda pishirilgan chidamli klinker fasad g‘ishti.',
        tags: ['brick', 'klinker', 'facade', 'exterior', 'g‘isht'],
        discipline: BimMaterialDiscipline.architecture,
      ),

      // 20. Gidroizolyatsiya bitumli membrana (AR)
      const BimMaterialDefinition(
        id: 20,
        name: 'Gidroizolyatsiya bitumli membrana',
        category: 'Izolyatsiya / Insulation',
        color: Color(0xFF263238),
        patternType: ArchitecturalPatternType.crossHatch,
        patternColor: Color(0x88000000),
        densityKgM3: 1150.0,
        thermalConductivityW_mK: 0.17,
        fireResistanceClass: 'G4',
        manufacturer: 'TechnoNICOL',
        costPerUnit: 34000.0,
        unitType: 'm²',
        description: 'Devor asoslari va poydevorlarni namlikdan himoyalovchi polimer-bitum rulonli membrana.',
        tags: ['waterproofing', 'bitumen', 'membrane', 'gidroizolyatsiya'],
        discipline: BimMaterialDiscipline.architecture,
      ),

      // 21. Tashqi fasad suvoq va bo‘yoq (AR)
      const BimMaterialDefinition(
        id: 21,
        name: 'Tashqi fasad suvoq va bo‘yoq',
        category: 'Ichki pardoz / Finishes',
        color: Color(0xFFE2E8F0),
        patternType: ArchitecturalPatternType.concreteStipple,
        patternColor: Color(0x4464748B),
        densityKgM3: 1600.0,
        thermalConductivityW_mK: 0.70,
        fireResistanceClass: 'A1 (Yonmaydi)',
        manufacturer: 'Ceresit / Knauf Fasad',
        costPerUnit: 42000.0,
        unitType: 'm²',
        description: 'Armaturaviy to‘rli suvga chidamli fasad dekorativ suvog‘i va bo‘yog‘i.',
        tags: ['facade', 'plaster', 'render', 'finish', 'suvoq', 'bo‘yoq'],
        discipline: BimMaterialDiscipline.architecture,
      ),
    ];

    for (final mat in defaults) {
      _materials[mat.id] = mat;
    }
  }

  List<BimMaterialDefinition> getAllMaterials() => _materials.values.toList();

  BimMaterialDefinition? getMaterial(int id) => _materials[id];

  /// Synchronizes engine scene materials into the registry so that any project
  /// or imported (IFC/Revit) materials appear in the catalog and can be assigned.
  void syncWithSceneMaterials(List<dynamic> sceneMaterials) {
    if (sceneMaterials.isEmpty) return;
    var modified = false;
    for (final dynamic sm in sceneMaterials) {
      final int id = sm.id as int;
      final String name = (sm.name as String?) ?? '';
      final String category = (sm.category as String?) ?? '';
      final String displayColor = (sm.displayColor as String?) ?? '';

      if (!_materials.containsKey(id)) {
        Color col = const Color(0xFF9E9E9E);
        if (displayColor.startsWith('#')) {
          final hex = displayColor.replaceAll('#', '');
          final val = int.tryParse(hex, radix: 16);
          if (val != null) {
            col = Color(hex.length <= 6 ? (0xFF000000 | val) : val);
          }
        }
        _materials[id] = BimMaterialDefinition(
          id: id,
          name: name.isNotEmpty ? name : 'Material #$id',
          category: category.isNotEmpty ? category : 'BIM Element',
          color: col,
          description: 'Loyiha modelidan import qilingan material',
          tags: [if (category.isNotEmpty) category.toLowerCase(), 'project', 'imported'],
        );
        modified = true;
      }
    }
    if (modified) {
      notifyListeners();
    }
  }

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

  List<BimMaterialDefinition> search(
    String query, {
    String? category,
    BimMaterialDiscipline? discipline,
  }) {
    final q = query.trim().toLowerCase();
    return _materials.values.where((m) {
      final matchesQuery = q.isEmpty ||
          m.name.toLowerCase().contains(q) ||
          m.category.toLowerCase().contains(q) ||
          m.description.toLowerCase().contains(q) ||
          m.tags.any((t) => t.toLowerCase().contains(q));
      final matchesCategory = category == null ||
          category == 'Barchasi' ||
          m.category.toLowerCase() == category.toLowerCase();
      final matchesDiscipline = discipline == null ||
          discipline == BimMaterialDiscipline.generic ||
          m.discipline == discipline;
      return matchesQuery && matchesCategory && matchesDiscipline;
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
