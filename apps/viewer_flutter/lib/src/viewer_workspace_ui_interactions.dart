// ignore_for_file: unused_element, unused_element_parameter

part of 'viewer_app.dart';

/// View range, section and pointer interaction bridge.
extension _ViewerWorkspaceInteractions on _ViewerHomePageState {
  Future<void> _setPlanViewRangeMeters(double value) async {
    if (!value.isFinite || value <= 0.05) {
      return;
    }
    _updateViewportState(() {
      _planViewRangeMeters = value.clamp(0.1, 20.0);
      _statusMessage =
          'Plan view range: ${_projectUnitSettings.formatLength(_planViewRangeMeters)}';
    });
    final scene = _scene;
    if (scene != null && _projectionMode == RenderSceneProjectionMode.topDown) {
      await _viewportController.updateRenderScene(_sceneForViewport(scene));
      await _viewportController.setVisibleKinds(_visibleKinds);
    }
  }

  Future<void> _showSectionDialog() async {
    final scene = _scene;
    if (scene == null || _workspaceBusy || !mounted) return;

    final existingNames =
        scene.sections.map((s) => s.name.trim().toLowerCase()).toSet();
    var defaultName = 'Section 1';
    for (var i = 1; i <= 50; i++) {
      if (!existingNames.contains('section $i')) {
        defaultName = 'Section $i';
        break;
      }
    }

    final nameController = TextEditingController(text: defaultName);
    var isLongitudinal = true; // true = Bo'ylama (X), false = Ko'ndalang (Y)
    var lookPositive = false; // Direction
    var positionPercent = 50.0;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        final theme = Theme.of(dialogContext);
        return StatefulBuilder(
          builder: (context, setState) {
            return AlertDialog(
              title: Row(
                children: [
                  Icon(Icons.content_cut_outlined,
                      color: theme.colorScheme.primary),
                  const SizedBox(width: 8),
                  const Text('Yangi qirqim (Section)'),
                ],
              ),
              content: SizedBox(
                width: 360,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: nameController,
                      decoration: const InputDecoration(
                        labelText: 'Qirqim nomi',
                        hintText: 'Masalan: Section 1',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      "Yo'nalish (Orientation)",
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 8),
                    SegmentedButton<bool>(
                      segments: const [
                        ButtonSegment<bool>(
                          value: true,
                          icon: Icon(Icons.swap_horiz),
                          label: Text("Bo'ylama (X)"),
                        ),
                        ButtonSegment<bool>(
                          value: false,
                          icon: Icon(Icons.swap_vert),
                          label: Text("Ko'ndalang (Y)"),
                        ),
                      ],
                      selected: {isLongitudinal},
                      onSelectionChanged: (Set<bool> newSelection) {
                        setState(() {
                          isLongitudinal = newSelection.first;
                        });
                      },
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Qarash tomoni (View direction)',
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 8),
                    SegmentedButton<bool>(
                      segments: isLongitudinal
                          ? const [
                              ButtonSegment<bool>(
                                value: false,
                                icon: Icon(Icons.arrow_downward, size: 16),
                                label: Text('Janub (South)'),
                              ),
                              ButtonSegment<bool>(
                                value: true,
                                icon: Icon(Icons.arrow_upward, size: 16),
                                label: Text('Shimol (North)'),
                              ),
                            ]
                          : const [
                              ButtonSegment<bool>(
                                value: false,
                                icon: Icon(Icons.arrow_forward, size: 16),
                                label: Text('Sharq (East)'),
                              ),
                              ButtonSegment<bool>(
                                value: true,
                                icon: Icon(Icons.arrow_back, size: 16),
                                label: Text("G'arb (West)"),
                              ),
                            ],
                      selected: {lookPositive},
                      onSelectionChanged: (Set<bool> newSelection) {
                        setState(() {
                          lookPositive = newSelection.first;
                        });
                      },
                    ),
                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          "Kesim o'rni (Joylashuv)",
                          style: theme.textTheme.labelMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          '${positionPercent.round()}%',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.primary,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                    Slider(
                      value: positionPercent,
                      min: 10,
                      max: 90,
                      divisions: 16,
                      label: '${positionPercent.round()}%',
                      onChanged: (val) {
                        setState(() {
                          positionPercent = val;
                        });
                      },
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(false),
                  child: const Text('Bekor qilish'),
                ),
                FilledButton.icon(
                  onPressed: () => Navigator.of(dialogContext).pop(true),
                  icon: const Icon(Icons.check, size: 18),
                  label: const Text('Yaratish'),
                ),
              ],
            );
          },
        );
      },
    );

    if (confirmed != true || !mounted) return;

    final trimmedName = nameController.text.trim().isEmpty
        ? defaultName
        : nameController.text.trim();

    final margin =
        math.max(scene.bounds.width, scene.bounds.depth) * 0.08 + 0.5;
    final ratio = (positionPercent / 100.0).clamp(0.05, 0.95);

    RenderScenePoint start;
    RenderScenePoint end;

    if (isLongitudinal) {
      final y = scene.bounds.min.y + scene.bounds.depth * ratio;
      if (!lookPositive) {
        // Look South (start.x < end.x => rawDx > 0)
        start = RenderScenePoint(x: scene.bounds.min.x - margin, y: y, z: 0);
        end = RenderScenePoint(x: scene.bounds.max.x + margin, y: y, z: 0);
      } else {
        // Look North (start.x > end.x => rawDx < 0)
        start = RenderScenePoint(x: scene.bounds.max.x + margin, y: y, z: 0);
        end = RenderScenePoint(x: scene.bounds.min.x - margin, y: y, z: 0);
      }
    } else {
      final x = scene.bounds.min.x + scene.bounds.width * ratio;
      if (!lookPositive) {
        // Look East (start.y < end.y => rawDy > 0)
        start = RenderScenePoint(x: x, y: scene.bounds.min.y - margin, z: 0);
        end = RenderScenePoint(x: x, y: scene.bounds.max.y + margin, z: 0);
      } else {
        // Look West (start.y > end.y => rawDy < 0)
        start = RenderScenePoint(x: x, y: scene.bounds.max.y + margin, z: 0);
        end = RenderScenePoint(x: x, y: scene.bounds.min.y - margin, z: 0);
      }
    }

    final newSection = RenderSceneSection(
      name: trimmedName,
      start: start,
      end: end,
    );

    final nextScene =
        RenderSceneEditor.addSection(scene: scene, section: newSection);
    _updateViewportState(() {
      _scene = nextScene;
      _projectHasChanges = true;
      _statusMessage = '${newSection.name} yaratildi';
    });

    await _viewportController.updateRenderScene(_sceneForViewport(nextScene));
    await _openSectionViewTab(newSection);
  }

  Future<void> _deleteSection(RenderSceneSection section) async {
    final scene = _scene;
    if (scene == null || _workspaceBusy || !mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text("Qirqimni o'chirish: ${section.name}"),
        content: Text(
          'Haqiqatan ham "${section.name}" qirqimini loyihadan o\'chirmoqchimisiz?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Bekor qilish'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
            ),
            child: const Text("O'chirish"),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    unawaited(_closeOpenedViewTab('section-${section.name}'));
    final nextScene = RenderSceneEditor.removeSection(
      scene: scene,
      sectionName: section.name,
    );
    _updateViewportState(() {
      _scene = nextScene;
      if (_activeSectionView?.name == section.name) {
        _activeSectionView = null;
      }
      _projectHasChanges = true;
      _statusMessage = "${section.name} o'chirildi";
    });
    if (_activeSectionView == null) {
      await _viewportController.setSectionView(null);
    }
    await _viewportController.updateRenderScene(_sceneForViewport(nextScene));
  }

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
        if (details.pickedObject != null) {
          final object = details.pickedObject!;
          if (object.kindKey == 'wall') {
            unawaited(_handleMoveWallTap(scene, object, details.modelPoint));
          } else if (object.kindKey == 'door' || object.kindKey == 'window') {
            unawaited(_handleMoveOpeningTap(scene, object, details.modelPoint));
          } else if (object.kindKey == 'column' ||
              object.kindKey == 'proxy' ||
              object.kindKey == 'furniture' ||
              object.kindKey == 'fixture' ||
              object.kindKey == 'casework' ||
              object.kindKey == 'generic' ||
              object.metadata.containsKey('family_asset_id') ||
              object.metadata.containsKey('property.family_asset_id')) {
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
          } else if (target?.kindKey == 'column' ||
              target?.kindKey == 'proxy') {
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
          _updateSurfaceBoundarySegment(point, announce: false);
          return;
        }
        _handleSceneHover(details);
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
        } else if ((_draftMoveTarget?.kindKey == 'column' ||
                _draftMoveTarget?.kindKey == 'proxy') &&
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
