part of 'viewer_app.dart';

/// Surface drafting, snapping and footprint handling.
extension _ViewerViewportSurfaceEditing on _ViewerHomePageState {
  double _levelElevationForActiveSurface(RenderScene scene) {
    return scene.levelById(_activeLevelId)?.elevationMeters ??
        (_activeLevelId == null ? 0.0 : _draftFloorTopElevationMeters);
  }

  /// Repairs the current touch-drawn wall boundary without guessing a room
  /// rectangle. Native auto-join handles small endpoint noise first; the
  /// bounded geometry pass then trims/extends only the closest selected (or
  /// active-level) endpoint pairs. The operation stays atomic per pair and
  /// leaves ambiguous/long gaps for an explicit user Trim/Extend action.
  Future<void> _repairWallJoins() async {
    final repository = _engineRepository;
    if (!_engineBackedMode || repository == null || _activeLevelId == null) {
      _updateViewportState(() {
        _editStatusMessage = 'Wall repair requires the Android native engine.';
      });
      return;
    }

    final pickedIds =
        _surfaceDrawMode == RenderSceneSurfaceDrawMode.pickWalls &&
                _draftSurfaceWallIds.isNotEmpty
            ? _draftSurfaceWallIds.toSet()
            : null;
    var scene = _scene;
    if (scene == null) return;
    var repairs = 0;
    var skipped = 0;
    final excludedPairs = <String>{};
    final maximumSuccessfulRepairs = pickedIds == null ? 8 : 1;
    try {
      var result = await _authoringCommands.autoJoinWalls();
      await _applyEngineSceneResult(
        result,
        message: 'Wall joins checked.',
      );
      scene = result.scene;

      // A noisy hand-drawn corner can be larger than the native join
      // tolerance but still be an obvious endpoint-to-endpoint repair. Apply
      // a small bounded number so a dense plan cannot cascade unexpectedly.
      for (var attempt = 0;
          attempt < 16 && repairs < maximumSuccessfulRepairs && scene != null;
          attempt++) {
        final candidate = WallRepairGeometry.bestCandidate(
          scene,
          wallIds: pickedIds,
          levelId: _activeLevelId,
          excludedPairs: excludedPairs,
        );
        if (candidate == null) break;
        try {
          result = await _authoringCommands.trimExtendWalls(
            firstWallId: candidate.firstWallId,
            firstUsesStart: candidate.firstEndpoint == PlanSketchEndpoint.start,
            secondWallId: candidate.secondWallId,
            secondUsesStart:
                candidate.secondEndpoint == PlanSketchEndpoint.start,
          );
          repairs++;
          await _applyEngineSceneResult(
            result,
            message: 'Wall gap repaired ($repairs).',
          );
          scene = result.scene;
        } catch (_) {
          // The engine can reject a geometrically plausible pair when the
          // operation would leave one wall too short. Skip only that pair and
          // keep looking for other safe repairs in the same boundary.
          excludedPairs.add(candidate.key);
          skipped++;
        }
      }

      // Recompute rooms after the topology pass so Auto Room immediately sees
      // the repaired graph. This also refreshes the room preview under the
      // user's finger without leaving the Floor/Ceiling tool.
      result = await _authoringCommands.detectRooms();
      await _applyEngineSceneResult(
        result,
        message: repairs == 0
            ? skipped == 0
                ? 'Wall joins are ready. No unsafe gap was found.'
                : '$skipped unsafe pair(s) skipped; room boundaries updated.'
            : '$repairs ta wall gap tuzatildi'
                '${skipped == 0 ? '' : ', $skipped pair(s) skipped'}; room boundaries updated.',
      );
      scene = result.scene;
      if (_surfaceDrawMode == RenderSceneSurfaceDrawMode.pickWalls &&
          scene != null) {
        _syncSurfaceDraftFromWalls(scene);
      }
      if (!mounted) return;
      _updateViewportState(() {
        _editStatusMessage = _draftCanConfirm
            ? 'Contour closed. Use Finish or Auto Room.'
            : repairs == 0
                ? 'Contour is open. Tap the two closest wall endpoints or use Trim / Extend.'
                : 'Contour is open. Use Trim / Extend to close the remaining gap.';
      });
    } catch (error) {
      if (!mounted) return;
      _updateViewportState(() {
        _editStatusMessage = 'Wall repair failed: $error';
        _statusMessage = _editStatusMessage;
      });
    }
  }

