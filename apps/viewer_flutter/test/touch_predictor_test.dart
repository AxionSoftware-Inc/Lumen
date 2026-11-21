import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_touch_predictor.dart';

void main() {
  group('BimTouchPredictor', () {
    test('returns exact initial point without prediction', () {
      final predictor = BimTouchPredictor();
      const initialPos = Offset(100.0, 100.0);
      const initialTime = Duration(milliseconds: 0);

      final result = predictor.predict(
        position: initialPos,
        timestamp: initialTime,
      );

      expect(result, equals(initialPos));
    });

    test('predicts ahead in the direction of motion', () {
      final predictor = BimTouchPredictor(
        lookaheadDuration: const Duration(milliseconds: 16),
      );

      // Start at (100, 100) at t=0
      predictor.predict(
        position: const Offset(100.0, 100.0),
        timestamp: const Duration(milliseconds: 0),
      );

      // Move rightward to (110, 100) at t=16ms (speed = 10px / 0.016s = 625 px/s)
      final predicted = predictor.predict(
        position: const Offset(110.0, 100.0),
        timestamp: const Duration(milliseconds: 16),
      );

      // Predicted X should be strictly greater than 110.0 (extrapolated ahead)
      expect(predicted.dx, greaterThan(110.0));
      // Predicted Y should stay near 100.0 (no vertical velocity)
      expect(predicted.dy, closeTo(100.0, 0.01));
    });

    test('suppresses jitter when velocity is below threshold', () {
      final predictor = BimTouchPredictor(
        minVelocityThreshold: 20.0,
      );

      predictor.predict(
        position: const Offset(100.0, 100.0),
        timestamp: const Duration(milliseconds: 0),
      );

      // Tiny micro-movement: 0.1px in 50ms (velocity = 2 px/s < threshold)
      final predicted = predictor.predict(
        position: const Offset(100.1, 100.0),
        timestamp: const Duration(milliseconds: 50),
      );

      expect(predicted, equals(const Offset(100.1, 100.0)));
    });

    test('clamps maximum prediction distance during sudden large jumps', () {
      final predictor = BimTouchPredictor(
        maxPredictionDistance: 30.0,
      );

      predictor.predict(
        position: const Offset(100.0, 100.0),
        timestamp: const Duration(milliseconds: 0),
      );

      // Massive jump: 500px in 16ms
      final predicted = predictor.predict(
        position: const Offset(600.0, 100.0),
        timestamp: const Duration(milliseconds: 16),
      );

      final delta = (predicted - const Offset(600.0, 100.0)).distance;
      expect(delta, lessThanOrEqualTo(30.0001));
    });

    test('reset clears internal velocity history', () {
      final predictor = BimTouchPredictor();

      predictor.predict(
        position: const Offset(100.0, 100.0),
        timestamp: const Duration(milliseconds: 0),
      );
      predictor.predict(
        position: const Offset(150.0, 100.0),
        timestamp: const Duration(milliseconds: 16),
      );

      predictor.reset();

      // Next point after reset acts as a brand new initial touch
      final fresh = predictor.predict(
        position: const Offset(300.0, 300.0),
        timestamp: const Duration(milliseconds: 100),
      );
      expect(fresh, equals(const Offset(300.0, 300.0)));
    });
  });
}
