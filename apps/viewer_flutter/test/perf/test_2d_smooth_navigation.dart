import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_controller.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_types.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_widget.dart';
import 'package:viewer_flutter/src/platform/native_engine/ffi/tbe_ffi.dart';

void main() {
  testWidgets('verify 2D trackpad micro-pinch zoom updates plan camera smoothly', (tester) async {
    final api = TbeViewerApi.load();
    final repo = ViewerRepository(api);
    final res = await repo.createShowcaseTemplate(templateKind: 0);
    final scene = res.scene!;

    final controller = RenderSceneViewportController();
    await controller.loadRenderScene(
      scene,
      payloadProjectionMode: RenderSceneProjectionMode.topDown,
    );

    var buildCount = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              buildCount++;
              return SizedBox.expand(
                child: RenderSceneViewport(controller: controller),
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final initialZoom = controller.planCamera.zoom;
    final initialBuilds = buildCount;

    // Simulate realistic small trackpad pinch deltas (0.0005 per event)
    final gesture = await tester.createGesture(kind: PointerDeviceKind.trackpad);
    await gesture.panZoomStart(const Offset(300, 300));
    for (var i = 1; i <= 20; i++) {
      await gesture.panZoomUpdate(
        const Offset(300, 300),
        scale: 1.0 + i * 0.0005,
      );
      await tester.pump(const Duration(milliseconds: 8));
    }
    await gesture.panZoomEnd();
    await tester.pump();

    final zoomedIn = controller.planCamera.zoom;
    expect(zoomedIn, greaterThan(initialZoom),
        reason: '2D trackpad micro-pinch must update planCamera zoom smoothly!');
    expect(buildCount, equals(initialBuilds),
        reason: 'Camera navigation must not trigger parent widget rebuilds!');

    // Verify secondary drag (middle mouse or right click) pans in 2D
    final centerBefore = controller.planCamera.center;
    final mouseGesture = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
      buttons: kMiddleMouseButton,
    );
    await mouseGesture.down(const Offset(300, 300));
    for (var i = 1; i <= 10; i++) {
      await mouseGesture.moveTo(Offset(300.0 + i * 10, 300.0 + i * 10));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await mouseGesture.up();
    await tester.pump();

    final centerAfter = controller.planCamera.center;
    expect(centerAfter.x, isNot(equals(centerBefore.x)),
        reason: 'Secondary drag pan must update center.x in 2D!');
    expect(centerAfter.y, isNot(equals(centerBefore.y)),
        reason: 'Secondary drag pan must update center.y in 2D!');
  });
}
