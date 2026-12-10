import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/app/settings/app_settings_model.dart';
import 'package:viewer_flutter/src/app/settings/app_settings_theme.dart';
import 'package:viewer_flutter/src/core/application/engine/viewer_project_gateway.dart';
import 'package:viewer_flutter/src/features/projects/application/project_persistence_service.dart';
import 'package:viewer_flutter/src/features/projects/presentation/export/bim_export_dialog.dart';
import 'package:viewer_flutter/src/features/projects/presentation/import/import_action_modal.dart';

class _FakeSavePathResolver implements ProjectSavePathResolver {
  @override
  Future<String> savePath(
    ViewerProjectGateway repository, {
    String? customProjectName,
  }) async =>
      '/tmp/test.tbe.bin';
}

void main() {
  testWidgets('BimExportDialog renders minimalist tablet UI and switches formats',
      (tester) async {
    tester.view.physicalSize = const Size(1024, 768);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      MaterialApp(
        theme: viewerThemeFor(AppThemeMode.light),
        home: Scaffold(
          body: BimExportDialog(
            projectName: 'Kanso Villa',
            scene: null,
            projectPersistence: ProjectPersistenceService(
              repository: () => null,
              engineEnabled: () => false,
              savePathResolver: _FakeSavePathResolver(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Eksport'), findsOneWidget);
    expect(find.text('Fayl nomi'), findsOneWidget);
    expect(find.text('Qamrov'), findsOneWidget);
    expect(find.text('Eksport (.ifc)'), findsOneWidget);

    // Switch to PDF (no extra unit/parameter clutter)
    await tester.tap(find.text('.pdf'));
    await tester.pumpAndSettle();

    expect(find.text('Eksport (.pdf)'), findsOneWidget);
    expect(find.text('Parametrlar'), findsNothing);
    expect(find.text('Birlik'), findsNothing);
  });

  testWidgets('ImportActionModal renders minimalist categories and fires choice',
      (tester) async {
    ImportActionChoice? picked;

    await tester.pumpWidget(
      MaterialApp(
        theme: viewerThemeFor(AppThemeMode.light),
        home: Scaffold(
          body: ImportActionModal(
            hasActiveProject: true,
            onSelect: (choice) => picked = choice,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('3D Model'), findsOneWidget);
    expect(find.text('CAD Chizma'), findsOneWidget);
    expect(find.text('Taglik rasm'), findsOneWidget);

    await tester.tap(find.text('Qavatga qo‘shish'));
    await tester.pumpAndSettle();

    expect(picked, ImportActionChoice.cadAddToProject);
  });
}
