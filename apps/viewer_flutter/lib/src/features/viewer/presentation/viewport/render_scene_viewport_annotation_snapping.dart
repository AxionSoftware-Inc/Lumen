part of 'render_scene_viewport_widget.dart';

extension _RenderSceneViewportAnnotationSnapping on _RenderSceneViewportState {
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
  }) {
    final direct = snap?.modelPoint ?? details.modelPoint;
    if (direct != null) return direct;
    final unprojected = _annotationProjection()?.unprojectPlan(details.screenPosition);
    if (unprojected == null) return null;
    final scene = widget.controller.scene;
    final activeLvlId = AnnotationWorkspaceRuntime.activeLevelId;
    var z = unprojected.z;
    if (scene != null && activeLvlId != 0) {
      for (final lvl in scene.levels) {
        if (lvl.levelId == activeLvlId) {
          z = lvl.elevationMeters;
          break;
        }
      }
    }
    return RenderScenePoint(x: unprojected.x, y: unprojected.y, z: z);
  }

  RenderSceneObject? _resolveFallbackElementForTag(
    RenderScenePoint point, {
    required bool preferRoom,
  }) {
    final scene = widget.controller.scene;
    if (scene == null) return null;
    final activeLvlId = AnnotationWorkspaceRuntime.activeLevelId;

    if (preferRoom) {
      for (final obj in scene.objects) {
        if (obj.kindKey != 'room') continue;
        if (activeLvlId != 0 && obj.levelId != null && obj.levelId != activeLvlId) continue;
        if (point.x >= obj.bounds.min.x &&
            point.x <= obj.bounds.max.x &&
            point.y >= obj.bounds.min.y &&
            point.y <= obj.bounds.max.y) {
          return obj;
        }
      }
    }

    RenderSceneObject? best;
    var bestDist2 = 1.44; // 1.2m radius
    for (final obj in scene.objects) {
      if (obj.elementId == null) continue;
      if (activeLvlId != 0 && obj.levelId != null && obj.levelId != activeLvlId) continue;
      if (preferRoom && obj.kindKey != 'room' && obj.kindKey != 'floor' && obj.kindKey != 'slab') {
        continue;
      }
      final cx = point.x.clamp(obj.bounds.min.x, obj.bounds.max.x);
      final cy = point.y.clamp(obj.bounds.min.y, obj.bounds.max.y);
      final dx = point.x - cx;
      final dy = point.y - cy;
      final d2 = dx * dx + dy * dy;
      if (d2 < bestDist2) {
        bestDist2 = d2;
        best = obj;
      }
    }
    return best;
  }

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

}
