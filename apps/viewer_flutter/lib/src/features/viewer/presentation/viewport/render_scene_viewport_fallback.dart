part of 'render_scene_viewport_widget.dart';

/// Android PlatformView wrapper and fallback gesture/authoring surface.
class _AndroidRenderSceneView extends StatelessWidget {
  const _AndroidRenderSceneView({
    required this.controller,
  });

  final RenderSceneViewportController controller;

  @override
  Widget build(BuildContext context) {
    final nativeClipOwnsInteraction = controller.nativeOwnsClipGestures;
    return AndroidView(
      // Controller notifications are frequent during pan/zoom and authoring.
      // Keep the PlatformView identity stable so Flutter rebuilds its wrapper
      // without tearing down TextureView/Filament underneath it.
      key: ValueKey<RenderSceneViewportController>(controller),
      viewType: 'tbe/render_scene_view',
      layoutDirection: TextDirection.ltr,
      // Scene transfer is intentionally deferred to the per-view channel as
      // JSON. StandardMessageCodec creation payloads proved unreliable for
      // deeply nested mesh arrays on several Android devices.
      creationParams: const <String, Object?>{},
      creationParamsCodec: const StandardMessageCodec(),
      gestureRecognizers:
          nativeClipOwnsInteraction || controller.projectionMode.is3D
              ? <Factory<OneSequenceGestureRecognizer>>{
                  Factory<OneSequenceGestureRecognizer>(
                    () => EagerGestureRecognizer(),
                  ),
                }
              : const <Factory<OneSequenceGestureRecognizer>>{},
      onPlatformViewCreated: controller.attachNativeBridge,
    );
  }
}

class _FallbackRenderSceneView extends StatefulWidget {
  const _FallbackRenderSceneView({
    required this.controller,
    required this.interactionMode,
    required this.onSceneTap,
    required this.onSceneDragStart,
    required this.onSceneDragUpdate,
    required this.onSceneDragEnd,
    this.onSceneMultiTouchStart,
    required this.onSceneSecondaryTap,
    required this.onSceneHover,
    this.annotationGestureMode = false,
    required this.authoringPickKinds,
    required this.directSurfaceDrag,
    required this.planPickResolver,
    required this.onLevelElevationSubmitted,
    required this.draftSurfaceWallIds,
    required this.draftWallThicknessMeters,
    required this.draftWallHeightMeters,
    this.draftWallEditElementId,
    required this.showDiagnostics,
    this.rendererChild,
    this.nativeRenderer = false,
    this.units = const ProjectUnitSettings.defaults(),
  });

  final RenderSceneViewportController controller;
  final RenderSceneInteractionMode interactionMode;
  final ValueChanged<RenderSceneTapDetails>? onSceneTap;
  final ValueChanged<RenderSceneTapDetails>? onSceneDragStart;
  final ValueChanged<RenderSceneTapDetails>? onSceneDragUpdate;
  final ValueChanged<RenderSceneTapDetails>? onSceneDragEnd;
  final VoidCallback? onSceneMultiTouchStart;
  final ValueChanged<RenderSceneTapDetails>? onSceneSecondaryTap;
  final ValueChanged<RenderSceneTapDetails>? onSceneHover;

  /// Annotation gestures are kept on the shared Flutter surface even when a
  /// native 3D renderer is present. This prevents a one-finger annotation
  /// drag from being interpreted simultaneously as a Filament camera gesture.
  final bool annotationGestureMode;
  final Set<String> authoringPickKinds;
  final bool directSurfaceDrag;
  final RenderScenePlanPickResolver? planPickResolver;
  final Future<void> Function(RenderSceneLevel level, String value)?
      onLevelElevationSubmitted;
  final Set<int> draftSurfaceWallIds;
  final double draftWallThicknessMeters;
  final double draftWallHeightMeters;
  final int? draftWallEditElementId;
  final bool showDiagnostics;
  final Widget? rendererChild;
  final bool nativeRenderer;
  final ProjectUnitSettings units;

  @override
  State<_FallbackRenderSceneView> createState() =>
      _FallbackRenderSceneViewState();
}

class _FallbackRenderSceneViewState extends State<_FallbackRenderSceneView> {
  Offset? _lastPointerPosition;
  Offset? _pointerDownPosition;
  RenderSceneObject? _pointerDownObject;
  RenderScenePoint? _pointerDownModelPoint;
  int? _activePointer;
  final Set<int> _activePointers = <int>{};
  bool _isSecondaryDrag = false;
  int _activePointerCount = 0;
  bool _multiTouchOccurred = false;
  bool _sceneDragStarted = false;
  Timer? _longPressTimer;
  bool _touchRectangleArmed = false;
  final ViewportInteractionController _interaction =
      ViewportInteractionController();
  final ViewportGestureController _gesture = ViewportGestureController();

