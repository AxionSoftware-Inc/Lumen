import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_models.dart';
import 'package:viewer_flutter/src/features/families/application/runtime/family_runtime_scene_cache.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_painter.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_types.dart';
import 'package:viewer_flutter/src/platform/native_engine/ffi/tbe_ffi.dart';

void main() {
  test('profile residential template in 2d vs 3d', () async {
    final api = TbeViewerApi.load();
    final repo = ViewerRepository(api);

    final launch = await repo.createResidentialTemplate(buildingCount: 1, storyCount: 3);
    final scene = launch.scene;
    expect(scene, isNotNull);

    print('Scene objects count: ${scene!.objects.length}');
    print('Scene levels count: ${scene.levels.length}');
    final runtime = FamilyRuntimeSceneCache.forScene(scene);
    print('Family store length: ${runtime.store.length}');
    final kinds = <String, int>{};
    for (final o in scene.objects) {
      kinds[o.kindKey] = (kinds[o.kindKey] ?? 0) + 1;
    }
    print('Object kinds: $kinds');

    const size = Size(1400, 900);
    final bounds = scene.bounds;
    final firstLevel = scene.levels.first;

    final planPainter = FallbackRenderScenePainter(
      scene: scene,
      visibleKinds: kDefaultVisibleSceneKinds.toSet(),
      selectedElementIds: const <String>{},
      activeElementId: null,
      selectedLevelId: firstLevel.levelId,
      highlightedElementId: null,
      projectionMode: RenderSceneProjectionMode.topDown,
      interactionMode: RenderSceneInteractionMode.select,
      orbitProjectionStyle: RenderSceneOrbitProjectionStyle.perspective,
      displayStyle: RenderSceneDisplayStyle.solid,
      viewportTheme: RenderSceneViewportTheme.light,
      camera: RenderSceneCameraState(
        center: bounds.center,
        distance: 30,
        yawRadians: 0.78,
        pitchRadians: 0.6,
        zoomScale: 1.0,
      ),
      planCamera: RenderScenePlanCameraState(
        center: bounds.center,
        zoom: 30.0,
      ),
      draftWallStart: null,
      draftWallEnd: null,
      draftOpening: null,
      draftSurface: null,
      draftWallThicknessMeters: 0.2,
      draftWallHeightMeters: 3.0,
    );

    final threeDPainter = FallbackRenderScenePainter(
      scene: scene,
      visibleKinds: kDefaultVisibleSceneKinds.toSet(),
      selectedElementIds: const <String>{},
      activeElementId: null,
      selectedLevelId: null,
      highlightedElementId: null,
      projectionMode: RenderSceneProjectionMode.isometric,
      interactionMode: RenderSceneInteractionMode.select,
      orbitProjectionStyle: RenderSceneOrbitProjectionStyle.perspective,
      displayStyle: RenderSceneDisplayStyle.solid,
      viewportTheme: RenderSceneViewportTheme.light,
      camera: RenderSceneCameraState(
        center: bounds.center,
        distance: 30,
        yawRadians: 0.78,
        pitchRadians: 0.6,
        zoomScale: 1.0,
      ),
      planCamera: RenderScenePlanCameraState(
        center: bounds.center,
        zoom: 30.0,
      ),
      draftWallStart: null,
      draftWallEnd: null,
      draftOpening: null,
      draftSurface: null,
      draftWallThicknessMeters: 0.2,
      draftWallHeightMeters: 3.0,
    );

    // Warmup
    {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      planPainter.paint(canvas, size);
      recorder.endRecording().dispose();
    }
    {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      threeDPainter.paint(canvas, size);
      recorder.endRecording().dispose();
    }

    final sw = Stopwatch()..start();
    for (var i = 0; i < 60; i++) {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      planPainter.paint(canvas, size);
      final pic = recorder.endRecording();
      pic.dispose();
    }
    sw.stop();
    print('2D Plan paint 60 frames: ${sw.elapsedMilliseconds} ms (${sw.elapsedMilliseconds / 60} ms/frame)');

    sw.reset();
    sw.start();
    for (var i = 0; i < 60; i++) {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      threeDPainter.paint(canvas, size);
      final pic = recorder.endRecording();
      pic.dispose();
    }
    sw.stop();
    print('3D paint 60 frames: ${sw.elapsedMilliseconds} ms (${sw.elapsedMilliseconds / 60} ms/frame)');
  });
}
