import 'dart:isolate';

import '../../../core/application/render_scene/render_scene_models.dart';
import '../../../core/application/render_scene/render_scene_room_analysis.dart';
import '../../viewer/application/runtime/bim_compact_instance_store.dart';
import 'bim_compact_estimator.dart';
import 'render_scene_estimator.dart';

/// Lazy result used only by schedule/quantity surfaces.
final class QuantityScheduleResult {
  const QuantityScheduleResult({
    required this.detectedScene,
    required this.summary,
  });

  final RenderScene detectedScene;
  final RenderSceneEstimateSummary summary;
}

/// Keeps BIM analytics out of the viewport lifecycle.
///
/// SCHEDULE APPLICATION OWNERSHIP: nothing is calculated until a schedule or
/// quantity surface explicitly asks for [forScene]. The first request runs in
/// a worker isolate and is cached by immutable RenderScene identity. This
/// policy must not leak back into camera/render lifecycle code.
final class QuantityScheduleService {
  QuantityScheduleService._();

  static final Expando<Future<QuantityScheduleResult>> _cache =
      Expando<Future<QuantityScheduleResult>>('quantity_schedule_cache');

  static Future<QuantityScheduleResult> forScene(
    RenderScene scene, {
    bool refresh = false,
    RenderScene Function(RenderScene scene)? roomDetector,
  }) {
    if (!refresh && roomDetector == null) {
      final cached = _cache[scene];
      if (cached != null) return cached;
    }

    final future = () async {
      if (roomDetector != null) {
        final hasRooms = scene.objects.any((o) => o.kindKey == 'room');
        final detected = hasRooms ? scene : roomDetector(scene);
        final compact = BimCompactInstanceStore.fromScene(detected);
        final summary = BimCompactEstimator.summarize(compact);
        return QuantityScheduleResult(
          detectedScene: detected,
          summary: summary,
        );
      }
      try {
        return await Isolate.run<QuantityScheduleResult>(() {
          final hasRooms = scene.objects.any((o) => o.kindKey == 'room');
          final detected =
              hasRooms ? scene : RenderSceneRoomDetector.detectRooms(scene);
          final compact = BimCompactInstanceStore.fromScene(detected);
          final summary = BimCompactEstimator.summarize(compact);
          return QuantityScheduleResult(
            detectedScene: detected,
            summary: summary,
          );
        });
      } catch (_) {
        final hasRooms = scene.objects.any((o) => o.kindKey == 'room');
        final detected =
            hasRooms ? scene : RenderSceneRoomDetector.detectRooms(scene);
        final compact = BimCompactInstanceStore.fromScene(detected);
        final summary = BimCompactEstimator.summarize(compact);
        return QuantityScheduleResult(
          detectedScene: detected,
          summary: summary,
        );
      }
    }();
    if (roomDetector == null) {
      _cache[scene] = future;
    }
    return future;
  }
}
