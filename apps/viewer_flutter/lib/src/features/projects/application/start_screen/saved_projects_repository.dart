import 'start_screen_models.dart';

/// Contract for discovering and managing user-saved BIM projects.
abstract interface class SavedProjectsRepository {
  /// Synchronously returns saved projects cached in memory during this session.
  List<SavedProjectSummary> get initialCachedProjects;

  /// Lists all persistently saved user projects, ordered by modification date descending.
  Future<List<SavedProjectSummary>> list();

  /// Reads the complete serialized JSON content of a saved project.
  Future<String> readJson(SavedProjectSummary entry);

  /// Permanently removes a saved project file from local storage.
  Future<void> delete(SavedProjectSummary entry);

  /// Renames a saved project file.
  Future<SavedProjectSummary> rename(SavedProjectSummary entry, String newName);
}
