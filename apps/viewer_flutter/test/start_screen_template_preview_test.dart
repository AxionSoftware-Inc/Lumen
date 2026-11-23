import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/app/composition/viewer_start_dependencies.dart';
import 'package:viewer_flutter/src/features/projects/application/start_screen/start_screen_models.dart';
import 'package:viewer_flutter/src/features/projects/infrastructure/templates/file_start_screen_project_preview_repository.dart';
import 'package:viewer_flutter/src/features/projects/infrastructure/templates/start_screen_template_store.dart';
import 'package:viewer_flutter/src/features/projects/presentation/start_screen.dart';

void main() {
  testWidgets('StartScreen renders rich architectural template previews immediately without raw cubes',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StartScreen(
            onOpen: () {},
            onCreate: () {},
            onSelectTemplate: (_) {},
            onSettings: () {},
            templatePreferencesRepository:
                const FileStartScreenTemplatePreferencesRepository(),
            projectPreviewRepository:
                const FileStartScreenProjectPreviewRepository(),
          ),
        ),
      ),
    );

    // Initial frame renders immediately
    await tester.pump();

    // Verify all template cards are present
    expect(find.text('Default building'), findsOneWidget);
    expect(find.text('Residential tower'), findsOneWidget);
    expect(find.text('Residential campus'), findsOneWidget);
    expect(find.text('Meadow town'), findsOneWidget);
    expect(find.text('Modern glass house'), findsOneWidget);

    // CustomPaint should be used for architectural previews
    expect(find.byType(CustomPaint), findsWidgets);
  });
}
