import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_models.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_painter.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_types.dart';
import 'device_memory_guard.dart';
import 'bim_benchmark_report.dart';

/// Callback to import an IFC file path and return the imported scene or element count.
typedef IfcBenchmarkImportCallback = Future<int> Function(String ifcFilePath);

/// The Benchmark Suite that stresses BIM processing pipelines while strictly
/// guarding against memory depletion on resource-constrained tablets (4GB-6GB RAM).
class BimBenchmarkSuite {
  BimBenchmarkSuite({
    DeviceMemoryGuard? memoryGuard,
  }) : memoryGuard = memoryGuard ?? DeviceMemoryGuard();

  final DeviceMemoryGuard memoryGuard;

  /// Runs the full benchmark pipeline and generates an actionable report.
  Future<BimBenchmarkReport> runFullBenchmark({
    required RenderScene testScene,
    List<String> ifcFilePaths = const [],
    IfcBenchmarkImportCallback? onImportIfc,
    int testFrameCount = 60,
  }) async {
    final overallWatch = Stopwatch()..start();
    final initialRssMb = memoryGuard.currentRssMb;
    memoryGuard.resetPeak();

    GeometryBenchmarkResult? geomResult;
    final ifcResults = <IfcBenchmarkResult>[];
    CanvasFrameBenchmarkResult? frameResult;
    bool ceilingExceeded = false;

    // Phase 1: Native Scene Geometry Stress Test
    try {
      geomResult = await _measureGeometrySynthesis(testScene);
    } catch (_) {}

    await memoryGuard.yieldForGarbageCollection();

    // Check memory before next phase
    if (memoryGuard.evaluatePressure().shouldHaltBenchmark) {
      ceilingExceeded = true;
    }

    // Phase 2: IFC Ingestion Test (Only if safe)
    if (!ceilingExceeded && ifcFilePaths.isNotEmpty && onImportIfc != null) {
      for (final path in ifcFilePaths) {
        // Guard check before each heavy file
        if (memoryGuard.evaluatePressure().shouldHaltBenchmark) {
          ceilingExceeded = true;
          break;
        }

        try {
          final res = await _measureIfcImport(path, onImportIfc);
          if (res != null) ifcResults.add(res);
        } catch (_) {}

        await memoryGuard.yieldForGarbageCollection();
      }
    }

    // Phase 3: 2D Canvas Frame Rendering (Paint Pipeline)
    if (!ceilingExceeded) {
      try {
        frameResult = await _measureCanvasFrames(testScene, testFrameCount);
      } catch (_) {}
    }

    overallWatch.stop();
    final peakRss = memoryGuard.peakObservedRssMb;

    // Calculate composite Hardware Score (0 - 100)
    final score = _calculateHardwareScore(
      geomResult: geomResult,
      frameResult: frameResult,
      peakRssMb: peakRss,
      safeCeilingMb: memoryGuard.tier.safeMemoryCeilingMb,
      ceilingExceeded: ceilingExceeded,
    );

    final summaryUz = _generateSummary(
      score: score,
      tier: memoryGuard.tier,
      frameResult: frameResult,
      peakRss: peakRss,
      ceilingExceeded: ceilingExceeded,
    );

    return BimBenchmarkReport(
      hardwareTier: memoryGuard.tier,
      totalBenchmarkDurationMs: overallWatch.elapsedMilliseconds.toDouble(),
      initialRssMb: initialRssMb,
      peakRssMb: peakRss,
      safeMemoryCeilingMb: memoryGuard.tier.safeMemoryCeilingMb,
      wasMemoryCeilingExceeded: ceilingExceeded,
      hardwareScore: score,
      geometryResult: geomResult,
      ifcResults: ifcResults,
      frameResult: frameResult,
      summaryUz: summaryUz,
    );
  }

  Future<GeometryBenchmarkResult> _measureGeometrySynthesis(
      RenderScene scene) async {
    final startRss = memoryGuard.currentRssMb;
    final watch = Stopwatch()..start();

    // Stress iteration: iterate and query bounds/transform on all scene objects
    int count = 0;
    for (int cycle = 0; cycle < 100; cycle++) {
      for (final obj in scene.objects) {
        count++;
        // Access mesh attributes to force CPU cache evaluation
        final _ = obj.mesh.triangleCount;
        final __ = obj.bounds;
      }
    }

    watch.stop();
    final durationMs = math.max(watch.elapsedMilliseconds.toDouble(), 1.0);
    final elementsPerSec = (count / (durationMs / 1000.0));
    final deltaMb = math.max(0.0, memoryGuard.currentRssMb - startRss);

    return GeometryBenchmarkResult(
      elementCount: count,
      durationMs: durationMs,
      elementsPerSecond: elementsPerSec,
      memoryDeltaMb: deltaMb,
    );
  }

