part of 'viewer_app.dart';

/// Stair authoring coordinator.
///
/// The viewport only collects path points.  This coordinator resolves level
/// constraints and sends one semantic stair transaction to the engine, so a
/// straight, L-shaped, or U-shaped stair never becomes a set of unrelated
/// wall-like fragments.
extension _ViewerViewportStairEditing on _ViewerHomePageState {
  Future<void> _handleAddStairTap(RenderScenePoint? modelPoint) async {
    final scene = _scene;
    if (scene == null || modelPoint == null) {
      _updateViewportState(() =>
          _editStatusMessage = 'Place the stair path points on the 2D plan.');
      return;
    }
    final active = _activeLevel(scene);
    final top = active == null ? null : _nextHigherLevel(scene, active.levelId);
    final isShortStair = _stairTool.heightMode == StairHeightMode.shortSteps;
    if (active == null || (!isShortStair && top == null && _stairTool.topLevelId == null)) {
      _updateViewportState(() => _editStatusMessage =
          'A stair needs an active Base Level.');
      return;
    }
    final referencePoint = _stairTool.pathPoints.lastOrNull ?? _stairTool.start;
    final point =
        _draftLinePoint(rawPoint: modelPoint, referenceStart: referencePoint);
    if (!_stairTool.hasStart) {
      _stairTool.begin(point);
      _viewportController.setWallDraft(point, point);
      _updateViewportState(() => _editStatusMessage =
          'Stair start set. Next tap defines the flight direction and length.');
      return;
    }
    _stairTool.addPoint(point);
    _viewportController.setWallDraft(
      _stairTool.layoutKind == 0 ? _stairTool.start : referencePoint,
      _stairTool.end,
    );
    if (_stairTool.hasCompleteLayout) {
      await _commitStairDraft();
    } else if (_stairTool.canAutoGenerateLayout) {
      final remaining =
          _stairTool.requiredPointCount - _stairTool.pathPoints.length;
      _updateViewportState(() => _editStatusMessage =
          '1-parvoz belgilandi! Tugatish uchun (✓) bosing yoki yana $remaining nuqta qo\'ying.');
    } else {
      final remaining =
          _stairTool.requiredPointCount - _stairTool.pathPoints.length;
      _updateViewportState(() => _editStatusMessage =
          'Tap $remaining more point${remaining == 1 ? '' : 's'} to finish the ${_stairTool.layoutKind == 1 ? 'L' : 'U'} stair.');
    }
  }

  Future<void> _commitStairDraft() async {
    if (_stairTool.layoutKind != 0 &&
        !_stairTool.hasCompleteLayout &&
        _stairTool.canAutoGenerateLayout) {
      _stairTool.applyGuidedLayout();
    }
    final scene = _scene;
    final start = _stairTool.start;
    final end = _stairTool.end;
    final pathPoints = _stairTool.pathPoints;
    final repository = _engineRepository;
    final isShortStair = _stairTool.heightMode == StairHeightMode.shortSteps;
    final activeBase = scene == null ? null : _activeLevel(scene);
    final base = scene == null
        ? null
        : scene.levelById(_stairTool.baseLevelId ?? activeBase?.levelId) ??
            activeBase;
    final activeTop = base == null || scene == null
        ? null
        : _nextHigherLevel(scene, base.levelId);
    final top = scene == null
        ? null
        : scene.levelById(_stairTool.topLevelId ?? activeTop?.levelId) ??
            activeTop ??
            base;
    if (scene == null ||
        start == null ||
        end == null ||
        base == null) {
      return;
    }
    if (!_engineBackedMode || repository == null) {
      _updateViewportState(() => _editStatusMessage =
          'Stair productionda engine-backed mode talab qiladi.');
      return;
    }
    if (_stairTool.layoutKind != 0) {
      final metrics = StairAuthoringGeometry.layoutMetrics(
        pathPoints: pathPoints,
        requiredPointCount: _stairTool.requiredPointCount,
        baseLevel: base,
        topLevel: isShortStair ? null : top,
        explicitTreadCount: isShortStair ? _stairTool.stepCount : null,
        explicitTotalRiseMeters:
            isShortStair ? _stairTool.customRiseHeightMeters : null,
      );
      if (metrics == null) {
        _updateViewportState(() => _editStatusMessage =
            'Stair path must contain complete flights and be at least 0.5 m long.');
        return;
      }
      final result = await _authoringCommands.createStairLayout(
        baseLevelId: base.levelId,
        topLevelId: isShortStair ? base.levelId : (top?.levelId ?? base.levelId),
        pathPoints: pathPoints,
        widthMeters: _stairTool.widthMeters,
        totalRiseMeters: metrics.totalRiseMeters,
        riserCount: metrics.riserCount,
        treadCount: metrics.treadCount,
        landingDepthMeters: _stairTool.landingDepthMeters,
        layoutKind: _stairTool.layoutKind,
        railingEnabled: _stairTool.railingEnabled,
      );
      final levelLabel = isShortStair
          ? '${base.name} (${metrics.treadCount} pog\'ona, ${_projectUnitSettings.formatLength(metrics.totalRiseMeters)})'
          : '${base.name} → ${top?.name ?? base.name}';
      await _applyEngineSceneResult(result,
          message: 'Stair created: $levelLabel.');
      final id = _authoringCommands.lastCreatedElementId;
      await _clearDraft();
      if (id != null) {
        await _viewportController.selectElement(id.toString());
      }
      return;
    }
    final preview = StairAuthoringGeometry.preview(
      start: start,
      end: end,
      baseLevel: base,
      topLevel: isShortStair ? null : top,
      explicitTreadCount: isShortStair ? _stairTool.stepCount : null,
      explicitTotalRiseMeters:
          isShortStair ? _stairTool.customRiseHeightMeters : null,
    );
    if (preview == null) {
      final run = start.distanceTo(end);
      _updateViewportState(() => _editStatusMessage = run < 0.5
          ? 'A stair run must be at least ${_projectUnitSettings.formatLength(0.5)}.'
          : 'Top Level must be above Base Level.');
      return;
    }
    final result = await _authoringCommands.createStair(
      baseLevelId: base.levelId,
      topLevelId: isShortStair ? base.levelId : (top?.levelId ?? base.levelId),
      start: preview.start,
      direction: preview.direction,
      widthMeters: _stairTool.widthMeters,
      totalRiseMeters: preview.riseMeters,
      totalRunMeters: preview.runMeters,
      riserCount: preview.riserCount,
      treadCount: preview.treadCount,
    );
    final levelLabel = isShortStair
        ? '${base.name} (${preview.treadCount} pog\'ona, ${_projectUnitSettings.formatLength(preview.riseMeters)})'
        : '${base.name} → ${top?.name ?? base.name}';
    await _applyEngineSceneResult(result,
        message: 'Stair created: $levelLabel.');
    final id = _authoringCommands.lastCreatedElementId;
    await _clearDraft();
    if (id != null) {
      await _viewportController.selectElement(id.toString());
    }
  }
}
