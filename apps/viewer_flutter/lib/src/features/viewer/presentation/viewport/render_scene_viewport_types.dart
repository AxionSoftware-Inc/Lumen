import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../domain/view/view_configuration.dart';
import '../../../../core/application/render_scene/render_scene_models.dart';

export '../../../authoring/domain/surface_draw_mode.dart';
export '../../domain/view/view_configuration.dart';

const List<String> kDefaultVisibleSceneKinds = <String>[];

/// Transient transform used while moving a non-hosted object. It is never
/// written to the document until the pointer is released.
@immutable
class RenderSceneObjectMoveDraft {
  const RenderSceneObjectMoveDraft({
    required this.object,
    required this.delta,
  });

  final RenderSceneObject object;
  final RenderScenePoint delta;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is RenderSceneObjectMoveDraft &&
        identical(other.object, object) &&
        other.delta == delta;
  }

  @override
  int get hashCode => Object.hash(identityHashCode(object), delta);
}

enum RenderSceneViewportBackend {
  auto,
  native,
  fallback,
}

enum RenderSceneViewportTheme {
  light,
  standardDark,
  amoledBlack,
}

extension RenderSceneViewportThemeX on RenderSceneViewportTheme {
  String get label => switch (this) {
        RenderSceneViewportTheme.light => 'Light viewport',
        RenderSceneViewportTheme.standardDark => 'Standard dark viewport',
        RenderSceneViewportTheme.amoledBlack => 'AMOLED black viewport',
      };

  String get description => switch (this) {
        RenderSceneViewportTheme.light => 'White modelling canvas',
        RenderSceneViewportTheme.standardDark => 'Revit-style dark grey canvas',
        RenderSceneViewportTheme.amoledBlack => 'Pure black modelling canvas',
      };

  IconData get icon => switch (this) {
        RenderSceneViewportTheme.light => Icons.wb_sunny_outlined,
        RenderSceneViewportTheme.standardDark => Icons.view_in_ar_outlined,
        RenderSceneViewportTheme.amoledBlack => Icons.brightness_2_outlined,
      };
}

enum RenderSceneInteractionMode {
  select,
  addWall,
  addLevel,
  moveLevel,
  addDoor,
  addWindow,
  moveWall,
  moveOpening,
  trimExtend,
  addRoom,
  addFloor,
  addCeiling,
  addRoof,
  addStair,
  addColumn,
  addBeam,
  addSlab,
  addSection,
  addWallOpening,
  addCamera,
}

extension RenderSceneInteractionModeX on RenderSceneInteractionMode {
  String get authoringLabel => switch (this) {
        RenderSceneInteractionMode.select => 'Select',
        RenderSceneInteractionMode.addWall => 'Wall',
        RenderSceneInteractionMode.addLevel => 'Level',
        RenderSceneInteractionMode.moveLevel => 'Move level',
        RenderSceneInteractionMode.addDoor => 'Door',
        RenderSceneInteractionMode.addWindow => 'Window',
        RenderSceneInteractionMode.moveWall => 'Move wall',
        RenderSceneInteractionMode.moveOpening => 'Move opening',
        RenderSceneInteractionMode.trimExtend => 'Trim / Extend',
        RenderSceneInteractionMode.addRoom => 'Room',
        RenderSceneInteractionMode.addFloor => 'Floor',
        RenderSceneInteractionMode.addCeiling => 'Ceiling',
        RenderSceneInteractionMode.addRoof => 'Roof',
        RenderSceneInteractionMode.addStair => 'Stair',
        RenderSceneInteractionMode.addColumn => 'Column',
        RenderSceneInteractionMode.addBeam => 'Beam',
        RenderSceneInteractionMode.addSlab => 'Slab',
        RenderSceneInteractionMode.addSection => 'Section',
        RenderSceneInteractionMode.addWallOpening => 'Wall opening',
        RenderSceneInteractionMode.addCamera => 'Camera',
      };

