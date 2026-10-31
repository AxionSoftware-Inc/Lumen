import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/core/application/engine/viewer_level_authoring_gateway.dart';
import 'package:viewer_flutter/src/core/application/engine/viewer_element_creation_gateway.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_models.dart';
import 'package:viewer_flutter/src/core/domain/units/project_unit_settings.dart';
import 'package:viewer_flutter/src/features/authoring/application/authoring_command_service.dart';
import 'package:viewer_flutter/src/features/authoring/application/viewer_authoring_ports.dart';
import 'package:viewer_flutter/src/features/authoring/presentation/levels/level_management.dart';
import 'package:viewer_flutter/src/core/application/engine/viewer_element_authoring_gateway.dart';
import 'package:viewer_flutter/src/core/application/engine/viewer_opening_authoring_gateway.dart';
import 'package:viewer_flutter/src/core/application/engine/viewer_roof_authoring_gateway.dart';
import 'package:viewer_flutter/src/core/application/engine/viewer_stair_authoring_gateway.dart';
import 'package:viewer_flutter/src/core/application/engine/viewer_wall_authoring_gateway.dart';
import 'package:viewer_flutter/src/features/families/infrastructure/library/local_family_asset_repository.dart';
import 'package:viewer_flutter/src/features/elements/presentation/inspector_controller.dart';
import 'package:viewer_flutter/src/features/elements/presentation/property_editor/property_editor.dart';

