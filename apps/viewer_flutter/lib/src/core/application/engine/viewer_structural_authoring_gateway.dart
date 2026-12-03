import '../render_scene/render_scene_models.dart';

/// Discipline-specific engineering mutations for structural elements (columns, beams, joins).
abstract interface class ViewerStructuralAuthoringGateway {
  Future<RenderSceneLoadResult> createColumn({
    required int levelId,
    required RenderScenePoint position,
    required double widthMeters,
    required double depthMeters,
    required double heightMeters,
    int materialId = 0,
  });

  Future<RenderSceneLoadResult> createBeam({
    required int levelId,
    required RenderScenePoint start,
    required RenderScenePoint end,
    required double widthMeters,
    required double heightMeters,
    double elevationOffsetMeters = 0.0,
    int verticalJustification = 0,
    int materialId = 0,
  });

  Future<RenderSceneLoadResult> updateColumn({
    required int columnId,
    required double widthMeters,
    required double depthMeters,
    required double heightMeters,
    int materialId = 0,
  });

  Future<RenderSceneLoadResult> updateBeam({
    required int beamId,
    required RenderScenePoint start,
    required RenderScenePoint end,
    required double widthMeters,
    required double heightMeters,
    double elevationOffsetMeters = 0.0,
    int verticalJustification = 0,
    int materialId = 0,
  });

  Future<RenderSceneLoadResult> setBeamElevationOffset({
    required int beamId,
    required double offsetMeters,
  });

  Future<RenderSceneLoadResult> setBeamCutbacks({
    required int beamId,
    required double startCutbackMeters,
    required double endCutbackMeters,
  });

  Future<RenderSceneLoadResult> setBeamVerticalJustification({
    required int beamId,
    required int verticalJustification,
  });
}
