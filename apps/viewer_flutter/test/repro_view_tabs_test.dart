import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_models.dart';
import 'package:viewer_flutter/src/features/projects/presentation/browser/project_browser_panel.dart';
import 'package:viewer_flutter/src/features/schedules/domain/project_schedule_kind.dart';
import 'package:viewer_flutter/src/features/schedules/presentation/quantity_schedule_dialog.dart';
import 'package:viewer_flutter/src/features/viewer/application/workspace/view_workspace_store.dart';
import 'package:viewer_flutter/src/features/viewer/domain/view/view_configuration.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_planar.dart';
import 'package:viewer_flutter/src/features/viewer/infrastructure/render_scene_source.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/workspace/opened_view_tab_bar.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/workspace/viewer_home_page.dart';

void main() {
  testWidgets(
    'workspace switches between 3D, floor plans, elevations, and schedules via tabs and browser',
    (tester) async {
      tester.view.physicalSize = const Size(1600, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const json = '''
{
  "schema_version": "render-scene-v2",
  "levels": [
    {"level_id": 1, "name": "Level 1", "elevation_m": 0.0, "default_wall_height_m": 3.0},
    {"level_id": 2, "name": "Level 2", "elevation_m": 3.0, "default_wall_height_m": 3.0}
  ],
  "objects": [
    {
      "element_id": 101,
      "kind": "wall",
      "level_id": 1,
      "bounds": {"min": [0, 0, 0], "max": [4, 0.2, 3]},
      "metadata": {"start_x": 0.0, "start_y": 0.0, "end_x": 4.0, "end_y": 0.0, "thickness": 0.2, "height": 3.0}
    },
    {
      "element_id": 102,
      "kind": "wall",
      "level_id": 2,
      "bounds": {"min": [0, 0, 3], "max": [4, 0.2, 6]},
      "metadata": {"start_x": 0.0, "start_y": 0.0, "end_x": 4.0, "end_y": 0.0, "thickness": 0.2, "height": 3.0}
    }
  ]
}
''';

      await tester.pumpWidget(
        MaterialApp(
          home: ViewerHomePage(
            source: const MemoryRenderSceneSource(json),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open Project Browser if needed or check Floor Plans
      expect(find.byType(OpenedViewTabBar), findsOneWidget);

      // Expand Floor Plans in Project Browser if visible
      final floorPlansHeader = find.text('Floor Plans');
      expect(floorPlansHeader, findsOneWidget);
      await tester.tap(floorPlansHeader);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Level 2 plan'));
      await tester.pumpAndSettle();
      expect(find.text('Level 2 plan'), findsWidgets);

      // Open 3D View
      await tester.tap(find.text('3D View').first);
      await tester.pumpAndSettle();

      // Open North Elevation
      await tester.tap(find.text('Elevations'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(RenderSceneProjectionMode.northElevation.shortLabel));
      await tester.pumpAndSettle();

      // Switch to Schedule
      await tester.ensureVisible(find.text('Schedules'));
      await tester.tap(find.text('Schedules'));
      await tester.pumpAndSettle();
      if (find.text('Room schedule').evaluate().isEmpty) {
        await tester.tap(find.text('Schedules'));
        await tester.pumpAndSettle();
      }
      await tester.ensureVisible(find.text('Room schedule'));
      await tester.tap(find.text('Room schedule'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(QuantityScheduleWorkspace), findsOneWidget);

      // Switch back to 3D View from top tab bar
      final tabBar3d = find.descendant(
        of: find.byType(OpenedViewTabBar),
        matching: find.text('3D View'),
      );
      expect(tabBar3d, findsOneWidget);
      await tester.tap(tabBar3d);
      await tester.pumpAndSettle();
      expect(find.byType(QuantityScheduleWorkspace), findsNothing);
    },
  );
}