  bool get requiresPlanProjection => switch (this) {
        RenderSceneInteractionMode.addWall => true,
        RenderSceneInteractionMode.addDoor => true,
        RenderSceneInteractionMode.addWindow => true,
        RenderSceneInteractionMode.moveWall => true,
        RenderSceneInteractionMode.trimExtend => true,
        RenderSceneInteractionMode.addRoom => true,
        RenderSceneInteractionMode.moveOpening => false,
        RenderSceneInteractionMode.addFloor => true,
        RenderSceneInteractionMode.addCeiling => true,
        RenderSceneInteractionMode.addRoof => true,
        RenderSceneInteractionMode.addStair => true,
        RenderSceneInteractionMode.addColumn => true,
        RenderSceneInteractionMode.addBeam => true,
        RenderSceneInteractionMode.addSlab => true,
        RenderSceneInteractionMode.addSection => true,
        RenderSceneInteractionMode.addWallOpening => true,
        RenderSceneInteractionMode.addCamera => true,
        RenderSceneInteractionMode.select => false,
        RenderSceneInteractionMode.addLevel => false,
        RenderSceneInteractionMode.moveLevel => false,
      };

  bool get prefersElevationProjection => switch (this) {
        RenderSceneInteractionMode.addLevel => true,
        RenderSceneInteractionMode.moveLevel => true,
        _ => false,
      };
}

/// Camera-only contract shared by fallback canvas, native overlays, sheets,
/// sections, and any future viewport host.
///
/// Authoring and selection are deliberately absent. A new viewport can reuse
/// this module without inheriting wall/floor/editor behavior.
abstract interface class ViewportCameraTarget {
  RenderSceneProjectionMode get projectionMode;

  void panPlanBy(Offset delta);

  void zoomPlanBy(
    double scaleDelta, {
    Offset? focalPoint,
    Size? viewportSize,
  });

  void panAndZoomPlanBy({
    required Offset focalDelta,
    required double scaleDelta,
    required Offset focalPoint,
    required Size viewportSize,
  });

  void orbitBy(Offset delta, Size viewportSize);

  void panOrbitBy(Offset delta, Size viewportSize);

  void zoomOrbit(double scaleDelta);

  void navigationGestureEnded();
}

@immutable
class RenderSceneTapDetails {
  const RenderSceneTapDetails({
    required this.screenPosition,
    required this.globalPosition,
    required this.modelPoint,
    required this.pickedObject,
    this.pickedLevel,
    this.gestureStartPosition,
    this.pointerCount = 1,
  });

  final Offset screenPosition;
  final Offset globalPosition;
  final RenderScenePoint? modelPoint;
  final RenderSceneObject? pickedObject;
  final RenderSceneLevel? pickedLevel;

  /// Original pointer-down location for a drag callback. The current
  /// [screenPosition] may already be beyond the drag threshold by the time a
  /// start callback is emitted.
  final Offset? gestureStartPosition;
  final int pointerCount;
}

@immutable
class RenderSceneWallDraft {
  const RenderSceneWallDraft({
    required this.start,
    required this.end,
  });

  final RenderScenePoint start;
  final RenderScenePoint end;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is RenderSceneWallDraft &&
        other.start == start &&
        other.end == end;
  }

  @override
  int get hashCode => Object.hash(start, end);
}

@immutable
class RenderSceneWallArcDraft {
  const RenderSceneWallArcDraft({
    this.start,
    this.end,
    this.control,
    this.center,
    this.points = const <RenderScenePoint>[],
  });

  final RenderScenePoint? start;
  final RenderScenePoint? end;
  final RenderScenePoint? control;
  final RenderScenePoint? center;
  final List<RenderScenePoint> points;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is RenderSceneWallArcDraft &&
        other.start == start &&
        other.end == end &&
        other.control == control &&
        other.center == center &&
        listEquals(other.points, points);
  }

  @override
  int get hashCode => Object.hash(
        start,
        end,
        control,
        center,
        Object.hashAll(points),
      );
}

