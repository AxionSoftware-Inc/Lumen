import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_models.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_painter.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_types.dart';
import 'package:viewer_flutter/src/platform/native_engine/ffi/tbe_ffi.dart';

void main() {
  test('plan painter frame cost', () async {
    final api = TbeViewerApi.load();
    final repo = ViewerRepository(api);
    final scenes = <String, RenderScene>{};

    final showcase0 = await repo.createShowcaseTemplate(templateKind: 0);
    if (showcase0.scene != null) scenes['showcase_0'] = showcase0.scene!;

    final showcase1 = await repo.createShowcaseTemplate(templateKind: 1);
    if (showcase1.scene != null) scenes['showcase_1'] = showcase1.scene!;

    const recoveryPath =
        '/Users/macbookpro/Library/Containers/com.example.viewerFlutter/Data/Library/Application Support/TabletBIM/3-storey_starter_building.tbe.recovery.1792429667431509.json';
    if (File(recoveryPath).existsSync()) {
      await repo.loadFromJson(
        projectName: 'recovery',
        json: File(recoveryPath).readAsStringSync(),
      );
      final current = await repo.currentRenderScene();
      if (current.scene != null) scenes['recovery_project'] = current.scene!;
    }

    for (final entry in scenes.entries) {
      final scene = entry.value;
      const size = Size(1400, 900);
      final bounds = scene.bounds;
      final fitZoom = math.min(
        (size.width - 96) / math.max(bounds.width, 1.0),
        (size.height - 96) / math.max(bounds.depth, 1.0),
      );
      var triangles = 0;
      for (final o in scene.objects) {
        triangles += o.mesh.triangleCount;
      }
      print('[${entry.key}] objects=${scene.objects.length} '
          'triangles=$triangles levels=${scene.levels.length}');

      for (final zoomFactor in <double>[1.0, 4.0]) {
        final samples = <double>[];
        for (var frame = 0; frame < 30; frame += 1) {
          final painter = FallbackRenderScenePainter(
            scene: scene,
            visibleKinds: kDefaultVisibleSceneKinds.toSet(),
            selectedElementIds: const <String>{},
            activeElementId: null,
            selectedLevelId: null,
            highlightedElementId: null,
            projectionMode: RenderSceneProjectionMode.topDown,
            orbitProjectionStyle: RenderSceneOrbitProjectionStyle.perspective,
            displayStyle: RenderSceneDisplayStyle.solid,
            camera: RenderSceneCameraState(
              center: bounds.center,
              distance: 30,
              yawRadians: 0.7,
              pitchRadians: 0.6,
              zoomScale: 1,
            ),
            planCamera: RenderScenePlanCameraState(
              center: RenderScenePoint(
                x: bounds.center.x + frame * 0.05,
                y: bounds.center.y,
                z: bounds.center.z,
              ),
              zoom: fitZoom * zoomFactor,
            ),
            draftWallStart: null,
            draftWallEnd: null,
            draftOpening: null,
            draftSurface: null,
            draftWallThicknessMeters: 0.2,
            draftWallHeightMeters: 3.0,
          );
          final recorder = ui.PictureRecorder();
          final canvas = Canvas(recorder);
          final sw = Stopwatch()..start();
          painter.paint(canvas, size);
          sw.stop();
          recorder.endRecording().dispose();
          if (frame >= 3) samples.add(sw.elapsedMicroseconds / 1000.0);
        }
        samples.sort();
        final avg = samples.reduce((a, b) => a + b) / samples.length;
        print('[${entry.key}] zoom x$zoomFactor paint avg='
            '${avg.toStringAsFixed(2)}ms p50=${samples[samples.length ~/ 2].toStringAsFixed(2)}ms '
            'max=${samples.last.toStringAsFixed(2)}ms');
      }
    }
  }, timeout: const Timeout(Duration(minutes: 5)));
}
