import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/core/application/engine/viewer_element_authoring_gateway.dart';
import 'package:viewer_flutter/src/core/application/engine/viewer_element_creation_gateway.dart';
import 'package:viewer_flutter/src/core/application/engine/viewer_level_authoring_gateway.dart';
import 'package:viewer_flutter/src/core/application/engine/viewer_opening_authoring_gateway.dart';
import 'package:viewer_flutter/src/core/application/engine/viewer_roof_authoring_gateway.dart';
import 'package:viewer_flutter/src/core/application/engine/viewer_stair_authoring_gateway.dart';
import 'package:viewer_flutter/src/core/application/engine/viewer_wall_authoring_gateway.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_models.dart';
import 'package:viewer_flutter/src/core/domain/units/project_unit_settings.dart';
import 'package:viewer_flutter/src/features/authoring/application/authoring_command_service.dart';
import 'package:viewer_flutter/src/features/authoring/application/viewer_authoring_ports.dart';
import 'package:viewer_flutter/src/features/elements/presentation/inspector_controller.dart';
import 'package:viewer_flutter/src/features/elements/presentation/property_editor/property_editor.dart';
import 'package:viewer_flutter/src/features/families/infrastructure/library/local_family_asset_repository.dart';
import 'package:viewer_flutter/src/plugins/wall_assembly_layer_editor/wall_assembly_layer_plugin.dart';

class _MockAuthoringGateway
    implements
        ViewerLevelAuthoringGateway,
        ViewerElementCreationGateway,
        ViewerWallAuthoringGateway,
        ViewerOpeningAuthoringGateway,
        ViewerElementAuthoringGateway,
        ViewerRoofAuthoringGateway,
        ViewerStairAuthoringGateway {
  String? lastCommand;
  Map<String, dynamic>? lastArgs;

  RenderScene? scene;

  @override
  Future<RenderSceneLoadResult> setWallLevelConstraints({
    required int wallId,
    required int baseLevelId,
    int topLevelId = 0,
    double baseOffsetMeters = 0.0,
    double topOffsetMeters = 0.0,
    int heightMode = 0,
  }) async {
    lastCommand = 'setWallLevelConstraints';
    lastArgs = {
      'wallId': wallId,
      'baseLevelId': baseLevelId,
      'topLevelId': topLevelId,
      'baseOffsetMeters': baseOffsetMeters,
      'topOffsetMeters': topOffsetMeters,
      'heightMode': heightMode,
    };
    return RenderSceneLoadResult(scene: scene, warnings: const [], errors: const []);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('WallInspector renders collapsible sections, offsets, and hybrid overlay button',
      (WidgetTester tester) async {
    final rawJson = File('test/fixtures/render_scene_sample.json').readAsStringSync();
    final scene = parseRenderSceneJson(rawJson, source: 'test').scene!;

    // Find wall object
    final wallObject = scene.objects.firstWhere(
      (o) => o.kind == 'Wall' || o.elementId == 2,
    );

    final mock = _MockAuthoringGateway();
    mock.scene = scene;
    final ports = ViewerAuthoringPorts(
      levels: mock,
      walls: mock,
      openings: mock,
      elements: mock,
      roofs: mock,
      stairs: mock,
    );
    final commands = AuthoringCommandService(
      ports: () => ports,
      creationGateway: () => mock,
      engineEnabled: () => true,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: PropertyEditor(
              scene: scene,
              target: InspectorTarget.object(wallObject),
              commands: commands,
              familyAssets: const LocalFamilyAssetRepository(),
              units: const ProjectUnitSettings.defaults(),
              onApplied: (res, msg) async {},
              onClearSelection: () {},
              viewRangeMeters: 2,
              onViewRangeChanged: (val) async {},
              showPlanViewRange: false,
              activePlanLevel: scene.levels.firstOrNull,
            ),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    // Verify Collapsible Section headers: Level constraints preserved, others removed
    expect(find.text('QAVAT VA CHEGARALAR'), findsOneWidget);
    expect(find.text('GEOMETRIYA VA BIRLASHMALAR'), findsNothing);
    expect(find.text('KONSTRUKSIYA VA QATLAMLAR'), findsNothing);
    expect(find.text('BIM / IFC STANDART'), findsNothing);

    // Verify Base Offset label exists
    expect(find.text('Pastki chekinish (Base offset, m)'), findsOneWidget);

    // Verify removed buttons do not exist
    expect(find.byKey(const ValueKey('open_wall_layer_editor_btn')), findsNothing);
    expect(find.byKey(const ValueKey('open_material_manager_btn')), findsNothing);

    // Toggle Top Constraint switch to show Top Offset
    final switchFinder = find.byType(Switch).first;
    await tester.ensureVisible(switchFinder);
    await tester.tap(switchFinder);
    await tester.pumpAndSettle();

    expect(find.text('Yuqori chekinish (Top offset, m)'), findsOneWidget);
  });

  testWidgets('Door selection displays OpeningInspector and does NOT show wall layers or wall offsets',
      (WidgetTester tester) async {
    final rawJson =
        File('test/fixtures/render_scene_sample.json').readAsStringSync();
    final scene = parseRenderSceneJson(rawJson, source: 'test').scene!;

    final doorObject = scene.objects.firstWhere(
      (o) => o.kind == 'Door' || o.elementId == 6,
    );

    final mock = _MockAuthoringGateway();
    mock.scene = scene;
    final ports = ViewerAuthoringPorts(
      levels: mock,
      walls: mock,
      openings: mock,
      elements: mock,
      roofs: mock,
      stairs: mock,
    );
    final commands = AuthoringCommandService(
      ports: () => ports,
      creationGateway: () => mock,
      engineEnabled: () => true,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: PropertyEditor(
              scene: scene,
              target: InspectorTarget.object(doorObject),
              commands: commands,
              familyAssets: const LocalFamilyAssetRepository(),
              units: const ProjectUnitSettings.defaults(),
              onApplied: (res, msg) async {},
              onClearSelection: () {},
              viewRangeMeters: 2,
              onViewRangeChanged: (val) async {},
              showPlanViewRange: false,
              activePlanLevel: scene.levels.firstOrNull,
            ),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    // Opening Inspector elements should be present
    expect(find.text('Eshik xususiyatlari'), findsOneWidget);
    expect(find.text('JOYLASHTIRISH VA QAVAT'), findsOneWidget);
    expect(find.text('O‘LCHAMLAR VA TURLAR'), findsOneWidget);
    expect(find.text('Asosiy devor (Host)'), findsOneWidget);

    // Expand BIM / IFC section
    final ifcSectionHeader = find.text('BIM / IFC STANDART');
    await tester.ensureVisible(ifcSectionHeader);
    await tester.tap(ifcSectionHeader);
    await tester.pumpAndSettle();

    expect(find.text('IfcDoor'), findsOneWidget);

    // Wall specific items MUST NOT exist
    expect(find.text('Qatlamlar va Materiallar (To‘liq oyna)'), findsNothing);
    expect(
        find.byKey(const ValueKey('open_wall_layer_editor_btn')), findsNothing);
    expect(find.text('Pastki chekinish (Base offset, m)'), findsNothing);
    expect(find.text('Yuqori chekinish (Top offset, m)'), findsNothing);
    expect(find.text('Devor xususiyatlari'), findsNothing);
  });
}
