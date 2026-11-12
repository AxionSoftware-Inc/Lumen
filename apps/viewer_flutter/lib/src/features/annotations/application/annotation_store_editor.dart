import '../domain/annotation_store.dart';

/// Immutable packed-store rewrite helpers for committed annotation edits.
///
/// PERFORMANCE CONTRACT:
/// - call these only at command commit boundaries (tap Delete, drag end,
///   properties Apply), never on every pointer-move frame;
/// - live move/resize previews belong in a transient overlay/delta layer;
/// - the result is another immutable packed snapshot, which makes annotation
///   undo/redo cheap and keeps documentation edits out of BIM geometry/cache;
/// - if annotation documents eventually reach millions of rows, this boundary
///   can be replaced by chunked pages without changing viewport commands.
abstract final class AnnotationStoreEditor {
  static AnnotationStore deleteById(AnnotationStore store, int annotationId) =>
      _rewrite(store, annotationId: annotationId, deleteTarget: true);

  static AnnotationStore moveById(
    AnnotationStore store,
    int annotationId, {
    required double dx,
    required double dy,
    required double dz,
  }) {
    if (!dx.isFinite || !dy.isFinite || !dz.isFinite) return store;
    if (dx == 0 && dy == 0 && dz == 0) return store;
    return _rewrite(
      store,
      annotationId: annotationId,
      dx: dx,
      dy: dy,
      dz: dz,
    );
  }

  /// Edits visible text for Text and Tag annotations. Other kinds are returned
  /// unchanged because their semantic payload is not a free-form label.
  static AnnotationStore replaceLabelById(
    AnnotationStore store,
    int annotationId,
    String value,
  ) =>
      _rewrite(
        store,
        annotationId: annotationId,
        replacementLabel: value,
      );

  static AnnotationStore replaceStyleById(
    AnnotationStore store,
    int annotationId,
    AnnotationStyle style,
  ) =>
      _rewrite(
        store,
        annotationId: annotationId,
        replacementStyle: style,
      );

  static AnnotationStore duplicateById(
    AnnotationStore store,
    int annotationId, {
    double dx = 0.25,
    double dy = 0.25,
    double dz = 0.0,
  }) =>
      _rewrite(
        store,
        annotationId: annotationId,
        duplicateTarget: true,
        dx: dx,
        dy: dy,
        dz: dz,
      );

