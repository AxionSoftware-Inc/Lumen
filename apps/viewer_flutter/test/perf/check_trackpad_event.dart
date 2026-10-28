import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('check trackpad event fields', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Listener(
            onPointerPanZoomUpdate: (event) {
              print('EVENT pan: ${event.pan}, panDelta: ${event.panDelta}, scale: ${event.scale}');
            },
            child: Container(color: Colors.red),
          ),
        ),
      ),
    );

    final gesture = await tester.createGesture(kind: PointerDeviceKind.trackpad);
    await gesture.panZoomStart(const Offset(100, 100));
    await gesture.panZoomUpdate(const Offset(100, 100), pan: const Offset(10, 10));
    await gesture.panZoomUpdate(const Offset(100, 100), pan: const Offset(25, 20));
    await gesture.panZoomEnd();
  });
}
