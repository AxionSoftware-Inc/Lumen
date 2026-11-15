import '../../../core/application/render_scene/render_scene_models.dart';
import 'element_parameter_values.dart';

/// Typed hosted-opening values projected from the RenderScene compatibility
/// read-model.
///
/// APPLICATION OWNERSHIP: door/window domain definitions stay independent of
/// RenderSceneObject. This adapter centralizes legacy metadata parsing for
/// Inspector and authoring presentation code.
final class OpeningElementParameters {
  const OpeningElementParameters({
    required this.hostWallId,
    required this.levelId,
    required this.offsetMeters,
    required this.widthMeters,
    required this.heightMeters,
    required this.sillHeightMeters,
    required this.levelOffsetMeters,
    required this.levelLocked,
  });

  factory OpeningElementParameters.fromObject(RenderSceneObject object) {
    final b = object.bounds;
    final fallbackWidth = b.width > 0.05 ? b.width : (b.depth > 0.05 ? b.depth : null);
    final fallbackHeight = b.height > 0.05 ? b.height : null;
    return OpeningElementParameters(
      hostWallId: elementParameterInt(object, 'host_wall_id') ??
          elementParameterInt(object, 'property.host_wall_id'),
      levelId: object.levelId,
      offsetMeters: elementParameterDouble(object, 'offset_meters') ??
          elementParameterDouble(object, 'property.offset_meters') ??
          0.0,
      widthMeters: elementParameterDouble(object, 'width_meters') ??
          elementParameterDouble(object, 'property.width_meters') ??
          fallbackWidth,
      heightMeters: elementParameterDouble(object, 'height_meters') ??
          elementParameterDouble(object, 'property.height_meters') ??
          fallbackHeight,
      sillHeightMeters:
          elementParameterDouble(object, 'sill_height_meters') ??
              elementParameterDouble(object, 'property.sill_height_meters'),
      levelOffsetMeters:
          elementParameterDouble(object, 'level_offset_meters') ??
              elementParameterDouble(object, 'property.level_offset_meters') ??
              0,
      levelLocked: elementParameterBool(
        object,
        'level_locked',
        fallback: elementParameterBool(
          object,
          'property.level_locked',
          fallback: true,
        ),
      ),
    );
  }

  final int? hostWallId;
  final int? levelId;
  final double? offsetMeters;
  final double? widthMeters;
  final double? heightMeters;
  final double? sillHeightMeters;
  final double levelOffsetMeters;
  final bool levelLocked;
}
