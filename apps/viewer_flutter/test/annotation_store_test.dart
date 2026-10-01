import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/features/annotations/application/annotation_render_batches.dart';
import 'package:viewer_flutter/src/features/annotations/domain/annotation_store.dart';

void main() {
  test('repeated text is interned once and views are indexed', () {
    final builder = AnnotationStoreBuilder();
    for (var index = 0; index < 10000; index++) {
      builder.addText(
        viewId: index.isEven ? 10 : 20,
        levelId: 1,
        x: index.toDouble(),
        y: 0,
        z: 0,
        value: 'Kitchen',
      );
    }
    final store = builder.build();

    expect(store.length, 10000);
    expect(store.strings.length, 1);
    expect(store.styles, hasLength(1));
    expect(store.queryView(10), hasLength(5000));
    expect(store.queryView(20), hasLength(5000));
    expect(store.queryView(999), isEmpty);
  });

  test('render planner sends only active visible annotations', () {
    final builder = AnnotationStoreBuilder()
      ..addText(
        viewId: 1,
        levelId: 1,
        x: 0,
        y: 0,
        z: 0,
        value: 'A',
      )
      ..addText(
        viewId: 2,
        levelId: 1,
        x: 1,
        y: 0,
        z: 0,
        value: 'B',
      )
      ..addTag(
        viewId: 1,
        levelId: 1,
        x: 2,
        y: 0,
        z: 0,
        targetElementId: 42,
        label: 'Door 42',
      )
      ..addText(
        viewId: 1,
        levelId: 1,
        x: 3,
        y: 0,
        z: 0,
        value: 'Hidden',
        flags: AnnotationFlags.hidden,
      );
    final store = builder.build();

    final plan = AnnotationRenderPlanner.forView(store, 1);

    expect(plan.visibleAnnotationCount, 2);
    expect(plan.batches, hasLength(2));
    expect(plan.batches.map((batch) => batch.kind).toSet(),
        <AnnotationKind>{AnnotationKind.text, AnnotationKind.tag});
  });

  test('dimension references stay packed and do not duplicate model data', () {
    final builder = AnnotationStoreBuilder();
    builder.addLinearDimension(
      viewId: 7,
      levelId: 3,
      anchorX: 0,
      anchorY: 1,
      anchorZ: 0,
      startX: 0,
      startY: 0,
      startZ: 0,
      endX: 5,
      endY: 0,
      endZ: 0,
      referenceAId: 101,
      referenceBId: 202,
      offsetMeters: 1,
    );
    final store = builder.build();

    expect(store.dimensions.annotationIndices, hasLength(1));
    expect(store.dimensions.referenceAIds.single, 101);
    expect(store.dimensions.referenceBIds.single, 202);
    expect(store.queryView(7), hasLength(1));
  });

  test('detail lines use packed endpoint columns', () {
    final store = (AnnotationStoreBuilder()
          ..addDetailLine(
            viewId: 3,
            levelId: 2,
            startX: 1,
            startY: 2,
            startZ: 0,
            endX: 8,
            endY: 4,
            endZ: 0,
          ))
        .build();

    expect(store.detailLines.annotationIndices, hasLength(1));
    expect(store.detailLines.startPoints, <double>[1, 2, 0]);
    expect(store.detailLines.endPoints, <double>[8, 4, 0]);
    expect(store.kindAt(0), AnnotationKind.detailLine);
  });

  test('symbols intern shared asset keys instead of copying payloads', () {
    final builder = AnnotationStoreBuilder();
    for (var index = 0; index < 1000; index++) {
      builder.addSymbol(
        viewId: 5,
        levelId: 1,
        x: index.toDouble(),
        y: 0,
        z: 0,
        assetKey: 'symbol:north-arrow:v1',
      );
    }
    final store = builder.build();

    expect(store.symbols.annotationIndices, hasLength(1000));
    expect(store.strings.length, 1);
    expect(store.symbols.assetStringIds.toSet(), <int>{0});
    expect(store.queryView(5), hasLength(1000));
  });

  test('leader notes pack arrow, elbow, and shoulder endpoints', () {
    final store = (AnnotationStoreBuilder()
          ..addLeaderNote(
            viewId: 4,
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
            text: 'Flashing detail',
          ))
        .build();

    expect(store.leaderNotes.annotationIndices, hasLength(1));
    expect(store.leaderNotes.startPoints, <double>[1, 2, 0]);
    expect(store.leaderNotes.elbowPoints, <double>[3, 4, 0]);
    expect(store.leaderNotes.endPoints, <double>[5, 4, 0]);
    expect(store.strings[store.leaderNotes.stringIds.single], 'Flashing detail');
    expect(store.kindAt(0), AnnotationKind.leaderNote);
  });

  test('spot elevations store elevation and format datum prefix', () {
    final store = (AnnotationStoreBuilder()
          ..addSpotElevation(
            viewId: 6,
            levelId: 2,
            x: 10,
            y: 20,
            z: 2.85,
            elevationMeters: 2.85,
            prefix: 'T.O.C. +',
          ))
        .build();

    expect(store.spotElevations.annotationIndices, hasLength(1));
    expect(store.spotElevations.elevationValues.single, 2.85);
    expect(
      store.strings[store.spotElevations.prefixStringIds.single],
      'T.O.C. +',
    );
    expect(store.kindAt(0), AnnotationKind.spotElevation);
  });

  test('revision clouds store bounding extents and comment', () {
    final store = (AnnotationStoreBuilder()
          ..addRevisionCloud(
            viewId: 8,
            levelId: 1,
            minX: 2,
            minY: 3,
            minZ: 0,
            maxX: 8,
            maxY: 9,
            maxZ: 0,
            arcRadius: 0.3,
            comment: 'DELTA 3',
          ))
        .build();

    expect(store.revisionClouds.annotationIndices, hasLength(1));
    expect(store.revisionClouds.minPoints, <double>[2, 3, 0]);
    expect(store.revisionClouds.maxPoints, <double>[8, 9, 0]);
    expect(store.revisionClouds.arcRadii.single, closeTo(0.3, 1e-4));
    expect(
      store.strings[store.revisionClouds.commentStringIds.single],
      'DELTA 3',
    );
    expect(store.kindAt(0), AnnotationKind.revisionCloud);
  });
}
