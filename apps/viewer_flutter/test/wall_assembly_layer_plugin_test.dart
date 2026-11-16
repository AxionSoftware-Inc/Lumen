import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/core/domain/assemblies/wall_type_catalog.dart';
import 'package:viewer_flutter/src/plugins/bim_material_manager/bim_material_manager_plugin.dart';
import 'package:viewer_flutter/src/plugins/wall_assembly_layer_editor/wall_assembly_layer_plugin.dart';

void main() {
  group('Wall Assembly Layer Editor Plugin Tests (Devor Qatlamlari)', () {
    test('WallLayerController manages layers, calculates thicknesses and exports WallTypeDefinition', () {
      final controller = WallLayerController();

      // Standart shablon: 20mm fasad + 100mm minvata + 250mm g'isht + 20mm suvoq = 390 mm
      expect(controller.layers.length, equals(4));
      expect(controller.totalThicknessMm, closeTo(390.0, 0.001));
      expect(controller.coreThicknessMeters, closeTo(0.25, 0.001));

      // 1. Qatlam qalinligini o'zgartirish (minvata 100mm -> 150mm)
      controller.updateLayer(1, thicknessMeters: 0.15);
      expect(controller.totalThicknessMm, closeTo(440.0, 0.001));

      // 2. Qatlamlar tartibini o'zgartirish (moveLayerUp / moveLayerDown)
      final secondLayerName = controller.layers[1].name;
      controller.moveLayerDown(1);
      expect(controller.layers[2].name, equals(secondLayerName));

      // 3. Yangi qatlam qo'shish (gidroizolyatsiya 5mm)
      controller.addLayer(
        name: 'Gidroizolyatsiya plyonkasi',
        thicknessMeters: 0.005, // 5 mm
        function: AssemblyLayerFunction.generic,
      );
      expect(controller.layers.length, equals(5));
      expect(controller.totalThicknessMm, closeTo(445.0, 0.001));

      // 4. Qatlamni o'chirish
      final removed = controller.removeLayer(controller.layers.length - 1);
      expect(removed, isTrue);
      expect(controller.layers.length, equals(4));

      // 5. Native WallTypeDefinition ga eksport qilish
      controller.name = 'Maxsus termo-devor 440mm';
      controller.category = WallTypeCategory.exterior;

      final wallDef = controller.toWallTypeDefinition(42);
      expect(wallDef.id, equals(42));
      expect(wallDef.name, equals('Maxsus termo-devor 440mm'));
      expect(wallDef.category, equals(WallTypeCategory.exterior));
      expect(wallDef.totalThicknessMeters, closeTo(0.44, 0.001));
      expect(wallDef.layers.length, equals(4));
      expect(wallDef.coreStartLayer, greaterThanOrEqualTo(0));
    });

    test('Predefined standard templates load correctly', () {
      final controller = WallLayerController();

      // Aerated concrete template
      controller.loadTemplate(
        StandardWallAssemblyTemplates.aeratedConcrete(),
        templateName: 'Gazobeton devor',
      );
      expect(controller.name, equals('Gazobeton devor'));
      expect(controller.totalThicknessMm, closeTo(385.0, 0.001));

      // Drywall partition template
      controller.loadTemplate(
        StandardWallAssemblyTemplates.drywallPartition(),
        templateName: 'GKL to\'siq',
      );
      expect(controller.name, equals('GKL to\'siq'));
      expect(controller.totalThicknessMm, closeTo(100.0, 0.001));
      expect(controller.layers.length, equals(3));

      // 5-layer composite wall template
      controller.loadTemplate(
        StandardWallAssemblyTemplates.fiveLayerCompositeWall(),
        templateName: '5 qatlamli kompozit devor',
      );
      expect(controller.name, equals('5 qatlamli kompozit devor'));
      expect(controller.layers.length, equals(5));
      expect(controller.totalThicknessMm, closeTo(385.0, 0.001));
      expect(controller.layers[0].function, equals(AssemblyLayerFunction.exteriorFinish));
      expect(controller.layers[1].function, equals(AssemblyLayerFunction.insulation));
      expect(controller.layers[2].function, equals(AssemblyLayerFunction.core));
      expect(controller.layers[3].function, equals(AssemblyLayerFunction.interiorFinish));
      expect(controller.layers[4].function, equals(AssemblyLayerFunction.interiorFinish));
      expect(controller.totalRValue, greaterThan(2.5));
    });

    test('assignMaterial updates visual and physical parameters from BimMaterialDefinition', () {
      final controller = WallLayerController();
      final brick = BimMaterialRegistry.instance.getMaterial(1)!;

      controller.assignMaterial(0, brick);
      expect(controller.layers[0].materialId, equals(1));
      expect(controller.layers[0].materialName, equals(brick.name));
      expect(controller.layers[0].color, equals(brick.color));
      expect(controller.layers[0].physicalProperties.thermalConductivityW_mK, equals(brick.thermalConductivityW_mK));
      expect(controller.layers[0].physicalProperties.densityKgM3, equals(brick.densityKgM3));
      expect(controller.layers[0].physicalProperties.fireResistanceClass, equals(brick.fireResistanceClass));
    });

    testWidgets('WallLayerCrossSectionPainter renders cross-section strips properly', (tester) async {
      final controller = WallLayerController();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CustomPaint(
              size: const Size(500, 150),
              painter: WallLayerCrossSectionPainter(
                controller: controller,
                selectedLayerIndex: 1,
              ),
            ),
          ),
        ),
      );

      expect(find.byType(CustomPaint), findsWidgets);
    });

    testWidgets('WallLayerEditorDialog renders and allows template switching', (tester) async {
      final controller = WallLayerController();
      WallTypeDefinition? appliedResult;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 800,
                height: 600,
                child: WallLayerEditorDialog(
                  controller: controller,
                  onApply: (res) => appliedResult = res,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(WallLayerEditorDialog), findsOneWidget);
      expect(find.text('Devor Qatlamlari Muharriri (Compound Wall Assembly)'), findsOneWidget);
      expect(find.text('Shablonlar'), findsOneWidget);
      expect(find.text('Qo\'llash'), findsOneWidget);

      // Apply button tap
      await tester.tap(find.widgetWithText(ElevatedButton, 'Qo\'llash'));
      await tester.pumpAndSettle();

      expect(appliedResult, isNotNull);
      expect(appliedResult!.layers.length, equals(4));
    });

    test('WallTypeFlyweightRegistry manages wall types and calculates lazy thermal metrics', () {
      final registry = WallTypeFlyweightRegistry.instance;
      registry.initDefaults();

      final types = registry.getAllTypes();
      expect(types.length, greaterThanOrEqualTo(3));

      // 1. Brick insulated wall thermal analysis
      final rVal = registry.computeTotalRValue(1);
      final uVal = registry.computeUValue(1);

      expect(rVal, greaterThan(2.0)); // Highly insulated wall
      expect(uVal, lessThan(0.5)); // Low U-value = high energy efficiency

      // 2. Revit-style Duplicate Type workflow
      final duplicated = registry.duplicateType(
        sourceTypeId: 1,
        newName: 'Mening yangi 420mm devorim',
      );
      expect(duplicated.name, equals('Mening yangi 420mm devorim'));
      expect(duplicated.id, greaterThan(3));
      expect(registry.getType(duplicated.id), isNotNull);
    });
  });
}
