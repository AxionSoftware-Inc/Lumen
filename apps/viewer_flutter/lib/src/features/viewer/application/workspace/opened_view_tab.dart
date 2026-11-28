import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../schedules/domain/project_schedule_kind.dart';
import '../../domain/view/view_presentation.dart';
import '../../presentation/viewport/render_scene_viewport_types.dart';

/// A semantic reference to a view opened in the model workspace.
///
/// Geometry remains owned by the active project. A tab only stores the recipe
/// required to restore a view and its presentation preferences.
enum OpenedViewKind {
  threeD,
  floorPlan,
  elevation,
  section,
  sheet,
  schedule,
}

class OpenedViewTab {
  OpenedViewTab({
    required this.id,
    required this.label,
    required this.kind,
    this.projectionMode,
    this.levelId,
    this.section,
    this.sheetId,
    this.scheduleKind,
    this.cameraState,
    this.scaleDenominator = 100,
    RenderSceneDisplayStyle displayStyle = RenderSceneDisplayStyle.solid,
    RenderSceneOrbitProjectionStyle orbitProjectionStyle =
        RenderSceneOrbitProjectionStyle.perspective,
  }) : presentation = ViewPresentation(
          displayStyle: displayStyle,
          orbitProjectionStyle: orbitProjectionStyle,
        );

  final String id;
  final String label;
  final OpenedViewKind kind;
  final RenderSceneProjectionMode? projectionMode;
  final int? levelId;
  final RenderSceneSection? section;
  final String? sheetId;
  final ProjectScheduleKind? scheduleKind;
  final RenderSceneCameraState? cameraState;
  final int scaleDenominator;
  final ViewPresentation presentation;

  RenderSceneDisplayStyle get displayStyle => presentation.displayStyle;
  RenderSceneOrbitProjectionStyle get orbitProjectionStyle =>
      presentation.orbitProjectionStyle;

  /// Whether this tab represents a user-created camera perspective viewpoint.
  bool get isCameraView => id.startsWith('camera-');

  OpenedViewTab copyWith({
    String? label,
    RenderSceneProjectionMode? projectionMode,
    RenderSceneDisplayStyle? displayStyle,
    RenderSceneOrbitProjectionStyle? orbitProjectionStyle,
    RenderSceneCameraState? cameraState,
    int? scaleDenominator,
  }) {
    return OpenedViewTab(
      id: id,
      label: label ?? this.label,
      kind: kind,
      projectionMode: projectionMode ?? this.projectionMode,
      levelId: levelId,
      section: section,
      sheetId: sheetId,
      scheduleKind: scheduleKind,
      cameraState: cameraState ?? this.cameraState,
      scaleDenominator: scaleDenominator ?? this.scaleDenominator,
      displayStyle: displayStyle ?? this.displayStyle,
      orbitProjectionStyle: orbitProjectionStyle ?? this.orbitProjectionStyle,
    );
  }
}
