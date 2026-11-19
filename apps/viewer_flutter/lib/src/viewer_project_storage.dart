// ignore_for_file: unused_element, unused_element_parameter

part of 'viewer_app.dart';

enum _WorkspaceExitChoice { save, discard }

extension _ViewerProjectStorage on _ViewerHomePageState {
  Future<void> _saveCurrentProject() async {
    await _saveProjectForExit();
  }

  Future<void> _exportIfc() async {
    if (_isBusy || !_engineBackedMode || _engineRepository == null) return;
    try {
      const typeGroup = XTypeGroup(
        label: 'IFC model',
        extensions: <String>['ifc'],
      );
      final location = await getSaveLocation(
        acceptedTypeGroups: <XTypeGroup>[typeGroup],
        suggestedName: 'project.ifc',
      );
      if (location == null || !mounted) return;
      _updateViewportState(() {
        _isBusy = true;
        _loadError = null;
        _statusMessage = 'Exporting IFC...';
      });
      await _projectPersistence.exportIfc(path: location.path);
      if (!mounted) return;
      _updateViewportState(() {
        _isBusy = false;
        _statusMessage = 'IFC exported: ${location.path}';
      });
    } catch (error) {
      if (!mounted) return;
      _updateViewportState(() {
        _isBusy = false;
        _loadError = error.toString();
        _statusMessage = 'IFC export failed.';
      });
    }
  }

  Future<void> _openMaterialManager() async {
    final selectedId = _viewportController.selectedElementId ??
        _viewportController.selectedElementIds.firstOrNull;
    final parsedId = selectedId != null ? int.tryParse(selectedId) : null;
    final selectedObj = parsedId != null ? _scene?.objectById(parsedId) : null;
    final pickedMaterial = await BimMaterialManagerDialog.show(
      context,
      selectedObjectId: selectedObj?.elementId,
      selectedObjectKind: selectedObj?.kind,
      selectedObjectName: selectedObj != null
          ? '${BimElementRegistry.standard.displayName(selectedObj.kindKey)} #${selectedObj.elementId}'
          : null,
      onApplyToElement: selectedObj?.elementId == null
          ? null
          : (material) async {
              final service = BimMaterialService(
                commands: _authoringCommands,
                registry: BimMaterialRegistry.instance,
                styleRegistry: _objectStyleRegistry,
              );
              final result = await service.applyMaterialToElement(
                elementId: selectedObj!.elementId!,
                material: material,
                currentScene: _scene,
              );
              await _applyEngineSceneResult(
                result,
                message: 'Material "${material.name}" obyektga qo‘llandi',
              );
            },
    );
    if (pickedMaterial != null && selectedObj == null && mounted) {
      _updateViewportState(() {
        _statusMessage =
            'Material "${pickedMaterial.name}" tanlandi. Obyektga qo‘llash uchun avval obyektni tanlang.';
      });
    }
  }

