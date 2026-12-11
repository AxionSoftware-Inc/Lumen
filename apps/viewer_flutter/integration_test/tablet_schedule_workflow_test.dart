import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_models.dart';
import 'package:viewer_flutter/src/core/domain/assemblies/wall_type_catalog.dart';
import 'package:viewer_flutter/src/features/schedules/application/schedule_table_data.dart';
import 'package:viewer_flutter/src/features/schedules/presentation/quantity_schedule_dialog.dart';
import 'package:viewer_flutter/src/platform/native_engine/ffi/tbe_ffi.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('native wall, opening and layers appear in tablet schedules',
      (tester) async {
    final repository = ViewerRepository(TbeViewerApi.load());
    addTearDown(repository.dispose);
    final initial =
        (await repository.createBlankProject(projectName: 'Schedule smoke'))
            .scene!;
    await repository.createWall(
      name: 'Schedule wall',
      levelId: initial.levels.first.levelId,
      start: const RenderScenePoint(x: 0, y: 0, z: 0),
      end: const RenderScenePoint(x: 8, y: 0, z: 0),
      thicknessMeters: 0.2,
      heightMeters: 3,
    );
    final wallId = repository.lastCreatedElementId!;
    final withWall = (await repository.currentRenderScene()).scene!;
    final materials = [
      withWall.materials.firstWhere((material) => material.name == 'Brick'),
      withWall.materials
          .firstWhere((material) => material.name == 'Gypsum Board'),
    ];
    const thicknesses = [0.20, 0.02];
    await repository.createWallTypeForWall(
      wallId: wallId,
      category: WallTypeCategory.generic,
      name: 'Schedule fixture layers',
      layers: [
        for (var i = 0; i < materials.length; i++)
          WallTypeLayerDefinition(
            materialId: materials[i].id,
            thicknessMeters: thicknesses[i],
            function: WallLayerFunction.generic,
            priority: 1,
            structural: i == 0,
            side: WallLayerSide.unspecified,
            wrapsOpenings: false,
            wrapsEnds: false,
          ),
      ],
    );
    await repository.createWindow(
      name: 'Schedule window',
      hostWallId: wallId,
      offsetMeters: 4,
      widthMeters: 1.2,
      heightMeters: 1,
      sillHeightMeters: 0.9,
    );
    final scene = (await repository.currentRenderScene()).scene!;
    final walls = resolveScheduleTableData(scene, ProjectScheduleKind.walls);
    expect(walls.rows.single[3], '24.000');
    expect(walls.rows.single[4], '22.800');
    final quantity = resolveScheduleTableData(
      scene,
      ProjectScheduleKind.quantities,
      includedElementIds: {wallId},
    );
    for (var i = 0; i < materials.length; i++) {
      final expected = 'Material · ${materials[i].name}';
      expect(
        quantity.rows.any((row) =>
            row[0] == expected &&
            row[1] == (22.8 * thicknesses[i]).toStringAsFixed(3) &&
            row[2] == 'm³' && row[3] == '—'),
        isTrue,
        reason:
            'Native layer profile: ${scene.objectById(wallId)!.metadata['layer_profile']}',
      );
    }
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: QuantityScheduleWorkspace(
      scene: scene,
      kind: ProjectScheduleKind.walls,
    ))));
    expect(find.text('22.800'), findsOneWidget);
    await tester.tap(find.text('Ustunlar'));
    await tester.pumpAndSettle();
    expect(find.byType(CheckboxListTile), findsWidgets);
  });
}
