// ignore_for_file: unused_element, unused_element_parameter

part of 'viewer_app.dart';

extension _ViewerLevelCommands on _ViewerHomePageState {
  Future<void> _showCreateLevelDialog() async {
    final scene = _scene;
    if (scene == null) {
      return;
    }
    final suggestedIndex = scene.levels.length + 1;
    final currentLevel = _activeLevel(scene);
    final defaultElevation = currentLevel == null
        ? 0.0
        : currentLevel.elevationMeters + currentLevel.defaultWallHeightMeters;
    final nameController = TextEditingController(text: 'Level $suggestedIndex');
    final elevationController = TextEditingController(
      text: _projectUnitSettings.formatLength(
        defaultElevation,
        withUnit: false,
      ),
    );
    final heightController = TextEditingController(
      text: _projectUnitSettings.formatLength(
        currentLevel?.defaultWallHeightMeters ??
            _ViewerHomePageState._defaultWallHeightMeters,
        withUnit: false,
      ),
    );

    final payload =
        await showDialog<({String name, double elevation, double wallHeight})>(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: const Text('Create level'),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                TextField(
                  controller: nameController,
                  decoration: const InputDecoration(
                    labelText: 'Name',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                _NumericField(
                  label: 'Elevation (${_projectUnitSettings.lengthSymbol})',
                  controller: elevationController,
                  onChanged: (_) {},
                ),
                _NumericField(
                  label:
                      'Default wall height (${_projectUnitSettings.lengthSymbol})',
                  controller: heightController,
                  onChanged: (_) {},
                ),
              ],
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                final name = nameController.text.trim();
                final elevationDisplay =
                    double.tryParse(elevationController.text.trim());
                final wallHeightDisplay =
                    double.tryParse(heightController.text.trim());
                final elevation = elevationDisplay == null
                    ? null
                    : _projectUnitSettings.toMeters(elevationDisplay);
                final wallHeight = wallHeightDisplay == null
                    ? null
                    : _projectUnitSettings.toMeters(wallHeightDisplay);
                if (name.isEmpty ||
                    elevation == null ||
                    wallHeight == null ||
                    wallHeight <= 0) {
                  return;
                }
                Navigator.of(context).pop((
                  name: name,
                  elevation: elevation,
                  wallHeight: wallHeight,
                ));
              },
              child: const Text('Create'),
            ),
          ],
        );
      },
    );

    if (!mounted || payload == null) {
      return;
    }

    final repository = _engineRepository;
    if (_engineBackedMode && repository != null) {
      final result = await _authoringCommands.createLevel(
        name: payload.name,
        elevationMeters: payload.elevation,
        defaultWallHeightMeters: payload.wallHeight,
      );
      await _applyEngineSceneResult(result, message: 'Level created.');
      return;
    }
    final nextScene = RenderSceneEditor.createLevel(
      scene: scene,
      name: payload.name,
      elevationMeters: payload.elevation,
      defaultWallHeightMeters: payload.wallHeight,
    );
    await _applySceneChange(nextScene, message: 'Level created.');
  }

  Future<void> _showWallLevelConstraintsDialog(RenderSceneObject object) async {
    final repository = _engineRepository;
    final scene = _scene;
    final wallId = object.elementId;
    if (!_engineBackedMode ||
        repository == null ||
        scene == null ||
        wallId == null) {
      _updateViewportState(() {
        _editStatusMessage =
            'Wall level constraints engine-backed mode talab qiladi.';
      });
      return;
    }
    final levels = scene.levels;
    if (levels.isEmpty) {
      return;
    }

    final wallParameters = WallElementParameters.fromObject(object);
    int baseLevelId =
        wallParameters.baseLevelId ?? object.levelId ?? levels.first.levelId;
    int topLevelId = wallParameters.topLevelId ?? 0;
    int heightMode = wallParameters.isTopConnected ? 1 : 0;
    final baseOffsetController = TextEditingController(
      text: _projectUnitSettings.formatLength(
        wallParameters.baseOffsetMeters,
        withUnit: false,
      ),
    );
    final topOffsetController = TextEditingController(
      text: _projectUnitSettings.formatLength(
        wallParameters.topOffsetMeters,
        withUnit: false,
      ),
    );

    final payload = await showDialog<
        ({
          int baseLevelId,
          int topLevelId,
          int heightMode,
          double baseOffset,
          double topOffset
        })>(
      context: context,
      builder: (BuildContext context) {
        return StatefulBuilder(
          builder: (context, setLocalState) {
            return AlertDialog(
              title: Text('Wall #$wallId levels'),
              content: SizedBox(
                width: 380,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    DropdownButtonFormField<int>(
                      initialValue: baseLevelId,
                      decoration: const InputDecoration(
                        labelText: 'Base level',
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
                          setLocalState(() {
                            baseLevelId = value;
                          });
                        }
                      },
                    ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<int>(
                      initialValue: heightMode,
                      decoration: const InputDecoration(
                        labelText: 'Height mode',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: const <DropdownMenuItem<int>>[
                        DropdownMenuItem(value: 0, child: Text('Unconnected')),
                        DropdownMenuItem(value: 1, child: Text('Top level')),
                      ],
                      onChanged: (value) {
                        if (value != null) {
                          setLocalState(() {
                            heightMode = value;
                            if (heightMode == 0) {
                              topLevelId = 0;
                            }
                          });
                        }
                      },
                    ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<int>(
                      initialValue: topLevelId == 0 ? null : topLevelId,
                      decoration: const InputDecoration(
                        labelText: 'Top level',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: levels
                          .map((level) => DropdownMenuItem<int>(
                                value: level.levelId,
                                child: Text(level.name),
                              ))
                          .toList(growable: false),
                      onChanged: heightMode == 0
                          ? null
                          : (value) {
                              setLocalState(() {
                                topLevelId = value ?? 0;
                              });
                            },
                    ),
                    const SizedBox(height: 8),
                    _NumericField(
                      label:
                          'Base offset (${_projectUnitSettings.lengthSymbol})',
                      controller: baseOffsetController,
                      onChanged: (_) {},
                    ),
                    _NumericField(
                      label:
                          'Top offset (${_projectUnitSettings.lengthSymbol})',
                      controller: topOffsetController,
                      onChanged: (_) {},
                    ),
                  ],
                ),
              ),
              actions: <Widget>[
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () {
                    final baseOffsetDisplay =
                        double.tryParse(baseOffsetController.text.trim());
                    final topOffsetDisplay =
                        double.tryParse(topOffsetController.text.trim());
                    final baseOffset = baseOffsetDisplay == null
                        ? null
                        : _projectUnitSettings.toMeters(baseOffsetDisplay);
                    final topOffset = topOffsetDisplay == null
                        ? null
                        : _projectUnitSettings.toMeters(topOffsetDisplay);
                    if (baseOffset == null ||
                        topOffset == null ||
                        (heightMode == 1 && topLevelId == 0)) {
                      return;
                    }
                    Navigator.of(context).pop((
                      baseLevelId: baseLevelId,
                      topLevelId: topLevelId,
                      heightMode: heightMode,
                      baseOffset: baseOffset,
                      topOffset: topOffset,
                    ));
                  },
                  child: const Text('Apply'),
                ),
              ],
            );
          },
        );
      },
    );

    if (!mounted || payload == null) {
      return;
    }

    final result = await repository.setWallLevelConstraints(
      wallId: wallId,
      baseLevelId: payload.baseLevelId,
      topLevelId: payload.topLevelId,
      baseOffsetMeters: payload.baseOffset,
      topOffsetMeters: payload.topOffset,
      heightMode: payload.heightMode,
    );
    await _applyEngineSceneResult(result,
        message: 'Wall level constraints updated.');
  }

  Future<void> _showOpeningLevelDialog(RenderSceneObject object) async {
    final scene = _scene;
    final repository = _engineRepository;
    final openingId = object.elementId;
    if (scene == null ||
        repository == null ||
        !_engineBackedMode ||
        openingId == null ||
        (object.kindKey != 'door' && object.kindKey != 'window')) {
      _updateViewportState(() {
        _editStatusMessage =
            'Opening level move engine-backed mode talab qiladi.';
      });
      return;
    }
    final levels = scene.levels;
    if (levels.isEmpty) {
      return;
    }
    int selectedLevelId =
        object.levelId ?? _activeLevelId ?? levels.first.levelId;
    final levelOffsetController = TextEditingController(
      text: _projectUnitSettings.formatLength(
        OpeningElementParameters.fromObject(object).levelOffsetMeters,
        withUnit: false,
      ),
    );
    final resultConstraint = await showDialog<({int levelId, double offset})>(
      context: context,
      builder: (BuildContext context) {
        return StatefulBuilder(
          builder: (context, setLocalState) {
            return AlertDialog(
              title: Text('Move ${prettySceneKind(object.kind)} to level'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  DropdownButtonFormField<int>(
                    initialValue: selectedLevelId,
                    decoration: const InputDecoration(
                      labelText: 'Base level',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: levels
                        .map((level) => DropdownMenuItem<int>(
                              value: level.levelId,
                              child: Text(
                                '${level.name} (${_projectUnitSettings.formatLength(level.elevationMeters)})',
                              ),
                            ))
                        .toList(growable: false),
                    onChanged: (value) {
                      if (value != null) {
                        setLocalState(() {
                          selectedLevelId = value;
                        });
                      }
                    },
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: levelOffsetController,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      labelText:
                          'Offset from level (${_projectUnitSettings.lengthSymbol})',
                      helperText:
                          'Enter the offset in ${_projectUnitSettings.lengthSymbol}.',
                      border: const OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );

    levelOffsetController.dispose();
    if (!mounted || resultConstraint == null) {
      return;
    }

    final result = await repository.setOpeningLevelConstraint(
      openingId: openingId,
      levelId: resultConstraint.levelId,
      levelOffsetMeters: resultConstraint.offset,
    );
    await _applyEngineSceneResult(
      result,
      message:
          '${prettySceneKind(object.kind)} ${scene.levelById(resultConstraint.levelId)?.name ?? 'level'} + ${_projectUnitSettings.formatLength(resultConstraint.offset)} ga biriktirildi.',
    );
  }

  Future<void> _showEditLevelDialog(RenderSceneLevel level) async {
    final scene = _scene;
    final repository = _engineRepository;
    if (scene == null || !_engineBackedMode || repository == null) {
      _updateViewportState(() {
        _editStatusMessage = 'Level edit engine-backed mode talab qiladi.';
      });
      return;
    }

    final nameController = TextEditingController(text: level.name);
    final elevationController = TextEditingController(
        text: _projectUnitSettings.formatLength(level.elevationMeters,
            withUnit: false));
    final heightController = TextEditingController(
      text: _projectUnitSettings.formatLength(
        level.defaultWallHeightMeters,
        withUnit: false,
      ),
    );

    final payload =
        await showDialog<({String name, double elevation, double wallHeight})>(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: Text('Edit ${level.name}'),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                TextField(
                  controller: nameController,
                  decoration: const InputDecoration(
                    labelText: 'Name',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                _NumericField(
                  label: 'Elevation (${_projectUnitSettings.lengthSymbol})',
                  controller: elevationController,
                  onChanged: (_) {},
                ),
                _NumericField(
                  label:
                      'Default wall height (${_projectUnitSettings.lengthSymbol})',
                  controller: heightController,
                  onChanged: (_) {},
                ),
              ],
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                final name = nameController.text.trim();
                final elevationDisplay =
                    double.tryParse(elevationController.text.trim());
                final wallHeightDisplay =
                    double.tryParse(heightController.text.trim());
                final elevation = elevationDisplay == null
                    ? null
                    : _projectUnitSettings.toMeters(elevationDisplay);
                final wallHeight = wallHeightDisplay == null
                    ? null
                    : _projectUnitSettings.toMeters(wallHeightDisplay);
                if (name.isEmpty ||
                    elevation == null ||
                    wallHeight == null ||
                    wallHeight <= 0) {
                  return;
                }
                Navigator.of(context).pop((
                  name: name,
                  elevation: elevation,
                  wallHeight: wallHeight,
                ));
              },
              child: const Text('Apply'),
            ),
          ],
        );
      },
    );

    if (!mounted || payload == null) {
      return;
    }

    final result = await repository.updateLevel(
      levelId: level.levelId,
      name: payload.name,
      elevationMeters: payload.elevation,
      defaultWallHeightMeters: payload.wallHeight,
    );
    await _applyEngineSceneResult(
      result,
      message: '${payload.name} updated.',
    );
  }

  Future<void> _moveSelectedLevelElevation(
    RenderSceneLevel level,
    String value,
  ) async {
    final elevation = double.tryParse(value.trim());
    if (elevation == null) {
      _updateViewportState(() {
        _editStatusMessage = 'Enter a valid elevation.';
      });
      return;
    }
    if ((elevation - level.elevationMeters).abs() < 0.0001) {
      return;
    }
    final repository = _engineRepository;
    if (_engineBackedMode && repository != null) {
      final result = await _authoringCommands.moveLevelElevation(
        levelId: level.levelId,
        elevationMeters: elevation,
      );
      final updated = result.scene?.levelById(level.levelId);
      if (updated == null ||
          (updated.elevationMeters - elevation).abs() > 0.0001) {
        _updateViewportState(() {
          _editStatusMessage =
              'The engine did not return the level elevation: ${result.errors.join(' ')}';
        });
        return;
      }
      await _applyEngineSceneResult(
        result,
        message:
            '${level.name} elevation: ${_projectUnitSettings.formatLength(elevation)}.',
      );
      return;
    }

    // Mac development fallback must remain editable when the native dylib is
    // unavailable; otherwise the UI accepts input but the scene can never move.
    final scene = _scene;
    if (scene == null) {
      return;
    }
    final nextScene = RenderSceneEditor.setLevelElevation(
      scene: scene,
      levelId: level.levelId,
      elevationMeters: elevation,
    );
    await _applySceneChange(
      nextScene,
      message:
          '${level.name} elevation: ${_projectUnitSettings.formatLength(elevation)}.',
      authoritative: true,
    );
  }

  Future<void> _setSelectedObjectLevelLock(
    RenderSceneObject object,
    bool locked,
  ) async {
    final scene = _scene;
    if (scene == null) {
      return;
    }
    final repository = _engineRepository;
    final elementId = object.elementId;
    if (_engineBackedMode &&
        repository != null &&
        elementId != null &&
        (object.kindKey == 'door' || object.kindKey == 'window')) {
      final result = await repository.setOpeningLevelLock(
        openingId: elementId,
        locked: locked,
      );
      await _applyEngineSceneResult(
        result,
        message: locked
            ? '${prettySceneKind(object.kind)} levelga lock qilindi.'
            : '${prettySceneKind(object.kind)} leveldan unlock qilindi.',
      );
      return;
    }
    if (_engineBackedMode && repository != null && object.kindKey == 'wall') {
      _updateViewportState(() {
        _editStatusMessage =
            'Wall level locking will be connected to the constraint Inspector in a later engine mode.';
      });
      return;
    }
    final nextScene = RenderSceneEditor.setElementLevelLock(
      scene: scene,
      object: object,
      locked: locked,
    );
    await _applySceneChange(
      nextScene,
      message: locked
          ? '${prettySceneKind(object.kind)} levelga lock qilindi.'
          : '${prettySceneKind(object.kind)} leveldan unlock qilindi.',
    );
  }

  Future<void> _showLevelManagerDialog() async {
    final scene = _scene;
    if (scene == null) return;
    await LevelManagerDialog.show(
      context: context,
      scene: scene,
      activeLevelId: _activeLevelId,
      commands: _authoringCommands,
      units: _projectUnitSettings,
      onSceneUpdated: (result, message) async {
        await _applyEngineSceneResult(result, message: message);
      },
      onSelectActiveLevel: (levelId) => _setActiveLevel(levelId),
    );
  }

  Future<void> _duplicateActiveLevelWithContents({int? sourceLevelId}) async {
    final scene = _scene;
    final levelId = sourceLevelId ?? _activeLevelId;
    if (scene == null || levelId == null) return;
    final srcLevel = scene.levelById(levelId);
    if (srcLevel == null) return;

    _updateViewportState(() => _isBusy = true);
    try {
      final result = await LevelQuickActions.duplicateLevelWithContents(
        scene: scene,
        sourceLevelId: levelId,
        authoringCommands: _authoringCommands,
      );
      if (result != null && result.scene != null) {
        final newLevel = result.scene!.levels.last;
        await _applyEngineSceneResult(
          result,
          message: '${srcLevel.name} nusxalandi va yangi qavat (${newLevel.name}) yaratildi.',
        );
        _setActiveLevel(newLevel.levelId);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Qavat nusxalashda xatolik: $e'),
            backgroundColor: Theme.of(context).colorScheme.error,
          ),
        );
      }
    } finally {
      if (mounted) _updateViewportState(() => _isBusy = false);
    }
  }

  Future<void> _copyActiveLevel() async {
    final scene = _scene;
    final levelId = _activeLevelId;
    if (scene == null || levelId == null) return;

    _clipboard.copyEntireLevel(levelId: levelId, scene: scene);

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Qavat nusxalandi: ${_clipboard.data?.summaryUz}'),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }
}