  Future<void> _showProjectUnitsDialog() async {
    if (_isBusy || !_engineBackedMode || _engineRepository == null) return;
    try {
      final current = await _projectPersistence.getUnitSettings();
      if (!mounted) return;
      var system = (current['system'] as String?) ?? 'metric';
      var length = (current['length'] as String?) ?? 'meter';
      final saved = await showDialog<bool>(
        context: context,
        builder: (context) => StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: const Text('Project units'),
            content: SizedBox(
              width: 360,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  DropdownButtonFormField<String>(
                    initialValue: system,
                    decoration: const InputDecoration(labelText: 'System'),
                    items: const <DropdownMenuItem<String>>[
                      DropdownMenuItem(value: 'metric', child: Text('Metric')),
                      DropdownMenuItem(
                          value: 'imperial', child: Text('Imperial')),
                    ],
                    onChanged: (value) {
                      if (value != null) setDialogState(() => system = value);
                    },
                  ),
                  const SizedBox(height: 16),
                  DropdownButtonFormField<String>(
                    initialValue: length,
                    decoration: const InputDecoration(labelText: 'Length'),
                    items: const <DropdownMenuItem<String>>[
                      DropdownMenuItem(
                          value: 'millimeter', child: Text('Millimeter')),
                      DropdownMenuItem(
                          value: 'centimeter', child: Text('Centimeter')),
                      DropdownMenuItem(value: 'meter', child: Text('Meter')),
                      DropdownMenuItem(value: 'inch', child: Text('Inch')),
                      DropdownMenuItem(value: 'foot', child: Text('Foot')),
                    ],
                    onChanged: (value) {
                      if (value != null) setDialogState(() => length = value);
                    },
                  ),
                ],
              ),
            ),
            actions: <Widget>[
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('Apply'),
              ),
            ],
          ),
        ),
      );
      if (saved != true || !mounted) return;
      await _projectPersistence.setUnitSettings(
        system: system,
        length: length,
        angle: 'degrees',
      );
      final result = await _sceneViews.refresh();
      await _applyLoadResult(
        result,
        sourceLabel: 'Project units',
        preserveViewport: true,
      );
      _updateViewportState(() {
        _projectHasChanges = true;
        _statusMessage = 'Project units: ${_projectUnitSettings.lengthSymbol}';
      });
    } catch (error) {
      if (!mounted) return;
      _updateViewportState(() {
        _loadError = error.toString();
        _statusMessage = 'Project units could not be updated.';
      });
    }
  }

  Future<bool> _saveProjectForExit() async {
    final repository = _engineRepository;
    if (!_engineBackedMode || repository == null || _isBusy) {
      _updateViewportState(() {
        _statusMessage = 'Saving requires a native engine session.';
      });
      return false;
    }
    _updateViewportState(() {
      _isBusy = true;
      _loadError = null;
      _statusMessage = 'Saving project...';
    });
    try {
      final file = await _projectPersistence.saveToDefaultLocation();
      try {
        await _recoveryStore.deleteForProject(_currentProjectName);
      } catch (_) {
        // Explicit save is already durable; recovery cleanup is best-effort.
      }
      if (!mounted) return false;
      _updateViewportState(() {
        _isBusy = false;
        _projectHasChanges = false;
        _statusMessage = 'Saved: ${file.path}';
      });
      return true;
    } catch (error) {
      if (!mounted) return false;
      _updateViewportState(() {
        _isBusy = false;
        _loadError = error.toString();
        _statusMessage = 'Project save failed.';
      });
      return false;
    }
  }

  Future<void> _requestReturnToStart() async {
    final returnToStart = widget.onReturnToStart;
    if (returnToStart == null || !mounted || _isBusy) {
      return;
    }
    if (_scene == null) {
      await returnToStart();
      return;
    }

    if (!_projectHasChanges) {
      await _saveStartScreenProjectPreview();
      try {
        await _recoveryStore.deleteForProject(_currentProjectName);
      } catch (_) {}
      await returnToStart();
      return;
    }

    final choice = await showDialog<_WorkspaceExitChoice>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: const Text('Close project?'),
        content: const Text(
          'Save the open project before leaving ${ArvelaBrand.name}?',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(
              _WorkspaceExitChoice.discard,
            ),
            child: const Text("Don't save"),
          ),
          FilledButton(
            onPressed: _engineBackedMode
                ? () => Navigator.of(context).pop(
                      _WorkspaceExitChoice.save,
                    )
                : null,
            child: const Text('Save'),
          ),
        ],
      ),
    );

    if (!mounted || choice == null) return;
    if (choice == _WorkspaceExitChoice.save) {
      final saved = await _saveProjectForExit();
      if (!saved || !mounted) return;
    }
    if (choice == _WorkspaceExitChoice.discard) {
      try {
        await _recoveryStore.deleteForProject(_currentProjectName);
      } catch (_) {}
    }
    await _saveStartScreenProjectPreview();
    await returnToStart();
  }

  /// Captures the last visible workspace view for the matching template card.
  ///
  /// The live Android renderer remains untouched. The boundary is captured at
  /// a small target size and persisted as an optional image cache, so the next
  /// start-screen build only decodes one small bitmap per card instead of
  /// reopening a project or rendering a full model.
  Future<void> _saveStartScreenProjectPreview() async {
    final repository = widget.projectPreviewRepository;
    final projectKey = widget.projectPreviewKey?.trim();
    final scene = _scene;
    if (repository == null ||
        projectKey == null ||
        projectKey.isEmpty ||
        scene == null) {
      return;
    }

    _updateViewportState(() => _isCapturingProjectPreview = true);
    try {
      await WidgetsBinding.instance.endOfFrame;
      List<int>? imageBytes;
      final renderObject =
          _projectPreviewBoundaryKey.currentContext?.findRenderObject();
      if (renderObject is RenderRepaintBoundary && renderObject.hasSize) {
        final viewportWidth = renderObject.size.width;
        if (viewportWidth > 1.0) {
          final pixelRatio =
              (640.0 / viewportWidth).clamp(0.25, 1.0).toDouble();
          try {
            final image = await renderObject.toImage(pixelRatio: pixelRatio);
            try {
              if (await _previewImageHasContent(image)) {
                final byteData = await image.toByteData(
                  format: ui.ImageByteFormat.png,
                );
                imageBytes = byteData?.buffer.asUint8List();
              }
            } finally {
              image.dispose();
            }
          } catch (_) {
            // PlatformView capture is not available on every Android
            // composition mode. The semantic renderer below is the safe
            // fallback and still uses the last tab's camera/view state.
          }
        }
      }

      imageBytes ??= await _renderSemanticStartScreenPreview(scene);
      final bytes = imageBytes;
      if (bytes == null || bytes.isEmpty) return;

      final tab = _viewWorkspace.activeTab;
      final tabLabel = tab?.label.trim();
      final label = tabLabel == null || tabLabel.isEmpty
          ? _projectionMode.modeLabel
          : tabLabel;
      await repository.save(
        projectKey,
        StartScreenProjectPreview(
          imageBytes: bytes,
          viewLabel: label,
          capturedAt: DateTime.now().toUtc(),
          viewId: tab?.id,
          viewKind: tab?.kind.name,
          viewLevelId: tab?.levelId,
          viewProjectionMode: tab?.projectionMode?.name,
        ),
      );
    } catch (_) {
      // Preview capture is an optional UX cache. Closing a project must never
      // fail because PlatformView or bitmap capture is unavailable.
    } finally {
      _updateViewportState(() => _isCapturingProjectPreview = false);
    }
  }

  Future<bool> _previewImageHasContent(ui.Image image) async {
    final rgba = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (rgba == null || image.width <= 0 || image.height <= 0) return false;
    final pixelCount = image.width * image.height;
    final stride = math.max(1, pixelCount ~/ 1024);
    final firstRed = rgba.getUint8(0);
    final firstGreen = rgba.getUint8(1);
    final firstBlue = rgba.getUint8(2);
    var samples = 0;
    var opaque = 0;
    var varied = 0;
    for (var pixel = 0; pixel < pixelCount; pixel += stride) {
      final offset = pixel * 4;
      if (offset + 3 >= rgba.lengthInBytes) break;
      final red = rgba.getUint8(offset);
      final green = rgba.getUint8(offset + 1);
      final blue = rgba.getUint8(offset + 2);
      final alpha = rgba.getUint8(offset + 3);
      samples += 1;
      if (alpha > 20) opaque += 1;
      if ((red - firstRed).abs() +
              (green - firstGreen).abs() +
              (blue - firstBlue).abs() >
          12) {
        varied += 1;
      }
    }
    return samples > 0 &&
        opaque / samples >= 0.8 &&
        varied >= math.max(3, samples ~/ 200);
  }

  Future<List<int>?> _renderSemanticStartScreenPreview(
    RenderScene scene,
  ) async {
    final viewportScene = _sceneForViewport(scene);
    if (viewportScene.objects.isEmpty) return null;
    const width = 640;
    const height = 360;
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    final painter = FallbackRenderScenePainter(
      scene: viewportScene,
      visibleKinds: _visibleKinds,
      selectedElementIds: const <String>{},
      activeElementId: null,
      selectedLevelId: null,
      highlightedElementId: null,
      projectionMode: _projectionMode,
      interactionMode: RenderSceneInteractionMode.select,
      orbitProjectionStyle: _orbitProjectionStyle,
      displayStyle: _displayStyle,
      viewportTheme: widget.viewportTheme,
      camera: _viewportController.camera,
      planCamera: _viewportController.planCamera,
      draftWallStart: null,
      draftWallEnd: null,
      draftOpening: null,
      draftSurface: null,
      draftWallThicknessMeters:
          _ViewerHomePageState._defaultWallThicknessMeters,
      draftWallHeightMeters: _ViewerHomePageState._defaultWallHeightMeters,
      showObjectLabels: false,
      showReferenceGrid: false,
      units: _projectUnitSettings,
    );
    painter.paint(canvas, const Size(640.0, 360.0));
    final image = await recorder.endRecording().toImage(width, height);
    try {
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      return byteData?.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  }

  void _scheduleRecoveryAutosave() {
    _recoveryAutosaveTimer?.cancel();
    if (!_projectHasChanges || !_engineBackedMode) return;
    _recoveryAutosaveTimer = Timer(const Duration(seconds: 2), () {
      unawaited(_writeRecoveryAutosave());
    });
  }

  Future<void> _writeRecoveryAutosave({bool ignoreBusy = false}) async {
    if (!_projectHasChanges || !_engineBackedMode || _recoveryWriteInFlight) {
      return;
    }
    if (_isBusy && !ignoreBusy) {
      _scheduleRecoveryAutosave();
      return;
    }
    final repository = _engineRepository;
    if (repository == null) return;
    _recoveryWriteInFlight = true;
    try {
      final json = await repository.snapshotProjectJson();
      await _recoveryStore.write(
        projectName: _currentProjectName,
        json: json,
      );
    } catch (_) {
      // Recovery must never interrupt authoring or explicit saving.
    } finally {
      _recoveryWriteInFlight = false;
    }
  }

  Future<void> _refreshHistoryState() async {
    final repository = _engineRepository;
    if (!_engineBackedMode || repository == null) {
      _updateViewportState(() {
        _canUndo = false;
        _canRedo = false;
      });
      return;
    }
    try {
      final counts = await repository.historyCounts();
      if (!mounted) return;
      _updateViewportState(() {
        _canUndo = counts.undoCount > 0;
        _canRedo = counts.redoCount > 0;
      });
    } catch (_) {
      if (mounted) {
        _updateViewportState(() {
          _canUndo = false;
          _canRedo = false;
        });
      }
    }
  }

  Future<void> _undoProject() async {
    final repository = _engineRepository;
    if (!_engineBackedMode || repository == null || _isBusy || !_canUndo) {
      return;
    }
    _updateViewportState(() {
      _isBusy = true;
      _statusMessage = 'Undoing...';
      _loadError = null;
    });
    try {
      final result = await repository.undo();
      await _applyLoadResult(result, sourceLabel: 'Undo');
      _updateViewportState(() {
        _projectHasChanges = true;
        _statusMessage = 'Undo applied.';
      });
      _scheduleRecoveryAutosave();
    } catch (error) {
      if (!mounted) return;
      _updateViewportState(() {
        _isBusy = false;
        _loadError = error.toString();
        _statusMessage = 'Undo failed.';
      });
      await _refreshHistoryState();
    }
  }

  Future<void> _redoProject() async {
    final repository = _engineRepository;
    if (!_engineBackedMode || repository == null || _isBusy || !_canRedo) {
      return;
    }
    _updateViewportState(() {
      _isBusy = true;
      _statusMessage = 'Redoing...';
      _loadError = null;
    });
    try {
      final result = await repository.redo();
      await _applyLoadResult(result, sourceLabel: 'Redo');
      _updateViewportState(() {
        _projectHasChanges = true;
        _statusMessage = 'Redo applied.';
      });
      _scheduleRecoveryAutosave();
    } catch (error) {
      if (!mounted) return;
      _updateViewportState(() {
        _isBusy = false;
        _loadError = error.toString();
        _statusMessage = 'Redo failed.';
      });
      await _refreshHistoryState();
    }
  }

  Future<void> _openDocumentationWorkspace() async {
    final scene = _scene;
    if (scene == null || !mounted) return;
    final composedSheet = _sheetWorkspace.activeSheet;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (context) => DocumentationWorkspacePage(
          scene: _sheetSourceScene ?? scene,
          activeLevelId: _activeLevelId,
          initialProjectName: ArvelaBrand.projectName,
          composedSheet: composedSheet,
          composedScenes: Map<String, RenderScene>.unmodifiable(
            _sheetViewScenes,
          ),
        ),
      ),
    );
  }
}