  void _syncSurfaceDraftPreview() {
    final kind = _surfaceKindKey();
    final points = SurfaceAuthoringGeometry.previewPoints(
      mode: _surfaceDrawMode,
      start: _draftSurfaceStart,
      end: _draftSurfaceEnd,
      points: _draftSurfacePoints,
      cursor: _surfaceDrawMode == RenderSceneSurfaceDrawMode.polyline
          ? _draftSurfaceEnd
          : null,
      boundaryClosed: _surfaceTool.boundaryClosed,
    );
    if (points.isNotEmpty) {
      _viewportController.setSurfaceDraft(
        RenderSceneSurfaceDraft(
          kind: kind,
          points: points,
          closed: SurfaceAuthoringGeometry.previewIsClosed(
            mode: _surfaceDrawMode,
            points: points,
            boundaryClosed: _surfaceTool.boundaryClosed,
          ),
          boundarySketch:
              _surfaceDrawMode == RenderSceneSurfaceDrawMode.polyline,
          committedPointCount:
              _surfaceDrawMode == RenderSceneSurfaceDrawMode.polyline
                  ? _draftSurfacePoints.length
                  : null,
        ),
      );
      return;
    }
    _viewportController.setSurfaceDraft(null);
  }

  RenderScenePoint _surfaceBoundarySnap(RenderScenePoint rawPoint) {
    final wallSnap = _wallSnapIndexFor();
    if (wallSnap != null) {
      final wallPoint = WallAuthoringGeometry.snapBoundaryPointToWalls(
        rawPoint,
        snapIndex: wallSnap,
      );
      if (wallPoint != null) return wallPoint;
    }
    // Boundary authoring must not fall back to a wall centre-line endpoint.
    // If no inner/outer corner is close enough, keep only the existing grid
    // rule and leave the point where the user actually drew it.
    return _snapDraftToGrid ? _snapPoint(rawPoint) : rawPoint;
  }

  /// Starts one live, straight boundary segment. Only the first touch of the
  /// entire contour is committed immediately; every later touch is previewed
  /// until the finger is released.
  void _beginSurfaceBoundarySegment(RenderScenePoint? rawPoint) {
    if (rawPoint == null || _surfaceTool.boundaryClosed) return;

    final snapped = _surfaceBoundarySnap(rawPoint);
    final points = _draftSurfacePoints;
    if (points.isEmpty) {
      _updateViewportState(() {
        _draftSurfaceWallIds.clear();
        points.add(snapped);
        _draftSurfaceStart = snapped;
        _draftSurfaceEnd = snapped;
        _editStatusMessage =
            'Boundary start set. Drag the first straight segment.';
      });
    } else {
      _draftSurfaceEnd = snapped;
      _updateViewportState(() {
        _editStatusMessage =
            'Drag the next straight boundary segment, then release.';
      });
    }
    _syncSurfaceDraftPreview();
  }

  /// Keeps the current segment as a single live cursor point. This runs for
  /// every pointer move, so no model point is allocated for finger jitter.
  void _updateSurfaceBoundarySegment(
    RenderScenePoint? rawPoint, {
    bool announce = true,
  }) {
    if (rawPoint == null || _surfaceTool.boundaryClosed) return;

    final points = _draftSurfacePoints;
    if (points.isEmpty) {
      _beginSurfaceBoundarySegment(rawPoint);
      return;
    }

    _draftSurfaceEnd = _surfaceBoundarySnap(rawPoint);
    if (announce) {
      _updateViewportState(() {
        _editStatusMessage = 'Release to place this straight boundary segment.';
      });
    }
    _syncSurfaceDraftPreview();
  }

