// ignore_for_file: unused_element, unused_element_parameter

part of 'viewer_app.dart';

extension _ViewerImportFamilyCommands on _ViewerHomePageState {
  Future<void> _loadFamilyIntoProject() async {
    final session = _engineRepository;
    final scene = _scene;
    if (!_engineBackedMode ||
        session == null ||
        scene == null ||
        _workspaceBusy) {
      return;
    }

    try {
      await FamilyFileStore.ensureBuiltInFamilies();
      final storedFamilies = await FamilyFileStore.listStored();
      final asset = await _chooseFamilyAsset(storedFamilies);
      if (!mounted || asset == null) return;
      final selected = _selectedObject(scene);
      final hostWall = selected?.kindKey == 'wall' ? selected : null;
      final placement = await _chooseFamilyPlacement(
        asset.document,
        scene,
        hostWall: hostWall,
      );
      if (!mounted || placement == null) return;
      if (session is! FamilyAuthoringGateway) {
        throw StateError(
            'Current project session does not expose Family edits.');
      }
      final familyGateway = session as FamilyAuthoringGateway;
      _updateViewportState(() {
        _isBusy = true;
        _loadError = null;
        _statusMessage = 'Placing ${asset.document.name}...';
      });
      final result = await FamilyInstanceAdapter.place(
        family: asset.document,
        type: placement.type,
        familyAssetPath: asset.path,
        levelId: placement.levelId,
        position: RenderScenePoint(x: placement.x, y: placement.y, z: 0.0),
        offsetMeters: placement.offsetMeters,
        creationGateway: session,
        authoringGateway: familyGateway,
        availableDocuments: storedFamilies.map((family) => family.document),
        hostWallId: hostWall?.elementId,
        hostWall: hostWall,
      );
      await _applyEngineSceneResult(
        result.scene,
        message: '${asset.document.name} · ${result.type.name} placed.',
        revealElementId: result.elementId,
        selectElementId: result.elementId,
      );
    } catch (error) {
      if (!mounted) return;
      _updateViewportState(() {
        _loadError = error.toString();
        _statusMessage = 'Family placement failed.';
      });
    } finally {
      if (mounted) _updateViewportState(() => _isBusy = false);
    }
  }

