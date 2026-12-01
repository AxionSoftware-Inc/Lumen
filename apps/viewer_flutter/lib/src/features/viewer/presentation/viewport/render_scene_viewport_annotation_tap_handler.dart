part of 'render_scene_viewport_widget.dart';

extension _RenderSceneViewportAnnotationTapHandler on _RenderSceneViewportState {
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
        tool != AnnotationWorkspaceTool.hatchRegion &&
        tool != AnnotationWorkspaceTool.radialDimension &&
        tool != AnnotationWorkspaceTool.chainDimension &&
        tool != AnnotationWorkspaceTool.angularDimension) {
      if (AnnotationWorkspaceRuntime.draftStart != null ||
          _chainPoints.isNotEmpty ||
          _angularPoints.isNotEmpty) {
        AnnotationWorkspaceRuntime.cancelDraft();
        _clearAnnotationInteractionPreview();
      }
    }
    if (tool != AnnotationWorkspaceTool.chainDimension && _chainPoints.isNotEmpty) {
      _chainPoints.clear();
      _chainRefIds.clear();
    }
    if (tool != AnnotationWorkspaceTool.angularDimension && _angularPoints.isNotEmpty) {
      _angularPoints.clear();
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
          AnnotationWorkspaceRuntime.draftStart = AnnotationDraftPoint(
            kind: AnnotationDraftKind.angularDimension,
            point: point,
            referenceElementId: pickedId,
          );
          _annotationDraftStartScreen =
              snap?.screenPoint ?? details.screenPosition;
          _annotationDraftEndScreen = _annotationDraftStartScreen;
          _annotationSnapPreview = snap;
          _showAnnotationMessage('Burchak uchi belgilandi. 1-nur nuqtasini bosing.');
          _rebuildViewport();
          return;
        } else if (_angularPoints.length == 2) {
          _annotationDraftEndScreen =
              snap?.screenPoint ?? details.screenPosition;
          _annotationSnapPreview = snap;
          _showAnnotationMessage('1-nur belgilandi. 2-nur nuqtasini bosing.');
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
        AnnotationWorkspaceRuntime.cancelDraft();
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
          _showAnnotationMessage('Burchak o‘lchami qo‘yildi: ${outcome.label}');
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
          _showAnnotationMessage('Markaz belgilandi. Yoy chetini bosing.');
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
        _showAnnotationMessage('Radius qo‘yildi: ${outcome.label}');
        return;

      case AnnotationWorkspaceTool.roomTag:
        final object = details.pickedObject ??
            _resolveFallbackElementForTag(point, preferRoom: true);
        if (object == null) {
          _showAnnotationMessage('Xona yoki pol yuzasini bosing.');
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
            'Xona tegi: ${outcome.roomName} (${outcome.areaSquareMeters.toStringAsFixed(1)} m²)');
        return;

      case AnnotationWorkspaceTool.hatchRegion:
        final object = details.pickedObject;
        if (object != null && AnnotationWorkspaceRuntime.draftStart == null) {
          _placeHatchRectangle(
            viewId: viewId,
            levelId: levelId,
            p1: object.bounds.min,
            p2: object.bounds.max,
            overridePattern: object.kindKey == 'wall'
                ? HatchPattern.brick
                : (object.kindKey == 'floor' || object.kindKey == 'slab'
                    ? HatchPattern.concrete
                    : _selectedHatchPattern),
          );
          return;
        }
        final start = AnnotationWorkspaceRuntime.draftStart;
        if (start == null || start.kind != AnnotationDraftKind.hatchRegion) {
          AnnotationWorkspaceRuntime.draftStart = AnnotationDraftPoint(
            kind: AnnotationDraftKind.hatchRegion,
            point: point,
            referenceElementId: pickedId,
          );
          _annotationDraftStartScreen =
              snap?.screenPoint ?? details.screenPosition;
          _annotationDraftEndScreen = _annotationDraftStartScreen;
          _annotationSnapPreview = snap;
          _rebuildViewport();
          _showAnnotationMessage('Shtrix 1-burchagi belgilandi. Qarama-qarshi burchakni bosing.');
          return;
        }
        AnnotationWorkspaceRuntime.cancelDraft();
        _placeHatchRectangle(
          viewId: viewId,
          levelId: levelId,
          p1: start.point,
          p2: point,
        );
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
        var elevMeters = point.z;
        if (details.pickedObject != null) {
          elevMeters = details.pickedObject!.bounds.max.z;
        } else if (elevMeters.abs() < 1e-4 && widget.controller.scene != null) {
          for (final lvl in widget.controller.scene!.levels) {
            if (lvl.levelId == levelId) {
              elevMeters = lvl.elevationMeters;
              break;
            }
          }
        }
        AnnotationWorkspaceRuntime.document.addSpotElevation(
          viewId: viewId,
          levelId: levelId,
          x: point.x,
          y: point.y,
          z: point.z,
          elevationMeters: elevMeters,
          prefix: 'EL. ',
          leaderEndX: point.x + 0.35,
          leaderEndY: point.y + 0.35,
          leaderEndZ: point.z,
        );
        _clearAnnotationInteractionPreview();
        _showAnnotationMessage('Balandlik belgisi qo‘yildi.');
      case AnnotationWorkspaceTool.tag:
        final object = details.pickedObject ??
            _resolveFallbackElementForTag(point, preferRoom: false);
        final elementId = object?.elementId;
        if (object == null || elementId == null) {
          _showAnnotationMessage('Teg qo‘yish uchun BIM elementni bosing.');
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
        _showAnnotationMessage('Teg qo‘yildi: $label');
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
          assetKey: _selectedSymbolKey,
        );
        _clearAnnotationInteractionPreview();
        _showAnnotationMessage('Belgi qo‘yildi.');
    }
  }

  void _placeHatchRectangle({
    required int viewId,
    required int levelId,
    required RenderScenePoint p1,
    required RenderScenePoint p2,
    HatchPattern? overridePattern,
  }) {
    final minX = math.min(p1.x, p2.x);
    final maxX = math.max(p1.x, p2.x);
    final minY = math.min(p1.y, p2.y);
    final maxY = math.max(p1.y, p2.y);
    if ((maxX - minX) < 0.05 || (maxY - minY) < 0.05) {
      _clearAnnotationInteractionPreview();
      _showAnnotationMessage('Shtrix hududi juda kichik.');
      return;
    }
    final poly = <Offset>[
      Offset(minX, minY),
      Offset(maxX, minY),
      Offset(maxX, maxY),
      Offset(minX, maxY),
    ];
    final hatchResult = HatchGeometryEngine.generate(
      polygon: poly,
      pattern: overridePattern ?? _selectedHatchPattern,
    );
    for (final seg in hatchResult.segments.take(80)) {
      AnnotationWorkspaceRuntime.document.addDetailLine(
        viewId: viewId,
        levelId: levelId,
        startX: seg.start.dx,
        startY: seg.start.dy,
        startZ: p1.z,
        endX: seg.end.dx,
        endY: seg.end.dy,
        endZ: p1.z,
      );
    }
    _clearAnnotationInteractionPreview();
    _showAnnotationMessage('Shtrix chizildi (${hatchResult.segments.length} chiziq).');
  }

  void _finishChainDimension() {
    AnnotationWorkspaceRuntime.cancelDraft();
    _clearAnnotationInteractionPreview();
    _rebuildViewport();
    _showAnnotationMessage('Zanjir o‘lcham yakunlandi.');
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

}
