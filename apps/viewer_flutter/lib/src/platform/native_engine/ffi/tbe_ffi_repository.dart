part of 'tbe_ffi.dart';

/// Composition adapter for one native project session.
///
/// The adapter keeps only session lifecycle/state coordination. Read queries,
/// persistence metadata and authoring mutations live in their own services;
/// this class maps those services to the application gateway contracts.
class ViewerRepository
    with _ViewerRepositoryAuthoringMixin
    implements
        ViewerBimRuntimeCacheGateway,
        ViewerEngineSession,
        ViewerSceneGateway,
        ViewerPrimarySceneGateway {
  ViewerRepository(this._api);

  final TbeViewerApi _api;
  final TbeRepositoryState _state = TbeRepositoryState();
  // The native session is mutable and its snapshot is read immediately after
  // each command. Serialize the complete command -> snapshot pair so a wall,
  // door, or assembly update cannot race another authoring operation.
  @override
  final AsyncSerialQueue _authoringQueue = AsyncSerialQueue();
  late final TbeProjectPersistenceRepository _persistence =
      TbeProjectPersistenceRepository(api: _api, state: _state);
  static const int _megaScaleObjectThreshold = 15000;

  late final TbeSceneQueryRepository _sceneQueries = TbeSceneQueryRepository(
    api: _api,
    handle: () => _handle,
    activeLevelId: () => _activeLevelId,
    fullSceneRenderScope: () => _fullSceneRenderScope,
    onObjectCountObserved: (count) {
      if (count > _state.lastKnownObjectCount) {
        _state.lastKnownObjectCount = count;
      }
    },
  );
  @override
  late final TbeAuthoringMutationRepository _mutations =
      TbeAuthoringMutationRepository(
    api: _api,
    handle: () => _handle,
    refresh: _currentRenderSceneNow,
    warmSnapshot: () async {
      final handle = _handle;
      if (handle != null) {
        await _buildSnapshot(handle, _projectName ?? 'Project');
      }
    },
    beforeLevelMove: _constrainUnconnectedWallsToNextLevelNow,
    setLastCreatedElementId: (id) => _lastCreatedElementId = id,
  );

  ffi.Pointer<ffi.Void>? get _handle => _state.handle;
  set _handle(ffi.Pointer<ffi.Void>? value) => _state.handle = value;
  String? get _projectName => _state.projectName;
  set _projectName(String? value) => _state.projectName = value;
  int get _activeLevelId => _state.activeLevelId;
  set _activeLevelId(int value) => _state.activeLevelId = value;
  bool get _fullSceneRenderScope => _state.fullSceneRenderScope;
  set _fullSceneRenderScope(bool value) => _state.fullSceneRenderScope = value;
  String? get _currentJson => _state.currentJson;
  set _currentJson(String? value) => _state.currentJson = value;
  String? get _currentJsonPath => _state.currentJsonPath;
  set _currentJsonPath(String? value) => _state.currentJsonPath = value;
  String? get _currentPackagePath => _state.currentPackagePath;
  set _currentPackagePath(String? value) => _state.currentPackagePath = value;
  int? get _lastCreatedElementId => _state.lastCreatedElementId;
  set _lastCreatedElementId(int? value) => _state.lastCreatedElementId = value;

  @override
  int? get lastCreatedElementId => _lastCreatedElementId;

  @override
  Future<ViewerLoadResult> loadFromJson({
    required String projectName,
    required String json,
    String? sourcePath,
  }) =>
      _authoringQueue.run<ViewerLoadResult>(
        () => _loadFromJsonNow(
          projectName: projectName,
          json: json,
          sourcePath: sourcePath,
        ),
      );

  Future<ViewerLoadResult> _loadFromJsonNow({
    required String projectName,
    required String json,
    String? sourcePath,
  }) async {
    _projectName = projectName;
    _currentJson = json;
    _currentJsonPath = sourcePath;
    _currentPackagePath = null;
    _activeLevelId = 0;
    _fullSceneRenderScope = false;
    _state.lastKnownObjectCount = 0;
    _handle ??= _api.createSession();
    final handle = _handle!;
    _api.configureInteractiveSession(handle);

    if (sourcePath != null &&
        (sourcePath.endsWith('.tec') ||
            sourcePath.endsWith('.bin') ||
            sourcePath.endsWith('.tbe.bin'))) {
      final file = File(sourcePath);
      if (file.existsSync()) {
        final handleAddress = handle.address;
        final androidLibPath = NativeEngineLibraryLoader.androidLibraryPath;
        final loadResult = await Isolate.run<(String, int)>(() {
          NativeEngineLibraryLoader.seedAndroidLibraryPath(androidLibPath);
          final workerApi = TbeViewerApi.load();
          final workerHandle = ffi.Pointer<ffi.Void>.fromAddress(handleAddress);
          var bytes = file.readAsBytesSync();
          var effectiveName = projectName;
          if (sourcePath.endsWith('.tec') ||
              TecProjectPackageCodec.isTecZipBytes(bytes)) {
            final package = TecProjectPackageCodec.decode(bytes);
            bytes = package.modelBinary;
            if (package.manifest.name.trim().isNotEmpty) {
              effectiveName = package.manifest.name.trim();
            }
          }
          if (bytes.length >= 2 && bytes[0] == 0x1f && bytes[1] == 0x8b) {
            bytes = Uint8List.fromList(gzip.decode(bytes));
          }
          workerApi.loadProjectBinary(workerHandle, bytes);
          final levelId = workerApi.primaryLevelId(workerHandle);
          return (effectiveName, levelId);
        });
        _projectName = loadResult.$1;
        _activeLevelId = loadResult.$2;
        final snapshot = await _buildSnapshot(handle, _projectName!);
        return ViewerLoadResult(
          snapshot: snapshot,
          hitCandidates: const <HitCandidateView>[],
        );
      }
    }

    _api.loadProjectJson(handle, json);
    _activeLevelId = _api.primaryLevelId(handle);
    final snapshot = await _buildSnapshot(handle, projectName);
    return ViewerLoadResult(
      snapshot: snapshot,
      hitCandidates: const <HitCandidateView>[],
    );
  }

  @override
  Future<RenderSceneLoadResult> createBlankProject({
    String projectName = 'New Project',
  }) =>
      _authoringQueue.run<RenderSceneLoadResult>(() async {
        _handle ??= _api.createSession();
        final handle = _handle!;
        _api.configureInteractiveSession(handle);
        _api.newProject(handle, projectName);
        _projectName = projectName;
        _currentJson = null;
        _currentJsonPath = null;
        _currentPackagePath = null;
        _fullSceneRenderScope = false;
        _activeLevelId = _api.createLevel(handle, 'Level 1', 0.0, 3.2);
        _api.createLevel(handle, 'Level 2', 3.2, 3.2);
        return _currentRenderSceneNow();
      });

  @override
  Future<ViewerLoadResult> loadFromPackage({
    required String packagePath,
  }) =>
      _authoringQueue.run<ViewerLoadResult>(
        () => _loadFromPackageNow(packagePath: packagePath),
      );

  Future<ViewerLoadResult> _loadFromPackageNow({
    required String packagePath,
  }) async {
    _projectName = packagePath.split(Platform.pathSeparator).last;
    _currentJson = null;
    _currentJsonPath = null;
    _currentPackagePath = packagePath;
    _activeLevelId = 0;
    _fullSceneRenderScope = false;
    _state.lastKnownObjectCount = 0;
    _handle ??= _api.createSession();
    final handle = _handle!;
    _api.configureInteractiveSession(handle);
    _api.importProjectPackage(handle, packagePath);
    _activeLevelId = _api.primaryLevelId(handle);
    final snapshot = await _buildSnapshot(handle, _projectName!);
    return ViewerLoadResult(
      snapshot: snapshot,
      hitCandidates: const <HitCandidateView>[],
    );
  }

  @override
  Future<RenderSceneLoadResult> createResidentialTemplate({
    required int buildingCount,
    required int storyCount,
  }) =>
      _authoringQueue.run<RenderSceneLoadResult>(
        () => _createResidentialTemplateNow(
          buildingCount: buildingCount,
          storyCount: storyCount,
        ),
      );

  Future<RenderSceneLoadResult> _createResidentialTemplateNow({
    required int buildingCount,
    required int storyCount,
  }) async {
    _handle ??= _api.createSession();
    final handle = _handle!;
    _api.configureInteractiveSession(handle);
    _fullSceneRenderScope = false;
    _activeLevelId = _api.createResidentialTemplate(
      handle,
      buildingCount: buildingCount,
      storyCount: storyCount,
    );
    _projectName = buildingCount == 1
        ? '$storyCount Storey Residential Tower'
        : '$buildingCount Building Residential Campus';
    _currentJson = null;
    _currentJsonPath = null;
    _currentPackagePath = null;
    await _buildSnapshot(handle, _projectName!);
    if (buildingCount > 1 || storyCount > 3) {
      return _sceneQueries.currentPrimaryRenderScene();
    }
    return _currentRenderSceneNow();
  }

  @override
  Future<RenderSceneLoadResult> createShowcaseTemplate({
    required int templateKind,
  }) =>
      _authoringQueue.run<RenderSceneLoadResult>(
        () => _createShowcaseTemplateNow(templateKind: templateKind),
      );

  Future<RenderSceneLoadResult> _createShowcaseTemplateNow({
    required int templateKind,
  }) async {
    _handle ??= _api.createSession();
    final handle = _handle!;
    _api.configureInteractiveSession(handle);
    _fullSceneRenderScope = false;
    _activeLevelId = _api.createShowcaseTemplate(
      handle,
      templateKind: templateKind,
    );
    _projectName = switch (templateKind) {
      0 => 'Modern Glass Courtyard House',
      1 => 'Modern Glass Residential Tower',
      2 => 'Modern Glass Courtyard Campus',
      4 => 'Arvela Meadow Town · 9 storeys',
      5 => 'Structural Concrete Frame',
      6 => 'Structural Frame + Infill Walls',
      7 => 'Arvela Megatown · 100 buildings, 9 storeys',
      8 => 'Arvela Megacity · 100 skyscrapers, 90 storeys',
      _ => 'Modern Courtyard Villa · 2 Storey',
    };
    _currentJson = null;
    _currentJsonPath = null;
    _currentPackagePath = null;
    await _buildSnapshot(handle, _projectName!);
    if (templateKind == 2 ||
        templateKind == 4 ||
        templateKind == 7 ||
        templateKind == 8) {
      return _sceneQueries.currentPrimaryRenderScene();
    }
    return _currentRenderSceneNow();
  }

  @override
  Future<ViewerLoadResult> reloadCurrent() => _authoringQueue.run(() async {
        final jsonPath = _currentJsonPath;
        if (jsonPath != null) {
          final json = await File(jsonPath).readAsString();
          return _loadFromJsonNow(
            projectName: _projectName ?? File(jsonPath).uri.pathSegments.last,
            json: json,
            sourcePath: jsonPath,
          );
        }
        final json = _currentJson;
        if (json != null) {
          return _loadFromJsonNow(
            projectName: _projectName ?? 'Reloaded Project',
            json: json,
          );
        }
        final packagePath = _currentPackagePath;
        if (packagePath != null) {
          return _loadFromPackageNow(packagePath: packagePath);
        }
        throw TbeApiException('No current project to reload');
      });

  @override
  Future<String> saveProjectJson() async {
    return _authoringQueue.run(_saveProjectJsonNow);
  }

  @override
  Future<Uint8List> saveProjectBinary() async {
    return _authoringQueue.run(() async {
      final handle = _handle;
      if (handle == null) throw TbeApiException('No loaded project');
      return _api.saveProjectBinary(handle);
    });
  }

  Future<String> _saveProjectJsonNow() async {
    final handle = _handle;
    if (handle == null) throw TbeApiException('No loaded project');
    final currentJsonPath = _currentJsonPath;
    final currentPackagePath = _currentPackagePath;
    final json = _api.saveProjectJson(handle);
    _currentJson = json;
    // Serializing a project is a read/checkpoint operation, not a project
    // replacement. Keep the user's original save/reload target intact.
    _currentJsonPath = currentJsonPath;
    _currentPackagePath = currentPackagePath;
    _activeLevelId = _api.primaryLevelId(handle);
    return json;
  }

  @override
  Future<File> saveProjectToDefaultLocation({String? customProjectName}) =>
      _authoringQueue.run(() async {
        if (customProjectName != null && customProjectName.trim().isNotEmpty) {
          _projectName = customProjectName.trim();
        }
        final json = await _saveProjectJsonNow();
        return _persistence.saveToDefaultLocation(
          json: json,
          projectName: _projectName,
        );
      });

  @override
  Future<ViewerLoadResult> loadFromIfc({required String ifcPath}) =>
      _authoringQueue.run<ViewerLoadResult>(() async {
        _projectName = File(ifcPath).uri.pathSegments.last;
        _currentJson = null;
        _currentJsonPath = null;
        _currentPackagePath = null;
        _fullSceneRenderScope = false;
        _handle ??= _api.createSession();
        final handle = _handle!;
        _api.configureInteractiveSession(handle);
        _api.importIfc(handle, ifcPath);
        // Serializing the complete imported document here used to block the
        // first viewport scene. The import session is authoritative already;
        // persistence creates a snapshot on demand, and the import service
        // writes its optional semantic cache after the first scene is ready.
        _currentJson = null;
        _activeLevelId = _api.primaryLevelId(handle);
        final snapshot = await _buildSnapshot(handle, _projectName!);
        return ViewerLoadResult(
          snapshot: snapshot,
          hitCandidates: const <HitCandidateView>[],
        );
      });

  @override
  Future<void> exportIfc({required String path}) =>
      _authoringQueue.run(() async {
        final handle = _handle;
        if (handle == null) throw TbeApiException('No loaded project');
        _api.exportIfc(handle, path);
      });

  @override
  Future<Map<String, dynamic>> getUnitSettings() =>
      _authoringQueue.run(() async {
        final handle = _handle;
        if (handle == null) throw TbeApiException('No loaded project');
        return _api.getUnitSettings(handle);
      });

  @override
  Future<void> setUnitSettings({
    required String system,
    required String length,
    required String angle,
  }) async {
    await _authoringQueue.run<void>(() async {
      final handle = _handle;
      if (handle == null) throw TbeApiException('No loaded project');
      _api.setUnitSettings(
        handle,
        system: system,
        length: length,
        angle: angle,
      );
    });
  }

  @override
  Future<RenderSceneLoadResult> undo() => _authoringQueue.run(() async {
        final handle = _handle;
        if (handle == null) throw TbeApiException('No loaded project');
        _api.undo(handle);
        return _currentRenderSceneNow();
      });

  @override
  Future<RenderSceneLoadResult> redo() => _authoringQueue.run(() async {
        final handle = _handle;
        if (handle == null) throw TbeApiException('No loaded project');
        _api.redo(handle);
        return _currentRenderSceneNow();
      });

  @override
  Future<({int undoCount, int redoCount})> historyCounts() =>
      _authoringQueue.run(() async {
        final handle = _handle;
        if (handle == null) {
          return (undoCount: 0, redoCount: 0);
        }
        return _api.historyCounts(handle);
      });

  @override
  Future<String> snapshotProjectJson() =>
      _authoringQueue.run(_snapshotProjectJsonNow);

  Future<String> _snapshotProjectJsonNow() async {
    final handle = _handle;
    if (handle == null) throw TbeApiException('No loaded project');
    final json = _api.saveProjectJson(handle);
    _currentJson = json;
    _activeLevelId = _api.primaryLevelId(handle);
    return json;
  }

  @override
  Future<BimRuntimeCacheStats> compileBimRuntimeCache({
    required String sourceIfcPath,
    required String cachePath,
  }) =>
      _authoringQueue.run(() async {
        final handle = _handle;
        if (handle == null) throw TbeApiException('No loaded project');
        final handleAddress = handle.address;
        final androidLibPath = NativeEngineLibraryLoader.androidLibraryPath;
        return Isolate.run(() {
          NativeEngineLibraryLoader.seedAndroidLibraryPath(androidLibPath);
          final workerApi = TbeViewerApi.load();
          return workerApi.compileBimCache(
            ffi.Pointer<ffi.Void>.fromAddress(handleAddress),
            sourceIfcPath: sourceIfcPath,
            cachePath: cachePath,
          );
        });
      });

  @override
  Future<BimRuntimeCacheStats> inspectBimRuntimeCache({
    required String sourceIfcPath,
    required String cachePath,
  }) =>
      _authoringQueue.run(() async {
        final handle = _handle;
        if (handle == null) throw TbeApiException('No loaded project');
        return _api.inspectBimCache(
          handle,
          sourceIfcPath: sourceIfcPath,
          cachePath: cachePath,
        );
      });

  @override
  Future<String> snapshotImportedProjectJson() => _authoringQueue.run(() async {
        if (_handle != null) return _snapshotProjectJsonNow();
        final json = _currentJson;
        if (json != null && json.isNotEmpty) return json;
        throw TbeApiException('No imported project');
      });

  Future<ViewerSnapshot> _buildSnapshot(
    ffi.Pointer<ffi.Void> handle,
    String projectName,
  ) async {
    return ViewerSnapshot(
      projectName: _projectName ?? projectName,
      engineVersion: _api.getEngineVersion(handle),
      apiVersion: _api.getApiVersion(handle),
      schemaVersion: _api.getSchemaVersion(handle),
      levelId: _activeLevelId,
      validation:
          ValidationSummary(issueCount: 0, warningCount: 0, errorCount: 0),
      schedule: ScheduleSummary(
        wallRows: 0,
        openingRows: 0,
        roomRows: 0,
        slabRows: 0,
        roofRows: 0,
        columnRows: 0,
        beamRows: 0,
        stairRows: 0,
        floorRows: 0,
        ceilingRows: 0,
        materialTakeoffRows: 0,
      ),
      svgPath: '',
      packagePath: '',
      validationMessages: const <String>[],
    );
  }

  bool get _isMegaScaleProject =>
      _state.lastKnownObjectCount >= _megaScaleObjectThreshold;

  @override
  Future<RenderSceneLoadResult> currentRenderScene() =>
      _authoringQueue.run(() async {
        if (_isMegaScaleProject && _fullSceneRenderScope) {
          return _sceneQueries.currentPrimaryRenderScene();
        }
        return _currentRenderSceneNow();
      });

  Future<RenderSceneLoadResult> _currentRenderSceneNow() =>
      _sceneQueries.currentRenderScene();

  @override
  Future<RenderSceneLoadResult> currentPrimaryRenderScene() =>
      _authoringQueue.run(_currentPrimaryRenderSceneNow);

  Future<RenderSceneLoadResult> _currentPrimaryRenderSceneNow() =>
      _sceneQueries.currentPrimaryRenderScene();

  @override
  Future<RenderSceneLoadResult> currentFullPrimaryRenderScene() =>
      _authoringQueue.run(_currentFullPrimaryRenderSceneNow);

  Future<RenderSceneLoadResult> _currentFullPrimaryRenderSceneNow() =>
      _sceneQueries.currentFullPrimaryRenderScene();

  @override
  Future<RenderSceneLoadResult> currentOpeningsRenderScene() =>
      _authoringQueue.run(_currentOpeningsRenderSceneNow);

  Future<RenderSceneLoadResult> _currentOpeningsRenderSceneNow() =>
      _sceneQueries.currentOpeningsRenderScene();

  @override
  Future<RenderSceneLoadResult> sectionScene(
    RenderScenePoint start,
    RenderScenePoint end,
  ) =>
      _authoringQueue.run(
        () => _sceneQueries.sectionScene(start, end),
      );

  @override
  Future<RenderSceneLoadResult> setActiveLevel(int levelId) async {
    return _authoringQueue.run(() async {
      _activeLevelId = levelId;
      return _currentRenderSceneNow();
    });
  }

  @override
  void setFullSceneRenderScopePreference(bool enabled) {
    _fullSceneRenderScope = enabled;
  }

  @override
  Future<RenderSceneLoadResult> setFullSceneRenderScope(bool enabled) async {
    return _authoringQueue.run(() async {
      _fullSceneRenderScope = enabled;
      if (_isMegaScaleProject) {
        return _sceneQueries.currentPrimaryRenderScene();
      }
      return _currentRenderSceneNow();
    });
  }

  /// Repairs legacy walls before a level move, preserving the old atomic
  /// behavior while keeping the repair policy outside the mutation service.
  Future<RenderSceneLoadResult> constrainUnconnectedWallsToNextLevel() =>
      _authoringQueue.run(_constrainUnconnectedWallsToNextLevelNow);

  Future<RenderSceneLoadResult>
      _constrainUnconnectedWallsToNextLevelNow() async {
    final handle = _handle;
    if (handle == null) throw TbeApiException('No loaded project');
    final current = await _currentRenderSceneNow();
    final scene = current.scene;
    if (scene == null) return current;
    final levels = [...scene.levels]..sort(
        (left, right) => left.elevationMeters.compareTo(right.elevationMeters));
    var changed = false;
    for (final wall
        in scene.objects.where((object) => object.kindKey == 'wall')) {
      final parameters = WallElementParameters.fromObject(wall);
      final baseLevelId = parameters.baseLevelId;
      final topLevelId = parameters.topLevelId ?? 0;
      // Only repair genuinely legacy snapshots that have no height-mode
      // metadata. An explicit Unconnected wall is a valid authoring choice
      // and must not be silently converted to a top-level constraint before
      // every level move.
      if (baseLevelId == null ||
          topLevelId != 0 ||
          parameters.hasExplicitHeightMode) {
        continue;
      }
      final base = scene.levelById(baseLevelId);
      if (base == null) continue;
      RenderSceneLevel? top;
      for (final level in levels) {
        if (level.elevationMeters > base.elevationMeters + 1.0e-6) {
          top = level;
          break;
        }
      }
      if (top == null || wall.elementId == null) continue;
      _api.setWallLevelConstraints(
        handle,
        wallId: wall.elementId!,
        baseLevelId: baseLevelId,
        topLevelId: top.levelId,
        baseOffsetMeters: parameters.baseOffsetMeters,
        topOffsetMeters: parameters.topOffsetMeters,
        heightMode: 1,
      );
      changed = true;
    }
    if (!changed) return current;
    await _buildSnapshot(handle, _projectName ?? 'Project');
    return _currentRenderSceneNow();
  }

  @override
  List<HitCandidateView> hitTest(
    double modelX,
    double modelY, {
    double toleranceMeters = 0.25,
  }) =>
      _sceneQueries.hitTest(
        modelX,
        modelY,
        toleranceMeters: toleranceMeters,
      );

  @override
  Future<int?> defaultAssemblyId(String kind) => _authoringQueue
      .run<int?>(() async => _persistence.defaultAssemblyId(kind));

  @override
  void dispose() {
    final handle = _handle;
    if (handle == null) return;
    // Disposal can be requested while a mutation, snapshot, or save is still
    // waiting in the authoring lane. Queue destruction behind those calls so
    // the native handle cannot be freed while an in-flight FFI operation is
    // using it. The session controller drops this repository immediately;
    // the queued closure only drains the old native session safely.
    _authoringQueue.run<void>(() async {
      if (!identical(_handle, handle)) return;
      _api.destroySession(handle);
      _handle = null;
    });
  }
}