  /// Commits exactly one endpoint for the current finger gesture. Releasing
  /// near the first point closes the contour and auto-finishes the draft.
  Future<void> _commitSurfaceBoundarySegment(RenderScenePoint? rawPoint) async {
    if (rawPoint == null || _surfaceTool.boundaryClosed) return;

    final points = _draftSurfacePoints;
    if (points.isEmpty) {
      _beginSurfaceBoundarySegment(rawPoint);
      return;
    }

    final snapped = _surfaceBoundarySnap(rawPoint);
    final first = points.firstOrNull;
    if (first != null &&
        points.length >= 3 &&
        SurfaceAuthoringGeometry.isNearFirstPoint(
          points,
          snapped,
          toleranceMeters: 1.2,
        )) {
      _draftSurfaceEnd = first;
      if (!_surfaceTool.boundaryClosed) {
        _toggleBoundaryClosed();
      }
      _syncSurfaceDraftPreview();
      if (_draftCanConfirm) {
        await _confirmDraft();
      }
      return;
    }

    final previous = points.last;
    if (PlanSketchGeometry.planDistance(previous, snapped) <
        PlanSketchGeometry.minimumSegmentMeters) {
      _draftSurfaceEnd = previous;
      _syncSurfaceDraftPreview();
      _updateViewportState(() {
        _editStatusMessage =
            'Segment juda qisqa. Barmoqni keyingi burchakkacha torting.';
      });
      return;
    }

    _updateViewportState(() {
      points.add(snapped);
      _draftSurfaceEnd = snapped;
      _editStatusMessage = points.length < 3
          ? 'Segment added. Drag the next boundary segment.'
          : 'Boundary segment added. Continue around the room or close it.';
    });
    _syncSurfaceDraftPreview();
  }

  List<RenderScenePoint> _surfaceProfilePointsForCommit() {
    return SurfaceAuthoringGeometry.profilePoints(
      mode: _surfaceDrawMode,
      start: _draftSurfaceStart,
      end: _draftSurfaceEnd,
      points: _draftSurfacePoints,
    );
  }

  RenderSceneObject? _resolveHostWall(
    RenderScene scene,
    RenderSceneObject? tappedObject,
  ) {
    if (tappedObject != null && tappedObject.kindKey == 'wall') {
      return tappedObject;
    }

    final selected = _selectedObject(scene);
    if (selected != null && selected.kindKey == 'wall') {
      return selected;
    }

    return _draftHostWall;
  }

  RenderScenePoint _snapPoint(RenderScenePoint point, [double? step]) {
    return WallAuthoringGeometry.snapPoint(
      point,
      enabled: _snapDraftToGrid,
      stepMeters: step ?? _gridStepMeters,
    );
  }

  WallSnapIndex? _wallSnapIndexFor({int? excludeWallId}) {
    final scene = _scene;
    if (scene == null) return null;
    var levelId = _activeLevelId;
    if (excludeWallId != null) {
      for (final object in scene.objects) {
        if (object.kindKey == 'wall' && object.elementId == excludeWallId) {
          levelId = object.levelId ?? levelId;
          break;
        }
      }
    }
    if (_wallSnapIndexScene == scene &&
        _wallSnapIndexLevelId == levelId &&
        _wallSnapIndexExcludeWallId == excludeWallId) {
      return _wallSnapIndex;
    }
    _wallSnapIndexScene = scene;
    _wallSnapIndexLevelId = levelId;
    _wallSnapIndexExcludeWallId = excludeWallId;
    _wallSnapIndex = WallSnapIndex.fromScene(
      scene,
      levelId: levelId,
      excludeWallId: excludeWallId,
    );
    return _wallSnapIndex;
  }

