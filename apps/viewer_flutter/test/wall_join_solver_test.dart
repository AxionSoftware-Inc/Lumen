import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_models.dart';
import 'package:viewer_flutter/src/features/authoring/application/geometry/wall_authoring_geometry.dart';
import 'package:viewer_flutter/src/features/authoring/application/scene/render_scene_editor.dart';

void main() {
  group('BIM Wall Join Solver & Endpoint Drag Tests', () {
    test('L-corner join with different wall thicknesses produces identical, aligned inner and outer corners', () {
      final emptyScene = parseRenderSceneJson(
        File('test/fixtures/render_scene_sample.json').readAsStringSync(),
        source: 'wall join test',
      ).scene!;

      // Remove existing walls to isolate test
      final wallsToRemove = emptyScene.objects.where((o) => o.kindKey == 'wall').toList();
      var scene = emptyScene;
      for (final w in wallsToRemove) {
        scene = RenderSceneEditor.deleteObject(scene: scene, target: w);
      }

      // Add horizontal wall A: (0, 0) to (10, 0), thickness = 0.30 (halfT = 0.15)
      scene = RenderSceneEditor.addWall(
        scene: scene,
        start: const RenderScenePoint(x: 0.0, y: 0.0, z: 0.0),
        end: const RenderScenePoint(x: 10.0, y: 0.0, z: 0.0),
        levelId: 1,
        thicknessMeters: 0.30,
        heightMeters: 3.0,
      );
      final wallA = scene.objects.last;

      // Add vertical wall B: (10, 0) to (10, 10), thickness = 0.16 (halfT = 0.08)
      scene = RenderSceneEditor.addWall(
        scene: scene,
        start: const RenderScenePoint(x: 10.0, y: 0.0, z: 0.0),
        end: const RenderScenePoint(x: 10.0, y: 10.0, z: 0.0),
        levelId: 1,
        thicknessMeters: 0.16,
        heightMeters: 3.0,
      );
      final wallB = scene.objects.last;

      final updatedA = scene.objectById(wallA.elementId!)!;
      final updatedB = scene.objectById(wallB.elementId!)!;

      final rawCornersA = updatedA.metadata['profile_corners'] as List;
      final rawCornersB = updatedB.metadata['profile_corners'] as List;
      expect(rawCornersA, isNotNull);
      expect(rawCornersB, isNotNull);
      expect(rawCornersA.length, equals(4));
      expect(rawCornersB.length, equals(4));

      final cornersA = rawCornersA.map(RenderScenePoint.fromJson).whereType<RenderScenePoint>().toList();
      final cornersB = rawCornersB.map(RenderScenePoint.fromJson).whereType<RenderScenePoint>().toList();

      // At corner (10, 0):
      // Outer face of Wall A is at y = -0.15
      // Outer face of Wall B is at x = 10 + 0.08 = 10.08
      // Inner face of Wall A is at y = +0.15
      // Inner face of Wall B is at x = 10 - 0.08 = 9.92
      // Expected intersection points:
      // Outer corner: (10.08, -0.15)
      // Inner corner: (9.92, 0.15)

      final outerA = cornersA.firstWhere((p) => (p.x - 10.08).abs() < 0.01 && (p.y - (-0.15)).abs() < 0.01);
      final outerB = cornersB.firstWhere((p) => (p.x - 10.08).abs() < 0.01 && (p.y - (-0.15)).abs() < 0.01);
      expect(outerA.distanceTo(outerB), lessThan(1e-4));

      final innerA = cornersA.firstWhere((p) => (p.x - 9.92).abs() < 0.01 && (p.y - 0.15).abs() < 0.01);
      final innerB = cornersB.firstWhere((p) => (p.x - 9.92).abs() < 0.01 && (p.y - 0.15).abs() < 0.01);
      expect(innerA.distanceTo(innerB), lessThan(1e-4));
    });

    test('T-junction butt: branch wall stops flush against continuous wall face with zero penetration', () {
      final sampleScene = parseRenderSceneJson(
        File('test/fixtures/render_scene_sample.json').readAsStringSync(),
        source: 't-join test',
      ).scene!;

      final wallsToRemove = sampleScene.objects.where((o) => o.kindKey == 'wall').toList();
      var scene = sampleScene;
      for (final w in wallsToRemove) {
        scene = RenderSceneEditor.deleteObject(scene: scene, target: w);
      }

      // Main continuous wall: (0, 0) to (10, 0), thickness = 0.30 (halfT = 0.15)
      scene = RenderSceneEditor.addWall(
        scene: scene,
        start: const RenderScenePoint(x: 0.0, y: 0.0, z: 0.0),
        end: const RenderScenePoint(x: 10.0, y: 0.0, z: 0.0),
        levelId: 1,
        thicknessMeters: 0.30,
        heightMeters: 3.0,
      );
      final mainWall = scene.objects.last;

      // Branch wall starting at (5, 0) and going to (5, 5), thickness = 0.20 (halfT = 0.10)
      scene = RenderSceneEditor.addWall(
        scene: scene,
        start: const RenderScenePoint(x: 5.0, y: 0.0, z: 0.0),
        end: const RenderScenePoint(x: 5.0, y: 5.0, z: 0.0),
        levelId: 1,
        thicknessMeters: 0.20,
        heightMeters: 3.0,
      );
      final branchWall = scene.objects.last;

      final updatedBranch = scene.objectById(branchWall.elementId!)!;
      final rawCorners = updatedBranch.metadata['profile_corners'] as List;
      expect(rawCorners, isNotNull);
      final corners = rawCorners.map(RenderScenePoint.fromJson).whereType<RenderScenePoint>().toList();

      // The branch wall must start at y = +0.15 (face of main wall), NOT y = 0.0!
      // Its start corners should be at (5 - 0.10, 0.15) and (5 + 0.10, 0.15)
      final startCorners = corners.where((p) => (p.y - 0.15).abs() < 0.01).toList();
      expect(startCorners.length, equals(2));
      expect(startCorners.any((p) => (p.x - 4.90).abs() < 0.01), isTrue);
      expect(startCorners.any((p) => (p.x - 5.10).abs() < 0.01), isTrue);
    });

    test('3-wall T-junction at shared point: collinear pair remains straight, branch butts flush', () {
      final sampleScene = parseRenderSceneJson(
        File('test/fixtures/render_scene_sample.json').readAsStringSync(),
        source: '3-wall join test',
      ).scene!;

      final wallsToRemove = sampleScene.objects.where((o) => o.kindKey == 'wall').toList();
      var scene = sampleScene;
      for (final w in wallsToRemove) {
        scene = RenderSceneEditor.deleteObject(scene: scene, target: w);
      }

      // Wall 1: (0, 0) to (5, 0), thickness = 0.20
      scene = RenderSceneEditor.addWall(
        scene: scene,
        start: const RenderScenePoint(x: 0.0, y: 0.0, z: 0.0),
        end: const RenderScenePoint(x: 5.0, y: 0.0, z: 0.0),
        levelId: 1,
        thicknessMeters: 0.20,
        heightMeters: 3.0,
      );
      final w1 = scene.objects.last;

      // Wall 2: (5, 0) to (10, 0), thickness = 0.20 (collinear with Wall 1)
      scene = RenderSceneEditor.addWall(
        scene: scene,
        start: const RenderScenePoint(x: 5.0, y: 0.0, z: 0.0),
        end: const RenderScenePoint(x: 10.0, y: 0.0, z: 0.0),
        levelId: 1,
        thicknessMeters: 0.20,
        heightMeters: 3.0,
      );
      final w2 = scene.objects.last;

      // Wall 3: (5, 0) to (5, 5), thickness = 0.15 (branch wall)
      scene = RenderSceneEditor.addWall(
        scene: scene,
        start: const RenderScenePoint(x: 5.0, y: 0.0, z: 0.0),
        end: const RenderScenePoint(x: 5.0, y: 5.0, z: 0.0),
        levelId: 1,
        thicknessMeters: 0.15,
        heightMeters: 3.0,
      );
      final w3 = scene.objects.last;

      final updatedW1 = scene.objectById(w1.elementId!)!;
      final updatedW2 = scene.objectById(w2.elementId!)!;
      final updatedW3 = scene.objectById(w3.elementId!)!;

      // W1 end cap at x = 5.0 must be perpendicular square cut (x = 5.0), NOT 45-degree sheared!
      final corners1 = (updatedW1.metadata['profile_corners'] as List)
          .map(RenderScenePoint.fromJson)
          .whereType<RenderScenePoint>()
          .toList();
      final junctionCorners1 = corners1.where((p) => (p.x - 5.0).abs() < 0.01).toList();
      expect(junctionCorners1.length, equals(2));

      // W2 start cap at x = 5.0 must be perpendicular square cut (x = 5.0)
      final corners2 = (updatedW2.metadata['profile_corners'] as List)
          .map(RenderScenePoint.fromJson)
          .whereType<RenderScenePoint>()
          .toList();
      final junctionCorners2 = corners2.where((p) => (p.x - 5.0).abs() < 0.01).toList();
      expect(junctionCorners2.length, equals(2));

      // W3 branch wall must butt at y = +0.10 (face of collinear walls)
      final corners3 = (updatedW3.metadata['profile_corners'] as List)
          .map(RenderScenePoint.fromJson)
          .whereType<RenderScenePoint>()
          .toList();
      final buttCorners3 = corners3.where((p) => (p.y - 0.10).abs() < 0.01).toList();
      expect(buttCorners3.length, equals(2));
    });

    test('Endpoint drag snap: dragging wall end within 0.40m of another wall axis snaps accurately', () {
      final sampleScene = parseRenderSceneJson(
        File('test/fixtures/render_scene_sample.json').readAsStringSync(),
        source: 'snap drag test',
      ).scene!;

      final wallsToRemove = sampleScene.objects.where((o) => o.kindKey == 'wall').toList();
      var scene = sampleScene;
      for (final w in wallsToRemove) {
        scene = RenderSceneEditor.deleteObject(scene: scene, target: w);
      }

      // Horizontal target wall from (0, 5) to (10, 5)
      scene = RenderSceneEditor.addWall(
        scene: scene,
        start: const RenderScenePoint(x: 0.0, y: 5.0, z: 0.0),
        end: const RenderScenePoint(x: 10.0, y: 5.0, z: 0.0),
        levelId: 1,
        thicknessMeters: 0.20,
        heightMeters: 3.0,
      );
      final targetWall = scene.objects.last;

      // Vertical dragged wall from (4.0, 0.0) to (4.0, 4.0)
      scene = RenderSceneEditor.addWall(
        scene: scene,
        start: const RenderScenePoint(x: 4.0, y: 0.0, z: 0.0),
        end: const RenderScenePoint(x: 4.0, y: 4.0, z: 0.0),
        levelId: 1,
        thicknessMeters: 0.20,
        heightMeters: 3.0,
      );
      final draggedWall = scene.objects.last;

      // Pointer dragged near (4.0, 4.80) - within 0.30m of target wall at y=5.0
      const touchPoint = RenderScenePoint(x: 4.05, y: 4.80, z: 0.0);
      final snapIndex = WallSnapIndex.fromScene(scene, excludeWallId: draggedWall.elementId);

      final snapped = WallAuthoringGeometry.snapMovedWallPoint(
        scene,
        draggedWall,
        touchPoint,
        const RenderScenePoint(x: 4.0, y: 4.0, z: 0.0),
        toleranceMeters: 0.45,
        snapIndex: snapIndex,
      );

      // Must snap to y = 5.0 on the target wall axis
      expect(snapped.y, closeTo(5.0, 1e-4));
      expect(snapped.x, closeTo(4.05, 0.05));
    });
  });
}
