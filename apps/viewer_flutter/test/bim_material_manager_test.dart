import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/plugins/bim_material_manager/bim_material_manager_plugin.dart';
import 'package:viewer_flutter/src/plugins/object_pattern_style/pattern_type.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('BimMaterialRegistry and Models', () {
    test('initializes standard architectural BIM materials', () {
      final registry = BimMaterialRegistry.instance;
      final materials = registry.getAllMaterials();

      expect(materials.length, greaterThanOrEqualTo(9));
      expect(materials.any((m) => m.name.contains('g‘isht')), isTrue);
      expect(materials.any((m) => m.name.contains('Minvata')), isTrue);
      expect(materials.any((m) => m.name.contains('beton')), isTrue);
      expect(materials.any((m) => m.name.contains('Shisha')), isTrue);
    });

    test('searches materials by query and category', () {
      final registry = BimMaterialRegistry.instance;

      final brickSearch = registry.search('g‘isht');
      expect(brickSearch.isNotEmpty, isTrue);

      final masonrySearch =
          registry.search('', category: 'G‘isht / Masonry');
      expect(masonrySearch.length, greaterThanOrEqualTo(2));
    });

    test('adds, duplicates, updates, and deletes materials', () {
      final registry = BimMaterialRegistry.instance;
      final initialCount = registry.getAllMaterials().length;

      // Duplicate
      final copy = registry.duplicateMaterial(1, newName: 'Maxsus g‘isht');
      expect(copy.name, equals('Maxsus g‘isht'));
      expect(registry.getAllMaterials().length, equals(initialCount + 1));

      // Update
      final updated = copy.copyWith(
        densityKgM3: 1950.0,
        patternType: ArchitecturalPatternType.brick,
      );
      registry.updateMaterial(updated);
      expect(registry.getMaterial(copy.id)?.densityKgM3, equals(1950.0));

      // Delete
      final deleted = registry.deleteMaterial(copy.id);
      expect(deleted, isTrue);
      expect(registry.getAllMaterials().length, equals(initialCount));
    });

    test('exports and imports material catalog to JSON', () {
      final registry = BimMaterialRegistry.instance;
      final jsonStr = registry.exportToJson();

      expect(jsonStr.contains('pishiq g‘isht'), isTrue);
      expect(jsonStr.contains('density_kg_m3'), isTrue);

      final count = registry.importFromJson(jsonStr);
      expect(count, greaterThanOrEqualTo(9));
    });
  });

  group('BimMaterialManagerDialog Widget Tests', () {
    testWidgets('renders dialog with search, preview, tabs, and action buttons',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                return Center(
                  child: ElevatedButton(
                    onPressed: () => BimMaterialManagerDialog.show(context),
                    child: const Text('Open Materials'),
                  ),
                );
              },
            ),
          ),
        ),
      );

      // Tap button to open dialog
      await tester.tap(find.text('Open Materials'));
      await tester.pumpAndSettle();

      // Check header and dialog presence
      expect(find.text('Materiallar'), findsWidgets);
      expect(find.byType(BimMaterialPreviewWidget), findsWidgets);

      // Check search bar and compact filter button
      expect(find.byType(TextField), findsWidgets);
      expect(find.text('Filtr'), findsOneWidget);

      // Check Main Tabs
      expect(find.text('Kutubxona'), findsOneWidget);
      expect(find.text('Tahrirlash'), findsOneWidget);
      expect(find.text('Loyihada'), findsOneWidget);

      // Switch to Editor Tab
      await tester.tap(find.text('Tahrirlash'));
      await tester.pumpAndSettle();

      // Check Editor Sub-Tabs
      expect(find.text('Grafika & Naqsh (Hatch)'), findsOneWidget);
      expect(find.text('Fizik & Issiqlik'), findsOneWidget);
      expect(find.text('Identifikatsiya & Smeta'), findsOneWidget);
      expect(find.text('Qo‘llanish (Usage)'), findsOneWidget);

      // Switch to Fizik & Issiqlik sub-tab
      await tester.tap(find.text('Fizik & Issiqlik'));
      await tester.pumpAndSettle();
      expect(find.text('Zichligi (Density, kg/m³)'), findsOneWidget);

      // Switch to Identifikatsiya & Smeta sub-tab
      await tester.tap(find.text('Identifikatsiya & Smeta'));
      await tester.pumpAndSettle();
      expect(find.text('Ishlab chiqaruvchi (Brand / Manufacturer)'), findsOneWidget);

      // Switch to Qo'llanish sub-tab
      await tester.tap(find.text('Qo‘llanish (Usage)'));
      await tester.pumpAndSettle();
      expect(find.text('Devor konstruksiyalari (Wall assemblies):'), findsOneWidget);

      // Close dialog
      final cancelBtn = find.text('Bekor qilish');
      await tester.tap(cancelBtn);
      await tester.pumpAndSettle();

      expect(find.byType(BimMaterialManagerDialog), findsNothing);
    });

    testWidgets('renders target element chip and triggers onApplyToElement when requested',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      BimMaterialDefinition? appliedMaterial;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                return Center(
                  child: ElevatedButton(
                    onPressed: () => BimMaterialManagerDialog.show(
                      context,
                      selectedObjectId: 105,
                      selectedObjectKind: 'Devor',
                      selectedObjectName: 'Devor',
                      onApplyToElement: (material) async {
                        appliedMaterial = material;
                      },
                    ),
                    child: const Text('Open Apply Materials'),
                  ),
                );
              },
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Apply Materials'));
      await tester.pumpAndSettle();

      // Check object chip presence
      expect(find.text('Obyekt: Devor #105'), findsOneWidget);

      // Check apply button presence
      final applyBtn = find.byKey(const ValueKey('apply_to_element_btn'));
      expect(applyBtn, findsOneWidget);
      expect(find.text('Devorga qo‘llash'), findsOneWidget);

      // Tap apply button
      await tester.tap(applyBtn);
      await tester.pumpAndSettle();

      expect(appliedMaterial, isNotNull);
      expect(find.byType(BimMaterialManagerDialog), findsNothing);
    });

    testWidgets('material cards do not have bottom action buttons and show context menu on long press',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                return Center(
                  child: ElevatedButton(
                    onPressed: () => BimMaterialManagerDialog.show(context),
                    child: const Text('Open Materials'),
                  ),
                );
              },
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Materials'));
      await tester.pumpAndSettle();

      // Ensure previews are present
      final previews = find.byType(BimMaterialPreviewWidget);
      expect(previews, findsWidgets);

      // Verify that there are NO edit, copy, or delete icon buttons on cards in library view
      expect(find.byTooltip('Dublikat'), findsNothing);
      expect(find.byTooltip('O‘chirish'), findsNothing);

      // Long press on the first material card to open the action menu
      await tester.longPress(previews.first);
      await tester.pumpAndSettle();

      // Context menu should now be shown with Edit, Duplicate, and Delete options
      expect(find.text('Nusxa olish (Dublikat)'), findsOneWidget);
      expect(find.text('O‘chirish'), findsOneWidget);
      final editTile = find.widgetWithText(ListTile, 'Tahrirlash');
      expect(editTile, findsOneWidget);

      // Tap on Edit in context menu to verify it switches to edit tab
      await tester.tap(editTile);
      await tester.pumpAndSettle();

      // Check Editor Sub-Tabs
      expect(find.text('Grafika & Naqsh (Hatch)'), findsOneWidget);
    });
  });
}
