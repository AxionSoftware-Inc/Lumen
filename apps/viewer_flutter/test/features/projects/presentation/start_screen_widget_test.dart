import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/app/settings/app_settings_model.dart';
import 'package:viewer_flutter/src/app/settings/app_settings_theme.dart';
import 'package:viewer_flutter/src/core/presentation/design_system/arvela_brand.dart';
import 'package:viewer_flutter/src/features/projects/application/start_screen/saved_projects_repository.dart';
import 'package:viewer_flutter/src/features/projects/application/start_screen/start_screen_models.dart';
import 'package:viewer_flutter/src/features/projects/application/start_screen/start_screen_project_preview_repository.dart';
import 'package:viewer_flutter/src/features/projects/application/templates/start_screen_template_preferences.dart';
import 'package:viewer_flutter/src/features/projects/application/templates/start_screen_template_preferences_repository.dart';
import 'package:viewer_flutter/src/features/projects/presentation/start_screen.dart';

class _InMemoryTemplatePreferencesRepository
    implements StartScreenTemplatePreferencesRepository {
  StartScreenTemplatePreferences preferences =
      const StartScreenTemplatePreferences();

  @override
  Future<StartScreenTemplatePreferences> load() async => preferences;

  @override
  Future<void> save(StartScreenTemplatePreferences preferences) async {
    this.preferences = preferences;
  }
}

class _InMemoryPreviewRepository
    implements StartScreenProjectPreviewRepository {
  final Map<String, StartScreenProjectPreview> _previews = {};

  @override
  Map<String, StartScreenProjectPreview> get initialCachedPreviews => _previews;

  @override
  Future<Map<String, StartScreenProjectPreview>> load() async => _previews;

  @override
  Future<void> save(String key, StartScreenProjectPreview preview) async {
    _previews[key] = preview;
  }
}

class _InMemorySavedProjectsRepository implements SavedProjectsRepository {
  final List<SavedProjectSummary> _list = [];

  @override
  List<SavedProjectSummary> get initialCachedProjects => _list;

  @override
  Future<List<SavedProjectSummary>> list() async => _list;

  @override
  Future<void> delete(SavedProjectSummary entry) async {
    _list.removeWhere((e) => e.path == entry.path);
  }

  @override
  Future<String> readJson(SavedProjectSummary entry) async => '{}';

  @override
  Future<SavedProjectSummary> rename(SavedProjectSummary entry, String newName) async => entry;
}

void main() {
  testWidgets('StartScreen renders with Arvela design system and without viewcube icon on cards', (tester) async {
    final templatePrefs = _InMemoryTemplatePreferencesRepository();
    final previews = _InMemoryPreviewRepository();
    final savedProjects = _InMemorySavedProjectsRepository();

    await tester.pumpWidget(
      MaterialApp(
        theme: viewerThemeFor(AppThemeMode.light),
        home: StartScreen(
          onOpen: () {},
          onCreate: () {},
          onSelectTemplate: (_) {},
          onSettings: () {},
          templatePreferencesRepository: templatePrefs,
          projectPreviewRepository: previews,
          savedProjectsRepository: savedProjects,
        ),
      ),
    );

    await tester.pumpAndSettle();

    // Verify Arvela brand name is rendered
    expect(find.text(ArvelaBrand.name), findsOneWidget);
    expect(find.text(ArvelaBrand.releaseVersion), findsOneWidget);
    expect(find.text('Start a project'), findsOneWidget);

    // Verify template cards are shown
    expect(find.text('Default building'), findsOneWidget);

    // Verify that NO ViewCube icon or indicator exists on the cards
    // Neither text nor custom painted mini viewcube
    expect(find.text('ViewCube'), findsNothing);
    expect(find.byIcon(Icons.threed_rotation_outlined), findsNothing);

    // Verify that default view labels are completely removed from cards
    expect(find.text('{3D} Default View'), findsNothing);
    expect(find.text('3D Camera View'), findsNothing);
  });

  testWidgets('StartScreen warms missing saved project preview once and saves to repository', (tester) async {
    final templatePrefs = _InMemoryTemplatePreferencesRepository();
    final previews = _InMemoryPreviewRepository();
    final savedProjects = _InMemorySavedProjectsRepository();
    savedProjects._list.add(
      SavedProjectSummary(
        id: 'p1',
        name: 'My Test Villa',
        path: '/storage/villa.bim',
        modifiedAt: DateTime.now(),
      ),
    );

    var renderCount = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: viewerThemeFor(AppThemeMode.light),
        home: StartScreen(
          onOpen: () {},
          onCreate: () {},
          onSelectTemplate: (_) {},
          onSettings: () {},
          templatePreferencesRepository: templatePrefs,
          projectPreviewRepository: previews,
          savedProjectsRepository: savedProjects,
          onRenderSavedProjectPreview: (entry) async {
            renderCount++;
            return StartScreenProjectPreview(
              imageBytes: const <int>[1, 2, 3, 4],
              viewLabel: '3D Camera View',
              capturedAt: DateTime.now(),
            );
          },
        ),
      ),
    );

    // Initial pump
    await tester.pump();
    // Allow the warming delayed loop (60ms) to run
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();

    // Verify rendered once
    expect(renderCount, 1);
    // Verify saved in repository
    final saved = await previews.load();
    expect(saved['project-path:/storage/villa.bim'], isNotNull);
    expect(saved['project-path:/storage/villa.bim']!.imageBytes, const <int>[1, 2, 3, 4]);

    // Re-pumping should not re-render because it is already cached
    await tester.pump(const Duration(milliseconds: 100));
    expect(renderCount, 1);
  });
}

