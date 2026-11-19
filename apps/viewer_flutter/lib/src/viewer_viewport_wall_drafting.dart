part of 'viewer_app.dart';

extension _ViewerViewportWallDrafting on _ViewerHomePageState {
  Future<void> _handleAddWallTap(RenderScenePoint? modelPoint) async {
    if (modelPoint == null) {
      _updateViewportState(() {
        _editStatusMessage = 'Tap the 2D plan to place wall endpoints.';
      });
      return;
    }

    final snappedPoint = _wallDraftPoint(
      rawPoint: modelPoint,
      referenceStart: _wallTool.drawMode == WallDrawMode.arc
          ? (_wallTool.arcEnd ?? _wallTool.arcStart)
          : _wallTool.start,
    );

    if (_wallTool.drawMode == WallDrawMode.arc) {
      await _handleAddWallArcTap(snappedPoint);
      return;
    }

    if (!_wallTool.hasStart) {
      _wallTool.begin(snappedPoint);
      _updateViewportState(() {
        _editStatusMessage = _wallTool.drawMode == WallDrawMode.rectangle
            ? 'First rectangle corner set. Tap the opposite corner.'
            : 'Wall start set. Tap again for the end point. Ortho/snap is active.';
      });
      _viewportController.setWallDraft(snappedPoint, snappedPoint);
      return;
    }

    _wallTool.preview(snappedPoint);
    if (_wallTool.drawMode == WallDrawMode.rectangle) {
      _updateViewportState(() {
        _editStatusMessage = 'Rectangle ready. Creating four wall segments...';
      });
      _viewportController.setWallDraft(_wallTool.start, snappedPoint);
      await _commitWallRectangle();
      return;
    }
    _updateViewportState(() {
      _editStatusMessage =
          'Wall segment: ${_projectUnitSettings.formatLength(_wallTool.start!.distanceTo(snappedPoint))}. Creating...';
    });
    _viewportController.setWallDraft(_wallTool.start, snappedPoint);
    await _commitWallDraft(autoContinue: true);
  }

  Future<void> _handleAddWallArcTap(RenderScenePoint point) async {
    if (!_wallTool.hasArcFirstPoint) {
      _wallTool.beginArcFirst(point);
      _syncWallArcDraft();
      _updateViewportState(() {
        _editStatusMessage =
            'First point set. Tap the second point of the curved wall.';
      });
      return;
    }
    if (!_wallTool.hasArcSecondPoint) {
      _wallTool.setArcSecond(point);
      _syncWallArcDraft();
      _updateViewportState(() {
        _editStatusMessage =
            'Second point set. Midpoint handle is ready; drag it to set the radius.';
      });
      return;
    }

    _wallTool.beginArcControlAdjustment(point);
    _syncWallArcDraft();
    await _commitWallArc();
  }

  void _syncWallArcDraft() {
    final start = _wallTool.arcStart;
    if (start == null) {
      _viewportController.setWallArcDraft(null);
      return;
    }
    final end = _wallTool.arcEnd;
    final control = _wallTool.arcControl;
    final geometry = end == null || control == null
        ? null
        : WallAuthoringGeometry.arcFromThreePoints(
            first: start,
            second: end,
            bend: control,
          );
    _viewportController.setWallArcDraft(
      RenderSceneWallArcDraft(
        start: start,
        end: end,
        control: control,
        center: geometry?.center,
        points: geometry?.points ??
            <RenderScenePoint>[
              start,
              if (end != null) end,
              if (control != null) control
            ],
      ),
    );
  }


  Future<void> _commitWallDraft({required bool autoContinue}) async {
    final start = _wallTool.start;
    final end = _wallTool.end;
    if (start == null || end == null) {
      return;
    }

    // Advance the authoring cursor before awaiting the engine. This makes the
    // next finger gesture independent of native commit latency and preserves
    // the exact endpoint that the user just released.
    if (autoContinue) {
      _wallTool.continueFrom(end);
      if (mounted) {
        _updateViewportState(() {
          _editStatusMessage =
              'Wall draft ready. Continue from the last endpoint.';
        });
      }
      _viewportController.setWallDraft(end, end);
    }

    final queued = _wallCommitTail.then<void>((_) async {
      try {
        await _commitWallSegment(start, end);
      } catch (error) {
        if (mounted) {
          _updateViewportState(() {
            _editStatusMessage = 'Wall mutation failed: $error';
          });
        }
      }
    });
    _wallCommitTail = queued;
    await queued;
  }

