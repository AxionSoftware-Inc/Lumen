import 'dart:io';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_models.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_controller.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_types.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_widget.dart';
import 'package:viewer_flutter/src/platform/native_engine/ffi/tbe_ffi.dart';

void main() {
  testWidgets('debug trackpad pan', (tester) async {
    final api = TbeViewerApi.load();
    final repo = ViewerRepository(api);
    final res = await repo.createShowcaseTemplate(templateKind: 0);
    final scene = res.scene!;

    final controller = RenderSceneViewportController();
    await controller.loadRenderScene(
      scene,
      payloadProjectionMode: RenderSceneProjectionMode.topDown,
    );

    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(() => tester.view.reset());

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RenderSceneViewport(
            controller: controller,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    print('Initial center: ${controller.planCamera.center.x}, ${controller.planCamera.center.y}');

    final trackpad = await tester.createGesture(kind: PointerDeviceKind.trackpad);
    await trackpad.panZoomStart(const Offset(700, 450));
    await tester.pump(const Duration(milliseconds: 16));

    for (int i = 1; i <= 5; i++) {
      await trackpad.panZoomUpdate(const Offset(700, 450), pan: Offset(i * 20.0, 0));
      print('Before pump frame $i: center=${controller.planCamera.center.x}');
      await tester.pump(const Duration(milliseconds: 16));
      print('After pump frame $i: center=${controller.planCamera.center.x}');
    }
    await trackpad.panZoomEnd();
  });
}
