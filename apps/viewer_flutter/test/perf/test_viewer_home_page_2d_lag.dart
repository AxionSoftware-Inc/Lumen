import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/viewer_app.dart';

void main() {
  testWidgets('measure ViewerApp 2D plan pan and zoom latency', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 2.0;

    await tester.pumpWidget(
      const ViewerApp(preferEngineBackedBundledSample: true),
    );

    // Wait for project to load
    await tester.pump();
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    print('ViewerApp initialized.');

    // Test trackpad pan
    final gesture = await tester.createGesture(kind: PointerDeviceKind.trackpad);
    await gesture.panZoomStart(const Offset(500, 400));
    
    final sw = Stopwatch()..start();
    var frameCount = 0;
    for (var i = 0; i < 60; i++) {
      await gesture.panZoomUpdate(
        const Offset(500, 400),
        pan: Offset(i * 2.0, i * 1.5),
      );
      await tester.pump(const Duration(milliseconds: 16));
      frameCount++;
    }
    await gesture.panZoomEnd();
    sw.stop();
    print('Trackpad 2D pan: $frameCount frames took ${sw.elapsedMilliseconds} ms (${sw.elapsedMilliseconds / frameCount} ms/frame)');

    // Test trackpad pinch zoom
    await gesture.panZoomStart(const Offset(500, 400));
    sw.reset();
    sw.start();
    frameCount = 0;
    for (var i = 0; i < 60; i++) {
      await gesture.panZoomUpdate(
        const Offset(500, 400),
        scale: 1.0 + i * 0.01,
      );
      await tester.pump(const Duration(milliseconds: 16));
      frameCount++;
    }
    await gesture.panZoomEnd();
    sw.stop();
    print('Trackpad 2D zoom: $frameCount frames took ${sw.elapsedMilliseconds} ms (${sw.elapsedMilliseconds / frameCount} ms/frame)');

    // Test mouse drag pan (with middle click)
    final mouseGesture = await tester.createGesture(kind: PointerDeviceKind.mouse, buttons: kMiddleMouseButton);
    await mouseGesture.down(const Offset(500, 400));
    sw.reset();
    sw.start();
    frameCount = 0;
    for (var i = 0; i < 60; i++) {
      await mouseGesture.moveTo(Offset(500 + i * 2.0, 400 + i * 1.5));
      await tester.pump(const Duration(milliseconds: 16));
      frameCount++;
    }
    await mouseGesture.up();
    sw.stop();
    print('Mouse middle-drag 2D pan: $frameCount frames took ${sw.elapsedMilliseconds} ms (${sw.elapsedMilliseconds / frameCount} ms/frame)');

    // Test mouse drag with primary button (left click)
    final leftClickGesture = await tester.createGesture(kind: PointerDeviceKind.mouse, buttons: kPrimaryMouseButton);
    await leftClickGesture.down(const Offset(500, 400));
    sw.reset();
    sw.start();
    frameCount = 0;
    for (var i = 0; i < 60; i++) {
      await leftClickGesture.moveTo(Offset(500 + i * 2.0, 400 + i * 1.5));
      await tester.pump(const Duration(milliseconds: 16));
      frameCount++;
    }
    await leftClickGesture.up();
    sw.stop();
    print('Mouse left-drag: $frameCount frames took ${sw.elapsedMilliseconds} ms (${sw.elapsedMilliseconds / frameCount} ms/frame)');
  });
}
