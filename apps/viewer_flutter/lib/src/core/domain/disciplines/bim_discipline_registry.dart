import 'bim_discipline.dart';

final class ArchitectureDisciplineModule extends BimDisciplineModule {
  const ArchitectureDisciplineModule();

  @override
  BimDiscipline get discipline => BimDiscipline.architecture;

  @override
  String get displayName => 'Arxitektura';

  @override
  Set<String> get supportedKindKeys => const <String>{
        'wall',
        'door',
        'window',
        'room',
        'floor',
        'ceiling',
        'roof',
        'stair',
        'level',
      };

  @override
  bool get isEnabled => true;

  @override
  bool get supportsAnalyticalExtraction => false;
}

final class StructureDisciplineModule extends BimDisciplineModule {
  const StructureDisciplineModule();

  @override
  BimDiscipline get discipline => BimDiscipline.structure;

  @override
  String get displayName => 'Struktura';

  @override
  Set<String> get supportedKindKeys => const <String>{
        'column',
        'beam',
        'slab',
        'wall',
        'level',
      };

  @override
  bool get isEnabled => true;

  @override
  bool get supportsAnalyticalExtraction => true;
}

/// Independent MEP Engineering discipline contract (HVAC / Piping / Plumbing / Electrical).
final class MepDisciplineModule extends BimDisciplineModule {
  const MepDisciplineModule();

  @override
  BimDiscipline get discipline => BimDiscipline.mep;

  @override
  String get displayName => 'MEP Muhandislik';

  @override
  Set<String> get supportedKindKeys => const <String>{
        'pipe',
        'duct',
        'cable_tray',
        'mep_equipment',
      };

  @override
  bool get isEnabled => true;

  @override
  bool get supportsAnalyticalExtraction => false;
}

/// Extensible contract placeholder for future FEA / structural / energy analysis.
final class AnalysisDisciplineModule extends BimDisciplineModule {
  const AnalysisDisciplineModule();

  @override
  BimDiscipline get discipline => BimDiscipline.analysis;

  @override
  String get displayName => 'Analiz (FEA)';

  @override
  Set<String> get supportedKindKeys => const <String>{
        'analytical_node',
        'analytical_member',
        'load_case',
      };

  @override
  bool get isEnabled => false;

  @override
  bool get supportsAnalyticalExtraction => true;
}

final class BimDisciplineRegistry {
  const BimDisciplineRegistry(this.modules);

  static const defaultRegistry = BimDisciplineRegistry(<BimDisciplineModule>[
    ArchitectureDisciplineModule(),
    StructureDisciplineModule(),
    MepDisciplineModule(),
    AnalysisDisciplineModule(),
  ]);

  final List<BimDisciplineModule> modules;

  BimDisciplineModule moduleFor(BimDiscipline discipline) {
    for (final module in modules) {
      if (module.discipline == discipline) return module;
    }
    return modules.first;
  }

  List<BimDisciplineModule> get enabledModules =>
      modules.where((m) => m.isEnabled).toList(growable: false);
}