  RenderScenePoint _draftLinePoint({
    required RenderScenePoint rawPoint,
    required RenderScenePoint? referenceStart,
    bool useOrthogonalSnap = true,
    int? excludeWallId,
  }) {
    final tolerance = (_settings.snapTolerancePixels / 40.0).clamp(0.1, 1.0);
    return WallAuthoringGeometry.resolveLineEndpoint(
      rawPoint: rawPoint,
      referenceStart: referenceStart,
      scene: _scene,
      activeLevelId: _activeLevelId,
      snapToGrid: _snapDraftToGrid,
      gridStepMeters: _gridStepMeters,
      snapToleranceMeters: tolerance,
      endpointSnap: _settings.snappingEnabled && _settings.endpointSnap,
      midpointSnap: _settings.snappingEnabled && _settings.midpointSnap,
      projectionMode: _projectionMode,
      useOrthogonalSnap: useOrthogonalSnap && _settings.snappingEnabled,
      wallOrthogonalSnap:
          _interactionMode == RenderSceneInteractionMode.addWall ||
              _interactionMode == RenderSceneInteractionMode.moveWall,
      excludeWallId: excludeWallId,
      snapIndex: (_interactionMode == RenderSceneInteractionMode.addWall ||
              _interactionMode == RenderSceneInteractionMode.moveWall)
          ? _wallSnapIndexFor(excludeWallId: excludeWallId)
          : null,
    );
  }

  /// Resolves a wall-tool point according to the active construction mode.
  /// Straight walls use endpoint/orthogonal snapping; Rectangle needs the
  /// unmodified second corner so both X and Y dimensions remain available.
  RenderScenePoint _wallDraftPoint({
    required RenderScenePoint rawPoint,
    required RenderScenePoint? referenceStart,
  }) {
    if (_wallTool.drawMode == WallDrawMode.rectangle ||
        _wallTool.drawMode == WallDrawMode.arc) {
      return WallAuthoringGeometry.snapPoint(
        rawPoint,
        enabled: _snapDraftToGrid,
        stepMeters: WallAuthoringGeometry.wallGridStepMeters,
      );
    }
    return _draftLinePoint(
      rawPoint: rawPoint,
      referenceStart: referenceStart,
    );
  }

  double _snapDouble(double value, double step) {
    return WallAuthoringGeometry.snapDouble(
      value,
      enabled: _snapDraftToGrid,
      step: step,
    );
  }


  Future<void> _commitOpeningDraft(
    RenderScene scene,
    RenderSceneObject hostWall,
  ) async {
    if (RenderSceneEditor.isGlassWall(scene, hostWall)) {
      _updateViewportState(() {
        _editStatusMessage = RenderSceneQueries.glassWallOpeningMessage;
      });
      _viewportController.setOpeningDraft(null);
      return;
    }

    final openingDraft = _viewportController.draftOpening;
    if (openingDraft != null && !openingDraft.valid) {
      _updateViewportState(() {
        _editStatusMessage = openingDraft.message;
      });
      return;
    }

    final offset = _draftOpeningOffsetMeters;
    final repository = _engineRepository;
    final isWallOpening =
        _interactionMode == RenderSceneInteractionMode.addWallOpening;
    final isDoor = _interactionMode == RenderSceneInteractionMode.addDoor;
    final kindName = isWallOpening
        ? 'Wall opening'
        : (isDoor ? 'Door' : 'Window');

    if (_engineBackedMode && repository != null && hostWall.elementId != null) {
      try {
        final result = isWallOpening
            ? (_draftOpeningSillHeightMeters > 0
                ? await _authoringCommands.createWindow(
                    name: 'Wall Opening',
                    hostWallId: hostWall.elementId!,
                    offsetMeters: offset,
                    widthMeters: _draftOpeningWidthMeters,
                    heightMeters: _draftOpeningHeightMeters,
                    sillHeightMeters: _draftOpeningSillHeightMeters,
                  )
                : await _authoringCommands.createDoor(
                    name: 'Wall Opening',
                    hostWallId: hostWall.elementId!,
                    offsetMeters: offset,
                    widthMeters: _draftOpeningWidthMeters,
                    heightMeters: _draftOpeningHeightMeters,
                  ))
            : (isDoor
                ? await _authoringCommands.createDoor(
                    name: 'Door',
                    hostWallId: hostWall.elementId!,
                    offsetMeters: offset,
                    widthMeters: _draftOpeningWidthMeters,
                    heightMeters: _draftOpeningHeightMeters,
                  )
                : await _authoringCommands.createWindow(
                    name: 'Window',
                    hostWallId: hostWall.elementId!,
                    offsetMeters: offset,
                    widthMeters: _draftOpeningWidthMeters,
                    heightMeters: _draftOpeningHeightMeters,
                    sillHeightMeters: _draftOpeningSillHeightMeters,
                  ));
        await _applyEngineSceneResult(
          result,
          message: '$kindName created.',
        );
        await _clearDraft();
      } catch (error) {
        // Native overlap/host validation is expected user feedback, not an
        // unhandled pointer-future exception. Keep the draft alive so the
        // user can move the opening and retry without losing the preview.
        if (mounted) {
          _updateViewportState(() {
            _editStatusMessage =
                '$kindName could not be created: $error';
          });
        }
      }
      return;
    }
    final nextScene = isWallOpening
        ? RenderSceneEditor.addWallOpening(
            scene: scene,
            hostWall: hostWall,
            offsetMeters: offset,
            widthMeters: _draftOpeningWidthMeters,
            heightMeters: _draftOpeningHeightMeters,
            sillHeightMeters: _draftOpeningSillHeightMeters,
            levelId: hostWall.levelId ?? _activeLevelId,
          )
        : (isDoor
            ? RenderSceneEditor.addDoor(
                scene: scene,
                hostWall: hostWall,
                offsetMeters: offset,
                widthMeters: _draftOpeningWidthMeters,
                heightMeters: _draftOpeningHeightMeters,
                levelId: hostWall.levelId ?? _activeLevelId,
              )
            : RenderSceneEditor.addWindow(
                scene: scene,
                hostWall: hostWall,
                offsetMeters: offset,
                widthMeters: _draftOpeningWidthMeters,
                heightMeters: _draftOpeningHeightMeters,
                sillHeightMeters: _draftOpeningSillHeightMeters,
                levelId: hostWall.levelId ?? _activeLevelId,
              ));
    await _applySceneChange(
      nextScene,
      message: '$kindName created.',
    );
    final created =
        nextScene.objects.isNotEmpty ? nextScene.objects.last : null;
    if (created != null) {
      await _viewportController.selectElement(created.elementId?.toString());
      await _viewportController.highlightElement(created.elementId?.toString());
    }
    await _clearDraft();
  }

