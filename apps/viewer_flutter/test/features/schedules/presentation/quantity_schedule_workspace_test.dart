import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_models.dart';
import 'package:viewer_flutter/src/features/schedules/application/schedule_csv_export_service.dart';
import 'package:viewer_flutter/src/features/schedules/presentation/quantity_schedule_dialog.dart';

class _FakeExportPort implements ScheduleCsvExportPort {
  const _FakeExportPort();

  @override
  Future<String?> saveTextFile({
    required String suggestedName,
    required String contents,
  }) async =>
      suggestedName;
}

void main() {
  late RenderScene scene;

  setUpAll(() {
    final parsed = parseRenderSceneJson(
      File('assets/render_scene.json').readAsStringSync(),
      source: 'assets/render_scene.json',
    );
    scene = parsed.scene!;
  });

  testWidgets(
      'QuantityScheduleWorkspace renders quantities takeoff without layout overflow',
      (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: QuantityScheduleWorkspace(
            scene: scene,
            kind: ProjectScheduleKind.quantities,
            csvExportService:
                const ScheduleCsvExportService(_FakeExportPort()),
          ),
        ),
      ),
    );
    await tester.pump();

    // Verify Title and Subtitle are present
    expect(
      find.text('Hajmlar va smeta (Quantity takeoff)'),
      findsOneWidget,
    );
    // Verify quantities table content is rendered immediately
    expect(
      find.text('Devorlar soni (Walls count)'),
      findsOneWidget,
    );
    expect(
      find.text('Beton poydevor / orayopma (Concrete)'),
      findsOneWidget,
    );

    // Switch to rooms schedule
    await tester.tap(find.text('Xonalar'));
    await tester.pump();
    expect(
      find.text('Xonalar eksplikattsiyasi (Room schedule)'),
      findsOneWidget,
    );

    // Switch to wall schedule
    await tester.tap(
      find.descendant(
        of: find.byType(SegmentedButton<ProjectScheduleKind>),
        matching: find.text('Devorlar'),
      ),
    );
    await tester.pump();
    expect(
      find.text('Devorlar vedomosti (Wall schedule)'),
      findsOneWidget,
    );
  });
}
