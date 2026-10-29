import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/plugins/architectural_style_renderer/architectural_style_plugin.dart';

void main() {
  group('Architectural Style Options & Modes', () {
    test('default options initializes to Clay mode', () {
      const options = ArchitecturalStyleOptions();
      expect(options.mode, ArchitecturalRenderMode.clay);
      expect(options.clayTone, ClayTone.warmPlaster);
      expect(options.showEdges, isTrue);
      expect(options.edgeWidth, 1.25);
    });

    test('presets have distinct expected configurations', () {
      final clay = ArchitecturalStyleOptions.clayPreset;
      final hiddenLine = ArchitecturalStyleOptions.hiddenLinePreset;
      final shaded = ArchitecturalStyleOptions.shadedEdgesPreset;

      expect(clay.mode, ArchitecturalRenderMode.clay);
      expect(hiddenLine.mode, ArchitecturalRenderMode.hiddenLine);
      expect(shaded.mode, ArchitecturalRenderMode.shadedWithEdges);

      expect(hiddenLine.paperColor, const Color(0xFFFAFAFA));
      expect(hiddenLine.inkEdgeColor, const Color(0xFF0F172A));
    });

    test('light vector is normalized', () {
      const options = ArchitecturalStyleOptions(
        lightAzimuthDegrees: 45,
        lightElevationDegrees: 60,
      );
      final vec = options.normalizedLightVector;
      expect(vec.length, 3);
      final len = math.sqrt(vec[0] * vec[0] + vec[1] * vec[1] + vec[2] * vec[2]);
      expect(len, closeTo(1.0, 0.001));
    });
  });

  group('Architectural Shader Engine', () {
    const shader = ArchitecturalShaderEngine();

    test('clay mode produces smooth plaster shading based on normal', () {
      const options = ArchitecturalStyleOptions(
        mode: ArchitecturalRenderMode.clay,
        clayTone: ClayTone.warmPlaster,
      );

      // Upward facing normal (lit by top/azimuth light)
      final topColor = shader.shadeFace(
        normal: const StyleVector3D(0, 0, 1),
        originalColor: Colors.blue,
        options: options,
      );

      // Downward facing normal (in shadow)
      final bottomColor = shader.shadeFace(
        normal: const StyleVector3D(0, 0, -1),
        originalColor: Colors.blue,
        options: options,
      );

      expect(topColor.a, 1.0);
      expect(bottomColor.a, 1.0);
      // Top face should be brighter than bottom face in clay mode
      expect(topColor.r, greaterThan(bottomColor.r));
      expect(topColor.g, greaterThan(bottomColor.g));
    });

    test('hidden line mode produces clean uniform drafting paper tone', () {
      const options = ArchitecturalStyleOptions(
        mode: ArchitecturalRenderMode.hiddenLine,
        paperColor: Color(0xFFFFFFFF),
      );

      final color = shader.shadeFace(
        normal: const StyleVector3D(0, 1, 0),
        originalColor: Colors.red, // Original red should be overridden by paper
        options: options,
      );

      expect(color.r, greaterThanOrEqualTo(0.95));
      expect(color.g, greaterThanOrEqualTo(0.95));
      expect(color.b, greaterThanOrEqualTo(0.95));
    });

    test('shaded with edges mode preserves original material tint', () {
      const options = ArchitecturalStyleOptions(
        mode: ArchitecturalRenderMode.shadedWithEdges,
      );

      final originalRed = const Color(0xFFE53E3E);
      final shaded = shader.shadeFace(
        normal: const StyleVector3D(0, 0, 1),
        originalColor: originalRed,
        options: options,
      );

      // Red channel should dominate because original is red
      expect(shaded.r, greaterThan(shaded.g));
      expect(shaded.r, greaterThan(shaded.b));
    });

    test('edge strokes have higher width for boundaries', () {
      const options = ArchitecturalStyleOptions(edgeWidth: 1.5);
      const boundaryEdge = StylizedEdge3D(
        start: StyleVector3D(0, 0, 0),
        end: StyleVector3D(1, 0, 0),
        isBoundary: true,
      );
      const creaseEdge = StylizedEdge3D(
        start: StyleVector3D(0, 0, 0),
        end: StyleVector3D(1, 0, 0),
        isBoundary: false,
        dihedralAngleDegrees: 90.0,
      );

      final bStroke = shader.resolveEdgeStroke(
        edge: boundaryEdge,
        options: options,
      );
      final cStroke = shader.resolveEdgeStroke(
        edge: creaseEdge,
        options: options,
      );

      expect(bStroke.width, greaterThan(cStroke.width));
    });
  });

  group('Architectural Edge Extractor', () {
    const extractor = ArchitecturalEdgeExtractor();

    test('extracts boundary edges from an isolated triangle', () {
      final positions = <double>[
        0.0, 0.0, 0.0, // v0
        1.0, 0.0, 0.0, // v1
        0.0, 1.0, 0.0, // v2
      ];
      final indices = <int>[0, 1, 2];

      final edges = extractor.extractFromFlatCoordinates(
        cacheKey: Object(),
        coordinates: positions,
        indices: indices,
      );

      // An isolated triangle has 3 boundary edges
      expect(edges.length, 3);
      expect(edges.every((e) => e.isBoundary), isTrue);
    });

    test('suppresses coplanar interior edge between two flat quads', () {
      // Two coplanar triangles forming a flat square (z=0)
      final positions = <double>[
        0.0, 0.0, 0.0, // v0
        1.0, 0.0, 0.0, // v1
        1.0, 1.0, 0.0, // v2
        0.0, 1.0, 0.0, // v3
      ];
      // T1: 0, 1, 2. T2: 0, 2, 3. Shared edge is (0, 2)
      final indices = <int>[0, 1, 2, 0, 2, 3];

      final edges = extractor.extractFromFlatCoordinates(
        cacheKey: Object(),
        coordinates: positions,
        indices: indices,
        creaseAngleDegrees: 30.0,
      );

      // Should only extract the 4 outer boundary edges, NOT the diagonal (0, 2)
      expect(edges.length, 4);
      expect(edges.every((e) => e.isBoundary), isTrue);
    });

    test('detects 90-degree crease edge between perpendicular walls', () {
      // Two perpendicular triangles (one on xy plane, one on yz plane)
      final positions = <double>[
        0.0, 0.0, 0.0, // v0
        1.0, 0.0, 0.0, // v1
        0.0, 1.0, 0.0, // v2 (xy triangle: normal is +z)
        0.0, 0.0, 1.0, // v3 (yz triangle: 0, 2, 3, normal is +x)
      ];
      final indices = <int>[0, 1, 2, 0, 2, 3];

      final edges = extractor.extractFromFlatCoordinates(
        cacheKey: Object(),
        coordinates: positions,
        indices: indices,
        creaseAngleDegrees: 30.0,
      );

      // 4 boundary edges + 1 crease edge (the shared 90 deg corner 0-2) = 5 edges
      expect(edges.length, 5);
      final creaseEdges = edges.where((e) => !e.isBoundary).toList();
      expect(creaseEdges.length, 1);
      expect(creaseEdges.first.dihedralAngleDegrees, closeTo(90.0, 0.5));
    });
  });

  group('Architectural Style Controller', () {
    test('notifies listeners when mode changes', () {
      final controller = ArchitecturalStyleController();
      var notificationCount = 0;
      controller.addListener(() => notificationCount++);

      controller.setMode(ArchitecturalRenderMode.hiddenLine);
      expect(controller.mode, ArchitecturalRenderMode.hiddenLine);
      expect(notificationCount, 1);

      controller.setClayTone(ClayTone.graphite);
      expect(controller.clayTone, ClayTone.graphite);
      expect(notificationCount, 2);

      controller.setEnabled(false);
      expect(controller.isEnabled, isFalse);
      expect(notificationCount, 3);
    });

    test('cycleNextMode iterates through all modes', () {
      final controller = ArchitecturalStyleController();
      expect(controller.mode, ArchitecturalRenderMode.clay);

      controller.cycleNextMode();
      expect(controller.mode, ArchitecturalRenderMode.hiddenLine);

      controller.cycleNextMode();
      expect(controller.mode, ArchitecturalRenderMode.shadedWithEdges);

      controller.cycleNextMode();
      expect(controller.mode, ArchitecturalRenderMode.clay);
    });
  });

  group('Architectural Render Inspector Card & Deck Controls', () {
    testWidgets('renders inspector card and toggles options', (tester) async {
      final controller = ArchitecturalStyleController(isEnabled: true);
      var eyeHeightClicked = false;
      var focusClicked = false;
      var snapshotClicked = false;

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(splashFactory: InkRipple.splashFactory),
          home: Scaffold(
            body: SingleChildScrollView(
              child: ArchitecturalRenderInspectorCard(
                controller: controller,
                onApplyHumanEyeHeight: () => eyeHeightClicked = true,
                onFocusModel: () => focusClicked = true,
                onCaptureSnapshot: () => snapshotClicked = true,
              ),
            ),
          ),
        ),
      );

      expect(find.text('Arxitektura Renderi'), findsOneWidget);
      expect(find.text('Clay'), findsOneWidget);
      expect(find.text('Chizma'), findsOneWidget);
      expect(find.text('Shaded'), findsOneWidget);

      // Tap Chizma mode
      await tester.tap(find.text('Chizma'));
      await tester.pumpAndSettle();
      expect(controller.mode, ArchitecturalRenderMode.hiddenLine);

      // Tap Inson ko'zi button
      await tester.tap(find.text('Inson ko‘zi (1.65m)'));
      expect(eyeHeightClicked, isTrue);

      // Tap Markazga qaratish
      await tester.tap(find.text('Markazga qaratish'));
      expect(focusClicked, isTrue);

      // Tap Snapshot saqlash
      await tester.tap(find.text('Snapshot saqlash'));
      expect(snapshotClicked, isTrue);
    });
  });
}
