import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'benchmark/bim_performance_benchmark.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_models.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_painter.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_types.dart';
import 'package:viewer_flutter/src/platform/native_engine/ffi/tbe_ffi.dart';

class ScaleTierResult {
  ScaleTierResult({
    required this.name,
    required this.buildingCount,
    required this.storyCount,
    required this.elementCount,
    required this.triangleCount,
    required this.creationTimeMs,
    required this.currentRssMb,
    required this.avgFrameMs,
    required this.p95FrameMs,
    required this.effectiveFps,
    required this.isMemorySafe,
  });

  final String name;
  final int buildingCount;
  final int storyCount;
  final int elementCount;
  final int triangleCount;
  final double creationTimeMs;
  final double currentRssMb;
  final double avgFrameMs;
  final double p95FrameMs;
  final double effectiveFps;
  final bool isMemorySafe;
}

void main() {
  group('BIM Project Capacity & Scale Limit Stress Test', () {
    test('Measure progressive project sizes up to massive multi-building complexes', () async {
      final api = TbeViewerApi.load();
      final repo = ViewerRepository(api);
      final memoryGuard = DeviceMemoryGuard(tier: DeviceHardwareTier.tablet6GB);

      final tiers = [
        {'name': '1. Kichik kottej / Starter bino', 'buildings': 1, 'stories': 3},
        {'name': '2. O\'rta turar-joy / Shahar binosi', 'buildings': 2, 'stories': 5},
        {'name': '3. Katta turar-joy majmuasi (Kompleks)', 'buildings': 3, 'stories': 9},
        {'name': '4. Yirik ko\'p qavatli shahar kvartali', 'buildings': 5, 'stories': 12},
        {'name': '5. Mega-kompleks (8 ta bino, 16 qavat)', 'buildings': 8, 'stories': 16},
        {'name': '6. Maksimal shahar kvartali (12 ta bino, 24 qavat)', 'buildings': 12, 'stories': 24},
      ];

      final results = <ScaleTierResult>[];

      for (final tier in tiers) {
        final bCount = tier['buildings'] as int;
        final sCount = tier['stories'] as int;
        final name = tier['name'] as String;

        // Check if memory is already approaching ceiling
        if (memoryGuard.evaluatePressure().shouldHaltBenchmark) {
          print('\n[OGOHLANTIRISH] Xotira xavfsizligi chegarasiga yetildi, keyingi og\'irroq loyihaga o\'tish to\'xtatildi.');
          break;
        }

        final watch = Stopwatch()..start();
        final launch = await repo.createResidentialTemplate(
          buildingCount: bCount,
          storyCount: sCount,
        );
        watch.stop();

        final scene = launch.scene;
        if (scene == null) break;

        final elementCount = scene.objects.length;
        int triangleCount = 0;
        for (final o in scene.objects) {
          triangleCount += o.mesh.triangleCount;
        }

        // Measure Canvas Frame Rendering (40 frames)
        final bounds = scene.bounds;
        final firstLevelId = scene.levels.isNotEmpty ? scene.levels.first.levelId : null;

        final painter = FallbackRenderScenePainter(
          scene: scene,
          visibleKinds: kDefaultVisibleSceneKinds.toSet(),
          selectedElementIds: const <String>{},
          activeElementId: null,
          selectedLevelId: firstLevelId,
          highlightedElementId: null,
          projectionMode: RenderSceneProjectionMode.topDown,
          orbitProjectionStyle: RenderSceneOrbitProjectionStyle.perspective,
          displayStyle: RenderSceneDisplayStyle.solid,
          camera: RenderSceneCameraState(
            center: bounds.center,
            distance: 40,
            yawRadians: 0.78,
            pitchRadians: 0.6,
            zoomScale: 1.0,
          ),
          planCamera: RenderScenePlanCameraState(
            center: bounds.center,
            zoom: 15.0,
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
        const canvasSize = Size(1400, 900);

        final frameTimes = <double>[];
        for (int f = 0; f < 30; f++) {
          final sw = Stopwatch()..start();
          painter.paint(canvas, canvasSize);
          sw.stop();
          frameTimes.add(sw.elapsedMicroseconds / 1000.0);
        }
        recorder.endRecording().dispose();

        frameTimes.sort();
        final avgMs = frameTimes.reduce((a, b) => a + b) / frameTimes.length;
        final p95Ms = frameTimes[(frameTimes.length * 0.95).floor().clamp(0, frameTimes.length - 1)];
        final effectiveFps = avgMs > 0 ? (1000.0 / avgMs).clamp(1.0, 240.0) : 60.0;
        final currentRss = memoryGuard.currentRssMb;

        results.add(ScaleTierResult(
          name: name,
          buildingCount: bCount,
          storyCount: sCount,
          elementCount: elementCount,
          triangleCount: triangleCount,
          creationTimeMs: watch.elapsedMilliseconds.toDouble(),
          currentRssMb: currentRss,
          avgFrameMs: avgMs,
          p95FrameMs: p95Ms,
          effectiveFps: effectiveFps,
          isMemorySafe: currentRss <= memoryGuard.safeCeilingBytes / (1024 * 1024),
        ));

        await memoryGuard.yieldForGarbageCollection();
      }

      print('\n========================================================================================================');
      print('                             BIM LOYIHA SIG\'IMI VA MASSHTAB IMKONIYATLARI HISOBOTI                     ');
      print('========================================================================================================');
      print('| Loyiha Masshtabi                 | Qavat | Elementlar | Uchburchaklar | Yaratish | RAM (RSS) | Kadr (ms) |  FPS  | 60Hz Holat |');
      print('|:---------------------------------|:-----:|:----------:|:-------------:|:--------:|:---------:|:---------:|:-----:|:----------:|');

      for (final r in results) {
        final fpsStr = r.effectiveFps.toStringAsFixed(0).padLeft(3);
        final kadrStr = r.avgFrameMs.toStringAsFixed(2).padLeft(6);
        final ramStr = '${r.currentRssMb.toStringAsFixed(1)} MB'.padLeft(9);
        final elemStr = r.elementCount.toString().padLeft(6);
        final triStr = r.triangleCount.toString().padLeft(8);
        final timeStr = '${r.creationTimeMs.toStringAsFixed(0)} ms'.padLeft(7);
        final statusStr = r.avgFrameMs <= 16.6 ? 'Silliq (60 FPS)' : (r.avgFrameMs <= 33.3 ? 'Yaxshi (30 FPS)' : 'Optimizatsiya');

        print('| ${r.name.padRight(32)} | ${'${r.storyCount} qavat'.padLeft(5)} | $elemStr | $triStr | $timeStr | $ramStr | $kadrStr ms | $fpsStr | ${statusStr.padRight(10)} |');
      }

      print('========================================================================================================\n');
      expect(results.isNotEmpty, isTrue);
    });
  });
}
