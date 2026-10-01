import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/features/annotations/application/annotation_document_controller.dart';
import 'package:viewer_flutter/src/features/annotations/domain/annotation_store.dart';

void main() {
  test('move commits one packed translation and remains undoable', () {
    final document = AnnotationDocumentController();
    final id = document.addText(
      viewId: 7,
      levelId: 2,
      x: 1,
      y: 2,
      z: 3,
      value: 'A',
    );
    final beforeMove = document.revision;

    expect(
      document.moveAnnotation(id, dx: 4, dy: -1, dz: 0.5),
      isTrue,
    );
    expect(document.revision, beforeMove + 1);
    expect(document.store.anchors[0], 5);
    expect(document.store.anchors[1], 1);
    expect(document.store.anchors[2], 3.5);

    expect(document.undo(), isTrue);
    expect(document.store.anchors[0], 1);
    expect(document.store.anchors[1], 2);
    expect(document.store.anchors[2], 3);
  });

  test('moving dimension translates anchor and both measured endpoints', () {
    final document = AnnotationDocumentController();
    final id = document.addLinearDimension(
      viewId: 1,
      levelId: 1,
      anchorX: 2,
      anchorY: 3,
      anchorZ: 0,
      startX: 0,
      startY: 0,
      startZ: 0,
      endX: 4,
      endY: 0,
      endZ: 0,
    );

    expect(document.moveAnnotation(id, dx: 10, dy: 20, dz: 1), isTrue);
    expect(document.store.anchors.sublist(0, 3), <double>[12, 23, 1]);
    expect(
      document.store.dimensions.startPoints.sublist(0, 3),
      <double>[10, 20, 1],
    );
    expect(
      document.store.dimensions.endPoints.sublist(0, 3),
      <double>[14, 20, 1],
    );
  });

  test('delete does not renumber surviving persistent annotation ids', () {
    final document = AnnotationDocumentController();
    final first = document.addText(
      viewId: 1,
      levelId: 1,
      x: 0,
      y: 0,
      z: 0,
      value: 'first',
    );
    final second = document.addText(
      viewId: 1,
      levelId: 1,
      x: 1,
      y: 0,
      z: 0,
      value: 'second',
    );

    expect(document.deleteAnnotation(first), isTrue);
    expect(document.store.length, 1);
    expect(document.store.annotationIds.single, second);
    expect(document.undo(), isTrue);
    expect(document.store.annotationIds, <int>[first, second]);
  });

  test('label edit applies only to text/tag and ignores no-op operations', () {
    final document = AnnotationDocumentController();
    final text = document.addText(
      viewId: 1,
      levelId: 1,
      x: 0,
      y: 0,
      z: 0,
      value: 'old',
    );
    final dimension = document.addLinearDimension(
      viewId: 1,
      levelId: 1,
      anchorX: 0,
      anchorY: 0,
      anchorZ: 0,
      startX: 0,
      startY: 0,
      startZ: 0,
      endX: 1,
      endY: 0,
      endZ: 0,
    );

    final revision = document.revision;
    expect(document.replaceAnnotationLabel(text, 'new'), isTrue);
    expect(document.store.strings[document.store.text.stringIds.single], 'new');
    expect(document.revision, revision + 1);

    final afterText = document.revision;
    expect(document.replaceAnnotationLabel(dimension, 'ignored'), isFalse);
    expect(document.revision, afterText);
    expect(document.moveAnnotation(text, dx: 0, dy: 0, dz: 0), isFalse);
    expect(document.deleteAnnotation(999999), isFalse);
    expect(document.revision, afterText);
  });

  test(
      'style change is shared/interpreted without changing annotation identity',
      () {
    final document = AnnotationDocumentController();
    final id = document.addText(
      viewId: 1,
      levelId: 1,
      x: 0,
      y: 0,
      z: 0,
      value: 'note',
    );
    const style = AnnotationStyle(
      name: 'Large Note',
      textHeightMeters: 0.005,
      lineWeight: 2,
    );

    expect(document.replaceAnnotationStyle(id, style), isTrue);
    expect(document.store.annotationIds.single, id);
    expect(document.store.styles[document.store.styleIds.single].name,
        'Large Note');
    expect(document.replaceAnnotationStyle(id, style), isFalse);
  });

  test('duplicateAnnotation duplicates leader note with offset', () {
    final document = AnnotationDocumentController();
    final id = document.addLeaderNote(
      viewId: 1,
      levelId: 1,
      startX: 1,
      startY: 2,
      startZ: 0,
      elbowX: 3,
      elbowY: 4,
      elbowZ: 0,
      endX: 5,
      endY: 4,
      endZ: 0,
      text: 'Callout',
    );

    expect(document.duplicateAnnotation(id, dx: 2, dy: 3), isTrue);
    expect(document.store.length, 2);
    expect(document.store.leaderNotes.annotationIndices, hasLength(2));
    // Check second leader note end point translated
    expect(
      document.store.leaderNotes.endPoints.sublist(3, 6),
      <double>[7, 7, 0],
    );
  });

  test('moving and editing spot elevation updates datum and prefix', () {
    final document = AnnotationDocumentController();
    final id = document.addSpotElevation(
      viewId: 1,
      levelId: 1,
      x: 5,
      y: 5,
      z: 3.0,
      elevationMeters: 3.0,
      prefix: 'T.O.W. ',
      leaderEndX: 6,
      leaderEndY: 6,
      leaderEndZ: 3.0,
    );

    expect(document.moveAnnotation(id, dx: 1, dy: 2, dz: 0), isTrue);
    expect(document.store.anchors.sublist(0, 3), <double>[6, 7, 3.0]);
    expect(
      document.store.spotElevations.leaderEndPoints.sublist(0, 3),
      <double>[7, 8, 3.0],
    );

    expect(document.replaceAnnotationLabel(id, 'B.O.W. '), isTrue);
    final row = document.store.spotElevations.annotationIndices.indexOf(0);
    expect(
      document.store.strings[document.store.spotElevations.prefixStringIds[row]],
      'B.O.W. ',
    );
  });

  test('moving and editing revision cloud translates bounds and updates comment',
      () {
    final document = AnnotationDocumentController();
    final id = document.addRevisionCloud(
      viewId: 1,
      levelId: 1,
      minX: 1,
      minY: 1,
      minZ: 0,
      maxX: 4,
      maxY: 4,
      maxZ: 0,
      comment: 'REV 1',
    );

    expect(document.moveAnnotation(id, dx: 5, dy: 5, dz: 0), isTrue);
    expect(
      document.store.revisionClouds.minPoints.sublist(0, 3),
      <double>[6, 6, 0],
    );
    expect(
      document.store.revisionClouds.maxPoints.sublist(0, 3),
      <double>[9, 9, 0],
    );

    expect(document.replaceAnnotationLabel(id, 'REV 2 - APPROVED'), isTrue);
    final row = document.store.revisionClouds.annotationIndices.indexOf(0);
    expect(
      document.store.strings[
          document.store.revisionClouds.commentStringIds[row]],
      'REV 2 - APPROVED',
    );
  });
}
