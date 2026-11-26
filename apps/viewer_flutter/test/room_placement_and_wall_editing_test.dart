import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_models.dart';
import 'package:viewer_flutter/src/features/annotations/application/room_area_calculator.dart';
import 'package:viewer_flutter/src/features/authoring/application/geometry/wall_authoring_geometry.dart';
import 'package:viewer_flutter/src/features/authoring/application/room/room_placement_preview_planner.dart';
import 'package:viewer_flutter/src/features/authoring/application/scene/render_scene_editor.dart';
import 'package:flutter/material.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_controller.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_projection.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_types.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/room_plan_renderer.dart';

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

    test('detectRooms adds Room elements and roomContainingPoint resolves accurately', () {
      final scene = parseRenderSceneJson(
        File('test/fixtures/render_scene_sample.json').readAsStringSync(),
        source: 'test room commit',
      ).scene!;

      final nextScene = RenderSceneEditor.detectRooms(scene);
      final room = RenderSceneEditor.roomContainingPoint(
        nextScene,
        const RenderScenePoint(x: 3.0, y: 2.0, z: 0.0),
        levelId: 1,
      );

      expect(room, isNotNull);
      expect(room!.kindKey, equals('room'));
      expect(room.metadata['area_m2'], isNotNull);

      // Verify that even without levelId filter, it resolves the room
      final roomWithoutLevel = RenderSceneEditor.roomContainingPoint(
        nextScene,
        const RenderScenePoint(x: 3.0, y: 2.0, z: 0.0),
      );
      expect(roomWithoutLevel, isNotNull);
      expect(roomWithoutLevel!.elementId, equals(room.elementId));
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

    test('clampWallTranslationDelta allows attached walls to shrink on push and extend on pull', () {
      final scene = parseRenderSceneJson(
        File('test/fixtures/render_scene_sample.json').readAsStringSync(),
        source: 'bidirectional test',
      ).scene!;

      final topWall = scene.objects.firstWhere(
        (o) =>
            o.kindKey == 'wall' &&
            o.bounds.width > o.bounds.depth &&
            o.bounds.min.y > 2.0,
      );
      final start = RenderSceneEditor.wallStartPoint(topWall)!;
      final end = RenderSceneEditor.wallEndPoint(topWall)!;

      // 1. Pulling outward (extending attached walls) by 1.0m
      const pullDelta = RenderScenePoint(x: 0.0, y: 1.0, z: 0.0);
      final pulled = WallAuthoringGeometry.clampWallTranslationDelta(
        scene: scene,
        wall: topWall,
        originalStart: start,
        originalEnd: end,
        delta: pullDelta,
      );
      expect(pulled.y, closeTo(1.0, 1e-4)); // Full extension allowed

      // 2. Pushing inward by 0.5m (shrinking attached walls safely)
      const moderatePushDelta = RenderScenePoint(x: 0.0, y: -0.5, z: 0.0);
      final pushed = WallAuthoringGeometry.clampWallTranslationDelta(
        scene: scene,
        wall: topWall,
        originalStart: start,
        originalEnd: end,
        delta: moderatePushDelta,
      );
      expect(pushed.y, closeTo(-0.5, 1e-4)); // Safe shrinking allowed
    });

    test('curved wall accurately resolves centerline, offset and hit-test on the arc rather than the chord', () {
      // Create a semicircular arc wall from (0, 0) to (10, 0) bending upwards
      // Center at (5, 0), radius 5.0, startAngle pi, sweep -pi (counter-clockwise arc from left to right)
      // Top apex of the curve is at (5, 5).
      final arcWall = RenderSceneObject(
        elementId: 201,
        kind: 'Wall',
        levelId: 1,
        selectable: true,
        visibleByDefault: true,
        revision: 1,
        bounds: const RenderSceneBounds(
          min: RenderScenePoint(x: 0.0, y: 0.0, z: 0.0),
          max: RenderScenePoint(x: 10.0, y: 5.0, z: 3.0),
        ),
        mesh: RenderSceneMesh.empty(),
        materialCategory: 'wall',
        metadata: const {
          'curve_kind': 'arc',
          'curve_center_x': '5.0',
          'curve_center_y': '0.0',
          'curve_radius_meters': '5.0',
          'curve_sweep_radians': '-3.141592653589793',
          'start_x': '0.0',
          'start_y': '0.0',
          'end_x': '10.0',
          'end_y': '0.0',
          'thickness_meters': '0.20',
          'height_meters': '3.0',
        },
      );

      // 1. Centerline points must be sampled along the curve (>= 8 points, not just [start, end])
      final centerline = RenderSceneEditor.wallCenterlinePoints(arcWall);
      expect(centerline.length, greaterThanOrEqualTo(8));
      // Apex point near y=5.0 must exist in the centerline
      expect(centerline.any((p) => p.y > 4.5), isTrue);

      // 2. Querying point near apex (5.0, 5.0) which is 5 meters away from chord (y=0)
      const apexPoint = RenderScenePoint(x: 5.0, y: 5.0, z: 0.0);
      final offset = RenderSceneEditor.wallOffsetMeters(arcWall, apexPoint);
      expect(offset, isNotNull);
      // Halfway along the arc of length pi * 5 = 15.707m -> offset should be ~7.85m
      final halfArcLength = 5.0 * 3.141592653589793 * 0.5;
      expect(offset!, closeTo(halfArcLength, 0.4));

      // 3. hostWallForOpening must find the arc wall when tapping near apex (5.0, 5.0)
      final dummyScene = RenderScene(
        sceneVersion: 1,
        source: 'test curved wall',
        units: 'meters',
        coordinateSystem: 'X/Y plan, Z up',
        objectCount: 1,
        vertexCount: 0,
        indexCount: 0,
        bounds: arcWall.bounds,
        levels: const [],
        materials: const [],
        diagnostics: const RenderSceneDiagnostics(
          source: 'test',
          objectCount: 1,
          selectableObjectCount: 1,
          visibleObjectCount: 1,
          vertexCount: 0,
          indexCount: 0,
          triangleCount: 0,
          levelCount: 1,
          missingGeometryCount: 0,
          invalidBoundsCount: 0,
          invalidIndexCount: 0,
          kindCounts: <String, int>{},
          warnings: <String>[],
          errors: <String>[],
        ),
        sections: const [],
        objects: [arcWall],
      );
      final hitWall = RenderSceneEditor.hostWallForOpening(
        dummyScene,
        const RenderScenePoint(x: 5.0, y: 5.1, z: 0.0),
        toleranceMeters: 0.4,
      );
      expect(hitWall, equals(arcWall));

      // 4. wallPointAtOffset and wallTangentAtOffset at midpoint
      final ptAtMid = RenderSceneEditor.wallPointAtOffset(arcWall, halfArcLength);
      expect(ptAtMid, isNotNull);
      expect(ptAtMid!.y, closeTo(5.0, 0.3));

      final tanAtMid = RenderSceneEditor.wallTangentAtOffset(arcWall, halfArcLength);
      expect(tanAtMid, isNotNull);
      // At apex, tangent is horizontal (x direction)
      expect(tanAtMid!.x.abs(), greaterThan(0.9));
    });

    test('wall move stretches joined walls like Revit on both body move and endpoint drag', () {
      final scene = parseRenderSceneJson(
        File('test/fixtures/render_scene_sample.json').readAsStringSync(),
        source: 'revit join test',
      ).scene!;
      final walls = scene.objects.where((o) => o.kindKey == 'wall').toList();
      final bottom = walls.firstWhere((w) => w.elementId == 2);
      final right = walls.firstWhere((w) => w.elementId == 3);
      final bottomStart = RenderSceneEditor.wallStartPoint(bottom)!;
      final bottomEnd = RenderSceneEditor.wallEndPoint(bottom)!;
      final rightStart = RenderSceneEditor.wallStartPoint(right)!;
      final rightEnd = RenderSceneEditor.wallEndPoint(right)!;

      // 1. Endpoint drag of corner: bottom's end moves from (6.1, 0) to (5.5, 0.5)
      final draggedEnd = const RenderScenePoint(x: 5.5, y: 0.5, z: 0.0);
      final endpointUpdates = RenderSceneEditor.wallAxisUpdatesForJoin(
        scene: scene,
        wall: bottom,
        start: bottomStart,
        end: draggedEnd,
      );
      expect(endpointUpdates.containsKey(bottom.elementId), isTrue);
      expect(endpointUpdates.containsKey(right.elementId), isTrue);
      expect(endpointUpdates[right.elementId]!.start.x, closeTo(5.5, 1e-6));
      expect(endpointUpdates[right.elementId]!.start.y, closeTo(0.5, 1e-6));
      // Opposite endpoint of right wall must stay pinned
      expect(endpointUpdates[right.elementId]!.end.x, closeTo(rightEnd.x, 1e-6));
      expect(endpointUpdates[right.elementId]!.end.y, closeTo(rightEnd.y, 1e-6));

      // 2. Rigid translation of bottom wall along Y by +1.0m
      const delta = RenderScenePoint(x: 0.0, y: 1.0, z: 0.0);
      final bodyUpdates = RenderSceneEditor.wallAxisUpdatesForJoin(
        scene: scene,
        wall: bottom,
        start: bottomStart + delta,
        end: bottomEnd + delta,
      );
      expect(bodyUpdates.containsKey(bottom.elementId), isTrue);
      expect(bodyUpdates.containsKey(right.elementId), isTrue);
      expect(bodyUpdates[right.elementId]!.start.y, closeTo(1.0, 1e-6));
      // Right wall's opposite end stays pinned
      expect(bodyUpdates[right.elementId]!.end.y, closeTo(rightEnd.y, 1e-6));

      // 3. Viewport controller holds joined drafts during preview
      final controller = RenderSceneViewportController(backend: RenderSceneViewportBackend.fallback);
      addTearDown(controller.dispose);
      controller.setWallDraft(
        bottomStart + delta,
        bottomEnd + delta,
        joinedWalls: [
          (start: bodyUpdates[right.elementId]!.start, end: bodyUpdates[right.elementId]!.end),
        ],
      );
      expect(controller.draftWallStart, equals(bottomStart + delta));
      expect(controller.draftJoinedWalls, isNotNull);
      expect(controller.draftJoinedWalls!.length, 1);
      expect(controller.draftJoinedWalls!.first.start.y, closeTo(1.0, 1e-6));
    });

    test('Wall endpoint drag preserves attached T-branch position without rubber-band distortion', () {
      final scene = parseRenderSceneJson(
        File('test/fixtures/render_scene_sample.json').readAsStringSync(),
        source: 'revit join test',
      ).scene!;
      final bottom = scene.objects.firstWhere((w) => w.elementId == 2);
      final bottomStart = RenderSceneEditor.wallStartPoint(bottom)!;
      final bottomEnd = RenderSceneEditor.wallEndPoint(bottom)!;

      // Add a T-branch wall attached at (3.0, 0) going to (3.0, -3.0)
      final sceneWithBranch = RenderSceneEditor.addWall(
        scene: scene,
        start: const RenderScenePoint(x: 3.0, y: 0.0, z: 0.0),
        end: const RenderScenePoint(x: 3.0, y: -3.0, z: 0.0),
        levelId: bottom.levelId ?? 1,
        thicknessMeters: 0.2,
        heightMeters: 3.0,
      );
      final branch = sceneWithBranch.objects.last;

      // Lengthen bottom wall from 6.1m to 8.0m (endpoint drag of bottomEnd)
      final lengthenedEnd = const RenderScenePoint(x: 8.0, y: 0.0, z: 0.0);
      final updates = RenderSceneEditor.wallAxisUpdatesForJoin(
        scene: sceneWithBranch,
        wall: bottom,
        start: bottomStart,
        end: lengthenedEnd,
      );

      // The bottom wall should be updated to (8.0, 0)
      expect(updates[bottom.elementId]!.end.x, closeTo(8.0, 1e-6));

      // The T-branch at (3.0, 0) must remain at exactly (3.0, 0) rather than being scaled/shifted to 3.93m!
      if (updates.containsKey(branch.elementId)) {
        expect(updates[branch.elementId]!.start.x, closeTo(3.0, 0.05));
        expect(updates[branch.elementId]!.start.y, closeTo(0.0, 0.05));
      }
    });
  });

  group('RoomPlanRenderer', () {
    test('detects rooms and resolves geometry and tag badges accurately', () {
      final rawScene = parseRenderSceneJson(
        File('test/fixtures/render_scene_sample.json').readAsStringSync(),
        source: 'room renderer test',
      ).scene!;
      final scene = RenderSceneEditor.detectRooms(rawScene);

      expect(RoomPlanRenderer.hasRooms(scene), isTrue);
      final rooms = RoomPlanRenderer.effectivePlanRooms(scene, scene.objects).toList();
      expect(rooms, isNotEmpty);

      final room = rooms.first;
      final geometry = RoomPlanRenderer.resolveRoomPlanGeometry(scene, room);
      expect(geometry, isNotNull);
      expect(geometry!.polygon.length, greaterThanOrEqualTo(4));
      expect(geometry.centroid.x.isFinite, isTrue);
      expect(geometry.centroid.y.isFinite, isTrue);

      final badge = RoomPlanRenderer.resolveRoomTagBadge(room, false, 100);
      expect(badge.namePainter.text?.toPlainText(), contains('Room'));
      expect(badge.numberPainter.text?.toPlainText(), isNotEmpty);
      expect(badge.badgeWidth, greaterThan(50.0));
      expect(badge.badgeHeight, greaterThan(30.0));
      expect(badge.isWarning, isFalse);
    });

    test('creates warning badge with warning icon for unbounded room', () {
      final unboundedRoom = RenderSceneObject(
        elementId: 999,
        kind: 'Room',
        levelId: 1,
        selectable: true,
        visibleByDefault: true,
        revision: 1,
        materialCategory: 'room',
        bounds: const RenderSceneBounds(
          min: RenderScenePoint(x: 0, y: 0, z: 0),
          max: RenderScenePoint(x: 4, y: 4, z: 3),
        ),
        mesh: RenderSceneMesh.empty(),
        metadata: const {
          'name': 'Open Space',
          'unbounded': true,
          'valid': false,
        },
      );

      final badge = RoomPlanRenderer.resolveRoomTagBadge(unboundedRoom, false, 100);
      expect(badge.isWarning, isTrue);
      expect(badge.numberPainter.text?.toPlainText(), equals('⚠️'));
      expect(badge.areaPainter?.text?.toPlainText(), contains('Not Enclosed'));
    });

    test('drawPlanRooms and drawPlanRoomTags paint without errors onto canvas', () {
      final scene = parseRenderSceneJson(
        File('test/fixtures/render_scene_sample.json').readAsStringSync(),
        source: 'canvas test',
      ).scene!;

      final recorder = PictureRecorder();
      final canvas = Canvas(recorder);
      const canvasSize = Size(800, 600);
      final projection = RenderSceneProjection(
        sceneBounds: scene.bounds,
        canvasSize: canvasSize,
        projectionMode: RenderSceneProjectionMode.topDown,
        orbitProjectionStyle: RenderSceneOrbitProjectionStyle.perspective,
        planCamera: const RenderScenePlanCameraState(
          center: RenderScenePoint(x: 3.0, y: 2.0, z: 0.0),
          zoom: 1.0,
        ),
        camera: const RenderSceneCameraState(
          yawRadians: 0.0,
          pitchRadians: -math.pi / 2.0,
          distance: 10.0,
          zoomScale: 1.0,
          center: const RenderScenePoint(x: 0, y: 0, z: 0),
        ),
        padding: 48.0,
      );

      // Verify drawPlanRooms executes without error
      RoomPlanRenderer.drawPlanRooms(
        canvas: canvas,
        projection: projection,
        scene: scene,
        objects: scene.objects,
      );

      // Verify drawPlanRoomTags executes without error
      RoomPlanRenderer.drawPlanRoomTags(
        canvas: canvas,
        projection: projection,
        scene: scene,
        objects: scene.objects,
        scaleDenominator: 100,
      );

      final picture = recorder.endRecording();
      expect(picture, isNotNull);
    });
  });
}

