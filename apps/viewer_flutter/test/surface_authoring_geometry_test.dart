import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_models.dart';
import 'package:viewer_flutter/src/features/authoring/application/geometry/surface_authoring_geometry.dart';

void main() {
  group('SurfaceAuthoringGeometry roof and contour tests', () {
    test('cleanBoundaryPoints removes close micro duplicates and closing duplicate', () {
      final points = [
        const RenderScenePoint(x: 0.0, y: 0.0, z: 0.0),
        const RenderScenePoint(x: 0.01, y: 0.02, z: 0.0), // micro duplicate
        const RenderScenePoint(x: 5.0, y: 0.0, z: 0.0),
        const RenderScenePoint(x: 5.0, y: 4.0, z: 0.0),
        const RenderScenePoint(x: 0.0, y: 4.0, z: 0.0),
        const RenderScenePoint(x: 0.02, y: 0.01, z: 0.0), // near first point
      ];

      final cleaned = SurfaceAuthoringGeometry.cleanBoundaryPoints(points);
      expect(cleaned.length, 4);
      expect(cleaned[0].x, 0.0);
      expect(cleaned[1].x, 5.0);
      expect(cleaned[2].y, 4.0);
      expect(cleaned[3].x, 0.0);
      expect(cleaned[3].y, 4.0);
    });

    test('isNearFirstPoint uses increased tolerance for tablet touch', () {
      final points = [
        const RenderScenePoint(x: 0.0, y: 0.0, z: 0.0),
        const RenderScenePoint(x: 5.0, y: 0.0, z: 0.0),
        const RenderScenePoint(x: 5.0, y: 4.0, z: 0.0),
      ];

      // Within 1.2m
      expect(
        SurfaceAuthoringGeometry.isNearFirstPoint(
          points,
          const RenderScenePoint(x: 0.8, y: 0.5, z: 0.0),
          toleranceMeters: 1.2,
        ),
        isTrue,
      );

      // Outside 1.2m
      expect(
        SurfaceAuthoringGeometry.isNearFirstPoint(
          points,
          const RenderScenePoint(x: 2.0, y: 2.0, z: 0.0),
          toleranceMeters: 1.2,
        ),
        isFalse,
      );
    });

    test('offsetPolygon offsets boundary outward for roof overhang', () {
      final rect = [
        const RenderScenePoint(x: 0.0, y: 0.0, z: 0.0),
        const RenderScenePoint(x: 4.0, y: 0.0, z: 0.0),
        const RenderScenePoint(x: 4.0, y: 3.0, z: 0.0),
        const RenderScenePoint(x: 0.0, y: 3.0, z: 0.0),
      ];

      final offset = SurfaceAuthoringGeometry.offsetPolygon(rect, 0.5);
      expect(offset.length, 4);
      // Min X should be around -0.5, Max X around 4.5
      // Min Y should be around -0.5, Max Y around 3.5
      final minX = offset.map((p) => p.x).reduce((a, b) => a < b ? a : b);
      final maxX = offset.map((p) => p.x).reduce((a, b) => a > b ? a : b);
      final minY = offset.map((p) => p.y).reduce((a, b) => a < b ? a : b);
      final maxY = offset.map((p) => p.y).reduce((a, b) => a > b ? a : b);

      expect(minX, closeTo(-0.5, 0.01));
      expect(maxX, closeTo(4.5, 0.01));
      expect(minY, closeTo(-0.5, 0.01));
      expect(maxY, closeTo(3.5, 0.01));
    });
  });
}
