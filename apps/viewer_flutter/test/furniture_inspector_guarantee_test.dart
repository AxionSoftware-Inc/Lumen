import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/features/authoring/application/authoring_command_service.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_models.dart';
import 'package:viewer_flutter/src/core/domain/elements/bim_element_kind_catalog.dart';
import 'package:viewer_flutter/src/core/domain/units/project_unit_settings.dart';
import 'package:viewer_flutter/src/features/elements/domain/bim_element_module.dart';
import 'package:viewer_flutter/src/features/elements/presentation/bim_element_inspector_registry.dart';
import 'package:viewer_flutter/src/features/elements/presentation/inspector_controller.dart';
import 'package:viewer_flutter/src/features/elements/presentation/property_editor/property_editor.dart';
import 'package:viewer_flutter/src/features/families/application/family_command_service.dart';
import 'package:viewer_flutter/src/features/families/infrastructure/library/local_family_asset_repository.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_projection.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_types.dart';

void main() {
  group('Architectural Guarantee: Sofa and Furniture Inspector Isolation', () {
    test('BimElementInspectorRegistry routes furniture, sofa, and divan to family inspector', () {
      final registry = BimElementInspectorRegistry.standard;
      expect(registry.keyForKind('furniture'), equals(BimElementInspectorKeys.family));
      expect(registry.keyForKind('sofa'), equals(BimElementInspectorKeys.family));
      expect(registry.keyForKind('divan'), equals(BimElementInspectorKeys.family));
      expect(registry.keyForKind('couch'), equals(BimElementInspectorKeys.family));
      expect(registry.keyForKind('table'), equals(BimElementInspectorKeys.family));
      expect(registry.keyForKind('chair'), equals(BimElementInspectorKeys.family));
      expect(registry.keyForKind('proxy'), equals(BimElementInspectorKeys.family));
      expect(registry.keyForKind('wall'), equals(BimElementInspectorKeys.wall));
    });

    test('BimElementKindCatalog normalizes sofa and divan aliases to proxy kind', () {
      expect(BimElementKindCatalog.normalizeKind('sofa'), equals('proxy'));
      expect(BimElementKindCatalog.normalizeKind('divan'), equals('proxy'));
      expect(BimElementKindCatalog.normalizeKind('couch'), equals('proxy'));
      expect(BimElementKindCatalog.normalizeKind('family_instance'), equals('proxy'));
    });

    test('Viewport picking prioritizes sofa over adjacent wall in plan view', () {
      // Wall along y = 5.0 (from x = 0 to 10)
      final wall = RenderSceneObject(
        elementId: 10,
        kind: 'wall',
        levelId: 1,
        selectable: true,
        visibleByDefault: true,
        revision: 1,
        materialCategory: 'masonry',
        bounds: const RenderSceneBounds(
          min: RenderScenePoint(x: 0, y: 4.85, z: 0),
          max: RenderScenePoint(x: 10, y: 5.15, z: 3.0),
        ),
        mesh: const RenderSceneMesh(
          positions: [
            RenderScenePoint(x: 0, y: 4.85, z: 0),
            RenderScenePoint(x: 10, y: 4.85, z: 0),
            RenderScenePoint(x: 10, y: 5.15, z: 3.0),
            RenderScenePoint(x: 0, y: 5.15, z: 3.0),
          ],
          normals: [],
          indices: [0, 1, 2, 0, 2, 3],
        ),
        metadata: const {
          'start_x': 0.0,
          'start_y': 5.0,
          'end_x': 10.0,
          'end_y': 5.0,
          'thickness_meters': 0.30,
        },
      );

      // Sofa placed directly against the wall at x: 4.0..6.2, y: 4.0..4.9
      final sofa = RenderSceneObject(
        elementId: 20,
        kind: 'proxy',
        levelId: 1,
        selectable: true,
        visibleByDefault: true,
        revision: 1,
        materialCategory: 'furniture',
        bounds: const RenderSceneBounds(
          min: RenderScenePoint(x: 4.0, y: 4.0, z: 0.0),
          max: RenderScenePoint(x: 6.2, y: 4.9, z: 0.85),
        ),
        mesh: const RenderSceneMesh(positions: [], normals: [], indices: []),
        metadata: const {
          'family_asset_id': 'builtin-sofa-three-seat-v1',
          'family_name': 'Sofa · Three Seat',
          'family_category': 'furniture',
        },
      );

      final scene = RenderScene(
        sceneVersion: 1,
        units: 'meters',
        coordinateSystem: 'X/Y plan, Z up',
        objectCount: 2,
        vertexCount: 4,
        indexCount: 6,
        bounds: const RenderSceneBounds(
          min: RenderScenePoint(x: 0, y: 0, z: 0),
          max: RenderScenePoint(x: 10, y: 10, z: 5),
        ),
        levels: const [],
        materials: const [],
        sections: const [],
        objects: [wall, sofa],
        source: 'test',
        diagnostics: const RenderSceneDiagnostics(
          source: 'test',
          objectCount: 2,
          selectableObjectCount: 2,
          visibleObjectCount: 2,
          vertexCount: 4,
          indexCount: 6,
          triangleCount: 2,
          levelCount: 1,
          missingGeometryCount: 0,
          invalidBoundsCount: 0,
          invalidIndexCount: 0,
          kindCounts: <String, int>{},
          warnings: <String>[],
          errors: <String>[],
        ),
      );

      const size = Size(1000, 1000);
      final projection = RenderSceneProjection(
        sceneBounds: scene.bounds,
        canvasSize: size,
        projectionMode: RenderSceneProjectionMode.topDown,
        orbitProjectionStyle: RenderSceneOrbitProjectionStyle.perspective,
        planCamera: const RenderScenePlanCameraState(
          center: RenderScenePoint(x: 5, y: 5, z: 0),
          zoom: 40.0,
        ),
        camera: const RenderSceneCameraState(
          center: RenderScenePoint(x: 5, y: 5, z: 0),
          distance: 20.0,
          yawRadians: 0.0,
          pitchRadians: 0.5,
          zoomScale: 1.0,
        ),
        padding: 0.0,
      );

      // Tapping at x=5.1, y=4.5 (on the sofa, close to the wall)
      final tapScreen = projection.project(const RenderScenePoint(x: 5.1, y: 4.5, z: 0.0)).screen;

      final picked = pickObjectAt(
        scene: scene,
        size: size,
        localPosition: tapScreen,
        projectionMode: RenderSceneProjectionMode.topDown,
        orbitProjectionStyle: RenderSceneOrbitProjectionStyle.perspective,
        planCamera: const RenderScenePlanCameraState(
          center: RenderScenePoint(x: 5, y: 5, z: 0),
          zoom: 40.0,
        ),
        camera: const RenderSceneCameraState(
          center: RenderScenePoint(x: 5, y: 5, z: 0),
          distance: 20.0,
          yawRadians: 0.0,
          pitchRadians: 0.5,
          zoomScale: 1.0,
        ),
        visibleKinds: const {'wall', 'proxy'},
        padding: 0.0,
      );

      expect(picked, isNotNull);
      // Must pick the sofa, NOT the wall behind it!
      expect(picked!.elementId, equals(20));
      expect(picked.materialCategory, equals('furniture'));
    });

    testWidgets('Tapping sofa renders dedicated family properties, never wall properties',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final sofa = RenderSceneObject(
        elementId: 42,
        kind: 'proxy',
        levelId: 1,
        selectable: true,
        visibleByDefault: true,
        revision: 1,
        materialCategory: 'furniture',
        bounds: const RenderSceneBounds(
          min: RenderScenePoint(x: 2.0, y: 3.0, z: 0.0),
          max: RenderScenePoint(x: 4.2, y: 3.9, z: 0.85),
        ),
        mesh: const RenderSceneMesh(positions: [], normals: [], indices: []),
        metadata: const {
          'family_asset_id': 'builtin-sofa-three-seat-v1',
          'family_name': 'Sofa · Three Seat',
          'family_type_name': 'Three Seat 2200 × 900 × 850',
          'family_category': 'furniture',
        },
      );

      final scene = RenderScene(
        sceneVersion: 1,
        units: 'meters',
        coordinateSystem: 'X/Y plan, Z up',
        objectCount: 1,
        vertexCount: 0,
        indexCount: 0,
        bounds: sofa.bounds,
        levels: const [
          RenderSceneLevel(
            levelId: 1,
            name: 'Birinchi qavat',
            elevationMeters: 0.0,
            defaultWallHeightMeters: 3.0,
          ),
        ],
        materials: const [],
        sections: const [],
        objects: [sofa],
        source: 'test',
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
      );

      final familyRepo = LocalFamilyAssetRepository();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: PropertyEditor(
                scene: scene,
                target: InspectorTarget.object(sofa),
                commands: AuthoringCommandService(
                  ports: () => null,
                  creationGateway: () => null,
                  engineEnabled: () => false,
                ),
                familyCommands: FamilyCommandService(
                  gateway: () => null,
                  engineEnabled: () => false,
                ),
                familyAssets: familyRepo,
                onApplied: (result, summary) async {},
                onClearSelection: () {},
                units: const ProjectUnitSettings.defaults(),
                viewRangeMeters: 2.0,
                onViewRangeChanged: (val) async {},
                showPlanViewRange: false,
                activePlanLevel: null,
              ),
            ),
          ),
        ),
      );

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // 1. Verify Sofa identity and furniture category
      expect(find.text('Sofa · Three Seat'), findsNothing);
      expect(find.text('Three Seat 2200 × 900 × 850'), findsOneWidget);
      expect(find.text('Furniture'), findsNothing);
      expect(find.text('Birinchi qavat'), findsOneWidget);

      // 2. Verify Sofa dimensions
      expect(find.text("GEOMETRIYA VA O'LCHAMLAR"), findsNothing);
      expect(find.text('2.20 m'), findsOneWidget); // Width (4.2 - 2.0)
      expect(find.text('0.90 m'), findsOneWidget); // Depth (3.9 - 3.0)
      expect(find.text('0.85 m'), findsOneWidget); // Height

      // 3. Verify IFC entity
      expect(find.text('IfcFurnishingElement'), findsNothing);
      expect(find.textContaining('#42'), findsNothing);

      // 4. GUARANTEE: Zero wall parameters must appear anywhere in the sofa inspector!
      expect(find.text('Wall properties'), findsNothing);
      expect(find.text('Wall Type'), findsNothing);
      expect(find.text('Base Constraint'), findsNothing);
      expect(find.text('Top Constraint'), findsNothing);
      expect(find.text('Wall type'), findsNothing);
      expect(find.text('Layer assembly'), findsNothing);
      expect(find.text("Devor qatlamlari"), findsNothing);
    });
  });
}