  /// Batch-updates associative dimensions and dynamic tags following BIM model mutations.
  static AnnotationStore applyAssociativeUpdates(
    AnnotationStore store, {
    Map<int, AssociativeDimensionUpdate> dimensionUpdates =
        const <int, AssociativeDimensionUpdate>{},
    Map<int, AssociativeTagUpdate> tagUpdates =
        const <int, AssociativeTagUpdate>{},
  }) {
    if (dimensionUpdates.isEmpty && tagUpdates.isEmpty) return store;

    final builder = AnnotationStoreBuilder();
    var mutated = false;

    final textRows = _rowMap(store.text.annotationIndices);
    final dimensionRows = _rowMap(store.dimensions.annotationIndices);
    final tagRows = _rowMap(store.tags.annotationIndices);
    final detailRows = _rowMap(store.detailLines.annotationIndices);
    final symbolRows = _rowMap(store.symbols.annotationIndices);
    final leaderNoteRows = _rowMap(store.leaderNotes.annotationIndices);
    final spotElevationRows = _rowMap(store.spotElevations.annotationIndices);
    final revisionCloudRows = _rowMap(store.revisionClouds.annotationIndices);

    for (var annotationIndex = 0;
        annotationIndex < store.length;
        annotationIndex++) {
      final id = store.annotationIds[annotationIndex];
      final anchor = annotationIndex * 3;
      final style = store.styles[store.styleIds[annotationIndex]];

      final dimUpdate = dimensionUpdates[id];
      final tagUpdate = tagUpdates[id];

      final currentAnchorX = store.anchors[anchor];
      final currentAnchorY = store.anchors[anchor + 1];
      final currentAnchorZ = store.anchors[anchor + 2];

      final nextAnchorX = dimUpdate != null
          ? dimUpdate.anchorX
          : (tagUpdate?.anchorX ?? currentAnchorX);
      final nextAnchorY = dimUpdate != null
          ? dimUpdate.anchorY
          : (tagUpdate?.anchorY ?? currentAnchorY);
      final nextAnchorZ = dimUpdate != null
          ? dimUpdate.anchorZ
          : (tagUpdate?.anchorZ ?? currentAnchorZ);

      if (dimUpdate != null ||
          tagUpdate?.anchorX != null ||
          tagUpdate?.anchorY != null ||
          tagUpdate?.anchorZ != null) {
        mutated = true;
      }

      final common = (
        id: id,
        viewId: store.viewIds[annotationIndex],
        levelId: store.levelIds[annotationIndex],
        x: nextAnchorX,
        y: nextAnchorY,
        z: nextAnchorZ,
        flags: store.flags[annotationIndex],
      );

      switch (store.kindAt(annotationIndex)) {
        case AnnotationKind.text:
          final row = textRows[annotationIndex];
          if (row == null) continue;
          builder.addText(
            annotationId: common.id,
            viewId: common.viewId,
            levelId: common.levelId,
            x: common.x,
            y: common.y,
            z: common.z,
            value: store.strings[store.text.stringIds[row]],
            style: style,
            rotationRadians: store.text.rotations[row],
            flags: common.flags,
          );
        case AnnotationKind.linearDimension:
          final row = dimensionRows[annotationIndex];
          if (row == null) continue;
          final p = row * 3;
          final referenceA = store.dimensions.referenceAIds[row];
          final referenceB = store.dimensions.referenceBIds[row];
          final startX = dimUpdate != null
              ? dimUpdate.startX
              : store.dimensions.startPoints[p];
          final startY = dimUpdate != null
              ? dimUpdate.startY
              : store.dimensions.startPoints[p + 1];
          final startZ = dimUpdate != null
              ? dimUpdate.startZ
              : store.dimensions.startPoints[p + 2];
          final endX = dimUpdate != null
              ? dimUpdate.endX
              : store.dimensions.endPoints[p];
          final endY = dimUpdate != null
              ? dimUpdate.endY
              : store.dimensions.endPoints[p + 1];
          final endZ = dimUpdate != null
              ? dimUpdate.endZ
              : store.dimensions.endPoints[p + 2];

          if (dimUpdate != null) mutated = true;

          builder.addLinearDimension(
            annotationId: common.id,
            viewId: common.viewId,
            levelId: common.levelId,
            anchorX: common.x,
            anchorY: common.y,
            anchorZ: common.z,
            startX: startX,
            startY: startY,
            startZ: startZ,
            endX: endX,
            endY: endY,
            endZ: endZ,
            referenceAId: referenceA < 0 ? null : referenceA,
            referenceBId: referenceB < 0 ? null : referenceB,
            offsetMeters: store.dimensions.offsets[row],
            style: style,
            flags: common.flags,
          );
        case AnnotationKind.tag:
          final row = tagRows[annotationIndex];
          if (row == null) continue;
          final oldLabel = store.strings[store.tags.labelStringIds[row]];
          final nextLabel = tagUpdate?.label ?? oldLabel;
          if (nextLabel != oldLabel) mutated = true;

          builder.addTag(
            annotationId: common.id,
            viewId: common.viewId,
            levelId: common.levelId,
            x: common.x,
            y: common.y,
            z: common.z,
            targetElementId: store.tags.targetElementIds[row],
            label: nextLabel,
            style: style,
            flags: common.flags,
          );
        case AnnotationKind.detailLine:
          final row = detailRows[annotationIndex];
          if (row == null) continue;
          final p = row * 3;
          builder.addDetailLine(
            annotationId: common.id,
            viewId: common.viewId,
            levelId: common.levelId,
            startX: store.detailLines.startPoints[p],
            startY: store.detailLines.startPoints[p + 1],
            startZ: store.detailLines.startPoints[p + 2],
            endX: store.detailLines.endPoints[p],
            endY: store.detailLines.endPoints[p + 1],
            endZ: store.detailLines.endPoints[p + 2],
            style: style,
            flags: common.flags,
          );
        case AnnotationKind.symbol:
          final row = symbolRows[annotationIndex];
          if (row == null) continue;
          builder.addSymbol(
            annotationId: common.id,
            viewId: common.viewId,
            levelId: common.levelId,
            x: common.x,
            y: common.y,
            z: common.z,
            assetKey: store.strings[store.symbols.assetStringIds[row]],
            rotationRadians: store.symbols.rotations[row],
            scale: store.symbols.scales[row],
            style: style,
            flags: common.flags,
          );
        case AnnotationKind.leaderNote:
          final row = leaderNoteRows[annotationIndex];
          if (row == null) continue;
          final p = row * 3;
          final target = store.leaderNotes.targetElementIds[row];
          builder.addLeaderNote(
            annotationId: common.id,
            viewId: common.viewId,
            levelId: common.levelId,
            startX: store.leaderNotes.startPoints[p],
            startY: store.leaderNotes.startPoints[p + 1],
            startZ: store.leaderNotes.startPoints[p + 2],
            elbowX: store.leaderNotes.elbowPoints[p],
            elbowY: store.leaderNotes.elbowPoints[p + 1],
            elbowZ: store.leaderNotes.elbowPoints[p + 2],
            endX: store.leaderNotes.endPoints[p],
            endY: store.leaderNotes.endPoints[p + 1],
            endZ: store.leaderNotes.endPoints[p + 2],
            text: store.strings[store.leaderNotes.stringIds[row]],
            targetElementId: target < 0 ? null : target,
            style: style,
            flags: common.flags,
          );
        case AnnotationKind.spotElevation:
          final row = spotElevationRows[annotationIndex];
          if (row == null) continue;
          final p = row * 3;
          builder.addSpotElevation(
            annotationId: common.id,
            viewId: common.viewId,
            levelId: common.levelId,
            x: common.x,
            y: common.y,
            z: common.z,
            elevationMeters: store.spotElevations.elevationValues[row],
            prefix: store.strings[store.spotElevations.prefixStringIds[row]],
            leaderEndX: store.spotElevations.leaderEndPoints[p],
            leaderEndY: store.spotElevations.leaderEndPoints[p + 1],
            leaderEndZ: store.spotElevations.leaderEndPoints[p + 2],
            style: style,
            flags: common.flags,
          );
        case AnnotationKind.revisionCloud:
          final row = revisionCloudRows[annotationIndex];
          if (row == null) continue;
          final p = row * 3;
          builder.addRevisionCloud(
            annotationId: common.id,
            viewId: common.viewId,
            levelId: common.levelId,
            minX: store.revisionClouds.minPoints[p],
            minY: store.revisionClouds.minPoints[p + 1],
            minZ: store.revisionClouds.minPoints[p + 2],
            maxX: store.revisionClouds.maxPoints[p],
            maxY: store.revisionClouds.maxPoints[p + 1],
            maxZ: store.revisionClouds.maxPoints[p + 2],
            arcRadius: store.revisionClouds.arcRadii[row],
            comment: store.strings[store.revisionClouds.commentStringIds[row]],
            style: style,
            flags: common.flags,
          );
      }
    }

    return mutated ? builder.build() : store;
  }

