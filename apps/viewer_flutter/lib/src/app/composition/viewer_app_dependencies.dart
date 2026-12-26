import '../../features/viewer/application/viewer_ports.dart';
import '../../features/viewer/infrastructure/local_settings_repository.dart';
import '../../features/viewer/infrastructure/local_viewer_project_repository.dart';
import '../../features/viewer/infrastructure/method_channel_viewport_gateway.dart';

/// Composition root wiring infrastructure adapters behind viewer application ports.
final class ViewerAppDependencies {
  const ViewerAppDependencies({
    required this.projectRepository,
    required this.libraryAssetPicker,
    required this.settingsRepository,
    required this.createViewportGateway,
  });

  factory ViewerAppDependencies.live() {
    const projectRepo = LocalViewerProjectRepository();
    return const ViewerAppDependencies(
      projectRepository: projectRepo,
      libraryAssetPicker: projectRepo,
      settingsRepository: LocalSettingsRepository(),
      createViewportGateway: MethodChannelViewportGateway.new,
    );
  }

  final ViewerProjectRepository projectRepository;
  final LibraryAssetFilePicker libraryAssetPicker;
  final SettingsRepository settingsRepository;
  final ViewportChannelGateway Function() createViewportGateway;
}
