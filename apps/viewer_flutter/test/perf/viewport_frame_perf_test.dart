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
  testWidgets('measure 2D viewport pan/zoom with frame callbacks', (tester) async {
    final api = TbeViewerApi.load();
    final repo = ViewerRepository(api);
    const recoveryPath =
        '/Users/macbookpro/Library/Containers/com.example.viewerFlutter/Data/Library/Application Support/TabletBIM/3-storey_starter_building.tbe.recovery.1792429667431509.json';

    RenderScene scene;
    if (File(recoveryPath).existsSync()) {
      await repo.loadFromJson(
        projectName: 'recovery',
        json: File(recoveryPath).readAsStringSync(),
      );
      final res = await repo.currentRenderScene();
      scene = res.scene!;
    } else {
      final res = await repo.createShowcaseTemplate(templateKind: 0);
      scene = res.scene!;
    }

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

    // Measure trackpad pan with actual frame pump
    final trackpad = await tester.createGesture(kind: PointerDeviceKind.trackpad);
    await trackpad.panZoomStart(const Offset(700, 450));
    final swPan = Stopwatch()..start();
    const panFrames = 60;
    for (int i = 0; i < panFrames; i++) {
      await trackpad.panZoomUpdate(const Offset(700, 450), pan: Offset(i * 2.0, i * 1.5));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await trackpad.panZoomEnd();
    swPan.stop();
    final msPerPanFrame = (swPan.elapsedMicroseconds - (panFrames * 16000)) / (panFrames * 1000.0);
    print('Trackpad Pan compute overhead: ${msPerPanFrame.toStringAsFixed(2)} ms/frame');

    // Check camera position
    print('Camera plan center after pan: ${controller.planCamera.center.x}, ${controller.planCamera.center.y}, zoom: ${controller.planCamera.zoom}');
  });
}
