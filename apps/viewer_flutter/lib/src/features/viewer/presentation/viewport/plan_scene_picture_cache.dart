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

  _CachedPlanPicture? _entry;

  void invalidate() {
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
    required bool shadowsEnabled,
    required double sunAzimuthDegrees,
    required double sunAltitudeDegrees,
    required double shadowIntensity,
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
        entry.highlightedElementId == highlightedElementId &&
        setEquals(entry.visibleKinds, visibleKinds) &&
        setEquals(entry.selectedElementIds, selectedElementIds) &&
        zoomRatio >= 0.65 &&
        zoomRatio <= 1.50 &&
        _containsRect(entry.coveredWorldRect, visibleWorldRect);

    final _CachedPlanPicture active;
    if (cacheHit) {
      active = entry;
    } else {
      entry?.picture.dispose();
      // Record a generous area around the current camera (2.5x the viewport)
      // so pan gestures stay 100% cache hits with crisp vector quality.
      const marginFactor = 2.5;
      final recHalfW =
          math.max(halfWWorld * marginFactor, scene.bounds.width * 0.6 + 5.0);
      final recHalfH =
          math.max(halfHWorld * marginFactor, scene.bounds.depth * 0.6 + 5.0);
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
        Rect.fromLTWH(-1e6, -1e6, 2e6, 2e6),
      );
      recordCallback(recordCanvas, recordSize, refCenter, zoom, coveredRect);
      final picture = recorder.endRecording();

      active = _CachedPlanPicture(
        picture: picture,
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
    canvas.drawPicture(active.picture);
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
