import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_models.dart';
import 'package:viewer_flutter/src/features/authoring/presentation/tools/stair_tool_controller.dart';

void main() {
  group('StairToolController tablet guided layout', () {
    test('computes guided L-stair layout points from 2 points with left turn', () {
      final controller = StairToolController();
      controller.setLayoutKind(1); // L-Shape
      expect(controller.requiredPointCount, 3);

      controller.begin(const RenderScenePoint(x: 0, y: 0, z: 0));
      controller.addPoint(const RenderScenePoint(x: 3, y: 0, z: 0));

      expect(controller.canAutoGenerateLayout, isTrue);
      expect(controller.hasCompleteLayout, isFalse);

      final guided = controller.computeGuidedLayoutPoints();
      expect(guided, isNotNull);
      expect(guided.length, 3);
      expect(guided[0], const RenderScenePoint(x: 0, y: 0, z: 0));
      expect(guided[1], const RenderScenePoint(x: 3, y: 0, z: 0));
      // Left turn relative to vector (1, 0) is +Y
      expect(guided[2].x, closeTo(3.0, 1e-4));
      expect(guided[2].y, closeTo(2.4, 1e-4));
    });

    test('computes guided L-stair layout points with right turn when flipped', () {
      final controller = StairToolController();
      controller.setLayoutKind(1); // L-Shape
      controller.setFlipTurnDirection(true);

      controller.begin(const RenderScenePoint(x: 0, y: 0, z: 0));
      controller.addPoint(const RenderScenePoint(x: 3, y: 0, z: 0));

      final guided = controller.computeGuidedLayoutPoints();
      expect(guided, isNotNull);
      expect(guided.length, 3);
      // Right turn relative to vector (1, 0) is -Y
      expect(guided[2].x, closeTo(3.0, 1e-4));
      expect(guided[2].y, closeTo(-2.4, 1e-4));
    });

    test('computes guided U-stair layout points from 2 points', () {
      final controller = StairToolController();
      controller.setLayoutKind(2); // U-Shape
      expect(controller.requiredPointCount, 4);

      controller.begin(const RenderScenePoint(x: 0, y: 0, z: 0));
      controller.addPoint(const RenderScenePoint(x: 0, y: 3, z: 0));

      expect(controller.canAutoGenerateLayout, isTrue);
      final guided = controller.computeGuidedLayoutPoints();
      expect(guided, isNotNull);
      expect(guided.length, 4);
      expect(guided[0], const RenderScenePoint(x: 0, y: 0, z: 0));
      expect(guided[1], const RenderScenePoint(x: 0, y: 3, z: 0));

      // apply guided layout sets full path points
      controller.applyGuidedLayout();
      expect(controller.hasCompleteLayout, isTrue);
      expect(controller.pathPoints.length, 4);
    });

    test('snaps freehand taps orthogonally for manual multi-point placement', () {
      final controller = StairToolController();
      controller.setLayoutKind(1); // L-Shape

      controller.begin(const RenderScenePoint(x: 0, y: 0, z: 0));
      // First flight along X axis
      controller.addPoint(const RenderScenePoint(x: 3, y: 0, z: 0));

      // Tap slightly off 90 degrees (+Y direction with slight X jitter)
      controller.addPoint(const RenderScenePoint(x: 3.1, y: 2.5, z: 0));

      expect(controller.hasCompleteLayout, isTrue);
      // The third point's X should snap to exact 3.0
      expect(controller.pathPoints[2].x, closeTo(3.0, 1e-4));
      expect(controller.pathPoints[2].y, closeTo(2.5, 1e-4));
    });
  });
}
