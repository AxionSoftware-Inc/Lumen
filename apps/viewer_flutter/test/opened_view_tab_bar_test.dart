import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_models.dart';
import 'package:viewer_flutter/src/features/viewer/domain/view/view_configuration.dart';
import 'package:viewer_flutter/src/features/viewer/application/workspace/opened_view_tab.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/workspace/opened_view_tab_bar.dart';

void main() {
  group('OpenedViewTabBar Floating Glassmorphism Tests', () {
    testWidgets('OpenedViewTabBar has transparent background and floating pill chips',
        (tester) async {
      final tabs = <OpenedViewTab>[
        OpenedViewTab(
          id: 'view-3d',
          label: '3D View',
          kind: OpenedViewKind.threeD,
          projectionMode: RenderSceneProjectionMode.isometric,
        ),
        OpenedViewTab(
          id: 'level-1',
          label: 'Level 1',
          kind: OpenedViewKind.floorPlan,
          projectionMode: RenderSceneProjectionMode.topDown,
        ),
      ];

      String? selectedTabId;
      String? closedTabId;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: <Widget>[
                const SizedBox.expand(
                  child: ColoredBox(color: Colors.blueGrey),
                ),
                Positioned(
                  top: 8,
                  left: 74,
                  right: 10,
                  child: OpenedViewTabBar(
                    tabs: tabs,
                    activeTabId: 'view-3d',
                    enabled: true,
                    onSelect: (id) => selectedTabId = id,
                    onClose: (id) => closedTabId = id,
                  ),
                ),
              ],
            ),
          ),
        ),
      );

      // Verify the tab bar background Material is transparent
      final materialFinder = find.byType(Material);
      expect(materialFinder, findsWidgets);

      // The root Material of OpenedViewTabBar must have Colors.transparent
      final tabBarMaterialFinder = find.descendant(
        of: find.byType(OpenedViewTabBar),
        matching: find.byType(Material),
      );
      final rootMaterial = tester.widget<Material>(tabBarMaterialFinder.first);
      expect(rootMaterial.color, equals(Colors.transparent));

      // Verify both tabs are visible with their labels and icons
      expect(find.text('3D View'), findsOneWidget);
      expect(find.text('Level 1'), findsOneWidget);
      expect(find.byIcon(Icons.view_in_ar_outlined), findsOneWidget);
      expect(find.byIcon(Icons.grid_4x4_outlined), findsOneWidget);

      // Tap on Level 1 tab to test onSelect
      await tester.tap(find.text('Level 1'));
      expect(selectedTabId, equals('level-1'));

      // Tap close on 3D View
      final closeButtons = find.byIcon(Icons.close);
      expect(closeButtons, findsNWidgets(2));
      await tester.tap(closeButtons.first);
      expect(closedTabId, equals('view-3d'));
    });
  });
}
