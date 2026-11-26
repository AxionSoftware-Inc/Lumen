// ignore_for_file: unused_element, unused_element_parameter

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import '../../../../core/application/engine/viewer_bim_cache_gateway.dart';
import '../../../../core/application/concurrency/async_serial_queue.dart';
import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../core/domain/units/project_unit_settings.dart';
import '../../../../core/infrastructure/storage/app_project_storage.dart';
import '../../../../core/infrastructure/telemetry/app_telemetry.dart';
import '../../../../core/presentation/design_system/arvela_brand.dart';
import '../../../../app/composition/viewer_app_dependencies.dart';
import '../../../../app/composition/project_model_import_session_loader.dart';
import '../../../../app/composition/viewer_start_dependencies.dart';
import '../../../../app/routing/onboarding_page.dart';
import '../../../../app/settings/app_settings_model.dart';
import '../../../../app/settings/app_settings_presentation.dart';
import '../../../../app/settings/app_settings_store.dart';
import 'package:printing/printing.dart';
import '../../../documentation/application/document_models.dart';
import '../../../documentation/presentation/export/document_pdf_service.dart';
import '../../../documentation/presentation/sheet_canvas.dart';
import '../../../documentation/presentation/sheet_workspace_controller.dart';
import '../../../projects/presentation/export/bim_export_dialog.dart';
import '../../../sync/arvela_wifi_sync_server.dart';
import '../../../annotations/application/annotation_workspace_runtime.dart';
import '../../../annotations/domain/annotative_scale.dart';
import '../../../authoring/application/authoring_command_service.dart';
import '../../../authoring/application/unified_scene_mutation_coordinator.dart';
import '../../../authoring/application/viewer_authoring_ports.dart';
import '../../../authoring/presentation/authoring_state_coordinator.dart';
import '../../../authoring/presentation/draft_confirm_coordinator.dart';
import '../../../authoring/presentation/levels/level_commands_controller.dart';
import '../../../authoring/presentation/viewer_draft_session_controller.dart';
import '../../../authoring/presentation/clipboard/bim_clipboard_service.dart';
import '../../../authoring/presentation/clipboard/paste_to_levels_dialog.dart';
import '../../../authoring/presentation/levels/level_management.dart';
import '../selection/select_by_category_dialog.dart';
import '../../../authoring/application/roof/automatic_flat_roof_planner.dart';
import '../../../authoring/application/room/room_placement_preview_planner.dart';
import '../../../families/application/family_instance_adapter.dart';
import '../../../families/application/family_authoring_gateway.dart';
import '../../../families/application/family_command_service.dart';
import 'family_import_commands_controller.dart';
import '../../../../family_authoring/family_authoring_module.dart';
import '../../../elements/application/bim_element_registry.dart';
import '../../../elements/application/opening_element_parameters.dart';
import '../../../../core/domain/assemblies/floor_type_catalog.dart';
import '../../../elements/domain/types/opening_type_catalog.dart';
import '../../../elements/application/wall_element_parameters.dart';
import '../../../../core/domain/assemblies/wall_type_catalog.dart';
import '../../../elements/presentation/inspector_controller.dart';
import '../../../elements/presentation/property_editor/property_editor.dart';
import '../../../projects/application/project_lifecycle_service.dart';
import '../../../projects/application/project_persistence_service.dart';
import '../../../projects/infrastructure/project_recovery_store.dart';
import '../../../projects/application/project_session_controller.dart';
import '../../../projects/presentation/browser/project_browser_panel.dart';
import '../../../projects/presentation/browser/project_browser_views.dart';
import '../../../projects/presentation/project_lifecycle_coordinator.dart';
import '../../../projects/presentation/project_model_import_coordinator.dart';
import '../../../projects/presentation/project_samples_coordinator.dart';
import '../../../projects/presentation/project_staged_loading_coordinator.dart';
import '../../../projects/presentation/project_storage_coordinator.dart';
import '../../../schedules/presentation/quantity_schedule_dialog.dart';
import '../../../authoring/application/scene/render_scene_editor.dart';
import '../../../authoring/application/scene/render_scene_ground_helper.dart';
import '../../../schedules/application/render_scene_estimator.dart';
import '../../infrastructure/render_scene_source.dart';
import '../../../authoring/application/scene_mutation_service.dart';
import '../../application/scene_view_service.dart';
import '../selection_controller.dart';
import '../../../projects/presentation/start_screen.dart';
import '../../../projects/application/start_screen/start_screen_models.dart';
import '../../../projects/application/start_screen/project_launch_controller.dart';
import '../../../projects/application/start_screen/project_open_document_picker.dart';
import '../../../projects/application/start_screen/start_screen_recovery_repository.dart';
import '../../../projects/application/start_screen/start_screen_project_preview_repository.dart';
import '../../../projects/application/import/ifc_import_policy.dart';
import '../../../projects/application/import/large_project_load_policy.dart';
import '../../../authoring/presentation/tools/level_tool_controller.dart';
import '../../../authoring/application/geometry/opening_authoring_geometry.dart';
import '../../../authoring/presentation/tools/opening_tool_controller.dart';
import '../../../authoring/application/geometry/plan_sketch_geometry.dart';
import '../../../authoring/application/geometry/stair_authoring_geometry.dart';
import '../../../authoring/application/geometry/surface_authoring_geometry.dart';
import '../../../authoring/presentation/tools/surface_tool_controller.dart';
import '../../../authoring/presentation/tools/stair_tool_controller.dart';
import '../../../authoring/presentation/tools/stair_and_room_viewport_handlers.dart';
import '../../../authoring/presentation/tools/surface_editing_viewport_handler.dart';
import '../../../authoring/presentation/tools/trim_extend_tool_controller.dart';
import '../../../authoring/presentation/tools/viewport_authoring_tool_handler.dart';
import '../../../authoring/presentation/tools/viewport_input_coordinator.dart';
import '../../../authoring/presentation/tools/viewport_move_start_handlers.dart';
import '../../../authoring/presentation/tools/wall_drafting_viewport_handler.dart';
import '../../../authoring/presentation/tools/wall_editing_viewport_handler.dart';
import '../../../authoring/presentation/tools/wall_tool_controller.dart';
import '../../../authoring/application/geometry/family_wall_snapping.dart';
import '../../../authoring/application/geometry/wall_authoring_geometry.dart';
import '../../../authoring/application/geometry/wall_repair_geometry.dart';
import '../../application/workspace/opened_view_tab.dart';
import 'opened_view_tab_bar.dart';
import '../../application/navigation/view_navigation_coordinator.dart';
import '../../application/navigation/view_navigation_policy.dart';
import '../../../../app/workspace/active_view_runtime_synchronizer.dart';
import '../../application/workspace/view_workspace_store.dart';
import '../../application/workspace/view_tab_lifecycle_controller.dart';
import '../../../projects/application/import/model_import_models.dart';
import '../../../projects/infrastructure/import/cad/cad_drawing_parser.dart';
import '../../../projects/infrastructure/import/adapters/image_model_import_adapter.dart';
import '../../../projects/infrastructure/import/model_import_service.dart';
import '../../../projects/presentation/import/import_action_modal.dart';
import '../viewport/underlay_image_cache.dart';
import '../../../../core/application/engine/viewer_project_session.dart';
import '../../../../plugins/bim_material_manager/bim_material_manager_plugin.dart';
import 'workspace_chrome.dart';
import 'workspace_draft_action_bars.dart';
import 'workspace_error_banner.dart';
import 'workspace_section_controller.dart';
import 'workspace_side_panel_host.dart';
import 'viewer_view_state_coordinator.dart';
import 'project_views_coordinator.dart';
import 'viewer_workspace_ui_controller.dart';
import 'view_commands_controller.dart';
import 'workspace_layout_builder.dart';
import 'workspace_scene_interaction_coordinator.dart';
import 'viewport_settings_inspector_card.dart';
import '../viewport/render_scene_viewport_controller.dart';
import '../viewport/render_scene_viewport_planar.dart';
import '../viewport/render_scene_viewport_painter.dart';
import '../viewport/render_scene_viewport_projection.dart';
import '../viewport/render_scene_viewport_types.dart';
import '../viewport/render_scene_viewport_widget.dart';
import '../../application/viewport/viewer_viewport_scene_policy.dart';
import '../inspector/draft_editor_card.dart';
import '../inspector/inspector_info_widgets.dart';
import '../inspector/level_toolbar_controls.dart';
import '../inspector/numeric_field.dart';
import '../../../../plugins/architectural_style_renderer/architectural_style_plugin.dart';
import '../../../../plugins/object_pattern_style/object_pattern_style_plugin.dart';


enum _ResidentialTemplateKind {
  default3,
  tower9,
  campus6x9,
  town9,
  megatown100x9,
  megacity100x90,
  modern3,
  glassTower9,
  glassCampus6x9,
  professionalHouse,
  structuralFrame,
  structuralPlusWalls,
}

class ViewerHomePage extends StatefulWidget {
  const ViewerHomePage({
    super.key,
    required this.source,
    this.dependencies,
    this.syncCoordinator,
    this.preferEngineBackedBundledSample = false,
    this.initialTemplate,
    this.initialIfcPath,
    this.initialProjectJson,
    this.initialProjectName,
    this.initialProjectPath,
    this.projectPreviewRepository,
    this.projectPreviewKey,
    this.initialBlankProject = false,
    this.initialSelectKind,
    this.initialOpenMaterials = false,
    this.viewportTheme = RenderSceneViewportTheme.light,
    this.appTheme = AppThemeMode.light,
    this.largeTouchTargets = true,
    this.highContrast = false,
    this.textScale = 1.0,
    this.onAppThemeChanged,
    this.onViewportThemeChanged,
    this.onLargeTouchTargetsChanged,
    this.onHighContrastChanged,
    this.onTextScaleChanged,
    this.settings,
    this.onSettingsChanged,
    this.onReturnToStart,
  });

  final RenderSceneSource source;
  final ViewerAppDependencies? dependencies;
  final SyncCoordinatorService? syncCoordinator;
  final bool preferEngineBackedBundledSample;
  final WorkspaceTemplate? initialTemplate;
  final String? initialIfcPath;
  final String? initialProjectJson;
  final String? initialProjectName;
  final String? initialProjectPath;
  final StartScreenProjectPreviewRepository? projectPreviewRepository;
  final String? projectPreviewKey;
  final bool initialBlankProject;
  final String? initialSelectKind;
  final bool initialOpenMaterials;
  final RenderSceneViewportTheme viewportTheme;
  final AppThemeMode appTheme;
  final bool largeTouchTargets;
  final bool highContrast;
  final double textScale;
  final ValueChanged<AppThemeMode>? onAppThemeChanged;
  final ValueChanged<AppViewportTheme>? onViewportThemeChanged;
  final ValueChanged<bool>? onLargeTouchTargetsChanged;
  final ValueChanged<bool>? onHighContrastChanged;
  final ValueChanged<double>? onTextScaleChanged;
  final ViewerAppSettings? settings;
  final ValueChanged<ViewerAppSettings>? onSettingsChanged;
  final Future<void> Function()? onReturnToStart;

  @override
  State<ViewerHomePage> createState() => _ViewerHomePageState();
}


