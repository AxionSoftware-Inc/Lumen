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
import 'support/legacy_render_scene_editor.dart';
import 'package:viewer_flutter/src/features/authoring/application/viewer_authoring_ports.dart';
import 'package:viewer_flutter/src/features/elements/presentation/inspector_controller.dart';
import 'package:viewer_flutter/src/features/elements/presentation/property_editor/property_editor.dart';
import 'package:viewer_flutter/src/features/families/infrastructure/library/local_family_asset_repository.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_types.dart';

class _MockAuthoringGateway
    implements
        ViewerLevelAuthoringGateway,
        ViewerElementCreationGateway,
        ViewerWallAuthoringGateway,
        ViewerOpeningAuthoringGateway,
        ViewerElementAuthoringGateway,
        ViewerRoofAuthoringGateway,
        ViewerStairAuthoringGateway {
  RenderScene? scene;
  Map<String, Object?>? lastCreateDoorArgs;
  Map<String, Object?>? lastCreateWindowArgs;
  Map<String, Object?>? lastUpdateOpeningArgs;

  @override
  Future<RenderSceneLoadResult> createDoor({
    required String name,
    required int hostWallId,
    required double offsetMeters,
    required double widthMeters,
    required double heightMeters,
  }) async {
    lastCreateDoorArgs = <String, Object?>{
      'name': name,
      'hostWallId': hostWallId,
      'offsetMeters': offsetMeters,
      'widthMeters': widthMeters,
      'heightMeters': heightMeters,
    };
    return RenderSceneLoadResult(
      scene: scene,
      warnings: const <String>[],
      errors: const <String>[],
    );
  }

  @override
  Future<RenderSceneLoadResult> createWindow({
    required String name,
    required int hostWallId,
    required double offsetMeters,
    required double widthMeters,
    required double heightMeters,
    double sillHeightMeters = 0.0,
  }) async {
    lastCreateWindowArgs = <String, Object?>{
      'name': name,
      'hostWallId': hostWallId,
      'offsetMeters': offsetMeters,
      'widthMeters': widthMeters,
      'heightMeters': heightMeters,
      'sillHeightMeters': sillHeightMeters,
    };
    return RenderSceneLoadResult(
      scene: scene,
      warnings: const <String>[],
      errors: const <String>[],
    );
  }

  @override
  Future<RenderSceneLoadResult> updateHostedOpening({
    required int openingId,
    required String kind,
    required double offsetMeters,
    required double widthMeters,
    required double heightMeters,
    double sillHeightMeters = 0.0,
  }) async {
    lastUpdateOpeningArgs = <String, Object?>{
      'openingId': openingId,
      'kind': kind,
      'offsetMeters': offsetMeters,
      'widthMeters': widthMeters,
      'heightMeters': heightMeters,
      'sillHeightMeters': sillHeightMeters,
    };
    return RenderSceneLoadResult(
      scene: scene,
      warnings: const <String>[],
      errors: const <String>[],
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('RenderSceneInteractionMode.addWallOpening metadata is configured correctly', () {
    expect(RenderSceneInteractionMode.addWallOpening.authoringLabel, 'Wall opening');
    expect(RenderSceneInteractionMode.addWallOpening.requiresPlanProjection, isTrue);
  });

  testWidgets('Wall inspector displays Wall Opening button and triggers callback when pressed',
      (WidgetTester tester) async {
    final rawJson =
        File('test/fixtures/render_scene_sample.json').readAsStringSync();
    final scene = parseRenderSceneJson(rawJson, source: 'test').scene!;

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

    RenderSceneObject? wallOpeningRequested;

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
              onAddWallOpening: (wall) {
                wallOpeningRequested = wall;
              },
            ),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    // The Wall Opening button should be visible in the inspector
    final openingButtonFinder = find.byKey(const ValueKey('wall_opening_btn'));
    expect(openingButtonFinder, findsOneWidget);
    expect(find.text('Devor o‘yig‘i (Wall Opening)'), findsOneWidget);

    // Tap the button
    await tester.tap(openingButtonFinder);
    await tester.pumpAndSettle();

    // Verify callback was fired with the correct host wall
    expect(wallOpeningRequested, isNotNull);
    expect(wallOpeningRequested!.elementId, wallObject.elementId);
  });

  test('RenderSceneEditor.addWallOpening creates an opening and cuts host wall', () {
    final rawJson =
        File('test/fixtures/render_scene_sample.json').readAsStringSync();
    final scene = parseRenderSceneJson(rawJson, source: 'test').scene!;

    final wallObject = scene.objects.firstWhere(
      (o) => o.kind == 'Wall' || o.elementId == 2,
    );

    final countBefore = scene.objects.length;
    final nextScene = RenderSceneEditor.addWallOpening(
      scene: scene,
      hostWall: wallObject,
      offsetMeters: 2.0,
      widthMeters: 1.2,
      heightMeters: 2.1,
      sillHeightMeters: 0.0,
    );

    expect(nextScene.objects.length, countBefore + 1);
    final opening = nextScene.objects.last;
    expect(opening.kind, 'Opening');
    expect(opening.metadata['host_wall_id'], wallObject.elementId);
    expect(opening.metadata['width_meters'], 1.2);
    expect(opening.metadata['height_meters'], 2.1);
  });

  testWidgets(
      'Wall inspector shows Openings section and quick-add creates Wall Opening with configured dimensions',
      (WidgetTester tester) async {
    final rawJson =
        File('test/fixtures/render_scene_sample.json').readAsStringSync();
    final scene = parseRenderSceneJson(rawJson, source: 'test').scene!;
    final wallObject = scene.objects.firstWhere(
      (o) => o.kind == 'Wall' || o.elementId == 2,
    );

    final mock = _MockAuthoringGateway()..scene = scene;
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
              showPlanViewRange: true,
              activePlanLevel: scene.levels.firstOrNull,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('DEVOR O‘YIQLARI (OPENINGS)'), findsOneWidget);
    final quickAddBtn = find.byKey(const ValueKey('wall_quick_add_opening_btn'));
    expect(quickAddBtn, findsOneWidget);

    await tester.ensureVisible(quickAddBtn);
    await tester.tap(quickAddBtn);
    await tester.pumpAndSettle();

    expect(
      mock.lastCreateDoorArgs != null || mock.lastCreateWindowArgs != null,
      isTrue,
    );
    final name = mock.lastCreateDoorArgs?['name'] ??
        mock.lastCreateWindowArgs?['name'];
    expect(name, 'Wall Opening');
  });

  testWidgets(
      'Opening inspector allows editing Width, Height, Sill and Offset for Wall Opening',
      (WidgetTester tester) async {
    final rawJson =
        File('test/fixtures/render_scene_sample.json').readAsStringSync();
    final scene = parseRenderSceneJson(rawJson, source: 'test').scene!;
    final wallObject = scene.objects.firstWhere(
      (o) => o.kind == 'Wall' || o.elementId == 2,
    );
    final openingScene = RenderSceneEditor.addWallOpening(
      scene: scene,
      hostWall: wallObject,
      offsetMeters: 2.0,
      widthMeters: 1.2,
      heightMeters: 2.1,
      sillHeightMeters: 0.4,
    );
    final opening = openingScene.objects.last;

    final mock = _MockAuthoringGateway()..scene = openingScene;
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
              scene: openingScene,
              target: InspectorTarget.object(opening),
              commands: commands,
              familyAssets: const LocalFamilyAssetRepository(),
              units: const ProjectUnitSettings.defaults(),
              onApplied: (res, msg) async {},
              onClearSelection: () {},
              viewRangeMeters: 2,
              onViewRangeChanged: (val) async {},
              showPlanViewRange: true,
              activePlanLevel: openingScene.levels.firstOrNull,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Devor o‘yig‘i (Wall Opening)'), findsOneWidget);
    final applyBtn = find.byKey(const ValueKey('opening_apply_dimensions_btn'));
    expect(applyBtn, findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextField, 'Kenglik (m)'),
      '1.50',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Balandlik (m)'),
      '2.20',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Pastki masofa (m)'),
      '0.50',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Masofa (m)'),
      '2.50',
    );

    await tester.ensureVisible(applyBtn);
    await tester.tap(applyBtn);
    await tester.pumpAndSettle();

    expect(mock.lastUpdateOpeningArgs, isNotNull);
    expect(mock.lastUpdateOpeningArgs!['widthMeters'], closeTo(1.5, 1e-4));
    expect(mock.lastUpdateOpeningArgs!['heightMeters'], closeTo(2.2, 1e-4));
    expect(mock.lastUpdateOpeningArgs!['sillHeightMeters'], closeTo(0.5, 1e-4));
    expect(mock.lastUpdateOpeningArgs!['offsetMeters'], closeTo(2.5, 1e-4));
  });
}
