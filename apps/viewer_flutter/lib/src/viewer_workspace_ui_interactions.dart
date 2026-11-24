// ignore_for_file: unused_element, unused_element_parameter

part of 'viewer_app.dart';

/// Scene gestures, secondary tap context menu, and pointer drag interaction bridge.
extension _ViewerWorkspaceInteractions on _ViewerHomePageState {
  Future<void> _handleSceneSecondaryTap(RenderSceneTapDetails details) async {
    if (!mounted) {
      return;
    }

    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;

    final pickedLevel = details.pickedLevel;
    final tappedObject = details.pickedObject;
    if (pickedLevel != null && _projectionMode.isElevation) {
      await _selectLevel(pickedLevel);
      if (!mounted) {
        return;
      }
      final action = await showMenu<String>(
        context: context,
        position: RelativeRect.fromRect(
          Rect.fromLTWH(
            details.globalPosition.dx,
            details.globalPosition.dy,
            1,
            1,
          ),
          Offset.zero & (overlay?.size ?? const Size(1, 1)),
        ),
        items: const <PopupMenuEntry<String>>[
          PopupMenuItem<String>(
            value: 'edit_level',
            child: Text('Edit level'),
          ),
        ],
      );
      if (!mounted) {
        return;
      }
      if (action == 'edit_level') {
        await _showEditLevelDialog(pickedLevel);
      }
      return;
    }
    if (tappedObject != null) {
      await _selectObject(tappedObject);
    }
    if (tappedObject == null && _projectionMode.isElevation) {
      final scene = _scene;
      final pickedLevel = scene == null
          ? null
          : _pickLevelAtElevation(scene, details.modelPoint);
      if (pickedLevel != null) {
        await _setActiveLevel(pickedLevel.levelId);
        if (!mounted) {
          return;
        }
        final action = await showMenu<String>(
          context: context,
          position: RelativeRect.fromRect(
            Rect.fromLTWH(
              details.globalPosition.dx,
              details.globalPosition.dy,
              1,
              1,
            ),
            Offset.zero & (overlay?.size ?? const Size(1, 1)),
          ),
          items: const <PopupMenuEntry<String>>[
            PopupMenuItem<String>(
              value: 'edit_level',
              child: Text('Edit level'),
            ),
          ],
        );
        if (!mounted) {
          return;
        }
        if (action == 'edit_level') {
          await _showEditLevelDialog(pickedLevel);
        }
        return;
      }
    }
    if (!mounted) {
      return;
    }

    final selected = tappedObject ?? _selectedObject(_scene);
    if (selected == null || overlay == null) {
      return;
    }

    final action = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        Rect.fromLTWH(
          details.globalPosition.dx,
          details.globalPosition.dy,
          1,
          1,
        ),
        Offset.zero & overlay.size,
      ),
      items: const <PopupMenuEntry<String>>[
        PopupMenuItem<String>(
          value: 'delete',
          child: Text('Delete'),
        ),
      ],
    );

    if (!mounted) {
      return;
    }
    if (action == 'delete') {
      await _deleteSelectedObject();
    }
  }

  void _handleSceneMultiTouchStart() {
    if (!_isSurfaceAuthoring) {
      return;
    }

    _surfaceBoundaryMultiTouch = true;
    final lastPoint = _draftSurfacePoints.lastOrNull;
    _updateViewportState(() {
      // Keep only committed corners. The live cursor belongs to the
      // one-finger authoring gesture and must not be committed by a pinch.
      _draftSurfaceEnd = lastPoint;
      _editStatusMessage = 'Two-finger pan/zoom: boundary drawing paused.';
    });
    _syncSurfaceDraftPreview();
  }

  void _handleSceneMultiTouchEnd() {
    if (!_isSurfaceAuthoring) {
      return;
    }

    _surfaceBoundaryMultiTouch = false;
    final count = _draftSurfacePoints.length;
    _updateViewportState(() {
      _editStatusMessage = count == 0
          ? 'Touch the first boundary corner, then drag the next segment.'
          : '$count boundary point(s) placed. Drag the next segment or close contour.';
    });
    _syncSurfaceDraftPreview();
  }

  void _handleSceneDragStart(RenderSceneTapDetails details) {
    final scene = _scene;
    if (scene == null) {
      return;
    }
    switch (_interactionMode) {
      case RenderSceneInteractionMode.select:
        final level = details.pickedLevel;
        if (level != null) {
          unawaited(_selectLevel(level));
          _handleMoveLevelStart(
            scene,
            details.modelPoint,
            pickedLevel: level,
          );
          return;
        }
        final wallCandidate = details.pickedObject?.kindKey == 'wall'
            ? details.pickedObject
            : (_selectedObject(scene)?.kindKey == 'wall'
                ? _selectedObject(scene)
                : null);
        if (wallCandidate != null && details.modelPoint != null) {
          final selStart = RenderSceneEditor.wallStartPoint(wallCandidate);
          final selEnd = RenderSceneEditor.wallEndPoint(wallCandidate);
          if (selStart != null && selEnd != null) {
            final p0 = _viewportController.screenToModelPlan(
              Offset.zero,
              _viewportController.viewportSize,
            );
            final p1 = _viewportController.screenToModelPlan(
              const Offset(44.0, 0.0),
              _viewportController.viewportSize,
            );
            final tol = (p0 != null && p1 != null) ? p0.distanceTo(p1) : 0.65;
            if (details.modelPoint!.distanceTo(selStart) <= tol ||
                details.modelPoint!.distanceTo(selEnd) <= tol ||
                details.pickedObject == wallCandidate) {
              unawaited(_handleMoveWallTap(scene, wallCandidate, details.modelPoint));
              return;
            }
          }
        }
        if (details.pickedObject != null) {
          final object = details.pickedObject!;
          if (object.kindKey == 'wall') {
            unawaited(_handleMoveWallTap(scene, object, details.modelPoint));
          } else if (object.kindKey == 'door' || object.kindKey == 'window') {
            unawaited(_handleMoveOpeningTap(scene, object, details.modelPoint));
          } else if (object.isFamilyInstance) {
            _handleMoveElementStart(scene, object, details.modelPoint);
          } else {
            unawaited(_selectObject(object));
          }
        }
        return;
      case RenderSceneInteractionMode.addWall:
        final point = details.modelPoint;
        if (point == null) return;
        if (_wallTool.drawMode == WallDrawMode.arc) {
          final snapped = _wallDraftPoint(
            rawPoint: point,
            referenceStart: _wallTool.arcEnd ?? _wallTool.arcStart,
          );
          final hadFirstPoint = _wallTool.hasArcFirstPoint;
          final hadSecondPoint = _wallTool.hasArcSecondPoint;
          if (!hadFirstPoint) {
            _wallTool.beginArcFirstAdjustment(snapped);
          } else if (!hadSecondPoint) {
            _wallTool.beginArcSecondAdjustment(snapped);
          } else {
            _wallTool.beginArcControlAdjustment(snapped);
          }
          _syncWallArcDraft();
          _updateViewportState(() {
            _editStatusMessage = !hadFirstPoint
                ? 'Drag to set the first point.'
                : !hadSecondPoint
                    ? 'Drag to set the second point. Release to lock it; the midpoint handle is ready next.'
                    : 'Drag the midpoint handle to set the radius, then release.';
          });
          return;
        }
        final snapped = _wallDraftPoint(
          rawPoint: point,
          referenceStart: _wallTool.start,
        );
        if (!_wallTool.hasStart) {
          _wallTool.begin(snapped);
        } else {
          _wallTool.preview(snapped);
        }
        _viewportController.setWallDraft(_wallTool.start, _wallTool.end);
        _updateViewportState(() {
          _editStatusMessage = _wallTool.hasSegment
              ? _wallTool.drawMode == WallDrawMode.rectangle
                  ? 'Release to create the four walls of this rectangle.'
                  : 'Release to create this wall.'
              : _wallTool.drawMode == WallDrawMode.rectangle
                  ? 'Drag to the opposite corner, or tap it.'
                  : 'Drag to draw, or tap the next wall corner.';
        });
        return;
      case RenderSceneInteractionMode.addDoor:
      case RenderSceneInteractionMode.addWindow:
        final point = details.modelPoint;
        final hostWall = details.pickedObject?.kindKey == 'wall'
            ? details.pickedObject
            : (point == null ? null : _findWallNearPlanPoint(scene, point));
        if (hostWall == null || point == null) {
          _updateViewportState(() {
            _editStatusMessage = 'Long-press a wall to place an opening.';
            _draftHostWall = null;
            _openingGestureActive = false;
          });
          return;
        }
        // Lock the host before any move sample is processed.  A touch can
        // briefly hit another wall at a dense corner or through a wall cut,
        // but moving a door/window must remain an offset along the wall that
        // received the initial contact.
        _updateViewportState(() {
          _openingGestureActive = true;
        });
        _updateOpeningDraftPreview(
          scene: scene,
          hostWall: hostWall,
          point: point,
          announce: true,
        );
        return;
      case RenderSceneInteractionMode.addWallOpening:
        final point = details.modelPoint;
        final hostWall = details.pickedObject?.kindKey == 'wall'
            ? details.pickedObject
            : (point == null
                ? _draftHostWall
                : _findWallNearPlanPoint(scene, point) ?? _draftHostWall);
        if (hostWall == null || point == null) {
          _updateViewportState(() {
            _editStatusMessage = 'Devorda o‘yiq chizish uchun devorni tanlang.';
          });
          return;
        }
        _draftHostWall = hostWall;
        _openingGestureActive = true;
        final rawOffset = RenderSceneEditor.wallOffsetMeters(hostWall, point);
        if (rawOffset != null && rawOffset.isFinite) {
          _wallOpeningDragStartOffset = rawOffset;
          _draftOpeningOffsetMeters = rawOffset;
          _syncOpeningDraft();
        }
        return;
      case RenderSceneInteractionMode.addRoom:
        _updateRoomPlacementPreview(details);
        return;
      case RenderSceneInteractionMode.addFloor:
      case RenderSceneInteractionMode.addCeiling:
      case RenderSceneInteractionMode.addRoof:
        _surfaceBoundaryMultiTouch = false;
        final point = details.modelPoint;
        if (point == null) return;
        if (_surfaceDrawMode == RenderSceneSurfaceDrawMode.polyline) {
          if (_editingSurfaceTarget != null) {
            _handleBoundaryEditDragStart(point);
            return;
          }
          final points = _draftSurfacePoints;
          if (points.isNotEmpty) {
            int? bestVertexIndex;
            double bestVertexDist = 0.65;
            final maxCheckIndex = _surfaceTool.boundaryClosed
                ? points.length
                : points.length - 1;
            for (var i = 0; i < maxCheckIndex; i++) {
              final dist = PlanSketchGeometry.planDistance(points[i], point);
              if (dist < bestVertexDist) {
                bestVertexDist = dist;
                bestVertexIndex = i;
              }
            }
            if (bestVertexIndex != null) {
              _draggingSurfaceVertexIndex = bestVertexIndex;
              _updateViewportState(() {
                _editStatusMessage =
                    '${bestVertexIndex! + 1}-burchak nuqtasi tanlandi. Siljitish uchun torting.';
              });
              return;
            }
          }
          _beginSurfaceBoundarySegment(point);
          return;
        }
        if (_surfaceDrawMode != RenderSceneSurfaceDrawMode.rectangle) return;
        final snapped = _snapDraftToGrid ? _snapPoint(point) : point;
        _updateViewportState(() {
          if (_draftSurfaceStart == null) {
            _draftSurfaceStart = snapped;
            _draftSurfaceEnd = snapped;
            _draftSurfacePoints
              ..clear()
              ..add(snapped);
          } else {
            _draftSurfaceEnd = snapped;
            if (_draftSurfacePoints.length == 1) {
              _draftSurfacePoints.add(snapped);
            } else {
              _draftSurfacePoints[1] = snapped;
            }
          }
          _editStatusMessage = 'Drag and release to create rectangle.';
        });
        _syncSurfaceDraftPreview();
        return;
      case RenderSceneInteractionMode.addStair:
        final point = details.modelPoint;
        if (point == null) return;
        final snapped = _draftLinePoint(
          rawPoint: point,
          referenceStart: _stairTool.start,
        );
        if (!_stairTool.hasStart) {
          _stairTool.begin(snapped);
        } else {
          _stairTool.preview(snapped);
        }
        _viewportController.setWallDraft(_stairTool.start, _stairTool.end);
        return;
      case RenderSceneInteractionMode.addSection:
        final point = details.modelPoint;
        if (point == null) return;
        final snapped = _snapDraftToGrid ? _snapPoint(point) : point;
        if (_draftSectionStart == null) {
          _updateViewportState(() {
            _draftSectionStart = snapped;
            _draftSectionEnd = snapped;
            _editStatusMessage =
                'Boshlang‘ich nuqta qo‘yildi. Qirqim oxirgi nuqtasini bosing yoki torting.';
            _statusMessage = _editStatusMessage;
          });
          _updateSectionDraftPreview(snapped, snapped);
        } else {
          _updateSectionDraftPreview(_draftSectionStart!, snapped);
        }
        return;
      case RenderSceneInteractionMode.moveWall:
        _handleMoveWallTap(scene, details.pickedObject, details.modelPoint);
        return;
      case RenderSceneInteractionMode.moveLevel:
        _handleMoveLevelStart(
          scene,
          details.modelPoint,
          pickedLevel: details.pickedLevel,
        );
        return;
      case RenderSceneInteractionMode.moveOpening:
        _handleMoveOpeningTap(scene, details.pickedObject, details.modelPoint);
        return;
      default:
        return;
    }
  }

  void _handleSceneDragUpdate(RenderSceneTapDetails details) {
    final scene = _scene;
    final point = details.modelPoint;
    if (scene == null || point == null) {
      return;
    }
    if (details.pointerCount > 1) {
      return;
    }
    switch (_interactionMode) {
      case RenderSceneInteractionMode.select:
        if (_draftMoveLevelId != null) {
          _updateMoveLevelPreview(scene: scene, point: point);
        } else {
          final target = _draftMoveTarget;
          if (target?.kindKey == 'wall') {
            _updateMoveWallPreview(scene: scene, wall: target!, point: point);
          } else if (target?.kindKey == 'door' || target?.kindKey == 'window') {
            _updateMoveOpeningPreview(
                scene: scene, opening: target!, point: point);
          } else if (target?.isFamilyInstance == true) {
            final anchor = _moveAnchorPoint;
            if (anchor != null) {
              final snapResult = FamilyWallSnapping.snapPoint(
                scene: scene,
                target: target!,
                rawPoint: point,
                anchorPoint: anchor,
                activeLevelId: _activeLevelId,
              );
              _draftMoveElementPoint = snapResult.snappedPoint;
              _viewportController.setObjectMoveDraft(
                RenderSceneObjectMoveDraft(
                  object: target,
                  delta: snapResult.snappedDelta,
                ),
              );
              if (snapResult.isSnappedToWall) {
                _editStatusMessage =
                    '${prettySceneKind(target.kind)} devorga snap bo\'ldi.';
              } else {
                _editStatusMessage =
                    '${prettySceneKind(target.kind)} ni kerakli joyga siljiting.';
              }
            } else {
              _draftMoveElementPoint = point;
            }
          }
        }
        return;
      case RenderSceneInteractionMode.moveWall:
        final target = _draftMoveTarget ?? _selectedObject(scene);
        if (target != null && target.kindKey == 'wall') {
          _updateMoveWallPreview(scene: scene, wall: target, point: point);
        }
        return;
      case RenderSceneInteractionMode.moveLevel:
        _updateMoveLevelPreview(scene: scene, point: point);
        return;
      case RenderSceneInteractionMode.moveOpening:
        final target = _draftMoveTarget ?? _selectedObject(scene);
        if (target != null &&
            (target.kindKey == 'door' || target.kindKey == 'window')) {
          _updateMoveOpeningPreview(
              scene: scene, opening: target, point: point);
        }
        return;
      case RenderSceneInteractionMode.addDoor:
      case RenderSceneInteractionMode.addWindow:
        _handleSceneHover(details);
        return;
      case RenderSceneInteractionMode.addWallOpening:
        final hostWall = _draftHostWall;
        if (hostWall != null) {
          final currentOffset = RenderSceneEditor.wallOffsetMeters(hostWall, point);
          if (currentOffset != null && currentOffset.isFinite) {
            final startOffset = _wallOpeningDragStartOffset;
            if (startOffset != null) {
              final minOff = math.min(startOffset, currentOffset);
              final maxOff = math.max(startOffset, currentOffset);
              final span = maxOff - minOff;
              if (span >= 0.15) {
                _draftOpeningWidthMeters = WallAuthoringGeometry.snapDouble(
                  span,
                  enabled: _snapDraftToGrid,
                  step: 0.1,
                );
                _draftOpeningOffsetMeters = WallAuthoringGeometry.snapDouble(
                  (minOff + maxOff) * 0.5,
                  enabled: _snapDraftToGrid,
                  step: 0.05,
                );
              } else {
                _draftOpeningOffsetMeters = WallAuthoringGeometry.snapDouble(
                  currentOffset,
                  enabled: _snapDraftToGrid,
                  step: 0.1,
                );
              }
            } else {
              _draftOpeningOffsetMeters = WallAuthoringGeometry.snapDouble(
                currentOffset,
                enabled: _snapDraftToGrid,
                step: 0.1,
              );
            }
            _syncOpeningDraft();
            _updateViewportState(() {
              _editStatusMessage =
                  'O‘yiq: ${_projectUnitSettings.formatLength(_draftOpeningWidthMeters)} × ${_projectUnitSettings.formatLength(_draftOpeningHeightMeters)}. Finish tugmasini bosing.';
            });
          }
        }
        return;
      case RenderSceneInteractionMode.addRoom:
        _updateRoomPlacementPreview(details);
        return;
      case RenderSceneInteractionMode.addWall:
      case RenderSceneInteractionMode.addFloor:
      case RenderSceneInteractionMode.addCeiling:
      case RenderSceneInteractionMode.addRoof:
      case RenderSceneInteractionMode.addStair:
        if ((_interactionMode == RenderSceneInteractionMode.addFloor ||
                _interactionMode == RenderSceneInteractionMode.addCeiling ||
                _interactionMode == RenderSceneInteractionMode.addRoof) &&
            _surfaceDrawMode == RenderSceneSurfaceDrawMode.polyline) {
          if (_editingSurfaceTarget != null ||
              _draggingSurfaceVertexIndex != null) {
            _handleBoundaryEditDragUpdate(point);
            return;
          }
          _updateSurfaceBoundarySegment(point, announce: false);
          return;
        }
        _handleSceneHover(details);
        return;
      case RenderSceneInteractionMode.addSection:
        final start = _draftSectionStart;
        if (start != null) {
          final snapped = _snapDraftToGrid ? _snapPoint(point) : point;
          _updateSectionDraftPreview(start, snapped);
        }
        return;
      default:
        return;
    }
  }

  Future<void> _handleSceneDragEnd(RenderSceneTapDetails details) async {
    switch (_interactionMode) {
      case RenderSceneInteractionMode.addWall:
        if (_wallTool.drawMode == WallDrawMode.arc) {
          // First and second endpoint gestures are provisional until release.
          // The third gesture is the only one that commits a curved wall.
          if (_wallTool.isArcFirstPointAdjustmentActive) {
            _wallTool.commitArcFirst();
            _syncWallArcDraft();
          } else if (_wallTool.isArcSecondPointAdjustmentActive) {
            _wallTool.commitArcSecond();
            _syncWallArcDraft();
          } else if (_wallTool.hasSegment &&
              _wallTool.isArcControlAdjustmentActive) {
            await _commitWallArc();
          }
          return;
        }
        _handleSceneHover(details);
        if (_wallTool.hasSegment) {
          if (_wallTool.drawMode == WallDrawMode.rectangle) {
            await _commitWallRectangle();
          } else {
            await _commitWallDraft(autoContinue: true);
          }
        }
        return;
      case RenderSceneInteractionMode.addDoor:
      case RenderSceneInteractionMode.addWindow:
        final scene = _scene;
        final hostWall = _draftHostWall;
        final draft = _viewportController.draftOpening;
        // The draft already contains the last previewed wall-local offset.
        // Do not re-pick/re-project at PointerUp: Android may deliver a
        // delayed release sample, and a fresh hit can select a neighbouring
        // wall.  Recomputing here was the source of the visible left/right
        // jump between the finger preview and the committed opening.
        _openingGestureActive = false;
        if (scene == null || hostWall == null || draft == null) return;
        if (draft.valid) {
          await _commitOpeningDraft(scene, hostWall);
        } else if (mounted) {
          _updateViewportState(() {
            _editStatusMessage = draft.message;
          });
        }
        return;
      case RenderSceneInteractionMode.addWallOpening:
        _openingGestureActive = false;
        _wallOpeningDragStartOffset = null;
        if (mounted) {
          _updateViewportState(() {
            _editStatusMessage =
                'O‘yiq uzunligi: ${_projectUnitSettings.formatLength(_draftOpeningWidthMeters)}. Balandlikni sozlang va Yakunlash (Finish) tugmasini bosing.';
          });
        }
        return;
      case RenderSceneInteractionMode.addRoom:
        _updateRoomPlacementPreview(details);
        await _commitRoomPlacement(point: details.modelPoint);
        return;
      case RenderSceneInteractionMode.addFloor:
      case RenderSceneInteractionMode.addCeiling:
      case RenderSceneInteractionMode.addRoof:
        if (_surfaceBoundaryMultiTouch || details.pointerCount > 1) {
          return;
        }
        if (_surfaceDrawMode == RenderSceneSurfaceDrawMode.polyline) {
          if (_editingSurfaceTarget != null ||
              _draggingSurfaceVertexIndex != null) {
            _handleBoundaryEditDragEnd();
            return;
          }
          await _commitSurfaceBoundarySegment(details.modelPoint);
          return;
        }
        if (_surfaceDrawMode != RenderSceneSurfaceDrawMode.rectangle) return;
        _handleSceneHover(details);
        if (SurfaceAuthoringGeometry.isUsableRectangle(
          _draftSurfaceStart,
          _draftSurfaceEnd,
        )) {
          await _confirmDraft();
        }
        return;
      case RenderSceneInteractionMode.addStair:
        // Stair paths are tap-to-place points, not one continuous drag.  The
        // viewport normally routes this mode through onSceneTap; keep this
        // guard for native/fallback gesture implementations that still emit
        // a drag end so an incomplete L/U path can never be committed.
        if (_stairTool.hasCompleteLayout) {
          await _commitStairDraft();
        } else if (mounted) {
          _updateViewportState(() {
            _editStatusMessage =
                'Stair path is incomplete: add ${_stairTool.requiredPointCount - _stairTool.pathPoints.length} more point(s).';
          });
        }
        return;
      case RenderSceneInteractionMode.addSection:
        final point = details.modelPoint;
        if (point != null && _draftSectionStart != null) {
          final snapped = _snapDraftToGrid ? _snapPoint(point) : point;
          _draftSectionEnd = snapped;
        }
        final start = _draftSectionStart;
        final end = _draftSectionEnd;
        if (start != null && end != null && start.distanceTo(end) >= 0.3) {
          await _commitSectionDraft(start, end);
        }
        return;
      case RenderSceneInteractionMode.select:
        if (_draftMoveLevelId != null && _draftWallEnd != null) {
          final repository = _engineRepository;
          final levelId = _draftMoveLevelId!;
          final elevation = _draftWallEnd!.z;
          if (_engineBackedMode && repository != null) {
            final result = await _authoringCommands.moveLevelElevation(
              levelId: levelId,
              elevationMeters: elevation,
            );
            await _applyEngineSceneResult(
              result,
              message:
                  'Level elevation updated to ${_projectUnitSettings.formatLength(elevation)}.',
            );
          } else if (_scene != null) {
            final nextScene = RenderSceneEditor.setLevelElevation(
              scene: _scene!,
              levelId: levelId,
              elevationMeters: elevation,
            );
            await _applySceneChange(
              nextScene,
              message:
                  'Level elevation updated to ${_projectUnitSettings.formatLength(elevation)}.',
            );
          }
          await _clearDraft();
        } else if (_draftMoveTarget?.kindKey == 'wall' &&
            _draftWallArcGeometry != null &&
            _draftMoveTarget?.elementId != null) {
          final wall = _draftMoveTarget!;
          final geometry = _draftWallArcGeometry!;
          final repository = _engineRepository;
          if (_engineBackedMode && repository != null) {
            final result = await _authoringCommands.setCurvedWallGeometry(
              wallId: wall.elementId!,
              geometry: geometry,
            );
            await _applyEngineSceneResult(
              result,
              message: 'Curved wall updated.',
            );
          } else if (_scene != null) {
            final nextScene = RenderSceneEditor.setCurvedWallGeometry(
              scene: _scene!,
              wall: wall,
              geometry: geometry,
            );
            await _applySceneChange(
              nextScene,
              message: 'Curved wall updated.',
              authoritative: true,
            );
          }
          await _clearDraft();
        } else if (_draftMoveTarget?.kindKey == 'wall' &&
            _draftWallStart != null &&
            _draftWallEnd != null) {
          final wall = _draftMoveTarget!;
          final repository = _engineRepository;
          if (_engineBackedMode &&
              repository != null &&
              wall.elementId != null) {
            final result = await _setWallAxisKeepingJoins(
              wall: wall,
              start: _draftWallStart!,
              end: _draftWallEnd!,
            );
            await _applyEngineSceneResult(result, message: 'Wall moved.');
          } else {
            final nextScene = RenderSceneEditor.setWallAxis(
              scene: _scene!,
              wall: wall,
              start: _draftWallStart!,
              end: _draftWallEnd!,
            );
            await _applySceneChange(nextScene, message: 'Wall moved.');
          }
          await _clearDraft();
        } else if ((_draftMoveTarget?.kindKey == 'door' ||
                _draftMoveTarget?.kindKey == 'window') &&
            _draftMoveTarget?.elementId != null) {
          final opening = _draftMoveTarget!;
          final repository = _engineRepository;
          if (_engineBackedMode && repository != null) {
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
          }
          await _clearDraft();
        } else if (_draftMoveTarget?.isFamilyInstance == true &&
            _draftMoveTarget?.elementId != null &&
            _moveAnchorPoint != null &&
            _draftMoveElementPoint != null) {
          final target = _draftMoveTarget!;
          final delta = _draftMoveElementPoint! - _moveAnchorPoint!;
          if (_engineBackedMode &&
              _engineRepository != null &&
              (delta.x.abs() > 1e-6 || delta.y.abs() > 1e-6)) {
            final result = await _authoringCommands.moveElement(
              elementId: target.elementId!,
              deltaX: delta.x,
              deltaY: delta.y,
            );
            await _applyEngineSceneResult(
              result,
              message: '${prettySceneKind(target.kind)} moved.',
            );
          }
          await _clearDraft();
        }
        return;
      case RenderSceneInteractionMode.moveWall:
      case RenderSceneInteractionMode.moveOpening:
      case RenderSceneInteractionMode.moveLevel:
        if (_draftCanConfirm) {
          await _confirmDraft();
        }
        return;
      default:
        return;
    }
  }

  Widget _buildErrorBanner(BuildContext context, String message) {
    return Container(
      width: double.infinity,
      color: const Color(0xFFFEE2E2),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Icon(Icons.error_outline, color: Color(0xFF991B1B)),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(color: Color(0xFF991B1B)),
            ),
          ),
        ],
      ),
    );
  }
}
