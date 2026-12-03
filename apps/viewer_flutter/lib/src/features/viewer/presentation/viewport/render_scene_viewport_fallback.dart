import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../core/domain/units/project_unit_settings.dart';
import '../../../authoring/application/geometry/datum_guide_editor.dart';
import '../../../authoring/application/scene/render_scene_editor.dart';
import '../../../elements/application/parameters/stair_element_parameters.dart';
import 'render_scene_level_overlay.dart';
import 'render_scene_touch_predictor.dart';
import 'render_scene_viewport_controller.dart';
import 'render_scene_viewport_fallback_canvas.dart';
import 'render_scene_viewport_hit_test.dart';
import 'render_scene_viewport_painter.dart';
import 'render_scene_viewport_planar.dart';
import 'render_scene_viewport_projection.dart';
import 'render_scene_viewport_types.dart';
import 'viewport_gesture_controller.dart';
import 'viewport_interaction.dart';

class FallbackRenderSceneView extends StatefulWidget {
  const FallbackRenderSceneView({
    required this.controller,
    required this.interactionMode,
    required this.onSceneTap,
    required this.onSceneDragStart,
    required this.onSceneDragUpdate,
    required this.onSceneDragEnd,
    this.onSceneMultiTouchStart,
    this.onSceneMultiTouchEnd,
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
    this.scaleDenominator = 100,
    this.units = const ProjectUnitSettings.defaults(),
  });

  final RenderSceneViewportController controller;
  final RenderSceneInteractionMode interactionMode;
  final ValueChanged<RenderSceneTapDetails>? onSceneTap;
  final ValueChanged<RenderSceneTapDetails>? onSceneDragStart;
  final ValueChanged<RenderSceneTapDetails>? onSceneDragUpdate;
  final ValueChanged<RenderSceneTapDetails>? onSceneDragEnd;
  final VoidCallback? onSceneMultiTouchStart;
  final VoidCallback? onSceneMultiTouchEnd;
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
  final int scaleDenominator;
  final ProjectUnitSettings units;

  @override
  State<FallbackRenderSceneView> createState() =>
      FallbackRenderSceneViewState();
}

