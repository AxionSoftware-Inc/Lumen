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
    this.viewId,
    this.viewKind,
    this.viewLevelId,
    this.viewProjectionMode,
  });

  final List<int> imageBytes;
  final String viewLabel;
  final DateTime capturedAt;
  // The last active view is stored beside the optional bitmap so project
  // entry can restore one view instead of recreating every default tab.
  final String? viewId;
  final String? viewKind;
  final int? viewLevelId;
  final String? viewProjectionMode;
}

/// Persistence boundary for the visual previews used by the start screen.
///
/// The start flow depends on this semantic contract only; file naming and
/// storage details stay in the projects infrastructure layer.
abstract interface class StartScreenProjectPreviewRepository {
  Map<String, StartScreenProjectPreview> get initialCachedPreviews;

  Future<Map<String, StartScreenProjectPreview>> load();

  Future<void> save(
    String projectKey,
    StartScreenProjectPreview preview,
  );
}
