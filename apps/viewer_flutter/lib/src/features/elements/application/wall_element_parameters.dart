import 'dart:math' as math;

import '../../../core/application/render_scene/render_scene_models.dart';
import 'element_parameter_values.dart';

/// Typed authored wall values projected from the RenderScene compatibility
/// read-model.
///
/// APPLICATION OWNERSHIP: this is not the authoritative wall domain object.
/// It is a typed adapter for legacy/compatibility scene metadata used by
/// Inspector and authoring presentation code during the 0.3.2 migration.
final class WallElementParameters {
  const WallElementParameters({
    required this.baseLevelId,
    required this.topLevelId,
    required this.wallTypeId,
    required this.heightMode,
    required this.baseOffsetMeters,
    required this.topOffsetMeters,
    required this.thicknessMeters,
    required this.heightMeters,
    required this.lengthMeters,
    required this.layerProfile,
    required this.wallTypeCategory,
  });

  factory WallElementParameters.fromObject(RenderSceneObject object) {
    final b = object.bounds;
    final fallbackThickness = (b.width > 0 && b.depth > 0)
        ? math.min(b.width, b.depth)
        : 0.20;
    final fallbackLength = (b.width > 0 && b.depth > 0)
        ? math.max(b.width, b.depth)
        : 0.0;
    final fallbackHeight = b.height > 0.1 ? b.height : null;

    return WallElementParameters(
      baseLevelId: elementParameterInt(object, 'base_level_id') ??
          elementParameterInt(object, 'property.base_level_id') ??
          object.levelId,
      topLevelId: elementParameterInt(object, 'top_level_id') ??
          elementParameterInt(object, 'property.top_level_id'),
      wallTypeId: elementParameterInt(object, 'wall_type_id') ??
          elementParameterInt(object, 'property.wall_type_id') ??
          0,
      heightMode: elementParameterText(object, 'height_mode') ??
          elementParameterText(object, 'property.height_mode'),
      baseOffsetMeters: elementParameterDouble(object, 'base_offset_meters') ??
          elementParameterDouble(object, 'property.base_offset_meters') ??
          0,
      topOffsetMeters: elementParameterDouble(object, 'top_offset_meters') ??
          elementParameterDouble(object, 'property.top_offset_meters') ??
          0,
      thicknessMeters: elementParameterDouble(object, 'thickness_meters') ??
          elementParameterDouble(object, 'property.thickness_meters') ??
          fallbackThickness,
      heightMeters: elementParameterDouble(object, 'height_meters') ??
          elementParameterDouble(object, 'property.height_meters') ??
          fallbackHeight,
      lengthMeters: elementParameterDouble(object, 'length_meters') ??
          elementParameterDouble(object, 'property.length_meters') ??
          fallbackLength,
      layerProfile: elementParameterText(object, 'layer_profile') ??
          elementParameterText(object, 'property.layer_profile'),
      wallTypeCategory: elementParameterText(object, 'wall_type_category') ??
          elementParameterText(object, 'property.wall_type_category'),
    );
  }

  final int? baseLevelId;
  final int? topLevelId;
  final int wallTypeId;
  final String? heightMode;
  final double baseOffsetMeters;
  final double topOffsetMeters;
  final double thicknessMeters;
  final double? heightMeters;
  final double lengthMeters;
  final String? layerProfile;
  final String? wallTypeCategory;

  bool get hasExplicitHeightMode => heightMode != null;

  bool get isTopConnected {
    final mode = heightMode?.toLowerCase();
    if (mode == 'unconnected') return false;
    if (mode == 'toplevel') return true;
    return topLevelId != null && topLevelId != 0;
  }

  int get layerCount => layerProfile == null
      ? 0
      : layerProfile!.split(';').where((layer) => layer.isNotEmpty).length;
}
