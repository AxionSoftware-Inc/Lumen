import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'benchmark/bim_performance_benchmark.dart';
import 'package:viewer_flutter/src/platform/native_engine/ffi/tbe_ffi.dart';

void main() {
  group('BIM Hardware & Memory Safety Benchmark Suite', () {
    test('DeviceMemoryGuard prevents OOM and halts gracefully under memory pressure', () {
      final baseGuard = DeviceMemoryGuard();
      final currentMb = baseGuard.currentRssMb.toInt();

      final guard = DeviceMemoryGuard(
        tier: DeviceHardwareTier.tablet4GB,
        customCeilingMb: currentMb + 50, // 50MB above current RSS
      );

      expect(guard.tier, equals(DeviceHardwareTier.tablet4GB));

      // Attempting to allocate 200MB (well above current + 50MB) must be rejected
      expect(guard.canSafelyAllocateBytes(200 * 1024 * 1024), isFalse);

      // Attempting to allocate a normal small chunk (1KB) must be accepted
      expect(guard.canSafelyAllocateBytes(1024), isTrue);
    });

    test('BimBenchmarkSuite executes safely on a 6GB tablet profile', () async {
      final api = TbeViewerApi.load();
      final repo = ViewerRepository(api);

      // Load starter architectural template
      final template = await repo.createShowcaseTemplate(templateKind: 0);
      expect(template.scene, isNotNull);
      final scene = template.scene!;

      final guard = DeviceMemoryGuard(tier: DeviceHardwareTier.tablet6GB);
      final suite = BimBenchmarkSuite(memoryGuard: guard);

      // Look for standard sample IFC files
      final ifcDir = Directory('../../sample_imports/standard_ifc');
      final ifcFiles = ifcDir.existsSync()
          ? ifcDir
              .listSync()
              .whereType<File>()
              .where((f) => f.path.endsWith('.ifc'))
              .map((f) => f.path)
              .toList()
          : <String>[];

      final report = await suite.runFullBenchmark(
        testScene: scene,
        ifcFilePaths: ifcFiles,
        onImportIfc: (path) async {
          await repo.loadFromIfc(ifcPath: path);
          final current = await repo.currentRenderScene();
          return current.scene?.objects.length ?? 0;
        },
        testFrameCount: 40,
      );

      // Assertions for safety and valid metrics
      expect(report.hardwareScore, greaterThanOrEqualTo(10));
      expect(report.isMemoryHealthy, isTrue);
      expect(report.peakRssMb, lessThanOrEqualTo(guard.tier.safeMemoryCeilingMb.toDouble()));
      expect(report.frameResult, isNotNull);
      expect(report.frameResult!.effectiveFps, greaterThan(1.0));

      // Output informative benchmark results
      print('\n======================================================');
      print('       BIM MOBILE HARDWARE BENCHMARK REPORT          ');
      print('======================================================');
      print('Qurilma profili:           ${report.hardwareTier.labelUz}');
      print('Hardware Score:            ${report.hardwareScore} / 100');
      print('Sinov davomiyligi:         ${report.totalBenchmarkDurationMs.toStringAsFixed(1)} ms');
      print('Boshlang\'ich RAM (RSS):     ${report.initialRssMb.toStringAsFixed(1)} MB');
      print('Cho\'qqi RAM sarfi (Peak):   ${report.peakRssMb.toStringAsFixed(1)} MB');
      print('Xavfsiz RAM byudjeti:      ${report.safeMemoryCeilingMb} MB');
      print('Xotira holati:             ${report.isMemoryHealthy ? "XAVFSIZ (OOM xavfi yo'q)" : "XOTIRA TO'LDI"}');

      if (report.frameResult != null) {
        final fr = report.frameResult!;
        print('------------------------------------------------------');
        print('2D Kadr Renderlash Unumdorligi:');
        print('  O\'rtacha kadr vaqti:     ${fr.averageFrameMs.toStringAsFixed(2)} ms');
        print('  95% kadr vaqti (P95):     ${fr.p95FrameMs.toStringAsFixed(2)} ms');
        print('  99% kadr vaqti (P99):     ${fr.p99FrameMs.toStringAsFixed(2)} ms');
        print('  Haqiqiy tezlik:           ~${fr.effectiveFps.round()} FPS');
        print('  60 FPS planshet talabi:   ${fr.is60FpsCapable ? "BAJARILDI (Silliq 60Hz)" : "OPTIMIZATSIYA KERAK"}');
        print('  120 FPS flagman talabi:   ${fr.is120FpsCapable ? "BAJARILDI (Ultra 120Hz)" : "60Hz rejim tavsiya"}');
      }

      if (report.ifcResults.isNotEmpty) {
        print('------------------------------------------------------');
        print('IFC Import Unumdorligi:');
        for (final ifc in report.ifcResults) {
          print('  [${ifc.fileName}]: ${ifc.elementCount} elem, ${ifc.importDurationMs.toStringAsFixed(1)} ms (${ifc.throughputEntitiesPerSec.toStringAsFixed(0)} elem/sec)');
        }
      }

      print('------------------------------------------------------');
      print('Xulosa: ${report.summaryUz}');
      print('======================================================\n');
    });
  });
}
