/// Engineering discipline separation for BIM authoring, rendering, and analysis.
enum BimDiscipline {
  architecture(
    id: 'architecture',
    label: 'Arxitektura',
    shortLabel: 'Arx',
    isImplemented: true,
  ),
  structure(
    id: 'structure',
    label: 'Struktura',
    shortLabel: 'Str',
    isImplemented: true,
  ),
  mep(
    id: 'mep',
    label: 'MEP Muhandislik',
    shortLabel: 'MEP',
    isImplemented: false,
  ),
  analysis(
    id: 'analysis',
    label: 'Analiz (FEA)',
    shortLabel: 'FEA',
    isImplemented: false,
  );

  const BimDiscipline({
    required this.id,
    required this.label,
    required this.shortLabel,
    required this.isImplemented,
  });

  final String id;
  final String label;
  final String shortLabel;
  final bool isImplemented;
}

/// Extensible module contract implemented by each engineering discipline.
abstract class BimDisciplineModule {
  const BimDisciplineModule();

  BimDiscipline get discipline;
  String get displayName;
  Set<String> get supportedKindKeys;
  bool get isEnabled;
  bool get supportsAnalyticalExtraction;
}
