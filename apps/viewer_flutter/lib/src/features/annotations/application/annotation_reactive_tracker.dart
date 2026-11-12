import '../../../core/application/render_scene/render_scene_models.dart';
import '../domain/annotation_store.dart';
import 'annotation_document_controller.dart';
import 'annotation_store_editor.dart';
import 'dynamic_tag_resolver.dart';

/// Calculation outcome of reactive geometry tracking.
final class AnnotationReactiveSyncResult {
  const AnnotationReactiveSyncResult({
    required this.dimensionUpdates,
    required this.tagUpdates,
  });

  final Map<int, AssociativeDimensionUpdate> dimensionUpdates;
  final Map<int, AssociativeTagUpdate> tagUpdates;

  bool get hasUpdates => dimensionUpdates.isNotEmpty || tagUpdates.isNotEmpty;
  int get totalUpdates => dimensionUpdates.length + tagUpdates.length;
}

/// Reactive engine that tracks BIM geometry and metadata mutations, automatically
/// updating associative linear dimensions and dynamic tags.
///
/// In real BIM:
/// - When a wall moves by 0.5 meters, any dimension attached to that wall moves
///   with it and its numeric readout automatically updates (e.g. 3.00 m -> 3.50 m).
/// - When door/window/wall properties change (mark, dimensions, fire rating), tags
///   attached to that element immediately reflect the updated parameters.
abstract final class AnnotationReactiveTracker {
  /// Computes all geometry and label updates for associative annotations in [store]
  /// when [currentScene] replaces [previousScene].
  static AnnotationReactiveSyncResult computeSync({
    required AnnotationStore store,
    required RenderScene currentScene,
    RenderScene? previousScene,
  }) {
    if (store.isEmpty) {
      return const AnnotationReactiveSyncResult(
        dimensionUpdates: <int, AssociativeDimensionUpdate>{},
        tagUpdates: <int, AssociativeTagUpdate>{},
      );
    }

    final dimensionUpdates = <int, AssociativeDimensionUpdate>{};
    final tagUpdates = <int, AssociativeTagUpdate>{};

    // 1. Reactive Tracking for Associative Dimensions
    final dimensionCount = store.dimensions.annotationIndices.length;
    for (var row = 0; row < dimensionCount; row++) {
      final annotationIndex = store.dimensions.annotationIndices[row];
      final annotationId = store.annotationIds[annotationIndex];
      final refA = store.dimensions.referenceAIds[row];
      final refB = store.dimensions.referenceBIds[row];

      if (refA < 0 && refB < 0) continue;

      final p = row * 3;
      final start = RenderScenePoint(
        x: store.dimensions.startPoints[p],
        y: store.dimensions.startPoints[p + 1],
        z: store.dimensions.startPoints[p + 2],
      );
      final end = RenderScenePoint(
        x: store.dimensions.endPoints[p],
        y: store.dimensions.endPoints[p + 1],
        z: store.dimensions.endPoints[p + 2],
      );

      final deltaA = _calculateElementDisplacement(
        elementId: refA,
        previousScene: previousScene,
        currentScene: currentScene,
      );
      final deltaB = _calculateElementDisplacement(
        elementId: refB,
        previousScene: previousScene,
        currentScene: currentScene,
      );

      var nextStart = start;
      var nextEnd = end;
      var changed = false;

      if (refA >= 0 && deltaA != null && (deltaA.x != 0 || deltaA.y != 0 || deltaA.z != 0)) {
        nextStart = start + deltaA;
        changed = true;
      }

      if (refB >= 0 && deltaB != null && (deltaB.x != 0 || deltaB.y != 0 || deltaB.z != 0)) {
        nextEnd = end + deltaB;
        changed = true;
      }

      // If both references point to the same element (e.g. dimension measuring
      // the span of a single wall), check for element stretch/endpoint changes.
      if (refA >= 0 && refA == refB) {
        final currentObj = currentScene.objectByStableId(refA.toString());
        final prevObj = previousScene?.objectByStableId(refA.toString());
        if (currentObj != null && prevObj != null) {
          final stretchUpdate = _resolveSingleElementStretch(
            previousObject: prevObj,
            currentObject: currentObj,
            start: start,
            end: end,
          );
          if (stretchUpdate != null) {
            nextStart = stretchUpdate.$1;
            nextEnd = stretchUpdate.$2;
            changed = true;
          }
        }
      }

      if (changed) {
        final anchor = RenderScenePoint(
          x: (nextStart.x + nextEnd.x) * 0.5,
          y: (nextStart.y + nextEnd.y) * 0.5,
          z: (nextStart.z + nextEnd.z) * 0.5,
        );
        dimensionUpdates[annotationId] = AssociativeDimensionUpdate(
          annotationId: annotationId,
          startX: nextStart.x,
          startY: nextStart.y,
          startZ: nextStart.z,
          endX: nextEnd.x,
          endY: nextEnd.y,
          endZ: nextEnd.z,
          anchorX: anchor.x,
          anchorY: anchor.y,
          anchorZ: anchor.z,
        );
      }
    }

    // 2. Reactive Tracking for Dynamic Tags
    final tagCount = store.tags.annotationIndices.length;
    for (var row = 0; row < tagCount; row++) {
      final annotationIndex = store.tags.annotationIndices[row];
      final annotationId = store.annotationIds[annotationIndex];
      final targetElementId = store.tags.targetElementIds[row];

      if (targetElementId < 0) continue;

      final currentObj = currentScene.objectByStableId(targetElementId.toString());
      if (currentObj == null) continue;

      final anchorOffset = annotationIndex * 3;
      final currentAnchor = RenderScenePoint(
        x: store.anchors[anchorOffset],
        y: store.anchors[anchorOffset + 1],
        z: store.anchors[anchorOffset + 2],
      );

      final displacement = _calculateElementDisplacement(
        elementId: targetElementId,
        previousScene: previousScene,
        currentScene: currentScene,
      );

      final nextAnchor = displacement != null &&
              (displacement.x != 0 || displacement.y != 0 || displacement.z != 0)
          ? currentAnchor + displacement
          : null;

      final currentLabel = store.strings[store.tags.labelStringIds[row]];
      final freshLabel = DynamicTagResolver.resolveTagLabel(currentObj);
      final labelChanged = freshLabel != currentLabel;

      if (nextAnchor != null || labelChanged) {
        tagUpdates[annotationId] = AssociativeTagUpdate(
          annotationId: annotationId,
          label: labelChanged ? freshLabel : null,
          anchorX: nextAnchor?.x,
          anchorY: nextAnchor?.y,
          anchorZ: nextAnchor?.z,
        );
      }
    }

    return AnnotationReactiveSyncResult(
      dimensionUpdates: dimensionUpdates,
      tagUpdates: tagUpdates,
    );
  }

