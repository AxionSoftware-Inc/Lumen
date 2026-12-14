import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/visualization_lighting_panel.dart';

void main() {
  testWidgets('solar drag changes both axes and commits on release', (
    tester,
  ) async {
    final lighting = ViewportLighting();
    var previews = 0;
    final commits = <bool>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.topRight,
          child: SizedBox(
            width: 320,
            height: 420,
            child: VisualizationLightingPanel(
              values: lighting,
              exterior: true,
              onPreview: () => previews++,
              onCommit: commits.add,
              onGround: (_) {},
              onBackgroundCity: (_) {},
            ),
          ),
        ),
      ),
    ));
    final dome = tester.getRect(find.byType(SolarHemisphere));
    final gesture =
        await tester.startGesture(dome.center + const Offset(0, -24));
    await gesture.moveTo(dome.center + const Offset(48, 0));
    await tester.pump();
    expect(previews, greaterThan(0));
    expect(commits, isEmpty);
    expect(lighting.azimuth, closeTo(90, .01));
    expect(lighting.altitude, closeTo(13.5, .01));
    await gesture.up();
    await tester.pump();
    expect(commits, [true]);

    await tester.tap(find.text('Osmon'));
    await tester.pumpAndSettle();
    expect(find.byType(SolarHemisphere), findsNothing);
    expect(find.text('Bulutlar'), findsOneWidget);
    await tester.tap(find.text('Muhit'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Qish'));
    await tester.pumpAndSettle();
    expect(lighting.season, 'winter');
    expect(lighting.altitude, closeTo(13.5, .01));
    expect(tester.takeException(), isNull);
  });
}
