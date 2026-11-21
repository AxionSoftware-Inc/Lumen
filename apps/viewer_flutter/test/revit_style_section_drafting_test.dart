import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_models.dart';
import 'package:viewer_flutter/src/features/authoring/application/scene/render_scene_editor.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_controller.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_types.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/workspace/workspace_chrome.dart';

void main() {
  group('Revit-style Section Drafting & App Bar Unit Icon Removal', () {
    test('RenderSceneInteractionMode.addSection conforms to Revit 2D plan rules', () {
      const mode = RenderSceneInteractionMode.addSection;
      expect(mode.authoringLabel, 'Section');
      expect(mode.requiresPlanProjection, isTrue);
    });

    test('RenderSceneViewportController manages draftSection and notifies listeners', () {
      final controller = RenderSceneViewportController();
      expect(controller.draftSection, isNull);

      var notifyCount = 0;
      controller.addListener(() {
        notifyCount++;
      });

      final testSection = RenderSceneSection(
        name: 'Section 1',
        start: const RenderScenePoint(x: 0, y: 0, z: 0),
        end: const RenderScenePoint(x: 10, y: 0, z: 0),
      );

      controller.setSectionDraft(testSection);
      expect(controller.draftSection, equals(testSection));

      controller.clearDraft();
      expect(controller.draftSection, isNull);
      expect(notifyCount, greaterThanOrEqualTo(1));
    });

    testWidgets('WorkspaceAppBar no longer has straighten_outlined (Project units) icon', (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            appBar: WorkspaceAppBar(
              statusMessage: 'Ready',
              hasScene: true,
              engineBacked: true,
              busy: false,
              hasSelection: false,
              browserVisible: false,
              inspectorVisible: false,
              onSave: () {},
              canUndo: false,
              canRedo: false,
              onUndo: () {},
              onRedo: () {},
              onImportIfc: () async {},
              onLoadFamily: () async {},
              onExportIfc: () async {},
              onReload: () {},
              onClearSelection: () {},
              onToggleBrowser: () {},
              onToggleInspector: () {},
            ),
          ),
        ),
      );

      // Project units icon straighten_outlined must NOT exist
      expect(find.byIcon(Icons.straighten_outlined), findsNothing);

      // Create section icon content_cut_outlined must NOT exist in app bar
      expect(find.byIcon(Icons.content_cut_outlined), findsNothing);
    });

    test('RenderSceneEditor adds section correctly to scene', () {
      final scene = parseRenderSceneJson('''
{
  "scene_version": 2,
  "units": "meters",
  "coordinate_system": "X/Y plan, Z up",
  "levels": [],
  "objects": [],
  "sections": []
}
''').scene!;

      final section = RenderSceneSection(
        name: 'Section 1',
        start: const RenderScenePoint(x: -5, y: 0, z: 0),
        end: const RenderScenePoint(x: 5, y: 0, z: 0),
      );

      final updated = RenderSceneEditor.addSection(
        scene: scene,
        section: section,
      );

      expect(updated.sections.any((s) => s.name == 'Section 1'), isTrue);
      final added = updated.sections.firstWhere((s) => s.name == 'Section 1');
      expect(added.start.x, equals(-5));
      expect(added.end.x, equals(5));
    });
  });
}
