/// Canonical MEP sizing presets for future mobile/tablet routing tools.
final class PipeSizePreset {
  const PipeSizePreset({
    required this.id,
    required this.label,
    required this.nominalDiameterMm,
  });

  final String id;
  final String label;
  final double nominalDiameterMm;
}

final class DuctSizePreset {
  const DuctSizePreset({
    required this.id,
    required this.label,
    required this.widthMm,
    required this.heightMm,
  });

  final String id;
  final String label;
  final double widthMm;
  final double heightMm;
}

final class CableTrayPreset {
  const CableTrayPreset({
    required this.id,
    required this.label,
    required this.widthMm,
    required this.depthMm,
  });

  final String id;
  final String label;
  final double widthMm;
  final double depthMm;
}

abstract final class MepPresets {
  static const List<PipeSizePreset> pipePresets = <PipeSizePreset>[
    PipeSizePreset(id: 'dn20', label: 'DN 20', nominalDiameterMm: 20),
    PipeSizePreset(id: 'dn25', label: 'DN 25', nominalDiameterMm: 25),
    PipeSizePreset(id: 'dn32', label: 'DN 32', nominalDiameterMm: 32),
    PipeSizePreset(id: 'dn50', label: 'DN 50', nominalDiameterMm: 50),
    PipeSizePreset(id: 'dn100', label: 'DN 100', nominalDiameterMm: 100),
    PipeSizePreset(id: 'dn150', label: 'DN 150', nominalDiameterMm: 150),
  ];

  static const List<DuctSizePreset> ductPresets = <DuctSizePreset>[
    DuctSizePreset(
      id: 'duct_200x150',
      label: '200×150',
      widthMm: 200,
      heightMm: 150,
    ),
    DuctSizePreset(
      id: 'duct_300x200',
      label: '300×200',
      widthMm: 300,
      heightMm: 200,
    ),
    DuctSizePreset(
      id: 'duct_500x300',
      label: '500×300',
      widthMm: 500,
      heightMm: 300,
    ),
    DuctSizePreset(
      id: 'duct_800x400',
      label: '800×400',
      widthMm: 800,
      heightMm: 400,
    ),
  ];

  static const List<CableTrayPreset> cableTrayPresets = <CableTrayPreset>[
    CableTrayPreset(
      id: 'ct_100x50',
      label: '100×50',
      widthMm: 100,
      depthMm: 50,
    ),
    CableTrayPreset(
      id: 'ct_200x60',
      label: '200×60',
      widthMm: 200,
      depthMm: 60,
    ),
    CableTrayPreset(
      id: 'ct_300x80',
      label: '300×80',
      widthMm: 300,
      depthMm: 80,
    ),
  ];
}
