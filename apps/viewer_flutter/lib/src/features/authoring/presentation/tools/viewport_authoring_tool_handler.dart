import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../viewer/presentation/viewport/render_scene_viewport_types.dart';

/// Contract for an active viewport authoring tool's tap, hover, and confirm
/// behavior, replacing scattered `switch (interactionMode)` blocks.
class ViewportAuthoringToolHandler {
  const ViewportAuthoringToolHandler({
    this.onTap,
    this.onHover,
    this.canConfirm,
    this.onConfirm,
  });

  final Future<void> Function(
    RenderScene scene,
    RenderSceneTapDetails details,
  )? onTap;
  final void Function(RenderSceneTapDetails details)? onHover;
  final bool Function()? canConfirm;
  final Future<void> Function(RenderScene scene)? onConfirm;
}

/// Maps each [RenderSceneInteractionMode] to its [ViewportAuthoringToolHandler].
class ViewportAuthoringToolRouter {
  const ViewportAuthoringToolRouter(this._handlers);

  final Map<RenderSceneInteractionMode, ViewportAuthoringToolHandler> _handlers;

  ViewportAuthoringToolHandler? handlerFor(RenderSceneInteractionMode mode) =>
      _handlers[mode];
}
