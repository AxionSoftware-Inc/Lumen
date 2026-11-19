part of 'viewer_app.dart';

extension _ViewerViewportMoveHandlers on _ViewerHomePageState {
  RenderScenePoint _levelDraftPoint({
    required RenderScenePoint rawPoint,
    required RenderScenePoint? referenceStart,
  }) {
    final pt = _draftLinePoint(
      rawPoint: rawPoint,
      referenceStart: referenceStart,
    );
    final scene = _scene;
    // Snap Z to 0.10m increments (or exact standard height offsets from nearest level)
    var z = (pt.z * 10).round() / 10.0;
    if (scene != null) {
      for (final lvl in scene.levels) {
        final expectedAbove = lvl.elevationMeters + lvl.defaultWallHeightMeters;
        if ((pt.z - expectedAbove).abs() <= 0.25) {
          z = (expectedAbove * 100).round() / 100.0;
          break;
        }
      }
    }
    // If drafting already started, keep the level line strictly horizontal with start.z
    if (referenceStart != null) {
      z = referenceStart.z;
    }
    return RenderScenePoint(x: pt.x, y: pt.y, z: z);
  }

  Future<void> _handleAddLevelTap(RenderScenePoint? modelPoint) async {
    if (!_projectionMode.isElevation) {
      _updateViewportState(() {
        _editStatusMessage = 'Fasad ko\'rinishiga o\'tilmoqda...';
      });
      await _setProjectionMode(kDefaultElevationProjectionMode);
      return;
    }

    if (modelPoint == null) {
      _updateViewportState(() {
        _editStatusMessage = 'Tap the elevation view to place a level line.';
      });
      return;
    }

    final snappedPoint = _levelDraftPoint(
      rawPoint: modelPoint,
      referenceStart: _levelTool.start,
    );

    if (!_levelTool.hasDraft) {
      _levelTool.begin(snappedPoint);
      _updateViewportState(() {
        _editStatusMessage =
            'Level elevation set at ${_projectUnitSettings.formatLength(snappedPoint.z)}. Tap again to define line length.';
      });
      _viewportController.setWallDraft(snappedPoint, snappedPoint);
      return;
    }

    _levelTool.preview(snappedPoint);
    _updateViewportState(() {
      _editStatusMessage =
          'Level line ready at ${_projectUnitSettings.formatLength(_levelTool.start!.z)}. Creating level...';
    });
    _viewportController.setWallDraft(_levelTool.start, snappedPoint);
    await _commitLevelDraft();
  }


  Future<void> _commitLevelDraft() async {
    final scene = _scene;
    final start = _levelTool.start;
    final end = _levelTool.end;
    if (scene == null || start == null || end == null) {
      return;
    }

    final elevation = start.z;
    final repository = _engineRepository;
    if (_engineBackedMode && repository != null) {
      final result = await _authoringCommands.createLevel(
        name: 'Level ${scene.levels.length + 1}',
        elevationMeters: elevation,
        defaultWallHeightMeters: _activeLevelDefaultWallHeight(scene),
      );
      await _applyEngineSceneResult(
        result,
        message:
            'Level created at ${_projectUnitSettings.formatLength(elevation)}.',
      );
      await _clearDraft();
      return;
    }
    final nextIndex = scene.levels.length + 1;
    final nextScene = RenderSceneEditor.createLevel(
      scene: scene,
      name: 'Level $nextIndex',
      elevationMeters: elevation,
      defaultWallHeightMeters: _activeLevelDefaultWallHeight(scene),
    );
    await _applySceneChange(
      nextScene,
      message:
          'Level created at ${_projectUnitSettings.formatLength(elevation)}.',
    );
    await _clearDraft();
  }


