import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/features/viewer/infrastructure/lumen_project_store.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/lumen_start_screen.dart';

void main() {
  test('blank projects and template projects reopen, with independent IDs',
      () async {
    final root = await Directory.systemTemp.createTemp('lumen-tests-');
    addTearDown(() => root.delete(recursive: true));
    final store = LumenProjectStore(root: root);
    final blank = await store.create(name: 'Test sahna', isExterior: true);
    final template = await store.create(
        name: 'Test namuna', isExterior: false, templateId: 'bedroom');
    expect(blank.isEmpty, isTrue);
    expect(blank.id, isNot(template.id));

    final scene = XFile('assets/visualization/bedroom_interior.glb');
    final attached = await store.addModel(blank, scene);
    final reopened = await LumenProjectStore(root: root).list();
    expect(reopened.singleWhere((project) => project.id == blank.id).modelPath,
        attached.modelPath);
    expect(await File(attached.modelPath!).length(), await scene.length());
    expect(
        reopened.singleWhere((project) => project.id == template.id).templateId,
        'bedroom');

    final malformed = XFile.fromData(Uint8List(22), name: 'invalid.glb');
    await expectLater(
        store.create(name: 'Yaroqsiz', isExterior: true, model: malformed),
        throwsFormatException);
    expect(await store.list(), hasLength(2));
  });

  testWidgets('start screen exposes project and settings actions',
      (tester) async {
    tester.view.physicalSize = const Size(390, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final actions = <String>[];
    await tester.pumpWidget(MaterialApp(
      home: LumenStartScreen(
        entries: [
          LumenStartEntry(
              title: 'Namuna',
              subtitle: 'Test',
              category: 'Interyer',
              sample: true,
              onOpen: () => actions.add('sample')),
        ],
        onCreate: () => actions.add('create'),
        onOpen: () => actions.add('open'),
        onSettings: () => actions.add('settings'),
        onRefresh: () {},
      ),
    ));
    await tester.tap(find.text('Sozlamalar'));
    await tester.tap(find.text('Yangi loyiha'));
    await tester.tap(find.text('Loyihani ochish'));
    expect(actions, ['settings', 'create', 'open']);
    expect(find.text('LUMEN'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
