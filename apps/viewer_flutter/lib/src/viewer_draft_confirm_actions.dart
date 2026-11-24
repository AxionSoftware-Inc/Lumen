part of 'viewer_app.dart';

extension _ViewerDraftConfirmActions on _ViewerHomePageState {
  bool get _draftCanConfirm {
    switch (_interactionMode) {
      case RenderSceneInteractionMode.select:
        return false;
      case RenderSceneInteractionMode.addWall:
        return _wallTool.hasStart;
      case RenderSceneInteractionMode.addLevel:
        return _levelTool.hasDraft;
      case RenderSceneInteractionMode.moveLevel:
        return _draftMoveLevelId != null &&
            _draftWallStart != null &&
            _draftWallEnd != null;
      case RenderSceneInteractionMode.addDoor:
      case RenderSceneInteractionMode.addWindow:
      case RenderSceneInteractionMode.addWallOpening:
      case RenderSceneInteractionMode.moveOpening:
        final openingDraft = _viewportController.draftOpening;
        final selectedWall = _selectedObject(_scene)?.kindKey == 'wall';
        final selectedOpening = _selectedObject(_scene)?.kindKey == 'door' ||
            _selectedObject(_scene)?.kindKey == 'window';
        return openingDraft != null &&
            openingDraft.valid &&
            (_draftHostWall != null || selectedWall || selectedOpening);
      case RenderSceneInteractionMode.moveWall:
        final start = _draftWallStart;
        final end = _draftWallEnd;
        final target = _draftMoveTarget ?? _selectedObject(_scene);
        return target?.kindKey == 'wall' && start != null && end != null;
      case RenderSceneInteractionMode.trimExtend:
        return _trimTool.isReady;
      case RenderSceneInteractionMode.addRoom:
        return _draftRoomValid && _draftRoom != null;
      case RenderSceneInteractionMode.addFloor:
      case RenderSceneInteractionMode.addCeiling:
      case RenderSceneInteractionMode.addRoof:
        if (_surfaceDrawMode == RenderSceneSurfaceDrawMode.pickWalls) {
          final draft = _viewportController.draftSurface;
          return _draftSurfaceWallIds.length >= 3 &&
              draft != null &&
              draft.closed &&
              draft.points.length >= 3;
        }
        if (_surfaceDrawMode == RenderSceneSurfaceDrawMode.polyline) {
          if (_editingSurfaceTarget != null) {
            return _draftSurfacePoints.length >= 3;
          }
          return SurfaceAuthoringGeometry.isValidBoundary(
            _draftSurfacePoints,
            closed: _surfaceTool.boundaryClosed,
          );
        }
        if (_surfaceDrawMode == RenderSceneSurfaceDrawMode.autoRoom) {
          return false;
        }
        if (_draftSurfaceWallIds.length >= 3) {
          return true;
        }
        final start = _draftSurfaceStart;
        final end = _draftSurfaceEnd;
        if (start == null || end == null) {
          return false;
        }
        return SurfaceAuthoringGeometry.isUsableRectangle(start, end);
      case RenderSceneInteractionMode.addStair:
        return _stairTool.hasCompleteLayout || _stairTool.canAutoGenerateLayout;
      case RenderSceneInteractionMode.addSection:
        final start = _draftSectionStart;
        final end = _draftSectionEnd;
        return start != null && end != null && start.distanceTo(end) >= 0.3;
    }
  }

