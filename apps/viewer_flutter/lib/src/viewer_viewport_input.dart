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
      case RenderSceneInteractionMode.addWallOpening:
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
      case RenderSceneInteractionMode.addSection:
        await _handleAddSectionTap(modelPoint);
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
      case RenderSceneInteractionMode.addWallOpening:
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
      case RenderSceneInteractionMode.addSection:
        final start = _draftSectionStart;
        if (start == null) return;
        final snapped =
            _snapDraftToGrid ? _snapPoint(modelPoint) : modelPoint;
        if (_draftSectionEnd == snapped) return;
        _updateSectionDraftPreview(start, snapped);
        return;
    }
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
    if (_interactionMode != RenderSceneInteractionMode.addWallOpening &&
        openingDraft != null &&
        openingDraft.valid) {
      await _commitOpeningDraft(scene, hostWall);
    }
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
    double tolerance = 0.65,
  }) {
    if (scene.sections.isEmpty) return null;
    final sections = scene.sections;
    RenderSceneSection? best;
    var bestDist = tolerance;
    for (final section in sections) {
      // In architectural CAD (Revit/ArchiCAD), section views are only opened
      // by tapping the round head or tail bubble marker, never by clicking
      // the middle of the cut line across rooms.
      final dxStart = modelPoint.x - section.start.x;
      final dyStart = modelPoint.y - section.start.y;
      final distStart = math.sqrt(dxStart * dxStart + dyStart * dyStart);

      final dxEnd = modelPoint.x - section.end.x;
      final dyEnd = modelPoint.y - section.end.y;
      final distEnd = math.sqrt(dxEnd * dxEnd + dyEnd * dyEnd);

      final minDist = math.min(distStart, distEnd);
      if (minDist < bestDist) {
        bestDist = minDist;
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
