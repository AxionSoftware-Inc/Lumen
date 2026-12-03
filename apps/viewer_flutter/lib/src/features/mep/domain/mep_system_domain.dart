import '../../../core/application/render_scene/render_scene_models.dart';

/// Engineering sub-domains within the MEP discipline.
///
/// Designed as a closed, extensible taxonomy so HVAC, Piping, Plumbing,
/// Fire Protection, and Electrical can each grow independent calculation,
/// routing, and rendering policies without coupling to one another.
enum MepSystemDomain {
  hvac(
    id: 'hvac',
    label: 'HVAC (Ventilyatsiya)',
    defaultColorHex: '#38BDF8',
  ),
  piping(
    id: 'piping',
    label: 'Quvurlar (Piping)',
    defaultColorHex: '#0284C7',
  ),
  plumbing(
    id: 'plumbing',
    label: 'Santexnika (Plumbing)',
    defaultColorHex: '#0EA5E9',
  ),
  fireProtection(
    id: 'fire_protection',
    label: "Yong'in o'chirish",
    defaultColorHex: '#EF4444',
  ),
  electrical(
    id: 'electrical',
    label: 'Elektr tarmoqlari',
    defaultColorHex: '#D97706',
  ),
  other(
    id: 'other',
    label: 'MEP Boshqa',
    defaultColorHex: '#64748B',
  );

  const MepSystemDomain({
    required this.id,
    required this.label,
    required this.defaultColorHex,
  });

  final String id;
  final String label;
  final String defaultColorHex;

  static MepSystemDomain resolve({
    String? kindKey,
    String? systemClassification,
    String? systemName,
    String? revitCategory,
  }) {
    final combined = '${systemClassification ?? ''} ${systemName ?? ''} '
            '${revitCategory ?? ''} ${kindKey ?? ''}'
        .toLowerCase();

    if (combined.contains('fire') ||
        combined.contains('sprinkler') ||
        combined.contains('wet standpipe')) {
      return MepSystemDomain.fireProtection;
    }
    if (combined.contains('duct') ||
        combined.contains('supply air') ||
        combined.contains('return air') ||
        combined.contains('exhaust air') ||
        combined.contains('hvac') ||
        combined.contains('air')) {
      return MepSystemDomain.hvac;
    }
    if (combined.contains('elec') ||
        combined.contains('power') ||
        combined.contains('light') ||
        combined.contains('cable') ||
        combined.contains('conduit') ||
        combined.contains('data') ||
        combined.contains('comm') ||
        combined.contains('security')) {
      return MepSystemDomain.electrical;
    }
    if (combined.contains('sanitary') ||
        combined.contains('domestic') ||
        combined.contains('plumb') ||
        combined.contains('vent') ||
        combined.contains('sewer')) {
      return MepSystemDomain.plumbing;
    }
    if (combined.contains('pipe') ||
        combined.contains('hydronic') ||
        combined.contains('condensate')) {
      return MepSystemDomain.piping;
    }
    return MepSystemDomain.other;
  }
}

/// Typed, immutable view over an MEP element's metadata and geometry bounds.
///
/// Keeps metadata key parsing in one place so future MEP authoring commands
/// (size/slope/elevation/insulation edits) can extend this model cleanly.
final class MepElementParameters {
  const MepElementParameters({
    required this.kindKey,
    required this.domain,
    this.levelId,
    this.systemClassification,
    this.systemName,
    this.sizeLabel,
    this.familyName,
    this.familyTypeName,
    this.revitCategory,
    this.materialName,
    this.colorHex,
    this.lengthMeters,
    this.elevationMeters,
    this.slopePercent,
    this.flowLabel,
    this.insulationThicknessMeters,
  });

  final String kindKey;
  final MepSystemDomain domain;
  final int? levelId;
  final String? systemClassification;
  final String? systemName;
  final String? sizeLabel;
  final String? familyName;
  final String? familyTypeName;
  final String? revitCategory;
  final String? materialName;
  final String? colorHex;
  final double? lengthMeters;
  final double? elevationMeters;
  final double? slopePercent;
  final String? flowLabel;
  final double? insulationThicknessMeters;

  factory MepElementParameters.fromObject(RenderSceneObject object) {
    String? readText(List<String> keys) {
      for (final key in keys) {
        final raw = object.metadata[key]?.toString().trim();
        if (raw != null && raw.isNotEmpty) return raw;
      }
      return null;
    }

    double? readDouble(List<String> keys) {
      final raw = readText(keys);
      if (raw == null) return null;
      return double.tryParse(raw.replaceAll(',', '.'));
    }

    final systemClass = readText(const <String>[
      'mep_system_classification',
      'property.system_classification',
    ]);
    final systemName = readText(const <String>[
      'mep_system_name',
      'property.system_name',
    ]);
    final revitCat = readText(const <String>[
      'revit_category',
      'category',
    ]);

    final domain = MepSystemDomain.resolve(
      kindKey: object.kindKey,
      systemClassification: systemClass,
      systemName: systemName,
      revitCategory: revitCat,
    );

    return MepElementParameters(
      kindKey: object.kindKey,
      domain: domain,
      levelId: object.levelId,
      systemClassification: systemClass,
      systemName: systemName,
      sizeLabel: readText(const <String>[
        'mep_size',
        'property.size',
      ]),
      familyName: readText(const <String>['property.family_name']),
      familyTypeName: readText(const <String>['property.family_type_name']),
      revitCategory: revitCat,
      materialName: readText(const <String>['material_name']),
      colorHex: readText(const <String>['material_color']),
      lengthMeters: readDouble(const <String>[
        'property.length_meters',
        'length_meters',
      ]),
      elevationMeters: readDouble(const <String>[
        'property.elevation_meters',
        'elevation_meters',
      ]),
      slopePercent: readDouble(const <String>[
        'property.slope_percent',
        'mep_slope',
      ]),
      flowLabel: readText(const <String>[
        'mep_flow',
        'property.flow',
      ]),
      insulationThicknessMeters: readDouble(const <String>[
        'mep_insulation_thickness',
        'property.insulation_thickness',
      ]),
    );
  }
}