  Future<void> _commitWallRectangle() async {
    final start = _wallTool.start;
    final end = _wallTool.end;
    if (start == null || end == null) return;

    final corners = WallAuthoringGeometry.rectangleCorners(start, end);
    if (corners == null) {
      _updateViewportState(() {
        _editStatusMessage = 'Rectangle needs two corners with area.';
      });
      return;
    }

    final wallTypeId = _wallTool.wallTypeId;

    // Rectangle is one authoring gesture but four ordinary wall mutations.
    // Queue the group behind any earlier wall commits so scene snapshots
    // remain ordered, while clearing only the transient draft immediately.
    _wallTool.clearDraft();
    _viewportController.clearDraft();
    final queued = _wallCommitTail.then<void>((_) async {
      for (var index = 0; index < corners.length; index++) {
        final nextIndex = (index + 1) % corners.length;
        try {
          await _commitWallSegment(
            corners[index],
            corners[nextIndex],
            wallTypeId: wallTypeId,
          );
        } catch (error) {
          if (mounted) {
            _updateViewportState(() {
              _editStatusMessage = 'Rectangle wall mutation failed: $error';
            });
          }
          break;
        }
      }
    });
    _wallCommitTail = queued;
    await queued;
    if (mounted) {
      _updateViewportState(() {
        _editStatusMessage = 'Rectangle walls created.';
      });
    }
  }

  Future<void> _commitWallArc() async {
    final start = _wallTool.arcStart;
    final end = _wallTool.arcEnd;
    final control = _wallTool.arcControl;
    if (start == null || end == null || control == null) return;

    final geometry = WallAuthoringGeometry.arcFromThreePoints(
      first: start,
      second: end,
      bend: control,
    );
    if (geometry == null) {
      _updateViewportState(() {
        _editStatusMessage =
            'Arc needs a radius of at least 0.25 m and a visible bend.';
      });
      return;
    }

    final scene = _scene;
    if (scene == null) return;
    final activeLevelId = _activeLevel(scene)?.levelId;
    if (activeLevelId == null) {
      _updateViewportState(() {
        _editStatusMessage = 'Select a Base Level before drawing a wall.';
      });
      return;
    }
    final topLevel = _nextHigherLevel(scene, activeLevelId);
    final wallTypeId = _wallTool.wallTypeId;
    _wallTool.clearDraft(preserveChainEndpoint: true);
    _viewportController.clearDraft();
    final queued = _wallCommitTail.then<void>((_) async {
      try {
        final mutation = SceneMutationService(
          wallAuthoringGateway: _engineBackedMode ? _engineRepository : null,
        );
        var outcome = await mutation.createCurvedWall(
          CreateCurvedWallRequest(
            scene: scene,
            geometry: geometry,
            baseLevelId: activeLevelId,
            topLevelId: topLevel?.levelId ?? 0,
            heightMeters: _activeLevelDefaultWallHeight(scene),
            thicknessMeters: _ViewerHomePageState._defaultWallThicknessMeters,
          ),
        );
        for (final entry in outcome.trace) {
          _traceAndroidMutation(entry);
        }
        if (!outcome.success || outcome.scene == null) {
          throw StateError(
              outcome.error ?? 'Curved wall could not be created.');
        }
        if (wallTypeId != 0 && outcome.createdElementId != null) {
          final typedScene = await _authoringCommands.setWallType(
            wallId: outcome.createdElementId!,
            wallTypeId: wallTypeId,
          );
          outcome = SceneMutationOutcome(
            scene: typedScene.scene,
            createdElementId: outcome.createdElementId,
            success: typedScene.scene != null,
            trace: outcome.trace,
            error:
                typedScene.errors.isEmpty ? null : typedScene.errors.join(' '),
          );
          if (!outcome.success || outcome.scene == null) {
            throw StateError(
                outcome.error ?? 'Curved wall type could not be applied.');
          }
        }
        await _applySceneChange(
          outcome.scene!,
          message: topLevel == null
              ? 'One curved wall created.'
              : 'One curved wall created and constrained to ${topLevel.name}.',
          authoritative: true,
        );
        if (outcome.createdElementId != null) {
          await _viewportController
              .selectElement(outcome.createdElementId.toString());
          await _viewportController
              .highlightElement(outcome.createdElementId.toString());
        }
      } catch (error) {
        if (mounted) {
          _updateViewportState(() {
            _editStatusMessage = 'Curved wall mutation failed: $error';
          });
        }
      }
    });
    _wallCommitTail = queued;
    await queued;
    if (mounted) {
      _wallTool.continueFrom(end);
      if (_wallTool.drawMode == WallDrawMode.arc) {
        _syncWallArcDraft();
      } else {
        _viewportController.setWallDraft(end, end);
      }
      _updateViewportState(() {
        _editStatusMessage =
            'One smooth curved wall created. Tap Straight to continue.';
      });
    }
  }