  Future<void> _confirmDraft() async {
    final scene = _scene;
    if (scene == null) {
      return;
    }

    switch (_interactionMode) {
      case RenderSceneInteractionMode.select:
        return;
      case RenderSceneInteractionMode.addWall:
        await _clearDraft();
        await _setInteractionMode(RenderSceneInteractionMode.select);
        _updateViewportState(() {
          _editStatusMessage = 'Wall drawing finished.';
        });
        return;
      case RenderSceneInteractionMode.addLevel:
        await _commitLevelDraft();
        return;
      case RenderSceneInteractionMode.addStair:
        await _commitStairDraft();
        return;
      case RenderSceneInteractionMode.moveLevel:
        final sceneLevel = _scene;
        final levelId = _draftMoveLevelId;
        final end = _draftWallEnd;
        if (sceneLevel == null || levelId == null || end == null) {
          _updateViewportState(() {
            _editStatusMessage = 'Move level preview is not ready.';
          });
          return;
        }
        final repository = _engineRepository;
        if (_engineBackedMode && repository != null) {
          final result = await _authoringCommands.moveLevelElevation(
            levelId: levelId,
            elevationMeters: end.z,
          );
          await _applyEngineSceneResult(
            result,
            message:
                'Level elevation updated to ${_projectUnitSettings.formatLength(end.z)}.',
          );
        } else {
          final nextScene = RenderSceneEditor.setLevelElevation(
            scene: sceneLevel,
            levelId: levelId,
            elevationMeters: end.z,
          );
          await _applySceneChange(
            nextScene,
            message:
                'Level elevation updated to ${_projectUnitSettings.formatLength(end.z)}.',
          );
        }
        await _clearDraft();
        return;
      case RenderSceneInteractionMode.addDoor:
      case RenderSceneInteractionMode.addWindow:
      case RenderSceneInteractionMode.addWallOpening:
        final hostWall = _draftHostWall ?? _selectedObject(scene);
        if (hostWall == null || hostWall.kindKey != 'wall') {
          _updateViewportState(() {
            _editStatusMessage = 'Select a wall first.';
          });
          return;
        }
        await _commitOpeningDraft(scene, hostWall);
        if (_interactionMode == RenderSceneInteractionMode.addWallOpening) {
          await _setInteractionMode(RenderSceneInteractionMode.select);
        }
        return;
      case RenderSceneInteractionMode.moveWall:
        final wall = _draftMoveTarget ?? _selectedObject(scene);
        final start = _draftWallStart;
        final end = _draftWallEnd;
        if (wall == null ||
            wall.kindKey != 'wall' ||
            start == null ||
            end == null) {
          _updateViewportState(() {
            _editStatusMessage = 'Move wall preview is not ready.';
          });
          return;
        }
        final repository = _engineRepository;
        if (_engineBackedMode && repository != null && wall.elementId != null) {
          final result = await _setWallAxisKeepingJoins(
            wall: wall,
            start: start,
            end: end,
          );
          await _applyEngineSceneResult(result, message: 'Wall moved.');
        } else {
          final nextScene = RenderSceneEditor.setWallAxis(
            scene: scene,
            wall: wall,
            start: start,
            end: end,
          );
          await _applySceneChange(nextScene, message: 'Wall moved.');
        }
        await _clearDraft();
        return;
      case RenderSceneInteractionMode.moveOpening:
        final opening = _draftMoveTarget ?? _selectedObject(scene);
        if (opening == null ||
            (opening.kindKey != 'door' && opening.kindKey != 'window')) {
          _updateViewportState(() {
            _editStatusMessage = 'Move opening preview is not ready.';
          });
          return;
        }
        final repository = _engineRepository;
        if (_engineBackedMode &&
            repository != null &&
            opening.elementId != null) {
          final result = await _authoringCommands.updateOpening(
            object: opening,
            offsetMeters: _draftOpeningOffsetMeters,
            widthMeters: _draftOpeningWidthMeters,
            heightMeters: _draftOpeningHeightMeters,
            sillHeightMeters: _draftOpeningSillHeightMeters,
          );
          await _applyEngineSceneResult(
            result,
            message: '${prettySceneKind(opening.kind)} moved.',
          );
        } else {
          final nextScene = RenderSceneEditor.moveOpening(
            scene: scene,
            opening: opening,
            offsetMeters: _draftOpeningOffsetMeters,
          );
          await _applySceneChange(
            nextScene,
            message: '${prettySceneKind(opening.kind)} moved.',
          );
        }
        await _clearDraft();
        return;
      case RenderSceneInteractionMode.trimExtend:
        await _commitTrimExtend();
        return;
      case RenderSceneInteractionMode.addRoom:
        await _commitRoomPlacement();
        return;
      case RenderSceneInteractionMode.addFloor:
      case RenderSceneInteractionMode.addCeiling:
      case RenderSceneInteractionMode.addRoof:
        if (_editingSurfaceTarget != null) {
          await _commitEditingSurfaceBoundary();
          return;
        }
        final repository = _engineRepository;
        if (_engineBackedMode && repository != null && _activeLevelId != null) {
          final targetKind = _surfaceTargetKind();
          final assemblyId = _interactionMode ==
                  RenderSceneInteractionMode.addRoof
              ? (_surfaceTool.roofAssemblyId != 0
                  ? _surfaceTool.roofAssemblyId
                  : (await _authoringCommands.defaultAssemblyId('Roof') ?? 0))
              : _interactionMode == RenderSceneInteractionMode.addFloor &&
                      _surfaceTool.floorAssemblyId != 0
                  ? _surfaceTool.floorAssemblyId
                  : (await _authoringCommands.defaultAssemblyId(
                        _interactionMode == RenderSceneInteractionMode.addFloor
                            ? 'Floor'
                            : 'Ceiling',
                      ) ??
                      0);
          // assemblyId=0 remains valid for legacy/imported documents: the
          // engine then creates a plain floor/ceiling with the requested
          // thickness.
          if (_surfaceDrawMode == RenderSceneSurfaceDrawMode.autoRoom) {
            _updateViewportState(() {
              _editStatusMessage =
                  'Tap a room to create ${_surfaceKindLabel()} automatically.';
            });
            return;
          }
          final isPickWalls =
              _surfaceDrawMode == RenderSceneSurfaceDrawMode.pickWalls;
          final rawWallPolygon = isPickWalls
              ? (SurfaceAuthoringGeometry.wallBoundaryPolygon(
                    scene,
                    _draftSurfaceWallIds,
                    toleranceMeters: 0.45,
                  ) ??
                  SurfaceAuthoringGeometry.wallBoundaryPolygon(
                    scene,
                    _draftSurfaceWallIds,
                    toleranceMeters: 1.5,
                  ) ??
                  _roomPolygonForPickedWalls(
                      scene, _draftSurfaceWallIds.toSet()))
              : null;
          final pickedWallProfile = _viewportController.draftSurface;
          final resolvedPickPolygon = isPickWalls
              ? (rawWallPolygon ??
                  pickedWallProfile?.points ??
                  const <RenderScenePoint>[])
              : const <RenderScenePoint>[];
          if (isPickWalls &&
              resolvedPickPolygon.length < 3 &&
              _draftSurfaceWallIds.length < 3) {
            _updateViewportState(() {
              _editStatusMessage =
                  'The picked wall loop is not closed. All walls must form one continuous blue contour.';
            });
            return;
          }
          try {
            var result = await _authoringCommands.createProfile(
              targetKind: targetKind,
              draftMode: isPickWalls
                  ? 2
                  : _surfaceDrawMode == RenderSceneSurfaceDrawMode.rectangle
                      ? 1
                      : 0,
              levelId: (_interactionMode == RenderSceneInteractionMode.addRoof
                      ? _surfaceTool.roofLevelId
                      : null) ??
                  _activeLevelId!,
              points: resolvedPickPolygon.isNotEmpty
                  ? resolvedPickPolygon
                  : _surfaceProfilePointsForCommit(),
              wallIds: isPickWalls
                  ? _draftSurfaceWallIds.toList(growable: false)
                  : const <int>[],
              closed: true,
              thicknessMeters: _draftSurfaceThicknessMeters,
              heightMeters: _draftSurfaceHeightMeters,
              verticalOffsetMeters: _interactionMode ==
                      RenderSceneInteractionMode.addFloor
                  ? _draftFloorTopElevationMeters
                  : _interactionMode == RenderSceneInteractionMode.addCeiling
                      ? _draftCeilingHeightOffsetMeters
                      : 0.0,
              assemblyId: assemblyId,
              // Roof shape is applied in the following property mutation so
              // slope validation happens with the created boundary in place.
              roofType: 0,
            );
            final createdId = _authoringCommands.lastCreatedElementId;
            if (createdId != null &&
                _interactionMode == RenderSceneInteractionMode.addRoof) {
              try {
                result = await _authoringCommands.updateRoofProperties(
                  roofId: createdId,
                  roofType: _surfaceTool.roofType,
                  slopeDegrees: _surfaceTool.roofType == 0
                      ? null
                      : _surfaceTool.roofSlopeDegrees,
                  overhangMeters: _surfaceTool.roofOverhangMeters,
                );
              } catch (_) {
                result = await _authoringCommands.updateRoofProperties(
                  roofId: createdId,
                  roofType: 0,
                  slopeDegrees: null,
                  overhangMeters: _surfaceTool.roofOverhangMeters,
                );
              }
            }
            final created =
                createdId == null ? null : result.scene?.objectById(createdId);
            if (created == null) {
              throw StateError(
                  'Engine ${_surfaceKindLabel()} yaratganini tasdiqlamadi.');
            }
            await _applyEngineSceneResult(
              result,
              message: '${_surfaceKindLabel()} #$createdId created.',
            );
            await _viewportController.selectElement(createdId.toString());
            await _viewportController.highlightElement(createdId.toString());
            await _clearDraft();
          } catch (error) {
            if (!mounted) return;
            _updateViewportState(() {
              _editStatusMessage =
                  '${_surfaceKindLabel()} could not be created: $error';
              _statusMessage = _editStatusMessage;
            });
          }
          return;
        }
        RenderScene nextScene;
        if (_surfaceDrawMode == RenderSceneSurfaceDrawMode.pickWalls) {
          final polygon = SurfaceAuthoringGeometry.wallBoundaryPolygon(
                scene,
                _draftSurfaceWallIds,
                toleranceMeters: 0.45,
              ) ??
              SurfaceAuthoringGeometry.wallBoundaryPolygon(
                scene,
                _draftSurfaceWallIds,
                toleranceMeters: 1.5,
              ) ??
              _roomPolygonForPickedWalls(
                scene,
                _draftSurfaceWallIds.toSet(),
              );
          if (polygon == null || polygon.length < 3) {
            _updateViewportState(() {
              _editStatusMessage =
                  'Pick all connected boundary walls until the blue outline closes. Bounding rectangle ishlatilmaydi.';
            });
            return;
          }
          nextScene = _interactionMode == RenderSceneInteractionMode.addFloor
              ? RenderSceneEditor.addFloorFromPolygon(
                  scene: scene,
                  polygon: polygon,
                  thicknessMeters: _draftSurfaceThicknessMeters,
                  topElevationMeters: _draftFloorTopElevationMeters,
                  levelId: _activeLevelId,
                )
              : _interactionMode == RenderSceneInteractionMode.addCeiling
                  ? RenderSceneEditor.addCeilingFromPolygon(
                      scene: scene,
                      polygon: polygon,
                      thicknessMeters: _draftSurfaceThicknessMeters,
                      heightMeters: _draftCeilingHeightOffsetMeters,
                      levelId: _activeLevelId,
                    )
                  : RenderSceneEditor.addRoofFromPolygon(
                      scene: scene,
                      thicknessMeters: _draftSurfaceThicknessMeters,
                      polygon: polygon,
                      baseElevationMeters: scene
                              .levelById(_surfaceTool.roofLevelId ?? _activeLevelId)
                              ?.elevationMeters ??
                          _levelElevationForActiveSurface(scene),
                      levelId: _surfaceTool.roofLevelId ?? _activeLevelId,
                      roofType: _surfaceTool.roofType,
                      slopeDegrees: _surfaceTool.roofType == 0
                          ? null
                          : _surfaceTool.roofSlopeDegrees,
                      overhangMeters: _surfaceTool.roofOverhangMeters,
                    );
          if (identical(nextScene, scene)) {
            _updateViewportState(() {
              _editStatusMessage = 'Closed wall loop topilmadi.';
            });
            return;
          }
        } else if (_surfaceDrawMode == RenderSceneSurfaceDrawMode.polyline) {
          final polygon = _surfaceProfilePointsForCommit();
          if (!SurfaceAuthoringGeometry.isValidBoundary(
            polygon,
            closed: _surfaceTool.boundaryClosed,
          )) {
            _updateViewportState(() {
              _editStatusMessage =
                  SurfaceAuthoringGeometry.boundaryValidationMessage(
                polygon,
                closed: _surfaceTool.boundaryClosed,
              );
            });
            return;
          }
          nextScene = _interactionMode == RenderSceneInteractionMode.addFloor
              ? RenderSceneEditor.addFloorFromPolygon(
                  scene: scene,
                  polygon: polygon,
                  thicknessMeters: _draftSurfaceThicknessMeters,
                  topElevationMeters: _draftFloorTopElevationMeters,
                  levelId: _activeLevelId,
                )
              : _interactionMode == RenderSceneInteractionMode.addCeiling
                  ? RenderSceneEditor.addCeilingFromPolygon(
                      scene: scene,
                      polygon: polygon,
                      thicknessMeters: _draftSurfaceThicknessMeters,
                      heightMeters: _draftCeilingHeightOffsetMeters,
                      levelId: _activeLevelId,
                    )
                  : RenderSceneEditor.addRoofFromPolygon(
                      scene: scene,
                      polygon: polygon,
                      thicknessMeters: _draftSurfaceThicknessMeters,
                      baseElevationMeters: scene
                              .levelById(_surfaceTool.roofLevelId ?? _activeLevelId)
                              ?.elevationMeters ??
                          _levelElevationForActiveSurface(scene),
                      levelId: _surfaceTool.roofLevelId ?? _activeLevelId,
                      roofType: _surfaceTool.roofType,
                      slopeDegrees: _surfaceTool.roofType == 0
                          ? null
                          : _surfaceTool.roofSlopeDegrees,
                      overhangMeters: _surfaceTool.roofOverhangMeters,
                    );
          if (identical(nextScene, scene)) {
            _updateViewportState(() {
              _editStatusMessage =
                  '${_surfaceKindLabel()} boundary could not be created.';
            });
            return;
          }
        } else {
          final start = _draftSurfaceStart;
          final end = _draftSurfaceEnd;
          if (start == null || end == null) {
            _updateViewportState(() {
              _editStatusMessage =
                  'Draw a rectangle first, or multi-select walls.';
            });
            return;
          }
          final bounds = SurfaceAuthoringGeometry.rectangleBounds(start, end);
          if (bounds == null) {
            _updateViewportState(() {
              _editStatusMessage = 'Surface rectangle juda kichik.';
            });
            return;
          }
          nextScene = _interactionMode == RenderSceneInteractionMode.addFloor
              ? RenderSceneEditor.addFloorFromBounds(
                  scene: scene,
                  bounds: bounds,
                  thicknessMeters: _draftSurfaceThicknessMeters,
                  topElevationMeters: _draftFloorTopElevationMeters,
                  levelId: _activeLevelId,
                )
              : _interactionMode == RenderSceneInteractionMode.addCeiling
                  ? RenderSceneEditor.addCeilingFromBounds(
                      scene: scene,
                      bounds: bounds,
                      thicknessMeters: _draftSurfaceThicknessMeters,
                      heightMeters: _draftCeilingHeightOffsetMeters,
                      levelId: _activeLevelId,
                    )
                  : RenderSceneEditor.addRoofFromBounds(
                      scene: scene,
                      bounds: bounds,
                      thicknessMeters: _draftSurfaceThicknessMeters,
                      baseElevationMeters: scene
                              .levelById(_surfaceTool.roofLevelId ?? _activeLevelId)
                              ?.elevationMeters ??
                          _levelElevationForActiveSurface(scene),
                      levelId: _surfaceTool.roofLevelId ?? _activeLevelId,
                      roofType: _surfaceTool.roofType,
                      slopeDegrees: _surfaceTool.roofType == 0
                          ? null
                          : _surfaceTool.roofSlopeDegrees,
                      overhangMeters: _surfaceTool.roofOverhangMeters,
                    );
        }
        await _applySceneChange(
          nextScene,
          message: '${_surfaceKindLabel()} created.',
        );
        final created =
            nextScene.objects.isNotEmpty ? nextScene.objects.last : null;
        if (created != null) {
          await _viewportController
              .selectElement(created.elementId?.toString());
          await _viewportController
              .highlightElement(created.elementId?.toString());
        }
        await _clearDraft();
        return;
      case RenderSceneInteractionMode.addSection:
        final start = _draftSectionStart;
        final end = _draftSectionEnd;
        if (start != null && end != null && start.distanceTo(end) >= 0.3) {
          await _commitSectionDraft(start, end);
        }
        return;
    }
  }

  Future<void> _cancelDraft() async {
    await _clearDraft();
    _updateViewportState(() {
      _editStatusMessage = 'Draft canceled.';
      _statusMessage = _editStatusMessage;
    });
  }

}
