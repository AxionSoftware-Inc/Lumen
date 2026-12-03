import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../../../../core/application/render_scene/render_scene_models.dart';
import 'render_scene_level_overlay.dart';
import 'render_scene_native_overlay_painter.dart';
import 'render_scene_viewport_controller.dart';
import 'render_scene_viewport_fallback.dart';
import 'render_scene_viewport_painter.dart';
import 'render_scene_viewport_planar.dart';
import 'render_scene_viewport_types.dart';
import 'viewport_view_cube.dart';

/// Android PlatformView wrapper and fallback gesture/authoring surface.
class AndroidRenderSceneView extends StatelessWidget {
  const AndroidRenderSceneView({
    required this.controller,
  });

  final RenderSceneViewportController controller;

  @override
  Widget build(BuildContext context) {
    // PlatformViewLink caches surfaceFactory output on creation; always wire
    // EagerGestureRecognizer so switching 2D Plan -> 3D later still forwards
    // native gestures (2D/authoring pointer blocking is handled by IgnorePointer).
    final recognizers = <Factory<OneSequenceGestureRecognizer>>{
      Factory<OneSequenceGestureRecognizer>(
        () => EagerGestureRecognizer(),
      ),
    };
    return PlatformViewLink(
      // Keep the PlatformView identity stable so Flutter rebuilds its wrapper
      // without tearing down SurfaceView/Filament underneath it.
      key: ValueKey<RenderSceneViewportController>(controller),
      viewType: 'tbe/render_scene_view',
      surfaceFactory: (context, platformController) {
        return AndroidViewSurface(
          controller: platformController as AndroidViewController,
          gestureRecognizers: recognizers,
          hitTestBehavior: PlatformViewHitTestBehavior.opaque,
        );
      },
      onCreatePlatformView: (params) {
        return PlatformViewsService.initExpensiveAndroidView(
          id: params.id,
          viewType: 'tbe/render_scene_view',
          layoutDirection: TextDirection.ltr,
          creationParams: const <String, Object?>{},
          creationParamsCodec: const StandardMessageCodec(),
          onFocus: () => params.onFocusChanged(true),
        )
          ..addOnPlatformViewCreatedListener(params.onPlatformViewCreated)
          ..addOnPlatformViewCreatedListener(controller.attachNativeBridge)
          ..create();
      },
    );
  }
}



class FallbackRenderSceneCanvasStack extends StatelessWidget {
  const FallbackRenderSceneCanvasStack({
    required this.controller,
    required this.scene,
    required this.widget,
    required this.size,
    required this.inlineLevel,
    required this.inlineLevelOrigin,
  });

  final RenderSceneViewportController controller;
  final RenderScene scene;
  final FallbackRenderSceneView widget;
  final Size size;
  final RenderSceneLevel? inlineLevel;
  final Offset? inlineLevelOrigin;

  @override
  Widget build(BuildContext context) {
    final inlineLevel = this.inlineLevel;
    final inlineLevelOrigin = this.inlineLevelOrigin;
    return Stack(
              fit: StackFit.expand,
              children: <Widget>[
                if (widget.rendererChild != null) widget.rendererChild!,
                if (!widget.nativeRenderer)
                  RepaintBoundary(
                    child: CustomPaint(
                      painter: FallbackRenderScenePainter(
                          controller: controller,
                          repaint: Listenable.merge(<Listenable>[
                            controller,
                            controller.cameraChanges,
                          ]),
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
                          activeDiscipline: controller.activeDiscipline,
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
                          draftSection: controller.draftSection,
                          draftCamera: controller.draftCamera,
                          draftStair: controller.draftStair,
                          draftWallThicknessMeters:
                              widget.draftWallThicknessMeters,
                          draftWallHeightMeters: widget.draftWallHeightMeters,
                          draftWallEditElementId: widget.draftWallEditElementId,
                          scaleDenominator: widget.scaleDenominator,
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
                        repaint: Listenable.merge(<Listenable>[
                          controller,
                          controller.cameraChanges,
                        ]),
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
                    left: inlineLevelOrigin.dx,
                    top: inlineLevelOrigin.dy,
                    child: InlineLevelElevationField(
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
                        controller: controller,
                        repaint: Listenable.merge(<Listenable>[
                          controller,
                          controller.cameraChanges,
                        ]),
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
                        scaleDenominator: widget.scaleDenominator,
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
                    child: ViewportStatsCard(
                      scene: scene,
                      native: widget.nativeRenderer,
                      units: widget.units,
                    ),
                  ),
              ],
            );
  }
}