  static AnnotationStore _rewrite(
    AnnotationStore store, {
    required int annotationId,
    bool deleteTarget = false,
    bool duplicateTarget = false,
    double dx = 0,
    double dy = 0,
    double dz = 0,
    String? replacementLabel,
    AnnotationStyle? replacementStyle,
  }) {
    var targetFound = false;
    var targetMutated = false;
    final builder = AnnotationStoreBuilder();

    final textRows = _rowMap(store.text.annotationIndices);
    final dimensionRows = _rowMap(store.dimensions.annotationIndices);
    final tagRows = _rowMap(store.tags.annotationIndices);
    final detailRows = _rowMap(store.detailLines.annotationIndices);
    final symbolRows = _rowMap(store.symbols.annotationIndices);
    final leaderNoteRows = _rowMap(store.leaderNotes.annotationIndices);
    final spotElevationRows = _rowMap(store.spotElevations.annotationIndices);
    final revisionCloudRows = _rowMap(store.revisionClouds.annotationIndices);

    for (var annotationIndex = 0;
        annotationIndex < store.length;
        annotationIndex++) {
      final id = store.annotationIds[annotationIndex];
      final target = id == annotationId;
      if (target) targetFound = true;
      if (target && deleteTarget) {
        targetMutated = true;
        continue;
      }

      final anchor = annotationIndex * 3;
      final translateX = target && !duplicateTarget ? dx : 0.0;
      final translateY = target && !duplicateTarget ? dy : 0.0;
      final translateZ = target && !duplicateTarget ? dz : 0.0;
      if (target &&
          ((dx != 0 || dy != 0 || dz != 0) || duplicateTarget)) {
        targetMutated = true;
      }

      final currentStyle = store.styles[store.styleIds[annotationIndex]];
      final style = target && replacementStyle != null
          ? replacementStyle
          : currentStyle;
      if (target &&
          replacementStyle != null &&
          replacementStyle.signature != currentStyle.signature) {
        targetMutated = true;
      }
      final common = (
        id: id,
        viewId: store.viewIds[annotationIndex],
        levelId: store.levelIds[annotationIndex],
        x: store.anchors[anchor] + translateX,
        y: store.anchors[anchor + 1] + translateY,
        z: store.anchors[anchor + 2] + translateZ,
        flags: store.flags[annotationIndex],
      );

      switch (store.kindAt(annotationIndex)) {
        case AnnotationKind.text:
          final row = textRows[annotationIndex];
          if (row == null) continue;
          final oldValue = store.strings[store.text.stringIds[row]];
          final value = target && replacementLabel != null
              ? replacementLabel
              : oldValue;
          if (target && replacementLabel != null && value != oldValue) {
            targetMutated = true;
          }
          builder.addText(
            annotationId: common.id,
            viewId: common.viewId,
            levelId: common.levelId,
            x: common.x,
            y: common.y,
            z: common.z,
            value: value,
            style: style,
            rotationRadians: store.text.rotations[row],
            flags: common.flags,
          );
          if (target && duplicateTarget) {
            builder.addText(
              annotationId: null,
              viewId: common.viewId,
              levelId: common.levelId,
              x: store.anchors[anchor] + dx,
              y: store.anchors[anchor + 1] + dy,
              z: store.anchors[anchor + 2] + dz,
              value: value,
              style: style,
              rotationRadians: store.text.rotations[row],
              flags: common.flags,
            );
          }
        case AnnotationKind.linearDimension:
          final row = dimensionRows[annotationIndex];
          if (row == null) continue;
          final p = row * 3;
          final referenceA = store.dimensions.referenceAIds[row];
          final referenceB = store.dimensions.referenceBIds[row];
          builder.addLinearDimension(
            annotationId: common.id,
            viewId: common.viewId,
            levelId: common.levelId,
            anchorX: common.x,
            anchorY: common.y,
            anchorZ: common.z,
            startX: store.dimensions.startPoints[p] + translateX,
            startY: store.dimensions.startPoints[p + 1] + translateY,
            startZ: store.dimensions.startPoints[p + 2] + translateZ,
            endX: store.dimensions.endPoints[p] + translateX,
            endY: store.dimensions.endPoints[p + 1] + translateY,
            endZ: store.dimensions.endPoints[p + 2] + translateZ,
            referenceAId: referenceA < 0 ? null : referenceA,
            referenceBId: referenceB < 0 ? null : referenceB,
            offsetMeters: store.dimensions.offsets[row],
            style: style,
            flags: common.flags,
          );
          if (target && duplicateTarget) {
            builder.addLinearDimension(
              annotationId: null,
              viewId: common.viewId,
              levelId: common.levelId,
              anchorX: store.anchors[anchor] + dx,
              anchorY: store.anchors[anchor + 1] + dy,
              anchorZ: store.anchors[anchor + 2] + dz,
              startX: store.dimensions.startPoints[p] + dx,
              startY: store.dimensions.startPoints[p + 1] + dy,
              startZ: store.dimensions.startPoints[p + 2] + dz,
              endX: store.dimensions.endPoints[p] + dx,
              endY: store.dimensions.endPoints[p + 1] + dy,
              endZ: store.dimensions.endPoints[p + 2] + dz,
              referenceAId: referenceA < 0 ? null : referenceA,
              referenceBId: referenceB < 0 ? null : referenceB,
              offsetMeters: store.dimensions.offsets[row],
              style: style,
              flags: common.flags,
            );
          }
        case AnnotationKind.tag:
          final row = tagRows[annotationIndex];
          if (row == null) continue;
          final oldValue = store.strings[store.tags.labelStringIds[row]];
          final value = target && replacementLabel != null
              ? replacementLabel
              : oldValue;
          if (target && replacementLabel != null && value != oldValue) {
            targetMutated = true;
          }
          builder.addTag(
            annotationId: common.id,
            viewId: common.viewId,
            levelId: common.levelId,
            x: common.x,
            y: common.y,
            z: common.z,
            targetElementId: store.tags.targetElementIds[row],
            label: value,
            style: style,
            flags: common.flags,
          );
          if (target && duplicateTarget) {
            builder.addTag(
              annotationId: null,
              viewId: common.viewId,
              levelId: common.levelId,
              x: store.anchors[anchor] + dx,
              y: store.anchors[anchor + 1] + dy,
              z: store.anchors[anchor + 2] + dz,
              targetElementId: store.tags.targetElementIds[row],
              label: value,
              style: style,
              flags: common.flags,
            );
          }
        case AnnotationKind.detailLine:
          final row = detailRows[annotationIndex];
          if (row == null) continue;
          final p = row * 3;
          builder.addDetailLine(
            annotationId: common.id,
            viewId: common.viewId,
            levelId: common.levelId,
            startX: store.detailLines.startPoints[p] + translateX,
            startY: store.detailLines.startPoints[p + 1] + translateY,
            startZ: store.detailLines.startPoints[p + 2] + translateZ,
            endX: store.detailLines.endPoints[p] + translateX,
            endY: store.detailLines.endPoints[p + 1] + translateY,
            endZ: store.detailLines.endPoints[p + 2] + translateZ,
            style: style,
            flags: common.flags,
          );
          if (target && duplicateTarget) {
            builder.addDetailLine(
              annotationId: null,
              viewId: common.viewId,
              levelId: common.levelId,
              startX: store.detailLines.startPoints[p] + dx,
              startY: store.detailLines.startPoints[p + 1] + dy,
              startZ: store.detailLines.startPoints[p + 2] + dz,
              endX: store.detailLines.endPoints[p] + dx,
              endY: store.detailLines.endPoints[p + 1] + dy,
              endZ: store.detailLines.endPoints[p + 2] + dz,
              style: style,
              flags: common.flags,
            );
          }
        case AnnotationKind.symbol:
          final row = symbolRows[annotationIndex];
          if (row == null) continue;
          builder.addSymbol(
            annotationId: common.id,
            viewId: common.viewId,
            levelId: common.levelId,
            x: common.x,
            y: common.y,
            z: common.z,
            assetKey: store.strings[store.symbols.assetStringIds[row]],
            rotationRadians: store.symbols.rotations[row],
            scale: store.symbols.scales[row],
            style: style,
            flags: common.flags,
          );
          if (target && duplicateTarget) {
            builder.addSymbol(
              annotationId: null,
              viewId: common.viewId,
              levelId: common.levelId,
              x: store.anchors[anchor] + dx,
              y: store.anchors[anchor + 1] + dy,
              z: store.anchors[anchor + 2] + dz,
              assetKey: store.strings[store.symbols.assetStringIds[row]],
              rotationRadians: store.symbols.rotations[row],
              scale: store.symbols.scales[row],
              style: style,
              flags: common.flags,
            );
          }
        case AnnotationKind.leaderNote:
          final row = leaderNoteRows[annotationIndex];
          if (row == null) continue;
          final p = row * 3;
          final oldValue = store.strings[store.leaderNotes.stringIds[row]];
          final value = target && replacementLabel != null
              ? replacementLabel
              : oldValue;
          if (target && replacementLabel != null && value != oldValue) {
            targetMutated = true;
          }
          final targetElementId = store.leaderNotes.targetElementIds[row];
          builder.addLeaderNote(
            annotationId: common.id,
            viewId: common.viewId,
            levelId: common.levelId,
            startX: store.leaderNotes.startPoints[p] + translateX,
            startY: store.leaderNotes.startPoints[p + 1] + translateY,
            startZ: store.leaderNotes.startPoints[p + 2] + translateZ,
            elbowX: store.leaderNotes.elbowPoints[p] + translateX,
            elbowY: store.leaderNotes.elbowPoints[p + 1] + translateY,
            elbowZ: store.leaderNotes.elbowPoints[p + 2] + translateZ,
            endX: store.leaderNotes.endPoints[p] + translateX,
            endY: store.leaderNotes.endPoints[p + 1] + translateY,
            endZ: store.leaderNotes.endPoints[p + 2] + translateZ,
            text: value,
            targetElementId: targetElementId < 0 ? null : targetElementId,
            style: style,
            flags: common.flags,
          );
          if (target && duplicateTarget) {
            builder.addLeaderNote(
              annotationId: null,
              viewId: common.viewId,
              levelId: common.levelId,
              startX: store.leaderNotes.startPoints[p] + dx,
              startY: store.leaderNotes.startPoints[p + 1] + dy,
              startZ: store.leaderNotes.startPoints[p + 2] + dz,
              elbowX: store.leaderNotes.elbowPoints[p] + dx,
              elbowY: store.leaderNotes.elbowPoints[p + 1] + dy,
              elbowZ: store.leaderNotes.elbowPoints[p + 2] + dz,
              endX: store.leaderNotes.endPoints[p] + dx,
              endY: store.leaderNotes.endPoints[p + 1] + dy,
              endZ: store.leaderNotes.endPoints[p + 2] + dz,
              text: value,
              targetElementId: targetElementId < 0 ? null : targetElementId,
              style: style,
              flags: common.flags,
            );
          }
        case AnnotationKind.spotElevation:
          final row = spotElevationRows[annotationIndex];
          if (row == null) continue;
          final p = row * 3;
          final oldPrefix =
              store.strings[store.spotElevations.prefixStringIds[row]];
          final prefix = target && replacementLabel != null
              ? replacementLabel
              : oldPrefix;
          if (target && replacementLabel != null && prefix != oldPrefix) {
            targetMutated = true;
          }
          builder.addSpotElevation(
            annotationId: common.id,
            viewId: common.viewId,
            levelId: common.levelId,
            x: common.x,
            y: common.y,
            z: common.z,
            elevationMeters: store.spotElevations.elevationValues[row],
            prefix: prefix,
            leaderEndX: store.spotElevations.leaderEndPoints[p] + translateX,
            leaderEndY: store.spotElevations.leaderEndPoints[p + 1] + translateY,
            leaderEndZ: store.spotElevations.leaderEndPoints[p + 2] + translateZ,
            style: style,
            flags: common.flags,
          );
          if (target && duplicateTarget) {
            builder.addSpotElevation(
              annotationId: null,
              viewId: common.viewId,
              levelId: common.levelId,
              x: store.anchors[anchor] + dx,
              y: store.anchors[anchor + 1] + dy,
              z: store.anchors[anchor + 2] + dz,
              elevationMeters: store.spotElevations.elevationValues[row],
              prefix: prefix,
              leaderEndX: store.spotElevations.leaderEndPoints[p] + dx,
              leaderEndY: store.spotElevations.leaderEndPoints[p + 1] + dy,
              leaderEndZ: store.spotElevations.leaderEndPoints[p + 2] + dz,
              style: style,
              flags: common.flags,
            );
          }
        case AnnotationKind.revisionCloud:
          final row = revisionCloudRows[annotationIndex];
          if (row == null) continue;
          final p = row * 3;
          final oldComment =
              store.strings[store.revisionClouds.commentStringIds[row]];
          final comment = target && replacementLabel != null
              ? replacementLabel
              : oldComment;
          if (target && replacementLabel != null && comment != oldComment) {
            targetMutated = true;
          }
          builder.addRevisionCloud(
            annotationId: common.id,
            viewId: common.viewId,
            levelId: common.levelId,
            minX: store.revisionClouds.minPoints[p] + translateX,
            minY: store.revisionClouds.minPoints[p + 1] + translateY,
            minZ: store.revisionClouds.minPoints[p + 2] + translateZ,
            maxX: store.revisionClouds.maxPoints[p] + translateX,
            maxY: store.revisionClouds.maxPoints[p + 1] + translateY,
            maxZ: store.revisionClouds.maxPoints[p + 2] + translateZ,
            arcRadius: store.revisionClouds.arcRadii[row],
            comment: comment,
            style: style,
            flags: common.flags,
          );
          if (target && duplicateTarget) {
            builder.addRevisionCloud(
              annotationId: null,
              viewId: common.viewId,
              levelId: common.levelId,
              minX: store.revisionClouds.minPoints[p] + dx,
              minY: store.revisionClouds.minPoints[p + 1] + dy,
              minZ: store.revisionClouds.minPoints[p + 2] + dz,
              maxX: store.revisionClouds.maxPoints[p] + dx,
              maxY: store.revisionClouds.maxPoints[p + 1] + dy,
              maxZ: store.revisionClouds.maxPoints[p + 2] + dz,
              arcRadius: store.revisionClouds.arcRadii[row],
              comment: comment,
              style: style,
              flags: common.flags,
            );
          }
      }
    }

    return targetFound && targetMutated ? builder.build() : store;
  }

  static Map<int, int> _rowMap(List<int> annotationIndices) {
    final result = <int, int>{};
    for (var row = 0; row < annotationIndices.length; row++) {
      result[annotationIndices[row]] = row;
    }
    return result;
  }
}

final class AssociativeDimensionUpdate {
  const AssociativeDimensionUpdate({
    required this.annotationId,
    required this.startX,
    required this.startY,
    required this.startZ,
    required this.endX,
    required this.endY,
    required this.endZ,
    required this.anchorX,
    required this.anchorY,
    required this.anchorZ,
  });

  final int annotationId;
  final double startX;
  final double startY;
  final double startZ;
  final double endX;
  final double endY;
  final double endZ;
  final double anchorX;
  final double anchorY;
  final double anchorZ;
}

final class AssociativeTagUpdate {
  const AssociativeTagUpdate({
    required this.annotationId,
    this.label,
    this.anchorX,
    this.anchorY,
    this.anchorZ,
  });

  final int annotationId;
  final String? label;
  final double? anchorX;
  final double? anchorY;
  final double? anchorZ;
}
