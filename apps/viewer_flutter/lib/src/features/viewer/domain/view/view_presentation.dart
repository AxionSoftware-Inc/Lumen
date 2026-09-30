import 'view_configuration.dart';

/// Immutable display state shared by opened views and sheet placements.
///
/// Geometry and camera position stay in the viewport controller. This value
/// only describes how a view is presented, so view tabs, sheets and sections
/// can exchange it without duplicating field semantics.
final class ViewPresentation {
  const ViewPresentation({
    this.displayStyle = RenderSceneDisplayStyle.solid,
    this.orbitProjectionStyle = RenderSceneOrbitProjectionStyle.perspective,
  });

  final RenderSceneDisplayStyle displayStyle;
  final RenderSceneOrbitProjectionStyle orbitProjectionStyle;

  ViewPresentation copyWith({
    RenderSceneDisplayStyle? displayStyle,
    RenderSceneOrbitProjectionStyle? orbitProjectionStyle,
  }) {
    return ViewPresentation(
      displayStyle: displayStyle ?? this.displayStyle,
      orbitProjectionStyle: orbitProjectionStyle ?? this.orbitProjectionStyle,
    );
  }
}
