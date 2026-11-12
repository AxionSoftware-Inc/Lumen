part of 'render_scene_viewport_widget.dart';

extension _RenderSceneViewportAnnotationHost on _RenderSceneViewportState {
  Widget _buildAnnotationTextEditor(BuildContext context) {
    final controller = _annotationTextController!;
    final focusNode = _annotationTextFocusNode!;
    final theme = Theme.of(context);
    return Positioned(
      left: 16,
      right: 16,
      bottom: 24,
      child: SafeArea(
        child: Align(
          alignment: Alignment.bottomCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Card(
              elevation: 12,
              shadowColor: Colors.black45,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(
                  color:
                      theme.colorScheme.outlineVariant.withValues(alpha: 0.6),
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Icon(
                          Icons.edit_note,
                          color: theme.colorScheme.primary,
                          size: 24,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _annotationTextTitle,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close, size: 20),
                          tooltip: 'Cancel',
                          onPressed: _cancelAnnotationTextEditor,
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: controller,
                      focusNode: focusNode,
                      autofocus: true,
                      minLines: 1,
                      maxLines: 3,
                      textInputAction: TextInputAction.done,
                      decoration: InputDecoration(
                        labelText: _annotationTextHint,
                        isDense: true,
                        border: const OutlineInputBorder(),
                      ),
                      onSubmitted: (_) =>
                          _finishAnnotationTextEditor(controller.text),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: <Widget>[
                        TextButton(
                          onPressed: _cancelAnnotationTextEditor,
                          child: const Text('Cancel'),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          onPressed: () => _finishAnnotationTextEditor(
                            controller.text,
                          ),
                          child: Text(_annotationTextActionLabel),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _finishAnnotationTextEditor(String rawValue) {
    final completer = _annotationTextCompleter;
    if (completer == null || completer.isCompleted) return;
    final value = rawValue.trim();
    _annotationTextFocusNode?.unfocus();
    completer.complete(value.isEmpty ? null : value);
  }

  void _cancelAnnotationTextEditor() {
    final completer = _annotationTextCompleter;
    if (completer == null || completer.isCompleted) return;
    _annotationTextFocusNode?.unfocus();
    completer.complete(null);
  }

  RenderSceneProjection? _annotationProjection() {
    final scene = widget.controller.scene;
    final size = context.size;
    if (scene == null || size == null || size.isEmpty) return null;
    return RenderSceneProjection(
      sceneBounds: scene.bounds,
      canvasSize: size,
      projectionMode: widget.controller.projectionMode,
      orbitProjectionStyle: widget.controller.orbitProjectionStyle,
      planCamera: widget.controller.planCamera,
      camera: widget.controller.camera,
      padding: 48,
    );
  }

  RenderSceneObject? _annotationObjectAt(Offset position) {
    final scene = widget.controller.scene;
    final size = context.size;
    if (scene == null || size == null || size.isEmpty) return null;
    return RenderSceneViewportHitTest.objectAtPosition(
      scene: scene,
      controller: widget.controller,
      size: size,
      position: position,
      interactionMode: RenderSceneInteractionMode.select,
      authoringPickKinds: const <String>{},
      touchFriendly: true,
    );
  }

  void _addAnnotationObjectSnapGeometry({
    required RenderSceneObject object,
    required RenderSceneProjection projection,
    required List<AnnotationSnapCandidate> points,
    required List<AnnotationSnapSegment> segments,
  }) {
    final elementId = object.elementId;
    final edges = object.featureEdges.where((edge) => edge.isFinite).take(128);
    var hasEdges = false;
    for (final edge in edges) {
      hasEdges = true;
      final startScreen = projection.project(edge.start).screen;
      final endScreen = projection.project(edge.end).screen;
      final midpoint = RenderScenePoint(
        x: (edge.start.x + edge.end.x) * 0.5,
        y: (edge.start.y + edge.end.y) * 0.5,
        z: (edge.start.z + edge.end.z) * 0.5,
      );
      points
        ..add(AnnotationSnapCandidate(
          modelPoint: edge.start,
          screenPoint: startScreen,
          kind: AnnotationSnapKind.endpoint,
          elementId: elementId,
        ))
        ..add(AnnotationSnapCandidate(
          modelPoint: edge.end,
          screenPoint: endScreen,
          kind: AnnotationSnapKind.endpoint,
          elementId: elementId,
        ))
        ..add(AnnotationSnapCandidate(
          modelPoint: midpoint,
          screenPoint: Offset(
            (startScreen.dx + endScreen.dx) * 0.5,
            (startScreen.dy + endScreen.dy) * 0.5,
          ),
          kind: AnnotationSnapKind.midpoint,
          elementId: elementId,
        ));
      segments.add(AnnotationSnapSegment(
        start: edge.start,
        end: edge.end,
        startScreen: startScreen,
        endScreen: endScreen,
        elementId: elementId,
      ));
    }
    if (hasEdges) return;

    // Imported/detail objects do not always expose semantic feature edges.
    // Their projected bounding box still gives reliable endpoint/center snaps
    // without walking a potentially massive mesh on every touch.
    final bounds = object.bounds;
    final z = (bounds.min.z + bounds.max.z) * 0.5;
    final corners = <RenderScenePoint>[
      RenderScenePoint(x: bounds.min.x, y: bounds.min.y, z: z),
      RenderScenePoint(x: bounds.max.x, y: bounds.min.y, z: z),
      RenderScenePoint(x: bounds.max.x, y: bounds.max.y, z: z),
      RenderScenePoint(x: bounds.min.x, y: bounds.max.y, z: z),
    ];
    final projected = corners
        .map((point) => projection.project(point).screen)
        .toList(growable: false);
    for (var index = 0; index < corners.length; index++) {
      points.add(AnnotationSnapCandidate(
        modelPoint: corners[index],
        screenPoint: projected[index],
        kind: AnnotationSnapKind.endpoint,
        elementId: elementId,
      ));
      final next = (index + 1) % corners.length;
      segments.add(AnnotationSnapSegment(
        start: corners[index],
        end: corners[next],
        startScreen: projected[index],
        endScreen: projected[next],
        elementId: elementId,
      ));
    }
    points.add(AnnotationSnapCandidate(
      modelPoint: bounds.center,
      screenPoint: projection.project(bounds.center).screen,
      kind: AnnotationSnapKind.center,
      elementId: elementId,
    ));
  }

  AnnotationSnapResult? _resolveAnnotationSnap({
    required Offset screenPoint,
    RenderScenePoint? fallbackModelPoint,
    RenderSceneObject? pickedObject,
    int? excludeAnnotationId,
  }) {
    final scene = widget.controller.scene;
    final projection = _annotationProjection();
    if (scene == null || projection == null) return null;

    final points = <AnnotationSnapCandidate>[];
    final segments = <AnnotationSnapSegment>[];
    final object = pickedObject ?? _annotationObjectAt(screenPoint);
    if (object != null) {
      _addAnnotationObjectSnapGeometry(
        object: object,
        projection: projection,
        points: points,
        segments: segments,
      );
    }

    final annotationTargets = <AnnotationSnapCandidate>[];
    final store = AnnotationWorkspaceRuntime.document.store;
    final viewId = AnnotationWorkspaceRuntime.activeViewId;
    if (viewId != 0) {
      for (final annotationIndex in store.queryView(viewId)) {
        if (annotationIndex >= store.length ||
            store.annotationIds[annotationIndex] == excludeAnnotationId) {
          continue;
        }
        final anchor = annotationIndex * 3;
        final modelPoint = RenderScenePoint(
          x: store.anchors[anchor],
          y: store.anchors[anchor + 1],
          z: store.anchors[anchor + 2],
        );
        final target = AnnotationSnapCandidate(
          modelPoint: modelPoint,
          screenPoint: projection.project(modelPoint).screen,
          kind: AnnotationSnapKind.center,
          elementId: null,
        );
        annotationTargets.add(target);
        points.add(target);
      }
    }

    // Alignment snaps keep notes/labels tidy without forcing the user to hit
    // the exact existing anchor. They are intentionally planar because a
    // screen-space horizontal/vertical alignment has no single 3D meaning.
    if (widget.controller.projectionMode.isPlanar) {
      const alignmentTolerance = 14.0;
      for (final target in annotationTargets) {
        final dx = (target.screenPoint.dx - screenPoint.dx).abs();
        final dy = (target.screenPoint.dy - screenPoint.dy).abs();
        if (dx <= alignmentTolerance && dy > 2) {
          final aligned = projection.unprojectPlan(
            Offset(target.screenPoint.dx, screenPoint.dy),
          );
          if (aligned != null) {
            points.add(AnnotationSnapCandidate(
              modelPoint: aligned,
              screenPoint: Offset(target.screenPoint.dx, screenPoint.dy),
              kind: AnnotationSnapKind.alignment,
            ));
          }
        }
        if (dy <= alignmentTolerance && dx > 2) {
          final aligned = projection.unprojectPlan(
            Offset(screenPoint.dx, target.screenPoint.dy),
          );
          if (aligned != null) {
            points.add(AnnotationSnapCandidate(
              modelPoint: aligned,
              screenPoint: Offset(screenPoint.dx, target.screenPoint.dy),
              kind: AnnotationSnapKind.alignment,
            ));
          }
        }
      }
    }

    final semanticSnap = AnnotationSnapResolver.resolve(
      pointer: screenPoint,
      points: points,
      segments: segments,
      tolerancePixels: 28,
    );
    if (semanticSnap != null ||
        fallbackModelPoint == null ||
        !widget.controller.projectionMode.isPlanar) {
      return semanticSnap;
    }

    // Grid is the deterministic fallback, not a competitor to a nearby wall
    // endpoint/edge or an alignment guide. Otherwise every touch would snap
    // to the nearest 100 mm grid point even when the user is clearly aiming
    // at a BIM feature.
    final gridPoint = snapAnnotationPointToGrid(fallbackModelPoint);
    return AnnotationSnapResolver.resolve(
      pointer: screenPoint,
      points: <AnnotationSnapCandidate>[
        AnnotationSnapCandidate(
          modelPoint: gridPoint,
          screenPoint: projection.project(gridPoint).screen,
          kind: AnnotationSnapKind.grid,
        ),
      ],
      tolerancePixels: 28,
    );
  }

  RenderScenePoint? _annotationModelPoint(
    RenderSceneTapDetails details, {
    AnnotationSnapResult? snap,
  }) =>
      snap?.modelPoint ?? details.modelPoint;

  int _annotationLevelId(RenderSceneTapDetails details) {
    final scene = widget.controller.scene;
    return AnnotationWorkspaceRuntime.activeLevelId != 0
        ? AnnotationWorkspaceRuntime.activeLevelId
        : details.pickedObject?.levelId ??
            (scene != null && scene.levels.isNotEmpty
                ? scene.levels.first.levelId
                : 0);
  }

  AnnotationHit? _annotationHit(Offset screenPoint) {
    final size = context.size;
    final viewId = AnnotationWorkspaceRuntime.activeViewId;
    if (size == null || size.isEmpty || viewId == 0) return null;
    return AnnotationHitTester.hitTest(
      store: AnnotationWorkspaceRuntime.document.store,
      viewId: viewId,
      controller: widget.controller,
      canvasSize: size,
      screenPoint: screenPoint,
      tolerancePixels: 32,
    );
  }

  void _routeSceneDragStart(RenderSceneTapDetails details) {
    if (!_annotationModeActive) {
      widget.onSceneDragStart?.call(details);
      return;
    }
    _clearAnnotationInteractionPreview();
    final tool = WorkspaceToolSelection.annotationTool;
    if (tool == AnnotationWorkspaceTool.dimension ||
        tool == AnnotationWorkspaceTool.detailLine ||
        tool == AnnotationWorkspaceTool.leaderNote ||
        tool == AnnotationWorkspaceTool.revisionCloud) {
      final kind = switch (tool) {
        AnnotationWorkspaceTool.dimension => AnnotationDraftKind.dimension,
        AnnotationWorkspaceTool.detailLine => AnnotationDraftKind.detailLine,
        AnnotationWorkspaceTool.leaderNote => AnnotationDraftKind.leaderNote,
        AnnotationWorkspaceTool.revisionCloud =>
          AnnotationDraftKind.revisionCloud,
        _ => AnnotationDraftKind.detailLine,
      };
      final existing = AnnotationWorkspaceRuntime.draftStart;
      final start = details.gestureStartPosition ?? details.screenPosition;
      final snap = _resolveAnnotationSnap(
        screenPoint: start,
        fallbackModelPoint: details.modelPoint,
        pickedObject: details.pickedObject,
      );
      final point = _annotationModelPoint(details, snap: snap);
      if (point == null) return;
      if (existing == null || existing.kind != kind) {
        AnnotationWorkspaceRuntime.draftStart = AnnotationDraftPoint(
          kind: kind,
          point: point,
          referenceElementId:
              snap?.elementId ?? details.pickedObject?.elementId,
        );
        _annotationDraftStartScreen = snap?.screenPoint ?? start;
      } else {
        _annotationDraftStartScreen =
            _annotationProjection()?.project(existing.point).screen ?? start;
      }
      _annotationDraftDragging = true;
      _annotationSnapPreview = snap;
      _annotationDraftEndScreen = snap?.screenPoint ?? details.screenPosition;
      _rebuildViewport();
      return;
    }
    if (tool != AnnotationWorkspaceTool.select) {
      // A one-finger drag belongs to the active annotation command. Never let
      // it leak into BIM selection/authoring, which was the source of the
      // apparent frozen objects and accidental model movement on tablets.
      return;
    }
    final start = details.gestureStartPosition ?? details.screenPosition;
    final hit = _annotationHit(start);
    if (hit == null) {
      AnnotationWorkspaceRuntime.clearSelection();
      return;
    }
    final store = AnnotationWorkspaceRuntime.document.store;
    final anchor = hit.annotationIndex * 3;
    _annotationDragId = hit.annotationId;
    _annotationDragOrigin = RenderScenePoint(
      x: store.anchors[anchor],
      y: store.anchors[anchor + 1],
      z: store.anchors[anchor + 2],
    );
    _annotationDragStartScreen = start;
    _annotationDragEndScreen = details.screenPosition;
    AnnotationWorkspaceRuntime.selectAnnotation(hit.annotationId);
    _rebuildViewport();
  }

  void _routeSceneDragUpdate(RenderSceneTapDetails details) {
    if (!_annotationModeActive) {
      widget.onSceneDragUpdate?.call(details);
      return;
    }
    final selectedId = _annotationDragId;
    if (_annotationDraftDragging) {
      final snap = _resolveAnnotationSnap(
        screenPoint: details.screenPosition,
        fallbackModelPoint: details.modelPoint,
        pickedObject: details.pickedObject,
      );
      final point = _annotationModelPoint(details, snap: snap);
      if (point != null) {
        _annotationSnapPreview = snap;
        _annotationDraftEndScreen = snap?.screenPoint ?? details.screenPosition;
        _rebuildViewport();
      }
      return;
    }
    if (selectedId == null) return;
    final snap = _resolveAnnotationSnap(
      screenPoint: details.screenPosition,
      fallbackModelPoint: details.modelPoint,
      excludeAnnotationId: selectedId,
    );
    final point = _annotationModelPoint(details, snap: snap);
    if (point == null) return;
    _annotationSnapPreview = snap;
    _annotationDragEndScreen = snap?.screenPoint ?? details.screenPosition;
    _annotationDragMoved = true;
    _rebuildViewport();
  }

  void _routeSceneDragEnd(RenderSceneTapDetails details) {
    if (!_annotationModeActive) {
      widget.onSceneDragEnd?.call(details);
      return;
    }
    if (_annotationDraftDragging) {
      final draft = AnnotationWorkspaceRuntime.draftStart;
      final snap = _resolveAnnotationSnap(
        screenPoint: details.screenPosition,
        fallbackModelPoint: details.modelPoint,
        pickedObject: details.pickedObject,
      );
      final point = _annotationModelPoint(details, snap: snap);
      if (draft != null && point != null) {
        AnnotationWorkspaceRuntime.cancelDraft();
        final levelId = _annotationLevelId(details);
        if (draft.kind == AnnotationDraftKind.dimension) {
          AnnotationWorkspaceRuntime.document.addLinearDimension(
            viewId: AnnotationWorkspaceRuntime.activeViewId,
            levelId: levelId,
            anchorX: (draft.point.x + point.x) * 0.5,
            anchorY: (draft.point.y + point.y) * 0.5,
            anchorZ: (draft.point.z + point.z) * 0.5,
            startX: draft.point.x,
            startY: draft.point.y,
            startZ: draft.point.z,
            endX: point.x,
            endY: point.y,
            endZ: point.z,
            referenceAId: draft.referenceElementId,
            referenceBId: snap?.elementId,
          );
          _showAnnotationMessage('Dimension placed and aligned.');
        } else if (draft.kind == AnnotationDraftKind.detailLine) {
          AnnotationWorkspaceRuntime.document.addDetailLine(
            viewId: AnnotationWorkspaceRuntime.activeViewId,
            levelId: levelId,
            startX: draft.point.x,
            startY: draft.point.y,
            startZ: draft.point.z,
            endX: point.x,
            endY: point.y,
            endZ: point.z,
          );
          _showAnnotationMessage('Detail line placed and aligned.');
        } else if (draft.kind == AnnotationDraftKind.leaderNote) {
          unawaited(_finishLeaderNoteDrag(
            draft: draft,
            point: point,
            levelId: levelId,
          ));
        } else if (draft.kind == AnnotationDraftKind.revisionCloud) {
          unawaited(_finishRevisionCloudDrag(
            draft: draft,
            point: point,
            levelId: levelId,
          ));
        }
      }
      _clearAnnotationInteractionPreview();
      _rebuildViewport();
      return;
    }
    final selectedId = _annotationDragId;
    final origin = _annotationDragOrigin;
    if (selectedId == null || origin == null) {
      _clearAnnotationInteractionPreview();
      return;
    }
    final snap = _resolveAnnotationSnap(
      screenPoint: details.screenPosition,
      fallbackModelPoint: details.modelPoint,
      excludeAnnotationId: selectedId,
    );
    final point = _annotationModelPoint(details, snap: snap);
    if (_annotationDragMoved && point != null) {
      final moved = AnnotationWorkspaceRuntime.document.moveAnnotation(
        selectedId,
        dx: point.x - origin.x,
        dy: point.y - origin.y,
        dz: point.z - origin.z,
      );
      _showAnnotationMessage(
        moved
            ? 'Annotation moved and aligned.'
            : 'Annotation position unchanged.',
      );
    }
    _clearAnnotationInteractionPreview();
    _rebuildViewport();
  }

  Future<void> _finishLeaderNoteDrag({
    required AnnotationDraftPoint draft,
    required RenderScenePoint point,
    required int levelId,
  }) async {
    final noteText = await _promptText(
      title: 'Leader note',
      hint: 'Enter note text',
    );
    if (!mounted || noteText == null || noteText.isEmpty) return;
    AnnotationWorkspaceRuntime.document.addLeaderNote(
      viewId: AnnotationWorkspaceRuntime.activeViewId,
      levelId: levelId,
      startX: draft.point.x,
      startY: draft.point.y,
      startZ: draft.point.z,
      elbowX: (draft.point.x + point.x) * 0.5,
      elbowY: point.y,
      elbowZ: point.z,
      endX: point.x,
      endY: point.y,
      endZ: point.z,
      text: noteText,
      targetElementId: draft.referenceElementId,
    );
    _showAnnotationMessage('Leader note placed.');
  }

  Future<void> _finishRevisionCloudDrag({
    required AnnotationDraftPoint draft,
    required RenderScenePoint point,
    required int levelId,
  }) async {
    final comment = await _promptText(
      title: 'Revision Cloud',
      hint: 'Revision comment (e.g. REV 1)',
      initialValue: 'REV 1',
    );
    if (!mounted || comment == null || comment.isEmpty) return;
    AnnotationWorkspaceRuntime.document.addRevisionCloud(
      viewId: AnnotationWorkspaceRuntime.activeViewId,
      levelId: levelId,
      minX: math.min(draft.point.x, point.x),
      minY: math.min(draft.point.y, point.y),
      minZ: math.min(draft.point.z, point.z),
      maxX: math.max(draft.point.x, point.x),
      maxY: math.max(draft.point.y, point.y),
      maxZ: math.max(draft.point.z, point.z),
      comment: comment,
    );
    _showAnnotationMessage('Revision cloud placed.');
  }

  void _routeSceneTap(RenderSceneTapDetails details) {
    if (!_annotationModeActive) {
      widget.onSceneTap?.call(details);
      return;
    }
    // Annotation taps are consumed here and never forwarded to model
    // authoring. This keeps view documentation outside wall/floor rebuilds.
    unawaited(_handleAnnotationTap(details));
  }

  void _routeSceneHover(RenderSceneTapDetails details) {
    if (!_annotationModeActive) {
      widget.onSceneHover?.call(details);
      return;
    }
    final snap = _resolveAnnotationSnap(
      screenPoint: details.screenPosition,
      fallbackModelPoint: details.modelPoint,
      pickedObject: details.pickedObject,
      excludeAnnotationId: _annotationDragId,
    );
    _annotationSnapPreview = snap;
    final draft = AnnotationWorkspaceRuntime.draftStart;
    if (draft != null && !_annotationDraftDragging) {
      _annotationDraftStartScreen ??=
          _annotationProjection()?.project(draft.point).screen;
      _annotationDraftEndScreen = snap?.screenPoint ?? details.screenPosition;
    }
    _rebuildViewport();
  }

  Future<void> _handleAnnotationTap(RenderSceneTapDetails details) async {
    final viewId = AnnotationWorkspaceRuntime.activeViewId;
    if (viewId == 0) return;
    final tool = WorkspaceToolSelection.annotationTool;

    if (tool == AnnotationWorkspaceTool.select) {
      AnnotationWorkspaceRuntime.cancelDraft();
      if (AnnotationWorkspaceRuntime.moveSelectedArmed.value) {
        final selectedId =
            AnnotationWorkspaceRuntime.selectedAnnotationId.value;
        final selectedIndex = _selectedAnnotationIndex();
        final snap = _resolveAnnotationSnap(
          screenPoint: details.screenPosition,
          fallbackModelPoint: details.modelPoint,
          pickedObject: details.pickedObject,
          excludeAnnotationId: selectedId,
        );
        final point = _annotationModelPoint(details, snap: snap);
        if (selectedId == null || selectedIndex == null) {
          AnnotationWorkspaceRuntime.clearSelection();
          return;
        }
        if (point == null) {
          _showAnnotationMessage(
              'Tap inside the active model view to move it.');
          return;
        }
        final store = AnnotationWorkspaceRuntime.document.store;
        final anchor = selectedIndex * 3;
        final moved = AnnotationWorkspaceRuntime.document.moveAnnotation(
          selectedId,
          dx: point.x - store.anchors[anchor],
          dy: point.y - store.anchors[anchor + 1],
          dz: point.z - store.anchors[anchor + 2],
        );
        AnnotationWorkspaceRuntime.cancelSelectedMove();
        _showAnnotationMessage(
          moved
              ? 'Annotation moved and aligned.'
              : 'Annotation position unchanged.',
        );
        return;
      }

      final hit = _annotationHit(details.screenPosition);
      AnnotationWorkspaceRuntime.selectAnnotation(hit?.annotationId);
      return;
    }

    final snap = _resolveAnnotationSnap(
      screenPoint: details.screenPosition,
      fallbackModelPoint: details.modelPoint,
      pickedObject: details.pickedObject,
    );
    final point = _annotationModelPoint(details, snap: snap);
    if (point == null) {
      _showAnnotationMessage('Tap inside the active model view.');
      return;
    }
    final levelId = _annotationLevelId(details);
    final pickedId = details.pickedObject?.elementId;

    // Single-tap tools do not own a two-point draft. Clear any unfinished
    // multi-tap command before placing one of these annotations.
    if (tool != AnnotationWorkspaceTool.dimension &&
        tool != AnnotationWorkspaceTool.detailLine &&
        tool != AnnotationWorkspaceTool.leaderNote &&
        tool != AnnotationWorkspaceTool.revisionCloud &&
        AnnotationWorkspaceRuntime.draftStart != null) {
      AnnotationWorkspaceRuntime.cancelDraft();
    }

    switch (tool) {
      case AnnotationWorkspaceTool.select:
        // Handled before model-point validation so selecting screen-space text
        // does not depend on a BIM surface existing behind the annotation.
        return;
      case AnnotationWorkspaceTool.text:
        final value = await _promptText(
          title: 'Text note',
          hint: 'Enter annotation text',
        );
        if (!mounted || value == null || value.isEmpty) return;
        AnnotationWorkspaceRuntime.document.addText(
          viewId: viewId,
          levelId: levelId,
          x: point.x,
          y: point.y,
          z: point.z,
          value: value,
        );
        _showAnnotationMessage('Text note placed.');
        _clearAnnotationInteractionPreview();
      case AnnotationWorkspaceTool.dimension:
        final start = AnnotationWorkspaceRuntime.draftStart;
        final effectiveRefId = snap?.elementId ?? pickedId;
        if (start == null || start.kind != AnnotationDraftKind.dimension) {
          AnnotationWorkspaceRuntime.draftStart = AnnotationDraftPoint(
            kind: AnnotationDraftKind.dimension,
            point: point,
            referenceElementId: effectiveRefId,
          );
          _annotationDraftStartScreen =
              snap?.screenPoint ?? details.screenPosition;
          _annotationDraftEndScreen = _annotationDraftStartScreen;
          _annotationSnapPreview = snap;
          _rebuildViewport();
          _showAnnotationMessage('Dimension start set. Tap the second point.');
          return;
        }
        AnnotationWorkspaceRuntime.cancelDraft();
        AnnotationWorkspaceRuntime.document.addLinearDimension(
          viewId: viewId,
          levelId: levelId,
          anchorX: (start.point.x + point.x) * 0.5,
          anchorY: (start.point.y + point.y) * 0.5,
          anchorZ: (start.point.z + point.z) * 0.5,
          startX: start.point.x,
          startY: start.point.y,
          startZ: start.point.z,
          endX: point.x,
          endY: point.y,
          endZ: point.z,
          referenceAId: start.referenceElementId,
          referenceBId: effectiveRefId,
        );
        _clearAnnotationInteractionPreview();
        _showAnnotationMessage('Dimension placed.');
      case AnnotationWorkspaceTool.chainDimension:
        final effectiveRefId = snap?.elementId ?? pickedId;
        if (_chainPoints.isEmpty) {
          _chainPoints.add(point);
          _chainRefIds.add(effectiveRefId);
          AnnotationWorkspaceRuntime.draftStart = AnnotationDraftPoint(
            kind: AnnotationDraftKind.chainDimension,
            point: point,
            referenceElementId: effectiveRefId,
          );
          _annotationDraftStartScreen =
              snap?.screenPoint ?? details.screenPosition;
          _annotationDraftEndScreen = _annotationDraftStartScreen;
          _annotationSnapPreview = snap;
          _rebuildViewport();
          _showAnnotationMessage(
              'Chain dimension started. Tap next grid line or wall point.');
          return;
        }

        // Add next point to continuous chain
        _chainPoints.add(point);
        _chainRefIds.add(effectiveRefId);
        final prevPoint = _chainPoints[_chainPoints.length - 2];
        final prevRefId = _chainRefIds[_chainRefIds.length - 2];

        AnnotationWorkspaceRuntime.document.addLinearDimension(
          viewId: viewId,
          levelId: levelId,
          anchorX: (prevPoint.x + point.x) * 0.5,
          anchorY: (prevPoint.y + point.y) * 0.5,
          anchorZ: (prevPoint.z + point.z) * 0.5,
          startX: prevPoint.x,
          startY: prevPoint.y,
          startZ: prevPoint.z,
          endX: point.x,
          endY: point.y,
          endZ: point.z,
          referenceAId: prevRefId,
          referenceBId: effectiveRefId,
        );

        // Keep chain running from current point
        _annotationDraftStartScreen =
            snap?.screenPoint ?? details.screenPosition;
        _annotationDraftEndScreen = _annotationDraftStartScreen;
        _annotationSnapPreview = snap;
        _rebuildViewport();
        _showAnnotationMessage(
            'Chain segment placed (${_chainPoints.length - 1} total). Tap next point or switch to Select.');
        return;

      case AnnotationWorkspaceTool.angularDimension:
        _angularPoints.add(point);
        if (_angularPoints.length == 1) {
          _showAnnotationMessage('Angle vertex set. Tap point along ray 1.');
          _rebuildViewport();
          return;
        } else if (_angularPoints.length == 2) {
          _showAnnotationMessage('Ray 1 point set. Tap point along ray 2.');
          _rebuildViewport();
          return;
        }

        final vertex = _angularPoints[0];
        final p1 = _angularPoints[1];
        final p2 = point;
        final outcome = CurvedDimensionCalculator.calculateAngular(
          vertex: vertex,
          point1: p1,
          point2: p2,
        );
        _clearAnnotationInteractionPreview();

        if (outcome != null) {
          // Place angle text and arc lines
          AnnotationWorkspaceRuntime.document.addText(
            viewId: viewId,
            levelId: levelId,
            x: outcome.arcMidpoint.x,
            y: outcome.arcMidpoint.y,
            z: outcome.arcMidpoint.z,
            value: outcome.label,
          );
          AnnotationWorkspaceRuntime.document.addDetailLine(
            viewId: viewId,
            levelId: levelId,
            startX: vertex.x,
            startY: vertex.y,
            startZ: vertex.z,
            endX: p1.x,
            endY: p1.y,
            endZ: p1.z,
          );
          AnnotationWorkspaceRuntime.document.addDetailLine(
            viewId: viewId,
            levelId: levelId,
            startX: vertex.x,
            startY: vertex.y,
            startZ: vertex.z,
            endX: p2.x,
            endY: p2.y,
            endZ: p2.z,
          );
          _showAnnotationMessage('Angular dimension placed: ${outcome.label}');
        }
        return;

      case AnnotationWorkspaceTool.radialDimension:
        final start = AnnotationWorkspaceRuntime.draftStart;
        if (start == null || start.kind != AnnotationDraftKind.radialDimension) {
          AnnotationWorkspaceRuntime.draftStart = AnnotationDraftPoint(
            kind: AnnotationDraftKind.radialDimension,
            point: point,
            referenceElementId: pickedId,
          );
          _annotationDraftStartScreen =
              snap?.screenPoint ?? details.screenPosition;
          _annotationDraftEndScreen = _annotationDraftStartScreen;
          _annotationSnapPreview = snap;
          _rebuildViewport();
          _showAnnotationMessage('Arc center set. Tap curve rim point.');
          return;
        }
        AnnotationWorkspaceRuntime.cancelDraft();
        final outcome = CurvedDimensionCalculator.calculateRadial(
          center: start.point,
          rimPoint: point,
          units: widget.units,
        );
        AnnotationWorkspaceRuntime.document.addLeaderNote(
          viewId: viewId,
          levelId: levelId,
          startX: outcome.center.x,
          startY: outcome.center.y,
          startZ: outcome.center.z,
          elbowX: (outcome.center.x + outcome.rimPoint.x) * 0.5,
          elbowY: (outcome.center.y + outcome.rimPoint.y) * 0.5,
          elbowZ: (outcome.center.z + outcome.rimPoint.z) * 0.5,
          endX: outcome.rimPoint.x,
          endY: outcome.rimPoint.y,
          endZ: outcome.rimPoint.z,
          text: outcome.label,
          targetElementId: start.referenceElementId ?? pickedId,
        );
        _clearAnnotationInteractionPreview();
        _showAnnotationMessage('Radial dimension placed: ${outcome.label}');
        return;

      case AnnotationWorkspaceTool.roomTag:
        final object = details.pickedObject;
        if (object == null) {
          _showAnnotationMessage('Tap a room or floor surface to place Room Tag.');
          return;
        }
        final outcome = RoomAreaCalculator.calculate(object: object);
        AnnotationWorkspaceRuntime.document.addTag(
          viewId: viewId,
          levelId: levelId,
          x: outcome.center.x,
          y: outcome.center.y,
          z: outcome.center.z,
          targetElementId: object.elementId ?? 0,
          label: outcome.formattedTagText,
        );
        _clearAnnotationInteractionPreview();
        _showAnnotationMessage(
            'Room Tag placed: ${outcome.roomName} (${outcome.areaSquareMeters.toStringAsFixed(1)} m²)');
        return;

      case AnnotationWorkspaceTool.hatchRegion:
        final object = details.pickedObject;
        final bounds = object?.bounds ??
            RenderSceneBounds(
              min: RenderScenePoint(x: point.x - 0.5, y: point.y - 0.5, z: point.z),
              max: RenderScenePoint(x: point.x + 0.5, y: point.y + 0.5, z: point.z),
            );
        final poly = <Offset>[
          Offset(bounds.min.x, bounds.min.y),
          Offset(bounds.max.x, bounds.min.y),
          Offset(bounds.max.x, bounds.max.y),
          Offset(bounds.min.x, bounds.max.y),
        ];
        final patternKind = object?.kindKey == 'wall'
            ? HatchPattern.brick
            : (object?.kindKey == 'floor' || object?.kindKey == 'slab'
                ? HatchPattern.concrete
                : HatchPattern.diagonal);
        final hatchResult = HatchGeometryEngine.generate(
          polygon: poly,
          pattern: patternKind,
        );
        for (final seg in hatchResult.segments.take(64)) {
          AnnotationWorkspaceRuntime.document.addDetailLine(
            viewId: viewId,
            levelId: levelId,
            startX: seg.start.dx,
            startY: seg.start.dy,
            startZ: point.z,
            endX: seg.end.dx,
            endY: seg.end.dy,
            endZ: point.z,
          );
        }
        _clearAnnotationInteractionPreview();
        _showAnnotationMessage(
            'Hatch region generated (${hatchResult.segments.length} lines).');
        return;
      case AnnotationWorkspaceTool.leaderNote:
        final start = AnnotationWorkspaceRuntime.draftStart;
        if (start == null || start.kind != AnnotationDraftKind.leaderNote) {
          AnnotationWorkspaceRuntime.draftStart = AnnotationDraftPoint(
            kind: AnnotationDraftKind.leaderNote,
            point: point,
            referenceElementId: pickedId,
          );
          _annotationDraftStartScreen =
              snap?.screenPoint ?? details.screenPosition;
          _annotationDraftEndScreen = _annotationDraftStartScreen;
          _annotationSnapPreview = snap;
          _rebuildViewport();
          _showAnnotationMessage('Leader arrow set. Tap note text location.');
          return;
        }
        AnnotationWorkspaceRuntime.cancelDraft();
        final elbowX = (start.point.x + point.x) * 0.5;
        final elbowY = point.y;
        final elbowZ = point.z;
        final noteText = await _promptText(
          title: 'Leader note',
          hint: 'Enter note text',
        );
        if (!mounted || noteText == null || noteText.isEmpty) {
          _clearAnnotationInteractionPreview();
          return;
        }
        AnnotationWorkspaceRuntime.document.addLeaderNote(
          viewId: viewId,
          levelId: levelId,
          startX: start.point.x,
          startY: start.point.y,
          startZ: start.point.z,
          elbowX: elbowX,
          elbowY: elbowY,
          elbowZ: elbowZ,
          endX: point.x,
          endY: point.y,
          endZ: point.z,
          text: noteText,
          targetElementId: start.referenceElementId ?? pickedId,
        );
        _clearAnnotationInteractionPreview();
        _showAnnotationMessage('Leader note placed.');
      case AnnotationWorkspaceTool.spotElevation:
        AnnotationWorkspaceRuntime.document.addSpotElevation(
          viewId: viewId,
          levelId: levelId,
          x: point.x,
          y: point.y,
          z: point.z,
          elevationMeters: point.z,
          prefix: 'EL. ',
          leaderEndX: point.x + 0.35,
          leaderEndY: point.y + 0.35,
          leaderEndZ: point.z,
        );
        _clearAnnotationInteractionPreview();
        _showAnnotationMessage('Spot elevation placed.');
      case AnnotationWorkspaceTool.tag:
        final object = details.pickedObject;
        final elementId = object?.elementId;
        if (object == null || elementId == null) {
          _showAnnotationMessage('Tap a BIM element to place a tag.');
          return;
        }
        final label = DynamicTagResolver.resolveTagLabel(
          object,
          units: widget.units,
        );
        AnnotationWorkspaceRuntime.document.addTag(
          viewId: viewId,
          levelId: levelId,
          x: point.x,
          y: point.y,
          z: point.z,
          targetElementId: elementId,
          label: label,
        );
        _showAnnotationMessage('Tag placed: $label');
        _clearAnnotationInteractionPreview();
      case AnnotationWorkspaceTool.revisionCloud:
        final start = AnnotationWorkspaceRuntime.draftStart;
        if (start == null || start.kind != AnnotationDraftKind.revisionCloud) {
          AnnotationWorkspaceRuntime.draftStart = AnnotationDraftPoint(
            kind: AnnotationDraftKind.revisionCloud,
            point: point,
            referenceElementId: pickedId,
          );
          _annotationDraftStartScreen =
              snap?.screenPoint ?? details.screenPosition;
          _annotationDraftEndScreen = _annotationDraftStartScreen;
          _annotationSnapPreview = snap;
          _rebuildViewport();
          _showAnnotationMessage(
              'Revision cloud corner 1 set. Tap opposite corner.');
          return;
        }
        AnnotationWorkspaceRuntime.cancelDraft();
        final revComment = await _promptText(
          title: 'Revision Cloud',
          hint: 'Revision comment (e.g. REV 1)',
          initialValue: 'REV 1',
        );
        if (!mounted || revComment == null || revComment.isEmpty) {
          _clearAnnotationInteractionPreview();
          return;
        }
        final minX = math.min(start.point.x, point.x);
        final maxX = math.max(start.point.x, point.x);
        final minY = math.min(start.point.y, point.y);
        final maxY = math.max(start.point.y, point.y);
        final minZ = math.min(start.point.z, point.z);
        final maxZ = math.max(start.point.z, point.z);
        AnnotationWorkspaceRuntime.document.addRevisionCloud(
          viewId: viewId,
          levelId: levelId,
          minX: minX,
          minY: minY,
          minZ: minZ,
          maxX: maxX,
          maxY: maxY,
          maxZ: maxZ,
          comment: revComment,
        );
        _clearAnnotationInteractionPreview();
        _showAnnotationMessage('Revision cloud placed.');
      case AnnotationWorkspaceTool.detailLine:
        final start = AnnotationWorkspaceRuntime.draftStart;
        if (start == null || start.kind != AnnotationDraftKind.detailLine) {
          AnnotationWorkspaceRuntime.draftStart = AnnotationDraftPoint(
            kind: AnnotationDraftKind.detailLine,
            point: point,
            referenceElementId: pickedId,
          );
          _annotationDraftStartScreen =
              snap?.screenPoint ?? details.screenPosition;
          _annotationDraftEndScreen = _annotationDraftStartScreen;
          _annotationSnapPreview = snap;
          _rebuildViewport();
          _showAnnotationMessage('Detail-line start set. Tap the end point.');
          return;
        }
        AnnotationWorkspaceRuntime.cancelDraft();
        AnnotationWorkspaceRuntime.document.addDetailLine(
          viewId: viewId,
          levelId: levelId,
          startX: start.point.x,
          startY: start.point.y,
          startZ: start.point.z,
          endX: point.x,
          endY: point.y,
          endZ: point.z,
        );
        _clearAnnotationInteractionPreview();
        _showAnnotationMessage('Detail line placed.');
      case AnnotationWorkspaceTool.symbol:
        AnnotationWorkspaceRuntime.document.addSymbol(
          viewId: viewId,
          levelId: levelId,
          x: point.x,
          y: point.y,
          z: point.z,
          // Keep the first placement one-tap on a touch device. The marker is
          // the built-in, renderer-independent fallback; a future symbol
          // library can add a picker without putting a raw asset key in the
          // primary placement flow.
          assetKey: 'builtin:marker',
        );
        _clearAnnotationInteractionPreview();
        _showAnnotationMessage('Symbol placed.');
    }
  }

  int? _selectedAnnotationIndex() {
    final selectedId = AnnotationWorkspaceRuntime.selectedAnnotationId.value;
    final viewId = AnnotationWorkspaceRuntime.activeViewId;
    if (selectedId == null || viewId == 0) return null;
    final store = AnnotationWorkspaceRuntime.document.store;
    for (final annotationIndex in store.queryView(viewId)) {
      if (store.annotationIds[annotationIndex] == selectedId) {
        return annotationIndex;
      }
    }
    return null;
  }

  int? _rowForAnnotation(List<int> annotationIndices, int annotationIndex) {
    for (var row = 0; row < annotationIndices.length; row++) {
      if (annotationIndices[row] == annotationIndex) return row;
    }
    return null;
  }

  String? _selectedAnnotationLabel(int annotationIndex) {
    final store = AnnotationWorkspaceRuntime.document.store;
    switch (store.kindAt(annotationIndex)) {
      case AnnotationKind.text:
        final row =
            _rowForAnnotation(store.text.annotationIndices, annotationIndex);
        return row == null ? null : store.strings[store.text.stringIds[row]];
      case AnnotationKind.tag:
        final row =
            _rowForAnnotation(store.tags.annotationIndices, annotationIndex);
        return row == null
            ? null
            : store.strings[store.tags.labelStringIds[row]];
      case AnnotationKind.leaderNote:
        final row = _rowForAnnotation(
            store.leaderNotes.annotationIndices, annotationIndex);
        return row == null
            ? null
            : store.strings[store.leaderNotes.stringIds[row]];
      case AnnotationKind.spotElevation:
        final row = _rowForAnnotation(
            store.spotElevations.annotationIndices, annotationIndex);
        return row == null
            ? null
            : store.strings[store.spotElevations.prefixStringIds[row]];
      case AnnotationKind.revisionCloud:
        final row = _rowForAnnotation(
            store.revisionClouds.annotationIndices, annotationIndex);
        return row == null
            ? null
            : store.strings[store.revisionClouds.commentStringIds[row]];
      case AnnotationKind.linearDimension:
      case AnnotationKind.detailLine:
      case AnnotationKind.symbol:
        return null;
    }
  }

  Future<void> _editSelectedLabel() async {
    final selectedId = AnnotationWorkspaceRuntime.selectedAnnotationId.value;
    final annotationIndex = _selectedAnnotationIndex();
    if (selectedId == null || annotationIndex == null) return;
    final current = _selectedAnnotationLabel(annotationIndex);
    if (current == null) return;
    final value = await _promptText(
      title: 'Edit annotation',
      hint: 'Annotation text',
      initialValue: current,
      actionLabel: 'Save',
    );
    if (!mounted || value == null || value.isEmpty) return;
    final changed = AnnotationWorkspaceRuntime.document
        .replaceAnnotationLabel(selectedId, value);
    if (changed) _showAnnotationMessage('Annotation updated.');
  }

  void _duplicateSelectedAnnotation() {
    final selectedId = AnnotationWorkspaceRuntime.selectedAnnotationId.value;
    if (selectedId == null) return;
    final duplicated =
        AnnotationWorkspaceRuntime.document.duplicateAnnotation(selectedId);
    if (!duplicated) return;
    _showAnnotationMessage('Annotation duplicated.');
  }

  void _toggleSelectedMove() {
    if (AnnotationWorkspaceRuntime.moveSelectedArmed.value) {
      AnnotationWorkspaceRuntime.cancelSelectedMove();
      _showAnnotationMessage('Annotation move cancelled.');
      return;
    }
    if (_selectedAnnotationIndex() == null) return;
    AnnotationWorkspaceRuntime.armSelectedMove();
    _showAnnotationMessage('Tap the new annotation location.');
  }

  void _deleteSelectedAnnotation() {
    final selectedId = AnnotationWorkspaceRuntime.selectedAnnotationId.value;
    if (selectedId == null) return;
    final deleted =
        AnnotationWorkspaceRuntime.document.deleteAnnotation(selectedId);
    if (!deleted) return;
    AnnotationWorkspaceRuntime.clearSelection();
    _showAnnotationMessage('Annotation deleted. Undo is available.');
  }

  Future<String?> _promptText({
    required String title,
    required String hint,
    String initialValue = '',
    String actionLabel = 'Place',
  }) async {
    if (_annotationTextCompleter != null) return null;
    final controller = TextEditingController(text: initialValue);
    final focusNode = FocusNode();
    final completer = Completer<String?>();
    _rebuildViewport(() {
      _annotationTextController = controller;
      _annotationTextFocusNode = focusNode;
      _annotationTextCompleter = completer;
      _annotationTextTitle = title;
      _annotationTextHint = hint;
      _annotationTextActionLabel = actionLabel;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && identical(_annotationTextFocusNode, focusNode)) {
        focusNode.requestFocus();
      }
    });

    final value = await completer.future;
    await SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    await Future<void>.delayed(Duration.zero);
    if (mounted && identical(_annotationTextController, controller)) {
      _rebuildViewport(() {
        _annotationTextController = null;
        _annotationTextFocusNode = null;
        _annotationTextCompleter = null;
      });
    }
    controller.dispose();
    focusNode.dispose();
    return value;
  }

  void _showAnnotationMessage(String value) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(value),
        duration: const Duration(milliseconds: 1400),
      ),
    );
  }
}
