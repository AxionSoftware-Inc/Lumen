import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../../core/application/render_scene/render_scene_models.dart';
import 'render_scene_viewport_types.dart';

/// World-space [ui.Picture] cache for the static 2D plan layers.
///
/// Panning and moderate zooming reuse the recorded [ui.Picture] via a single
/// canvas transform instead of re-projecting and rebuilding thousands of
/// [Path] and [TextPainter] objects on the CPU every frame.
class PlanScenePictureCache {
  PlanScenePictureCache._();

  static final PlanScenePictureCache instance = PlanScenePictureCache._();

  static final Paint _blitPaint = Paint()
    ..filterQuality = FilterQuality.medium
    ..isAntiAlias = true;

  _CachedPlanPicture? _entry;

  void invalidate() {
    _entry?.image?.dispose();
    _entry?.picture.dispose();
    _entry = null;
  }

  /// Draws the cached 2D plan layers onto [canvas] if valid for the current
  /// scene/style/selection state, or records a fresh [ui.Picture] first.
  void paintCachedPlan({
    required Canvas canvas,
    required Size viewportSize,
    required RenderScene scene,
    required Set<String> visibleKinds,
    required int? selectedLevelId,
    required Set<String> selectedElementIds,
    required String? highlightedElementId,
    required RenderSceneDisplayStyle displayStyle,
    required RenderSceneViewportTheme viewportTheme,
    required int scaleDenominator,
    required bool showRoomTags,
    required bool showObjectLabels,
    bool shadowsEnabled = false,
    double sunAzimuthDegrees = 135.0,
    double sunAltitudeDegrees = 45.0,
    double shadowIntensity = 0.55,
    required RenderScenePlanCameraState planCamera,
    required void Function(
      Canvas recordCanvas,
      Size recordSize,
      RenderScenePoint refCenter,
      double refZoom,
      Rect visibleWorldRect,
    ) recordCallback,
  }) {
    final zoom = planCamera.zoom;
    final halfWWorld = (viewportSize.width * 0.5 + 120.0) / zoom;
    final halfHWorld = (viewportSize.height * 0.5 + 120.0) / zoom;
    final visibleWorldRect = Rect.fromLTRB(
      planCamera.center.x - halfWWorld,
      planCamera.center.y - halfHWorld,
      planCamera.center.x + halfWWorld,
      planCamera.center.y + halfHWorld,
    );

    final entry = _entry;
    final zoomRatio = entry == null ? 0.0 : zoom / entry.refZoom;
    final cacheHit = entry != null &&
        identical(entry.scene, scene) &&
        entry.selectedLevelId == selectedLevelId &&
        entry.displayStyle == displayStyle &&
        entry.viewportTheme == viewportTheme &&
        entry.scaleDenominator == scaleDenominator &&
        entry.showRoomTags == showRoomTags &&
        entry.showObjectLabels == showObjectLabels &&
        entry.shadowsEnabled == shadowsEnabled &&
        (entry.sunAzimuthDegrees - sunAzimuthDegrees).abs() < 0.01 &&
        (entry.sunAltitudeDegrees - sunAltitudeDegrees).abs() < 0.01 &&
        (entry.shadowIntensity - shadowIntensity).abs() < 0.005 &&
        setEquals(entry.visibleKinds, visibleKinds) &&
        zoomRatio >= 0.80 &&
        zoomRatio <= 1.25 &&
        _containsRect(entry.coveredWorldRect, visibleWorldRect);

    final _CachedPlanPicture active;
    if (cacheHit) {
      active = entry;
    } else {
      entry?.image?.dispose();
      entry?.picture.dispose();
      // Record a generous area around the current camera (1.5x the viewport)
      // so pan gestures stay cache hits while keeping 1:1 native pixel density.
      const marginFactor = 1.5;
      final recHalfW = halfWWorld * marginFactor;
      final recHalfH = halfHWorld * marginFactor;
      final refCenter = RenderScenePoint(
        x: planCamera.center.x,
        y: planCamera.center.y,
        z: scene.bounds.center.z,
      );
      final coveredRect = Rect.fromLTRB(
        refCenter.x - recHalfW,
        refCenter.y - recHalfH,
        refCenter.x + recHalfW,
        refCenter.y + recHalfH,
      );
      final recordSize = Size(
        math.max(viewportSize.width, recHalfW * 2.0 * zoom),
        math.max(viewportSize.height, recHalfH * 2.0 * zoom),
      );

      final recorder = ui.PictureRecorder();
      final recordCanvas = Canvas(
        recorder,
        const Rect.fromLTWH(-1e6, -1e6, 2e6, 2e6),
      );
      recordCallback(recordCanvas, recordSize, refCenter, zoom, coveredRect);
      final picture = recorder.endRecording();

      // Rasterize the recorded vector picture into a GPU-backed ui.Image
      // so pan/zoom frames draw a single textured quad instead of
      // re-tessellating thousands of paths every frame.
      ui.Image? rasterImage;
      try {
        const maxTexDim = 4096.0;
        final maxSide = math.max(recordSize.width, recordSize.height);
        final rasterScale = maxSide > maxTexDim ? (maxTexDim / maxSide) : 1.0;
        final imgW = math.max(1, (recordSize.width * rasterScale).round());
        final imgH = math.max(1, (recordSize.height * rasterScale).round());
        if ((rasterScale - 1.0).abs() < 1e-4) {
          rasterImage = picture.toImageSync(imgW, imgH);
        } else {
          final scaledRecorder = ui.PictureRecorder();
          final scaledCanvas = Canvas(
            scaledRecorder,
            Rect.fromLTWH(0, 0, imgW.toDouble(), imgH.toDouble()),
          );
          scaledCanvas.scale(rasterScale);
          scaledCanvas.drawPicture(picture);
          final scaledPic = scaledRecorder.endRecording();
          rasterImage = scaledPic.toImageSync(imgW, imgH);
          scaledPic.dispose();
        }
      } catch (_) {
        rasterImage = null;
      }

      active = _CachedPlanPicture(
        picture: picture,
        image: rasterImage,
        scene: scene,
        visibleKinds: Set<String>.from(visibleKinds),
        selectedLevelId: selectedLevelId,
        selectedElementIds: Set<String>.from(selectedElementIds),
        highlightedElementId: highlightedElementId,
        displayStyle: displayStyle,
        viewportTheme: viewportTheme,
        scaleDenominator: scaleDenominator,
        showRoomTags: showRoomTags,
        showObjectLabels: showObjectLabels,
        shadowsEnabled: shadowsEnabled,
        sunAzimuthDegrees: sunAzimuthDegrees,
        sunAltitudeDegrees: sunAltitudeDegrees,
        shadowIntensity: shadowIntensity,
        refCenter: refCenter,
        refZoom: zoom,
        recordSize: recordSize,
        coveredWorldRect: coveredRect,
      );
      _entry = active;
    }

    final scale = zoom / active.refZoom;
    canvas.save();
    canvas.translate(
      viewportSize.width * 0.5 +
          (active.refCenter.x - planCamera.center.x) * zoom,
      viewportSize.height * 0.5 -
          (active.refCenter.y - planCamera.center.y) * zoom,
    );
    if ((scale - 1.0).abs() > 1e-4) {
      canvas.scale(scale);
    }
    canvas.translate(
      -active.recordSize.width * 0.5,
      -active.recordSize.height * 0.5,
    );
    final raster = active.image;
    if (raster != null && (scale - 1.0).abs() <= 0.08) {
      canvas.drawImageRect(
        raster,
        Rect.fromLTWH(0, 0, raster.width.toDouble(), raster.height.toDouble()),
        Offset.zero & active.recordSize,
        _blitPaint,
      );
    } else {
      canvas.drawPicture(active.picture);
    }
    canvas.restore();
  }

