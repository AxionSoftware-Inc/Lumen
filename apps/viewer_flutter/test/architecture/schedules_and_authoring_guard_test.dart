import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('schedules feature has zero imports from authoring feature', () {
    final root = _sourceRoot();
    final schedulesDir = Directory('${root.path}/features/schedules');
    final violations = <String>[];

    for (final entity
        in schedulesDir.listSync(recursive: true, followLinks: false)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final source = entity.readAsStringSync();
      if (source.contains('features/authoring/') ||
          source.contains('../authoring/') ||
          source.contains('render_scene_editor.dart')) {
        violations.add(entity.path);
      }
    }

    expect(
      violations,
      isEmpty,
      reason: 'features/schedules must depend on core/application/render_scene '
          'instead of features/authoring.',
    );
  });

  test('quantity_schedule_dialog stays lean and modular', () {
    final root = _sourceRoot();
    final dialogFile = File(
      '${root.path}/features/schedules/presentation/quantity_schedule_dialog.dart',
    );
    final tableShellFile = File(
      '${root.path}/features/schedules/presentation/widgets/schedule_data_table_shell.dart',
    );

    expect(tableShellFile.existsSync(), isTrue);
    expect(
      dialogFile.readAsLinesSync().length,
      lessThan(350),
      reason: 'quantity_schedule_dialog.dart should delegate UI widgets to '
          'features/schedules/presentation/widgets/.',
    );
  });

  test('authoring presentation handlers stay lean and modular', () {
    final root = _sourceRoot();
    final files = <String>[
      '${root.path}/features/authoring/presentation/tools/surface_editing_viewport_handler.dart',
      '${root.path}/features/authoring/presentation/tools/wall_editing_viewport_handler.dart',
      '${root.path}/features/authoring/presentation/authoring_state_coordinator.dart',
    ];

    for (final path in files) {
      final file = File(path);
      expect(file.existsSync(), isTrue, reason: 'Missing $path');
      expect(
        file.readAsLinesSync().length,
        lessThan(400),
        reason: '$path should stay under 400 lines via focused collaborators.',
      );
    }
  });

  test('RenderSceneEditor fallback mesh synthesis stays removed from lib', () {
    final root = _sourceRoot();
    final sceneDir = Directory(
      '${root.path}/features/authoring/application/scene',
    );
    final editorFile = File('${sceneDir.path}/render_scene_editor.dart');
    final source = editorFile.readAsStringSync();
    final partMatches =
        RegExp(r"""^part\s+'([^']+)';""", multiLine: true).allMatches(source);

    expect(
      partMatches,
      isEmpty,
      reason: 'Legacy Dart fallback mesh-synthesis parts belong in '
          'test/support/legacy_scene/, not in production lib/.',
    );

    final dartFiles = sceneDir
        .listSync()
        .whereType<File>()
        .where((file) => file.path.endsWith('.dart'))
        .toList(growable: false);
    for (final file in dartFiles) {
      final name = file.uri.pathSegments.last;
      expect(
        name.startsWith('render_scene_editor_authoring_') ||
            name == 'render_scene_editor_modifications.dart',
        isFalse,
        reason: 'Fallback mesh editor file $name must not live in lib/.',
      );
    }

    final totalLines = dartFiles.fold<int>(
      0,
      (sum, file) => sum + file.readAsLinesSync().length,
    );
    expect(
      totalLines,
      lessThan(2100),
      reason: 'features/authoring/application/scene/ should stay lean (< 2100 lines).',
    );
  });

  test('workspace callback-wiring layer stays collapsed via runtime & bridges', () {
    final root = _sourceRoot();
    final workspaceDir = '${root.path}/features/viewer/presentation/workspace';
    expect(
      File('$workspaceDir/workspace_ui_wiring.dart').existsSync(),
      isFalse,
      reason: 'workspace_ui_wiring.dart was replaced by WorkspaceRuntimeContext.',
    );
    for (final name in <String>[
      'workspace_coordinator_bundle.dart',
      'workspace_project_wiring.dart',
      'workspace_authoring_wiring.dart',
    ]) {
      final file = File('$workspaceDir/$name');
      expect(file.existsSync(), isTrue);
      expect(
        file.readAsLinesSync().length,
        lessThan(250),
        reason: '$name should remain a concise bridge/assembler (< 250 lines).',
      );
    }
  });
}

Directory _sourceRoot() {
  final local = Directory('lib/src');
  if (local.existsSync()) return local.absolute;
  final repo = Directory('apps/viewer_flutter/lib/src');
  if (repo.existsSync()) return repo.absolute;
  throw StateError('Could not locate viewer_flutter lib/src.');
}
