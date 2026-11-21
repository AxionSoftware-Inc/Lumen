import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_models.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_controller.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_types.dart';

void main() {
  group('2D and 3D Viewport synchronization and deletion robustness', () {
    test('invalidateRetainedNativeScene resets hasRetainedNativeScene', () {
      final controller = RenderSceneViewportController(
        backend: RenderSceneViewportBackend.fallback,
      );

      expect(controller.hasRetainedNativeScene, isFalse);

      // Verify that calling invalidateRetainedNativeScene is safe and ensures false
      controller.invalidateRetainedNativeScene();
      expect(controller.hasRetainedNativeScene, isFalse);

      controller.dispose();
    });

    test('updateRenderScene updates scene and notifies listeners', () async {
      final controller = RenderSceneViewportController(
        backend: RenderSceneViewportBackend.fallback,
      );

      var notified = false;
      controller.addListener(() {
        notified = true;
      });

      final rawJson =
          File('test/fixtures/render_scene_sample.json').readAsStringSync();
      final parsed = parseRenderSceneJson(rawJson, source: 'test');
      final scene = parsed.scene!;

      await controller.updateRenderScene(scene);

      expect(controller.scene, same(scene));
      expect(notified, isTrue);

      controller.dispose();
    });

    test('selectElement and selectedElementIds retain activeElementId for deletion', () async {
      final controller = RenderSceneViewportController(
        backend: RenderSceneViewportBackend.fallback,
      );

      await controller.selectElement('42');
      expect(controller.selectedElementId, '42');
      expect(controller.selectedElementIds, contains('42'));

      final parsed = int.tryParse(controller.selectedElementId ?? '');
      expect(parsed, 42);

      await controller.selectElements(const <String>{});
      expect(controller.selectedElementIds, isEmpty);

      controller.dispose();
    });
  });
}
