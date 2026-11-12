import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_models.dart';
import 'package:viewer_flutter/src/core/domain/units/project_unit_settings.dart';
import 'package:viewer_flutter/src/features/annotations/application/annotation_document_controller.dart';
import 'package:viewer_flutter/src/features/annotations/application/chain_dimension_service.dart';
import 'package:viewer_flutter/src/features/annotations/application/curved_dimension_calculator.dart';
import 'package:viewer_flutter/src/features/annotations/application/room_area_calculator.dart';
import 'package:viewer_flutter/src/features/annotations/application/hatch_geometry_engine.dart';
import 'package:viewer_flutter/src/features/annotations/domain/hatch_pattern.dart';
import 'package:viewer_flutter/src/features/annotations/presentation/architectural_datum_heads.dart';

void main() {
  group('1. Zanjirli o\'lchamlar (Continuous / Chain Dimensioning)', () {
    test('builds collinear dimension segments across multiple grid points', () {
      final points = <RenderScenePoint>[
        const RenderScenePoint(x: 0, y: 0, z: 0),
        const RenderScenePoint(x: 3, y: 0, z: 0),
        const RenderScenePoint(x: 6, y: 0, z: 0),
        const RenderScenePoint(x: 10, y: 0, z: 0),
      ];
      final refs = <int?>[1, 2, 3, 4];

      final segments = ChainDimensionService.buildSegments(
        points: points,
        references: refs,
      );

      expect(segments.length, 3);
      expect(segments[0].lengthMeters, closeTo(3.0, 1e-4));
      expect(segments[0].referenceAId, 1);
      expect(segments[0].referenceBId, 2);

      expect(segments[1].lengthMeters, closeTo(3.0, 1e-4));
      expect(segments[1].referenceAId, 2);
      expect(segments[1].referenceBId, 3);

      expect(segments[2].lengthMeters, closeTo(4.0, 1e-4));
      expect(segments[2].referenceAId, 3);
      expect(segments[2].referenceBId, 4);
    });

    test('commits continuous chain and overall dimension into AnnotationDocumentController', () {
      final document = AnnotationDocumentController();
      final points = <RenderScenePoint>[
        const RenderScenePoint(x: 0, y: 2, z: 0),
        const RenderScenePoint(x: 4, y: 2, z: 0),
        const RenderScenePoint(x: 9, y: 2, z: 0),
      ];

      final ids = ChainDimensionService.commitChain(
        documentController: document,
        viewId: 1,
        levelId: 1,
        points: points,
        offsetMeters: 0.5,
        addOverallDimension: true,
      );

      // 2 segments + 1 overall dimension = 3 dimensions created in a single chain
      expect(ids.length, 3);
      expect(document.store.dimensions.annotationIndices.length, 3);

      // Segment 1: 0 to 4m
      expect(document.store.dimensions.startPoints[0], 0);
      expect(document.store.dimensions.endPoints[0], 4);

      // Segment 2: 4 to 9m
      expect(document.store.dimensions.startPoints[3], 4);
      expect(document.store.dimensions.endPoints[3], 9);

      // Overall: 0 to 9m
      expect(document.store.dimensions.startPoints[6], 0);
      expect(document.store.dimensions.endPoints[6], 9);
      expect(document.store.dimensions.offsets[2], closeTo(0.85, 1e-4));
    });
  });

  group('2. Burchakli va Radial o\'lchamlar (Angular, Radial, Diameter)', () {
    test('calculates 90-degree right angle between perpendicular rays', () {
      final vertex = const RenderScenePoint(x: 0, y: 0, z: 0);
      final p1 = const RenderScenePoint(x: 5, y: 0, z: 0);
      final p2 = const RenderScenePoint(x: 0, y: 5, z: 0);

      final outcome = CurvedDimensionCalculator.calculateAngular(
        vertex: vertex,
        point1: p1,
        point2: p2,
      );

      expect(outcome, isNotNull);
      expect(outcome!.angleDegrees, closeTo(90.0, 1e-3));
      expect(outcome.label, '90.0°');
    });

    test('calculates 45-degree angle correctly', () {
      final vertex = const RenderScenePoint(x: 1, y: 1, z: 0);
      final p1 = const RenderScenePoint(x: 5, y: 1, z: 0);
      final p2 = const RenderScenePoint(x: 5, y: 5, z: 0);

      final outcome = CurvedDimensionCalculator.calculateAngular(
        vertex: vertex,
        point1: p1,
        point2: p2,
      );

      expect(outcome, isNotNull);
      expect(outcome!.angleDegrees, closeTo(45.0, 1e-3));
      expect(outcome.label, '45.0°');
    });

    test('calculates radial dimension R and diameter Ø', () {
      final center = const RenderScenePoint(x: 0, y: 0, z: 0);
      final rim = const RenderScenePoint(x: 2.5, y: 0, z: 0);

      final radial = CurvedDimensionCalculator.calculateRadial(
        center: center,
        rimPoint: rim,
      );
      expect(radial.radiusMeters, 2.5);
      expect(radial.label, 'R 2.50 m');

      final diameter = CurvedDimensionCalculator.calculateDiameter(
        center: center,
        pointOnCurve: rim,
      );
      expect(diameter.diameterMeters, 5.0);
      expect(diameter.label, 'Ø 5.00 m');
    });
  });

  group('3. Room / Area Tag (Avtomatik Xona va Maydon Tegi)', () {
    test('computes area and perimeter from polygon vertices using Shoelace formula', () {
      // 5m x 4m rectangle = 20.0 m² area, 18.0m perimeter
      final poly = <RenderScenePoint>[
        const RenderScenePoint(x: 0, y: 0, z: 0),
        const RenderScenePoint(x: 5, y: 0, z: 0),
        const RenderScenePoint(x: 5, y: 4, z: 0),
        const RenderScenePoint(x: 0, y: 4, z: 0),
      ];

      final area = RoomAreaCalculator.computePolygonArea(poly);
      final perim = RoomAreaCalculator.computePolygonPerimeter(poly);

      expect(area, closeTo(20.0, 1e-4));
      expect(perim, closeTo(18.0, 1e-4));
    });

    test('automatically resolves Room Tag readout from floor surface geometry', () {
      final floorObj = RenderSceneObject(
        elementId: 501,
        kind: 'Floor',
        levelId: 1,
        selectable: true,
        visibleByDefault: true,
        revision: 1,
        bounds: RenderSceneBounds(
          min: const RenderScenePoint(x: 0, y: 0, z: 0),
          max: const RenderScenePoint(x: 6, y: 5, z: 0.2),
        ),
        mesh: const RenderSceneMesh(
          positions: <RenderScenePoint>[
            RenderScenePoint(x: 0, y: 0, z: 0.2),
            RenderScenePoint(x: 6, y: 0, z: 0.2),
            RenderScenePoint(x: 6, y: 5, z: 0.2),
            RenderScenePoint(x: 0, y: 5, z: 0.2),
          ],
          indices: <int>[],
          normals: <RenderScenePoint>[],
        ),
        materialCategory: 'floor',
        metadata: const <String, Object?>{
          'name': 'Conference Hall',
          'number': '201',
        },
      );

      final result = RoomAreaCalculator.calculate(object: floorObj);

      expect(result.roomName, 'Conference Hall');
      expect(result.roomNumber, '201');
      expect(result.areaSquareMeters, closeTo(30.0, 1e-2));
      expect(result.formattedTagText, contains('Conference Hall\n#201\n30.0 m²'));
    });
  });

  group('4. Hatch / Filled Region (Konstruksiya qatlamlari 2D shtrixlash)', () {
    test('generates diagonal parallel hatch lines inside polygon boundary', () {
      final poly = <Offset>[
        const Offset(0, 0),
        const Offset(1.0, 0),
        const Offset(1.0, 1.0),
        const Offset(0, 1.0),
      ];

      final result = HatchGeometryEngine.generate(
        polygon: poly,
        pattern: const HatchPattern(
          kind: HatchPatternKind.diagonal,
          spacingMeters: 0.1,
        ),
      );

      expect(result.segments.isNotEmpty, isTrue);
      // All segment endpoints must lie within polygon bounds
      for (final seg in result.segments) {
        expect(seg.start.dx, inInclusiveRange(-0.01, 1.01));
        expect(seg.start.dy, inInclusiveRange(-0.01, 1.01));
        expect(seg.end.dx, inInclusiveRange(-0.01, 1.01));
        expect(seg.end.dy, inInclusiveRange(-0.01, 1.01));
      }
    });

    test('generates brick masonry courses and header joints', () {
      final poly = <Offset>[
        const Offset(0, 0),
        const Offset(2.0, 0),
        const Offset(2.0, 1.0),
        const Offset(0, 1.0),
      ];

      final result = HatchGeometryEngine.generate(
        polygon: poly,
        pattern: HatchPattern.brick,
      );

      expect(result.segments.length, greaterThan(10));
    });

    test('generates concrete aggregates and stipple dots', () {
      final poly = <Offset>[
        const Offset(0, 0),
        const Offset(1.0, 0),
        const Offset(1.0, 1.0),
        const Offset(0, 1.0),
      ];

      final result = HatchGeometryEngine.generate(
        polygon: poly,
        pattern: HatchPattern.concrete,
      );

      expect(result.points.isNotEmpty || result.triangles.isNotEmpty, isTrue);
    });
  });

  group('5. Grid Lines va Level Heads (Arxitektura standarti)', () {
    test('draws architectural grid head and level datum head on Canvas without error', () {
      final recorder = PictureRecorder();
      final canvas = Canvas(recorder);

      // Draw Grid Line and Bubble
      ArchitecturalDatumRenderer.drawGridLine(
        canvas: canvas,
        start: const Offset(50, 10),
        end: const Offset(50, 400),
        color: const Color(0xFF64748B),
      );

      ArchitecturalDatumRenderer.drawGridHead(
        canvas: canvas,
        center: const Offset(50, 10),
        label: 'A',
        strokeColor: const Color(0xFF334155),
        textColor: const Color(0xFF0F172A),
      );

      // Draw Level Benchmark Datum
      ArchitecturalDatumRenderer.drawLevelHead(
        canvas: canvas,
        origin: const Offset(100, 200),
        levelName: 'Level 01',
        elevationMeters: 3.0,
        color: const Color(0xFF1D4ED8),
        textColor: const Color(0xFF0F172A),
      );

      final picture = recorder.endRecording();
      expect(picture, isNotNull);
    });
  });
}
