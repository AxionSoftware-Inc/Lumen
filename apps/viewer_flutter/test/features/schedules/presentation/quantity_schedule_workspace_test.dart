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
      'QuantityScheduleWorkspace renders pure table without nested tabs or clutter',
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

    // Verify quantities table content is rendered immediately as a DataTable
    expect(find.byType(DataTable), findsOneWidget);
    expect(find.text('Devorlar soni (Walls count)'), findsOneWidget);
    expect(find.text('Beton poydevor / orayopma (Concrete)'), findsOneWidget);
    expect(find.text('JAMI SMETA BAHOSI'), findsOneWidget);

    // Verify there are NO inner nested tab bars or filter chips
    expect(find.byType(SegmentedButton<ProjectScheduleKind>), findsNothing);
    expect(find.byType(DropdownButton<int?>), findsNothing);
    expect(find.byType(TextField), findsNothing);

    // Test Room schedule renders table cleanly
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: QuantityScheduleWorkspace(
            scene: scene,
            kind: ProjectScheduleKind.rooms,
            csvExportService:
                const ScheduleCsvExportService(_FakeExportPort()),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(DataTable), findsOneWidget);
    expect(find.text('Xona nomi'), findsOneWidget);
    expect(find.text('Maydoni (m²)'), findsOneWidget);

    // Test Wall schedule renders table cleanly
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: QuantityScheduleWorkspace(
            scene: scene,
            kind: ProjectScheduleKind.walls,
            csvExportService:
                const ScheduleCsvExportService(_FakeExportPort()),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(DataTable), findsOneWidget);
    expect(find.text('Qalinlik (mm)'), findsOneWidget);
    expect(find.text('Hajmi (m³)'), findsOneWidget);
  });
}
