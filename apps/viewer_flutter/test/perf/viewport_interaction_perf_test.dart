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
  testWidgets('measure 2D viewport pan/zoom frame throughput', (tester) async {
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

    print('Initial 2D plan loaded.');

    // 1. Measure trackpad pan
    final trackpad = await tester.createGesture(kind: PointerDeviceKind.trackpad);
    await trackpad.panZoomStart(const Offset(700, 450));
    final swPan = Stopwatch()..start();
    const panFrames = 60;
    for (int i = 0; i < panFrames; i++) {
      await trackpad.panZoomUpdate(const Offset(700, 450), pan: Offset(i * 2.0, i * 1.5));
      await tester.pump();
    }
    await trackpad.panZoomEnd();
    swPan.stop();
    final msPerPanFrame = swPan.elapsedMicroseconds / (panFrames * 1000.0);
    print('Trackpad Pan: ${msPerPanFrame.toStringAsFixed(2)} ms/frame ($panFrames frames in ${swPan.elapsedMilliseconds} ms)');

    // 2. Measure mouse wheel zoom
    final swZoom = Stopwatch()..start();
    const zoomFrames = 60;
    for (int i = 0; i < zoomFrames; i++) {
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: const Offset(700, 450),
          scrollDelta: const Offset(0, -20),
        ),
      );
      await tester.pump();
    }
    swZoom.stop();
    final msPerZoomFrame = swZoom.elapsedMicroseconds / (zoomFrames * 1000.0);
    print('Mouse Scroll Zoom: ${msPerZoomFrame.toStringAsFixed(2)} ms/frame ($zoomFrames frames in ${swZoom.elapsedMilliseconds} ms)');
  });
}