  void _syncOpeningDraft() {
    final hostWall = _draftHostWall;
    if (hostWall == null) {
      _viewportController.setOpeningDraft(null);
      return;
    }

    final offset = _draftOpeningOffsetMeters;
    final kind = _interactionMode == RenderSceneInteractionMode.addDoor ||
            (_interactionMode == RenderSceneInteractionMode.moveOpening &&
                _draftMoveTarget?.kindKey == 'door')
        ? 'Door'
        : 'Window';
    final sillHeight = kind == 'Window' ? _draftOpeningSillHeightMeters : 0.0;
    final valid = OpeningAuthoringGeometry.isValid(
      hostWall: hostWall,
      offsetMeters: offset,
      widthMeters: _draftOpeningWidthMeters,
      heightMeters: _draftOpeningHeightMeters,
      sillHeightMeters: sillHeight,
    );
    final validationMessage = OpeningAuthoringGeometry.validationMessage(
      hostWall: hostWall,
      offsetMeters: offset,
      widthMeters: _draftOpeningWidthMeters,
      heightMeters: _draftOpeningHeightMeters,
      sillHeightMeters: sillHeight,
    );

    _viewportController.setOpeningDraft(
      RenderSceneOpeningDraft(
        kind: kind,
        hostWallId: hostWall.elementId,
        offsetMeters: offset,
        widthMeters: _draftOpeningWidthMeters,
        heightMeters: _draftOpeningHeightMeters,
        sillHeightMeters: sillHeight,
        valid: valid,
        message: valid
            ? 'Ready to create $kind.'
            : (validationMessage ?? 'Adjust the opening dimensions.'),
      ),
    );
  }