  Future<void> _handleMoveWallTap(
    RenderScene scene,
    RenderSceneObject? tappedObject,
    RenderScenePoint? modelPoint,
  ) async {
    final selected = _selectedObject(scene);
    final wall = tappedObject?.kindKey == 'wall'
        ? tappedObject
        : (selected?.kindKey == 'wall' ? selected : null);
    if (wall == null) {
      _updateViewportState(() {
        _editStatusMessage = 'Select a wall before moving it.';
      });
      return;
    }
    if (_draftMoveTarget?.elementId != wall.elementId) {
      // Selection is visual state; it must not delay the first move sample on
      // a tablet. The draft is initialized below before the Inspector update
      // is allowed to rebuild the scene.
      unawaited(_selectObject(wall));
    }
    if (_moveAnchorPoint == null) {
      final start = RenderSceneEditor.wallStartPoint(wall);
      final end = RenderSceneEditor.wallEndPoint(wall);
      final anchor = modelPoint ?? RenderSceneEditor.wallCenterPoint(wall);
      if (start == null || end == null || anchor == null) {
        return;
      }
      final arcGeometry = RenderSceneEditor.wallArcGeometry(wall);
      final midpoint = arcGeometry == null
          ? RenderSceneEditor.wallMidpointPoint(wall)
          : arcGeometry.points[arcGeometry.points.length ~/ 2];
      final startDistance = anchor.distanceTo(start);
      final endDistance = anchor.distanceTo(end);
      final midpointDistance = midpoint?.distanceTo(anchor) ?? double.infinity;
      var moveMode = WallMoveMode.translate;
      final wallLength = start.distanceTo(end);
      // Dedicated corner handle hit radius for tablet touch. Keep it compact
      // (at most 35 cm or 18% of wall length) so touching the wall reliably
      // triggers rigid wall translation (preserving 90-degree orthogonal corners),
      // rather than accidentally grabbing an endpoint handle.
      final handleTolerance = math.min(
        0.35,
        math.max(0.20, wallLength * 0.18),
      );
      if (midpoint != null &&
          midpointDistance <= handleTolerance &&
          midpointDistance <= startDistance &&
          midpointDistance <= endDistance) {
        moveMode = WallMoveMode.arcControl;
      } else if (startDistance <= handleTolerance &&
          startDistance <= endDistance) {
        moveMode = WallMoveMode.startHandle;
      } else if (endDistance <= handleTolerance &&
          endDistance < startDistance) {
        moveMode = WallMoveMode.endHandle;
      }
      _updateViewportState(() {
        _draftMoveTarget = wall;
        _moveAnchorPoint = moveMode == WallMoveMode.translate
            ? anchor
            : moveMode == WallMoveMode.arcControl
                ? midpoint
                : (moveMode == WallMoveMode.startHandle ? start : end);
        _moveWallOriginalStart = start;
        _moveWallOriginalEnd = end;
        _wallMoveMode = moveMode;
        _draftWallArcGeometry = arcGeometry;
        _draftWallStart = arcGeometry == null ? start : null;
        _draftWallEnd = arcGeometry == null ? end : null;
        _editStatusMessage = moveMode == WallMoveMode.translate
            ? 'Wall move preview started. Drag the wall.'
            : moveMode == WallMoveMode.arcControl
                ? 'Arc radius preview started. Drag the midpoint handle.'
                : 'Wall endpoint preview started. Drag the endpoint.';
      });
      if (arcGeometry != null && midpoint != null) {
        _viewportController.setWallArcDraft(
          RenderSceneWallArcDraft(
            start: arcGeometry.start,
            end: arcGeometry.end,
            control: midpoint,
            center: arcGeometry.center,
            points: arcGeometry.points,
          ),
        );
      } else {
        _viewportController.setWallDraft(start, end);
      }
      return;
    }

    if (_draftCanConfirm) {
      await _confirmDraft();
    }
  }

  void _handleMoveElementStart(
    RenderScene scene,
    RenderSceneObject element,
    RenderScenePoint? modelPoint,
  ) {
    final elementId = element.elementId;
    final anchor = modelPoint ?? element.bounds.center;
    if (elementId == null) return;
    unawaited(_selectObject(element));
    _updateViewportState(() {
      _draftMoveTarget = element;
      _moveAnchorPoint = anchor;
      _draftMoveElementPoint = anchor;
      _editStatusMessage =
          'Drag the selected ${prettySceneKind(element.kind)} and release to place it.';
    });
    _viewportController.setObjectMoveDraft(
      RenderSceneObjectMoveDraft(
        object: element,
        delta: RenderScenePoint.zero(),
      ),
    );
  }

  void _handleMoveLevelStart(
    RenderScene scene,
    RenderScenePoint? modelPoint, {
    RenderSceneLevel? pickedLevel,
  }) {
    if (!_projectionMode.isElevation) {
      _updateViewportState(() {
        _editStatusMessage = 'Move level works only in an elevation view.';
      });
      return;
    }
    final level = pickedLevel ??
        _pickLevelAtElevation(scene, modelPoint) ??
        _activeLevel(scene);
    if (level == null || modelPoint == null) {
      return;
    }
    if (pickedLevel == null &&
        (modelPoint.z - level.elevationMeters).abs() > 0.8) {
      _updateViewportState(() {
        _editStatusMessage =
            'Level line yaqinidan ushlab suring. Active level: ${level.name}.';
      });
      return;
    }
    final preview =
        _levelDraftEndpointsForElevation(scene, level.elevationMeters);
    _updateViewportState(() {
      _draftMoveLevelId = level.levelId;
      _moveLevelOriginalElevation = level.elevationMeters;
      _moveAnchorPoint = modelPoint;
      _draftWallStart = preview.$1;
      _draftWallEnd = preview.$2;
      _editStatusMessage =
          '${level.name} move preview started (${_projectUnitSettings.formatLength(level.elevationMeters)}).';
    });
    _viewportController.setWallDraft(preview.$1, preview.$2);
  }

  (RenderScenePoint, RenderScenePoint) _levelDraftEndpointsForElevation(
    RenderScene scene,
    double elevation,
  ) {
    final bounds = scene.bounds;
    final descriptor = _projectionMode.planarDescriptor;
    if (descriptor == null || !descriptor.isElevation) {
      return (
        RenderScenePoint(
            x: bounds.min.x - 1.0, y: bounds.center.y, z: elevation),
        RenderScenePoint(
            x: bounds.max.x + 1.0, y: bounds.center.y, z: elevation),
      );
    }
    final horizontalMin =
        descriptor.minAxis(bounds, descriptor.horizontalAxis) - 1.0;
    final horizontalMax =
        descriptor.maxAxis(bounds, descriptor.horizontalAxis) + 1.0;
    return (
      descriptor.pointOnPlane(
        bounds: bounds,
        horizontalValue: horizontalMin,
        verticalValue: elevation,
      ),
      descriptor.pointOnPlane(
        bounds: bounds,
        horizontalValue: horizontalMax,
        verticalValue: elevation,
      ),
    );
  }

}
