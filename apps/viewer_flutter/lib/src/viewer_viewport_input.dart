part of 'viewer_app.dart';

/// Pointer routing and wall/stair/level creation.
extension _ViewerViewportInput on _ViewerHomePageState {
  Future<void> _handleSceneTap(RenderSceneTapDetails details) async {
    final scene = _scene;
    final tappedObject = details.pickedObject;
    final pickedLevel = details.pickedLevel;
    final modelPoint = details.modelPoint;

    if (scene == null) {
      return;
    }

    switch (_interactionMode) {
      case RenderSceneInteractionMode.select:
        if (pickedLevel != null && _projectionMode.isElevation) {
          await _selectLevel(pickedLevel);
          return;
        }
        if (tappedObject != null) {
          final tappedId = tappedObject.elementId?.toString();
          // Modifier selection is already resolved by ViewportInteractionController.
          // A Ctrl-click may have removed this object, so never re-add it here.
          if (tappedId != null &&
              !_viewportController.selectedElementIds.contains(tappedId)) {
            if (_viewportController.selectedElementIds.isEmpty) {
              await _clearSelection();
            } else {
              _updateViewportState(() {
                _statusMessage =
                    '${_viewportController.selectedElementIds.length} objects selected';
              });
            }
            return;
          }
          if (_projectionMode.isElevation && tappedObject.levelId != null) {
            await _setActiveLevel(tappedObject.levelId);
            _updateViewportState(() {
              _editStatusMessage =
                  '${prettySceneKind(tappedObject.kind)} leveli active qilindi.';
              _statusMessage = _editStatusMessage;
            });
          }
          await _selectObject(tappedObject);
          return;
        }
        if (_projectionMode.isElevation) {
          final pickedLevel = _pickLevelAtElevation(scene, modelPoint);
          if (pickedLevel != null) {
            await _selectLevel(pickedLevel);
            return;
          }
        }
        if (_projectionMode == RenderSceneProjectionMode.topDown &&
            modelPoint != null) {
          final pickedElevation = _pickElevationMarkerAt(scene, modelPoint);
          if (pickedElevation != null) {
            await _openElevationViewTab(pickedElevation);
            _updateViewportState(() {
              _statusMessage =
                  '${pickedElevation.shortLabel} elevation ochildi.';
            });
            return;
          }
          final pickedSection = _pickSectionMarkerAt(scene, modelPoint);
          if (pickedSection != null) {
            await _openSectionViewTab(pickedSection);
            _updateViewportState(() {
              _statusMessage = '${pickedSection.name} kesimi ochildi.';
            });
            return;
          }
        }
        await _clearSelection();
        return;
      case RenderSceneInteractionMode.addWall:
        await _handleAddWallTap(modelPoint);
        return;
      case RenderSceneInteractionMode.addLevel:
        await _handleAddLevelTap(modelPoint);
        return;
      case RenderSceneInteractionMode.moveLevel:
        _handleMoveLevelStart(
          scene,
          modelPoint,
          pickedLevel: pickedLevel,
        );
        return;
      case RenderSceneInteractionMode.addDoor:
      case RenderSceneInteractionMode.addWindow:
        await _handleOpeningTap(scene, tappedObject, modelPoint);
        return;
      case RenderSceneInteractionMode.moveWall:
        await _handleMoveWallTap(scene, tappedObject, modelPoint);
        return;
      case RenderSceneInteractionMode.moveOpening:
        await _handleMoveOpeningTap(scene, tappedObject, modelPoint);
        return;
      case RenderSceneInteractionMode.trimExtend:
        await _handleTrimExtendTap(tappedObject, modelPoint);
        return;
      case RenderSceneInteractionMode.addRoom:
        _updateRoomPlacementPreview(details);
        await _commitRoomPlacement(point: modelPoint);
        return;
      case RenderSceneInteractionMode.addFloor:
      case RenderSceneInteractionMode.addCeiling:
      case RenderSceneInteractionMode.addRoof:
        _surfaceBoundaryMultiTouch = false;
        await _handleSurfaceTap(scene, tappedObject, modelPoint);
        return;
      case RenderSceneInteractionMode.addStair:
        await _handleAddStairTap(modelPoint);
        return;
    }
  }