@immutable
class RenderSceneOpeningDraft {
  const RenderSceneOpeningDraft({
    required this.kind,
    required this.hostWallId,
    required this.offsetMeters,
    required this.widthMeters,
    required this.heightMeters,
    required this.sillHeightMeters,
    required this.valid,
    required this.message,
  });

  final String kind;
  final int? hostWallId;
  final double offsetMeters;
  final double widthMeters;
  final double heightMeters;
  final double sillHeightMeters;
  final bool valid;
  final String message;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is RenderSceneOpeningDraft &&
        other.kind == kind &&
        other.hostWallId == hostWallId &&
        other.offsetMeters == offsetMeters &&
        other.widthMeters == widthMeters &&
        other.heightMeters == heightMeters &&
        other.sillHeightMeters == sillHeightMeters &&
        other.valid == valid &&
        other.message == message;
  }

  @override
  int get hashCode => Object.hash(
        kind,
        hostWallId,
        offsetMeters,
        widthMeters,
        heightMeters,
        sillHeightMeters,
        valid,
        message,
      );
}

@immutable
class RenderSceneStairDraft {
  const RenderSceneStairDraft({
    required this.pathPoints,
    required this.widthMeters,
    required this.landingDepthMeters,
    required this.layoutKind,
    required this.treadCount,
    this.label,
  });

  final List<RenderScenePoint> pathPoints;
  final double widthMeters;
  final double landingDepthMeters;
  final int layoutKind;
  final int treadCount;
  final String? label;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is RenderSceneStairDraft &&
        other.widthMeters == widthMeters &&
        other.landingDepthMeters == landingDepthMeters &&
        other.layoutKind == layoutKind &&
        other.treadCount == treadCount &&
        other.label == label &&
        listEquals(other.pathPoints, pathPoints);
  }

  @override
  int get hashCode => Object.hash(
        widthMeters,
        landingDepthMeters,
        layoutKind,
        treadCount,
        label,
        Object.hashAll(pathPoints),
      );
}

@immutable
class RenderSceneSurfaceDraft {
  const RenderSceneSurfaceDraft({
    required this.kind,
    required this.points,
    this.closed = true,
    this.boundarySketch = false,
    this.committedPointCount,
    this.label,
    this.areaSquareMeters,
  });

  final String kind;
  final List<RenderScenePoint> points;
  final bool closed;
  final bool boundarySketch;
  final int? committedPointCount;
  final String? label;
  final double? areaSquareMeters;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is RenderSceneSurfaceDraft &&
        other.kind == kind &&
        other.closed == closed &&
        other.boundarySketch == boundarySketch &&
        other.committedPointCount == committedPointCount &&
        other.label == label &&
        other.areaSquareMeters == areaSquareMeters &&
        listEquals(other.points, points);
  }

  @override
  int get hashCode => Object.hash(
        kind,
        closed,
        boundarySketch,
        committedPointCount,
        label,
        areaSquareMeters,
        Object.hashAll(points),
      );
}

@immutable
class RenderSceneCameraState {
  const RenderSceneCameraState({
    required this.center,
    required this.distance,
    required this.yawRadians,
    required this.pitchRadians,
    required this.zoomScale,
    this.fovDegrees = 45.0,
  });

  final RenderScenePoint center;
  final double distance;
  final double yawRadians;
  final double pitchRadians;
  final double zoomScale;
  final double fovDegrees;

  /// Computes the 3D camera eye position matching [buildCameraBasis].
  RenderScenePoint get eyePosition {
    final cosPitch = math.cos(pitchRadians);
    return RenderScenePoint(
      x: center.x + distance * cosPitch * math.cos(yawRadians),
      y: center.y - distance * cosPitch * math.sin(yawRadians),
      z: center.z + distance * math.sin(pitchRadians),
    );
  }

