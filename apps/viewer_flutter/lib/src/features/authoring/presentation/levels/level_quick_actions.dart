import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../application/authoring_command_service.dart';

/// Business logic helper for high-level Level operations in Arvela BIM.
class LevelQuickActions {
  const LevelQuickActions._();

  /// Sorts levels by elevation ascending (lowest to highest).
  static List<RenderSceneLevel> sortAscending(List<RenderSceneLevel> levels) {
    return List<RenderSceneLevel>.from(levels)
      ..sort((a, b) => a.elevationMeters.compareTo(b.elevationMeters));
  }

  /// Sorts levels by elevation descending (highest to lowest, as seen in storey diagrams).
  static List<RenderSceneLevel> sortDescending(List<RenderSceneLevel> levels) {
    return List<RenderSceneLevel>.from(levels)
      ..sort((a, b) => b.elevationMeters.compareTo(a.elevationMeters));
  }

  /// Calculates the floor-to-floor storey height for a given level.
  /// If there is an upper level, returns (upperLevel.elevation - level.elevation).
  /// If this is the topmost level, returns level.defaultWallHeightMeters.
  static double getStoreyHeight(RenderSceneLevel level, List<RenderSceneLevel> allLevels) {
    final sorted = sortAscending(allLevels);
    for (int i = 0; i < sorted.length; i++) {
      if (sorted[i].levelId == level.levelId) {
        if (i + 1 < sorted.length) {
          final diff = sorted[i + 1].elevationMeters - level.elevationMeters;
          if (diff > 1e-4) return diff;
        }
        break;
      }
    }
    return level.defaultWallHeightMeters > 0 ? level.defaultWallHeightMeters : 3.2;
  }

  /// 1-Click action: Duplicates [sourceLevelId], creates a new level directly above it,
  /// and clones all elements (walls, doors, windows, slabs) onto the new level.
  static Future<RenderSceneLoadResult?> duplicateLevelWithContents({
    required RenderScene scene,
    required int sourceLevelId,
    required AuthoringCommandService authoringCommands,
    String? newName,
    double? storeyHeight,
  }) async {
    final sourceLevel = scene.levelById(sourceLevelId);
    if (sourceLevel == null) return null;

    final height = storeyHeight ?? getStoreyHeight(sourceLevel, scene.levels);
    final targetElevation = sourceLevel.elevationMeters + height;
    final name = newName ?? 'Level ${scene.levels.length + 1}';

    // 1. Create the new level in engine
    final createResult = await authoringCommands.createLevel(
      name: name,
      elevationMeters: targetElevation,
      defaultWallHeightMeters: height,
    );

    final updatedScene = createResult.scene;
    if (updatedScene == null) {
      return createResult;
    }

    // 2. Identify the newly created level ID
    final knownIds = scene.levels.map((l) => l.levelId).toSet();
    final createdLevel = updatedScene.levels.firstWhere(
      (l) => !knownIds.contains(l.levelId),
      orElse: () => updatedScene.levels.last,
    );

    // 3. Clone elements from source level to the new target level
    final copyResult = await authoringCommands.copyLevelElements(
      sourceLevelId: sourceLevelId,
      targetLevelIds: <int>[createdLevel.levelId],
    );

    return copyResult;
  }

  /// Creates a new level above an existing reference level.
  static Future<RenderSceneLoadResult?> createLevelAbove({
    required RenderScene scene,
    required int referenceLevelId,
    required AuthoringCommandService authoringCommands,
    String? name,
    double? offsetMeters,
  }) async {
    final ref = scene.levelById(referenceLevelId);
    if (ref == null) return null;

    final offset = offsetMeters ?? getStoreyHeight(ref, scene.levels);
    final elevation = ref.elevationMeters + offset;
    final levelName = name ?? 'Level ${scene.levels.length + 1}';

    return authoringCommands.createLevel(
      name: levelName,
      elevationMeters: elevation,
      defaultWallHeightMeters: offset,
    );
  }

  /// Creates a new level below an existing reference level (e.g. basement/podval).
  static Future<RenderSceneLoadResult?> createLevelBelow({
    required RenderScene scene,
    required int referenceLevelId,
    required AuthoringCommandService authoringCommands,
    String? name,
    double? offsetMeters,
  }) async {
    final ref = scene.levelById(referenceLevelId);
    if (ref == null) return null;

    final offset = offsetMeters ?? ref.defaultWallHeightMeters;
    final elevation = ref.elevationMeters - offset;
    final levelName = name ?? 'Basement ${scene.levels.length + 1}';

    return authoringCommands.createLevel(
      name: levelName,
      elevationMeters: elevation,
      defaultWallHeightMeters: offset,
    );
  }

  /// Updates a level's elevation. If [cascade] is true, shifts all upper levels
  /// in the proper order to prevent wall constraint inversions.
  static Future<RenderSceneLoadResult?> updateLevelWithCascade({
    required RenderScene scene,
    required int levelId,
    required double newElevation,
    required bool cascade,
    required AuthoringCommandService authoringCommands,
    String? newName,
    double? newDefaultWallHeight,
  }) async {
    final currentLevel = scene.levelById(levelId);
    if (currentLevel == null) return null;

    final delta = newElevation - currentLevel.elevationMeters;
    final name = newName ?? currentLevel.name;
    final wallHeight = newDefaultWallHeight ?? currentLevel.defaultWallHeightMeters;

    if (!cascade || delta.abs() < 1e-5) {
      return authoringCommands.updateLevel(
        levelId: levelId,
        name: name,
        elevationMeters: newElevation,
        defaultWallHeightMeters: wallHeight,
      );
    }

    final upperLevels = scene.levels
        .where((l) => l.elevationMeters > currentLevel.elevationMeters + 1e-4)
        .toList()
      ..sort((a, b) => a.elevationMeters.compareTo(b.elevationMeters));

    RenderSceneLoadResult? lastResult;

    if (delta > 0) {
      // Shifting UP: Shift upper levels from top to bottom first to keep them above
      for (final lvl in upperLevels.reversed) {
        lastResult = await authoringCommands.moveLevelElevation(
          levelId: lvl.levelId,
          elevationMeters: lvl.elevationMeters + delta,
        );
      }
      lastResult = await authoringCommands.updateLevel(
        levelId: levelId,
        name: name,
        elevationMeters: newElevation,
        defaultWallHeightMeters: wallHeight,
      );
    } else {
      // Shifting DOWN: Shift target level down first, then shift upper levels from bottom to top
      lastResult = await authoringCommands.updateLevel(
        levelId: levelId,
        name: name,
        elevationMeters: newElevation,
        defaultWallHeightMeters: wallHeight,
      );
      for (final lvl in upperLevels) {
        lastResult = await authoringCommands.moveLevelElevation(
          levelId: lvl.levelId,
          elevationMeters: lvl.elevationMeters + delta,
        );
      }
    }

    return lastResult;
  }
}
