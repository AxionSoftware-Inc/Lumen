import 'package:flutter/material.dart';

/// Touch-to-photon latency reduction predictor for interactive authoring gestures
/// (wall drafting, moving elements, opening placement).
///
/// Filters digitizer jitter and extrapolates pointer positions ahead by the
/// display frame interval (~8.3ms for 120Hz ProMotion or ~16.6ms for 60Hz),
/// keeping the visual cursor and drafting preview locked directly under the
/// user's moving finger or stylus tip.
class BimTouchPredictor {
  BimTouchPredictor({
    this.lookaheadDuration = const Duration(milliseconds: 14),
    this.maxPredictionDistance = 36.0,
    this.velocityFilterAlpha = 0.65,
    this.minVelocityThreshold = 8.0,
  });

  /// Default extrapolation lookahead time (12-16ms typically compensates for
  /// touch digitizer buffering + Flutter pipeline + display VSYNC).
  final Duration lookaheadDuration;

  /// Maximum allowed prediction offset to prevent overshooting during sudden
  /// direction reversals.
  final double maxPredictionDistance;

  /// Low-pass EMA weight for velocity smoothing [0.0 - 1.0].
  final double velocityFilterAlpha;

  /// Minimum velocity (in logical px/s) below which prediction smoothly decays
  /// to 0, ensuring zero jitter when resting or making micro-adjustments.
  final double minVelocityThreshold;

  Offset? _lastPosition;
  Duration? _lastTimestamp;
  Offset _velocity = Offset.zero;

  /// Resets predictor state (must be called on pointer up / cancel).
  void reset() {
    _lastPosition = null;
    _lastTimestamp = null;
    _velocity = Offset.zero;
  }

  /// Records a new raw pointer event and returns the low-latency predicted
  /// position.
  Offset predict({
    required Offset position,
    required Duration timestamp,
  }) {
    final lastPos = _lastPosition;
    final lastTime = _lastTimestamp;

    if (lastPos == null || lastTime == null) {
      _lastPosition = position;
      _lastTimestamp = timestamp;
      _velocity = Offset.zero;
      return position;
    }

    final dtMs = (timestamp - lastTime).inMicroseconds / 1000.0;
    _lastPosition = position;
    _lastTimestamp = timestamp;

    // Discard zero or negative dt, or stale samples (> 100ms pause)
    if (dtMs <= 1.0 || dtMs > 100.0) {
      _velocity = Offset.zero;
      return position;
    }

    final dtSec = dtMs / 1000.0;
    final rawVelocity = (position - lastPos) / dtSec;

    // Exponential moving average filter
    _velocity = _velocity * (1.0 - velocityFilterAlpha) +
        rawVelocity * velocityFilterAlpha;

    final speed = _velocity.distance;
    if (speed < minVelocityThreshold) {
      return position;
    }

    // Smoothly scale prediction factor between minVelocity and 3x minVelocity
    final ramp = ((speed - minVelocityThreshold) / (minVelocityThreshold * 2.0))
        .clamp(0.0, 1.0);

    final lookaheadSec = lookaheadDuration.inMicroseconds / 1000000.0;
    var delta = _velocity * lookaheadSec * ramp;

    if (delta.distance > maxPredictionDistance) {
      delta = (delta / delta.distance) * maxPredictionDistance;
    }

    return position + delta;
  }
}