  void _handleSceneHover(RenderSceneTapDetails details) {
    final modelPoint = details.modelPoint;
    if (modelPoint == null) {
      return;
    }

    switch (_interactionMode) {
      case RenderSceneInteractionMode.select:
        return;
      case RenderSceneInteractionMode.addWall:
        final start = _wallTool.start;
        if (_wallTool.drawMode == WallDrawMode.arc) {
          if (!_wallTool.hasArcFirstPoint) return;
          final snappedPoint = _wallDraftPoint(
            rawPoint: modelPoint,
            referenceStart: _wallTool.arcEnd ?? _wallTool.arcStart,
          );
          if (_wallTool.isArcFirstPointAdjustmentActive) {
            _wallTool.previewArcFirst(snappedPoint);
          } else if (_wallTool.isArcSecondPointAdjustmentActive) {
            _wallTool.previewArcSecond(snappedPoint);
          } else if (_wallTool.isArcControlAdjustmentActive) {
            _wallTool.previewArcControl(snappedPoint);
          }
          _syncWallArcDraft();
          return;
        }
        if (start == null) {
          return;
        }
        final snappedPoint = _wallDraftPoint(
          rawPoint: modelPoint,
          referenceStart: start,
        );
        if (_wallTool.end == snappedPoint) {
          return;
        }
        _wallTool.preview(snappedPoint);
        _viewportController.setWallDraft(start, snappedPoint);
        return;
      case RenderSceneInteractionMode.addLevel:
        final start = _levelTool.start;
        if (start == null) {
          return;
        }
        final snappedPoint = _levelDraftPoint(
          rawPoint: modelPoint,
          referenceStart: start,
        );
        if (_levelTool.end == snappedPoint) {
          return;
        }
        _levelTool.preview(snappedPoint);
        _updateViewportState(() {
          _editStatusMessage =
              'Level draft: ${_projectUnitSettings.formatLength(start.z)}';
        });
        _viewportController.setWallDraft(start, snappedPoint);
        return;
      case RenderSceneInteractionMode.moveLevel:
        return;
      case RenderSceneInteractionMode.addDoor:
      case RenderSceneInteractionMode.addWindow:
        final scene = _scene;
        if (scene == null) {
          return;
        }
        final hostWall = _openingGestureActive && _draftHostWall != null
            ? _draftHostWall
            : _resolveHostWall(scene, details.pickedObject);
        if (hostWall == null) {
          return;
        }
        _updateOpeningDraftPreview(
          scene: scene,
          hostWall: hostWall,
          point: modelPoint,
          announce: false,
        );
        return;
      case RenderSceneInteractionMode.moveWall:
        final scene = _scene;
        final target = _draftMoveTarget ?? _selectedObject(scene);
        if (scene == null ||
            target == null ||
            target.kindKey != 'wall' ||
            _moveAnchorPoint == null ||
            _moveWallOriginalStart == null ||
            _moveWallOriginalEnd == null) {
          return;
        }
        _updateMoveWallPreview(
          scene: scene,
          wall: target,
          point: modelPoint,
        );
        return;
      case RenderSceneInteractionMode.moveOpening:
        final scene = _scene;
        final target = _draftMoveTarget ?? _selectedObject(scene);
        if (scene == null ||
            target == null ||
            (target.kindKey != 'door' && target.kindKey != 'window') ||
            _moveAnchorPoint == null) {
          return;
        }
        _updateMoveOpeningPreview(
          scene: scene,
          opening: target,
          point: modelPoint,
        );
        return;
      case RenderSceneInteractionMode.trimExtend:
        return;
      case RenderSceneInteractionMode.addRoom:
        _updateRoomPlacementPreview(details);
        return;
      case RenderSceneInteractionMode.addFloor:
      case RenderSceneInteractionMode.addCeiling:
      case RenderSceneInteractionMode.addRoof:
        if (_surfaceBoundaryMultiTouch || details.pointerCount > 1) {
          return;
        }
        if (_surfaceDrawMode == RenderSceneSurfaceDrawMode.pickWalls) {
          final candidate = details.pickedObject;
          if (candidate?.kindKey == 'wall' && candidate?.elementId != null) {
            unawaited(_viewportController
                .highlightElement(candidate!.elementId.toString()));
          }
          return;
        }
        if (_surfaceDrawMode == RenderSceneSurfaceDrawMode.autoRoom) {
          final candidate = details.pickedObject;
          if (candidate?.kindKey == 'room' && candidate?.elementId != null) {
            unawaited(_viewportController
                .highlightElement(candidate!.elementId.toString()));
          }
          return;
        }
        if (_surfaceDrawMode == RenderSceneSurfaceDrawMode.polyline) {
          if (_surfaceTool.boundaryClosed) {
            return;
          }
          final snapped = _surfaceBoundarySnap(modelPoint);
          final first = _draftSurfacePoints.firstOrNull;
          final previewPoint = first != null &&
                  _draftSurfacePoints.length >= 3 &&
                  SurfaceAuthoringGeometry.isNearFirstPoint(
                    _draftSurfacePoints,
                    snapped,
                    toleranceMeters:
                        PlanSketchGeometry.defaultEndpointToleranceMeters,
                  )
              ? first
              : snapped;
          if (_draftSurfaceEnd == previewPoint) {
            return;
          }
          _updateViewportState(() {
            _draftSurfaceEnd = previewPoint;
            _editStatusMessage = first != null &&
                    _draftSurfacePoints.length >= 3 &&
                    previewPoint == first
                ? 'Close target: release near the first point or press Close contour.'
                : _draftSurfacePoints.isEmpty
                    ? 'Touch the first boundary corner, then drag the next segment.'
                    : 'Pink preview: drag to the next corner and release.';
          });
          _syncSurfaceDraftPreview();
          return;
        }
        if (_surfaceDrawMode != RenderSceneSurfaceDrawMode.rectangle) {
          return;
        }
        final start = _draftSurfaceStart;
        if (start == null || _draftSurfaceWallIds.isNotEmpty) {
          return;
        }
        final snapped = _snapDraftToGrid ? _snapPoint(modelPoint) : modelPoint;
        if (_draftSurfaceEnd == snapped) {
          return;
        }
        _updateViewportState(() {
          _draftSurfaceEnd = snapped;
          if (_draftSurfacePoints.length == 1) {
            _draftSurfacePoints.add(snapped);
          } else if (_draftSurfacePoints.length >= 2) {
            _draftSurfacePoints[1] = snapped;
          }
        });
        _syncSurfaceDraftPreview();
        return;
      case RenderSceneInteractionMode.addStair:
        final start = _stairTool.start;
        if (start == null) {
          return;
        }
        final referencePoint = _stairTool.pathPoints.lastOrNull ?? start;
        final snapped = _draftLinePoint(
          rawPoint: modelPoint,
          referenceStart: referencePoint,
        );
        _stairTool.preview(snapped);
        _viewportController.setWallDraft(
          _stairTool.layoutKind == 0 ? start : referencePoint,
          snapped,
        );
        _updateViewportState(() {
          _editStatusMessage =
              'Stair run: ${_projectUnitSettings.formatLength(referencePoint.distanceTo(snapped))}';
        });
        return;
    }
  }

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