  /// Approximates a 35mm full-frame vertical focal length in millimetres
  /// (24mm vertical sensor height).
  double get focalLengthMm {
    final clamped = fovDegrees.clamp(15.0, 120.0);
    final halfRad = (clamped * 0.5) * math.pi / 180.0;
    return 12.0 / math.tan(halfRad);
  }

  /// Converts a 35mm focal length in millimetres to vertical FOV degrees.
  static double fovFromFocalLengthMm(double focalMm) {
    final clampedMm = focalMm.clamp(12.0, 100.0);
    final halfRad = math.atan(12.0 / clampedMm);
    return (halfRad * 2.0 * 180.0 / math.pi).clamp(20.0, 90.0);
  }

  /// Builds an orbit camera state from explicit [eye] and [target] positions.
  factory RenderSceneCameraState.fromEyeAndTarget({
    required RenderScenePoint eye,
    required RenderScenePoint target,
    double fovDegrees = 45.0,
    double zoomScale = 1.0,
  }) {
    final dx = eye.x - target.x;
    final dy = eye.y - target.y;
    final dz = eye.z - target.z;
    final horiz = math.sqrt(dx * dx + dy * dy);
    final dist = math.max(math.sqrt(dx * dx + dy * dy + dz * dz), 0.3);
    final pitch = math.atan2(dz, math.max(horiz, 1e-6)).clamp(
          -math.pi / 2.0 + 0.12,
          math.pi / 2.0 - 0.12,
        );
    final yaw = horiz < 1e-6 ? math.pi / 4 : math.atan2(-dy, dx);
    return RenderSceneCameraState(
      center: target,
      distance: dist,
      yawRadians: yaw,
      pitchRadians: pitch,
      zoomScale: zoomScale,
      fovDegrees: fovDegrees.clamp(20.0, 90.0),
    );
  }

  RenderSceneCameraState copyWith({
    RenderScenePoint? center,
    double? distance,
    double? yawRadians,
    double? pitchRadians,
    double? zoomScale,
    double? fovDegrees,
  }) {
    return RenderSceneCameraState(
      center: center ?? this.center,
      distance: distance ?? this.distance,
      yawRadians: yawRadians ?? this.yawRadians,
      pitchRadians: pitchRadians ?? this.pitchRadians,
      zoomScale: zoomScale ?? this.zoomScale,
      fovDegrees: fovDegrees ?? this.fovDegrees,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is RenderSceneCameraState &&
        other.center == center &&
        other.distance == distance &&
        other.yawRadians == yawRadians &&
        other.pitchRadians == pitchRadians &&
        other.zoomScale == zoomScale &&
        other.fovDegrees == fovDegrees;
  }

  @override
  int get hashCode => Object.hash(
        center,
        distance,
        yawRadians,
        pitchRadians,
        zoomScale,
        fovDegrees,
      );
}

@immutable
class RenderSceneCameraDraft {
  const RenderSceneCameraDraft({
    required this.eye,
    this.target,
    this.fovDegrees = 45.0,
  });

  final RenderScenePoint eye;
  final RenderScenePoint? target;
  final double fovDegrees;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is RenderSceneCameraDraft &&
        other.eye == eye &&
        other.target == target &&
        other.fovDegrees == fovDegrees;
  }

  @override
  int get hashCode => Object.hash(eye, target, fovDegrees);
}

@immutable
class RenderScenePlanCameraState {
  const RenderScenePlanCameraState({
    required this.center,
    required this.zoom,
  });

  final RenderScenePoint center;
  final double zoom;

