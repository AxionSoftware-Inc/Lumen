import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_models.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_controller.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_types.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_widget.dart';
import 'package:viewer_flutter/src/platform/native_engine/ffi/tbe_ffi.dart';

void main() {
  testWidgets('test trackpad pan at 300,300', (tester) async {
    final api = TbeViewerApi.load();
    final repo = ViewerRepository(api);
    final res = await repo.createShowcaseTemplate(templateKind: 0);
    final scene = res.scene!;

    final controller = RenderSceneViewportController();
    await controller.loadRenderScene(
      scene,
      payloadProjectionMode: RenderSceneProjectionMode.topDown,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox.expand(
            child: RenderSceneViewport(
              controller: controller,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final center0 = controller.planCamera.center;
    print('Initial center: ${center0.x}, ${center0.y}');

    final gesture = await tester.createGesture(kind: PointerDeviceKind.trackpad);
    await gesture.panZoomStart(const Offset(300, 300));
    await gesture.panZoomUpdate(const Offset(300, 300), pan: const Offset(40, 30));
    await tester.pump();
    final center1 = controller.planCamera.center;
    print('Center after pan 1: ${center1.x}, ${center1.y}');

    await gesture.panZoomUpdate(const Offset(300, 300), pan: const Offset(80, 60));
    await tester.pump();
    final center2 = controller.planCamera.center;
    print('Center after pan 2: ${center2.x}, ${center2.y}');
  });
}
