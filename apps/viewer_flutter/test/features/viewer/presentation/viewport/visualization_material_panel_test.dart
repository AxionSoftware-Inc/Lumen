import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/visualization_material_panel.dart';

List<VisualizationMaterialPreset> _samplePresets([int count = 60]) {
  const categories = [
    'Tosh materiallari',
    'Yog‘och materiallari',
    'Metall materiallari',
    'Beton va suvoq',
    'Mato va teri',
    'Keramika va plitka',
  ];
  return List<VisualizationMaterialPreset>.generate(
    count,
    (i) => VisualizationMaterialPreset(
      'preset_$i',
      'Material $i',
      Color(0xFF334455 + i * 713),
      null,
      group: categories[i % categories.length],
      procedural: true,
    ),
  );
}

Widget _wrapPanel(Widget child, {double height = 640}) {
  return MaterialApp(
    home: Scaffold(
      body: Stack(
        children: [
          Positioned(
            left: 16,
            top: 16,
            height: height,
            child: child,
          ),
        ],
      ),
    ),
  );
}

void main() {
  testWidgets(
      'shows large catalog cards first by default even when surface finish is editable',
      (tester) async {
    final presets = _samplePresets(80);
    String? appliedId = 'unset';

    await tester.pumpWidget(
      _wrapPanel(
        VisualizationMaterialPanel(
          presets: presets,
          selection: const VisualizationMaterialSelection(
            1,
            'Floor Slab',
            4,
            'preset_0',
            enhanced: false,
            finish: {
              'scale': 1.0,
              'relief': 1.0,
              'roughness': 0.0,
              'wear': 0.0,
              'dirt': 0.0,
            },
          ),
          applying: false,
          onApply: (id) => appliedId = id,
          onCreate: (_) async => null,
          onFinish: (_) {},
          onDragActivity: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Catalog tab is selected by default: finish sliders are NOT shown on entry.
    expect(find.text('Katalog'), findsOneWidget);
    expect(find.text('Sozlamalar'), findsOneWidget);
    expect(find.text('Naqsh masshtabi'), findsNothing);
    expect(find.text('Material 0'), findsOneWidget);

    // Cards are large (>= 125px wide and >= 120px tall) and lazily virtualized.
    final renderedCards =
        find.byType(LongPressDraggable<VisualizationMaterialPreset>);
    expect(renderedCards.evaluate().length, lessThan(24));
    final firstCardSize = tester.getSize(renderedCards.first);
    expect(firstCardSize.width, greaterThanOrEqualTo(125.0));
    expect(firstCardSize.height, greaterThanOrEqualTo(120.0));

    // Search filter appears above cards and narrows grid.
    await tester.enterText(find.byType(TextField), 'Material 59');
    await tester.pumpAndSettle();
    final filteredCard = find.descendant(
      of: find.byType(GridView),
      matching: find.text('Material 59'),
    );
    expect(filteredCard, findsOneWidget);
    expect(find.text('Material 0'), findsNothing);

    // Tapping a card applies its preset; tapping Tiklash clears it.
    await tester.tap(filteredCard);
    await tester.pump();
    expect(appliedId, 'preset_59');

    await tester.tap(find.text('Tiklash'));
    await tester.pump();
    expect(appliedId, isNull);
  });

  testWidgets(
      'switches to finish controls in Sozlamalar tab and resets to Katalog on new surface selection',
      (tester) async {
    final presets = _samplePresets(16);
    Map<String, double>? updatedFinish;

    VisualizationMaterialPanel buildPanel(int surfaceId) =>
        VisualizationMaterialPanel(
          presets: presets,
          selection: VisualizationMaterialSelection(
            surfaceId,
            'Surface $surfaceId',
            1,
            'preset_1',
            enhanced: false,
            finish: const {
              'scale': 1.2,
              'relief': 0.8,
              'roughness': 0.1,
              'wear': 0.0,
              'dirt': 0.0,
            },
          ),
          applying: false,
          onApply: (_) {},
          onCreate: (_) async => null,
          onFinish: (next) => updatedFinish = next,
          onDragActivity: (_) {},
        );

    await tester.pumpWidget(_wrapPanel(buildPanel(1)));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Sozlamalar'));
    await tester.pumpAndSettle();

    expect(find.text('Naqsh masshtabi'), findsOneWidget);
    expect(find.text('Relyef'), findsOneWidget);
    expect(find.text('G‘adir-budurlik'), findsOneWidget);
    expect(find.text('Eskirish'), findsOneWidget);
    expect(find.text('Chang / ifloslik'), findsOneWidget);

    await tester.tap(find.text('Sozlamalarni nollash'));
    await tester.pump();
    expect(updatedFinish?['scale'], 1.0);
    expect(updatedFinish?['relief'], 1.0);

    // Selecting a different surface in 3D returns to Katalog cards first.
    await tester.pumpWidget(_wrapPanel(buildPanel(2)));
    await tester.pumpAndSettle();
    expect(find.text('Naqsh masshtabi'), findsNothing);
    expect(find.text('Material 0'), findsOneWidget);
  });
}