  RenderScenePlanCameraState copyWith({
    RenderScenePoint? center,
    double? zoom,
  }) {
    return RenderScenePlanCameraState(
      center: center ?? this.center,
      zoom: zoom ?? this.zoom,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is RenderScenePlanCameraState &&
        other.center == center &&
        other.zoom == zoom;
  }

  @override
  int get hashCode => Object.hash(center, zoom);
}

abstract class RenderSceneViewportActions extends ChangeNotifier
    implements ViewportCameraTarget {
  RenderScene? get scene;
  Set<String> get visibleKinds;
  Set<String> get selectedElementIds;
  String? get activeElementId;
  int? get selectedLevelId;
  String? get selectedElementId;
  String? get highlightedElementId;
  int get fitRevision;
  int get sceneRevision;
  @override
  RenderSceneProjectionMode get projectionMode;
  RenderSceneOrbitProjectionStyle get orbitProjectionStyle;
  RenderSceneDisplayStyle get displayStyle;
  RenderSceneViewportTheme get viewportTheme;
  RenderSceneViewportBackend get backend;
  RenderSceneInteractionMode get interactionMode;
  RenderScenePlanCameraState get planCamera;
  RenderSceneCameraState get camera;
  RenderScenePoint? get draftWallStart;
  RenderScenePoint? get draftWallEnd;
  List<({RenderScenePoint start, RenderScenePoint end})>? get draftJoinedWalls;
  RenderSceneWallArcDraft? get draftWallArc;
  RenderSceneOpeningDraft? get draftOpening;
  RenderSceneSurfaceDraft? get draftSurface;
  RenderSceneObjectMoveDraft? get draftObjectMove;
  RenderSceneSection? get draftSection;
  Size get viewportSize;

  Future<void> loadRenderScene(
    RenderScene scene, {
    Set<String>? visibleKinds,
    RenderSceneProjectionMode? payloadProjectionMode,
  });
  Future<void> clearScene();
  Future<void> releaseNativeGpuMemory();
  Future<void> fitCamera();
  Future<void> restoreCameraState(RenderSceneCameraState state);
  Future<RenderSceneCameraState> getLiveCamera();
  Future<void> setVisibleKinds(Set<String> kinds);
  Future<void> setProjectionMode(RenderSceneProjectionMode mode);
  Future<void> setOrbitOrientation({
    required double yawRadians,
    required double pitchRadians,
  });
  Future<void> setOrbitProjectionStyle(RenderSceneOrbitProjectionStyle style);
  Future<void> setDisplayStyle(RenderSceneDisplayStyle style);
  Future<void> setViewportTheme(RenderSceneViewportTheme theme);
  Future<void> setBackend(RenderSceneViewportBackend backend);
  Future<void> setInteractionMode(RenderSceneInteractionMode mode);
  void setWallDraft(
    RenderScenePoint? start,
    RenderScenePoint? end, {
    List<({RenderScenePoint start, RenderScenePoint end})>? joinedWalls,
  });
  void setWallArcDraft(RenderSceneWallArcDraft? draft);
  void setOpeningDraft(RenderSceneOpeningDraft? draft);
  void setSurfaceDraft(RenderSceneSurfaceDraft? draft);
  void setObjectMoveDraft(RenderSceneObjectMoveDraft? draft);
  void setSectionDraft(RenderSceneSection? draft);
  void clearDraft();
  void setViewportSize(Size size);
  @override
  void panPlanBy(Offset delta);
  @override
  void zoomPlanBy(
    double scaleDelta, {
    Offset? focalPoint,
    Size? viewportSize,
  });
  @override
  void orbitBy(Offset delta, Size viewportSize);
  @override
  void panOrbitBy(Offset delta, Size viewportSize);
  @override
  void zoomOrbit(double scaleDelta);
  RenderScenePoint? screenToModelPlan(Offset localPosition, Size viewportSize);
  Future<void> selectElement(String? elementId);
  Future<void> selectElements(Set<String> elementIds,
      {String? activeElementId});
  Future<void> selectLevel(int? levelId);
  Future<void> highlightElement(String? elementId);
}