  ViewportSelectionModifiers _selectionModifiers() {
    final keys = HardwareKeyboard.instance.logicalKeysPressed;
    return ViewportSelectionModifiers.fromKeyboard(
      control: keys.contains(LogicalKeyboardKey.controlLeft) ||
          keys.contains(LogicalKeyboardKey.controlRight) ||
          keys.contains(LogicalKeyboardKey.metaLeft) ||
          keys.contains(LogicalKeyboardKey.metaRight),
      shift: keys.contains(LogicalKeyboardKey.shiftLeft) ||
          keys.contains(LogicalKeyboardKey.shiftRight),
    );
  }

  double _tapDistanceThreshold(PointerEvent event) {
    if (event.kind == PointerDeviceKind.touch) {
      return controller.projectionMode == RenderSceneProjectionMode.isometric
          ? 22.0
          : 18.0;
    }
    if (event.kind == PointerDeviceKind.stylus ||
        event.kind == PointerDeviceKind.invertedStylus) {
      return 12.0;
    }
    return 8.0;
  }

  bool _usesTouchNavigation(PointerEvent event) =>
      event.kind == PointerDeviceKind.touch;

  void _scheduleTouchRectangleSelect(PointerDownEvent event) {
    _longPressTimer?.cancel();
    _touchRectangleArmed = false;
    if (!_usesTouchNavigation(event) ||
        widget.interactionMode != RenderSceneInteractionMode.select ||
        widget.annotationGestureMode) {
      return;
    }
    _longPressTimer = Timer(const Duration(milliseconds: 420), () {
      if (!mounted ||
          _activePointer != event.pointer ||
          _activePointerCount != 1) {
        return;
      }
      _interaction.armRectangleSelect();
      _touchRectangleArmed =
          _interaction.intent == ViewportDragIntent.rectangleSelect;
      if (_touchRectangleArmed) {
        setState(() {});
      }
    });
  }

  RenderSceneLevel? _pickLevelAtPosition(
    RenderScene scene,
    Size size,
    Offset localPosition,
  ) =>
      RenderSceneViewportHitTest.levelAtPosition(
        scene: scene,
        controller: controller,
        size: size,
        localPosition: localPosition,
      );

  Iterable<MapEntry<String, Rect>> _selectionCandidates(
    RenderScene scene,
    Size size,
  ) =>
      RenderSceneViewportHitTest.selectionCandidates(
        scene: scene,
        controller: controller,
        size: size,
      );

  RenderSceneObject? _pickObject(
    RenderScene scene,
    Size size,
    Offset position, {
    bool touchFriendly = false,
  }) =>
      RenderSceneViewportHitTest.objectAtPosition(
        scene: scene,
        controller: controller,
        size: size,
        position: position,
        interactionMode: widget.interactionMode,
        authoringPickKinds: widget.authoringPickKinds,
        planPickResolver: widget.planPickResolver,
        touchFriendly: touchFriendly,
      );

  RenderSceneTapDetails _sceneDetails(
    RenderScene scene,
    Size size,
    Offset localPosition,
    Offset globalPosition, {
    bool touchFriendly = false,
  }) =>
      RenderSceneViewportHitTest.details(
        scene: scene,
        controller: controller,
        size: size,
        localPosition: localPosition,
        globalPosition: globalPosition,
        interactionMode: widget.interactionMode,
        authoringPickKinds: widget.authoringPickKinds,
        planPickResolver: widget.planPickResolver,
        touchFriendly: touchFriendly,
        pointerCount: _activePointerCount,
      );

  RenderSceneTapDetails _sceneDragDetails(
    RenderScene scene,
    Size size,
    Offset localPosition,
    Offset globalPosition,
  ) =>
      RenderSceneTapDetails(
        screenPosition: localPosition,
        globalPosition: globalPosition,
        modelPoint: controller.screenToModelPlan(localPosition, size),
        pickedObject: null,
        pointerCount: _activePointerCount,
      );

  RenderSceneViewportController get controller => widget.controller;

