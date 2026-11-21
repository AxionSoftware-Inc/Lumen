import '../../../../core/domain/units/project_unit_settings.dart';

enum OpeningPresetType {
  singleSwing,
  doubleSwing,
  sliding,
  pocket,
  fixed,
}

/// A supported hosted-opening type. Dimensions are catalogued instead of
/// exposed as free-form Inspector fields.
class OpeningPreset {
  const OpeningPreset({
    required this.id,
    required this.label,
    required this.widthMeters,
    required this.heightMeters,
    required this.sillHeightMeters,
    this.type = OpeningPresetType.singleSwing,
  });

  final String id;
  final String label;
  final double widthMeters;
  final double heightMeters;
  final double sillHeightMeters;
  final OpeningPresetType type;

  String get dimensionsLabel {
    final sill = sillHeightMeters > 0
        ? ' · sill ${sillHeightMeters.toStringAsFixed(2)} m'
        : '';
    return '${widthMeters.toStringAsFixed(2)} × '
        '${heightMeters.toStringAsFixed(2)} m$sill';
  }

  String dimensionsLabelFor(ProjectUnitSettings units) {
    final sill = sillHeightMeters > 0
        ? ' · sill ${units.formatLength(sillHeightMeters)}'
        : '';
    return '${units.formatLength(widthMeters, withUnit: false)} × '
        '${units.formatLength(heightMeters)}$sill';
  }

  String labelFor(ProjectUnitSettings units) =>
      '${label.split(' · ').first} · ${dimensionsLabelFor(units)}';
}

const List<OpeningPreset> kDoorOpeningPresets = <OpeningPreset>[
  OpeningPreset(
    id: 'door-single',
    label: 'Single door · 0.90 × 2.10 m',
    widthMeters: 0.90,
    heightMeters: 2.10,
    sillHeightMeters: 0.0,
    type: OpeningPresetType.singleSwing,
  ),
  OpeningPreset(
    id: 'door-wide',
    label: 'Wide single door · 1.10 × 2.10 m',
    widthMeters: 1.10,
    heightMeters: 2.10,
    sillHeightMeters: 0.0,
    type: OpeningPresetType.singleSwing,
  ),
  OpeningPreset(
    id: 'door-double',
    label: 'Double door · 1.60 × 2.10 m',
    widthMeters: 1.60,
    heightMeters: 2.10,
    sillHeightMeters: 0.0,
    type: OpeningPresetType.doubleSwing,
  ),
  OpeningPreset(
    id: 'door-double-wide',
    label: 'Wide double door · 1.80 × 2.10 m',
    widthMeters: 1.80,
    heightMeters: 2.10,
    sillHeightMeters: 0.0,
    type: OpeningPresetType.doubleSwing,
  ),
  OpeningPreset(
    id: 'door-sliding',
    label: 'Sliding door · 1.60 × 2.10 m',
    widthMeters: 1.60,
    heightMeters: 2.10,
    sillHeightMeters: 0.0,
    type: OpeningPresetType.sliding,
  ),
  OpeningPreset(
    id: 'door-sliding-wide',
    label: 'Wide sliding door · 2.00 × 2.10 m',
    widthMeters: 2.00,
    heightMeters: 2.10,
    sillHeightMeters: 0.0,
    type: OpeningPresetType.sliding,
  ),
  OpeningPreset(
    id: 'door-pocket',
    label: 'Pocket door · 0.90 × 2.10 m',
    widthMeters: 0.90,
    heightMeters: 2.10,
    sillHeightMeters: 0.0,
    type: OpeningPresetType.pocket,
  ),
];

const List<OpeningPreset> kWindowOpeningPresets = <OpeningPreset>[
  OpeningPreset(
    id: 'window-standard',
    label: 'Single casement · 0.90 × 1.20 m',
    widthMeters: 0.90,
    heightMeters: 1.20,
    sillHeightMeters: 0.90,
    type: OpeningPresetType.singleSwing,
  ),
  OpeningPreset(
    id: 'window-double',
    label: 'Double casement · 1.40 × 1.30 m',
    widthMeters: 1.40,
    heightMeters: 1.30,
    sillHeightMeters: 0.80,
    type: OpeningPresetType.doubleSwing,
  ),
  OpeningPreset(
    id: 'window-wide',
    label: 'Wide double casement · 1.80 × 1.40 m',
    widthMeters: 1.80,
    heightMeters: 1.40,
    sillHeightMeters: 0.70,
    type: OpeningPresetType.doubleSwing,
  ),
  OpeningPreset(
    id: 'window-sliding',
    label: 'Sliding window · 1.50 × 1.20 m',
    widthMeters: 1.50,
    heightMeters: 1.20,
    sillHeightMeters: 0.85,
    type: OpeningPresetType.sliding,
  ),
  OpeningPreset(
    id: 'window-sliding-wide',
    label: 'Wide sliding window · 2.00 × 1.40 m',
    widthMeters: 2.00,
    heightMeters: 1.40,
    sillHeightMeters: 0.75,
    type: OpeningPresetType.sliding,
  ),
  OpeningPreset(
    id: 'window-tall',
    label: 'Tall window · 1.20 × 1.80 m',
    widthMeters: 1.20,
    heightMeters: 1.80,
    sillHeightMeters: 0.40,
    type: OpeningPresetType.fixed,
  ),
  OpeningPreset(
    id: 'window-panoramic',
    label: 'Panoramic picture window · 2.20 × 1.60 m',
    widthMeters: 2.20,
    heightMeters: 1.60,
    sillHeightMeters: 0.50,
    type: OpeningPresetType.fixed,
  ),
];

