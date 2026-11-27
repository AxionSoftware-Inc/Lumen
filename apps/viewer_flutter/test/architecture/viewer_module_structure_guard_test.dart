import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('workspace_chrome remains a pure barrel file without part directives', () {
    final root = _sourceRoot();
    final chrome = File(
      '${root.path}/features/viewer/presentation/workspace/workspace_chrome.dart',
    ).readAsStringSync();

    expect(
      chrome,
      isNot(contains(RegExp(r'^part\s+', multiLine: true))),
      reason: 'workspace_chrome.dart should export independent libraries '
          'instead of coupling them with part/part-of directives.',
    );
  });

  test('viewer_home_page_state delegates coordinator wiring and stays lean', () {
    final root = _sourceRoot();
    final stateFile = File(
      '${root.path}/features/viewer/presentation/workspace/viewer_home_page_state.dart',
    );
    final lines = stateFile.readAsLinesSync();

    expect(
      lines.length,
      lessThan(500),
      reason: 'viewer_home_page_state.dart must stay a lean State shell; '
          'extract new logic into dedicated coordinators/helpers.',
    );
    expect(
      lines.join('\n'),
      contains('WorkspaceCoordinatorAssembler.assemble('),
    );
  });

  test('plan_scene_mixin keeps wall footprint painting in plan_walls_mixin', () {
    final root = _sourceRoot();
    final sceneMixin = File(
      '${root.path}/features/viewer/presentation/viewport/painters/plan_scene_mixin.dart',
    );
    final wallsMixin = File(
      '${root.path}/features/viewer/presentation/viewport/painters/plan_walls_mixin.dart',
    );

    expect(wallsMixin.existsSync(), isTrue);
    expect(
      sceneMixin.readAsStringSync(),
      isNot(contains('void drawPlanWallFootprints(')),
      reason: 'Wall footprint painting belongs in plan_walls_mixin.dart.',
    );
    expect(
      sceneMixin.readAsLinesSync().length,
      lessThan(720),
      reason: 'plan_scene_mixin.dart should remain focused on shared plan helpers.',
    );
  });

  test('viewport presentation does not import workspace presentation', () {
    final root = _sourceRoot();
    final viewportDir = Directory(
      '${root.path}/features/viewer/presentation/viewport',
    );
    final violations = <String>[];
    for (final entity in viewportDir.listSync(recursive: true, followLinks: false)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final source = entity.readAsStringSync();
      if (source.contains('presentation/workspace/') ||
          source.contains('../workspace/')) {
        violations.add(entity.path);
      }
    }
    expect(
      violations,
      isEmpty,
      reason: 'Viewport rendering/interaction must not depend on workspace UI.',
    );
  });

  test('workspace_coordinator_bundle stays modular and under 500 lines', () {
    final root = _sourceRoot();
    final bundleFile = File(
      '${root.path}/features/viewer/presentation/workspace/workspace_coordinator_bundle.dart',
    );
    expect(
      bundleFile.readAsLinesSync().length,
      lessThan(500),
      reason: 'Coordinator wiring should stay split across authoring, project, and UI wirers.',
    );
  });
}

Directory _sourceRoot() {
  final local = Directory('lib/src');
  if (local.existsSync()) return local.absolute;
  final repo = Directory('apps/viewer_flutter/lib/src');
  if (repo.existsSync()) return repo.absolute;
  throw StateError('Could not locate viewer_flutter lib/src.');
}
