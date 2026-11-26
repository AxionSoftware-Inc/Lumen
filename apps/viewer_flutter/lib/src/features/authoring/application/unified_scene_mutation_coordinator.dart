import '../../../core/application/engine/viewer_engine_contracts.dart';
import '../../../core/application/render_scene/render_scene_models.dart';
import 'authoring_command_service.dart';

/// Coordinates dual-path scene mutations (engine-backed vs fallback editor)
/// through a single execution and presentation pipeline.
class UnifiedSceneMutationCoordinator {
  const UnifiedSceneMutationCoordinator({
    required bool Function() isEngineBacked,
    required AuthoringCommandService commands,
    required Future<void> Function(
      RenderSceneLoadResult result, {
      required String message,
      int? revealElementId,
      int? selectElementId,
    }) applyEngineResult,
    required Future<void> Function(
      RenderScene scene, {
      required String message,
      bool authoritative,
      int? revealElementId,
      int? selectElementId,
    }) applyFallbackScene,
  })  : _isEngineBacked = isEngineBacked,
        _commands = commands,
        _applyEngineResult = applyEngineResult,
        _applyFallbackScene = applyFallbackScene;

  final bool Function() _isEngineBacked;
  final AuthoringCommandService _commands;
  final Future<void> Function(
    RenderSceneLoadResult result, {
    required String message,
    int? revealElementId,
    int? selectElementId,
  }) _applyEngineResult;
  final Future<void> Function(
    RenderScene scene, {
    required String message,
    bool authoritative,
    int? revealElementId,
    int? selectElementId,
  }) _applyFallbackScene;

  /// Executes an authoring mutation using the engine when active, otherwise
  /// falling back to [fallbackAction] when provided.
  Future<bool> execute({
    required RenderScene? scene,
    required String message,
    required Future<RenderSceneLoadResult> Function(
      AuthoringCommandService commands,
    ) engineAction,
    RenderScene Function(RenderScene scene)? fallbackAction,
    int? Function(AuthoringCommandService commands)? revealElementId,
    int? Function(AuthoringCommandService commands)? selectElementId,
    bool authoritativeFallback = false,
  }) async {
    if (_isEngineBacked()) {
      final result = await engineAction(_commands);
      await _applyEngineResult(
        result,
        message: message,
        revealElementId: revealElementId?.call(_commands),
        selectElementId: selectElementId?.call(_commands),
      );
      return result.scene != null;
    }

    if (scene == null || fallbackAction == null) {
      return false;
    }

    final nextScene = fallbackAction(scene);
    await _applyFallbackScene(
      nextScene,
      message: message,
      authoritative: authoritativeFallback,
    );
    return true;
  }
}
