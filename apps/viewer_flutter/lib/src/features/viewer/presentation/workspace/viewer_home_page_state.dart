import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../../app/composition/viewer_app_dependencies.dart';
import '../../../../app/settings/app_settings_model.dart';
import '../../../../app/settings/app_settings_store.dart';
import '../../../../app/workspace/active_view_runtime_synchronizer.dart';
import '../../../../core/application/concurrency/async_serial_queue.dart';
import '../../../../core/application/engine/viewer_project_session.dart';
import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../core/domain/units/project_unit_settings.dart';
import '../../../../plugins/architectural_style_renderer/architectural_style_plugin.dart';
import '../../../../plugins/bim_material_manager/bim_material_manager_plugin.dart';
import '../../../../plugins/object_pattern_style/object_pattern_style_plugin.dart';
import '../../../authoring/application/geometry/wall_authoring_geometry.dart';
import '../../../authoring/application/scene/render_scene_editor.dart';
import '../../../authoring/presentation/clipboard/bim_clipboard_service.dart';
import '../../../authoring/presentation/tools/level_tool_controller.dart';
import '../../../authoring/presentation/tools/opening_tool_controller.dart';
import '../../../authoring/presentation/tools/stair_tool_controller.dart';
import '../../../authoring/presentation/tools/surface_tool_controller.dart';
import '../../../authoring/presentation/tools/trim_extend_tool_controller.dart';
import '../../../authoring/presentation/tools/wall_tool_controller.dart';
import '../../../authoring/presentation/viewer_draft_session_controller.dart';
import '../../../documentation/presentation/sheet_workspace_controller.dart';
import '../../../elements/presentation/inspector_controller.dart';
import '../../../projects/application/project_lifecycle_service.dart';
import '../../../projects/application/project_persistence_service.dart';
import '../../../projects/application/project_session_controller.dart';
import '../../../projects/infrastructure/project_recovery_store.dart';
import '../../application/navigation/view_navigation_coordinator.dart';
import '../../application/scene_view_service.dart';
import '../../application/workspace/view_workspace_store.dart';
import '../selection_controller.dart';
import '../viewport/render_scene_viewport_controller.dart';
import '../viewport/render_scene_viewport_types.dart';
import 'viewer_home_page.dart';
import 'viewer_workspace_ui_controller.dart';
import 'workspace_chrome.dart';
import 'workspace_coordinator_bundle.dart';
import 'workspace_launch_intent_handler.dart';
import 'workspace_plan_pick_resolver.dart';
import 'workspace_scene_customization_merger.dart';
import 'workspace_session_state.dart';
import 'workspace_sync_bridge.dart';

export 'viewer_home_page.dart';

State<ViewerHomePage> createViewerHomePageState() => _ViewerHomePageState();