  static bool _containsRect(Rect outer, Rect inner) {
    return outer.left <= inner.left &&
        outer.right >= inner.right &&
        outer.top <= inner.top &&
        outer.bottom >= inner.bottom;
  }
}

class _CachedPlanPicture {
  const _CachedPlanPicture({
    required this.picture,
    required this.image,
    required this.scene,
    required this.visibleKinds,
    required this.selectedLevelId,
    required this.selectedElementIds,
    required this.highlightedElementId,
    required this.displayStyle,
    required this.viewportTheme,
    required this.scaleDenominator,
    required this.showRoomTags,
    required this.showObjectLabels,
    required this.shadowsEnabled,
    required this.sunAzimuthDegrees,
    required this.sunAltitudeDegrees,
    required this.shadowIntensity,
    required this.refCenter,
    required this.refZoom,
    required this.recordSize,
    required this.coveredWorldRect,
  });

  final ui.Picture picture;
  final ui.Image? image;
  final RenderScene scene;
  final Set<String> visibleKinds;
  final int? selectedLevelId;
  final Set<String> selectedElementIds;
  final String? highlightedElementId;
  final RenderSceneDisplayStyle displayStyle;
  final RenderSceneViewportTheme viewportTheme;
  final int scaleDenominator;
  final bool showRoomTags;
  final bool showObjectLabels;
  final bool shadowsEnabled;
  final double sunAzimuthDegrees;
  final double sunAltitudeDegrees;
  final double shadowIntensity;
  final RenderScenePoint refCenter;
  final double refZoom;
  final Size recordSize;
  final Rect coveredWorldRect;
}
