import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_models.dart';
import 'package:viewer_flutter/src/features/authoring/presentation/tools/surface_tool_controller.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_types.dart';

void main() {
  group('Surface Boundary Drafting Undo and Edit Tests', () {
    test('SurfaceToolController canUndo reflects draft points in polyline mode', () {
      final tool = SurfaceToolController();
      tool.drawMode = RenderSceneSurfaceDrawMode.polyline;
      expect(tool.canUndo, isFalse);

      const p1 = RenderScenePoint(x: 0, y: 0, z: 0);
      const p2 = RenderScenePoint(x: 4, y: 0, z: 0);
      const p3 = RenderScenePoint(x: 4, y: 3, z: 0);

      tool.replacePoints([p1, p2, p3]);
      expect(tool.points.length, 3);
      expect(tool.canUndo, isTrue);

      // Undoing removes the last point (p3)
      final undone = tool.undoLast();
      expect(undone, isTrue);
      expect(tool.points.length, 2);
      expect(tool.points.last, p2);
      expect(tool.end, p2);

      // Undoing removes p2
      tool.undoLast();
      expect(tool.points.length, 1);
      expect(tool.points.first, p1);
      expect(tool.start, p1);
      expect(tool.end, p1);

      // Undoing removes p1
      tool.undoLast();
      expect(tool.points.isEmpty, isTrue);
      expect(tool.canUndo, isFalse);
    });

    test('Undoing when boundary is closed reopens boundary first, then removes points', () {
      final tool = SurfaceToolController();
      tool.drawMode = RenderSceneSurfaceDrawMode.polyline;
      tool.replacePoints([
        const RenderScenePoint(x: 0, y: 0, z: 0),
        const RenderScenePoint(x: 5, y: 0, z: 0),
        const RenderScenePoint(x: 5, y: 5, z: 0),
        const RenderScenePoint(x: 0, y: 5, z: 0),
      ]);
      tool.closeBoundary();
      expect(tool.boundaryClosed, isTrue);
      expect(tool.points.length, 4);

      // First undo reopens the boundary without losing points
      final firstUndo = tool.undoLast();
      expect(firstUndo, isTrue);
      expect(tool.boundaryClosed, isFalse);
      expect(tool.points.length, 4);

      // Second undo removes the 4th point
      final secondUndo = tool.undoLast();
      expect(secondUndo, isTrue);
      expect(tool.points.length, 3);
    });

    test('Moving/updating existing vertex preserves boundary contour integrity', () {
      final tool = SurfaceToolController();
      tool.drawMode = RenderSceneSurfaceDrawMode.polyline;
      final points = <RenderScenePoint>[
        const RenderScenePoint(x: 0, y: 0, z: 0),
        const RenderScenePoint(x: 4, y: 0, z: 0),
        const RenderScenePoint(x: 4, y: 3, z: 0),
      ];
      tool.replacePoints(points);

      // Move vertex index 1 (the middle corner) to a new position
      const moved = RenderScenePoint(x: 5, y: 1, z: 0);
      tool.points[1] = moved;
      expect(tool.points[1].x, 5.0);
      expect(tool.points[1].y, 1.0);
      expect(tool.points.length, 3);

      // Undoing removes the last point (index 2), keeping the moved index 1
      tool.undoLast();
      expect(tool.points.length, 2);
      expect(tool.points[1], moved);
    });
  });
}
