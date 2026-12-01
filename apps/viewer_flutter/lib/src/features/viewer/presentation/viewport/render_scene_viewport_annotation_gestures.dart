part of 'render_scene_viewport_widget.dart';

extension _RenderSceneViewportAnnotationGestures on _RenderSceneViewportState {
  void _routeSceneDragStart(RenderSceneTapDetails details) {
    if (!_annotationModeActive) {
      widget.onSceneDragStart?.call(details);
      return;
    }
    final tool = WorkspaceToolSelection.annotationTool;
    if (tool != AnnotationWorkspaceTool.chainDimension &&
        tool != AnnotationWorkspaceTool.angularDimension) {
      _clearAnnotationInteractionPreview();
    }
    if (tool == AnnotationWorkspaceTool.dimension ||
        tool == AnnotationWorkspaceTool.detailLine ||
        tool == AnnotationWorkspaceTool.leaderNote ||
        tool == AnnotationWorkspaceTool.revisionCloud ||
        tool == AnnotationWorkspaceTool.hatchRegion) {
      final kind = switch (tool) {
        AnnotationWorkspaceTool.dimension => AnnotationDraftKind.dimension,
        AnnotationWorkspaceTool.detailLine => AnnotationDraftKind.detailLine,
        AnnotationWorkspaceTool.leaderNote => AnnotationDraftKind.leaderNote,
        AnnotationWorkspaceTool.revisionCloud =>
          AnnotationDraftKind.revisionCloud,
        AnnotationWorkspaceTool.hatchRegion => AnnotationDraftKind.hatchRegion,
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
        } else if (draft.kind == AnnotationDraftKind.hatchRegion) {
          _placeHatchRectangle(
            viewId: AnnotationWorkspaceRuntime.activeViewId,
            levelId: levelId,
            p1: draft.point,
            p2: point,
          );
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

}
