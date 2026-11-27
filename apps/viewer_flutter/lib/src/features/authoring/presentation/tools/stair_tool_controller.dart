import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../../../../core/application/render_scene/render_scene_models.dart';

enum StairHeightMode {
  /// Connects Base Level to Top Level (full story height).
  story,

  /// Independent short/entry stairs with specific step count (e.g. 3 steps) or custom height.
  shortSteps,
}

/// Draft owned by the stair tool.
///
/// A stair is authored as one path: two points for a straight run, three for
/// an L, and four for a U. The engine derives the rise from the selected base
/// and top levels, or from explicit step counts for short/porch stairs.
class StairToolController extends ChangeNotifier {
  final List<RenderScenePoint> _points = <RenderScenePoint>[];
  RenderScenePoint? _previewEnd;
  double _widthMeters = 1.2;
  double _landingDepthMeters = 1.0;
  int _layoutKind = 0;
  bool _railingEnabled = false;
  bool _flipTurnDirection = false;
  double _secondFlightLengthMeters = 2.4;
  int? _baseLevelId;
  int? _topLevelId;
  StairHeightMode _heightMode = StairHeightMode.story;
  int _stepCount = 3;
  double _customRiseHeightMeters = 0.525;

  RenderScenePoint? get start => _points.isEmpty ? null : _points.first;
  RenderScenePoint? get end => _points.length < 2 ? _previewEnd : _points.last;
  RenderScenePoint? get previewEnd => _previewEnd;
  List<RenderScenePoint> get pathPoints =>
      List<RenderScenePoint>.unmodifiable(_points);
  double get widthMeters => _widthMeters;
  double get landingDepthMeters => _landingDepthMeters;
  int get layoutKind => _layoutKind;
  bool get railingEnabled => _railingEnabled;
  bool get flipTurnDirection => _flipTurnDirection;
  double get secondFlightLengthMeters => _secondFlightLengthMeters;
  int? get baseLevelId => _baseLevelId;
  int? get topLevelId => _topLevelId;
  StairHeightMode get heightMode => _heightMode;
  int get stepCount => _stepCount;
  double get customRiseHeightMeters => _customRiseHeightMeters;
  bool get hasStart => _points.isNotEmpty;
  bool get hasRun =>
      start != null && end != null && start!.distanceTo(end!) >= 0.5;
  int get requiredPointCount => _layoutKind == 0
      ? 2
      : _layoutKind == 1
          ? 3
          : _layoutKind == 2
              ? 4
              : 2;
  bool get hasCompleteLayout =>
      _layoutKind != 3 && _points.length >= requiredPointCount;
  bool get canAutoGenerateLayout => _layoutKind != 0 && _points.length >= 2;

  void setHeightMode(StairHeightMode mode) {
    if (_heightMode == mode) return;
    _heightMode = mode;
    notifyListeners();
  }

  void setStepCount(int value) {
    final clamped = value.clamp(1, 36);
    if (_stepCount == clamped) return;
    _stepCount = clamped;
    _customRiseHeightMeters = clamped * 0.175;
    notifyListeners();
  }

  void setCustomRiseHeight(double value) {
    if (!value.isFinite || value <= 0.05 || (value - _customRiseHeightMeters).abs() < 1e-4) {
      return;
    }
    _customRiseHeightMeters = value;
    _stepCount = math.max(1, (value / 0.175).round());
    notifyListeners();
  }

  void begin(RenderScenePoint point) {
    _points
      ..clear()
      ..add(point);
    _previewEnd = point;
    notifyListeners();
  }

  void preview(RenderScenePoint point) {
    if (!hasStart || _previewEnd == point) return;
    _previewEnd = point;
    notifyListeners();
  }

  void addPoint(RenderScenePoint point) {
    if (!hasStart) {
      begin(point);
      return;
    }
    var adjustedPoint = point;
    if (_layoutKind == 1 && _points.length == 2) {
      final p0 = _points[0];
      final p1 = _points[1];
      final dx = p1.x - p0.x;
      final dy = p1.y - p0.y;
      final len = math.sqrt(dx * dx + dy * dy);
      if (len > 1e-4) {
        final nx = -dy / len;
        final ny = dx / len;
        final vx = point.x - p1.x;
        final vy = point.y - p1.y;
        final dotNormal = vx * nx + vy * ny;
        final dist = dotNormal.abs();
        if (dist >= 0.8) {
          final sign = dotNormal >= 0 ? 1.0 : -1.0;
          adjustedPoint = RenderScenePoint(
            x: p1.x + nx * sign * dist,
            y: p1.y + ny * sign * dist,
            z: point.z,
          );
        }
      }
    }
    if (_points.last.distanceTo(adjustedPoint) < 0.08) return;
    _points.add(adjustedPoint);
    _previewEnd = adjustedPoint;
    notifyListeners();
  }

