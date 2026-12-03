import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../structure/domain/structural_presets.dart';
import '../element_parameter_values.dart';

/// Typed read-model for linear architectural/structural instances (columns and beams).
final class LinearElementParameters {
  const LinearElementParameters({
    required this.heightMeters,
    required this.lengthMeters,
    this.widthMeters,
    this.depthMeters,
    this.startX,
    this.startY,
    this.endX,
    this.endY,
    this.elevationOffsetMeters = 0.0,
    this.startCutbackMeters = 0.0,
    this.endCutbackMeters = 0.0,
    this.verticalJustification = BeamVerticalJustificationOption.top,
    this.volumeCubicMeters,
  });

  factory LinearElementParameters.fromObject(RenderSceneObject object) {
    final b = object.bounds;
    final rawJustification =
        object.metadata['vertical_justification']?.toString() ??
            elementParameterText(object, 'property.vertical_justification');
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
      startX: elementParameterDouble(object, 'start_x') ?? b.min.x,
      startY: elementParameterDouble(object, 'start_y') ?? b.center.y,
      endX: elementParameterDouble(object, 'end_x') ?? b.max.x,
      endY: elementParameterDouble(object, 'end_y') ?? b.center.y,
      elevationOffsetMeters:
          elementParameterDouble(object, 'elevation_offset_meters') ?? 0.0,
      startCutbackMeters:
          elementParameterDouble(object, 'start_cutback_meters') ?? 0.0,
      endCutbackMeters:
          elementParameterDouble(object, 'end_cutback_meters') ?? 0.0,
      verticalJustification:
          BeamVerticalJustificationOption.fromMetadata(rawJustification),
      volumeCubicMeters: elementParameterDouble(object, 'volume_cubic_meters'),
    );
  }

  final double? heightMeters;
  final double? lengthMeters;
  final double? widthMeters;
  final double? depthMeters;
  final double? startX;
  final double? startY;
  final double? endX;
  final double? endY;
  final double elevationOffsetMeters;
  final double startCutbackMeters;
  final double endCutbackMeters;
  final BeamVerticalJustificationOption verticalJustification;
  final double? volumeCubicMeters;
}