class _ViewerHomePageState extends State<ViewerHomePage>
    with WidgetsBindingObserver {
  static const double _defaultWallThicknessMeters =
      RenderSceneEditor.defaultWallThicknessMeters;
  static const double _defaultWallHeightMeters =
      RenderSceneEditor.defaultWallHeightMeters;
  static const int _nativeFirstIfcThresholdBytes = 20 * 1024 * 1024;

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
      ArchitecturalStyleController();
  final ObjectStyleRegistry _objectStyleRegistry = ObjectStyleRegistry();
  final ProjectRecoveryStore _recoveryStore = ProjectRecoveryStore();
  final SheetWorkspaceController _sheetWorkspace = SheetWorkspaceController();
  final ViewerWorkspaceUiController _uiController =
      ViewerWorkspaceUiController();
  final ViewerDraftSessionController _draftSession =
      ViewerDraftSessionController();
  final WorkspaceSessionState _sessionState = WorkspaceSessionState(
    settings: const ViewerAppSettings.defaults(),
    projectionMode: kDefaultPlanProjectionMode,
  );
  final ViewWorkspaceStore _viewWorkspace = ViewWorkspaceStore.standard(
    onActiveViewChanged: const ActiveViewRuntimeSynchronizer().sync,
  );
  final ViewNavigationCoordinator _viewNavigation = ViewNavigationCoordinator();
  final AsyncSerialQueue _sceneCommitQueue = AsyncSerialQueue();

  late final SelectionController _selectionController;
  late final InspectorController _inspectorController;
  late final ViewerAppDependencies _dependencies;
  late final ProjectLifecycleService<ViewerEngineSession> _projectLifecycle;
  late final ProjectPersistenceService _projectPersistence;
  late final ProjectSessionController<ViewerEngineSession> _projectSession;
  late final SceneViewService _sceneViews;
  late final WorkspaceCoordinatorBundle _coordinators;

  WorkspaceSyncBridge? _syncBridge;
  final List<String> _androidMutationTrace = <String>[];
  RenderScene? _wallSnapIndexScene;
  WallSnapIndex? _wallSnapIndex;
  int? _wallSnapIndexLevelId;
  int? _wallSnapIndexExcludeWallId;

  ViewerEngineSession? get _engineRepository => _projectSession.session;
  bool get _engineBackedMode => _projectSession.isEngineBacked;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _sessionState.currentProjectName =
        widget.initialProjectName ?? _sessionState.currentProjectName;
    _sessionState.hasUserNamedProject = widget.initialProjectPath != null &&
        widget.initialProjectPath!.trim().isNotEmpty;
    _sessionState.settings =
        widget.settings ?? const ViewerAppSettings.defaults();
    if (widget.settings != null) {
      _applySettingsToWorkspace(_sessionState.settings);
    } else {
      unawaited(
        ViewerAppSettingsStore.load().then((loaded) {
          if (mounted) {
            _updateViewportState(() => _applySettingsToWorkspace(loaded));
          }
        }),
      );
    }

    _viewportController.styleRegistry = _objectStyleRegistry;
    unawaited(_viewportController.setViewportTheme(widget.viewportTheme));
    unawaited(_viewportController.setShadowsEnabled(false));

    _selectionController = SelectionController(_viewportController);
    _inspectorController = InspectorController(_selectionController);

    _dependencies = widget.dependencies ?? ViewerAppDependencies.production();
    _projectSession = _dependencies.projectSession;
    _projectLifecycle = _dependencies.projectLifecycle;
    _projectPersistence = _dependencies.projectPersistence;
    _sceneViews = _dependencies.createSceneViewService();

    _coordinators = WorkspaceCoordinatorAssembler.assemble(
      dependencies: _dependencies,
      projectSession: _projectSession,
      projectLifecycle: _projectLifecycle,
      projectPersistence: _projectPersistence,
      sceneViews: _sceneViews,
      uiController: _uiController,
      sessionState: _sessionState,
      draftSession: _draftSession,
      viewportController: _viewportController,
      selectionController: _selectionController,
      inspectorController: _inspectorController,
      wallTool: _wallTool,
      levelTool: _levelTool,
      openingTool: _openingTool,
      surfaceTool: _surfaceTool,
      stairTool: _stairTool,
      trimTool: _trimTool,
      clipboard: _clipboard,
      styleController: _styleController,
      objectStyleRegistry: _objectStyleRegistry,
      sheetWorkspace: _sheetWorkspace,
      viewWorkspace: _viewWorkspace,
      viewNavigation: _viewNavigation,
      sceneCommitQueue: _sceneCommitQueue,
      recoveryStore: _recoveryStore,
      projectPreviewBoundaryKey: _projectPreviewBoundaryKey,
      defaultWallThicknessMeters: _defaultWallThicknessMeters,
      defaultWallHeightMeters: _defaultWallHeightMeters,
      nativeFirstIfcThresholdBytes: _nativeFirstIfcThresholdBytes,
      getContext: () => context,
      getWidget: () => widget,
      isMounted: () => mounted,
      notifyState: _updateViewportState,
      traceAndroidMutation: _traceAndroidMutation,
      resolvePlanPick: _resolvePlanPick,
      mergeCustomizationsIntoScene: _mergeCustomizationsIntoScene,
      runViewNavigation: _runViewNavigation,
      runStrictViewNavigation: _runStrictViewNavigation,
      applySettingsToWorkspace: _applySettingsToWorkspace,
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
    );

    _selectionController
        .addListener(_coordinators.projectLifecycleCoordinator.onSelectionChangedForWorkspace);
    _sheetWorkspace
        .addListener(_coordinators.projectLifecycleCoordinator.onSheetWorkspaceChanged);
    _viewportController
        .addListener(_coordinators.projectLifecycleCoordinator.onViewportChanged);
    _viewportController.cameraChanges
        .addListener(_coordinators.projectViewsCoordinator.onCameraChangedForActiveTab);
    _styleController
        .addListener(_coordinators.projectLifecycleCoordinator.onStyleControllerChanged);

    WorkspaceLaunchIntentHandler.register(
      isMounted: () => mounted,
      contextProvider: () => context,
      onCreateTemplate: (tmpl) =>
          _coordinators.samplesCoordinator.createTemplate(tmpl.name),
      onSelectElementByKind: _selectElementByKindAndOpenInspector,
      onOpenRenderDialog: () => _coordinators.layoutBuilder.openRenderDialog(),
    );

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_coordinators.projectLifecycleCoordinator.startInitialLoad());
      if (widget.initialSelectKind != null) {
        Future<void>.delayed(const Duration(milliseconds: 1500), () {
          if (mounted) {
            unawaited(
              _selectElementByKindAndOpenInspector(widget.initialSelectKind!),
            );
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
    _syncBridge = WorkspaceSyncBridge(
      syncCoordinator: widget.syncCoordinator,
      exportBinaryIfAvailable: () async {
        if (_engineBackedMode && _dependencies.projectSession.session != null) {
          return _projectPersistence.exportBinary();
        }
        return null;
      },
      onIncomingProjectAccepted: (
        jsonPayload, {
        required projectName,
        sourcePath,
      }) =>
          _coordinators.projectLifecycleCoordinator.loadProjectJson(
        jsonPayload,
        projectName: projectName,
        sourcePath: sourcePath,
      ),
      isMounted: () => mounted,
      contextProvider: () => context,
    )..attach();
  }

  Future<void> _selectElementByKindAndOpenInspector(String kind) async {
    final scene = _sessionState.scene;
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
          _uiController.showSidePanel = true;
          _uiController.sidePanelTab = WorkspaceSidePanelTab.inspector;
        });
      }
    }
  }

  void _applySettingsToWorkspace(ViewerAppSettings s) {
    _sessionState.settings = s;
    final isImperial = s.lengthUnit == 'foot' || s.lengthUnit == 'inch';
    _sessionState.units = ProjectUnitSettings(
      system: isImperial ? 'imperial' : 'metric',
      length: s.lengthUnit,
      angle: s.angleUnit,
    );
    _viewportController.applySettings(s);
  }

  RenderSceneObject? _resolvePlanPick(
    RenderScenePoint point,
    Set<String> allowedKinds,
    double toleranceMeters,
  ) =>
      WorkspacePlanPickResolver.resolvePlanPick(
        scene: _sessionState.scene,
        engineSession: _engineRepository,
        engineBackedMode: _engineBackedMode,
        visibleKinds: _sessionState.visibleKinds,
        activeLevelId: _sessionState.activeLevelId,
        point: point,
        allowedKinds: allowedKinds,
        toleranceMeters: toleranceMeters,
      );

  RenderScene _mergeCustomizationsIntoScene(RenderScene baseScene) =>
      WorkspaceSceneCustomizationMerger.merge(
        baseScene: baseScene,
        sessionState: _sessionState,
        objectStyleRegistry: _objectStyleRegistry,
      );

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

  Future<void> _runViewNavigation(Future<void> Function() operation) {
    return _viewNavigation.run(() async {
      if (mounted) {
        _updateViewportState(() => _uiController.isViewNavigationBusy = true);
      }
      try {
        await operation();
      } finally {
        if (mounted) {
          _updateViewportState(() => _uiController.isViewNavigationBusy = false);
        }
      }
    });
  }

  Future<void> _runStrictViewNavigation(Future<void> Function() operation) {
    return _viewNavigation.runStrict(() async {
      if (mounted) {
        _updateViewportState(() => _uiController.isViewNavigationBusy = true);
      }
      try {
        await operation();
      } finally {
        if (mounted) {
          _updateViewportState(() => _uiController.isViewNavigationBusy = false);
        }
      }
    });
  }

  void _updateViewportState(VoidCallback callback) {
    if (mounted) setState(callback);
  }

  @override
  void dispose() {
    _syncBridge?.dispose();
    _syncBridge = null;
    WidgetsBinding.instance.removeObserver(this);
    _sessionState.recoveryAutosaveTimer?.cancel();
    _sheetWorkspace.removeListener(
        _coordinators.projectLifecycleCoordinator.onSheetWorkspaceChanged);
    _sheetWorkspace.dispose();
    _viewportController.removeListener(
        _coordinators.projectLifecycleCoordinator.onViewportChanged);
    _viewportController.cameraChanges.removeListener(
        _coordinators.projectViewsCoordinator.onCameraChangedForActiveTab);
    _selectionController.removeListener(
        _coordinators.projectLifecycleCoordinator.onSelectionChangedForWorkspace);
    _viewportController.dispose();
    _wallTool.dispose();
    _levelTool.dispose();
    _openingTool.dispose();
    _surfaceTool.dispose();
    _stairTool.dispose();
    _trimTool.dispose();
    _clipboard.dispose();
    _styleController.removeListener(
        _coordinators.projectLifecycleCoordinator.onStyleControllerChanged);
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
      unawaited(
        _coordinators.projectStorageCoordinator.writeRecoveryAutosave(),
      );
    }
  }

  @override
  void reassemble() {
    super.reassemble();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_uiController.isBusy) {
        unawaited(
          _coordinators.projectLifecycleCoordinator.reloadCurrentScene(),
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final canLeaveWorkspace = widget.onReturnToStart == null;
    return PopScope<void>(
      canPop: canLeaveWorkspace,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && !canLeaveWorkspace) {
          unawaited(
            _coordinators.projectStorageCoordinator.requestReturnToStart(),
          );
        }
      },
      child: _coordinators.layoutBuilder.buildWorkspace(context),
    );
  }
}
