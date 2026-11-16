import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'render_scene_viewport_planar.dart';
import 'render_scene_viewport_types.dart';

/// Single owner for two-finger, wheel, and trackpad camera navigation.
///
/// The controller contains no widget state, scene picking, or engine calls.
/// It only translates platform gesture deltas into the shared camera target.
/// This prevents section/sheet/native-overlay hosts from reimplementing zoom
/// and pan rules independently.
final class ViewportGestureController {
  double _previousScale = 1.0;
  Offset? _previousFocalPoint;
  double _trackpadPreviousScale = 1.0;
  bool _trackpadActive = false;
  int _previousPointerCount = 0;

  void handleScaleStart(
    ScaleStartDetails details, {
    required ViewportCameraTarget target,
    required bool nativeOwned,
  }) {
    if (nativeOwned || _trackpadActive) return;
    _previousScale = 1.0;
    _previousFocalPoint = details.localFocalPoint;
    _previousPointerCount = details.pointerCount;
  }

  void handleScaleUpdate(
    ScaleUpdateDetails details, {
    required ViewportCameraTarget target,
    required Size viewportSize,
    required bool nativeOwned,
  }) {
    if (nativeOwned || _trackpadActive) return;

    if (details.pointerCount < 2) {
      _previousPointerCount = details.pointerCount;
      _previousFocalPoint = null;
      _previousScale = 1.0;
      return;
    }

    // When transitioning from single-touch (pointerCount == 1) to multi-touch,
    // re-baseline the focal point and scale to avoid jumping by the offset between
    // the single finger and the new two-finger centroid.
    if (_previousPointerCount == 1) {
      _previousPointerCount = details.pointerCount;
      _previousFocalPoint = details.localFocalPoint;
      _previousScale = details.scale;
      return;
    }
    _previousPointerCount = details.pointerCount;

    final previousFocal = _previousFocalPoint ?? details.localFocalPoint;
    final focalDelta = details.localFocalPoint - previousFocal;
    final scaleDelta =
        (details.scale / _previousScale).clamp(0.5, 1.5).toDouble();

    _applyCameraDelta(
      target: target,
      viewportSize: viewportSize,
      focalPoint: details.localFocalPoint,
      focalDelta: focalDelta,
      scaleDelta: scaleDelta,
    );
    _previousScale = details.scale;
    _previousFocalPoint = details.localFocalPoint;
  }

  void handleScaleEnd({
    required bool nativeOwned,
    ViewportCameraTarget? target,
  }) {
    if (nativeOwned || _trackpadActive) return;
    _previousScale = 1.0;
    _previousFocalPoint = null;
    _previousPointerCount = 0;
    target?.navigationGestureEnded();
  }

  void handlePointerSignal(
    PointerSignalEvent event, {
    required ViewportCameraTarget target,
    required Size viewportSize,
    required bool nativeOwned,
  }) {
    if (nativeOwned || event is! PointerScrollEvent) return;

    final scaleDelta = event.scrollDelta.dy > 0 ? 0.90 : 1.10;
    if (target.projectionMode.isPlanar) {
      target.zoomPlanBy(
        scaleDelta,
        focalPoint: event.localPosition,
        viewportSize: viewportSize,
      );
    } else {
      target.zoomOrbit(scaleDelta);
    }
  }

  void handleTrackpadStart({required bool nativeOwned}) {
    if (nativeOwned) return;
    _trackpadActive = true;
    _trackpadPreviousScale = 1.0;
  }

  void handleTrackpadUpdate(
    PointerPanZoomUpdateEvent event, {
    required ViewportCameraTarget target,
    required Size viewportSize,
    required bool nativeOwned,
  }) {
    if (nativeOwned) return;
    _trackpadActive = true;

    if (target.projectionMode.isPlanar) {
      if (event.panDelta.distanceSquared > 0.0) {
        target.panPlanBy(event.panDelta);
      }
      final scaleDelta =
          (event.scale / _trackpadPreviousScale).clamp(0.5, 1.5).toDouble();
      if ((scaleDelta - 1.0).abs() > 1e-6) {
        target.zoomPlanBy(
          scaleDelta,
          focalPoint: event.localPosition,
          viewportSize: viewportSize,
        );
      }
      _trackpadPreviousScale = event.scale;
      return;
    }

    if (event.panDelta.distanceSquared > 0.0) {
      target.orbitBy(
        Offset(event.panDelta.dx * 0.9, event.panDelta.dy * 0.9),
        viewportSize,
      );
    }
    target.zoomOrbit(
      (event.scale / _trackpadPreviousScale).clamp(0.5, 1.5).toDouble(),
    );
    _trackpadPreviousScale = event.scale;
  }

  void handleTrackpadEnd({required bool nativeOwned}) {
    _trackpadActive = false;
    if (nativeOwned) return;
    _trackpadPreviousScale = 1.0;
  }

  void handleSecondaryDrag(
    Offset delta, {
    required ViewportCameraTarget target,
    required Size viewportSize,
    required bool nativeOwned,
  }) {
    if (nativeOwned) return;
    if (target.projectionMode.isPlanar) {
      target.panPlanBy(delta);
      return;
    }
    target.panOrbitBy(delta, viewportSize);
  }

  void reset() {
    _previousScale = 1.0;
    _previousFocalPoint = null;
    _trackpadPreviousScale = 1.0;
    _trackpadActive = false;
  }

  void _applyCameraDelta({
    required ViewportCameraTarget target,
    required Size viewportSize,
    required Offset focalPoint,
    required Offset focalDelta,
    required double scaleDelta,
  }) {
    if (target.projectionMode.isPlanar) {
      target.panAndZoomPlanBy(
        focalDelta: focalDelta,
        scaleDelta: scaleDelta,
        focalPoint: focalPoint,
        viewportSize: viewportSize,
      );
      return;
    }

    if (focalDelta.distanceSquared > 0.0) {
      target.panOrbitBy(focalDelta, viewportSize);
    }
    target.zoomOrbit(scaleDelta);
  }
}
