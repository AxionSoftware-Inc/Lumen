import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_models.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_controller.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_types.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_widget.dart';
import 'package:viewer_flutter/src/platform/native_engine/ffi/tbe_ffi.dart';

void main() {
  testWidgets('hit test at 700, 450', (tester) async {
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

    final hitTestResult = HitTestResult();
    tester.binding.hitTestInView(hitTestResult, const Offset(700, 450), tester.view.viewId);
    print('Hit test entries at (700, 450):');
    for (final entry in hitTestResult.path) {
      print(' - ${entry.target.runtimeType}');
    }
  });
}