  void _syncSurfaceDraftFromWalls(RenderScene scene) {
    // Tablet touch authoring can leave a small endpoint gap even when the
    // wall faces visibly meet. Try the precise topology first, then a
    // bounded architectural tolerance so Finish is not disabled for a room
    // whose walls were drawn with a finger. The fallback still requires all
    // picked segments to form one closed loop; it cannot create a bounding
    // rectangle from an incomplete selection.
    final selectedWallIds = _draftSurfaceWallIds.toSet();
    final rawPolygon = SurfaceAuthoringGeometry.wallBoundaryPolygon(
          scene,
          _draftSurfaceWallIds,
          toleranceMeters: 0.45,
        ) ??
        SurfaceAuthoringGeometry.wallBoundaryPolygon(
          scene,
          _draftSurfaceWallIds,
          toleranceMeters: 1.5,
        ) ??
        _roomPolygonForPickedWalls(scene, selectedWallIds);
    if (rawPolygon != null && rawPolygon.length >= 3) {
      final polygon = (_interactionMode == RenderSceneInteractionMode.addRoof &&
              _surfaceTool.roofOverhangMeters > 0.0)
          ? SurfaceAuthoringGeometry.offsetPolygon(
              rawPolygon,
              _surfaceTool.roofOverhangMeters,
            )
          : rawPolygon;
      _viewportController.setSurfaceDraft(
        RenderSceneSurfaceDraft(
          kind: _surfaceKindKey(),
          points: polygon,
          closed: true,
        ),
      );
      return;
    }
    // Pick Walls must never fall back to the union bounding rectangle. A
    // two-wall partial selection is not a room footprint and would silently
    // create the wrong floor for L-, U- or angled plans.
    _draftSurfaceStart = null;
    _draftSurfaceEnd = null;
    _viewportController.setSurfaceDraft(null);
  }

  List<RenderScenePoint>? _roomPolygonForPickedWalls(
    RenderScene scene,
    Set<int> selectedWallIds,
  ) {
    if (selectedWallIds.length < 3) return null;
    for (final room
        in scene.objects.where((object) => object.kindKey == 'room')) {
      final roomWallIds = RenderSceneEditor.roomBoundaryWallIds(room).toSet();
      if (roomWallIds.length != selectedWallIds.length ||
          !roomWallIds.containsAll(selectedWallIds)) {
        continue;
      }
      final polygon = RenderSceneEditor.roomBoundaryPolygon(
        scene,
        room,
        toleranceMeters: 1.5,
      );
      if (polygon != null && polygon.length >= 3) {
        return polygon;
      }
    }
    return null;
  }

  /// Activates 2D sketch mode to reshape an existing Floor, Ceiling or Roof.
  Future<void> _startEditingSurfaceBoundary(RenderSceneObject object) async {
    final points = SurfaceAuthoringGeometry.extractSurfaceFootprint(object);
    if (points.length < 3) return;

    final targetMode = switch (object.kindKey) {
      'roof' => RenderSceneInteractionMode.addRoof,
      'ceiling' => RenderSceneInteractionMode.addCeiling,
      _ => RenderSceneInteractionMode.addFloor,
    };

    if (_projectionMode != RenderSceneProjectionMode.topDown) {
      await _setProjectionMode(RenderSceneProjectionMode.topDown);
    }

    if (object.levelId != null && _scene != null) {
      final lvl = _scene!.levelById(object.levelId!);
      if (lvl != null) {
        await _selectLevel(lvl);
      }
    }

    await _setInteractionMode(targetMode);

    _updateViewportState(() {
      _editingSurfaceTarget = object;
      _draggingSurfaceVertexIndex = null;
      _surfaceDrawMode = RenderSceneSurfaceDrawMode.polyline;
      _surfaceTool.drawMode = RenderSceneSurfaceDrawMode.polyline;
      _surfaceTool.replacePoints(points);
      _surfaceTool.closeBoundary();
      _draftSurfaceStart = points.firstOrNull;
      _draftSurfaceEnd = points.firstOrNull;
      _editStatusMessage =
          'Chegara tahrirlanmoqda: burchak nuqtalarini yoki chiziqlarni torting. Yakunlash uchun Saqlash (Finish) tugmasini bosing.';
      _statusMessage = _editStatusMessage;
    });

    _syncSurfaceDraftPreview();
  }

