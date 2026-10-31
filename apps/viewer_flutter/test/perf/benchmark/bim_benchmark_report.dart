import 'package:flutter/foundation.dart';
import 'device_memory_guard.dart';

/// Metrics captured during native parametric geometry kernel synthesis.
@immutable
class GeometryBenchmarkResult {
  const GeometryBenchmarkResult({
    required this.elementCount,
    required this.durationMs,
    required this.elementsPerSecond,
    required this.memoryDeltaMb,
  });

  final int elementCount;
  final double durationMs;
  final double elementsPerSecond;
  final double memoryDeltaMb;

  Map<String, dynamic> toJson() => {
        'element_count': elementCount,
        'duration_ms': durationMs,
        'elements_per_second': elementsPerSecond,
        'memory_delta_mb': memoryDeltaMb,
      };
}

/// Metrics captured during external IFC file parsing and tessellation.
@immutable
class IfcBenchmarkResult {
  const IfcBenchmarkResult({
    required this.fileName,
    required this.elementCount,
    required this.triangleCount,
    required this.importDurationMs,
    required this.throughputEntitiesPerSec,
    required this.memoryUsedMb,
  });

  final String fileName;
  final int elementCount;
  final int triangleCount;
  final double importDurationMs;
  final double throughputEntitiesPerSec;
  final double memoryUsedMb;

  Map<String, dynamic> toJson() => {
        'file_name': fileName,
        'element_count': elementCount,
        'triangle_count': triangleCount,
        'import_duration_ms': importDurationMs,
        'throughput_entities_per_sec': throughputEntitiesPerSec,
        'memory_used_mb': memoryUsedMb,
      };
}

/// Real-time frame rendering metrics on canvas (FPS, latency, 95th/99th percentiles).
@immutable
class CanvasFrameBenchmarkResult {
  const CanvasFrameBenchmarkResult({
    required this.totalFramesMeasured,
    required this.averageFrameMs,
    required this.p95FrameMs,
    required this.p99FrameMs,
    required this.effectiveFps,
    required this.jankFrames60Hz,
    required this.is60FpsCapable,
    required this.is120FpsCapable,
  });

  final int totalFramesMeasured;
  final double averageFrameMs;
  final double p95FrameMs;
  final double p99FrameMs;
  final double effectiveFps;
  final int jankFrames60Hz;
  final bool is60FpsCapable;
  final bool is120FpsCapable;

  Map<String, dynamic> toJson() => {
        'total_frames': totalFramesMeasured,
        'average_frame_ms': averageFrameMs,
        'p95_frame_ms': p95FrameMs,
        'p99_frame_ms': p99FrameMs,
        'effective_fps': effectiveFps,
        'jank_frames_60hz': jankFrames60Hz,
        'is_60fps_capable': is60FpsCapable,
        'is_120fps_capable': is120FpsCapable,
      };
}

/// Comprehensive hardware benchmark report detailing performance and memory safety.
@immutable
class BimBenchmarkReport {
  const BimBenchmarkReport({
    required this.hardwareTier,
    required this.totalBenchmarkDurationMs,
    required this.initialRssMb,
    required this.peakRssMb,
    required this.safeMemoryCeilingMb,
    required this.wasMemoryCeilingExceeded,
    required this.hardwareScore,
    required this.geometryResult,
    required this.ifcResults,
    required this.frameResult,
    required this.summaryUz,
  });

  final DeviceHardwareTier hardwareTier;
  final double totalBenchmarkDurationMs;
  final double initialRssMb;
  final double peakRssMb;
  final int safeMemoryCeilingMb;
  final bool wasMemoryCeilingExceeded;
  final int hardwareScore; // 0 - 100 score
  final GeometryBenchmarkResult? geometryResult;
  final List<IfcBenchmarkResult> ifcResults;
  final CanvasFrameBenchmarkResult? frameResult;
  final String summaryUz;

  bool get isMemoryHealthy => !wasMemoryCeilingExceeded;

  Map<String, dynamic> toJson() => {
        'hardware_tier': hardwareTier.name,
        'total_duration_ms': totalBenchmarkDurationMs,
        'initial_rss_mb': initialRssMb,
        'peak_rss_mb': peakRssMb,
        'safe_ceiling_mb': safeMemoryCeilingMb,
        'was_memory_ceiling_exceeded': wasMemoryCeilingExceeded,
        'hardware_score': hardwareScore,
        if (geometryResult != null) 'geometry': geometryResult!.toJson(),
        'ifc_results': ifcResults.map((r) => r.toJson()).toList(),
        if (frameResult != null) 'frames': frameResult!.toJson(),
        'summary_uz': summaryUz,
      };
}