class _MockLevelGateway
    implements
        ViewerLevelAuthoringGateway,
        ViewerElementCreationGateway,
        ViewerWallAuthoringGateway,
        ViewerOpeningAuthoringGateway,
        ViewerElementAuthoringGateway,
        ViewerRoofAuthoringGateway,
        ViewerStairAuthoringGateway {
  final List<String> callLog = <String>[];
  late RenderScene currentScene;

  _MockLevelGateway(this.currentScene);

  @override
  Future<RenderSceneLoadResult> createLevel({
    required String name,
    required double elevationMeters,
    required double defaultWallHeightMeters,
  }) async {
    callLog.add('createLevel($name, $elevationMeters, $defaultWallHeightMeters)');
    final newId = currentScene.levels.length + 1;
    final newLevel = RenderSceneLevel(
      levelId: newId,
      name: name,
      elevationMeters: elevationMeters,
      defaultWallHeightMeters: defaultWallHeightMeters,
    );
    currentScene = currentScene.copyWith(
      levels: <RenderSceneLevel>[...currentScene.levels, newLevel],
    );
    return RenderSceneLoadResult(scene: currentScene, warnings: const <String>[], errors: const <String>[]);
  }

  @override
  Future<RenderSceneLoadResult> updateLevel({
    required int levelId,
    String? name,
    double? elevationMeters,
    double? defaultWallHeightMeters,
  }) async {
    callLog.add('updateLevel($levelId, $name, $elevationMeters)');
    final updated = currentScene.levels.map((l) {
      if (l.levelId != levelId) return l;
      return RenderSceneLevel(
        levelId: levelId,
        name: name ?? l.name,
        elevationMeters: elevationMeters ?? l.elevationMeters,
        defaultWallHeightMeters: defaultWallHeightMeters ?? l.defaultWallHeightMeters,
      );
    }).toList();
    currentScene = currentScene.copyWith(levels: updated);
    return RenderSceneLoadResult(scene: currentScene, warnings: const <String>[], errors: const <String>[]);
  }

  @override
  Future<RenderSceneLoadResult> moveLevelElevation({
    required int levelId,
    required double elevationMeters,
  }) async {
    callLog.add('moveLevelElevation($levelId, $elevationMeters)');
    final updated = currentScene.levels.map((l) {
      if (l.levelId != levelId) return l;
      return RenderSceneLevel(
        levelId: levelId,
        name: l.name,
        elevationMeters: elevationMeters,
        defaultWallHeightMeters: l.defaultWallHeightMeters,
      );
    }).toList();
    currentScene = currentScene.copyWith(levels: updated);
    return RenderSceneLoadResult(scene: currentScene, warnings: const <String>[], errors: const <String>[]);
  }

  @override
  Future<RenderSceneLoadResult> copyLevelElements({
    required int sourceLevelId,
    required List<int> targetLevelIds,
  }) async {
    callLog.add('copyLevelElements($sourceLevelId -> $targetLevelIds)');
    return RenderSceneLoadResult(scene: currentScene, warnings: const <String>[], errors: const <String>[]);
  }

  @override
  Future<RenderSceneLoadResult> copyElementsToLevels({
    required List<int> elementIds,
    required List<int> targetLevelIds,
  }) async {
    callLog.add('copyElementsToLevels($elementIds -> $targetLevelIds)');
    return RenderSceneLoadResult(scene: currentScene, warnings: const <String>[], errors: const <String>[]);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

RenderScene _buildTestScene() {
  const l1 = RenderSceneLevel(
    levelId: 1,
    name: '1-qavat',
    elevationMeters: 0.0,
    defaultWallHeightMeters: 3.3,
  );
  const l2 = RenderSceneLevel(
    levelId: 2,
    name: '2-qavat',
    elevationMeters: 3.3,
    defaultWallHeightMeters: 3.3,
  );
  const l3 = RenderSceneLevel(
    levelId: 3,
    name: '3-qavat',
    elevationMeters: 6.6,
    defaultWallHeightMeters: 3.0,
  );

  final base = parseRenderSceneJson(
    File('test/fixtures/render_scene_sample.json').readAsStringSync(),
    source: 'level test',
  ).scene!;
  return base.copyWith(levels: const <RenderSceneLevel>[l1, l2, l3]);
}

void main() {
  group('LevelQuickActions logic', () {
    test('sortAscending and sortDescending correctly sort levels', () {
      final scene = _buildTestScene();
      final asc = LevelQuickActions.sortAscending(scene.levels);
      expect(asc.map((l) => l.elevationMeters).toList(), <double>[0.0, 3.3, 6.6]);

      final desc = LevelQuickActions.sortDescending(scene.levels);
      expect(desc.map((l) => l.elevationMeters).toList(), <double>[6.6, 3.3, 0.0]);
    });

    test('getStoreyHeight calculates correct floor-to-floor distance', () {
      final scene = _buildTestScene();
      final l1 = scene.levelById(1)!;
      final l2 = scene.levelById(2)!;
      final l3 = scene.levelById(3)!;

      // 1-qavat: distance to 2-qavat is 3.3m
      expect(LevelQuickActions.getStoreyHeight(l1, scene.levels), closeTo(3.3, 1e-4));
      // 2-qavat: distance to 3-qavat is 3.3m
      expect(LevelQuickActions.getStoreyHeight(l2, scene.levels), closeTo(3.3, 1e-4));
      // 3-qavat: topmost level falls back to defaultWallHeight (3.0m)
      expect(LevelQuickActions.getStoreyHeight(l3, scene.levels), closeTo(3.0, 1e-4));
    });

    test('duplicateLevelWithContents creates upper level and copies elements in 1 click', () async {
      final scene = _buildTestScene();
      final mock = _MockLevelGateway(scene);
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

      final result = await LevelQuickActions.duplicateLevelWithContents(
        scene: scene,
        sourceLevelId: 2,
        authoringCommands: commands,
        newName: 'Yangi 3-qavat',
      );

      expect(result, isNotNull);
      expect(result!.scene, isNotNull);
      expect(mock.callLog, contains('createLevel(Yangi 3-qavat, 6.6, 3.3)'));
      expect(mock.callLog, contains('copyLevelElements(2 -> [4])'));
    });

    test('updateLevelWithCascade shifts upper levels from top to bottom when shifting UP', () async {
      final scene = _buildTestScene();
      final mock = _MockLevelGateway(scene);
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

      // Shift 2-qavat from 3.3m to 3.8m (+0.5m)
      await LevelQuickActions.updateLevelWithCascade(
        scene: scene,
        levelId: 2,
        newElevation: 3.8,
        cascade: true,
        authoringCommands: commands,
      );

      // When shifting UP, 3-qavat (6.6m -> 7.1m) must shift BEFORE 2-qavat to avoid constraint inversion
      expect(mock.callLog.length, 2);
      expect(mock.callLog[0], 'moveLevelElevation(3, 7.1)');
      expect(mock.callLog[1], contains('updateLevel(2, 2-qavat, 3.8)'));
    });

    test('updateLevelWithCascade shifts target level first when shifting DOWN', () async {
      final scene = _buildTestScene();
      final mock = _MockLevelGateway(scene);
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

      // Shift 2-qavat down from 3.3m to 3.0m (-0.3m)
      await LevelQuickActions.updateLevelWithCascade(
        scene: scene,
        levelId: 2,
        newElevation: 3.0,
        cascade: true,
        authoringCommands: commands,
      );

      // When shifting DOWN, 2-qavat shifts down FIRST, then upper level 3-qavat shifts down
      expect(mock.callLog.length, 2);
      expect(mock.callLog[0], contains('updateLevel(2, 2-qavat, 3.0)'));
      expect(mock.callLog[1], 'moveLevelElevation(3, 6.3)');
    });
  });

  group('Level UI components', () {
    testWidgets('LevelManagerDialog renders level stack and options', (tester) async {
      final scene = _buildTestScene();
      final mock = _MockLevelGateway(scene);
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
            body: LevelManagerDialog(
              scene: scene,
              activeLevelId: 1,
              commands: commands,
              units: const ProjectUnitSettings.defaults(),
              onSceneUpdated: (res, msg) async {},
              onSelectActiveLevel: (id) {},
            ),
          ),
        ),
      );

      expect(find.text('Qavatlar va Sathlar Boshqaruvi'), findsOneWidget);
      expect(find.text('Loyiha qavatlari soni: 3 ta'), findsOneWidget);
      expect(find.text('1-qavat'), findsOneWidget);
      expect(find.text('2-qavat'), findsOneWidget);
      expect(find.text('3-qavat'), findsOneWidget);
      expect(find.text('Aktiv plan'), findsOneWidget);
      expect(find.text('Kaskadli siljitish (Auto Cascade)'), findsOneWidget);
      expect(find.text('Qavat qo\'shish'), findsOneWidget);
    });

    testWidgets('PropertyEditor shows enhanced level properties with cascade and duplicate', (tester) async {
      final scene = _buildTestScene();
      final mock = _MockLevelGateway(scene);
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

      final level2 = scene.levelById(2)!;
      final target = InspectorTarget.level(level2);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: PropertyEditor(
                scene: scene,
                target: target,
                commands: commands,
                familyAssets: const LocalFamilyAssetRepository(),
                units: const ProjectUnitSettings.defaults(),
                onApplied: (res, msg) async {},
                onClearSelection: () {},
                viewRangeMeters: 2,
                onViewRangeChanged: (value) async {},
                showPlanViewRange: false,
                activePlanLevel: level2,
              ),
            ),
          ),
        ),
      );

      expect(find.text('2-qavat'), findsWidgets);
      expect(find.text('Qavat oralig\'i (Storey height)'), findsOneWidget);
      expect(find.text('Kaskadli siljitish (Cascade)'), findsOneWidget);
      expect(find.text('Dublikat'), findsOneWidget);
      expect(find.text('+ Qavat'), findsOneWidget);
    });
  });
}
