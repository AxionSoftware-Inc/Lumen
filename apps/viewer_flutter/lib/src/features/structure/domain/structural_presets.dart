/// Canonical structural section presets and beam alignment options.
final class ColumnSectionPreset {
  const ColumnSectionPreset({
    required this.id,
    required this.label,
    required this.widthMeters,
    required this.depthMeters,
  });

  final String id;
  final String label;
  final double widthMeters;
  final double depthMeters;
}

final class BeamSectionPreset {
  const BeamSectionPreset({
    required this.id,
    required this.label,
    required this.widthMeters,
    required this.heightMeters,
  });

  final String id;
  final String label;
  final double widthMeters;
  final double heightMeters;
}

final class StructuralSlabPreset {
  const StructuralSlabPreset({
    required this.id,
    required this.label,
    required this.thicknessMeters,
  });

  final String id;
  final String label;
  final double thicknessMeters;
}

enum BeamVerticalJustificationOption {
  top(value: 0, key: 'top', label: 'Yuqori'),
  bottom(value: 1, key: 'bottom', label: 'Pastki'),
  center(value: 2, key: 'center', label: 'Markaz');

  const BeamVerticalJustificationOption({
    required this.value,
    required this.key,
    required this.label,
  });

  final int value;
  final String key;
  final String label;

  static BeamVerticalJustificationOption fromMetadata(String? raw) {
    switch (raw?.trim().toLowerCase()) {
      case 'bottom':
      case '1':
        return BeamVerticalJustificationOption.bottom;
      case 'center':
      case '2':
        return BeamVerticalJustificationOption.center;
      default:
        return BeamVerticalJustificationOption.top;
    }
  }
}

abstract final class StructuralPresets {
  static const double defaultColumnWidthMeters = 0.40;
  static const double defaultColumnDepthMeters = 0.40;
  static const double defaultBeamWidthMeters = 0.30;
  static const double defaultBeamHeightMeters = 0.50;

  static const List<ColumnSectionPreset> columnPresets = <ColumnSectionPreset>[
    ColumnSectionPreset(
      id: 'col_300x300',
      label: '300×300',
      widthMeters: 0.30,
      depthMeters: 0.30,
    ),
    ColumnSectionPreset(
      id: 'col_400x400',
      label: '400×400',
      widthMeters: 0.40,
      depthMeters: 0.40,
    ),
    ColumnSectionPreset(
      id: 'col_500x500',
      label: '500×500',
      widthMeters: 0.50,
      depthMeters: 0.50,
    ),
    ColumnSectionPreset(
      id: 'col_400x600',
      label: '400×600',
      widthMeters: 0.40,
      depthMeters: 0.60,
    ),
  ];

  static const List<BeamSectionPreset> beamPresets = <BeamSectionPreset>[
    BeamSectionPreset(
      id: 'beam_250x450',
      label: '250×450',
      widthMeters: 0.25,
      heightMeters: 0.45,
    ),
    BeamSectionPreset(
      id: 'beam_300x500',
      label: '300×500',
      widthMeters: 0.30,
      heightMeters: 0.50,
    ),
    BeamSectionPreset(
      id: 'beam_300x600',
      label: '300×600',
      widthMeters: 0.30,
      heightMeters: 0.60,
    ),
    BeamSectionPreset(
      id: 'beam_400x600',
      label: '400×600',
      widthMeters: 0.40,
      heightMeters: 0.60,
    ),
  ];

  static const List<StructuralSlabPreset> slabPresets = <StructuralSlabPreset>[
    StructuralSlabPreset(
      id: 'slab_200',
      label: '200 mm Plita',
      thicknessMeters: 0.20,
    ),
    StructuralSlabPreset(
      id: 'slab_300',
      label: '300 mm Plita',
      thicknessMeters: 0.30,
    ),
    StructuralSlabPreset(
      id: 'slab_400',
      label: '400 mm Poydevor plitasi',
      thicknessMeters: 0.40,
    ),
  ];
}
