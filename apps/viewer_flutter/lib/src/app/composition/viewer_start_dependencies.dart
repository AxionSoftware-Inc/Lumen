import '../../core/application/engine/viewer_project_session.dart';
import '../../features/projects/application/start_screen/project_open_document_picker.dart';
import '../../features/projects/application/start_screen/saved_projects_repository.dart';
import '../../features/projects/application/start_screen/start_screen_recovery_repository.dart';
import '../../features/projects/application/start_screen/start_screen_project_preview_repository.dart';
import '../../features/projects/application/templates/start_screen_template_preferences_repository.dart';
import '../../features/projects/infrastructure/import/file_project_open_document_picker.dart';
import '../../features/projects/infrastructure/persistence/file_saved_projects_repository.dart';
import '../../features/projects/infrastructure/recovery/file_start_screen_recovery_repository.dart';
import '../../features/projects/infrastructure/templates/file_start_screen_project_preview_repository.dart';
import '../../features/projects/infrastructure/templates/start_screen_template_store.dart';
import '../../features/sync/application/sync_coordinator_service.dart';
import '../../platform/native_engine/native_viewer_session_factory.dart';

/// Composition-owned adapters used before a workspace is opened.
///
/// The start UI receives application ports only; platform file selectors,
/// recovery storage and preference persistence are assembled here.
final class ViewerStartDependencies {
  const ViewerStartDependencies({
    required this.projectPicker,
    required this.recovery,
    required this.projectPreviews,
    required this.templatePreferences,
    this.savedProjects = const FileSavedProjectsRepository(),
    this.sessionFactory,
    this.syncCoordinator,
  });

  factory ViewerStartDependencies.production({
    required String projectLabel,
    SyncCoordinatorService? syncCoordinator,
  }) =>
      ViewerStartDependencies(
        projectPicker: FileProjectOpenDocumentPicker(label: projectLabel),
        recovery: FileStartScreenRecoveryRepository(),
        projectPreviews: const FileStartScreenProjectPreviewRepository(),
        templatePreferences:
            const FileStartScreenTemplatePreferencesRepository(),
        savedProjects: const FileSavedProjectsRepository(),
        sessionFactory: NativeViewerSessionFactory(),
        syncCoordinator: syncCoordinator ?? SyncCoordinatorService(),
      );

  final ProjectOpenDocumentPicker projectPicker;
  final StartScreenRecoveryRepository recovery;
  final StartScreenProjectPreviewRepository projectPreviews;
  final StartScreenTemplatePreferencesRepository templatePreferences;
  final SavedProjectsRepository savedProjects;
  final ViewerSessionFactory<ViewerEngineSession>? sessionFactory;
  final SyncCoordinatorService? syncCoordinator;
}