  /// Activates opening drawing mode on a selected host wall.
  Future<void> _startWallOpeningAuthoring(RenderSceneObject hostWall) async {
    final scene = _scene;
    if (scene != null && RenderSceneQueries.isGlassWall(scene, hostWall)) {
      _updateViewportState(() {
        _editStatusMessage = RenderSceneQueries.glassWallOpeningMessage;
      });
      return;
    }

    if (_projectionMode != RenderSceneProjectionMode.topDown) {
      await _setProjectionMode(RenderSceneProjectionMode.topDown);
    }

    if (hostWall.levelId != null && scene != null) {
      final lvl = scene.levelById(hostWall.levelId!);
      if (lvl != null) {
        await _selectLevel(lvl);
      }
    }

    final wallLength = RenderSceneEditor.wallLength(hostWall) ?? 3.0;
    final wallHeight = RenderSceneEditor.wallHeight(hostWall) ?? 2.7;
    final initialWidth = math.min(1.2, math.max(0.6, wallLength * 0.4));
    final initialHeight = math.min(2.1, wallHeight);
    final initialOffset = wallLength * 0.5;

    _draftOpeningWidthMeters = initialWidth;
    _draftOpeningHeightMeters = initialHeight;
    _draftOpeningSillHeightMeters = 0.0;
    _draftOpeningOffsetMeters = initialOffset;
    _draftHostWall = hostWall;

    await _setInteractionMode(RenderSceneInteractionMode.addWallOpening);

    _updateViewportState(() {
      _draftHostWall = hostWall;
      _draftOpeningWidthMeters = initialWidth;
      _draftOpeningHeightMeters = initialHeight;
      _draftOpeningSillHeightMeters = 0.0;
      _draftOpeningOffsetMeters = initialOffset;
      _editStatusMessage =
          'Devorda o‘yiq uzunligini chizing yoki sozlang va Yakunlash (Finish) tugmasini bosing.';
      _statusMessage = _editStatusMessage;
    });

    _syncOpeningDraft();
  }