class _ViewerHomePageState extends State<ViewerHomePage>
    with WidgetsBindingObserver {
  static const double _defaultWallThicknessMeters =
      RenderSceneEditor.defaultWallThicknessMeters;
  static const double _defaultWallHeightMeters =
      RenderSceneEditor.defaultWallHeightMeters;
  static const int _nativeFirstIfcThresholdBytes = 20 * 1024 * 1024;
  static final List<String> _coreKindOrder =
      BimElementRegistry.standard.coreKindOrder;

  final RenderSceneViewportController _viewportController =
      RenderSceneViewportController();
  final GlobalKey _projectPreviewBoundaryKey = GlobalKey();
  final WallToolController _wallTool = WallToolController();
  final LevelToolController _levelTool = LevelToolController();
  final OpeningToolController _openingTool = OpeningToolController();
  final SurfaceToolController _surfaceTool = SurfaceToolController();
  final StairToolController _stairTool = StairToolController();
  final TrimExtendToolController _trimTool = TrimExtendToolController();
  final BimClipboardService _clipboard = BimClipboardService();
  final ArchitecturalStyleController _styleController =
      ArchitecturalStyleController(isEnabled: false);
  final ObjectStyleRegistry _objectStyleRegistry = ObjectStyleRegistry();
  late final SelectionController _selectionController;
  late final InspectorController _inspectorController;
  late final AuthoringCommandService _authoringCommands;
  late final UnifiedSceneMutationCoordinator _mutationCoordinator;
  late final WorkspaceSectionController _sectionController;
  late final StairViewportHandler _stairHandler;
  late final RoomViewportHandler _roomHandler;
  late final WallDraftingViewportHandler _wallDraftingHandler;
  late final WallEditingViewportHandler _wallEditingHandler;
  late final SurfaceEditingViewportHandler _surfaceEditingHandler;
  late final AuthoringStateCoordinator _authoringStateCoordinator;
  late final ViewCommandsController _viewCommandsController;
  late final LevelCommandsController _levelCommandsController;
  late final ProjectStorageCoordinator _projectStorageCoordinator;
  late final ProjectLifecycleCoordinator _projectLifecycleCoordinator;
  late final ProjectViewsCoordinator _projectViewsCoordinator;
  late final ViewportMoveStartHandlers _moveStartHandlers;
  late final DraftConfirmCoordinator _draftConfirmCoordinator;
  late final ViewportInputCoordinator _inputCoordinator;
  late final WorkspaceSidePanelBuilder _sidePanelBuilder;
  late final WorkspaceSceneInteractionCoordinator _sceneInteractionCoordinator;
  late final WorkspaceLayoutBuilder _layoutBuilder;
  late final ProjectModelImportCoordinator _modelImportCoordinator;
  late final ProjectSamplesCoordinator _samplesCoordinator;
  late final ProjectStagedLoadingCoordinator _stagedLoadingCoordinator;
  late final ViewerViewStateCoordinator _viewStateCoordinator;
  late final FamilyImportCommandsController _familyImportCommands;
  late final FamilyCommandService _familyCommands;
  late final ViewerAppDependencies _dependencies;
  late final ProjectLifecycleService<ViewerEngineSession> _projectLifecycle;
  late final ProjectPersistenceService _projectPersistence;
  late final ProjectSessionController<ViewerEngineSession> _projectSession;
  late final SceneViewService _sceneViews;
  late final SheetWorkspaceController _sheetWorkspace;

  ViewerEngineSession? get _engineRepository => _projectSession.session;
  bool get _engineBackedMode => _projectSession.isEngineBacked;

  final ViewerWorkspaceUiController _uiController =
      ViewerWorkspaceUiController();
  final ViewerDraftSessionController _draftSession =
      ViewerDraftSessionController();

  RenderScene? _scene;
  ViewerAppSettings _settings = const ViewerAppSettings.defaults();
  ProjectUnitSettings _projectUnitSettings =
      const ProjectUnitSettings.defaults();
  String? get _statusMessage => _uiController.statusMessage;
  set _statusMessage(String? value) => _uiController.statusMessage = value;
  String? get _loadError => _uiController.loadError;
  set _loadError(String? value) => _uiController.loadError = value;
  bool get _isBusy => _uiController.isBusy;
  set _isBusy(bool value) => _uiController.isBusy = value;
  int _sceneLoadGeneration = 0;
  // Large imports expose a useful structural scene first. The rest of the
  // semantic envelope stays available from the engine and is requested only
  // after the opening stage or an explicit interior-details action.
  bool _stagedProjectLoading = false;
  bool _interiorDetailsLoaded = false;
  // Monotonic presentation token for the authoritative document snapshot.
  // Deferred reads must never be allowed to commit after an edit, undo or
  // reload has advanced this token.
  int _sceneDataRevision = 0;
  bool get _isViewNavigationBusy => _uiController.isViewNavigationBusy;
  set _isViewNavigationBusy(bool value) =>
      _uiController.isViewNavigationBusy = value;
  bool _tabCloseInFlight = false;
  bool _projectHasChanges = false;
  bool _groundPlaneDeleted = false;
  RenderSceneObject? _customGroundPlane;
  StreamSubscription<SyncIncomingProject>? _incomingProjectSubscription;
  double? _customGroundElevation;
  String? _customGroundColor;
  // The project-card preview captures the composed viewport. Keep the
  // navigation cube out of that image; it remains visible in the live
  // viewport and continues to control the same camera.
  bool _isCapturingProjectPreview = false;
  // Loaded before the first project scene is committed. Project entry uses
  // this lightweight preference to restore the last active view without
  // recreating the old plan + 3D tab pair.
  OpenedViewTab? _restoredInitialView;
  bool _canUndo = false;
  bool _canRedo = false;
  String _currentProjectName = ArvelaBrand.projectName;
  bool _hasUserNamedProject = false;
  final ProjectRecoveryStore _recoveryStore = ProjectRecoveryStore();
  Timer? _recoveryAutosaveTimer;
  bool _recoveryWriteInFlight = false;
  bool get _showSidePanel => _uiController.showSidePanel;
  set _showSidePanel(bool value) => _uiController.showSidePanel = value;
  AuthoringToolDockSide get _authoringToolDockSide =>
      _uiController.authoringToolDockSide;
  set _authoringToolDockSide(AuthoringToolDockSide value) =>
      _uiController.authoringToolDockSide = value;
  WorkspaceSidePanelTab get _sidePanelTab => _uiController.sidePanelTab;
  set _sidePanelTab(WorkspaceSidePanelTab value) =>
      _uiController.sidePanelTab = value;
  bool get _showDiagnostics => _uiController.showDiagnostics;
  set _showDiagnostics(bool value) => _uiController.showDiagnostics = value;
  String? get _engineLoadDiagnostic => _uiController.engineLoadDiagnostic;
  set _engineLoadDiagnostic(String? value) =>
      _uiController.engineLoadDiagnostic = value;
  // Camera deltas are emitted for every gesture sample. Keep the workspace
  // rebuild reserved for semantic viewport changes such as selection and
  // level highlighting; pan/zoom is painted by the viewport itself.
  String? _lastViewportUiSignature;
  String? _lastObservedSheetWorkspaceSignature;
  int? _activeLevelId;
  RenderSceneSection? _activeSectionView;
  final ViewWorkspaceStore _viewWorkspace = ViewWorkspaceStore.standard(
    onActiveViewChanged: const ActiveViewRuntimeSynchronizer().sync,
  );
  final ViewNavigationCoordinator _viewNavigation = ViewNavigationCoordinator();
  // Every authoritative mutation uses this lane before presenting a scene in
  // the viewport. Domain mutations stay independent; presentation ordering is
  // centralized here so a late door/wall result cannot overwrite a newer one.
  final AsyncSerialQueue _sceneCommitQueue = AsyncSerialQueue();

  List<OpenedViewTab> get _openedViewTabs => _viewWorkspace.tabs;
  String? get _activeViewTabId => _viewWorkspace.activeTabId;
  set _activeViewTabId(String? value) => _viewWorkspace.setActiveTab(value);
  Map<String, OpenedViewTab> get _viewPresentationById =>
      _viewWorkspace.savedPresentations;
  Map<String, RenderScene> get _sheetViewScenes => _viewWorkspace.sheetScenes;
  RenderScene? get _sheetSourceScene => _viewWorkspace.sheetSourceScene;
  bool get _workspaceBusy => _isBusy || _isViewNavigationBusy;
  bool get _hasDeferredProjectDetails =>
      _stagedProjectLoading && !_interiorDetailsLoaded;
  double _planViewRangeMeters = 2.0;

  RenderSceneProjectionMode _projectionMode = kDefaultPlanProjectionMode;
  RenderSceneOrbitProjectionStyle _orbitProjectionStyle =
      RenderSceneOrbitProjectionStyle.perspective;
  RenderSceneDisplayStyle _displayStyle = RenderSceneDisplayStyle.solid;
  RenderSceneInteractionMode get _interactionMode =>
      _draftSession.interactionMode;
  set _interactionMode(RenderSceneInteractionMode value) =>
      _draftSession.interactionMode = value;
  RenderScenePoint? get _draftWallStart => _draftSession.draftWallStart;
  set _draftWallStart(RenderScenePoint? value) =>
      _draftSession.draftWallStart = value;
  RenderScenePoint? get _draftWallEnd => _draftSession.draftWallEnd;
  set _draftWallEnd(RenderScenePoint? value) =>
      _draftSession.draftWallEnd = value;
  RenderScenePoint? get _draftSectionStart => _draftSession.draftSectionStart;
  set _draftSectionStart(RenderScenePoint? value) =>
      _draftSession.draftSectionStart = value;
  RenderScenePoint? get _draftSectionEnd => _draftSession.draftSectionEnd;
  set _draftSectionEnd(RenderScenePoint? value) =>
      _draftSession.draftSectionEnd = value;
  RenderSceneObject? get _draftMoveTarget => _draftSession.draftMoveTarget;
  set _draftMoveTarget(RenderSceneObject? value) =>
      _draftSession.draftMoveTarget = value;
  RenderSceneObject? get _draftRoom => _draftSession.draftRoom;
  set _draftRoom(RenderSceneObject? value) => _draftSession.draftRoom = value;
  RenderScenePoint? get _draftRoomPoint => _draftSession.draftRoomPoint;
  set _draftRoomPoint(RenderScenePoint? value) =>
      _draftSession.draftRoomPoint = value;
  bool get _draftRoomValid => _draftSession.draftRoomValid;
  set _draftRoomValid(bool value) => _draftSession.draftRoomValid = value;
  RenderScenePoint? get _moveAnchorPoint => _draftSession.moveAnchorPoint;
  set _moveAnchorPoint(RenderScenePoint? value) =>
      _draftSession.moveAnchorPoint = value;
  RenderScenePoint? get _moveWallOriginalStart =>
      _draftSession.moveWallOriginalStart;
  set _moveWallOriginalStart(RenderScenePoint? value) =>
      _draftSession.moveWallOriginalStart = value;
  RenderScenePoint? get _moveWallOriginalEnd =>
      _draftSession.moveWallOriginalEnd;
  set _moveWallOriginalEnd(RenderScenePoint? value) =>
      _draftSession.moveWallOriginalEnd = value;
  WallArcGeometry? get _draftWallArcGeometry =>
      _draftSession.draftWallArcGeometry;
  set _draftWallArcGeometry(WallArcGeometry? value) =>
      _draftSession.draftWallArcGeometry = value;
  RenderScenePoint? get _draftMoveElementPoint =>
      _draftSession.draftMoveElementPoint;
  set _draftMoveElementPoint(RenderScenePoint? value) =>
      _draftSession.draftMoveElementPoint = value;
  int? get _draftMoveLevelId => _draftSession.draftMoveLevelId;
  set _draftMoveLevelId(int? value) => _draftSession.draftMoveLevelId = value;
  double? get _moveLevelOriginalElevation =>
      _draftSession.moveLevelOriginalElevation;
  set _moveLevelOriginalElevation(double? value) =>
      _draftSession.moveLevelOriginalElevation = value;
  WallMoveMode get _wallMoveMode => _draftSession.wallMoveMode;
  set _wallMoveMode(WallMoveMode value) => _draftSession.wallMoveMode = value;
  String? get _editStatusMessage => _uiController.editStatusMessage;
  set _editStatusMessage(String? value) =>
      _uiController.editStatusMessage = value;
  RenderSceneObject? get _editingSurfaceTarget =>
      _draftSession.editingSurfaceTarget;
  set _editingSurfaceTarget(RenderSceneObject? value) =>
      _draftSession.editingSurfaceTarget = value;
  int? get _draggingSurfaceVertexIndex =>
      _draftSession.draggingSurfaceVertexIndex;
  set _draggingSurfaceVertexIndex(int? value) =>
      _draftSession.draggingSurfaceVertexIndex = value;
  bool get _snapDraftToGrid => _settings.snappingEnabled && _settings.gridSnap;
  double get _gridStepMeters => _settings.gridSpacing;
  bool get _surfaceBoundaryMultiTouch =>
      _draftSession.surfaceBoundaryMultiTouch;
  set _surfaceBoundaryMultiTouch(bool value) =>
      _draftSession.surfaceBoundaryMultiTouch = value;
  // A hosted opening belongs to the wall touched at gesture start.  Keeping
  // this separate from the hover preview prevents a release hit-test on a
  // neighbouring/overlapping wall from changing the host or mirroring the
  // wall-local offset just before commit.
  bool get _openingGestureActive => _draftSession.openingGestureActive;
  set _openingGestureActive(bool value) =>
      _draftSession.openingGestureActive = value;
  double? get _wallOpeningDragStartOffset =>
      _draftSession.wallOpeningDragStartOffset;
  set _wallOpeningDragStartOffset(double? value) =>
      _draftSession.wallOpeningDragStartOffset = value;
  final List<String> _androidMutationTrace = <String>[];
  // Wall gestures can arrive before the previous engine mutation has
  // finished. Keep the commits ordered instead of dropping the next segment.
  Future<void> _wallCommitTail = Future<void>.value();
  RenderScene? _wallSnapIndexScene;
  WallSnapIndex? _wallSnapIndex;
  int? _wallSnapIndexLevelId;
  int? _wallSnapIndexExcludeWallId;

  RenderSceneObject? get _draftHostWall => _openingTool.hostWall;
  set _draftHostWall(RenderSceneObject? value) =>
      _openingTool.setHostWall(value);
  double get _draftOpeningOffsetMeters => _openingTool.offsetMeters;
  set _draftOpeningOffsetMeters(double value) => _openingTool.setOffset(value);
  double get _draftOpeningWidthMeters => _openingTool.widthMeters;
  set _draftOpeningWidthMeters(double value) => _openingTool.setWidth(value);
  double get _draftOpeningHeightMeters => _openingTool.heightMeters;
  set _draftOpeningHeightMeters(double value) => _openingTool.setHeight(value);
  double get _draftOpeningSillHeightMeters => _openingTool.sillHeightMeters;
  set _draftOpeningSillHeightMeters(double value) =>
      _openingTool.setSillHeight(value);

  RenderScenePoint? get _draftSurfaceStart => _surfaceTool.start;
  set _draftSurfaceStart(RenderScenePoint? value) => _surfaceTool.start = value;
  RenderScenePoint? get _draftSurfaceEnd => _surfaceTool.end;
  set _draftSurfaceEnd(RenderScenePoint? value) => _surfaceTool.end = value;
  List<RenderScenePoint> get _draftSurfacePoints => _surfaceTool.points;
  Set<int> get _draftSurfaceWallIds => _surfaceTool.wallIds;
  RenderSceneSurfaceDrawMode get _surfaceDrawMode => _surfaceTool.drawMode;
  set _surfaceDrawMode(RenderSceneSurfaceDrawMode value) =>
      _surfaceTool.drawMode = value;
  double get _draftSurfaceThicknessMeters => _surfaceTool.thicknessMeters;
  set _draftSurfaceThicknessMeters(double value) =>
      _surfaceTool.thicknessMeters = value;
  double get _draftSurfaceHeightMeters => _surfaceTool.heightMeters;
  set _draftSurfaceHeightMeters(double value) =>
      _surfaceTool.heightMeters = value;
  double get _draftFloorTopElevationMeters => _surfaceTool.floorTopMeters;
  set _draftFloorTopElevationMeters(double value) =>
      _surfaceTool.floorTopMeters = value;
  double get _draftCeilingHeightOffsetMeters =>
      _surfaceTool.ceilingOffsetMeters;
  set _draftCeilingHeightOffsetMeters(double value) =>
      _surfaceTool.ceilingOffsetMeters = value;

  bool get _isSurfaceAuthoring =>
      _interactionMode == RenderSceneInteractionMode.addFloor ||
      _interactionMode == RenderSceneInteractionMode.addCeiling ||
      _interactionMode == RenderSceneInteractionMode.addRoof;

  Set<String> get _authoringPickKinds => switch (_interactionMode) {
        RenderSceneInteractionMode.addDoor ||
        RenderSceneInteractionMode.addWindow ||
        RenderSceneInteractionMode.trimExtend =>
          const <String>{'wall'},
        RenderSceneInteractionMode.addFloor ||
        RenderSceneInteractionMode.addCeiling ||
        RenderSceneInteractionMode.addRoof =>
          switch (_surfaceDrawMode) {
            RenderSceneSurfaceDrawMode.pickWalls => const <String>{'wall'},
            // Room previews are generated client-side and are not guaranteed
            // to exist in the native pick index. Keep the plan point available
            // so Auto Room can resolve the enclosure under the user's finger.
            RenderSceneSurfaceDrawMode.autoRoom => const <String>{},
            _ => const <String>{},
          },
        RenderSceneInteractionMode.addRoom => const <String>{},
        _ => const <String>{},
      };

  int _selectionTierForObject(RenderSceneObject object) {
    final kind = object.kindKey;
    if (kind == 'door' || kind == 'window') return 0;
    if (kind == 'proxy' ||
        kind == 'column' ||
        kind == 'furniture' ||
        kind == 'fixture' ||
        kind == 'casework' ||
        kind == 'generic' ||
        kind == 'stair' ||
        object.materialCategory.toLowerCase() == 'furniture' ||
        object.metadata.containsKey('family_asset_id') ||
        object.metadata.containsKey('property.family_asset_id')) {
      return 1;
    }
    if (kind == 'wall' || kind == 'beam') return 2;
    if (kind == 'floor' || kind == 'ceiling' || kind == 'roof') return 3;
    if (kind == 'room') return 4;
    return 5;
  }

  RenderSceneObject? _resolvePlanPick(
    RenderScenePoint point,
    Set<String> allowedKinds,
    double toleranceMeters,
  ) {
    final scene = _scene;
    if (scene == null) return null;
    final repository = _engineRepository;
    try {
      // Plan symbols extend beyond the small opening mesh. Resolve them
      // before the native wall-body candidate so tapping a door swing or
      // window glazing line selects the hosted opening itself.
      if (allowedKinds.isEmpty) {
        final opening = RenderSceneQueries.openingAtPlanPoint(
          scene,
          point,
          toleranceMeters: toleranceMeters,
        );
        if (opening != null) return opening;
      }
      // Furniture and family fixtures take strict precedence in 2D plan view
      // over background slabs, ceilings, and floors!
      if (allowedKinds.isEmpty ||
          allowedKinds.contains('proxy') ||
          allowedKinds.contains('furniture')) {
        final nearbyFamily = _findFamilyNearPlanPoint(
          scene,
          point,
          toleranceMeters: toleranceMeters.clamp(0.2, 0.9),
        );
        if (nearbyFamily != null) {
          return nearbyFamily;
        }
      }
      if (_engineBackedMode && repository != null) {
        final candidates = repository.hitTest(
          point.x,
          point.y,
          toleranceMeters: toleranceMeters,
        );
        RenderSceneObject? bestCandidate;
        int bestTier = 9999;
        for (final candidate in candidates) {
          final object = scene.objectById(candidate.elementId);
          if (object == null) continue;
          if (_visibleKinds.isNotEmpty &&
              !_visibleKinds.contains(object.kindKey)) {
            continue;
          }
          if (allowedKinds.isNotEmpty && !allowedKinds.contains(object.kindKey)) {
            continue;
          }
          final tier = _selectionTierForObject(object);
          if (tier < bestTier) {
            bestTier = tier;
            bestCandidate = object;
            if (bestTier <= 1) break;
          }
        }
        if (bestCandidate != null) return bestCandidate;
      }
      // Furniture and family fixtures take strict precedence over background walls in 2D plan view.
      if (allowedKinds.isEmpty ||
          allowedKinds.contains('proxy') ||
          allowedKinds.contains('furniture')) {
        final nearbyFamily = _findFamilyNearPlanPoint(
          scene,
          point,
          toleranceMeters: toleranceMeters,
        );
        if (nearbyFamily != null &&
            (_visibleKinds.isEmpty ||
                _visibleKinds.contains(nearbyFamily.kindKey) ||
                _visibleKinds.contains('proxy') ||
                _visibleKinds.contains('furniture'))) {
          return nearbyFamily;
        }
      }
      if (allowedKinds.isEmpty || allowedKinds.contains('wall')) {
        final nearbyWall = _findWallNearPlanPoint(
          scene,
          point,
          toleranceMeters: toleranceMeters,
        );
        if (nearbyWall != null &&
            (_visibleKinds.isEmpty || _visibleKinds.contains('wall'))) {
          return nearbyWall;
        }
      }
      // Tap inside room interior selects the room element
      if (allowedKinds.isEmpty || allowedKinds.contains('room')) {
        final room = RenderSceneEditor.roomContainingPoint(
          scene,
          point,
          levelId: _activeLevelId,
        );
        if (room != null &&
            (_visibleKinds.isEmpty || _visibleKinds.contains('room'))) {
          return room;
        }
      }
    } catch (_) {
      // The mesh picker remains a safe fallback while a project is loading or
      // when a legacy engine does not expose the spatial query.
    }
    return null;
  }

  RenderSceneObject? _findFamilyNearPlanPoint(
    RenderScene scene,
    RenderScenePoint point, {
    double toleranceMeters = 0.25,
  }) {
    RenderSceneObject? best;
    var bestDistance = double.infinity;
    for (final object in scene.objects) {
      if (_activeLevelId != null &&
          object.levelId != null &&
          object.levelId != _activeLevelId) {
        continue;
      }
      final isFamily = object.kindKey == 'proxy' ||
          object.kindKey == 'furniture' ||
          object.kindKey == 'fixture' ||
          object.kindKey == 'casework' ||
          object.kindKey == 'column' ||
          object.kindKey == 'stair' ||
          object.materialCategory.toLowerCase() == 'furniture' ||
          object.metadata.containsKey('family_asset_id') ||
          object.metadata.containsKey('property.family_asset_id');
      if (!isFamily) continue;

      final bounds = object.bounds;
      if (!bounds.isFinite) continue;

      final minX = math.min(bounds.min.x, bounds.max.x) - toleranceMeters;
      final maxX = math.max(bounds.min.x, bounds.max.x) + toleranceMeters;
      final minY = math.min(
            math.min(bounds.min.y, bounds.max.y),
            math.min(bounds.min.z, bounds.max.z),
          ) -
          toleranceMeters;
      final maxY = math.max(
            math.max(bounds.min.y, bounds.max.y),
            math.max(bounds.min.z, bounds.max.z),
          ) +
          toleranceMeters;

      if (point.x >= minX &&
          point.x <= maxX &&
          point.y >= minY &&
          point.y <= maxY) {
        final centerX = (bounds.min.x + bounds.max.x) * 0.5;
        final centerY = (bounds.min.y.abs() > 1e-4)
            ? (bounds.min.y + bounds.max.y) * 0.5
            : (bounds.min.z + bounds.max.z) * 0.5;
        final dx = point.x - centerX;
        final dy = point.y - centerY;
        final dist = dx * dx + dy * dy;
        if (dist < bestDistance) {
          bestDistance = dist;
          best = object;
        }
      }
    }
    return best;
  }

  RenderSceneObject? _findWallNearPlanPoint(
    RenderScene scene,
    RenderScenePoint point, {
    double toleranceMeters = 0.45,
  }) {
    RenderSceneObject? best;
    var bestDistance = double.infinity;
    for (final wall in scene.objects) {
      if (wall.kindKey != 'wall' ||
          (_activeLevelId != null && wall.levelId != _activeLevelId)) {
        continue;
      }
      final start = RenderSceneEditor.wallStartPoint(wall);
      final end = RenderSceneEditor.wallEndPoint(wall);
      if (start == null || end == null) continue;
      final axis = end - start;
      final lengthSquared = axis.x * axis.x + axis.y * axis.y;
      if (lengthSquared <= 1e-9) continue;
      final rawT =
          ((point.x - start.x) * axis.x + (point.y - start.y) * axis.y) /
              lengthSquared;
      final t = rawT.clamp(0.0, 1.0);
      final projected = RenderScenePoint(
        x: start.x + axis.x * t,
        y: start.y + axis.y * t,
        z: point.z,
      );
      final dx = projected.x - point.x;
      final dy = projected.y - point.y;
      final distance = math.sqrt(dx * dx + dy * dy);
      final wallTolerance = math.max(
        toleranceMeters,
        (RenderSceneEditor.wallThickness(wall) ?? 0.30) * 0.5 + 0.12,
      );
      if (distance <= wallTolerance && distance < bestDistance) {
        best = wall;
        bestDistance = distance;
      }
    }
    return best;
  }

  void _traceAndroidMutation(String message) {
    if (!kDebugMode) return;
    final timestamp = DateTime.now().toIso8601String().split('T').last;
    setState(() {
      _androidMutationTrace.insert(0, '$timestamp  $message');
      if (_androidMutationTrace.length > 8) {
        _androidMutationTrace.removeRange(8, _androidMutationTrace.length);
      }
    });
  }

  /// Empty means “show all” in RenderSceneViewportController.
  Set<String> _visibleKinds = <String>{};
  bool _usesProjectionDefaultVisibility = true;
  bool _usesProjectionDefaultDisplayStyle = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _currentProjectName = widget.initialProjectName ?? _currentProjectName;
    _hasUserNamedProject = widget.initialProjectPath != null &&
        widget.initialProjectPath!.trim().isNotEmpty;
    _settings = widget.settings ?? const ViewerAppSettings.defaults();
    if (widget.settings != null) {
      _applySettingsToWorkspace(_settings);
    } else {
      unawaited(
        ViewerAppSettingsStore.load().then((loaded) {
          if (mounted) {
            _updateViewportState(() {
              _applySettingsToWorkspace(loaded);
            });
          }
        }),
      );
    }
    _viewportController.styleRegistry = _objectStyleRegistry;
    unawaited(_viewportController.setViewportTheme(widget.viewportTheme));
    unawaited(_viewportController.setShadowsEnabled(false));
    _selectionController = SelectionController(_viewportController);
    _selectionController.addListener(_onSelectionChangedForWorkspace);
    _inspectorController = InspectorController(_selectionController);
    _authoringCommands = AuthoringCommandService(
      ports: () {
        final session = _engineRepository;
        if (!_engineBackedMode || session == null) return null;
        return ViewerAuthoringPorts.fromSession(session);
      },
      creationGateway: () => _engineRepository,
      engineEnabled: () => _engineBackedMode,
    );
    _mutationCoordinator = UnifiedSceneMutationCoordinator(
      isEngineBacked: () => _engineBackedMode && _engineRepository != null,
      commands: _authoringCommands,
      applyEngineResult: (
        result, {
        required String message,
        int? revealElementId,
        int? selectElementId,
      }) =>
          _applyEngineSceneResult(
        result,
        message: message,
        revealElementId: revealElementId,
        selectElementId: selectElementId,
      ),
      applyFallbackScene: (
        scene, {
        required String message,
        bool authoritative = false,
        int? revealElementId,
        int? selectElementId,
      }) =>
          _applySceneChange(
        scene,
        message: message,
        authoritative: authoritative,
        revealElementId: revealElementId,
        selectElementId: selectElementId,
      ),
    );
    _familyCommands = FamilyCommandService(
      gateway: () {
        final session = _engineRepository;
        if (session is FamilyAuthoringGateway) {
          return session as FamilyAuthoringGateway;
        }
        return null;
      },
      engineEnabled: () => _engineBackedMode,
    );
    _dependencies = widget.dependencies ?? ViewerAppDependencies.production();
    _projectSession = _dependencies.projectSession;
    _projectLifecycle = _dependencies.projectLifecycle;
    _projectPersistence = _dependencies.projectPersistence;
    _sceneViews = _dependencies.createSceneViewService();
    _stairHandler = StairViewportHandler(
      uiController: _uiController,
      stairTool: _stairTool,
      viewportController: _viewportController,
      authoringCommands: _authoringCommands,
      getScene: () => _scene,
      isEngineBacked: () => _engineBackedMode && _engineRepository != null,
      activeLevel: _activeLevel,
      nextHigherLevel: _nextHigherLevel,
      draftLinePoint: _draftLinePoint,
      getUnits: () => _projectUnitSettings,
      applyEngineSceneResult: (result, {required String message}) =>
          _applyEngineSceneResult(result as RenderSceneLoadResult, message: message),
      clearDraft: _clearDraft,
      notifyState: _updateViewportState,
    );
    _roomHandler = RoomViewportHandler(
      uiController: _uiController,
      draftSession: _draftSession,
      viewportController: _viewportController,
      mutationCoordinator: _mutationCoordinator,
      getScene: () => _scene,
      getActiveLevelId: () => _activeLevelId,
      clearDraft: _clearDraft,
      notifyState: _updateViewportState,
    );
    _wallDraftingHandler = WallDraftingViewportHandler(
      uiController: _uiController,
      wallTool: _wallTool,
      viewportController: _viewportController,
      authoringCommands: _authoringCommands,
      defaultWallThicknessMeters: _defaultWallThicknessMeters,
      isMounted: () => mounted,
      getScene: () => _scene,
      isEngineBacked: () => _engineBackedMode,
      getEngineRepository: () => _engineRepository,
      activeLevel: _activeLevel,
      activeLevelElevation: _activeLevelElevation,
      activeLevelDefaultWallHeight: _activeLevelDefaultWallHeight,
      nextHigherLevel: _nextHigherLevel,
      wallDraftPoint: _wallDraftPoint,
      getUnits: () => _projectUnitSettings,
      traceAndroidMutation: _traceAndroidMutation,
      applySceneChange: _applySceneChange,
      notifyState: _updateViewportState,
    );
    _moveStartHandlers = ViewportMoveStartHandlers(
      uiController: _uiController,
      draftSession: _draftSession,
      levelTool: _levelTool,
      viewportController: _viewportController,
      mutationCoordinator: _mutationCoordinator,
      getScene: () => _scene,
      getProjectionMode: () => _projectionMode,
      getUnits: () => _projectUnitSettings,
      selectedObject: _selectedObject,
      activeLevel: _activeLevel,
      activeLevelDefaultWallHeight: _activeLevelDefaultWallHeight,
      pickLevelAtElevation: _pickLevelAtElevation,
      draftLinePoint: _draftLinePoint,
      setProjectionMode: _setProjectionMode,
      selectObject: _selectObject,
      draftCanConfirm: () => _draftCanConfirm,
      confirmDraft: _confirmDraft,
      clearDraft: _clearDraft,
      notifyState: _updateViewportState,
    );
    _draftConfirmCoordinator = DraftConfirmCoordinator(
      uiController: _uiController,
      draftSession: _draftSession,
      wallTool: _wallTool,
      levelTool: _levelTool,
      openingTool: _openingTool,
      surfaceTool: _surfaceTool,
      stairTool: _stairTool,
      trimTool: _trimTool,
      viewportController: _viewportController,
      authoringCommands: _authoringCommands,
      mutationCoordinator: _mutationCoordinator,
      isMounted: () => mounted,
      getScene: () => _scene,
      isEngineBacked: () => _engineBackedMode,
      getEngineRepository: () => _engineRepository,
      getActiveLevelId: () => _activeLevelId,
      getUnits: () => _projectUnitSettings,
      selectedObject: _selectedObject,
      setInteractionMode: _setInteractionMode,
      clearDraft: _clearDraft,
      commitLevelDraft: _commitLevelDraft,
      commitStairDraft: _commitStairDraft,
      commitOpeningDraft: _commitOpeningDraft,
      commitTrimExtend: _commitTrimExtend,
      commitRoomPlacement: _commitRoomPlacement,
      commitEditingSurfaceBoundary: _commitEditingSurfaceBoundary,
      commitSectionDraft: _commitSectionDraft,
      setWallAxisKeepingJoins: _setWallAxisKeepingJoins,
      roomPolygonForPickedWalls: _roomPolygonForPickedWalls,
      surfaceProfilePointsForCommit: _surfaceProfilePointsForCommit,
      surfaceTargetKind: _surfaceTargetKind,
      surfaceKindLabel: _surfaceKindLabel,
      levelElevationForActiveSurface: _levelElevationForActiveSurface,
      applyEngineSceneResult: _applyEngineSceneResult,
      applySceneChange: _applySceneChange,
      notifyState: _updateViewportState,
    );
    _inputCoordinator = ViewportInputCoordinator(
      uiController: _uiController,
      draftSession: _draftSession,
      wallTool: _wallTool,
      levelTool: _levelTool,
      openingTool: _openingTool,
      surfaceTool: _surfaceTool,
      stairTool: _stairTool,
      viewportController: _viewportController,
      getScene: () => _scene,
      getProjectionMode: () => _projectionMode,
      getUnits: () => _projectUnitSettings,
      getSnapDraftToGrid: () => _snapDraftToGrid,
      snapPoint: _snapPoint,
      selectedObject: _selectedObject,
      pickLevelAtElevation: _pickLevelAtElevation,
      selectLevel: _selectLevel,
      setActiveLevel: _setActiveLevel,
      selectObject: _selectObject,
      clearSelection: _clearSelection,
      openElevationViewTab: _openElevationViewTab,
      openSectionViewTab: _openSectionViewTab,
      handleAddWallTap: _handleAddWallTap,
      handleAddLevelTap: _handleAddLevelTap,
      handleMoveLevelStart: _handleMoveLevelStart,
      handleMoveWallTap: _handleMoveWallTap,
      handleMoveOpeningTap: _handleMoveOpeningTap,
      handleTrimExtendTap: _handleTrimExtendTap,
      updateRoomPlacementPreview: _updateRoomPlacementPreview,
      commitRoomPlacement: _commitRoomPlacement,
      handleSurfaceTap: _handleSurfaceTap,
      handleAddStairTap: _handleAddStairTap,
      handleAddSectionTap: _handleAddSectionTap,
      wallDraftPoint: _wallDraftPoint,
      levelDraftPoint: _levelDraftPoint,
      draftLinePoint: _draftLinePoint,
      syncWallArcDraft: _syncWallArcDraft,
      resolveHostWall: _resolveHostWall,
      updateOpeningDraftPreview: _updateOpeningDraftPreview,
      commitOpeningDraft: _commitOpeningDraft,
      updateMoveWallPreview: _updateMoveWallPreview,
      updateMoveOpeningPreview: _updateMoveOpeningPreview,
      surfaceBoundarySnap: _surfaceBoundarySnap,
      syncSurfaceDraftPreview: _syncSurfaceDraftPreview,
      updateSectionDraftPreview: _updateSectionDraftPreview,
      notifyState: _updateViewportState,
    );
    _sidePanelBuilder = WorkspaceSidePanelBuilder(
      uiController: _uiController,
      draftSession: _draftSession,
      wallTool: _wallTool,
      levelTool: _levelTool,
      openingTool: _openingTool,
      surfaceTool: _surfaceTool,
      stairTool: _stairTool,
      trimTool: _trimTool,
      sheetWorkspace: _sheetWorkspace,
      viewWorkspace: _viewWorkspace,
      viewportController: _viewportController,
      authoringCommands: _authoringCommands,
      familyCommands: _familyCommands,
      familyAssets: _dependencies.familyAssets,
      objectStyleRegistry: _objectStyleRegistry,
      getUnits: () => _projectUnitSettings,
      getProjectionMode: () => _projectionMode,
      getOrbitProjectionStyle: () => _orbitProjectionStyle,
      getDisplayStyle: () => _displayStyle,
      getPlanViewRangeMeters: () => _planViewRangeMeters,
      getVisibleKinds: () => _visibleKinds,
      getActiveLevelId: () => _activeLevelId,
      hasDeferredProjectDetails: () => _hasDeferredProjectDetails,
      availableKinds: _availableKinds,
      activeLevel: _activeLevel,
      draftCanConfirm: () => _draftCanConfirm,
      onSelectSidePanelTab: (tab) => _layoutBuilder.selectSidePanelTab(tab),
      onPlaceSheetView: _placeSheetView,
      onCreateSheet: _createSheet,
      onVisibleKindsChanged: _setVisibleKinds,
      onOpen3d: _open3dViewTab,
      onOpenFloorPlan: _openFloorPlanViewTab,
      onOpenElevation: _openElevationViewTab,
      onOpenSection: _openSectionViewTab,
      onCreateSection: _showSectionDialog,
      onDeleteSection: _deleteSection,
      onCreateCamera: _createCamera3dViewTab,
      onOpenViewTab: _openViewTab,
      onOpenRenderDialog: () => _layoutBuilder.openRenderDialog(),
      onDeleteCameraView: _deleteCameraView,
      onOpenSheet: _openSheetViewTab,
      onDeleteSheet: _deleteSheet,
      onDuplicateSheet: _duplicateSheet,
      onOpenSchedule: _openScheduleViewTab,
      onLoadInterior: _loadInteriorProjectDetails,
      onSetPlanViewRangeMeters: _setPlanViewRangeMeters,
      onApplyEngineSceneResult: _applyEngineSceneResult,
      onClearSelection: _clearSelection,
      onCopySelectedElements: _copySelectedElements,
      onSelectElementsByKind: _selectElementsByKind,
      onShowSelectByCategoryDialog: _showSelectByCategoryDialog,
      onStartEditingSurfaceBoundary: _startEditingSurfaceBoundary,
      onStartWallOpeningAuthoring: _startWallOpeningAuthoring,
      onSetOrbitProjectionStyle: _setOrbitProjectionStyle,
      onFitCamera: _fitCamera,
      onShowSectionBoxDialog: _showSectionBoxDialog,
      onApplyHumanEyeHeight: () => _layoutBuilder.applyHumanEyeHeight(),
      onSetDisplayStyle: _setDisplayStyle,
      onSyncOpeningDraft: _syncOpeningDraft,
      onSetSurfaceDrawMode: _setSurfaceDrawMode,
      onUndoSurfaceDraft: _undoSurfaceDraft,
      onToggleBoundaryClosed: _toggleBoundaryClosed,
      onRepairWallJoins: _repairWallJoins,
      onSetInteractionMode: _setInteractionMode,
      onSetWallDrawMode: (mode) async => _setWallDrawMode(mode),
      onConfirmDraft: _confirmDraft,
      onCancelDraft: _cancelDraft,
      notifyState: _updateViewportState,
    );
    _sceneInteractionCoordinator = WorkspaceSceneInteractionCoordinator(
      uiController: _uiController,
      draftSession: _draftSession,
      wallTool: _wallTool,
      openingTool: _openingTool,
      stairTool: _stairTool,
      surfaceTool: _surfaceTool,
      viewportController: _viewportController,
      mutationCoordinator: _mutationCoordinator,
      getContext: () => context,
      isMounted: () => mounted,
      getScene: () => _scene,
      getActiveLevelId: () => _activeLevelId,
      getProjectionMode: () => _projectionMode,
      getSnapDraftToGrid: () => _snapDraftToGrid,
      isSurfaceAuthoring: () => _isSurfaceAuthoring,
      getUnits: () => _projectUnitSettings,
      draftCanConfirm: () => _draftCanConfirm,
      selectedObject: _selectedObject,
      selectLevel: _selectLevel,
      showEditLevelDialog: _showEditLevelDialog,
      selectObject: _selectObject,
      pickLevelAtElevation: _pickLevelAtElevation,
      setActiveLevel: _setActiveLevel,
      deleteSelectedObject: _deleteSelectedObject,
      handleMoveLevelStart: _handleMoveLevelStart,
      handleMoveWallTap: _handleMoveWallTap,
      handleMoveOpeningTap: _handleMoveOpeningTap,
      handleMoveElementStart: _handleMoveElementStart,
      wallDraftPoint: _wallDraftPoint,
      syncWallArcDraft: _syncWallArcDraft,
      draftLinePoint: _draftLinePoint,
      resolveHostWall: _resolveHostWall,
      updateOpeningDraftPreview: _updateOpeningDraftPreview,
      updateRoomPlacementPreview: _updateRoomPlacementPreview,
      findWallNearPlanPoint: _findWallNearPlanPoint,
      syncOpeningDraft: _syncOpeningDraft,
      surfaceBoundarySnap: _surfaceBoundarySnap,
      syncSurfaceDraftPreview: _syncSurfaceDraftPreview,
      beginSurfaceBoundarySegment: _beginSurfaceBoundarySegment,
      updateSectionDraftPreview: _updateSectionDraftPreview,
      handleSceneHover: _handleSceneHover,
      updateMoveLevelPreview: _updateMoveLevelPreview,
      updateMoveWallPreview: _updateMoveWallPreview,
      updateMoveOpeningPreview: _updateMoveOpeningPreview,
      updateSurfaceBoundarySegment: _updateSurfaceBoundarySegment,
      handleBoundaryEditDragStart: _handleBoundaryEditDragStart,
      handleBoundaryEditDragUpdate: _handleBoundaryEditDragUpdate,
      handleBoundaryEditDragEnd: _handleBoundaryEditDragEnd,
      commitWallArc: _commitWallArc,
      commitWallRectangle: _commitWallRectangle,
      commitWallDraft: _commitWallDraft,
      confirmDraft: _confirmDraft,
      commitOpeningDraft: _commitOpeningDraft,
      commitSurfaceBoundarySegment: _commitSurfaceBoundarySegment,
      commitSectionDraft: _commitSectionDraft,
      commitStairDraft: _commitStairDraft,
      commitRoomPlacement: _commitRoomPlacement,
      clearDraft: _clearDraft,
      snapPoint: _snapPoint,
      setWallAxisKeepingJoins: _setWallAxisKeepingJoins,
      applySceneChange: _applySceneChange,
      notifyState: _updateViewportState,
    );
    _authoringStateCoordinator = AuthoringStateCoordinator(
      uiController: _uiController,
      draftSession: _draftSession,
      wallTool: _wallTool,
      levelTool: _levelTool,
      openingTool: _openingTool,
      surfaceTool: _surfaceTool,
      stairTool: _stairTool,
      trimTool: _trimTool,
      viewportController: _viewportController,
      selectionController: _selectionController,
      authoringCommands: _authoringCommands,
      viewWorkspace: _viewWorkspace,
      sceneCommitQueue: _sceneCommitQueue,
      isMounted: () => mounted,
      getUnits: () => _projectUnitSettings,
      isEngineBacked: () => _engineBackedMode,
      getEngineRepository: () => _engineRepository,
      getScene: () => _scene,
      setScene: (s) => _scene = s,
      getVisibleKinds: () => _visibleKinds,
      setVisibleKindsState: (k) => _visibleKinds = k,
      getActiveLevelId: () => _activeLevelId,
      setActiveLevelIdState: (id) => _activeLevelId = id,
      getActiveSectionView: () => _activeSectionView,
      setActiveSectionViewState: (s) => _activeSectionView = s,
      getProjectionMode: () => _projectionMode,
      setProjectionModeState: (m) => _projectionMode = m,
      getSceneDataRevision: () => _sceneDataRevision,
      incrementSceneDataRevision: () => _sceneDataRevision++,
      getProjectHasChanges: () => _projectHasChanges,
      setProjectHasChangesState: (v) => _projectHasChanges = v,
      getCustomGroundPlane: () => _customGroundPlane,
      setCustomGroundPlaneState: (p) => _customGroundPlane = p,
      getCustomGroundElevation: () => _customGroundElevation,
      setCustomGroundElevationState: (e) => _customGroundElevation = e,
      getCustomGroundColor: () => _customGroundColor,
      setCustomGroundColorState: (c) => _customGroundColor = c,
      getGroundPlaneDeleted: () => _groundPlaneDeleted,
      setGroundPlaneDeletedState: (d) => _groundPlaneDeleted = d,
      activeLevel: _activeLevel,
      nextHigherLevel: _nextHigherLevel,
      setActiveLevel: _setActiveLevel,
      setProjectionMode: _setProjectionMode,
      syncSurfaceDraftPreview: _syncSurfaceDraftPreview,
      syncSurfaceDraftFromWalls: _syncSurfaceDraftFromWalls,
      syncWallArcDraft: _syncWallArcDraft,
      resolveInitialLevelId: _resolveInitialLevelId,
      usesProjectionDefaultVisibility: () => _usesProjectionDefaultVisibility,
      setUsesProjectionDefaultVisibility: (v) =>
          _usesProjectionDefaultVisibility = v,
      defaultVisibleKindsForProjection: _defaultVisibleKindsForProjection,
      sanitizeVisibleKinds: _sanitizeVisibleKinds,
      ensurePlanCoreVisibility: _ensurePlanCoreVisibility,
      sceneForViewport: _sceneForViewport,
      scheduleRecoveryAutosave: _scheduleRecoveryAutosave,
      mergeCustomizationsIntoScene: _mergeCustomizationsIntoScene,
      notifyState: _updateViewportState,
    );
    _viewCommandsController = ViewCommandsController(
      uiController: _uiController,
      viewportController: _viewportController,
      authoringCommands: _authoringCommands,
      viewWorkspace: _viewWorkspace,
      viewNavigation: _viewNavigation,
      clipboard: _clipboard,
      sceneViews: _sceneViews,
      getContext: () => context,
      isMounted: () => mounted,
      getUnits: () => _projectUnitSettings,
      isEngineBacked: () => _engineBackedMode,
      getEngineRepository: () => _engineRepository,
      isWorkspaceBusy: () => _workspaceBusy,
      hasDeferredProjectDetails: () => _hasDeferredProjectDetails,
      isInteriorDetailsLoaded: () => _interiorDetailsLoaded,
      setInteriorDetailsLoadedState: (v) => _interiorDetailsLoaded = v,
      getScene: () => _scene,
      getVisibleKinds: () => _visibleKinds,
      setVisibleKindsState: (k) => _visibleKinds = k,
      getActiveLevelId: () => _activeLevelId,
      getActiveSectionView: () => _activeSectionView,
      setActiveSectionViewState: (s) => _activeSectionView = s,
      getProjectionMode: () => _projectionMode,
      setProjectionModeState: (m) => _projectionMode = m,
      getOrbitProjectionStyle: () => _orbitProjectionStyle,
      setOrbitProjectionStyleState: (s) => _orbitProjectionStyle = s,
      getDisplayStyle: () => _displayStyle,
      setDisplayStyleState: (s) => _displayStyle = s,
      getActiveViewTabId: () => _activeViewTabId,
      runViewNavigation: _runViewNavigation,
      openedViewTabById: _openedViewTabById,
      sceneForViewport: _sceneForViewport,
      usesProjectionDefaultVisibility: () => _usesProjectionDefaultVisibility,
      setUsesProjectionDefaultVisibility: (v) =>
          _usesProjectionDefaultVisibility = v,
      defaultVisibleKindsForProjection: _defaultVisibleKindsForProjection,
      sanitizeVisibleKinds: _sanitizeVisibleKinds,
      ensurePlanCoreVisibility: _ensurePlanCoreVisibility,
      usesProjectionDefaultDisplayStyle: () =>
          _usesProjectionDefaultDisplayStyle,
      setUsesProjectionDefaultDisplayStyleState: (v) =>
          _usesProjectionDefaultDisplayStyle = v,
      defaultDisplayStyleForProjection: _defaultDisplayStyleForProjection,
      updateViewPresentation: _updateViewPresentation,
      applyLoadResult: _applyLoadResult,
      applyEngineSceneResult: _applyEngineSceneResult,
      notifyState: _updateViewportState,
    );
    _levelCommandsController = LevelCommandsController(
      uiController: _uiController,
      authoringCommands: _authoringCommands,
      mutationCoordinator: _mutationCoordinator,
      clipboard: _clipboard,
      getContext: () => context,
      isMounted: () => mounted,
      getScene: () => _scene,
      getActiveLevelId: () => _activeLevelId,
      getUnits: () => _projectUnitSettings,
      isEngineBacked: () => _engineBackedMode,
      getEngineRepository: () => _engineRepository,
      activeLevel: _activeLevel,
      setActiveLevel: _setActiveLevel,
      applyEngineSceneResult: _applyEngineSceneResult,
      applySceneChange: _applySceneChange,
      notifyState: _updateViewportState,
    );
    _projectStorageCoordinator = ProjectStorageCoordinator(
      uiController: _uiController,
      viewportController: _viewportController,
      authoringCommands: _authoringCommands,
      projectPersistence: _projectPersistence,
      sceneViews: _sceneViews,
      viewWorkspace: _viewWorkspace,
      sheetWorkspace: _sheetWorkspace,
      objectStyleRegistry: _objectStyleRegistry,
      recoveryStore: _recoveryStore,
      projectPreviewBoundaryKey: _projectPreviewBoundaryKey,
      getContext: () => context,
      getWidget: () => widget,
      isMounted: () => mounted,
      getScene: () => _scene,
      getVisibleKinds: () => _visibleKinds,
      getActiveLevelId: () => _activeLevelId,
      getProjectionMode: () => _projectionMode,
      getOrbitProjectionStyle: () => _orbitProjectionStyle,
      getDisplayStyle: () => _displayStyle,
      getUnits: () => _projectUnitSettings,
      setUnitsState: (u) => _projectUnitSettings = u,
      isEngineBacked: () => _engineBackedMode,
      getEngineRepository: () => _engineRepository,
      getCurrentProjectName: () => _currentProjectName,
      setCurrentProjectNameState: (n) => _currentProjectName = n,
      getHasUserNamedProject: () => _hasUserNamedProject,
      setHasUserNamedProjectState: (v) => _hasUserNamedProject = v,
      getProjectHasChanges: () => _projectHasChanges,
      setProjectHasChangesState: (v) => _projectHasChanges = v,
      isCapturingProjectPreview: () => _isCapturingProjectPreview,
      setCapturingProjectPreviewState: (v) => _isCapturingProjectPreview = v,
      getRecoveryAutosaveTimer: () => _recoveryAutosaveTimer,
      setRecoveryAutosaveTimerState: (t) => _recoveryAutosaveTimer = t,
      isRecoveryWriteInFlight: () => _recoveryWriteInFlight,
      setRecoveryWriteInFlightState: (v) => _recoveryWriteInFlight = v,
      canUndo: () => _canUndo,
      setCanUndoState: (v) => _canUndo = v,
      canRedo: () => _canRedo,
      setCanRedoState: (v) => _canRedo = v,
      getSheetSourceScene: () => _sheetSourceScene,
      getSheetViewScenes: () => _sheetViewScenes,
      sceneForViewport: _sceneForViewport,
      applyLoadResult: _applyLoadResult,
      applyEngineSceneResult: _applyEngineSceneResult,
      notifyState: _updateViewportState,
    );
    _projectLifecycleCoordinator = ProjectLifecycleCoordinator(
      uiController: _uiController,
      draftSession: _draftSession,
      wallTool: _wallTool,
      levelTool: _levelTool,
      openingTool: _openingTool,
      surfaceTool: _surfaceTool,
      viewportController: _viewportController,
      selectionController: _selectionController,
      authoringCommands: _authoringCommands,
      projectPersistence: _projectPersistence,
      projectLifecycle: _projectLifecycle,
      projectSession: _projectSession,
      sceneViews: _sceneViews,
      viewWorkspace: _viewWorkspace,
      sheetWorkspace: _sheetWorkspace,
      styleController: _styleController,
      getWidget: () => widget,
      getSource: () => widget.source,
      isMounted: () => mounted,
      getScene: () => _scene,
      setScene: (s) => _scene = s,
      getVisibleKinds: () => _visibleKinds,
      setVisibleKindsState: (k) => _visibleKinds = k,
      getActiveLevelId: () => _activeLevelId,
      setActiveLevelIdState: (id) => _activeLevelId = id,
      getActiveSectionView: () => _activeSectionView,
      setActiveSectionViewState: (s) => _activeSectionView = s,
      getProjectionMode: () => _projectionMode,
      setProjectionModeState: (m) => _projectionMode = m,
      getOrbitProjectionStyle: () => _orbitProjectionStyle,
      setOrbitProjectionStyleState: (s) => _orbitProjectionStyle = s,
      getDisplayStyle: () => _displayStyle,
      setDisplayStyleState: (s) => _displayStyle = s,
      getSettings: () => _settings,
      getUnits: () => _projectUnitSettings,
      setUnitsState: (u) => _projectUnitSettings = u,
      isEngineBacked: () => _engineBackedMode,
      getEngineRepository: () => _engineRepository,
      getCurrentProjectName: () => _currentProjectName,
      setCurrentProjectNameState: (n) => _currentProjectName = n,
      getHasUserNamedProject: () => _hasUserNamedProject,
      setHasUserNamedProjectState: (v) => _hasUserNamedProject = v,
      setProjectHasChangesState: (v) => _projectHasChanges = v,
      incrementSceneDataRevision: () => _sceneDataRevision++,
      getSceneLoadGeneration: () => _sceneLoadGeneration,
      incrementSceneLoadGeneration: () => _sceneLoadGeneration++,
      isStagedProjectLoading: () => _stagedProjectLoading,
      setStagedProjectLoadingState: (v) => _stagedProjectLoading = v,
      setInteriorDetailsLoadedState: (v) => _interiorDetailsLoaded = v,
      usesProjectionDefaultVisibility: () => _usesProjectionDefaultVisibility,
      setUsesProjectionDefaultVisibilityState: (v) =>
          _usesProjectionDefaultVisibility = v,
      usesProjectionDefaultDisplayStyle: () =>
          _usesProjectionDefaultDisplayStyle,
      setUsesProjectionDefaultDisplayStyleState: (v) =>
          _usesProjectionDefaultDisplayStyle = v,
      setCustomGroundPlaneState: (p) => _customGroundPlane = p,
      setCustomGroundElevationState: (e) => _customGroundElevation = e,
      setCustomGroundColorState: (c) => _customGroundColor = c,
      setGroundPlaneDeletedState: (v) => _groundPlaneDeleted = v,
      getGroundPlaneDeleted: () => _groundPlaneDeleted,
      getSceneDataRevision: () => _sceneDataRevision,
      getRestoredInitialView: () => _restoredInitialView,
      setRestoredInitialViewState: (t) => _restoredInitialView = t,
      getLastViewportUiSignature: () => _lastViewportUiSignature,
      setLastViewportUiSignatureState: (s) => _lastViewportUiSignature = s,
      getLastObservedSheetWorkspaceSignature: () =>
          _lastObservedSheetWorkspaceSignature,
      setLastObservedSheetWorkspaceSignatureState: (s) =>
          _lastObservedSheetWorkspaceSignature = s,
      loadIfc: (path, {required projectName}) =>
          _loadIfcPath(path, projectName: projectName),
      createTemplate: (template) =>
          _createResidentialTemplate(_residentialTemplateKind(template)),
      loadBundledSample: _loadBundledSample,
      openedViewTabById: _openedViewTabById,
      activateSectionView: _activateSectionView,
      compileNativeBimCacheIfSupported: _compileNativeBimCacheIfSupported,
      hydrateSecondaryScene: _hydrateSecondaryScene,
      scheduleStagedProjectLoading: _scheduleStagedProjectLoading,
      mergeCustomizationsIntoScene: _mergeCustomizationsIntoScene,
      defaultDisplayStyleForProjection: _defaultDisplayStyleForProjection,
      resolveInitialLevelId: _resolveInitialLevelId,
      defaultVisibleKindsForProjection: _defaultVisibleKindsForProjection,
      sanitizeVisibleKinds: _sanitizeVisibleKinds,
      ensurePlanCoreVisibility: _ensurePlanCoreVisibility,
      sceneForViewport: _sceneForViewport,
      refreshHistoryState: _refreshHistoryState,
      setDisplayStyle: _setDisplayStyle,
      setInteractionMode: _setInteractionMode,
      clearSelection: _clearSelection,
      cancelDraft: _cancelDraft,
      closeActiveSheet: _closeActiveSheet,
      notifyState: _updateViewportState,
    );
    _projectViewsCoordinator = ProjectViewsCoordinator(
      uiController: _uiController,
      viewportController: _viewportController,
      sceneViews: _sceneViews,
      viewWorkspace: _viewWorkspace,
      sheetWorkspace: _sheetWorkspace,
      getContext: () => context,
      isMounted: () => mounted,
      getScene: () => _scene,
      getActiveSectionView: () => _activeSectionView,
      getProjectionMode: () => _projectionMode,
      getOrbitProjectionStyle: () => _orbitProjectionStyle,
      setOrbitProjectionStyleState: (s) => _orbitProjectionStyle = s,
      getDisplayStyle: () => _displayStyle,
      setDisplayStyleState: (s) => _displayStyle = s,
      isEngineBacked: () => _engineBackedMode,
      getEngineRepository: () => _engineRepository,
      isWorkspaceBusy: () => _workspaceBusy,
      isTabCloseInFlight: () => _tabCloseInFlight,
      setTabCloseInFlightState: (v) => _tabCloseInFlight = v,
      setUsesProjectionDefaultDisplayStyleState: (v) =>
          _usesProjectionDefaultDisplayStyle = v,
      runViewNavigation: _runViewNavigation,
      runStrictViewNavigation: _runStrictViewNavigation,
      setActiveLevelNow: _setActiveLevelNow,
      setProjectionModeNow: _viewCommandsController.setProjectionModeNow,
      activateSectionView: _activateSectionView,
      requestReturnToStart: _requestReturnToStart,
      notifyState: _updateViewportState,
    );
    _wallEditingHandler = WallEditingViewportHandler(
      uiController: _uiController,
      draftSession: _draftSession,
      openingTool: _openingTool,
      surfaceTool: _surfaceTool,
      trimTool: _trimTool,
      viewportController: _viewportController,
      authoringCommands: _authoringCommands,
      isMounted: () => mounted,
      getScene: () => _scene,
      getActiveLevelId: () => _activeLevelId,
      getUnits: () => _projectUnitSettings,
      getSnapDraftToGrid: () => _snapDraftToGrid,
      isEngineBacked: () => _engineBackedMode,
      getEngineRepository: () => _engineRepository,
      draftCanConfirm: () => _draftCanConfirm,
      levelDraftEndpointsForElevation: _levelDraftEndpointsForElevation,
      selectObject: _selectObject,
      primeOpeningDraftFromObject: _primeOpeningDraftFromObject,
      snapDouble: _snapDouble,
      wallSnapIndexFor: _wallSnapIndexFor,
      snapPoint: _snapPoint,
      selectedObject: _selectedObject,
      draftLinePoint: _draftLinePoint,
      syncOpeningDraft: _syncOpeningDraft,
      findWallNearPlanPoint: _findWallNearPlanPoint,
      applyEngineSceneResult: _applyEngineSceneResult,
      applySceneChange: _applySceneChange,
      clearDraft: _clearDraft,
      resolvePlanPick: _resolvePlanPick,
      beginSurfaceBoundarySegment: _beginSurfaceBoundarySegment,
      commitSurfaceBoundarySegment: _commitSurfaceBoundarySegment,
      confirmDraft: _confirmDraft,
      syncSurfaceDraftFromWalls: _syncSurfaceDraftFromWalls,
      syncSurfaceDraftPreview: _syncSurfaceDraftPreview,
      handleBoundaryEditDragStart: _handleBoundaryEditDragStart,
      handleBoundaryEditDragEnd: _handleBoundaryEditDragEnd,
      notifyState: _updateViewportState,
    );
    _surfaceEditingHandler = SurfaceEditingViewportHandler(
      uiController: _uiController,
      draftSession: _draftSession,
      wallTool: _wallTool,
      openingTool: _openingTool,
      surfaceTool: _surfaceTool,
      viewportController: _viewportController,
      authoringCommands: _authoringCommands,
      isMounted: () => mounted,
      getScene: () => _scene,
      getActiveLevelId: () => _activeLevelId,
      getProjectionMode: () => _projectionMode,
      getUnits: () => _projectUnitSettings,
      getSettings: () => _settings,
      getSnapDraftToGrid: () => _snapDraftToGrid,
      getGridStepMeters: () => _gridStepMeters,
      isEngineBacked: () => _engineBackedMode,
      getEngineRepository: () => _engineRepository,
      getWallSnapIndex: () => _wallSnapIndex,
      getWallSnapIndexScene: () => _wallSnapIndexScene,
      getWallSnapIndexLevelId: () => _wallSnapIndexLevelId,
      getWallSnapIndexExcludeWallId: () => _wallSnapIndexExcludeWallId,
      setWallSnapIndexCache: (index, scene, levelId, excludeWallId) {
        _wallSnapIndex = index;
        _wallSnapIndexScene = scene;
        _wallSnapIndexLevelId = levelId;
        _wallSnapIndexExcludeWallId = excludeWallId;
      },
      surfaceKindKey: _surfaceKindKey,
      surfaceKindLabel: _surfaceKindLabel,
      surfaceTargetKind: _surfaceTargetKind,
      draftCanConfirm: () => _draftCanConfirm,
      findWallNearPlanPoint: _findWallNearPlanPoint,
      selectedObject: _selectedObject,
      applyEngineSceneResult: _applyEngineSceneResult,
      applySceneChange: _applySceneChange,
      clearDraft: _clearDraft,
      setInteractionMode: _setInteractionMode,
      setProjectionMode: _setProjectionMode,
      selectLevel: _selectLevel,
      toggleBoundaryClosed: _toggleBoundaryClosed,
      confirmDraft: _confirmDraft,
      notifyState: _updateViewportState,
    );
    _layoutBuilder = WorkspaceLayoutBuilder(
      uiController: _uiController,
      draftSession: _draftSession,
      openingTool: _openingTool,
      surfaceTool: _surfaceTool,
      viewportController: _viewportController,
      sheetWorkspace: _sheetWorkspace,
      viewWorkspace: _viewWorkspace,
      inspectorController: _inspectorController,
      styleController: _styleController,
      sidePanelBuilder: _sidePanelBuilder,
      sceneInteractions: _sceneInteractionCoordinator,
      projectPersistence: _projectPersistence,
      dependencies: _dependencies,
      projectPreviewBoundaryKey: _projectPreviewBoundaryKey,
      getContext: () => context,
      getWidget: () => widget,
      isMounted: () => mounted,
      getScene: () => _scene,
      getActiveViewTabId: () => _activeViewTabId,
      getOpenedViewTabs: () => _openedViewTabs,
      getActiveSectionView: () => _activeSectionView,
      getCurrentProjectName: () => _currentProjectName,
      getUnits: () => _projectUnitSettings,
      getProjectionMode: () => _projectionMode,
      getDisplayStyle: () => _displayStyle,
      getOrbitProjectionStyle: () => _orbitProjectionStyle,
      isEngineBacked: () => _engineBackedMode,
      isCapturingProjectPreview: () => _isCapturingProjectPreview,
      isWorkspaceBusy: () => _workspaceBusy,
      isSurfaceAuthoring: () => _isSurfaceAuthoring,
      getAuthoringPickKinds: () => _authoringPickKinds,
      getSheetViewScenes: () => _sheetViewScenes,
      getSheetSourceScene: () => _sheetSourceScene,
      canUndo: () => _canUndo,
      canRedo: () => _canRedo,
      canUndoDraft: () => _surfaceTool.canUndo,
      draftCanConfirm: () => _draftCanConfirm,
      sceneForViewport: _sceneForViewport,
      openedViewTabById: _openedViewTabById,
      handleEscapePressed: _handleEscapePressed,
      rotateSelectedObject: _rotateSelectedObject,
      redoProject: _redoProject,
      deleteSelectedObject: _deleteSelectedObject,
      selectOpenedViewTab: _selectOpenedViewTab,
      closeOpenedViewTab: _closeOpenedViewTab,
      setInteractionMode: _setInteractionMode,
      setViewCubeView: _setViewCubeView,
      previewViewCubeOrbit: _previewViewCubeOrbit,
      handleSceneTap: _handleSceneTap,
      handleSceneHover: _handleSceneHover,
      resolvePlanPick: _resolvePlanPick,
      moveSelectedLevelElevation: _moveSelectedLevelElevation,
      setProjectionMode: _setProjectionMode,
      setDisplayStyle: _setDisplayStyle,
      updateActiveViewScale: _updateActiveViewScale,
      undoSurfaceDraft: _undoSurfaceDraft,
      toggleBoundaryClosed: _toggleBoundaryClosed,
      confirmDraft: _confirmDraft,
      clearDraft: _clearDraft,
      undoProject: _undoProject,
      placeSheetView: _placeSheetView,
      closeActiveSheet: _closeActiveSheet,
      exportActiveSheetPdf: _exportActiveSheetPdf,
      openViewFromReference: _openViewFromReference,
      reloadCurrentScene: _reloadCurrentScene,
      saveCurrentProject: _saveCurrentProject,
      importIfc: _importIfc,
      exportIfc: _exportIfc,
      showImportModal: _showImportModal,
      loadFamilyIntoProject: _loadFamilyIntoProject,
      openMaterialManager: _openMaterialManager,
      showProjectUnitsDialog: _showProjectUnitsDialog,
      requestReturnToStart: _requestReturnToStart,
      applySettingsToWorkspace: _applySettingsToWorkspace,
      setOrbitProjectionStyle: _setOrbitProjectionStyle,
      createCamera3dViewTab: _createCamera3dViewTab,
      clearSelection: _clearSelection,
      notifyState: _updateViewportState,
    );
    _sectionController = WorkspaceSectionController(
      uiController: _uiController,
      draftSession: _draftSession,
      viewportController: _viewportController,
      getScene: () => _scene,
      setScene: (s) => _scene = s,
      getActiveSectionView: () => _activeSectionView,
      setActiveSectionView: (s) => _activeSectionView = s,
      getProjectionMode: () => _projectionMode,
      getPlanViewRangeMeters: () => _planViewRangeMeters,
      setPlanViewRangeMetersState: (v) => _planViewRangeMeters = v,
      getVisibleKinds: () => _visibleKinds,
      getSnapDraftToGrid: () => _snapDraftToGrid,
      snapPoint: _snapPoint,
      sceneForViewport: _sceneForViewport,
      getUnits: () => _projectUnitSettings,
      setProjectionMode: _setProjectionMode,
      setInteractionMode: _setInteractionMode,
      openSectionViewTab: _openSectionViewTab,
      closeOpenedViewTab: _closeOpenedViewTab,
      markProjectDirty: () => _projectHasChanges = true,
      notifyState: _updateViewportState,
    );
    _modelImportCoordinator = ProjectModelImportCoordinator(
      uiController: _uiController,
      projectLifecycle: _projectLifecycle,
      projectSession: _projectSession,
      viewportController: _viewportController,
      viewWorkspace: _viewWorkspace,
      nativeFirstIfcThresholdBytes: _nativeFirstIfcThresholdBytes,
      isMounted: () => mounted,
      getScene: () => _scene,
      setScene: (s) => _scene = s,
      getEngineRepository: () => _engineRepository,
      nextLoadGeneration: () => ++_sceneLoadGeneration,
      getLoadGeneration: () => _sceneLoadGeneration,
      setStagedProjectLoading: (v) => _stagedProjectLoading = v,
      setInteriorDetailsLoaded: (v) => _interiorDetailsLoaded = v,
      setActiveSectionView: (s) => _activeSectionView = s,
      setCurrentProjectName: (n) => _currentProjectName = n,
      getActiveLevelId: () => _activeLevelId,
      getProjectionMode: () => _projectionMode,
      getOrbitProjectionStyle: () => _orbitProjectionStyle,
      getDisplayStyle: () => _displayStyle,
      getVisibleKinds: () => _visibleKinds,
      sceneForViewport: _sceneForViewport,
      writeRecoveryAutosave: _writeRecoveryAutosave,
      applyLoadResult: _applyLoadResult,
      scheduleStagedProjectLoading: _scheduleStagedProjectLoading,
      hydrateSecondaryScene: _hydrateSecondaryScene,
      notifyState: _updateViewportState,
    );
    _samplesCoordinator = ProjectSamplesCoordinator(
      uiController: _uiController,
      projectLifecycle: _projectLifecycle,
      projectPersistence: _projectPersistence,
      projectSession: _projectSession,
      sceneViews: _sceneViews,
      viewportController: _viewportController,
      source: widget.source,
      preferEngineBackedBundledSample: widget.preferEngineBackedBundledSample,
      isMounted: () => mounted,
      getSettings: () => _settings,
      setProjectUnitSettings: (u) => _projectUnitSettings = u,
      getEngineRepository: () => _engineRepository,
      isEngineBacked: () => _engineBackedMode,
      nextLoadGeneration: () => ++_sceneLoadGeneration,
      getLoadGeneration: () => _sceneLoadGeneration,
      setStagedProjectLoading: (v) => _stagedProjectLoading = v,
      setInteriorDetailsLoaded: (v) => _interiorDetailsLoaded = v,
      setActiveSectionView: (s) => _activeSectionView = s,
      setCurrentProjectName: (n) => _currentProjectName = n,
      setHasUserNamedProject: (v) => _hasUserNamedProject = v,
      compileNativeBimCacheIfSupported: _compileNativeBimCacheIfSupported,
      applyLoadResult: _applyLoadResult,
      scheduleStagedProjectLoading: _scheduleStagedProjectLoading,
      hydrateSecondaryScene: _hydrateSecondaryScene,
      notifyState: _updateViewportState,
    );
    _stagedLoadingCoordinator = ProjectStagedLoadingCoordinator(
      uiController: _uiController,
      projectSession: _projectSession,
      sceneViews: _sceneViews,
      viewportController: _viewportController,
      sceneCommitQueue: _sceneCommitQueue,
      isMounted: () => mounted,
      getScene: () => _scene,
      getSceneDataRevision: () => _sceneDataRevision,
      getLoadGeneration: () => _sceneLoadGeneration,
      hasDeferredProjectDetails: () => _hasDeferredProjectDetails,
      isEngineBacked: () => _engineBackedMode,
      setInteriorDetailsLoaded: (v) => _interiorDetailsLoaded = v,
      getActiveLevelId: () => _activeLevelId,
      getProjectionMode: () => _projectionMode,
      getVisibleKinds: () => _visibleKinds,
      setVisibleKindsState: (k) => _visibleKinds = k,
      usesProjectionDefaultVisibility: () => _usesProjectionDefaultVisibility,
      defaultVisibleKindsForProjection: _defaultVisibleKindsForProjection,
      sanitizeVisibleKinds: _sanitizeVisibleKinds,
      ensurePlanCoreVisibility: _ensurePlanCoreVisibility,
      sceneForViewport: _sceneForViewport,
      applyLoadResult: _applyLoadResult,
      notifyState: _updateViewportState,
    );
    _viewStateCoordinator = ViewerViewStateCoordinator(
      uiController: _uiController,
      viewportController: _viewportController,
      authoringCommands: _authoringCommands,
      mutationCoordinator: _mutationCoordinator,
      sceneViews: _sceneViews,
      defaultWallHeightMeters: _defaultWallHeightMeters,
      isMounted: () => mounted,
      getScene: () => _scene,
      setScene: (s) => _scene = s,
      getEngineRepository: () => _engineRepository,
      isEngineBacked: () => _engineBackedMode,
      getActiveLevelId: () => _activeLevelId,
      setActiveLevelIdState: (id) => _activeLevelId = id,
      getActiveSectionView: () => _activeSectionView,
      setActiveSectionView: (s) => _activeSectionView = s,
      getProjectionMode: () => _projectionMode,
      setProjectionModeState: (m) => _projectionMode = m,
      getOrbitProjectionStyle: () => _orbitProjectionStyle,
      getDisplayStyle: () => _displayStyle,
      setDisplayStyleState: (s) => _displayStyle = s,
      getPlanViewRangeMeters: () => _planViewRangeMeters,
      getVisibleKinds: () => _visibleKinds,
      setVisibleKindsState: (k) => _visibleKinds = k,
      usesProjectionDefaultVisibility: () => _usesProjectionDefaultVisibility,
      usesProjectionDefaultDisplayStyle: () =>
          _usesProjectionDefaultDisplayStyle,
      hasDeferredProjectDetails: () => _hasDeferredProjectDetails,
      stagedProjectLoading: () => _stagedProjectLoading,
      interiorDetailsLoaded: () => _interiorDetailsLoaded,
      filterLargeProjectKinds: LargeProjectLoadPolicy.initialKinds,
      setDraftFloorTopElevationMeters: (v) =>
          _draftFloorTopElevationMeters = v,
      setDraftSurfaceHeightMeters: (v) => _draftSurfaceHeightMeters = v,
      mergeCustomizationsIntoScene: _mergeCustomizationsIntoScene,
      applyEngineSceneResult: _applyEngineSceneResult,
      runViewNavigation: _runViewNavigation,
      notifyState: _updateViewportState,
    );
    _familyImportCommands = FamilyImportCommandsController(
      uiController: _uiController,
      getScene: () => _scene,
      getEngineRepository: () => _engineRepository,
      isEngineBacked: () => _engineBackedMode,
      getActiveLevelId: () => _activeLevelId,
      selectedObject: _selectedObject,
      importIfc: _importIfc,
      loadIfcPath: _loadIfcPath,
      applyEngineSceneResult: _applyEngineSceneResult,
      notifyState: _updateViewportState,
    );
    _sheetWorkspace = SheetWorkspaceController();
    _sheetWorkspace.addListener(_onSheetWorkspaceChanged);
    _viewportController.addListener(_onViewportChanged);
    _viewportController.cameraChanges.addListener(_onCameraChangedForActiveTab);
    _styleController.addListener(_onStyleControllerChanged);
    const MethodChannel('tbe/app_launch').setMethodCallHandler((call) async {
      if (call.method == 'onNewIntentArgs') {
        final args = call.arguments as Map<Object?, Object?>?;
        if (args != null && mounted) {
          final selectKind = args['select_kind'] as String?;
          final openMaterials = args['open_materials'] as bool? ?? false;
          final openRender = args['open_render'] as bool? ?? false;
          final templateName = args['template'] as String?;
          if (templateName != null && templateName.isNotEmpty) {
            final tmpl = _ResidentialTemplateKind.values
                .where((t) => t.name == templateName)
                .firstOrNull;
            if (tmpl != null) {
              unawaited(_createResidentialTemplate(tmpl));
            }
          }
          if (selectKind != null && selectKind.isNotEmpty) {
            unawaited(_selectElementByKindAndOpenInspector(selectKind));
          }
          if (openMaterials) {
            unawaited(
              showDialog<void>(
                context: context,
                builder: (_) => const BimMaterialManagerDialog(),
              ),
            );
          }
          if (openRender) {
            unawaited(_layoutBuilder.openRenderDialog());
          }
        }
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_startInitialLoad());
      if (widget.initialSelectKind != null) {
        Future<void>.delayed(const Duration(milliseconds: 1500), () {
          if (mounted) {
            unawaited(_selectElementByKindAndOpenInspector(widget.initialSelectKind!));
          }
        });
      }
      if (widget.initialOpenMaterials) {
        Future<void>.delayed(const Duration(milliseconds: 1600), () {
          if (mounted) {
            unawaited(
              showDialog<void>(
                context: context,
                builder: (_) => const BimMaterialManagerDialog(),
              ),
            );
          }
        });
      }
    });
    _initSyncCoordinator();
  }

  void _initSyncCoordinator() {
    final sync = widget.syncCoordinator;
    if (sync == null) return;
    sync.setWorkspaceActive(true);
    sync.registerActiveProjectExporter(() async {
      if (_engineBackedMode && _dependencies.projectSession.session != null) {
        try {
          return await _projectPersistence.exportBinary();
        } catch (e) {
          debugPrint('[ViewerHomePage] Error exporting live binary project: $e');
        }
      }
      return null;
    });

    _incomingProjectSubscription = sync.incomingProjects.listen((project) async {
      if (!mounted) return;
      final accepted = await SyncIncomingDialog.show(context, project: project);
      if (accepted == true && mounted) {
        unawaited(_loadProjectJson(
          project.jsonPayload,
          projectName: project.projectName,
          sourcePath: project.filePath,
        ));
      }
    });
  }

  Future<void> _selectElementByKindAndOpenInspector(String kind) async {
    final scene = _scene;
    if (scene == null) return;
    final target = scene.objects
        .where((o) =>
            o.kind.toLowerCase() == kind.toLowerCase() &&
            o.selectable &&
            o.elementId != null)
        .firstOrNull;
    if (target != null) {
      await _selectionController.selectObject(target);
      if (mounted) {
        _updateViewportState(() {
          _showSidePanel = true;
          _sidePanelTab = WorkspaceSidePanelTab.inspector;
        });
      }
    }
  }

  _ResidentialTemplateKind _residentialTemplateKind(
    WorkspaceTemplate template,
  ) {
    switch (template) {
      case WorkspaceTemplate.default3:
        return _ResidentialTemplateKind.default3;
      case WorkspaceTemplate.tower9:
        return _ResidentialTemplateKind.tower9;
      case WorkspaceTemplate.campus6x9:
        return _ResidentialTemplateKind.campus6x9;
      case WorkspaceTemplate.town9:
        return _ResidentialTemplateKind.town9;
      case WorkspaceTemplate.megatown100x9:
        return _ResidentialTemplateKind.megatown100x9;
      case WorkspaceTemplate.megacity100x90:
        return _ResidentialTemplateKind.megacity100x90;
      case WorkspaceTemplate.modern3:
        return _ResidentialTemplateKind.modern3;
      case WorkspaceTemplate.glassTower9:
        return _ResidentialTemplateKind.glassTower9;
      case WorkspaceTemplate.glassCampus6x9:
        return _ResidentialTemplateKind.glassCampus6x9;
      case WorkspaceTemplate.professionalHouse:
        return _ResidentialTemplateKind.professionalHouse;
      case WorkspaceTemplate.structuralFrame:
        return _ResidentialTemplateKind.structuralFrame;
      case WorkspaceTemplate.structuralPlusWalls:
        return _ResidentialTemplateKind.structuralPlusWalls;
    }
  }

  void _applySettingsToWorkspace(ViewerAppSettings s) {
    _settings = s;
    final isImperial = s.lengthUnit == 'foot' || s.lengthUnit == 'inch';
    _projectUnitSettings = ProjectUnitSettings(
      system: isImperial ? 'imperial' : 'metric',
      length: s.lengthUnit,
      angle: s.angleUnit,
    );
    _viewportController.applySettings(s);
  }

  @override
  void dispose() {
    _incomingProjectSubscription?.cancel();
    widget.syncCoordinator?.unregisterActiveProjectExporter();
    widget.syncCoordinator?.setWorkspaceActive(false);
    WidgetsBinding.instance.removeObserver(this);
    _recoveryAutosaveTimer?.cancel();
    _sheetWorkspace.removeListener(_onSheetWorkspaceChanged);
    _sheetWorkspace.dispose();
    _viewportController.removeListener(_onViewportChanged);
    _viewportController.cameraChanges.removeListener(_onCameraChangedForActiveTab);
    _selectionController.removeListener(_onSelectionChangedForWorkspace);
    _viewportController.dispose();
    _wallTool.dispose();
    _levelTool.dispose();
    _openingTool.dispose();
    _surfaceTool.dispose();
    _stairTool.dispose();
    _trimTool.dispose();
    _clipboard.dispose();
    _styleController.removeListener(_onStyleControllerChanged);
    _styleController.dispose();
    _objectStyleRegistry.dispose();
    _inspectorController.dispose();
    _selectionController.dispose();
    _uiController.dispose();
    _draftSession.dispose();
    if (widget.dependencies == null) {
      _dependencies.dispose();
    }
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant ViewerHomePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.viewportTheme != widget.viewportTheme) {
      unawaited(_viewportController.setViewportTheme(widget.viewportTheme));
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.detached) {
      unawaited(_writeRecoveryAutosave());
    }
  }

  @override
  void reassemble() {
    super.reassemble();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_isBusy) {
        _reloadCurrentScene();
      }
    });
  }

  void _updateViewportState(VoidCallback callback) {
    if (mounted) setState(callback);
  }

  Future<void> _setPlanViewRangeMeters(double value) =>
      _sectionController.setPlanViewRangeMeters(value);

  Future<void> _showSectionDialog() =>
      _sectionController.startSectionDrafting();

  void _updateSectionDraftPreview(
    RenderScenePoint start,
    RenderScenePoint end,
  ) =>
      _sectionController.updateSectionDraftPreview(start, end);

  Future<void> _handleAddSectionTap(RenderScenePoint? modelPoint) =>
      _sectionController.handleAddSectionTap(modelPoint);

  Future<void> _commitSectionDraft(
    RenderScenePoint start,
    RenderScenePoint end,
  ) =>
      _sectionController.commitSectionDraft(
        start,
        end,
        context: mounted ? context : null,
      );

  Future<void> _deleteSection(RenderSceneSection section) =>
      _sectionController.deleteSection(context, section);

  Future<void> _handleAddStairTap(RenderScenePoint? modelPoint) =>
      _stairHandler.handleTap(modelPoint);

  Future<void> _commitStairDraft() => _stairHandler.commitDraft();

  void _updateRoomPlacementPreview(RenderSceneTapDetails details) =>
      _roomHandler.updatePreview(details);

  Future<void> _commitRoomPlacement({RenderScenePoint? point}) =>
      _roomHandler.commitPlacement(
        point: point,
        context: mounted ? context : null,
      );

  Future<void> _importIfc() => _modelImportCoordinator.importModelFile();

  Future<void> _loadIfcPath(String path, {required String projectName}) =>
      _modelImportCoordinator.loadModelPath(path, projectName: projectName);

  Future<void> _loadBundledSample() => _samplesCoordinator.loadBundledSample();

  Future<void> _createResidentialTemplate(
    _ResidentialTemplateKind template,
  ) =>
      _samplesCoordinator.createTemplate(template.name);

  void _hydrateSecondaryScene({
    required ViewerEngineSession session,
    required int generation,
    required String sourceLabel,
  }) =>
      _stagedLoadingCoordinator.hydrateSecondaryScene(
        session: session,
        generation: generation,
        sourceLabel: sourceLabel,
      );

  Future<String?> _compileNativeBimCacheIfSupported(
    ViewerEngineSession session,
  ) =>
      _stagedLoadingCoordinator.compileNativeBimCacheIfSupported(session);

  void _scheduleStagedProjectLoading({
    required ViewerEngineSession session,
    required int generation,
    required String sourceLabel,
  }) =>
      _stagedLoadingCoordinator.scheduleStagedProjectLoading(
        session: session,
        generation: generation,
        sourceLabel: sourceLabel,
      );

  Future<void> _loadInteriorProjectDetails({bool background = false}) =>
      _stagedLoadingCoordinator.loadInteriorProjectDetails(
        background: background,
      );

  ViewerViewportScenePolicy get _viewportScenePolicy =>
      _viewStateCoordinator.policy;

  Set<String> _sanitizeVisibleKinds({
    required Set<String> visibleKinds,
    required RenderScene scene,
  }) =>
      _viewportScenePolicy.sanitizeVisibleKinds(
        visibleKinds: visibleKinds,
        scene: scene,
      );

  int? _resolveInitialLevelId(RenderScene scene, {int? preferred}) =>
      _viewportScenePolicy.resolveInitialLevelId(scene, preferred: preferred);

  RenderScene _sceneForViewport(RenderScene scene) =>
      _viewportScenePolicy.sceneForViewport(scene);

  Set<String> _defaultVisibleKindsForProjection(RenderScene scene) =>
      _viewStateCoordinator.defaultVisibleKindsForProjection(scene);

  Set<String> _ensurePlanCoreVisibility(Set<String> kinds, RenderScene scene) =>
      _viewportScenePolicy.ensurePlanCoreVisibility(kinds, scene);

  RenderSceneDisplayStyle _defaultDisplayStyleForProjection() =>
      _viewportScenePolicy.defaultDisplayStyle;

  RenderSceneLevel? _activeLevel(RenderScene? scene) =>
      _viewportScenePolicy.activeLevel(scene);

  double _activeLevelElevation(RenderScene? scene) =>
      _viewportScenePolicy.activeLevelElevation(scene);

  double _activeLevelDefaultWallHeight(RenderScene? scene) =>
      _viewportScenePolicy.activeLevelDefaultWallHeight(
        scene,
        fallbackMeters: _ViewerHomePageState._defaultWallHeightMeters,
      );

  RenderSceneLevel? _pickLevelAtElevation(
    RenderScene scene,
    RenderScenePoint? modelPoint, {
    double toleranceMeters = 1.4,
  }) =>
      _viewportScenePolicy.pickLevelAtElevation(
        scene,
        modelPoint,
        toleranceMeters: toleranceMeters,
      );

  RenderSceneLevel? _nextHigherLevel(RenderScene scene, int baseLevelId) =>
      _viewportScenePolicy.nextHigherLevel(scene, baseLevelId);

  Future<void> _attachWallToActiveLevel(
    RenderSceneObject object, {
    required bool constrainToNextLevel,
  }) =>
      _viewStateCoordinator.attachWallToActiveLevel(
        object,
        constrainToNextLevel: constrainToNextLevel,
      );

  Future<void> _flipWall(RenderSceneObject object) =>
      _viewStateCoordinator.flipWall(object);

  Future<void> _toggleWallJoin(RenderSceneObject object) =>
      _viewStateCoordinator.toggleWallJoin(object);

  Future<void> _setActiveLevel(int? levelId) =>
      _viewStateCoordinator.setActiveLevel(levelId);

  Future<void> _setActiveLevelNow(
    int? levelId, {
    RenderSceneProjectionMode? targetProjectionMode,
  }) =>
      _viewStateCoordinator.setActiveLevelNow(
        levelId,
        targetProjectionMode: targetProjectionMode,
      );

  Future<void> _handleAddWallTap(RenderScenePoint? modelPoint) =>
      _wallDraftingHandler.handleAddWallTap(modelPoint);

  void _syncWallArcDraft() => _wallDraftingHandler.syncWallArcDraft();

  Future<void> _commitWallDraft({required bool autoContinue}) =>
      _wallDraftingHandler.commitWallDraft(autoContinue: autoContinue);

  Future<void> _commitWallRectangle() =>
      _wallDraftingHandler.commitWallRectangle();

  Future<void> _commitWallArc() => _wallDraftingHandler.commitWallArc();

  Future<void> _commitWallSegment(
    RenderScenePoint start,
    RenderScenePoint end, {
    int? wallTypeId,
  }) =>
      _wallDraftingHandler.commitWallSegment(start, end, wallTypeId: wallTypeId);

  RenderScenePoint _levelDraftPoint({
    required RenderScenePoint rawPoint,
    required RenderScenePoint? referenceStart,
  }) =>
      _moveStartHandlers.levelDraftPoint(
        rawPoint: rawPoint,
        referenceStart: referenceStart,
      );

  Future<void> _handleAddLevelTap(RenderScenePoint? modelPoint) =>
      _moveStartHandlers.handleAddLevelTap(modelPoint);

  Future<void> _commitLevelDraft() => _moveStartHandlers.commitLevelDraft();

  Future<void> _handleMoveWallTap(
    RenderScene scene,
    RenderSceneObject? tappedObject,
    RenderScenePoint? modelPoint,
  ) =>
      _moveStartHandlers.handleMoveWallTap(scene, tappedObject, modelPoint);

  void _handleMoveElementStart(
    RenderScene scene,
    RenderSceneObject element,
    RenderScenePoint? modelPoint,
  ) =>
      _moveStartHandlers.handleMoveElementStart(scene, element, modelPoint);

  void _handleMoveLevelStart(
    RenderScene scene,
    RenderScenePoint? modelPoint, {
    RenderSceneLevel? pickedLevel,
  }) =>
      _moveStartHandlers.handleMoveLevelStart(
        scene,
        modelPoint,
        pickedLevel: pickedLevel,
      );

  (RenderScenePoint, RenderScenePoint) _levelDraftEndpointsForElevation(
    RenderScene scene,
    double elevation,
  ) =>
      _moveStartHandlers.levelDraftEndpointsForElevation(scene, elevation);

  Future<void> _loadFamilyIntoProject() =>
      _familyImportCommands.loadFamilyIntoProject(context);

  Future<void> _showImportModal() =>
      _familyImportCommands.showImportModal(context);

  bool get _draftCanConfirm => _draftConfirmCoordinator.canConfirm;

  Future<void> _confirmDraft() => _draftConfirmCoordinator.confirmDraft();

  Future<void> _cancelDraft() => _draftConfirmCoordinator.cancelDraft();

  Future<void> _handleSceneTap(RenderSceneTapDetails details) =>
      _inputCoordinator.handleSceneTap(details);

  void _handleSceneHover(RenderSceneTapDetails details) =>
      _inputCoordinator.handleSceneHover(details);

  /// Production import entrypoint. Instance methods intentionally override the
  /// legacy IFC extension methods in viewer_project_lifecycle.dart, allowing a
  Future<void> _runViewNavigation(Future<void> Function() operation) {
    return _viewNavigation.run(() async {
      if (mounted) {
        _updateViewportState(() => _isViewNavigationBusy = true);
      }
      try {
        await operation();
      } finally {
        if (mounted) {
          _updateViewportState(() => _isViewNavigationBusy = false);
        }
      }
    });
  }

  /// Tab closing is destructive, so it must not use latest-request-wins.
  /// Serialize it with the same renderer lane and keep the busy state visible
  /// until the replacement view has finished activating.
  Future<void> _runStrictViewNavigation(
    Future<void> Function() operation,
  ) {
    return _viewNavigation.runStrict(() async {
      if (mounted) {
        _updateViewportState(() => _isViewNavigationBusy = true);
      }
      try {
        await operation();
      } finally {
        if (mounted) {
          _updateViewportState(() => _isViewNavigationBusy = false);
        }
      }
    });
  }

  /// Merges client-side authoring mutations (custom materials, styles, ground elevation)
  /// into an authoritative incoming scene snapshot so staged background loads or
  /// level/view queries do not revert user modifications.
  RenderScene _mergeCustomizationsIntoScene(RenderScene baseScene) {
    var nextScene = baseScene;

    // 1. Restore/merge custom object materials and pattern styles
    final currentObjectsById = <int, RenderSceneObject>{
      if (_scene != null)
        for (final obj in _scene!.objects)
          if (obj.elementId != null) obj.elementId!: obj,
    };

    if (currentObjectsById.isNotEmpty || _objectStyleRegistry.overrides.isNotEmpty) {
      final updatedObjects = nextScene.objects.map((newObj) {
        final id = newObj.elementId;
        if (id == null) return newObj;

        final oldObj = currentObjectsById[id];
        final customStyle = _objectStyleRegistry.getStyle(id.toString());

        final oldMatColor = oldObj?.metadata['material_color'];
        final oldMatName = oldObj?.metadata['material_name'];
        final oldMatId = oldObj?.metadata['material_id'];
        final oldPattern = oldObj?.metadata['pattern_type'];

        final hasOldMaterial = oldMatColor != null ||
            oldMatName != null ||
            oldMatId != null ||
            oldPattern != null;

        if (hasOldMaterial || customStyle != null) {
          final mergedMeta = Map<String, Object?>.from(newObj.metadata);
          if (oldMatColor != null) mergedMeta['material_color'] = oldMatColor;
          if (oldMatName != null) mergedMeta['material_name'] = oldMatName;
          if (oldMatId != null) mergedMeta['material_id'] = oldMatId;
          if (oldPattern != null) mergedMeta['pattern_type'] = oldPattern;

          if (customStyle != null && customStyle.fillColor != null) {
            final hex =
                '#${(customStyle.fillColor!.toARGB32() & 0x00FFFFFF).toRadixString(16).padLeft(6, '0')}';
            mergedMeta['material_color'] = hex;
          }

          final effectiveCategory = (oldObj?.materialCategory != null &&
                  oldObj!.materialCategory.isNotEmpty)
              ? oldObj.materialCategory
              : (oldMatName?.toString() ?? newObj.materialCategory);

          return newObj.copyWith(
            materialCategory: effectiveCategory,
            metadata: mergedMeta,
          );
        }
        return newObj;
      }).toList(growable: false);

      final combinedMaterials = <int, RenderSceneMaterial>{
        for (final m in nextScene.materials) m.id: m,
        if (_scene != null)
          for (final m in _scene!.materials) m.id: m,
      }.values.toList(growable: false);

      nextScene = nextScene.copyWith(
        objects: updatedObjects,
        materials: combinedMaterials,
      );
    }

    // 2. Preserve Ground Plane across reloads/staged loads
    if (_groundPlaneDeleted) {
      _customGroundPlane = null;
      _customGroundElevation = null;
      _customGroundColor = null;
      if (RenderSceneGroundHelper.hasGround(nextScene)) {
        nextScene = nextScene.copyWith(
          objects: nextScene.objects
              .where((o) =>
                  o.kindKey != RenderSceneGroundHelper.groundKind &&
                  o.elementId != RenderSceneGroundHelper.defaultGroundElementId &&
                  o.metadata['is_ground_plane'] != true)
              .toList(growable: false),
        );
      }
    } else {
      final existingGroundInNext = RenderSceneGroundHelper.findGround(nextScene);
      if (existingGroundInNext != null) {
        if (_customGroundElevation != null) {
          nextScene = RenderSceneGroundHelper.updateGroundElevation(
            nextScene,
            _customGroundElevation!,
          );
        }
        _customGroundPlane = RenderSceneGroundHelper.findGround(nextScene);
      } else {
        final groundToRestore = _customGroundPlane ??
            (_scene != null ? RenderSceneGroundHelper.findGround(_scene!) : null);
        if (groundToRestore != null) {
          nextScene = nextScene.copyWith(
            objects: <RenderSceneObject>[groundToRestore, ...nextScene.objects],
          );
          if (_customGroundElevation != null) {
            nextScene = RenderSceneGroundHelper.updateGroundElevation(
              nextScene,
              _customGroundElevation!,
            );
          }
          _customGroundPlane = RenderSceneGroundHelper.findGround(nextScene);
        } else {
          final newGround = RenderSceneGroundHelper.createDefaultGroundObject(
            nextScene,
            elevation: _customGroundElevation,
            materialColor: _customGroundColor,
          );
          _customGroundPlane = newGround;
          nextScene = nextScene.copyWith(
            objects: <RenderSceneObject>[newGround, ...nextScene.objects],
          );
        }
      }
    }

    return nextScene;
  }

  @override
  Widget build(BuildContext context) {
    // A project session is hosted by the start screen. Intercept Android
    // back here so the app-level navigator is never popped while a model is
    // open; the existing save/discard flow owns the return to Start screen.
    final canLeaveWorkspace = widget.onReturnToStart == null;
    return PopScope<void>(
      canPop: canLeaveWorkspace,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && !canLeaveWorkspace) {
          unawaited(_requestReturnToStart());
        }
      },
      child: _layoutBuilder.buildWorkspace(context),
    );
  }

  void _updateMoveLevelPreview({
    required RenderScene scene,
    required RenderScenePoint point,
  }) =>
      _wallEditingHandler.updateMoveLevelPreview(scene: scene, point: point);

  Future<void> _handleMoveOpeningTap(
    RenderScene scene,
    RenderSceneObject? tappedObject,
    RenderScenePoint? point,
  ) =>
      _wallEditingHandler.handleMoveOpeningTap(scene, tappedObject, point);

  void _updateMoveWallPreview({
    required RenderScene scene,
    required RenderSceneObject wall,
    required RenderScenePoint point,
  }) =>
      _wallEditingHandler.updateMoveWallPreview(
        scene: scene,
        wall: wall,
        point: point,
      );

  Future<RenderSceneLoadResult> _setWallAxisKeepingJoins({
    required RenderSceneObject wall,
    required RenderScenePoint start,
    required RenderScenePoint end,
  }) =>
      _wallEditingHandler.setWallAxisKeepingJoins(
        wall: wall,
        start: start,
        end: end,
      );

  void _updateMoveOpeningPreview({
    required RenderScene scene,
    required RenderSceneObject opening,
    required RenderScenePoint point,
  }) =>
      _wallEditingHandler.updateMoveOpeningPreview(
        scene: scene,
        opening: opening,
        point: point,
      );

  void _updateOpeningDraftPreview({
    required RenderScene scene,
    required RenderSceneObject hostWall,
    required RenderScenePoint point,
    bool announce = true,
  }) =>
      _wallEditingHandler.updateOpeningDraftPreview(
        scene: scene,
        hostWall: hostWall,
        point: point,
        announce: announce,
      );

  Future<void> _handleTrimExtendTap(
    RenderSceneObject? tappedObject,
    RenderScenePoint? modelPoint,
  ) =>
      _wallEditingHandler.handleTrimExtendTap(tappedObject, modelPoint);

  Future<void> _commitTrimExtend() => _wallEditingHandler.commitTrimExtend();

  Future<void> _handleSurfaceTap(
    RenderScene scene,
    RenderSceneObject? tappedObject,
    RenderScenePoint? modelPoint,
  ) =>
      _wallEditingHandler.handleSurfaceTap(
        scene,
        tappedObject,
        modelPoint,
      );

  String _surfaceKindKey() => _wallEditingHandler.surfaceKindKey();
  String _surfaceKindLabel() => _wallEditingHandler.surfaceKindLabel();
  int _surfaceTargetKind() => _wallEditingHandler.surfaceTargetKind();

  double _levelElevationForActiveSurface(RenderScene scene) =>
      _surfaceEditingHandler.levelElevationForActiveSurface(scene);

  Future<void> _repairWallJoins() => _surfaceEditingHandler.repairWallJoins();

  void _syncSurfaceDraftPreview() =>
      _surfaceEditingHandler.syncSurfaceDraftPreview();

  RenderScenePoint _surfaceBoundarySnap(RenderScenePoint rawPoint) =>
      _surfaceEditingHandler.surfaceBoundarySnap(rawPoint);

  void _beginSurfaceBoundarySegment(RenderScenePoint? rawPoint) =>
      _surfaceEditingHandler.beginSurfaceBoundarySegment(rawPoint);

  void _updateSurfaceBoundarySegment(
    RenderScenePoint? rawPoint, {
    bool announce = true,
  }) =>
      _surfaceEditingHandler.updateSurfaceBoundarySegment(
        rawPoint,
        announce: announce,
      );

  Future<void> _commitSurfaceBoundarySegment(RenderScenePoint? rawPoint) =>
      _surfaceEditingHandler.commitSurfaceBoundarySegment(rawPoint);

  List<RenderScenePoint> _surfaceProfilePointsForCommit() =>
      _surfaceEditingHandler.surfaceProfilePointsForCommit();

  RenderSceneObject? _resolveHostWall(
    RenderScene scene,
    RenderSceneObject? preferred,
  ) =>
      _surfaceEditingHandler.resolveHostWall(scene, preferred);

  WallSnapIndex? _wallSnapIndexFor({int? excludeWallId}) =>
      _surfaceEditingHandler.wallSnapIndexFor(excludeWallId: excludeWallId);

  RenderScenePoint _snapPoint(RenderScenePoint point) =>
      _surfaceEditingHandler.snapPoint(point);

  RenderScenePoint _draftLinePoint({
    required RenderScenePoint rawPoint,
    required RenderScenePoint? referenceStart,
    bool useOrthogonalSnap = true,
    int? excludeWallId,
  }) =>
      _surfaceEditingHandler.draftLinePoint(
        rawPoint: rawPoint,
        referenceStart: referenceStart,
        useOrthogonalSnap: useOrthogonalSnap,
        excludeWallId: excludeWallId,
      );

  RenderScenePoint _wallDraftPoint({
    required RenderScenePoint rawPoint,
    required RenderScenePoint? referenceStart,
  }) =>
      _surfaceEditingHandler.wallDraftPoint(
        rawPoint: rawPoint,
        referenceStart: referenceStart,
      );

  double _snapDouble(double value, [double step = 0.05]) =>
      _surfaceEditingHandler.snapDouble(value, step);

  List<RenderScenePoint>? _roomPolygonForPickedWalls(
    RenderScene scene,
    Set<int> selectedWallIds,
  ) =>
      _surfaceEditingHandler.roomPolygonForPickedWalls(
        scene,
        selectedWallIds,
      );

  Future<void> _commitOpeningDraft(
    RenderScene scene,
    RenderSceneObject hostWall,
  ) =>
      _surfaceEditingHandler.commitOpeningDraft(scene, hostWall);

  void _syncOpeningDraft() => _surfaceEditingHandler.syncOpeningDraft();

  void _syncSurfaceDraftFromWalls(RenderScene scene) =>
      _surfaceEditingHandler.syncSurfaceDraftFromWalls(scene);

  Future<void> _startEditingSurfaceBoundary(RenderSceneObject surface) =>
      _surfaceEditingHandler.startEditingSurfaceBoundary(surface);

  Future<void> _startWallOpeningAuthoring(RenderSceneObject hostWall) =>
      _surfaceEditingHandler.startWallOpeningAuthoring(hostWall);

  void _handleBoundaryEditDragStart(RenderScenePoint rawPoint) =>
      _surfaceEditingHandler.handleBoundaryEditDragStart(rawPoint);

  void _handleBoundaryEditDragUpdate(RenderScenePoint rawPoint) =>
      _surfaceEditingHandler.handleBoundaryEditDragUpdate(rawPoint);

  void _handleBoundaryEditDragEnd() =>
      _surfaceEditingHandler.handleBoundaryEditDragEnd();

  Future<void> _commitEditingSurfaceBoundary() =>
      _surfaceEditingHandler.commitEditingSurfaceBoundary();

  Future<void> _setVisibleKinds(Set<String> kinds) =>
      _authoringStateCoordinator.setVisibleKinds(kinds);

  Future<void> _selectObject(RenderSceneObject object) =>
      _authoringStateCoordinator.selectObject(object);

  Future<void> _clearSelection() =>
      _authoringStateCoordinator.clearSelection();

  Future<void> _selectLevel(RenderSceneLevel level) =>
      _authoringStateCoordinator.selectLevel(level);

  Future<void> _setInteractionMode(RenderSceneInteractionMode mode) =>
      _authoringStateCoordinator.setInteractionMode(mode);

  void _setWallDrawMode(WallDrawMode mode) =>
      _authoringStateCoordinator.setWallDrawMode(mode);

  void _setSurfaceDrawMode(RenderSceneSurfaceDrawMode mode) =>
      _authoringStateCoordinator.setSurfaceDrawMode(mode);

  void _undoSurfaceDraft() => _authoringStateCoordinator.undoSurfaceDraft();

  void _toggleBoundaryClosed() =>
      _authoringStateCoordinator.toggleBoundaryClosed();

  Future<void> _clearDraft() => _authoringStateCoordinator.clearDraft();

  Future<void> _rotateSelectedObject() =>
      _authoringStateCoordinator.rotateSelectedObject();

  Future<void> _deleteSelectedObject() =>
      _authoringStateCoordinator.deleteSelectedObject();

  Future<void> _applySceneChange(
    RenderScene nextScene, {
    required String message,
    bool authoritative = true,
    int? revealElementId,
    int? selectElementId,
  }) =>
      _authoringStateCoordinator.applySceneChange(
        nextScene,
        message: message,
        authoritative: authoritative,
        revealElementId: revealElementId,
        selectElementId: selectElementId,
      );

  Future<void> _applyEngineSceneResult(
    RenderSceneLoadResult result, {
    required String message,
    int? revealElementId,
    int? selectElementId,
  }) =>
      _authoringStateCoordinator.applyEngineSceneResult(
        result,
        message: message,
        revealElementId: revealElementId,
        selectElementId: selectElementId,
      );

  RenderSceneObject? _selectedObject(RenderScene? scene) =>
      _authoringStateCoordinator.selectedObject(scene);

  void _primeOpeningDraftFromObject(RenderSceneObject object) =>
      _authoringStateCoordinator.primeOpeningDraftFromObject(object);

  List<String> _availableKinds(RenderScene? scene) =>
      _authoringStateCoordinator.availableKinds(scene);

  OpenedViewTab? _openedViewTabById(String id) => _viewWorkspace.tabById(id);

  void _ensureNavigationScene(
    RenderSceneLoadResult result, {
    required String label,
  }) =>
      _viewCommandsController.ensureNavigationScene(result, label: label);

  void _fitCamera() => _viewCommandsController.fitCamera();

  Future<void> _setProjectionMode(RenderSceneProjectionMode mode) =>
      _viewCommandsController.setProjectionMode(mode);

  Future<void> _setViewCubeView(ViewportViewCubeView view) =>
      _viewCommandsController.setViewCubeView(view);

  void _previewViewCubeOrbit(ViewportViewCubeView view) =>
      _viewCommandsController.previewViewCubeOrbit(view);

  Future<void> _activateSectionView(
    RenderSceneSection section,
    RenderSceneLoadResult result,
  ) =>
      _viewCommandsController.activateSectionView(section, result);

  Future<void> _setProjectionModeNow(RenderSceneProjectionMode mode) =>
      _viewCommandsController.setProjectionModeNow(mode);

  void _setOrbitProjectionStyle(RenderSceneOrbitProjectionStyle style) =>
      _viewCommandsController.setOrbitProjectionStyle(style);

  void _setDisplayStyle(RenderSceneDisplayStyle style) =>
      _viewCommandsController.setDisplayStyle(style);

  Future<void> _showSectionBoxDialog() =>
      _viewCommandsController.showSectionBoxDialog();

  void _copySelectedElements() =>
      _viewCommandsController.copySelectedElements();

  Future<void> _pasteToSelectedLevels() =>
      _viewCommandsController.pasteToSelectedLevels();

  Future<void> _showSelectByCategoryDialog() =>
      _viewCommandsController.showSelectByCategoryDialog();

  void _selectElementsByKind(String kind) =>
      _viewCommandsController.selectElementsByKind(kind);

  OpenedViewTab? _standardViewTabForProjection(
    RenderSceneProjectionMode mode,
  ) =>
      _viewCommandsController.standardViewTabForProjection(mode);

  Future<void> _showCreateLevelDialog() =>
      _levelCommandsController.showCreateLevelDialog();

  Future<void> _showWallLevelConstraintsDialog(RenderSceneObject wall) =>
      _levelCommandsController.showWallLevelConstraintsDialog(wall);

  Future<void> _showOpeningLevelDialog(RenderSceneObject opening) =>
      _levelCommandsController.showOpeningLevelDialog(opening);

  Future<void> _showEditLevelDialog(RenderSceneLevel level) =>
      _levelCommandsController.showEditLevelDialog(level);

  Future<void> _moveSelectedLevelElevation(
    RenderSceneLevel level,
    String rawElevation,
  ) =>
      _levelCommandsController.moveSelectedLevelElevation(level, rawElevation);

  Future<void> _setSelectedObjectLevelLock(
    RenderSceneObject object,
    bool locked,
  ) =>
      _levelCommandsController.setSelectedObjectLevelLock(object, locked);

  Future<void> _showLevelManagerDialog() =>
      _levelCommandsController.showLevelManagerDialog();

  Future<void> _duplicateActiveLevelWithContents() =>
      _levelCommandsController.duplicateActiveLevelWithContents();

  void _copyActiveLevel() => _levelCommandsController.copyActiveLevel();

  Future<void> _saveCurrentProject() =>
      _projectStorageCoordinator.saveCurrentProject();

  Future<void> _exportIfc() => _projectStorageCoordinator.exportIfc();

  Future<void> _openMaterialManager() =>
      _projectStorageCoordinator.openMaterialManager();

  Future<void> _showProjectUnitsDialog() =>
      _projectStorageCoordinator.showProjectUnitsDialog();

  Future<void> _requestReturnToStart() =>
      _projectStorageCoordinator.requestReturnToStart();

  Future<void> _saveStartScreenProjectPreview({String? targetFile}) =>
      _projectStorageCoordinator.saveStartScreenProjectPreview(
        targetFile: targetFile,
      );

  void _scheduleRecoveryAutosave() =>
      _projectStorageCoordinator.scheduleRecoveryAutosave();

  Future<void> _writeRecoveryAutosave({bool ignoreBusy = false}) =>
      _projectStorageCoordinator.writeRecoveryAutosave(ignoreBusy: ignoreBusy);

  void _refreshHistoryState() =>
      _projectStorageCoordinator.refreshHistoryState();

  Future<void> _undoProject() => _projectStorageCoordinator.undoProject();

  Future<void> _redoProject() => _projectStorageCoordinator.redoProject();

  Future<void> _exportActiveSheetPdf() =>
      _projectStorageCoordinator.exportActiveSheetPdf();

  Future<void> _startInitialLoad() =>
      _projectLifecycleCoordinator.startInitialLoad();

  Future<void> _restoreSavedInitialView() =>
      _projectLifecycleCoordinator.restoreSavedInitialView();

  void _onViewportChanged() =>
      _projectLifecycleCoordinator.onViewportChanged();

  void _onStyleControllerChanged() =>
      _projectLifecycleCoordinator.onStyleControllerChanged();

  void _onSelectionChangedForWorkspace() =>
      _projectLifecycleCoordinator.onSelectionChangedForWorkspace();

  void _onSheetWorkspaceChanged() =>
      _projectLifecycleCoordinator.onSheetWorkspaceChanged();

  void _handleEscapePressed() =>
      _projectLifecycleCoordinator.handleEscapePressed();

  Future<void> _loadProjectJson(
    String json, {
    required String projectName,
    String? sourcePath,
  }) =>
      _projectLifecycleCoordinator.loadProjectJson(
        json,
        projectName: projectName,
        sourcePath: sourcePath,
      );

  Future<void> _reloadCurrentScene() =>
      _projectLifecycleCoordinator.reloadCurrentScene();

  Future<void> _applyLoadResult(
    RenderSceneLoadResult result, {
    required String sourceLabel,
    bool resetProjectChanges = false,
    bool preserveViewport = false,
    bool nativeGeometryAlreadyLoaded = false,
    int? expectedSceneDataRevision,
  }) =>
      _projectLifecycleCoordinator.applyLoadResult(
        result,
        sourceLabel: sourceLabel,
        resetProjectChanges: resetProjectChanges,
        preserveViewport: preserveViewport,
        nativeGeometryAlreadyLoaded: nativeGeometryAlreadyLoaded,
        expectedSceneDataRevision: expectedSceneDataRevision,
      );

  Future<void> _refreshProjectUnitSettings() =>
      _projectLifecycleCoordinator.refreshProjectUnitSettings();

  void _updateViewPresentation(
    String viewId, {
    RenderSceneOrbitProjectionStyle? orbitProjectionStyle,
    RenderSceneDisplayStyle? displayStyle,
  }) =>
      _projectViewsCoordinator.updateViewPresentation(
        viewId,
        orbitProjectionStyle: orbitProjectionStyle,
        displayStyle: displayStyle,
      );

  void _updateActiveViewScale(int scaleDenominator) =>
      _projectViewsCoordinator.updateActiveViewScale(scaleDenominator);

  Future<void> _openViewFromReference(SheetViewReference reference) =>
      _projectViewsCoordinator.openViewFromReference(reference);

  void _onCameraChangedForActiveTab() =>
      _projectViewsCoordinator.onCameraChangedForActiveTab();

  Future<void> _createCamera3dViewTab() =>
      _projectViewsCoordinator.createCamera3dViewTab();

  Future<void> _deleteCameraView(String viewId) =>
      _projectViewsCoordinator.deleteCameraView(viewId);

  Future<void> _openViewTab(OpenedViewTab tab) =>
      _projectViewsCoordinator.openViewTab(tab);

  Future<void> _openScheduleViewTab(ProjectScheduleKind kind) =>
      _projectViewsCoordinator.openScheduleViewTab(kind);

  Future<void> _open3dViewTab() => _projectViewsCoordinator.open3dViewTab();

  Future<void> _openFloorPlanViewTab(int levelId) =>
      _projectViewsCoordinator.openFloorPlanViewTab(levelId);

  Future<void> _openElevationViewTab(RenderSceneProjectionMode mode) =>
      _projectViewsCoordinator.openElevationViewTab(mode);

  Future<void> _openSectionViewTab(RenderSceneSection section) =>
      _projectViewsCoordinator.openSectionViewTab(section);

  Future<void> _openSheetViewTab(String sheetId) =>
      _projectViewsCoordinator.openSheetViewTab(sheetId);

  Future<void> _selectOpenedViewTab(String tabId) =>
      _projectViewsCoordinator.selectOpenedViewTab(tabId);

  Future<void> _closeOpenedViewTab(String tabId) =>
      _projectViewsCoordinator.closeOpenedViewTab(tabId);

  void _createSheet() => _projectViewsCoordinator.createSheet();

  void _deleteSheet(String sheetId) =>
      _projectViewsCoordinator.deleteSheet(sheetId);

  void _duplicateSheet(String sheetId) =>
      _projectViewsCoordinator.duplicateSheet(sheetId);

  void _closeActiveSheet() => _projectViewsCoordinator.closeActiveSheet();

  Future<bool> _placeSheetView(
    SheetViewReference view,
    double xMeters,
    double yMeters,
  ) =>
      _projectViewsCoordinator.placeSheetView(view, xMeters, yMeters);
}
