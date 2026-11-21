import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_models.dart';
import 'package:viewer_flutter/src/core/domain/render_scene/render_scene_element_values.dart';
import 'package:viewer_flutter/src/features/viewer/domain/view/view_configuration.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_native_overlay_painter.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_controller.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_projection.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_types.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  group('Boundary Zoom and Pan Lockstep Tests', () {
    test('NativeDraftOverlayPainter dynamically reflects updated planCamera on pan/zoom', () async {
      final controller = RenderSceneViewportController();
      const bounds = RenderSceneBounds(
        min: RenderScenePoint(x: -10, y: -10, z: 0),
        max: RenderScenePoint(x: 10, y: 10, z: 5),
      );
      final scene = RenderScene(
        sceneVersion: 1,
        source: 'test',
        units: 'meters',
        coordinateSystem: 'X/Y plan, Z up',
        objectCount: 0,
        vertexCount: 0,
        indexCount: 0,
        bounds: bounds,
        levels: const [],
        materials: const [],
        sections: const [],
        diagnostics: RenderSceneDiagnostics.empty,
        objects: const [],
      );
      await controller.updateRenderScene(
        scene,
        payloadProjectionMode: RenderSceneProjectionMode.topDown,
        resetView: true,
      );
      controller.setViewportSize(const Size(800, 600));

      // Set boundary draft surface
      controller.setSurfaceDraft(
        const RenderSceneSurfaceDraft(
          points: [
            RenderScenePoint(x: 0, y: 0, z: 0),
            RenderScenePoint(x: 5, y: 0, z: 0),
            RenderScenePoint(x: 5, y: 5, z: 0),
          ],
          closed: false,
          boundarySketch: true,
          kind: 'floor',
        ),
      );

      final painter = NativeDraftOverlayPainter(
        controller: controller,
        scene: scene,
        projectionMode: RenderSceneProjectionMode.topDown,
        interactionMode: RenderSceneInteractionMode.addFloor,
        orbitProjectionStyle: RenderSceneOrbitProjectionStyle.perspective,
        pickedWallIds: const {},
        visibleKinds: const {},
        wallThicknessMeters: 0.2,
      );

      final initialPlanCamera = painter.planCamera;
      expect(initialPlanCamera, isNotNull);
      final initialZoom = initialPlanCamera!.zoom;

      // Simulate a pinch zoom on the controller via panAndZoomPlanBy
      controller.panAndZoomPlanBy(
        focalDelta: Offset.zero,
        scaleDelta: 1.5,
        focalPoint: const Offset(400, 300),
        viewportSize: const Size(800, 600),
      );

      // NativeDraftOverlayPainter must immediately reflect the updated planCamera
      // without needing to be re-instantiated
      expect(painter.planCamera, isNotNull);
      expect(painter.planCamera!.zoom, isNot(equals(initialZoom)));
      expect(painter.planCamera!.zoom, equals(controller.planCamera.zoom));

      final projBefore = RenderSceneProjection(
        sceneBounds: scene.bounds,
        canvasSize: const Size(800, 600),
        projectionMode: RenderSceneProjectionMode.topDown,
        orbitProjectionStyle: RenderSceneOrbitProjectionStyle.perspective,
        planCamera: controller.planCamera,
        camera: controller.camera,
        padding: 24.0,
      );
      final ptBefore = projBefore.project(const RenderScenePoint(x: 5, y: 5, z: 0)).screen;

      // Simulate panning
      final prevCenter = painter.planCamera!.center;
      controller.panPlanBy(const Offset(50, 30));
      expect(painter.planCamera!.center, isNot(equals(prevCenter)));
      expect(painter.planCamera!.center, equals(controller.planCamera.center));

      final projAfter = RenderSceneProjection(
        sceneBounds: scene.bounds,
        canvasSize: const Size(800, 600),
        projectionMode: RenderSceneProjectionMode.topDown,
        orbitProjectionStyle: RenderSceneOrbitProjectionStyle.perspective,
        planCamera: controller.planCamera,
        camera: controller.camera,
        padding: 24.0,
      );
      final ptAfter = projAfter.project(const RenderScenePoint(x: 5, y: 5, z: 0)).screen;

      expect(ptAfter, isNotNull);
      expect(ptBefore, isNotNull);
      expect(ptAfter, isNot(equals(ptBefore)));
    });

    test('cameraChanges notifier fires when zoom or pan occurs in plan mode', () async {
      final controller = RenderSceneViewportController();
      final scene = RenderScene(
        sceneVersion: 1,
        source: 'test',
        units: 'meters',
        coordinateSystem: 'X/Y plan, Z up',
        objectCount: 0,
        vertexCount: 0,
        indexCount: 0,
        bounds: const RenderSceneBounds(
          min: RenderScenePoint(x: -10, y: -10, z: 0),
          max: RenderScenePoint(x: 10, y: 10, z: 5),
        ),
        levels: const [],
        materials: const [],
        sections: const [],
        diagnostics: RenderSceneDiagnostics.empty,
        objects: const [],
      );
      await controller.updateRenderScene(
        scene,
        payloadProjectionMode: RenderSceneProjectionMode.topDown,
        resetView: true,
      );
      controller.setViewportSize(const Size(800, 600));

      int notifications = 0;
      controller.cameraChanges.addListener(() {
        notifications++;
      });

      controller.panAndZoomPlanBy(
        focalDelta: Offset.zero,
        scaleDelta: 1.2,
        focalPoint: const Offset(400, 300),
        viewportSize: const Size(800, 600),
      );
      expect(notifications, greaterThanOrEqualTo(1));

      final prevCount = notifications;
      controller.panPlanBy(const Offset(20, 10));
      expect(notifications, greaterThan(prevCount));
    });

    test('controller converts draft surface to native bridge payload accurately', () {
      const draft = RenderSceneSurfaceDraft(
        kind: 'floor',
        points: [
          RenderScenePoint(x: 1.0, y: 2.0, z: 0.0),
          RenderScenePoint(x: 4.0, y: 2.0, z: 0.0),
          RenderScenePoint(x: 4.0, y: 5.0, z: 0.0),
        ],
        closed: false,
        boundarySketch: true,
        committedPointCount: 2,
        label: 'Level 1 Floor',
        areaSquareMeters: 9.0,
      );

      final payload = RenderSceneViewportController.surfaceDraftToPayload(draft);
      expect(payload, isNotNull);
      expect(payload!['kind'], equals('floor'));
      expect(payload['closed'], isFalse);
      expect(payload['boundarySketch'], isTrue);
      expect(payload['committedPointCount'], equals(2));
      expect(payload['label'], equals('Level 1 Floor'));
      expect(payload['areaSquareMeters'], equals(9.0));

      final pts = payload['points'] as List<Object?>;
      expect(pts.length, equals(3));
      expect((pts[0] as Map)['x'], equals(1.0));
      expect((pts[0] as Map)['y'], equals(2.0));
      expect((pts[0] as Map)['z'], equals(0.0));

      expect(RenderSceneViewportController.surfaceDraftToPayload(null), isNull);
    });
  });
}