  Future<void> _commitWallSegment(
    RenderScenePoint start,
    RenderScenePoint end, {
    int? wallTypeId,
  }) async {
    final scene = _scene;
    if (scene == null) {
      return;
    }

    final length = start.distanceTo(end);
    if (length < 0.1) {
      if (mounted) {
        _updateViewportState(() {
          _editStatusMessage = 'Wall is too short.';
        });
      }
      return;
    }

    final activeLevelId = _activeLevel(scene)?.levelId;
    final baseElevation = _activeLevelElevation(scene);
    final wallHeight = _activeLevelDefaultWallHeight(scene);
    final topLevel =
        activeLevelId == null ? null : _nextHigherLevel(scene, activeLevelId);
    _traceAndroidMutation(
      'wall commit: start=${start.x.toStringAsFixed(2)},${start.y.toStringAsFixed(2)} '
      'end=${end.x.toStringAsFixed(2)},${end.y.toStringAsFixed(2)} '
      'base=$activeLevelId top=${topLevel?.levelId} sceneWalls=${scene.kindCounts['wall'] ?? 0}',
    );
    if (activeLevelId == null) {
      if (mounted) {
        _updateViewportState(() {
          _editStatusMessage = 'Select a Base Level before drawing a wall.';
        });
      }
      return;
    }
    final mutation = SceneMutationService(
      wallAuthoringGateway: _engineBackedMode ? _engineRepository : null,
    );
    var outcome = await mutation.createWall(
      CreateWallRequest(
        scene: scene,
        start: RenderScenePoint(x: start.x, y: start.y, z: baseElevation),
        end: RenderScenePoint(x: end.x, y: end.y, z: baseElevation),
        baseLevelId: activeLevelId,
        topLevelId: topLevel?.levelId ?? 0,
        heightMeters: wallHeight,
        thicknessMeters: _ViewerHomePageState._defaultWallThicknessMeters,
      ),
    );
    for (final entry in outcome.trace) {
      _traceAndroidMutation(entry);
    }
    if (!outcome.success || outcome.scene == null) {
      if (mounted) {
        _updateViewportState(() {
          _editStatusMessage = outcome.error ?? 'Wall could not be created.';
        });
      }
      return;
    }
    final selectedWallTypeId = wallTypeId ?? _wallTool.wallTypeId;
    if (selectedWallTypeId != 0 && outcome.createdElementId != null) {
      final typedScene = await _authoringCommands.setWallType(
        wallId: outcome.createdElementId!,
        wallTypeId: selectedWallTypeId,
      );
      outcome = SceneMutationOutcome(
        scene: typedScene.scene,
        createdElementId: outcome.createdElementId,
        success: typedScene.scene != null,
        trace: <String>[
          ...outcome.trace,
          'wall type applied=$selectedWallTypeId'
        ],
        error: typedScene.errors.isEmpty ? null : typedScene.errors.join(' '),
      );
      if (!outcome.success || outcome.scene == null) {
        if (mounted) {
          _updateViewportState(() {
            _editStatusMessage =
                outcome.error ?? 'Wall type could not be applied.';
          });
        }
        return;
      }
    }
    await _applySceneChange(
      outcome.scene!,
      message: topLevel == null
          ? 'Wall created with the active level height.'
          : 'Wall created and constrained to ${topLevel.name}.',
      authoritative: true,
    );
    if (outcome.createdElementId != null) {
      await _viewportController
          .selectElement(outcome.createdElementId.toString());
      await _viewportController
          .highlightElement(outcome.createdElementId.toString());
    }
  }

}
