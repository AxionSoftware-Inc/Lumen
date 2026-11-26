import 'dart:async';

import '../../../../app/settings/app_settings_model.dart';
import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../core/domain/units/project_unit_settings.dart';
import '../../../../core/presentation/design_system/arvela_brand.dart';
import '../../application/workspace/opened_view_tab.dart';
import '../viewport/render_scene_viewport_types.dart';

/// Shared mutable session state for the active viewer workspace.
///
/// Centralizing these fields prevents `viewer_home_page_state.dart` from
/// passing dozens of individual getter/setter closures to every coordinator.
class WorkspaceSessionState {
  WorkspaceSessionState({
    required this.settings,
    required this.projectionMode,
    Set<String>? visibleKinds,
  }) : visibleKinds = visibleKinds ?? <String>{};

  RenderScene? scene;
  int? activeLevelId;
  RenderSceneSection? activeSectionView;
  Set<String> visibleKinds;

  RenderSceneProjectionMode projectionMode;
  RenderSceneOrbitProjectionStyle orbitProjectionStyle =
      RenderSceneOrbitProjectionStyle.perspective;
  RenderSceneDisplayStyle displayStyle = RenderSceneDisplayStyle.solid;
  double planViewRangeMeters = 2.0;

  ProjectUnitSettings units = const ProjectUnitSettings.defaults();
  ViewerAppSettings settings;

  String currentProjectName = ArvelaBrand.projectName;
  bool hasUserNamedProject = false;
  bool projectHasChanges = false;

  int sceneDataRevision = 0;
  int sceneLoadGeneration = 0;
  bool stagedProjectLoading = false;
  bool interiorDetailsLoaded = false;

  bool usesProjectionDefaultVisibility = true;
  bool usesProjectionDefaultDisplayStyle = true;
  bool isCapturingProjectPreview = false;
  bool tabCloseInFlight = false;
  bool canUndo = false;
  bool canRedo = false;

  RenderSceneObject? customGroundPlane;
  double? customGroundElevation;
  String? customGroundColor;
  bool groundPlaneDeleted = false;

  OpenedViewTab? restoredInitialView;
  String? lastViewportUiSignature;
  String? lastObservedSheetWorkspaceSignature;

  Timer? recoveryAutosaveTimer;
  bool recoveryWriteInFlight = false;

  bool get hasDeferredProjectDetails =>
      stagedProjectLoading && !interiorDetailsLoaded;
}
