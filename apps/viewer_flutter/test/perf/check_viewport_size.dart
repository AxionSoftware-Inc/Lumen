import "package:flutter/material.dart";
import "package:flutter/rendering.dart";
import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_models.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_controller.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_types.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_widget.dart';
import 'package:viewer_flutter/src/platform/native_engine/ffi/tbe_ffi.dart';

void main() {
  testWidgets('check viewport size', (tester) async {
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

    final finder = find.byType(RenderSceneViewport);
    print('Finder found: ${finder.evaluate().length} widgets');
    print('Viewport rect: ${tester.getRect(finder)}');
    final renderBox = tester.renderObject(finder) as RenderBox;
    print('Viewport paintBounds: ${renderBox.paintBounds}, size: ${renderBox.size}');

    final hitTestResult = BoxHitTestResult();
    renderBox.hitTest(hitTestResult, position: const Offset(100, 100));
    print('RenderBox hitTest entries:');
    for (final entry in hitTestResult.path) {
      print(' - ${entry.target.runtimeType}');
    }
  });
}