  bool get _usesDirectAuthoringDrag => switch (widget.interactionMode) {
        RenderSceneInteractionMode.addWall ||
        RenderSceneInteractionMode.addDoor ||
        RenderSceneInteractionMode.addWindow =>
          true,
        RenderSceneInteractionMode.addFloor ||
        RenderSceneInteractionMode.addCeiling ||
        RenderSceneInteractionMode.addRoof =>
          widget.directSurfaceDrag,
        _ => false,
      };

  @override
  Widget build(BuildContext context) {
    final scene = controller.scene;
    if (scene == null) {
      return const Center(
        child: Text('Load a RenderScene sample to preview the viewport.'),
      );
    }

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final size = constraints.biggest;
        // The Android Filament host owns all 3D camera gestures. The previous
        // flag only covered section-box handles, so normal 3D pinch updates
        // could also reach Flutter's camera controller and replay a stale orbit
        // snapshot when the pinch ended.
        final nativeOwnedInteraction = widget.nativeRenderer &&
            controller.projectionMode.is3D &&
            !widget.annotationGestureMode;
        controller.setViewportSize(size);
        RenderSceneLevel? inlineLevel;
        Offset? inlineLevelOrigin;
        if (controller.selectedLevelId != null &&
            controller.projectionMode.isElevation) {
          final projection = RenderSceneProjection(
            sceneBounds: scene.bounds,
            canvasSize: size,
            projectionMode: controller.projectionMode,
            orbitProjectionStyle: controller.orbitProjectionStyle,
            planCamera: controller.planCamera,
            camera: controller.camera,
            padding: FallbackRenderScenePainter.padding,
          );
          for (final overlay in buildLevelOverlayEntries(
            scene: scene,
            projectionMode: controller.projectionMode,
            projection: projection,
          )) {
            if (overlay.level.levelId == controller.selectedLevelId) {
              inlineLevel = overlay.level;
              inlineLevelOrigin = overlay.labelOrigin + const Offset(0, 16);
              break;
            }
          }
        }

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onScaleStart: (ScaleStartDetails details) {
            _gesture.handleScaleStart(
              details,
              target: controller,
              nativeOwned: nativeOwnedInteraction,
            );
          },
          onScaleUpdate: (ScaleUpdateDetails details) {
            _longPressTimer?.cancel();
            _touchRectangleArmed = false;
            _gesture.handleScaleUpdate(
              details,
              target: controller,
              viewportSize: size,
              nativeOwned: nativeOwnedInteraction,
            );
          },
          onScaleEnd: (_) {
            _gesture.handleScaleEnd(
              nativeOwned: nativeOwnedInteraction,
              target: controller,
            );
          },
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerSignal: (PointerSignalEvent event) {
              _gesture.handlePointerSignal(
                event,
                target: controller,
                viewportSize: size,
                nativeOwned: nativeOwnedInteraction,
              );
            },
            onPointerDown: (PointerDownEvent event) {
              _activePointers.add(event.pointer);
              _activePointerCount = _activePointers.length;
              if (nativeOwnedInteraction) {
                // The native Filament host owns the live 3D camera and its
                // exact ray picker. Do not also send the same pointer to the
                // fallback scene tap callback: that callback has no native
                // mesh and would interpret the tap as an empty-space miss,
                // clearing the selection immediately after Filament found it.
                if (_activePointers.length > 1) {
                  _multiTouchOccurred = true;
                }
                _activePointer = event.pointer;
                _pointerDownPosition = event.localPosition;
                _lastPointerPosition = event.localPosition;
                _isSecondaryDrag = event.buttons == kSecondaryMouseButton ||
                    event.buttons == kMiddleMouseButton;
                return;
              }
              if (_activePointers.length > 1) {
                _multiTouchOccurred = true;
                // A second finger belongs to pan/zoom navigation. Cancel the
                // active one-finger authoring gesture so lifting the second
                // finger cannot accidentally finish a boundary or rectangle.
                _longPressTimer?.cancel();
                _touchRectangleArmed = false;
                if (_usesDirectAuthoringDrag) {
                  _sceneDragStarted = false;
                }
                widget.onSceneMultiTouchStart?.call();
              }
              _activePointer = event.pointer;
              _pointerDownPosition = event.localPosition;
              _lastPointerPosition = event.localPosition;
              _pointerDownObject = null;
              _pointerDownModelPoint = null;
              final isKeyboardPan = HardwareKeyboard.instance.isLogicalKeyPressed(LogicalKeyboardKey.space) ||
                  HardwareKeyboard.instance.isAltPressed;
              _isSecondaryDrag = event.buttons == kSecondaryMouseButton ||
                  event.buttons == kMiddleMouseButton ||
                  (event.buttons == kPrimaryMouseButton && isKeyboardPan);
              _sceneDragStarted = false;
              _scheduleTouchRectangleSelect(event);
              if (!_isSecondaryDrag &&
                  widget.interactionMode == RenderSceneInteractionMode.select) {
                final picked = _pickObject(
                      scene,
                      size,
                      event.localPosition,
                      touchFriendly: _usesTouchNavigation(event),
                    ) ??
                    (controller.selectedElementId != null
                        ? scene.objects
                            .where((o) =>
                                o.elementId?.toString() ==
                                controller.selectedElementId)
                            .firstOrNull
                        : null);
                _pointerDownObject = picked;
                _pointerDownModelPoint =
                    controller.screenToModelPlan(event.localPosition, size);
                _interaction.begin(
                  position: event.localPosition,
                  elementId: picked?.elementId?.toString(),
                  modifiers: _selectionModifiers(),
                  allowObjectDrag: !controller.projectionMode.is3D &&
                      !widget.annotationGestureMode,
                  requireRectangleArm: _usesTouchNavigation(event),
                );
              }
              if (!_isSecondaryDrag &&
                  widget.interactionMode != RenderSceneInteractionMode.select &&
                  (widget.interactionMode ==
                          RenderSceneInteractionMode.moveWall ||
                      widget.interactionMode ==
                          RenderSceneInteractionMode.moveLevel ||
                      widget.interactionMode ==
                          RenderSceneInteractionMode.moveOpening)) {
                final picked = _pickObject(
                  scene,
                  size,
                  event.localPosition,
                  touchFriendly: _usesTouchNavigation(event),
                );
                final modelPoint =
                    controller.screenToModelPlan(event.localPosition, size);
                final pickedLevel =
                    _pickLevelAtPosition(scene, size, event.localPosition);
                final details = RenderSceneTapDetails(
                  screenPosition: event.localPosition,
                  globalPosition: event.position,
                  modelPoint: modelPoint,
                  pickedObject: pickedLevel != null ? null : picked,
                  pickedLevel: pickedLevel,
                );
                widget.onSceneDragStart?.call(details);
                _sceneDragStarted = true;
              }
              if (!_isSecondaryDrag &&
                  _usesDirectAuthoringDrag &&
                  !widget.directSurfaceDrag) {
                widget.onSceneDragStart?.call(_sceneDetails(
                  scene,
                  size,
                  event.localPosition,
                  event.position,
                  touchFriendly: _usesTouchNavigation(event),
                ));
                _sceneDragStarted = true;
              } else if (!_isSecondaryDrag &&
                  widget.interactionMode != RenderSceneInteractionMode.select) {
                // Touch has no hover state. Resolve the candidate immediately
                // on contact so Pick Wall/Room and hosted openings get the
                // same live preview a mouse user receives before clicking.
                _emitHover(
                  scene,
                  size,
                  event.localPosition,
                  event.position,
                  touchFriendly: _usesTouchNavigation(event),
                );
              }
            },
            onPointerPanZoomStart: (_) {
              _gesture.handleTrackpadStart(
                nativeOwned: nativeOwnedInteraction,
              );
            },
            onPointerPanZoomUpdate: (PointerPanZoomUpdateEvent event) {
              _gesture.handleTrackpadUpdate(
                event,
                target: controller,
                viewportSize: size,
                nativeOwned: nativeOwnedInteraction,
              );
            },
            onPointerPanZoomEnd: (_) {
              _gesture.handleTrackpadEnd(
                nativeOwned: nativeOwnedInteraction,
              );
            },
            onPointerHover: (PointerHoverEvent event) {
              if (widget.interactionMode == RenderSceneInteractionMode.select &&
                  !widget.annotationGestureMode) {
                return;
              }
              _emitHover(scene, size, event.localPosition, event.position);
            },
            onPointerMove: (PointerMoveEvent event) {
              if (nativeOwnedInteraction) {
                _lastPointerPosition = event.localPosition;
                return;
              }
              if (_activePointers.length > 1 || _multiTouchOccurred) {
                _longPressTimer?.cancel();
                _touchRectangleArmed = false;
                _lastPointerPosition = event.localPosition;
                return;
              }
              if (_activePointer != event.pointer) {
                return;
              }

              final last = _lastPointerPosition;
              if (last == null) {
                _lastPointerPosition = event.localPosition;
                return;
              }

              final delta = event.localPosition - last;
              if (widget.annotationGestureMode &&
                  !_sceneDragStarted &&
                  !_isSecondaryDrag) {
                widget.onSceneHover?.call(_sceneDetails(
                  scene,
                  size,
                  event.localPosition,
                  event.position,
                  touchFriendly: _usesTouchNavigation(event),
                ));
              }
              if (_isSecondaryDrag) {
                _gesture.handleSecondaryDrag(
                  delta,
                  target: controller,
                  viewportSize: size,
                  nativeOwned: nativeOwnedInteraction,
                );
                _lastPointerPosition = event.localPosition;
                return;
              }
              if (controller.projectionMode.is3D &&
                  widget.interactionMode == RenderSceneInteractionMode.select &&
                  !widget.annotationGestureMode &&
                  !_sceneDragStarted) {
                final isPan = HardwareKeyboard.instance.isShiftPressed ||
                    HardwareKeyboard.instance
                        .isLogicalKeyPressed(LogicalKeyboardKey.space);
                if (isPan) {
                  controller.panOrbitBy(delta, size);
                } else {
                  controller.orbitBy(delta, size);
                }
                _lastPointerPosition = event.localPosition;
                return;
              }
              if (widget.interactionMode == RenderSceneInteractionMode.select &&
                  !_isSecondaryDrag &&
                  !widget.annotationGestureMode) {
                final rectangle = _interaction.update(event.localPosition);
                if (_interaction.intent == ViewportDragIntent.rectangleSelect) {
                  controller.setSelectionRectangle(
                    rectangle,
                    crossing: _interaction.isCrossingSelection,
                  );
                  _lastPointerPosition = event.localPosition;
                  return;
                }
              }
              final movedFromDown = _pointerDownPosition == null
                  ? 0.0
                  : (event.localPosition - _pointerDownPosition!).distance;
              if (_usesTouchNavigation(event) &&
                  movedFromDown > _tapDistanceThreshold(event)) {
                _longPressTimer?.cancel();
                _touchRectangleArmed = false;
              }
              if (!_sceneDragStarted &&
                  !_isSecondaryDrag &&
                  widget.interactionMode == RenderSceneInteractionMode.select &&
                  (!controller.projectionMode.is3D ||
                      widget.annotationGestureMode) &&
                  _pointerDownPosition != null &&
                  (event.localPosition - _pointerDownPosition!).distance >
                      _tapDistanceThreshold(event)) {
                // Keep the object and model point from pointer-down. Endpoint
                // handles are visual overlay geometry, so after the finger
                // moves away from the handle a fresh pick at the current
                // position can no longer identify the wall or its endpoint.
                // Starting the drag from the original hit preserves the
                // start/end handle intent for the wall editor.
                final initialObject = _pointerDownObject;
                final picked = initialObject ??
                    _pickObject(
                      scene,
                      size,
                      event.localPosition,
                      touchFriendly: _usesTouchNavigation(event),
                    );
                final modelPoint = initialObject != null
                    ? (_pointerDownModelPoint ??
                        controller.screenToModelPlan(
                          event.localPosition,
                          size,
                        ))
                    : controller.screenToModelPlan(event.localPosition, size);
                final pickedLevel = initialObject == null
                    ? _pickLevelAtPosition(scene, size, event.localPosition)
                    : null;
                widget.onSceneDragStart?.call(RenderSceneTapDetails(
                  screenPosition: event.localPosition,
                  globalPosition: event.position,
                  modelPoint: modelPoint,
                  pickedObject: pickedLevel == null ? picked : null,
                  pickedLevel: pickedLevel,
                  gestureStartPosition: _pointerDownPosition,
                ));
                _sceneDragStarted = true;
              }
              // Surface boundary/rectangle authoring waits until the first
              // finger actually moves. If a second finger arrives while the
              // first is still down, the pinch is navigation and no initial
              // boundary point is committed.
              if (!_sceneDragStarted &&
                  !_isSecondaryDrag &&
                  widget.directSurfaceDrag &&
                  _activePointerCount == 1 &&
                  movedFromDown > _tapDistanceThreshold(event)) {
                final startPosition =
                    _pointerDownPosition ?? event.localPosition;
                widget.onSceneDragStart?.call(_sceneDetails(
                  scene,
                  size,
                  startPosition,
                  event.position,
                  touchFriendly: _usesTouchNavigation(event),
                ));
                _sceneDragStarted = true;
              }
              if (_sceneDragStarted &&
                  (widget.interactionMode ==
                          RenderSceneInteractionMode.select ||
                      widget.interactionMode ==
                          RenderSceneInteractionMode.moveWall ||
                      widget.interactionMode ==
                          RenderSceneInteractionMode.moveLevel ||
                      widget.interactionMode ==
                          RenderSceneInteractionMode.moveOpening ||
                      _usesDirectAuthoringDrag ||
                      widget.annotationGestureMode)) {
                final details = widget.interactionMode ==
                            RenderSceneInteractionMode.select ||
                        widget.interactionMode ==
                            RenderSceneInteractionMode.moveWall ||
                        widget.interactionMode ==
                            RenderSceneInteractionMode.moveLevel ||
                        widget.interactionMode ==
                            RenderSceneInteractionMode.moveOpening
                    ? _sceneDragDetails(
                        scene,
                        size,
                        event.localPosition,
                        event.position,
                      )
                    : _sceneDetails(
                        scene,
                        size,
                        event.localPosition,
                        event.position,
                        touchFriendly: _usesTouchNavigation(event),
                      );
                widget.onSceneDragUpdate?.call(details);
              } else if (widget.interactionMode !=
                  RenderSceneInteractionMode.select) {
                _emitHover(
                  scene,
                  size,
                  event.localPosition,
                  event.position,
                  touchFriendly: _usesTouchNavigation(event),
                );
              }

              _lastPointerPosition = event.localPosition;
            },
            onPointerUp: (PointerUpEvent event) async {
              _activePointers.remove(event.pointer);
              _activePointerCount = _activePointers.length;

              if (nativeOwnedInteraction) {
                final down = _pointerDownPosition;
                final moved = down == null
                    ? double.infinity
                    : (event.localPosition - down).distance;
                if (!_multiTouchOccurred &&
                    _activePointers.isEmpty &&
                    _activePointer == event.pointer &&
                    !_isSecondaryDrag &&
                    moved < _tapDistanceThreshold(event)) {
                  await controller.pickNativeAt(event.localPosition, size);
                }
                if (_activePointers.isEmpty) {
                  _clearPointerState();
                }
                return;
              }

              if (_activePointers.isNotEmpty) {
                return;
              }

              if (_multiTouchOccurred) {
                // Do not turn the final finger-up of a pinch into a one-finger
                // tap. This is especially important before the first boundary
                // point, when the gesture must leave the draft untouched.
                _clearPointerState();
                return;
              }

              if (_activePointer != event.pointer) {
                _clearPointerState();
                return;
              }

              // Android can report a release coordinate that is a few frames
              // behind the last move sample. Authoring must commit at the
              // same point that was shown under the finger, otherwise an
              // opening or wall endpoint visibly jumps on release.
              final releasePosition =
                  _lastPointerPosition ?? event.localPosition;
              final down = _pointerDownPosition;
              final moved = down == null
                  ? double.infinity
                  : (releasePosition - down).distance;
              if (widget.interactionMode == RenderSceneInteractionMode.select &&
                  _interaction.intent == ViewportDragIntent.rectangleSelect &&
                  controller.selectionRectangle != null) {
                final rectangle = controller.selectionRectangle!;
                // Clear the visual overlay before the controller notification.
                // Otherwise the notification schedules a frame with the old blue
                // rectangle and it appears as if the selection did not commit.
                controller.setSelectionRectangle(null);
                final ids = _interaction.resolveRectangle(
                  current: ViewportSelectionState(
                    selectedElementIds: controller.selectedElementIds,
                    activeElementId: controller.activeElementId,
                  ),
                  candidates: _selectionCandidates(scene, size),
                  rect: rectangle,
                );
                await controller.selectElements(
                  ids,
                  activeElementId: ids.isEmpty ? null : ids.last,
                );
                await controller.highlightElement(controller.activeElementId);
                _clearPointerState();
                return;
              }
              if (_sceneDragStarted &&
                  (widget.interactionMode ==
                          RenderSceneInteractionMode.select ||
                      widget.interactionMode ==
                          RenderSceneInteractionMode.moveWall ||
                      widget.interactionMode ==
                          RenderSceneInteractionMode.moveLevel ||
                      widget.interactionMode ==
                          RenderSceneInteractionMode.moveOpening ||
                      _usesDirectAuthoringDrag ||
                      widget.annotationGestureMode)) {
                final details = widget.interactionMode ==
                            RenderSceneInteractionMode.select ||
                        widget.interactionMode ==
                            RenderSceneInteractionMode.moveWall ||
                        widget.interactionMode ==
                            RenderSceneInteractionMode.moveLevel ||
                        widget.interactionMode ==
                            RenderSceneInteractionMode.moveOpening
                    ? _sceneDragDetails(
                        scene,
                        size,
                        releasePosition,
                        event.position,
                      )
                    : _sceneDetails(
                        scene,
                        size,
                        releasePosition,
                        event.position,
                        touchFriendly: _usesTouchNavigation(event),
                      );
                widget.onSceneDragEnd?.call(details);
                _sceneDragStarted = false;
                _clearPointerState();
                return;
              }
              // In native renderer mode (Android), native Filament / SelectionOverlay
              // In native 3D mode, Android Filament owns the live camera raycast and
              // is the single authoritative owner of picking to eliminate double picking.
              // In 2D plan, Flutter's planPickResolver and hit test accurately resolve
              // 2D architectural symbols (doors, windows, furniture, wall boundaries).
              if (widget.nativeRenderer &&
                  controller.projectionMode.is3D &&
                  widget.interactionMode == RenderSceneInteractionMode.select &&
                  !widget.annotationGestureMode) {
                if (moved < _tapDistanceThreshold(event)) {
                  await controller.pickNativeAt(event.localPosition, size);
                }
                _clearPointerState();
                return;
              }
              if (moved < _tapDistanceThreshold(event)) {
                final picked = _pickObject(
                  scene,
                  size,
                  releasePosition,
                  touchFriendly: _usesTouchNavigation(event),
                );

                final modelPoint =
                    controller.screenToModelPlan(releasePosition, size);
                final pickedLevel =
                    _pickLevelAtPosition(scene, size, releasePosition);
                final details = RenderSceneTapDetails(
                  screenPosition: releasePosition,
                  globalPosition: event.position,
                  modelPoint: modelPoint,
                  pickedObject: pickedLevel != null ? null : picked,
                  pickedLevel: pickedLevel,
                );

                if (_isSecondaryDrag) {
                  widget.onSceneSecondaryTap?.call(details);
                  _clearPointerState();
                  return;
                }

                if (widget.interactionMode ==
                    RenderSceneInteractionMode.select) {
                  final id = picked?.elementId?.toString();
                  final ids = _interaction.resolveClick(
                    current: ViewportSelectionState(
                      selectedElementIds: controller.selectedElementIds,
                      activeElementId: controller.activeElementId,
                      selectedLevelId: controller.selectedLevelId,
                    ),
                    elementId: id,
                  );
                  await controller.selectElements(
                    ids,
                    activeElementId: id != null && ids.contains(id)
                        ? id
                        : (ids.isEmpty ? null : ids.last),
                  );
                  await controller.highlightElement(controller.activeElementId);
                  widget.onSceneTap?.call(details);
                } else {
                  widget.onSceneTap?.call(details);
                }
              }

              _clearPointerState();
            },
            onPointerCancel: (PointerCancelEvent event) {
              _activePointers.remove(event.pointer);
              _activePointerCount = _activePointers.length;
              if (_activePointers.isEmpty) {
                _clearPointerState();
              }
            },
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                widget.rendererChild ??
                    RepaintBoundary(
                      child: CustomPaint(
                        painter: FallbackRenderScenePainter(
                          controller: controller,
                          repaint: controller,
                          scene: scene,
                          visibleKinds: controller.visibleKinds,
                          selectedElementIds: controller.selectedElementIds,
                          activeElementId: controller.activeElementId,
                          selectedLevelId: controller.selectedLevelId,
                          selectionRect: controller.selectionRectangle,
                          highlightedElementId: controller.highlightedElementId,
                          projectionMode: controller.projectionMode,
                          interactionMode: widget.interactionMode,
                          orbitProjectionStyle: controller.orbitProjectionStyle,
                          displayStyle: controller.displayStyle,
                          viewportTheme: controller.viewportTheme,
                          units: widget.units,
                          camera: controller.camera,
                          planCamera: controller.planCamera,
                          draftWallStart: controller.draftWallStart,
                          draftWallEnd: controller.draftWallEnd,
                          draftWallArc: controller.draftWallArc,
                          draftOpening: controller.draftOpening,
                          draftSurface: controller.draftSurface,
                          draftObjectMove: controller.draftObjectMove,
                          draftWallThicknessMeters:
                              widget.draftWallThicknessMeters,
                          draftWallHeightMeters: widget.draftWallHeightMeters,
                          draftWallEditElementId: widget.draftWallEditElementId,
                        ),
                        size: Size.infinite,
                      ),
                    ),
                if (widget.nativeRenderer &&
                    controller.projectionMode.isElevation)
                  IgnorePointer(
                    child: CustomPaint(
                      // [FIX: Elevation/Section Pan & Zoom Level Sync]
                      // Avval bu yerda 'controller' va 'repaint: controller' berilmagan edi.
                      // Natijada pan/zoom paytida camera o'zgarsa ham, bu CustomPaint qayta
                      // chizilmasdan (paint chaqirilmay) qavat chiziqlari (level lines)
                      // ekranning eski koordinatasida qotib qolar, bino esa alohida siljirdi.
                      // 'repaint: controller' ulanishi bilan levellar bino bilan 100% lockstep harakatlanadi.
                      painter: RenderSceneLevelOverlayPainter(
                        controller: controller,
                        repaint: controller,
                        scene: scene,
                        projectionMode: controller.projectionMode,
                        orbitProjectionStyle: controller.orbitProjectionStyle,
                        planCamera: controller.planCamera,
                        camera: controller.camera,
                        selectedLevelId: controller.selectedLevelId,
                        units: widget.units,
                        padding: FallbackRenderScenePainter.padding,
                      ),
                      size: Size.infinite,
                    ),
                  ),
                if (inlineLevel != null && inlineLevelOrigin != null)
                  Positioned(
                    left: inlineLevelOrigin.dx.clamp(8.0, size.width - 132.0),
                    top: inlineLevelOrigin.dy.clamp(8.0, size.height - 42.0),
                    child: _InlineLevelElevationField(
                      key: ValueKey<int>(inlineLevel.levelId),
                      level: inlineLevel,
                      units: widget.units,
                      onSubmitted: widget.onLevelElevationSubmitted,
                    ),
                  ),
                if (widget.nativeRenderer)
                  IgnorePointer(
                    child: CustomPaint(
                      painter: NativeDraftOverlayPainter(
                        scene: scene,
                        projectionMode: controller.projectionMode,
                        orbitProjectionStyle: controller.orbitProjectionStyle,
                        units: widget.units,
                        camera: controller.camera,
                        planCamera: controller.planCamera,
                        draftWallStart: controller.draftWallStart,
                        draftWallEnd: controller.draftWallEnd,
                        draftWallArc: controller.draftWallArc,
                        draftOpening: controller.draftOpening,
                        draftSurface: controller.draftSurface,
                        pickedWallIds: widget.draftSurfaceWallIds,
                        visibleKinds: controller.visibleKinds,
                        wallThicknessMeters: widget.draftWallThicknessMeters,
                        activeElementId: controller.activeElementId,
                        selectedLevelId: controller.selectedLevelId,
                        interactionMode: widget.interactionMode,
                        draftWallEditElementId: widget.draftWallEditElementId,
                      ),
                      size: Size.infinite,
                    ),
                  ),
                if (kDebugMode && widget.showDiagnostics)
                  IgnorePointer(
                    child: CustomPaint(
                      painter: RenderSceneGeometryDiagnosticsPainter(
                        scene: scene,
                        visibleKinds: controller.visibleKinds,
                        projectionMode: controller.projectionMode,
                        orbitProjectionStyle: controller.orbitProjectionStyle,
                        camera: controller.camera,
                        planCamera: controller.planCamera,
                      ),
                      size: Size.infinite,
                    ),
                  ),
                if (kDebugMode && widget.showDiagnostics)
                  Positioned(
                    right: 12,
                    top: 12,
                    child: _ViewportStatsCard(
                      scene: scene,
                      native: widget.nativeRenderer,
                      units: widget.units,
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _emitHover(
    RenderScene scene,
    Size size,
    Offset localPosition,
    Offset globalPosition, {
    bool touchFriendly = false,
  }) {
    final picked = _pickObject(
      scene,
      size,
      localPosition,
      touchFriendly: touchFriendly,
    );
    final details = RenderSceneTapDetails(
      screenPosition: localPosition,
      globalPosition: globalPosition,
      modelPoint: controller.screenToModelPlan(localPosition, size),
      pickedObject: picked,
    );
    widget.onSceneHover?.call(details);
  }

  void _clearPointerState() {
    _longPressTimer?.cancel();
    _longPressTimer = null;
    _touchRectangleArmed = false;
    _activePointers.clear();
    _activePointer = null;
    _pointerDownPosition = null;
    _pointerDownObject = null;
    _pointerDownModelPoint = null;
    _lastPointerPosition = null;
    _isSecondaryDrag = false;
    _activePointerCount = 0;
    _multiTouchOccurred = false;
    _gesture.reset();
    _sceneDragStarted = false;
    controller.setSelectionRectangle(null);
    _interaction.reset();
  }
}