  Future<
      ({
        FamilyTypeDefinition type,
        int levelId,
        double x,
        double y,
        double offsetMeters,
      })?> _chooseFamilyPlacement(
    FamilyDocument family,
    RenderScene scene, {
    RenderSceneObject? hostWall,
  }) async {
    final levels = scene.levels;
    if (levels.isEmpty || family.types.isEmpty) return null;
    final isHostedOpening = family.category == FamilyCategory.door ||
        family.category == FamilyCategory.window;
    final isHostedFamily =
        isHostedOpening || family.category == FamilyCategory.wallSweep;
    var selectedType = family.types.first;
    var selectedLevelId = hostWall?.levelId ??
        scene.levelById(_activeLevelId)?.levelId ??
        levels.first.levelId;
    final bounds =
        scene.bounds.isFinite ? scene.bounds : RenderSceneBounds.zero();
    final hostWallCenter =
        hostWall == null ? null : RenderSceneQueries.wallCenterPoint(hostWall);
    final hostWallLength =
        hostWall == null ? null : RenderSceneQueries.wallLength(hostWall);
    final initialPoint = hostWall == null || hostWallLength == null
        ? bounds.center
        : RenderSceneQueries.wallPointAtOffset(
              hostWall,
              hostWallLength * 0.5,
            ) ??
            hostWallCenter ??
            bounds.center;
    final initialOffset = hostWallLength != null && hostWallLength.isFinite
        ? hostWallLength * 0.5
        : 0.0;
    final hostedPlacementAvailable = !isHostedFamily ||
        (hostWall != null &&
            hostWallLength != null &&
            hostWallLength.isFinite &&
            hostWallLength > 0.0);
    final xController = TextEditingController(
      text: initialPoint.x.toStringAsFixed(2),
    );
    final yController = TextEditingController(
      text: initialPoint.y.toStringAsFixed(2),
    );
    final offsetController = TextEditingController(
      text: initialOffset.toStringAsFixed(2),
    );
    final result = await showDialog<
        ({
          FamilyTypeDefinition type,
          int levelId,
          double x,
          double y,
          double offsetMeters,
        })>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setLocalState) => AlertDialog(
          title: Text('Place ${family.name}'),
          content: SizedBox(
            width: 360,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '${family.category.name} family',
                      style: Theme.of(context).textTheme.labelMedium,
                    ),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<FamilyTypeDefinition>(
                    initialValue: selectedType,
                    decoration: const InputDecoration(
                      labelText: 'Family type',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: family.types
                        .map((item) => DropdownMenuItem<FamilyTypeDefinition>(
                              value: item,
                              child: Text(item.name),
                            ))
                        .toList(growable: false),
                    onChanged: (value) {
                      if (value != null) {
                        setLocalState(() => selectedType = value);
                      }
                    },
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<int>(
                    initialValue: selectedLevelId,
                    decoration: const InputDecoration(
                      labelText: 'Level',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: levels
                        .map((level) => DropdownMenuItem<int>(
                              value: level.levelId,
                              child: Text(level.name),
                            ))
                        .toList(growable: false),
                    onChanged: (value) {
                      if (value != null) {
                        setLocalState(() => selectedLevelId = value);
                      }
                    },
                  ),
                  const SizedBox(height: 8),
                  if (isHostedFamily)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          hostWall == null
                              ? 'Select a host wall in the viewport before placing this family.'
                              : 'Host wall #${hostWall.elementId ?? '-'} · direction-aware placement',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                    )
                  else
                    const SizedBox.shrink(),
                  if (family.category == FamilyCategory.wallSweep &&
                      hostWall != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: _NumericField(
                        label: 'Along wall (m)',
                        controller: offsetController,
                        onChanged: (_) {},
                      ),
                    ),
                  if (!isHostedFamily)
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: _NumericField(
                            label: 'X (m)',
                            controller: xController,
                            onChanged: (_) {},
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _NumericField(
                            label: 'Y (m)',
                            controller: yController,
                            onChanged: (_) {},
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: hostedPlacementAvailable
                  ? () {
                      final x = double.tryParse(xController.text.trim());
                      final y = double.tryParse(yController.text.trim());
                      final offset = family.category == FamilyCategory.wallSweep
                          ? double.tryParse(offsetController.text.trim())
                          : initialOffset;
                      if (!isHostedFamily &&
                          (x == null ||
                              y == null ||
                              !x.isFinite ||
                              !y.isFinite)) {
                        return;
                      }
                      if (isHostedFamily &&
                          (offset == null ||
                              !offset.isFinite ||
                              offset < 0.0 ||
                              (hostWallLength != null &&
                                  offset > hostWallLength))) {
                        return;
                      }
                      Navigator.of(dialogContext).pop((
                        type: selectedType,
                        levelId: selectedLevelId,
                        x: x ?? initialPoint.x,
                        y: y ?? initialPoint.y,
                        offsetMeters: isHostedFamily ? offset! : 0.0,
                      ));
                    }
                  : null,
              child: const Text('Place'),
            ),
          ],
        ),
      ),
    );
    // The dialog route can still run one final rebuild after `showDialog`
    // completes (especially when the numeric keyboard was just dismissed).
    // Disposing these controllers here races that rebuild and makes Flutter
    // read a disposed controller. They are short-lived route-owned inputs;
    // let the route release them after its final frame instead.
    return result;
  }

  Future<FamilyAssetFile?> _chooseFamilyAsset(
    List<FamilyAssetFile> storedFamilies,
  ) async {
    if (storedFamilies.isEmpty) return FamilyFileStore.open();
    final choice = await FamilyLibraryDialog.show(
      context,
      assets: storedFamilies,
    );
    if (choice == null) return null;
    if (choice.browseFile) return FamilyFileStore.open();
    return choice.asset;
  }

  Future<void> _showImportModal() async {
    final choice = await ImportActionModal.show(
      context,
      hasActiveProject: _scene != null,
    );
    if (!mounted || choice == null) return;

    switch (choice) {
      case ImportActionChoice.model3D:
        await _importIfc();
      case ImportActionChoice.cadAddToProject:
        await _addCadDrawingToProject();
      case ImportActionChoice.cadOpenProject:
        await _openCadAsProject();
      case ImportActionChoice.imageAddToProject:
        await _addImageUnderlayToProject();
      case ImportActionChoice.imageOpenProject:
        await _openImageAsProject();
    }
  }

  Future<void> _openCadAsProject() async {
    if (_workspaceBusy) return;
    try {
      const typeGroup = XTypeGroup(
        label: 'AutoCAD DWG / DXF chizma',
        extensions: <String>['dwg', 'dxf'],
        mimeTypes: <String>['*/*'],
      );
      final file = await openFile(acceptedTypeGroups: <XTypeGroup>[typeGroup]);
      if (file == null || !mounted) return;
      await _loadIfcPath(file.path, projectName: file.name);
    } catch (error) {
      if (!mounted) return;
      _updateViewportState(() {
        _loadError = error.toString();
        _statusMessage = 'CAD faylini ochishda xatolik.';
      });
    }
  }

  Future<void> _addCadDrawingToProject() async {
    final session = _engineRepository;
    final scene = _scene;
    if (!_engineBackedMode || session == null || scene == null || _workspaceBusy) {
      return;
    }

    try {
      const typeGroup = XTypeGroup(
        label: 'AutoCAD DWG / DXF chizma',
        extensions: <String>['dwg', 'dxf'],
        mimeTypes: <String>['*/*'],
      );
      final file = await openFile(acceptedTypeGroups: <XTypeGroup>[typeGroup]);
      if (file == null || !mounted) return;

      _updateViewportState(() {
        _isBusy = true;
        _loadError = null;
        _statusMessage = 'Reading ${file.name}...';
      });

      final bytes = await File(file.path).readAsBytes();
      final drawing = CadDrawingParser.parseBytes(bytes, name: file.name);
      final meshData = drawing.toTriangulatedMesh();
      final rawVerts = meshData['vertices'] as List<List<double>>;
      final vertices = rawVerts
          .map((v) => RenderScenePoint(x: v[0], y: v[1], z: v[2]))
          .toList(growable: false);
      final indices = meshData['indices'] as List<int>;

      final activeLevelId = _activeLevelId ??
          (scene.levels.isNotEmpty ? scene.levels.first.levelId : 1);

      final result = await session.createFamilyProxy(
        name: 'CAD: ${file.name}',
        levelId: activeLevelId,
        position: RenderScenePoint(x: drawing.center.x, y: drawing.center.y, z: 0.0),
        widthMeters: drawing.width,
        depthMeters: drawing.depth,
        heightMeters: drawing.height,
        vertices: vertices,
        indices: indices,
      );

      final createdId = session.lastCreatedElementId;

      await _applyEngineSceneResult(
        result,
        message: 'CAD chizmasi (${file.name}) joriy qavatga qo\'shildi.',
        revealElementId: createdId,
        selectElementId: createdId,
      );
    } catch (error) {
      if (!mounted) return;
      _updateViewportState(() {
        _loadError = error.toString();
        _statusMessage = 'CAD chizmasini qo\'shishda xatolik.';
      });
    } finally {
      if (mounted) _updateViewportState(() => _isBusy = false);
    }
  }

  Future<void> _openImageAsProject() async {
    if (_workspaceBusy) return;
    try {
      const typeGroup = XTypeGroup(
        label: 'Taglik rasm (PNG, JPG, BMP)',
        extensions: <String>['png', 'jpg', 'jpeg', 'webp', 'bmp'],
        mimeTypes: <String>['image/*', '*/*'],
      );
      final file = await openFile(acceptedTypeGroups: <XTypeGroup>[typeGroup]);
      if (file == null || !mounted) return;
      await _loadIfcPath(file.path, projectName: file.name);
    } catch (error) {
      if (!mounted) return;
      _updateViewportState(() {
        _loadError = error.toString();
        _statusMessage = 'Rasmni ochishda xatolik.';
      });
    }
  }

  Future<void> _addImageUnderlayToProject() async {
    final session = _engineRepository;
    final scene = _scene;
    if (!_engineBackedMode || session == null || scene == null || _workspaceBusy) {
      return;
    }

    try {
      const typeGroup = XTypeGroup(
        label: 'Taglik rasm (PNG, JPG, BMP)',
        extensions: <String>['png', 'jpg', 'jpeg', 'webp', 'bmp'],
        mimeTypes: <String>['image/*', '*/*'],
      );
      final file = await openFile(acceptedTypeGroups: <XTypeGroup>[typeGroup]);
      if (file == null || !mounted) return;

      _updateViewportState(() {
        _isBusy = true;
        _loadError = null;
        _statusMessage = 'Reading ${file.name}...';
      });

      final bytes = await File(file.path).readAsBytes();
      final dimensions = ImageModelImportAdapter.extractDimensions(bytes);
      final pWidth = dimensions.$1;
      final pHeight = dimensions.$2;

      const targetWidth = 10.0;
      final targetDepth = (pWidth > 0 && pHeight > 0)
          ? targetWidth * (pHeight / pWidth)
          : 7.5;

      const halfW = targetWidth * 0.5;
      final halfD = targetDepth * 0.5;
      final vertices = <RenderScenePoint>[
        RenderScenePoint(x: -halfW, y: -halfD, z: 0.0),
        RenderScenePoint(x: halfW, y: -halfD, z: 0.0),
        RenderScenePoint(x: halfW, y: halfD, z: 0.0),
        RenderScenePoint(x: -halfW, y: halfD, z: 0.0),
      ];
      final indices = <int>[0, 1, 2, 0, 2, 3];

      final activeLevelId = _activeLevelId ??
          (scene.levels.isNotEmpty ? scene.levels.first.levelId : 1);

      await UnderlayImageCache.registerBytes(file.path, bytes);

      final result = await session.createFamilyProxy(
        name: 'Image: ${file.name}',
        levelId: activeLevelId,
        position: const RenderScenePoint(x: 0.0, y: 0.0, z: 0.0),
        widthMeters: targetWidth,
        depthMeters: targetDepth,
        heightMeters: 0.01,
        vertices: vertices,
        indices: indices,
      );

      final createdId = session.lastCreatedElementId;

      await _applyEngineSceneResult(
        result,
        message: 'Taglik rasm (${file.name}) joriy qavatga joylashtirildi (${targetWidth.toStringAsFixed(1)}m x ${targetDepth.toStringAsFixed(1)}m).',
        revealElementId: createdId,
        selectElementId: createdId,
      );
    } catch (error) {
      if (!mounted) return;
      _updateViewportState(() {
        _loadError = error.toString();
        _statusMessage = 'Rasmni taglik sifatida qo\'shishda xatolik.';
      });
    } finally {
      if (mounted) _updateViewportState(() => _isBusy = false);
    }
  }
}