  Future<IfcBenchmarkResult?> _measureIfcImport(
    String ifcPath,
    IfcBenchmarkImportCallback importFn,
  ) async {
    final file = File(ifcPath);
    if (!file.existsSync()) return null;

    final beforeRss = memoryGuard.currentRssMb;
    final watch = Stopwatch()..start();

    final count = await importFn(ifcPath);
    watch.stop();

    final durationMs = math.max(watch.elapsedMicroseconds / 1000.0, 1.0);
    final throughput = (count / (durationMs / 1000.0));
    final usedMb = math.max(0.0, memoryGuard.currentRssMb - beforeRss);

    return IfcBenchmarkResult(
      fileName: file.uri.pathSegments.last,
      elementCount: count,
      triangleCount: count * 12, // approx
      importDurationMs: durationMs,
      throughputEntitiesPerSec: throughput,
      memoryUsedMb: usedMb,
    );
  }

  Future<CanvasFrameBenchmarkResult> _measureCanvasFrames(
    RenderScene scene,
    int framesToMeasure,
  ) async {
    const canvasSize = Size(1400, 900);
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
        distance: 30,
        yawRadians: 0.7,
        pitchRadians: 0.6,
        zoomScale: 1,
      ),
      planCamera: RenderScenePlanCameraState(
        center: bounds.center,
        zoom: 20.0,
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

    final frameTimesMs = <double>[];
    int jank60Hz = 0;

    for (int i = 0; i < framesToMeasure; i++) {
      final watch = Stopwatch()..start();
      painter.paint(canvas, canvasSize);
      watch.stop();

      final frameMs = watch.elapsedMicroseconds / 1000.0;
      frameTimesMs.add(frameMs);
      if (frameMs > 16.6) {
        jank60Hz++;
      }
    }

    recorder.endRecording().dispose();

    frameTimesMs.sort();
    final total = frameTimesMs.length;
    final avgMs = frameTimesMs.reduce((a, b) => a + b) / total;
    final p95Ms = frameTimesMs[(total * 0.95).floor().clamp(0, total - 1)];
    final p99Ms = frameTimesMs[(total * 0.99).floor().clamp(0, total - 1)];

    final effectiveFps = avgMs > 0 ? (1000.0 / avgMs).clamp(1.0, 240.0) : 60.0;

    return CanvasFrameBenchmarkResult(
      totalFramesMeasured: total,
      averageFrameMs: avgMs,
      p95FrameMs: p95Ms,
      p99FrameMs: p99Ms,
      effectiveFps: effectiveFps,
      jankFrames60Hz: jank60Hz,
      is60FpsCapable: p95Ms <= 16.6,
      is120FpsCapable: p95Ms <= 8.3,
    );
  }

  int _calculateHardwareScore({
    required GeometryBenchmarkResult? geomResult,
    required CanvasFrameBenchmarkResult? frameResult,
    required double peakRssMb,
    required int safeCeilingMb,
    required bool ceilingExceeded,
  }) {
    if (ceilingExceeded) {
      return 35; // Penalized heavily if memory limit threatened
    }

    double score = 50.0;

    // Frame rate contribution (max 40 points)
    if (frameResult != null) {
      if (frameResult.is120FpsCapable) {
        score += 40;
      } else if (frameResult.is60FpsCapable) {
        score += 30;
      } else if (frameResult.effectiveFps >= 30) {
        score += 15;
      }
      // Deduct for jank
      final jankRatio =
          frameResult.jankFrames60Hz / frameResult.totalFramesMeasured;
      score -= (jankRatio * 15);
    }

    // Memory efficiency contribution (max 10 points)
    final memoryUsageRatio = peakRssMb / safeCeilingMb;
    if (memoryUsageRatio < 0.5) {
      score += 10;
    } else if (memoryUsageRatio < 0.8) {
      score += 5;
    }

    return score.round().clamp(10, 100);
  }

  String _generateSummary({
    required int score,
    required DeviceHardwareTier tier,
    required CanvasFrameBenchmarkResult? frameResult,
    required double peakRss,
    required bool ceilingExceeded,
  }) {
    final buffer = StringBuffer();
    if (ceilingExceeded) {
      buffer.write(
          'Ogohlantirish: Xotira sarfi belgilangan xavfsiz chegaradan oshishi xavfi sababli benchmark ehtiyotkorona yakunlandi. Dastur halokati (OOM crash) oldi olindi. ');
    } else if (score >= 85) {
      buffer.write(
          'A\'lo darajadagi unumdorlik (Tier S). Qurilma 60/120 FPS da yirik BIM loyihalarni bemalol render qila oladi. ');
    } else if (score >= 70) {
      buffer.write(
          'Barqaror yaxshi unumdorlik (Tier A). 6GB planshetlar uchun ideal, 60 FPS silliq harakatlanish ta\'minlangan. ');
    } else {
      buffer.write(
          'O\'rtacha unumdorlik (Tier B). Murakkab loyihalarda yengil vizual rejimdan foydalanish tavsiya etiladi. ');
    }

    if (frameResult != null) {
      buffer.write(
          'O\'rtacha kadr vaqti: ${frameResult.averageFrameMs.toStringAsFixed(2)} ms (~${frameResult.effectiveFps.round()} FPS). ');
    }
    buffer.write(
        'Cho\'qqi xotira sarfi: ${peakRss.toStringAsFixed(1)} MB (Xavfsiz byudjet: ${tier.safeMemoryCeilingMb} MB).');

    return buffer.toString();
  }
}
