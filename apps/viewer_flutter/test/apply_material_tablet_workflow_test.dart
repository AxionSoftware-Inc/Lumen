import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/features/authoring/application/authoring_command_service.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_models.dart';
import 'package:viewer_flutter/src/core/domain/units/project_unit_settings.dart';
import 'package:viewer_flutter/src/features/elements/presentation/inspector_controller.dart';
import 'package:viewer_flutter/src/features/elements/presentation/property_editor/property_editor.dart';
import 'package:viewer_flutter/src/features/families/infrastructure/library/local_family_asset_repository.dart';
import 'package:viewer_flutter/src/features/viewer/domain/view/view_configuration.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_controller.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_painter.dart';
import 'package:viewer_flutter/src/plugins/bim_material_manager/bim_material_manager_plugin.dart';
import 'package:viewer_flutter/src/plugins/object_pattern_style/object_pattern_inspector_card.dart';
import 'package:viewer_flutter/src/plugins/object_pattern_style/object_pattern_style.dart';
import 'package:viewer_flutter/src/plugins/object_pattern_style/object_style_registry.dart';
import 'package:viewer_flutter/src/plugins/object_pattern_style/pattern_type.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Tablet Material Application Workflow Tests', () {
    test('BimMaterialService updates styleRegistry and synthesizes scene on fallback', () async {
      final styleRegistry = ObjectStyleRegistry();
      final materialRegistry = BimMaterialRegistry.instance;

      final service = BimMaterialService(
        commands: AuthoringCommandService(
          ports: () => null,
          creationGateway: () => null,
          engineEnabled: () => false,
        ),
        registry: materialRegistry,
        styleRegistry: styleRegistry,
      );

      const customMaterial = BimMaterialDefinition(
        id: 42,
        name: 'Oltin rang yog‘och panel',
        category: 'Yog‘och / Timber',
        color: Color(0xFFD4AF37),
        patternType: ArchitecturalPatternType.woodPlank,
        patternScale: 1.2,
      );

      const wallObj = RenderSceneObject(
        elementId: 100,
        kind: 'wall',
        levelId: 1,
        selectable: true,
        visibleByDefault: true,
        revision: 1,
        materialCategory: 'basic',
        bounds: RenderSceneBounds(
          min: RenderScenePoint(x: 0, y: 0, z: 0),
          max: RenderScenePoint(x: 5, y: 0.3, z: 3.0),
        ),
        mesh: RenderSceneMesh(positions: [], normals: [], indices: []),
      );

      final currentScene = RenderScene(
        sceneVersion: 1,
        units: 'meters',
        coordinateSystem: 'X/Y plan, Z up',
        objectCount: 1,
        vertexCount: 0,
        indexCount: 0,
        bounds: wallObj.bounds,
        levels: const [
          RenderSceneLevel(
            levelId: 1,
            name: '1-qavat',
            elevationMeters: 0.0,
            defaultWallHeightMeters: 3.0,
          ),
        ],
        materials: const [],
        sections: const [],
        objects: [wallObj],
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

      // Apply to element #100
      final result = await service.applyMaterialToElement(
        elementId: 100,
        material: customMaterial,
        currentScene: currentScene,
      );

      expect(result, isNotNull);
      expect(result.scene, isNotNull);

      // Verify synthesized scene has updated object
      final updatedObj = result.scene!.objectById(100);
      expect(updatedObj, isNotNull);
      expect(updatedObj!.materialCategory, equals('Oltin rang yog‘och panel'));
      expect(updatedObj.metadata['material_name'], equals('Oltin rang yog‘och panel'));

      // Verify that styleRegistry immediately reflects the applied material
      expect(styleRegistry.hasCustomStyle('100'), isTrue);
      final style = styleRegistry.getStyle('100');
      expect(style, isNotNull);
      expect(style!.fillColor, equals(const Color(0xFFD4AF37)));
      expect(style.patternType, equals(ArchitecturalPatternType.woodPlank));
      expect(style.scale, equals(1.2));

      // Verify material in registry
      expect(materialRegistry.getMaterial(42)?.name, equals('Oltin rang yog‘och panel'));
    });

    testWidgets('PropertyEditor Material chip opens dialog and applies material to object',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final styleRegistry = ObjectStyleRegistry();

      final wallObject = RenderSceneObject(
        elementId: 55,
        kind: 'wall',
        levelId: 1,
        selectable: true,
        visibleByDefault: true,
        revision: 1,
        materialCategory: 'basic',
        bounds: const RenderSceneBounds(
          min: RenderScenePoint(x: 0, y: 0, z: 0),
          max: RenderScenePoint(x: 5, y: 0.3, z: 3.0),
        ),
        mesh: const RenderSceneMesh(positions: [], normals: [], indices: []),
        metadata: const {
          'start_x': 0.0,
          'start_y': 0.0,
          'end_x': 5.0,
          'end_y': 0.0,
        },
      );

      final scene = RenderScene(
        sceneVersion: 1,
        units: 'meters',
        coordinateSystem: 'X/Y plan, Z up',
        objectCount: 1,
        vertexCount: 0,
        indexCount: 0,
        bounds: wallObject.bounds,
        levels: const [
          RenderSceneLevel(
            levelId: 1,
            name: '1-qavat',
            elevationMeters: 0.0,
            defaultWallHeightMeters: 3.0,
          ),
        ],
        materials: const [],
        sections: const [],
        objects: [wallObject],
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

      String? appliedMessage;
      RenderSceneLoadResult? lastResult;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: PropertyEditor(
                scene: scene,
                target: InspectorTarget.object(wallObject),
                styleRegistry: styleRegistry,
                commands: AuthoringCommandService(
                  ports: () => null,
                  creationGateway: () => null,
                  engineEnabled: () => false,
                ),
                familyAssets: LocalFamilyAssetRepository(),
                onApplied: (result, message) async {
                  lastResult = result;
                  appliedMessage = message;
                },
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

      await tester.pumpAndSettle();

      // Find Material... ActionChip in Inspector header
      final materialChip = find.text('Material...');
      expect(materialChip, findsOneWidget);

      // Tap Material... chip to open BimMaterialManagerDialog
      await tester.tap(materialChip);
      await tester.pumpAndSettle();

      // Verify dialog is open and knows the target object
      expect(find.text('BIM Materiallar Boshqaruvi va Kutubxonasi'), findsOneWidget);
      expect(find.text('Wall #55ga qo‘llash'), findsOneWidget);

      // Verify apply button is present
      final applyBtn = find.byKey(const ValueKey('apply_to_element_btn'));
      expect(applyBtn, findsOneWidget);

      // Tap Apply to Element
      await tester.tap(applyBtn);
      await tester.pumpAndSettle();

      // Verify dialog closed
      expect(find.byType(BimMaterialManagerDialog), findsNothing);

      // Verify styleRegistry has custom style applied to element 55
      expect(styleRegistry.hasCustomStyle('55'), isTrue);
      expect(appliedMessage, contains('qo‘llandi'));
      expect(lastResult?.scene?.objectById(55)?.materialCategory, isNotEmpty);
    });

    testWidgets(
        'Tapping Material section card in Inspector opens Material Editor modal overlay instead of expanding below',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final styleRegistry = ObjectStyleRegistry();

      final wallObject = RenderSceneObject(
        elementId: 77,
        kind: 'wall',
        levelId: 1,
        selectable: true,
        visibleByDefault: true,
        revision: 1,
        materialCategory: 'basic',
        bounds: const RenderSceneBounds(
          min: RenderScenePoint(x: 0, y: 0, z: 0),
          max: RenderScenePoint(x: 5, y: 0.3, z: 3.0),
        ),
        mesh: const RenderSceneMesh(positions: [], normals: [], indices: []),
        metadata: const {
          'material_name': 'Klassik g‘isht devor',
        },
      );

      final scene = RenderScene(
        sceneVersion: 1,
        units: 'meters',
        coordinateSystem: 'X/Y plan, Z up',
        objectCount: 1,
        vertexCount: 0,
        indexCount: 0,
        bounds: wallObject.bounds,
        levels: const [
          RenderSceneLevel(
            levelId: 1,
            name: '1-qavat',
            elevationMeters: 0.0,
            defaultWallHeightMeters: 3.0,
          ),
        ],
        materials: const [],
        sections: const [],
        objects: [wallObject],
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

      String? appliedMessage;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: PropertyEditor(
                scene: scene,
                target: InspectorTarget.object(wallObject),
                styleRegistry: styleRegistry,
                commands: AuthoringCommandService(
                  ports: () => null,
                  creationGateway: () => null,
                  engineEnabled: () => false,
                ),
                familyAssets: LocalFamilyAssetRepository(),
                onApplied: (result, message) async {
                  appliedMessage = message;
                },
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

      await tester.pumpAndSettle();

      // 1. Verify Material Section Card is visible in inspector
      expect(find.text('MATERIAL VA VIZUAL KO‘RINISH'), findsOneWidget);
      expect(find.text('Klassik g‘isht devor'), findsOneWidget);

      // 2. Verify ObjectPatternInspectorCard is NOT expanded inline below
      expect(find.byType(ObjectPatternInspectorCard), findsNothing);

      // 3. Tap the "Tahrirlash" button on the material card
      final editBtn = find.byKey(const ValueKey('open_material_editor_dialog_btn'));
      expect(editBtn, findsOneWidget);

      await tester.ensureVisible(editBtn);
      await tester.pumpAndSettle();
      await tester.tap(editBtn);
      await tester.pumpAndSettle();

      // 4. Verify that instead of opening downwards, it opened the Material Editor modal overlay window
      expect(find.byType(BimMaterialManagerDialog), findsOneWidget);
      expect(find.text('BIM Materiallar Boshqaruvi va Kutubxonasi'), findsOneWidget);
      expect(find.text('Wall #77ga qo‘llash'), findsOneWidget);

      // 5. Apply to element
      final applyBtn = find.byKey(const ValueKey('apply_to_element_btn'));
      await tester.tap(applyBtn);
      await tester.pumpAndSettle();

      // 6. Verify dialog closed and style applied
      expect(find.byType(BimMaterialManagerDialog), findsNothing);
      expect(styleRegistry.hasCustomStyle('77'), isTrue);
      expect(appliedMessage, contains('qo‘llandi'));

      // 7. Verify 'Moslangan' badge is now displayed on the card
      expect(find.text('Moslangan'), findsOneWidget);
    });

    test('FallbackRenderScenePainter paints custom material in both 2D plan and 3D', () {
      final styleRegistry = ObjectStyleRegistry();
      styleRegistry.setStyle(
        '55',
        const ObjectPatternStyle(
          fillColor: Color(0xFFB94A3E),
          patternType: ArchitecturalPatternType.brick,
        ),
      );

      final wallObject = RenderSceneObject(
        elementId: 55,
        kind: 'wall',
        levelId: 1,
        selectable: true,
        visibleByDefault: true,
        revision: 1,
        materialCategory: 'basic',
        bounds: const RenderSceneBounds(
          min: RenderScenePoint(x: 0, y: 0, z: 0),
          max: RenderScenePoint(x: 5, y: 0.3, z: 3.0),
        ),
        mesh: const RenderSceneMesh(
          positions: [
            RenderScenePoint(x: 0, y: 0, z: 0),
            RenderScenePoint(x: 5, y: 0, z: 0),
            RenderScenePoint(x: 5, y: 0.3, z: 0),
          ],
          normals: [],
          indices: [0, 1, 2],
        ),
        metadata: const {
          'start_x': 0.0,
          'start_y': 0.0,
          'end_x': 5.0,
          'end_y': 0.0,
          'thickness': 0.3,
        },
      );

      final scene = RenderScene(
        sceneVersion: 1,
        units: 'meters',
        coordinateSystem: 'X/Y plan, Z up',
        objectCount: 1,
        vertexCount: 3,
        indexCount: 3,
        bounds: wallObject.bounds,
        levels: const [
          RenderSceneLevel(
            levelId: 1,
            name: '1-qavat',
            elevationMeters: 0.0,
            defaultWallHeightMeters: 3.0,
          ),
        ],
        materials: const [],
        sections: const [],
        objects: [wallObject],
        source: 'test',
        diagnostics: const RenderSceneDiagnostics(
          source: 'test',
          objectCount: 1,
          selectableObjectCount: 1,
          visibleObjectCount: 1,
          vertexCount: 3,
          indexCount: 3,
          triangleCount: 1,
          levelCount: 1,
          missingGeometryCount: 0,
          invalidBoundsCount: 0,
          invalidIndexCount: 0,
          kindCounts: <String, int>{},
          warnings: <String>[],
          errors: <String>[],
        ),
      );

      // 1. Paint 2D TopDown plan view
      final controller = RenderSceneViewportController();
      final planPainter = FallbackRenderScenePainter(
        controller: controller,
        scene: scene,
        styleRegistry: styleRegistry,
        visibleKinds: const {'wall'},
        selectedElementIds: const {},
        activeElementId: null,
        selectedLevelId: 1,
        highlightedElementId: null,
        projectionMode: RenderSceneProjectionMode.topDown,
        orbitProjectionStyle: RenderSceneOrbitProjectionStyle.orthographic,
        displayStyle: RenderSceneDisplayStyle.solid,
        draftWallStart: null,
        draftWallEnd: null,
        draftOpening: null,
        draftSurface: null,
        draftWallThicknessMeters: 0.3,
        draftWallHeightMeters: 3.0,
      );

      final recorder2d = ui.PictureRecorder();
      final canvas2d = Canvas(recorder2d);
      planPainter.paint(canvas2d, const Size(800, 600));
      final picture2d = recorder2d.endRecording();
      expect(picture2d, isNotNull);
      picture2d.dispose();

      // 2. Paint 3D Isometric view
      final orbitPainter = FallbackRenderScenePainter(
        controller: controller,
        scene: scene,
        styleRegistry: styleRegistry,
        visibleKinds: const {'wall'},
        selectedElementIds: const {},
        activeElementId: null,
        selectedLevelId: null,
        highlightedElementId: null,
        projectionMode: RenderSceneProjectionMode.isometric,
        orbitProjectionStyle: RenderSceneOrbitProjectionStyle.orthographic,
        displayStyle: RenderSceneDisplayStyle.solid,
        draftWallStart: null,
        draftWallEnd: null,
        draftOpening: null,
        draftSurface: null,
        draftWallThicknessMeters: 0.3,
        draftWallHeightMeters: 3.0,
      );

      final recorder3d = ui.PictureRecorder();
      final canvas3d = Canvas(recorder3d);
      orbitPainter.paint(canvas3d, const Size(800, 600));
      final picture3d = recorder3d.endRecording();
      expect(picture3d, isNotNull);
      picture3d.dispose();
    });
  });
}
