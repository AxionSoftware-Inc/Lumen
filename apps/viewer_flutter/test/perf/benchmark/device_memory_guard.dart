import 'dart:io';
import 'package:flutter/foundation.dart';

/// Pre-configured memory safety profiles for varying mobile and tablet hardware.
enum DeviceHardwareTier {
  /// Entry-level devices with 3-4 GB RAM (strictly limited safe heap).
  tablet4GB(
    safeMemoryCeilingMb: 384,
    warningThresholdPercent: 0.75,
    maxAllowedTriangles: 50000,
    labelUz: 'Boshlang\'ich planshet (3-4 GB RAM)',
  ),

  /// Standard mid-range architectural tablets with 6 GB RAM (e.g. Galaxy Tab S / iPad).
  tablet6GB(
    safeMemoryCeilingMb: 768,
    warningThresholdPercent: 0.80,
    maxAllowedTriangles: 250000,
    labelUz: 'Standart BIM plansheti (6 GB RAM)',
  ),

  /// Pro/Flagship tablets and laptops with 8+ GB RAM (M-series iPad Pro, Desktop).
  flagshipPro(
    safeMemoryCeilingMb: 1536,
    warningThresholdPercent: 0.85,
    maxAllowedTriangles: 1000000,
    labelUz: 'Flagman Pro planshet / Desktop (8+ GB RAM)',
  );

  const DeviceHardwareTier({
    required this.safeMemoryCeilingMb,
    required this.warningThresholdPercent,
    required this.maxAllowedTriangles,
    required this.labelUz,
  });

  final int safeMemoryCeilingMb;
  final double warningThresholdPercent;
  final int maxAllowedTriangles;
  final String labelUz;

  int get safeMemoryCeilingBytes => safeMemoryCeilingMb * 1024 * 1024;
  int get warningThresholdBytes =>
      (safeMemoryCeilingBytes * warningThresholdPercent).toInt();
}

/// Dynamic memory safety guardian to prevent Out-Of-Memory (OOM) crashes
/// during intensive benchmarks or large BIM scene processing on mobile devices.
class DeviceMemoryGuard {
  DeviceMemoryGuard({
    this.tier = DeviceHardwareTier.tablet6GB,
    int? customCeilingMb,
  }) : _customCeilingMb = customCeilingMb;

  final DeviceHardwareTier tier;
  final int? _customCeilingMb;

  int _peakObservedRssBytes = 0;

  int get safeCeilingBytes =>
      (_customCeilingMb != null) ? _customCeilingMb! * 1024 * 1024 : tier.safeMemoryCeilingBytes;

  int get warningBytes => (safeCeilingBytes * tier.warningThresholdPercent).toInt();

  /// Current Resident Set Size (RSS) memory of the active process.
  int get currentRssBytes {
    try {
      final rss = ProcessInfo.currentRss;
      if (rss > _peakObservedRssBytes) {
        _peakObservedRssBytes = rss;
      }
      return rss;
    } catch (_) {
      return 0;
    }
  }

  double get currentRssMb => currentRssBytes / (1024 * 1024);

  int get peakObservedRssBytes {
    currentRssBytes; // refresh peak
    return _peakObservedRssBytes;
  }

  double get peakObservedRssMb => peakObservedRssBytes / (1024 * 1024);

  /// Checks whether an upcoming operation with estimated memory is safe to execute.
  /// If executing would risk tripping the safe memory ceiling, returns false.
  bool canSafelyAllocateBytes(int estimatedBytes) {
    final projected = currentRssBytes + estimatedBytes;
    return projected <= safeCeilingBytes;
  }

  /// Evaluates memory health state.
  MemoryPressureStatus evaluatePressure() {
    final current = currentRssBytes;
    if (current >= safeCeilingBytes) {
      return MemoryPressureStatus.criticalCeilingReached;
    }
    if (current >= warningBytes) {
      return MemoryPressureStatus.warningHighPressure;
    }
    return MemoryPressureStatus.normalSafe;
  }

  /// Pauses briefly to yield the microtask queue, giving the engine GC time to sweep.
  Future<void> yieldForGarbageCollection() async {
    await Future<void>.delayed(const Duration(milliseconds: 30));
  }

  /// Resets peak tracking for a new benchmark run.
  void resetPeak() {
    _peakObservedRssBytes = currentRssBytes;
  }
}

/// Status of device memory pressure.
enum MemoryPressureStatus {
  normalSafe,
  warningHighPressure,
  criticalCeilingReached;

  bool get shouldHaltBenchmark => this == MemoryPressureStatus.criticalCeilingReached;

  String get labelUz {
    switch (this) {
      case MemoryPressureStatus.normalSafe:
        return 'Normal (Xavfsiz)';
      case MemoryPressureStatus.warningHighPressure:
        return 'Ogohlantirish (Xotira bosimi yuqori)';
      case MemoryPressureStatus.criticalCeilingReached:
        return 'Kritik (Xotira chegarasi yetdi - OOM oldi olindi)';
    }
  }
}