class FallbackRenderSceneViewState extends State<FallbackRenderSceneView> {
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
  final BimTouchPredictor _touchPredictor = BimTouchPredictor();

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
        RenderSceneInteractionMode.addBeam ||
        RenderSceneInteractionMode.addDoor ||
        RenderSceneInteractionMode.addWindow ||
        RenderSceneInteractionMode.addRoom ||
        RenderSceneInteractionMode.addStair ||
        RenderSceneInteractionMode.addLevel ||
        RenderSceneInteractionMode.addSection ||
        RenderSceneInteractionMode.addCamera =>
          true,
        RenderSceneInteractionMode.addFloor ||
        RenderSceneInteractionMode.addSlab ||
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
            (controller.projectionMode.is3D ||
                (controller.projectionMode !=
                        RenderSceneProjectionMode.topDown &&
                    widget.interactionMode ==
                        RenderSceneInteractionMode.select)) &&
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
            widget.onSceneMultiTouchEnd?.call();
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
              _touchPredictor.reset();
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
                RenderSceneObject? picked;
                RenderScenePoint? handleModelPoint;
                if (controller.selectedElementId != null) {
                  final selectedObj = scene.objects
                      .where((o) =>
                          o.elementId?.toString() ==
                          controller.selectedElementId)
                      .firstOrNull;
                  if (selectedObj != null && selectedObj.kindKey == 'wall') {
                    final startPt = RenderSceneEditor.wallStartPoint(selectedObj);
                    final endPt = RenderSceneEditor.wallEndPoint(selectedObj);
                    if (startPt != null && endPt != null) {
                      final proj = RenderSceneProjection(
                        sceneBounds: scene.bounds,
                        canvasSize: size,
                        projectionMode: controller.projectionMode,
                        orbitProjectionStyle: controller.orbitProjectionStyle,
                        planCamera: controller.planCamera,
                        camera: controller.camera,
                        padding: RenderSceneViewportHitTest.padding,
                      );
                      final pStart = proj.project(startPt).screen;
                      final pEnd = proj.project(endPt).screen;
                      final hitRadius = _usesTouchNavigation(event) ? 40.0 : 30.0;
                      final dStart = (event.localPosition - pStart).distance;
                      final dEnd = (event.localPosition - pEnd).distance;
                      if (dStart <= hitRadius || dEnd <= hitRadius) {
                        picked = selectedObj;
                        handleModelPoint = dStart <= dEnd ? startPt : endPt;
                      }
                    }
                  } else if (selectedObj != null &&
                      selectedObj.kindKey == 'stair') {
                    final pts =
                        StairElementParameters.fromObject(selectedObj).pathPoints;
                    if (pts.length >= 2) {
                      final proj = RenderSceneProjection(
                        sceneBounds: scene.bounds,
                        canvasSize: size,
                        projectionMode: controller.projectionMode,
                        orbitProjectionStyle: controller.orbitProjectionStyle,
                        planCamera: controller.planCamera,
                        camera: controller.camera,
                        padding: RenderSceneViewportHitTest.padding,
                      );
                      final hitRadius = _usesTouchNavigation(event) ? 40.0 : 30.0;
                      final z = selectedObj.bounds.min.z;
                      var bestDist = hitRadius;
                      for (final pt in pts) {
                        final scr = proj
                            .project(RenderScenePoint(x: pt.x, y: pt.y, z: z))
                            .screen;
                        final d = (event.localPosition - scr).distance;
                        if (d <= bestDist) {
                          bestDist = d;
                          picked = selectedObj;
                          handleModelPoint = pt;
                        }
                      }
                      if (picked == null) {
                        for (var i = 1; i < pts.length; i++) {
                          final mid = RenderScenePoint(
                            x: (pts[i - 1].x + pts[i].x) * 0.5,
                            y: (pts[i - 1].y + pts[i].y) * 0.5,
                            z: z,
                          );
                          final scr = proj.project(mid).screen;
                          final d = (event.localPosition - scr).distance;
                          if (d <= bestDist) {
                            bestDist = d;
                            picked = selectedObj;
                            handleModelPoint = mid;
                          }
                        }
                      }
                    }
                  }
                }
                picked ??= _pickObject(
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
                final rawDownModelPoint = handleModelPoint ??
                    controller.screenToModelPlan(event.localPosition, size);
                String? interactionElementId = picked?.elementId?.toString();
                if (picked == null && rawDownModelPoint != null) {
                  final isPlan = controller.projectionMode ==
                      RenderSceneProjectionMode.topDown;
                  final isElevation = controller.projectionMode.isElevation;
                  if (isPlan || isElevation) {
                    final axis = controller.projectionMode.planarDescriptor
                                ?.horizontalAxis ==
                            RenderSceneAxis.y
                        ? DatumHorizontalAxis.y
                        : DatumHorizontalAxis.x;
                    final guides = DatumGuideEditor.guidesForScene(
                      scene,
                      isPlan: isPlan,
                      isElevation: isElevation,
                      elevationHorizontalAxis: axis,
                    );
                    final datumHit = DatumGuideEditor.pickDatumGuide(
                      guides: guides,
                      point: rawDownModelPoint,
                      isElevation: isElevation,
                      elevationHorizontalAxis: axis,
                      prioritizedGuideId: controller.selectedDatumGuideId,
                    );
                    if (datumHit != null) {
                      interactionElementId = datumHit.guide.id;
                      if (datumHit.handle == DatumGuideHandle.start) {
                        handleModelPoint = datumHit.guide.start;
                      } else if (datumHit.handle == DatumGuideHandle.end) {
                        handleModelPoint = datumHit.guide.end;
                      }
                    }
                  }
                }
                _pointerDownModelPoint = handleModelPoint ?? rawDownModelPoint;
                _interaction.begin(
                  position: event.localPosition,
                  elementId: interactionElementId,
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
                final modelPoint = _pointerDownModelPoint ??
                    controller.screenToModelPlan(event.localPosition, size);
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
                final predictedLocal = _touchPredictor.predict(
                  position: event.localPosition,
                  timestamp: event.timeStamp,
                );
                final deltaPredict = predictedLocal - event.localPosition;
                final predictedGlobal = event.position + deltaPredict;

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
                        predictedLocal,
                        predictedGlobal,
                      )
                    : _sceneDetails(
                        scene,
                        size,
                        predictedLocal,
                        predictedGlobal,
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
                widget.onSceneMultiTouchEnd?.call();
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
            child: FallbackRenderSceneCanvasStack(
              controller: controller,
              scene: scene,
              widget: widget,
              size: size,
              inlineLevel: inlineLevel,
              inlineLevelOrigin: inlineLevelOrigin,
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
    _touchPredictor.reset();
    _sceneDragStarted = false;
    controller.setSelectionRectangle(null);
    _interaction.reset();
  }
}