  void setWidth(double value) {
    if (!value.isFinite ||
        value < 0.6 ||
        value > 4.0 ||
        (value - _widthMeters).abs() < 1e-9) {
      return;
    }
    _widthMeters = value;
    notifyListeners();
  }

  void setLandingDepth(double value) {
    if (!value.isFinite ||
        value < 0.6 ||
        value > 4.0 ||
        (value - _landingDepthMeters).abs() < 1e-9) {
      return;
    }
    _landingDepthMeters = value;
    notifyListeners();
  }

  void setLayoutKind(int value) {
    if (value < 0 || value > 3 || value == _layoutKind) return;
    _layoutKind = value;
    if (_points.length > 1 && value != 3) {
      final first = _points.first;
      _points
        ..clear()
        ..add(first);
      _previewEnd = first;
    }
    notifyListeners();
  }

  bool undoLastPoint() {
    if (_points.isEmpty) return false;
    _points.removeLast();
    _previewEnd = _points.lastOrNull;
    notifyListeners();
    return true;
  }

  List<RenderScenePoint> previewLayoutPoints() {
    if (_points.isEmpty) return const <RenderScenePoint>[];
    if ((_layoutKind == 1 || _layoutKind == 2) && _points.length == 2) {
      return computeGuidedLayoutPoints();
    }
    final result = List<RenderScenePoint>.from(_points);
    if (_previewEnd != null &&
        _previewEnd!.distanceTo(result.last) >= 0.08 &&
        (_layoutKind == 3 || result.length < requiredPointCount)) {
      result.add(_previewEnd!);
    }
    return result;
  }

  void setRailingEnabled(bool value) {
    if (_railingEnabled == value) return;
    _railingEnabled = value;
    notifyListeners();
  }

  void setFlipTurnDirection(bool value) {
    if (_flipTurnDirection == value) return;
    _flipTurnDirection = value;
    notifyListeners();
  }

  void toggleFlipTurnDirection() {
    _flipTurnDirection = !_flipTurnDirection;
    notifyListeners();
  }

  void setSecondFlightLength(double value) {
    if (!value.isFinite ||
        value < 0.8 ||
        value > 10.0 ||
        (value - _secondFlightLengthMeters).abs() < 1e-9) {
      return;
    }
    _secondFlightLengthMeters = value;
    notifyListeners();
  }

  List<RenderScenePoint> computeGuidedLayoutPoints() {
    if (_points.isEmpty) return const <RenderScenePoint>[];
    if (_layoutKind == 0 || _points.length < 2) {
      return List<RenderScenePoint>.unmodifiable(_points);
    }
    final p0 = _points[0];
    final p1 = _points[1];
    final dx = p1.x - p0.x;
    final dy = p1.y - p0.y;
    final len = math.sqrt(dx * dx + dy * dy);
    if (len < 1e-4) return List<RenderScenePoint>.unmodifiable(_points);

    final ux = dx / len;
    final uy = dy / len;
    final turnSign = _flipTurnDirection ? -1.0 : 1.0;
    // Perpendicular normal: left (-uy, ux), right (uy, -ux)
    final nx = -uy * turnSign;
    final ny = ux * turnSign;

    if (_layoutKind == 1) {
      // L-shape: flight 1 (p0 -> p1), then perpendicular flight 2 (p1 -> p2)
      final flight2Len = _secondFlightLengthMeters;
      final p2 = RenderScenePoint(
        x: p1.x + nx * flight2Len,
        y: p1.y + ny * flight2Len,
        z: p1.z,
      );
      return <RenderScenePoint>[p0, p1, p2];
    } else if (_layoutKind == 2) {
      // U-shape: switchback flight 1 (p0 -> p1), landing (p1 -> p2), return flight 2 (p2 -> p3)
      final lateralSpacing = _widthMeters + math.max(_landingDepthMeters * 0.4, 0.4);
      final p2 = RenderScenePoint(
        x: p1.x + nx * lateralSpacing,
        y: p1.y + ny * lateralSpacing,
        z: p1.z,
      );
      final returnLen = _secondFlightLengthMeters;
      final p3 = RenderScenePoint(
        x: p2.x - ux * returnLen,
        y: p2.y - uy * returnLen,
        z: p2.z,
      );
      return <RenderScenePoint>[p0, p1, p2, p3];
    }
    return List<RenderScenePoint>.unmodifiable(_points);
  }

  void applyGuidedLayout() {
    final guided = computeGuidedLayoutPoints();
    if (guided.length >= requiredPointCount) {
      _points
        ..clear()
        ..addAll(guided);
      _previewEnd = _points.last;
      notifyListeners();
    }
  }

  void setBaseLevelId(int? value) {
    if (_baseLevelId == value) return;
    _baseLevelId = value;
    notifyListeners();
  }

  void setTopLevelId(int? value) {
    if (_topLevelId == value) return;
    _topLevelId = value;
    notifyListeners();
  }

  void reset() {
    if (_points.isEmpty && _previewEnd == null) return;
    _points.clear();
    _previewEnd = null;
    notifyListeners();
  }
}