  Future<void> _handleOpeningTap(
    RenderScene scene,
    RenderSceneObject? tappedObject,
    RenderScenePoint? modelPoint,
  ) async {
    final hostWall = _resolveHostWall(scene, tappedObject);
    if (hostWall == null) {
      _updateViewportState(() {
        _editStatusMessage = 'Click a wall to place opening.';
        _draftHostWall = null;
      });
      return;
    }
    if (RenderSceneEditor.isGlassWall(scene, hostWall)) {
      _updateViewportState(() {
        _editStatusMessage = RenderSceneQueries.glassWallOpeningMessage;
        _draftHostWall = null;
      });
      _viewportController.setOpeningDraft(null);
      return;
    }

    final point = modelPoint ?? RenderSceneEditor.wallCenterPoint(hostWall);
    if (point == null) {
      _updateViewportState(() {
        _editStatusMessage = 'Unable to resolve opening offset on this wall.';
      });
      return;
    }
    _updateOpeningDraftPreview(
      scene: scene,
      hostWall: hostWall,
      point: point,
      announce: true,
    );

    final openingDraft = _viewportController.draftOpening;
    if (openingDraft != null && openingDraft.valid) {
      await _commitOpeningDraft(scene, hostWall);
    }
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

  RenderSceneProjectionMode? _pickElevationMarkerAt(
    RenderScene scene,
    RenderScenePoint modelPoint, {
    double tolerance = 2.0,
  }) {
    final bounds = scene.bounds;
    if (!bounds.isFinite || bounds.width <= 0.1 || bounds.depth <= 0.1) {
      return null;
    }
    final margin = math.max(bounds.width, bounds.depth) * 0.10 + 2.0;
    final centerX = bounds.center.x;
    final centerY = bounds.center.y;

    final markers = <RenderSceneProjectionMode, (double, double)>{
      RenderSceneProjectionMode.northElevation: (centerX, bounds.max.y + margin),
      RenderSceneProjectionMode.southElevation: (centerX, bounds.min.y - margin),
      RenderSceneProjectionMode.eastElevation: (bounds.max.x + margin, centerY),
      RenderSceneProjectionMode.westElevation: (bounds.min.x - margin, centerY),
    };

    for (final entry in markers.entries) {
      final dx = modelPoint.x - entry.value.$1;
      final dy = modelPoint.y - entry.value.$2;
      if (math.sqrt(dx * dx + dy * dy) <= tolerance) {
        return entry.key;
      }
    }
    return null;
  }

  RenderSceneSection? _pickSectionMarkerAt(
    RenderScene scene,
    RenderScenePoint modelPoint, {
    double tolerance = 1.2,
  }) {
    final sections = projectBrowserSections(scene);
    RenderSceneSection? best;
    var bestDist = tolerance;
    for (final section in sections) {
      final dist = _distanceToLineSegment2D(
        modelPoint.x,
        modelPoint.y,
        section.start.x,
        section.start.y,
        section.end.x,
        section.end.y,
      );
      if (dist < bestDist) {
        bestDist = dist;
        best = section;
      }
    }
    return best;
  }

  double _distanceToLineSegment2D(
    double px,
    double py,
    double x1,
    double y1,
    double x2,
    double y2,
  ) {
    final dx = x2 - x1;
    final dy = y2 - y1;
    final lenSq = dx * dx + dy * dy;
    if (lenSq < 1e-9) {
      final ex = px - x1;
      final ey = py - y1;
      return math.sqrt(ex * ex + ey * ey);
    }
    final t = (((px - x1) * dx + (py - y1) * dy) / lenSq).clamp(0.0, 1.0);
    final projX = x1 + t * dx;
    final projY = y1 + t * dy;
    final rx = px - projX;
    final ry = py - projY;
    return math.sqrt(rx * rx + ry * ry);
  }
}
