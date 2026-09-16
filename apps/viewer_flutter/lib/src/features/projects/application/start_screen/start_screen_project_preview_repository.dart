import 'package:meta/meta.dart';

/// The lightweight visual snapshot shown on a project/template card.
///
/// The image is captured when a project leaves the workspace. Keeping the
/// snapshot separate from the project document means the start screen never
/// has to parse or render a full model just to populate its cards.
@immutable
final class StartScreenProjectPreview {
  const StartScreenProjectPreview({
    required this.imageBytes,
    required this.viewLabel,
    required this.capturedAt,
  });

  final List<int> imageBytes;
  final String viewLabel;
  final DateTime capturedAt;
}

/// Persistence boundary for the visual previews used by the start screen.
///
/// The start flow depends on this semantic contract only; file naming and
/// storage details stay in the projects infrastructure layer.
abstract interface class StartScreenProjectPreviewRepository {
  Future<Map<String, StartScreenProjectPreview>> load();

  Future<void> save(
    String projectKey,
    StartScreenProjectPreview preview,
  );
}
