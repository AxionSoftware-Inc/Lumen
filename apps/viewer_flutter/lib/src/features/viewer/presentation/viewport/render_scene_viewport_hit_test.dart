import 'package:flutter/material.dart';

import 'render_scene_level_overlay.dart';
import '../../../../core/application/render_scene/render_scene_models.dart';
import 'render_scene_viewport_controller.dart';
import 'render_scene_viewport_planar.dart';
import 'render_scene_viewport_projection.dart';
import 'render_scene_viewport_types.dart';

typedef RenderScenePlanPickResolver = RenderSceneObject? Function(
  RenderScenePoint modelPoint,
  Set<String> allowedKinds,
  double toleranceMeters,
);

/// Stateless hit-testing policy shared by the native-backed and fallback
/// viewport. Keeping this outside the widget prevents camera/picking rules
/// from being duplicated in pointer handlers.
class RenderSceneViewportHitTest {
  const RenderSceneViewportHitTest._();

  static const double padding = 48.0;

  static RenderSceneLevel? levelAtPosition({
    required RenderScene scene,
    required RenderSceneViewportController controller,
    required Size size,
    required Offset localPosition,
  }) {
    if (!controller.projectionMode.isElevation) return null;
    final projection = _projection(
      scene: scene,
      controller: controller,
      size: size,
    );
    return pickLevelOverlayAt(
      scene: scene,
      projectionMode: controller.projectionMode,
      projection: projection,
      localPosition: localPosition,
    );
  }

  static Iterable<MapEntry<String, Rect>> selectionCandidates({
    required RenderScene scene,
    required RenderSceneViewportController controller,
    required Size size,
  }) sync* {
    final projection = _projection(
      scene: scene,
      controller: controller,
      size: size,
    );
    for (final object in scene.objectsForKinds(controller.visibleKinds)) {
      if (object.metadata['is_context_underlay'] == 'true' ||
          object.metadata['read_only'] == 'true') {
        continue;
      }
      final id = object.elementId?.toString();
      if (id == null) continue;
      yield MapEntry<String, Rect>(
        id,
        projectBoundsRect(object.bounds, projection),
      );
    }
  }

  static RenderSceneObject? objectAtPosition({
    required RenderScene scene,
    required RenderSceneViewportController controller,
    required Size size,
    required Offset position,
    required RenderSceneInteractionMode interactionMode,
    required Set<String> authoringPickKinds,
    RenderScenePlanPickResolver? planPickResolver,
    bool touchFriendly = false,
  }) {
    final isPlanAuthoring = controller.projectionMode.isPlanar &&
        interactionMode != RenderSceneInteractionMode.select &&
        authoringPickKinds.isNotEmpty;

    // Authoring uses the same logical-pixel projection as the draft overlay.
    // This avoids a physical PlatformView scale mismatch selecting a nearby
    // wall on large tablet canvases.
    if (isPlanAuthoring) {
      final projected = pickObjectAt(
        scene: scene,
        size: size,
        localPosition: position,
        projectionMode: controller.projectionMode,
        orbitProjectionStyle: controller.orbitProjectionStyle,
        planCamera: controller.planCamera,
        camera: controller.camera,
        visibleKinds: controller.visibleKinds,
        padding: padding,
        allowedKinds: authoringPickKinds,
        additionalHitSlop: touchFriendly ? 24.0 : 16.0,
      );
      if (projected != null) return projected;
    }

    final resolver = planPickResolver;
    if (resolver != null && controller.projectionMode.isPlanar) {
      final modelPoint = controller.screenToModelPlan(position, size);
      if (modelPoint != null) {
        final screenTolerance = touchFriendly ? 24.0 : 10.0;
        final modelTolerance =
            (screenTolerance / controller.planCamera.zoom).clamp(0.12, 0.75);
        final resolved = resolver(
          modelPoint,
          interactionMode == RenderSceneInteractionMode.select
              ? const <String>{}
              : authoringPickKinds,
          modelTolerance,
        );
        if (resolved != null &&
            resolved.metadata['is_context_underlay'] != 'true' &&
            resolved.metadata['read_only'] != 'true') {
          return resolved;
        }
      }
    }

    return pickObjectAt(
      scene: scene,
      size: size,
      localPosition: position,
      projectionMode: controller.projectionMode,
      orbitProjectionStyle: controller.orbitProjectionStyle,
      planCamera: controller.planCamera,
      camera: controller.camera,
      visibleKinds: controller.visibleKinds,
      padding: padding,
      allowedKinds: interactionMode == RenderSceneInteractionMode.select
          ? const <String>{}
          : authoringPickKinds,
      additionalHitSlop: touchFriendly ? 10.0 : 0.0,
    );
  }

  static RenderSceneTapDetails details({
    required RenderScene scene,
    required RenderSceneViewportController controller,
    required Size size,
    required Offset localPosition,
    required Offset globalPosition,
    required RenderSceneInteractionMode interactionMode,
    required Set<String> authoringPickKinds,
    RenderScenePlanPickResolver? planPickResolver,
    bool touchFriendly = false,
    int pointerCount = 1,
  }) {
    final picked = objectAtPosition(
      scene: scene,
      controller: controller,
      size: size,
      position: localPosition,
      interactionMode: interactionMode,
      authoringPickKinds: authoringPickKinds,
      planPickResolver: planPickResolver,
      touchFriendly: touchFriendly,
    );
    final pickedLevel = levelAtPosition(
      scene: scene,
      controller: controller,
      size: size,
      localPosition: localPosition,
    );
    return RenderSceneTapDetails(
      screenPosition: localPosition,
      globalPosition: globalPosition,
      modelPoint: controller.screenToModelPlan(localPosition, size),
      pickedObject: pickedLevel == null ? picked : null,
      pickedLevel: pickedLevel,
      pointerCount: pointerCount,
    );
  }

  static RenderSceneProjection _projection({
    required RenderScene scene,
    required RenderSceneViewportController controller,
    required Size size,
  }) {
    return RenderSceneProjection(
      sceneBounds: scene.bounds,
      canvasSize: size,
      projectionMode: controller.projectionMode,
      orbitProjectionStyle: controller.orbitProjectionStyle,
      planCamera: controller.planCamera,
      camera: controller.camera,
      padding: padding,
    );
  }
}
