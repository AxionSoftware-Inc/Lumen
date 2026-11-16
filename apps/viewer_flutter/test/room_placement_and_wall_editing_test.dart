import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_models.dart';
import 'package:viewer_flutter/src/features/annotations/application/room_area_calculator.dart';
import 'package:viewer_flutter/src/features/authoring/application/geometry/wall_authoring_geometry.dart';
import 'package:viewer_flutter/src/features/authoring/application/room/room_placement_preview_planner.dart';
import 'package:viewer_flutter/src/features/authoring/application/scene/render_scene_editor.dart';

void main() {
  group('RoomAreaCalculator', () {
    test('computes accurate area from metadata or ordered polygon', () {
      final roomObject = RenderSceneObject(
        elementId: 101,
        kind: 'Room',
        levelId: 1,
        selectable: true,
        visibleByDefault: true,
        revision: 1,
        bounds: const RenderSceneBounds(
          min: RenderScenePoint(x: 0.0, y: 0.0, z: 0.0),
          max: RenderScenePoint(x: 5.0, y: 4.0, z: 3.0),
        ),
        mesh: RenderSceneMesh.empty(),
        materialCategory: 'room',
        metadata: const {
          'name': 'Living Room',
          'room_number': '101',
          'area_m2': 20.0,
          'perimeter_m': 18.0,
        },
      );

      final result = RoomAreaCalculator.calculate(object: roomObject);
      expect(result.roomName, equals('Living Room'));
      expect(result.roomNumber, equals('101'));
      expect(result.areaSquareMeters, closeTo(20.0, 0.01));
      expect(result.perimeterMeters, closeTo(18.0, 0.01));
      expect(result.formattedTagText, contains('20.0 m²'));
    });
  });

  group('RoomPlacementPreviewPlanner', () {
    test('returns empty previewPoints and valid=false when outside room', () {
      final scene = parseRenderSceneJson(
        File('test/fixtures/render_scene_sample.json').readAsStringSync(),
        source: 'test room outside',
      ).scene!;

      final plan = RoomPlacementPreviewPlanner.plan(
        scene: scene,
        point: const RenderScenePoint(x: 20.0, y: 20.0, z: 0.0),
        activeLevelId: 1,
      );

      expect(plan.valid, isFalse);
      expect(plan.previewPoints, isEmpty);
      expect(plan.room, isNull);
    });

    test('detects room within 4 enclosed walls from sample scene', () {
      final scene = parseRenderSceneJson(
        File('test/fixtures/render_scene_sample.json').readAsStringSync(),
        source: 'test room inside',
      ).scene!;

      final plan = RoomPlacementPreviewPlanner.plan(
        scene: scene,
        point: const RenderScenePoint(x: 3.0, y: 2.0, z: 0.0),
        activeLevelId: 1,
      );

      expect(plan.valid, isTrue);
      expect(plan.previewPoints.length, greaterThanOrEqualTo(4));
      expect(plan.areaSquareMeters, isNotNull);
      expect(plan.areaSquareMeters!, greaterThan(15.0));
    });
  });

  group('WallAuthoringGeometry.snapMovedWallPoint', () {
    test('does not snap back to origin when dragging away', () {
      final scene = parseRenderSceneJson(
        File('test/fixtures/render_scene_sample.json').readAsStringSync(),
        source: 'snap test',
      ).scene!;

      final wall = scene.objects.firstWhere((o) => o.kindKey == 'wall');
      final originalStart = wall.bounds.min;

      // Dragging start of Wall slightly away by 0.25m
      final dragged = RenderScenePoint(
        x: originalStart.x + 0.25,
        y: originalStart.y + 0.20,
        z: originalStart.z,
      );
      final snapped = WallAuthoringGeometry.snapMovedWallPoint(
        scene,
        wall,
        dragged,
        originalStart,
        toleranceMeters: 0.45,
        snapToGrid: false,
      );

      // It must not snap back to originalStart
      expect(snapped.distanceTo(originalStart), greaterThan(0.10));
    });

    test('clampWallTranslationDelta prevents collapsing or inverting attached walls when dragged far', () {
      final scene = parseRenderSceneJson(
        File('test/fixtures/render_scene_sample.json').readAsStringSync(),
        source: 'clamp test',
      ).scene!;

      final topWall = scene.objects.firstWhere(
        (o) =>
            o.kindKey == 'wall' &&
            o.bounds.width > o.bounds.depth &&
            o.bounds.min.y > 2.0,
      );
      final start = RenderSceneEditor.wallStartPoint(topWall)!;
      final end = RenderSceneEditor.wallEndPoint(topWall)!;

      // Aggressive drag downward by 10 meters (which would invert attached walls)
      const hugeNegativeDelta = RenderScenePoint(x: 0.0, y: -10.0, z: 0.0);
      final clamped = WallAuthoringGeometry.clampWallTranslationDelta(
        scene: scene,
        wall: topWall,
        originalStart: start,
        originalEnd: end,
        delta: hugeNegativeDelta,
        minAttachedLengthMeters: 0.25,
      );

      // Clamped delta should not be -10.0; it must be clamped to safe distance
      expect(clamped.y.abs(), lessThan(10.0));
      expect(clamped.y, lessThan(0.0));
      expect(clamped.y, greaterThan(-5.0));
    });

    test('snapMovedWallPoint prioritizes clean corner endpoint over interior wall projection', () {
      final scene = parseRenderSceneJson(
        File('test/fixtures/render_scene_sample.json').readAsStringSync(),
        source: 'corner priority test',
      ).scene!;

      final wall = scene.objects.firstWhere((o) => o.kindKey == 'wall');
      final otherWall = scene.objectById(3)!;
      final cornerPoint = RenderSceneEditor.wallStartPoint(otherWall)!;
      final nearCornerPointer = RenderScenePoint(
        x: cornerPoint.x - 0.05,
        y: cornerPoint.y + 0.25,
        z: 0.0,
      );

      final snapped = WallAuthoringGeometry.snapMovedWallPoint(
        scene,
        wall,
        nearCornerPointer,
        const RenderScenePoint(x: 0.0, y: 0.0, z: 0.0),
        toleranceMeters: 0.45,
        snapToGrid: false,
      );

      // Must snap to the true corner endpoint, NOT to an interior projection!
      expect(snapped.distanceTo(cornerPoint), lessThan(0.01));
    });
  });
}

