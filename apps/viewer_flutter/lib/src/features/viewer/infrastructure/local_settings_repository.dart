import '../../../app/settings/app_settings_model.dart';
import '../../../app/settings/app_settings_store.dart';
import '../application/viewer_ports.dart';

final class LocalSettingsRepository implements SettingsRepository {
  const LocalSettingsRepository();

  @override
  Future<ViewerAppSettings> load() => ViewerAppSettingsStore.load();

  @override
  Future<void> save(ViewerAppSettings settings) =>
      ViewerAppSettingsStore.save(settings);
}
