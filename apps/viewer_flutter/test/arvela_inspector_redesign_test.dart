import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_types.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/workspace/viewport_settings_inspector_card.dart';

void main() {
  group('Inspector Arvela Redesign Tests', () {
    testWidgets('ViewportSettingsInspectorCard renders clean Arvela-styled viewport controls without noise',
        (WidgetTester tester) async {
      RenderSceneOrbitProjectionStyle projection =
          RenderSceneOrbitProjectionStyle.perspective;
      bool fitCameraTapped = false;
      bool renderTapped = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ViewportSettingsInspectorCard(
              orbitProjectionStyle: projection,
              onOrbitProjectionStyleChanged: (style) => projection = style,
              onFitCamera: () => fitCameraTapped = true,
              hasSectionBox: false,
              onSectionBox: () {},
              onOpenRender: () => renderTapped = true,
            ),
          ),
        ),
      );

      // Verify compact header
      expect(find.text('Kamera & Viewport'), findsOneWidget);
      expect(find.text('3D Perspektiv'), findsOneWidget);

      // Verify projection segment button
      expect(find.text('Perspektiv'), findsOneWidget);
      expect(find.text('Ortografik'), findsOneWidget);

      // Verify action buttons
      expect(find.text('Markazlash'), findsOneWidget);
      expect(find.text('Section Box (3D Kesim)'), findsOneWidget);
      expect(find.text('Render oynasi (Chizma / Gips)'), findsOneWidget);

      // Verify that old verbose clutter/marketing copy is gone
      expect(find.text('CAD chizma, gips va rangli uslublarda 2K/4K/8K rasm yaratish'), findsNothing);
      expect(find.text('Viewport sozlamalari'), findsNothing);

      // Tap buttons
      await tester.tap(find.text('Markazlash'));
      expect(fitCameraTapped, isTrue);

      await tester.tap(find.text('Render oynasi (Chizma / Gips)'));
      expect(renderTapped, isTrue);
    });
  });
}