  /// Synchronizes [documentController] with the updated [currentScene].
  /// Returns true if any associative dimension or tag was updated.
  static bool syncDocumentWithScene({
    required AnnotationDocumentController documentController,
    required RenderScene currentScene,
    RenderScene? previousScene,
  }) {
    final result = computeSync(
      store: documentController.store,
      currentScene: currentScene,
      previousScene: previousScene,
    );
    if (!result.hasUpdates) return false;

    return documentController.applyAssociativeUpdates(
      dimensionUpdates: result.dimensionUpdates,
      tagUpdates: result.tagUpdates,
    );
  }

  // --- Displacement & Stretch Resolvers ---

  static RenderScenePoint? _calculateElementDisplacement({
    required int elementId,
    required RenderScene? previousScene,
    required RenderScene currentScene,
  }) {
    if (elementId < 0 || previousScene == null) return null;

    final idStr = elementId.toString();
    final prevObj = previousScene.objectByStableId(idStr);
    final curObj = currentScene.objectByStableId(idStr);

    if (prevObj == null || curObj == null) return null;

    final prevCenter = prevObj.bounds.center;
    final curCenter = curObj.bounds.center;

    final dx = curCenter.x - prevCenter.x;
    final dy = curCenter.y - prevCenter.y;
    final dz = curCenter.z - prevCenter.z;

    const epsilon = 1e-5;
    if (dx.abs() <= epsilon && dy.abs() <= epsilon && dz.abs() <= epsilon) {
      return null;
    }

    return RenderScenePoint(x: dx, y: dy, z: dz);
  }

  static (RenderScenePoint, RenderScenePoint)? _resolveSingleElementStretch({
    required RenderSceneObject previousObject,
    required RenderSceneObject currentObject,
    required RenderScenePoint start,
    required RenderScenePoint end,
  }) {
    // If the element's bounding size changed (e.g. wall endpoint dragged or resized),
    // map the previous normalized parameter along its dominant axis to the current axis.
    final prevWidth = previousObject.bounds.width;
    final curWidth = currentObject.bounds.width;
    final prevDepth = previousObject.bounds.depth;
    final curDepth = currentObject.bounds.depth;

    final sizeChanged = (curWidth - prevWidth).abs() > 1e-4 ||
        (curDepth - prevDepth).abs() > 1e-4;

    if (!sizeChanged) return null;

    final curCenter = currentObject.bounds.center;
    final prevCenter = previousObject.bounds.center;

    // Scale displacement from center
    final scaleX = prevWidth > 1e-4 ? curWidth / prevWidth : 1.0;
    final scaleY = prevDepth > 1e-4 ? curDepth / prevDepth : 1.0;

    RenderScenePoint transformPoint(RenderScenePoint pt) {
      final localX = pt.x - prevCenter.x;
      final localY = pt.y - prevCenter.y;
      final localZ = pt.z - prevCenter.z;
      return RenderScenePoint(
        x: curCenter.x + localX * scaleX,
        y: curCenter.y + localY * scaleY,
        z: curCenter.z + localZ,
      );
    }

    return (transformPoint(start), transformPoint(end));
  }
}
