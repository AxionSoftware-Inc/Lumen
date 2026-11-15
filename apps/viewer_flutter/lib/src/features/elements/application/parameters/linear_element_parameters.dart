import '../../../../core/application/render_scene/render_scene_models.dart';
import '../element_parameter_values.dart';

/// Typed compatibility read-model for simple linear instances such as columns
/// and beams.
final class LinearElementParameters {
  const LinearElementParameters({
    required this.heightMeters,
    required this.lengthMeters,
    this.widthMeters,
    this.depthMeters,
  });

  factory LinearElementParameters.fromObject(RenderSceneObject object) {
    final b = object.bounds;
    return LinearElementParameters(
      heightMeters: elementParameterDouble(object, 'height_meters') ??
          elementParameterDouble(object, 'property.height_meters') ??
          (b.height > 0.001 ? b.height : null),
      lengthMeters: elementParameterDouble(object, 'length_meters') ??
          elementParameterDouble(object, 'property.length_meters') ??
          (b.width > 0.001 ? b.width : null),
      widthMeters: elementParameterDouble(object, 'width_meters') ??
          elementParameterDouble(object, 'property.width_meters') ??
          (b.width > 0.001 ? b.width : null),
      depthMeters: elementParameterDouble(object, 'depth_meters') ??
          elementParameterDouble(object, 'property.depth_meters') ??
          (b.depth > 0.001 ? b.depth : null),
    );
  }

  final double? heightMeters;
  final double? lengthMeters;
  final double? widthMeters;
  final double? depthMeters;
}