List<OpeningPreset> openingPresetsForKind(String kind) =>
    kind.toLowerCase() == 'window'
        ? kWindowOpeningPresets
        : kDoorOpeningPresets;

OpeningPreset openingPresetForValues({
  required String kind,
  required double widthMeters,
  required double heightMeters,
  required double sillHeightMeters,
  OpeningPresetType? preferredType,
}) {
  final presets = openingPresetsForKind(kind);
  final candidates = preferredType != null
      ? presets.where((p) => p.type == preferredType).toList()
      : presets;
  final effectivePresets = candidates.isNotEmpty ? candidates : presets;

  return effectivePresets.reduce((best, candidate) {
    final bestDistance = _openingPresetDistance(
      best,
      widthMeters,
      heightMeters,
      sillHeightMeters,
    );
    final candidateDistance = _openingPresetDistance(
      candidate,
      widthMeters,
      heightMeters,
      sillHeightMeters,
    );
    return candidateDistance < bestDistance ? candidate : best;
  });
}

double _openingPresetDistance(
  OpeningPreset preset,
  double widthMeters,
  double heightMeters,
  double sillHeightMeters,
) {
  final sillWeight = preset.sillHeightMeters == 0 && sillHeightMeters == 0
      ? 0.0
      : (preset.sillHeightMeters - sillHeightMeters).abs();
  return (preset.widthMeters - widthMeters).abs() +
      (preset.heightMeters - heightMeters).abs() +
      sillWeight;
}

/// Identifies the architectural vector representation type based on opening metadata,
/// catalog preset, name, or dimensional proportions.
OpeningPresetType resolveOpeningVectorType({
  required String kind,
  required double widthMeters,
  String? name,
  Map<String, dynamic>? metadata,
}) {
  final kindLower = kind.toLowerCase();
  final isWindow = kindLower.contains('window');

  // 1. Explicit metadata indicators (opening_type, preset_id, subtype, style)
  final metaKeys = [
    metadata?['opening_type'],
    metadata?['type'],
    metadata?['opening_preset_id'],
    metadata?['preset_id'],
    metadata?['style'],
    metadata?['subtype'],
  ];
  final combinedMeta = metaKeys.where((k) => k != null).join(' ').toLowerCase();

  if (combinedMeta.contains('sliding') || combinedMeta.contains('surilma')) {
    return OpeningPresetType.sliding;
  }
  if (combinedMeta.contains('pocket') || combinedMeta.contains('kasseta')) {
    return OpeningPresetType.pocket;
  }
  if (combinedMeta.contains('double') || combinedMeta.contains('ikki') || combinedMeta.contains('french')) {
    return OpeningPresetType.doubleSwing;
  }
  if (combinedMeta.contains('fixed') || combinedMeta.contains('picture') || combinedMeta.contains('panoramic') || combinedMeta.contains('vitraj')) {
    return OpeningPresetType.fixed;
  }
  if (combinedMeta.contains('single') || combinedMeta.contains('bir') || combinedMeta.contains('standard')) {
    return OpeningPresetType.singleSwing;
  }

  // 2. Element name heuristics
  final nameLower = (name ?? '').toLowerCase();
  if (nameLower.contains('sliding') || nameLower.contains('surilma') || nameLower.contains('slider')) {
    return OpeningPresetType.sliding;
  }
  if (nameLower.contains('pocket') || nameLower.contains('kasseta')) {
    return OpeningPresetType.pocket;
  }
  if (nameLower.contains('double') || nameLower.contains('ikki')) {
    return OpeningPresetType.doubleSwing;
  }
  if (nameLower.contains('panoramic') || nameLower.contains('picture') || nameLower.contains('vitraj') || nameLower.contains('fixed')) {
    return OpeningPresetType.fixed;
  }
  if (nameLower.contains('single') || nameLower.contains('bir')) {
    return OpeningPresetType.singleSwing;
  }

  // 3. Dimensional proportions standard in architectural BIM drafting
  if (isWindow) {
    if (widthMeters >= 2.05) {
      return OpeningPresetType.fixed;
    } else if (widthMeters >= 1.25) {
      return OpeningPresetType.doubleSwing;
    }
    return OpeningPresetType.singleSwing;
  } else {
    // Door
    if (widthMeters >= 1.45) {
      return OpeningPresetType.doubleSwing;
    }
    return OpeningPresetType.singleSwing;
  }
}
