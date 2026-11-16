part of '../../../../viewer_app.dart';

class _ViewerHomePageState extends State<ViewerHomePage>
    with WidgetsBindingObserver {
  static const double _defaultWallThicknessMeters =
      RenderSceneEditor.defaultWallThicknessMeters;
  static const double _defaultWallHeightMeters =
      RenderSceneEditor.defaultWallHeightMeters;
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
  late final FamilyCommandService _familyCommands;
  late final ViewerAppDependencies _dependencies;
  late final ProjectLifecycleService<ViewerEngineSession> _projectLifecycle;
  late final ProjectPersistenceService _projectPersistence;
  late final ProjectSessionController<ViewerEngineSession> _projectSession;
  late final SceneViewService _sceneViews;
  late final SheetWorkspaceController _sheetWorkspace;

  ViewerEngineSession? get _engineRepository => _projectSession.session;
  bool get _engineBackedMode => _projectSession.isEngineBacked;

  RenderScene? _scene;
  ViewerAppSettings _settings = const ViewerAppSettings.defaults();
  ProjectUnitSettings _projectUnitSettings =
      const ProjectUnitSettings.defaults();
  String? _statusMessage;
  String? _loadError;
  bool _isBusy = false;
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
  bool _isViewNavigationBusy = false;
  bool _tabCloseInFlight = false;
  bool _projectHasChanges = false;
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
  final ProjectRecoveryStore _recoveryStore = ProjectRecoveryStore();
  Timer? _recoveryAutosaveTimer;
  bool _recoveryWriteInFlight = false;
  bool _showSidePanel = true;
  AuthoringToolDockSide _authoringToolDockSide = AuthoringToolDockSide.left;
  WorkspaceSidePanelTab _sidePanelTab = WorkspaceSidePanelTab.projectBrowser;
  bool _showDiagnostics = false;
  String? _engineLoadDiagnostic;
  // Camera deltas are emitted for every gesture sample. Keep the workspace
  // rebuild reserved for semantic viewport changes such as selection and
  // level highlighting; pan/zoom is painted by the viewport itself.
  String? _lastViewportUiSignature;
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
  RenderSceneInteractionMode _interactionMode =
      RenderSceneInteractionMode.select;
  RenderScenePoint? _draftWallStart;
  RenderScenePoint? _draftWallEnd;
  RenderSceneObject? _draftMoveTarget;
  RenderSceneObject? _draftRoom;
  RenderScenePoint? _draftRoomPoint;
  bool _draftRoomValid = false;
  RenderScenePoint? _moveAnchorPoint;
  RenderScenePoint? _moveWallOriginalStart;
  RenderScenePoint? _moveWallOriginalEnd;
  WallArcGeometry? _draftWallArcGeometry;
  RenderScenePoint? _draftMoveElementPoint;
  int? _draftMoveLevelId;
  double? _moveLevelOriginalElevation;
  WallMoveMode _wallMoveMode = WallMoveMode.translate;
  String? _editStatusMessage;
  bool get _snapDraftToGrid => _settings.snappingEnabled && _settings.gridSnap;
  double get _gridStepMeters => _settings.gridSpacing;
  bool _surfaceBoundaryMultiTouch = false;
  // A hosted opening belongs to the wall touched at gesture start.  Keeping
  // this separate from the hover preview prevents a release hit-test on a
  // neighbouring/overlapping wall from changing the host or mirroring the
  // wall-local offset just before commit.
  bool _openingGestureActive = false;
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
            unawaited(_openRenderDialog());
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

  /// Production import entrypoint. Instance methods intentionally override the
  /// legacy IFC extension methods in viewer_project_lifecycle.dart, allowing a
  /// safe migration without deleting the old reader path in the same release.
  Future<void> _importIfc() async {
    if (_isBusy) return;
    final importService = ModelImportService<ViewerEngineSession>.standard(
      lifecycle: ProjectModelImportSessionLoader(_projectLifecycle),
    );
    try {
      final typeGroup = XTypeGroup(
        label: 'BIM / 3D models',
        extensions: importService.registry.extensions,
        mimeTypes: const <String>['*/*'],
      );
      final file = await openFile(
        acceptedTypeGroups: <XTypeGroup>[typeGroup],
      );
      if (file == null || !mounted) return;
      await _loadIfcPath(file.path, projectName: file.name);
    } catch (error) {
      if (!mounted) return;
      _updateViewportState(() {
        _isBusy = false;
        _loadError = error.toString();
        _statusMessage = 'Model import failed.';
      });
    }
  }

  /// Compatibility name retained for existing start-screen callers. The
  /// implementation is format-neutral and resolves its adapter by extension.
  Future<void> _loadIfcPath(
    String path, {
    required String projectName,
  }) async {
    if (_isBusy) return;
    final generation = ++_sceneLoadGeneration;
    final importService = ModelImportService<ViewerEngineSession>.standard(
      lifecycle: ProjectModelImportSessionLoader(_projectLifecycle),
    );
    ModelImportCandidate<ViewerEngineSession>? candidate;
    var committed = false;
    try {
      _updateViewportState(() {
        _isBusy = true;
        _loadError = null;
        _activeSectionView = null;
        _statusMessage = 'Reading $projectName...';
      });

      // A tablet may already have a large interactive scene resident when an
      // IFC is imported from the workspace. Keeping that scene and its native
      // session alive while a second large IFC is parsed defeats the bounded
      // working-set guarantee and lets Android's low-memory killer terminate
      // the app before the transactional candidate can be committed.
      final sourceStat = await File(path).stat();
      _stagedProjectLoading = LargeProjectLoadPolicy.shouldStage(
        sourceBytes: sourceStat.size,
      );
      _interiorDetailsLoaded = false;
      final releaseActiveWorkspace =
          sourceStat.type == FileSystemEntityType.file &&
              sourceStat.size >= _nativeFirstIfcThresholdBytes &&
              (_scene != null || _engineRepository != null);
      if (releaseActiveWorkspace) {
        await _writeRecoveryAutosave(ignoreBusy: true);
        _updateViewportState(() {
          _statusMessage = 'Freeing tablet memory for $projectName...';
          _scene = null;
        });
        await _viewportController.clearScene();
        _projectSession.dispose();
        _viewWorkspace.clearSheetCache();
      }

      // Parsing/cache validation happens in a fresh session. Small imports
      // keep the open project untouched; large tablet imports release the
      // active scene above after writing a recovery checkpoint.
      candidate = await importService.prepare(
        path: path,
        displayName: projectName,
      );
      if (!mounted || generation != _sceneLoadGeneration) {
        candidate.session.dispose();
        return;
      }

      final importedSession = candidate.session;
      final source = candidate.source;
      final initialScene = candidate.initialScene;
      final runtimeCachePath = candidate.runtimeCachePath;
      final origin = candidate.origin;

      // This is the transaction commit. ProjectSessionController disposes the
      // previous session only after the candidate has parsed and validated.
      _projectSession.activate(importedSession);
      committed = true;
      _currentProjectName = projectName;
      _engineLoadDiagnostic = null;

      await _applyLoadResult(
        initialScene,
        sourceLabel: origin == ModelImportOrigin.semanticCache
            ? '$projectName · semantic cache'
            : projectName,
        resetProjectChanges: true,
      );
      if (!mounted || generation != _sceneLoadGeneration) return;

      // Semantic hydration is mandatory and independent from the renderer
      // cache. This fixes the old split-brain path where a successful .bimcache
      // prevented Flutter's authoritative scene from ever receiving details.
      if (_stagedProjectLoading) {
        _scheduleStagedProjectLoading(
          session: importedSession,
          generation: generation,
          sourceLabel: projectName,
        );
      } else {
        _hydrateSecondaryScene(
          session: importedSession,
          generation: generation,
          sourceLabel: projectName,
        );
      }

      if (runtimeCachePath != null &&
          source.format.supportsNativeRuntimeCache &&
          source.format.id == 'ifc' &&
          _viewportController.backend == RenderSceneViewportBackend.native) {
        _prepareImportedRuntimeCache(
          sourcePath: source.path,
          cachePath: runtimeCachePath,
          session: importedSession,
          generation: generation,
          sourceLabel: projectName,
        );
      }
    } catch (error) {
      if (!committed) candidate?.session.dispose();
      if (!mounted) return;
      _updateViewportState(() {
        _isBusy = false;
        _loadError = error.toString();
        _statusMessage = 'Model import failed.';
      });
    }
  }

  void _prepareImportedRuntimeCache({
    required String sourcePath,
    required String cachePath,
    required ViewerEngineSession session,
    required int generation,
    required String sourceLabel,
  }) {
    unawaited(() async {
      // The primary semantic scene paints first. Runtime geometry is an
      // optional acceleration stage and is never allowed to become document
      // authority or block authoring when it fails.
      await Future<void>.delayed(Duration.zero);
      if (!mounted ||
          generation != _sceneLoadGeneration ||
          !identical(_projectSession.session, session)) {
        return;
      }
      try {
        final bridgeReady = await _viewportController.waitForNativeBridge();
        if (!bridgeReady || !mounted) return;
        _updateViewportState(() {
          _statusMessage = '$sourceLabel · optimizing native 3D...';
        });
        final payload = await _viewportController.prepareNativeBimCache(
          sourceIfcPath: sourcePath,
          cachePath: cachePath,
        );
        if (payload == null ||
            !mounted ||
            generation != _sceneLoadGeneration ||
            !identical(_projectSession.session, session)) {
          return;
        }

        // Ignore payload['scene']: it is a compact renderer envelope, not the
        // BIM document. Rebind the current semantic scene while preserving the
        // native buffers that were just attached.
        final semanticScene = _scene;
        if (semanticScene != null) {
          await _viewportController.setActiveLevelId(_activeLevelId);
          await _viewportController.updateRenderScene(
            _sceneForViewport(semanticScene),
            resetView: false,
            preserveNativeGeometry: true,
            syncCompatibilitySceneWithNativeGeometry:
                _projectionMode == RenderSceneProjectionMode.topDown,
            visibleKinds: _visibleKinds,
          );
          await _viewportController.setProjectionMode(_projectionMode);
          await _viewportController.setOrbitProjectionStyle(
            _orbitProjectionStyle,
          );
          await _viewportController.setDisplayStyle(_displayStyle);
        }
        if (mounted && generation == _sceneLoadGeneration) {
          _updateViewportState(() {
            _statusMessage = '$sourceLabel · native 3D ready';
          });
        }
      } catch (error) {
        if (!mounted || generation != _sceneLoadGeneration) return;
        _updateViewportState(() {
          _engineLoadDiagnostic = 'Native import cache deferred: $error';
          _statusMessage = '$sourceLabel · semantic model ready';
        });
      }
    }());
  }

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
      child: _buildWorkspace(context),
    );
  }
}