  void _handleBoundaryEditDragStart(RenderScenePoint point) {
    final points = _draftSurfacePoints;
    if (points.isEmpty) return;

    // 1. Check if user grabbed an existing vertex handle
    int? bestVertexIndex;
    double bestVertexDist = 0.65;
    for (var i = 0; i < points.length; i++) {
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

    // 2. Check if user grabbed a line segment (edge)
    int? bestEdgeIndex;
    double bestEdgeDist = 0.45;
    for (var i = 0; i < points.length; i++) {
      final p1 = points[i];
      final p2 = points[(i + 1) % points.length];
      final dist = _distanceToLineSegment2D(point.x, point.y, p1.x, p1.y, p2.x, p2.y);
      if (dist < bestEdgeDist) {
        bestEdgeDist = dist;
        bestEdgeIndex = i;
      }
    }
    if (bestEdgeIndex != null) {
      final snapped = _surfaceBoundarySnap(point);
      final insertIndex = bestEdgeIndex + 1;
      points.insert(insertIndex, snapped);
      _draggingSurfaceVertexIndex = insertIndex;
      _syncSurfaceDraftPreview();
      _updateViewportState(() {
        _editStatusMessage = 'Chiziqda yangi burchak nuqtasi yaratildi va siljitilmoqda.';
      });
    }
  }

  void _handleBoundaryEditDragUpdate(RenderScenePoint point) {
    final idx = _draggingSurfaceVertexIndex;
    if (idx != null && idx >= 0 && idx < _draftSurfacePoints.length) {
      final snapped = _surfaceBoundarySnap(point);
      _draftSurfacePoints[idx] = snapped;
      if (idx == 0) {
        _draftSurfaceStart = snapped;
      }
      if (idx == _draftSurfacePoints.length - 1) {
        _draftSurfaceEnd = snapped;
      }
      _syncSurfaceDraftPreview();
      _updateViewportState(() {
        _editStatusMessage =
            '${idx + 1}-nuqta: (${snapped.x.toStringAsFixed(2)}, ${snapped.y.toStringAsFixed(2)})';
      });
    }
  }

  void _handleBoundaryEditDragEnd() {
    if (_draggingSurfaceVertexIndex != null) {
      _draggingSurfaceVertexIndex = null;
      if (_draftSurfacePoints.isNotEmpty) {
        _draftSurfaceEnd = _draftSurfacePoints.last;
      }
      _syncSurfaceDraftPreview();
      _updateViewportState(() {
        _editStatusMessage =
            'Chegara o‘zgartirildi. Keyingi nuqtani chizing yoki Yakunlang.';
      });
    }
  }

  Future<void> _commitEditingSurfaceBoundary() async {
    final target = _editingSurfaceTarget;
    final scene = _scene;
    if (target == null || scene == null) {
      await _clearDraft();
      return;
    }
    final points = List<RenderScenePoint>.from(_draftSurfacePoints);
    if (points.length < 3) {
      _updateViewportState(() {
        _editStatusMessage = 'Chegara kamida 3 ta nuqtadan iborat bo‘lishi kerak.';
      });
      return;
    }

    final repository = _engineRepository;
    final targetElementId = target.elementId;

    if (_engineBackedMode && repository != null && _activeLevelId != null) {
      try {
        final rawAssembly = target.metadata['assembly_id'] ?? target.metadata['assemblyId'];
        final parsedAssembly = rawAssembly is int
            ? rawAssembly
            : (rawAssembly is num
                ? rawAssembly.toInt()
                : int.tryParse(rawAssembly?.toString() ?? ''));
        final assemblyId = parsedAssembly ??
            (_interactionMode == RenderSceneInteractionMode.addRoof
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
                        ) ?? 0));

        final rawRoofType = target.metadata['roof_type'];
        final roofType = rawRoofType is int
            ? rawRoofType
            : (rawRoofType is num
                ? rawRoofType.toInt()
                : (int.tryParse(rawRoofType?.toString() ?? '') ?? 0));

        final rawThickness = target.metadata['thickness_meters'] ??
            target.metadata['thickness'];
        final thickness = rawThickness is num
            ? rawThickness.toDouble()
            : (double.tryParse(rawThickness?.toString() ?? '') ??
                _draftSurfaceThicknessMeters);

        final rawOffset = target.metadata['vertical_offset_meters'] ??
            target.metadata['vertical_offset'] ??
            target.metadata['elevation_offset'];
        final verticalOffset = rawOffset is num
            ? rawOffset.toDouble()
            : (double.tryParse(rawOffset?.toString() ?? '') ?? 0.0);

        final result = await _authoringCommands.createProfile(
          targetKind: _surfaceTargetKind(),
          draftMode: 0,
          levelId: target.levelId ?? _activeLevelId!,
          points: points,
          wallIds: const <int>[],
          closed: true,
          thicknessMeters: thickness,
          heightMeters: _draftSurfaceHeightMeters,
          verticalOffsetMeters: verticalOffset,
          assemblyId: assemblyId,
          roofType: roofType,
        );

        final createdId = _authoringCommands.lastCreatedElementId;
        if (targetElementId != null && targetElementId != createdId) {
          try {
            await _authoringCommands.deleteElement(targetElementId);
          } catch (_) {}
        }

        await _applyEngineSceneResult(
          result,
          message: '${_surfaceKindLabel()} chegarasi yangilandi.',
        );
        if (createdId != null) {
          await _viewportController.selectElement(createdId.toString());
          await _viewportController.highlightElement(createdId.toString());
        }
        await _clearDraft();
      } catch (error) {
        if (!mounted) return;
        _updateViewportState(() {
          _editStatusMessage = 'Chegarani saqlashda xatolik: $error';
          _statusMessage = _editStatusMessage;
        });
      }
      return;
    }

    final nextScene = RenderSceneEditor.updateSurfaceBoundary(
      scene: scene,
      object: target,
      polygon: points,
    );
    await _applySceneChange(
      nextScene,
      message: '${_surfaceKindLabel()} chegarasi yangilandi.',
    );
    if (targetElementId != null) {
      await _viewportController.selectElement(targetElementId.toString());
      await _viewportController.highlightElement(targetElementId.toString());
    }
    await _clearDraft();
  }
}
