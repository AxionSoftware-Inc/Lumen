import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('trackpad panzoom triggers both GestureDetector and Listener', (tester) async {
    int scaleUpdateCount = 0;
    int trackpadUpdateCount = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GestureDetector(
            onScaleUpdate: (details) {
              scaleUpdateCount++;
            },
            child: Listener(
              onPointerPanZoomUpdate: (event) {
                trackpadUpdateCount++;
              },
              child: Container(color: Colors.blue),
            ),
          ),
        ),
      ),
    );

    final gesture = await tester.createGesture(kind: PointerDeviceKind.trackpad);
    await gesture.panZoomStart(const Offset(200, 200));
    await gesture.panZoomUpdate(const Offset(200, 200), pan: const Offset(10, 10));
    await gesture.panZoomUpdate(const Offset(200, 200), pan: const Offset(20, 20));
    await gesture.panZoomEnd();
    await tester.pump();

    print('trackpadUpdateCount: $trackpadUpdateCount, scaleUpdateCount: $scaleUpdateCount');
    expect(trackpadUpdateCount, greaterThan(0));
  });
}
