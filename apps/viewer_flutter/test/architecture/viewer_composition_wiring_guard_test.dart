import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('viewer composition wiring', () {
    test('composition root wires repositories and viewport gateway', () {
      final root = _sourceRoot();
      final deps = File(
        '${root.path}/app/composition/viewer_app_dependencies.dart',
      );
      expect(deps.existsSync(), isTrue);

      final source = deps.readAsStringSync();
      expect(source, contains('ViewerProjectRepository'));
      expect(source, contains('LibraryAssetFilePicker'));
      expect(source, contains('SettingsRepository'));
      expect(source, contains('ViewportChannelGateway'));
      expect(source, contains('factory ViewerAppDependencies.live()'));
    });

    test('viewer_app_shell consumes ViewerAppDependencies without concrete infra',
        () {
      final root = _sourceRoot();
      final shell = File(
        '${root.path}/features/viewer/presentation/viewer_app_shell.dart',
      ).readAsStringSync();

      expect(shell, contains('ViewerAppDependencies'));
      expect(shell, isNot(contains('LumenProjectStore')));
      expect(shell, isNot(contains('PlatformFilePicker')));
      expect(shell, isNot(contains('MethodChannelViewportGateway')));
      expect(shell, isNot(contains('ViewerAppSettingsStore')));
    });

    test('navigation controls do not own libraryState channel events', () {
      final root = _sourceRoot();
      final nav = File(
        '${root.path}/features/viewer/presentation/viewport/visualization_navigation_controls.dart',
      ).readAsStringSync();

      expect(nav, isNot(contains("'libraryState'")));
      expect(nav, isNot(contains('onLibraryStateChanged')));
    });
  });
}

Directory _sourceRoot() {
  final local = Directory('lib/src');
  if (local.existsSync()) return local.absolute;
  final repo = Directory('apps/viewer_flutter/lib/src');
  if (repo.existsSync()) return repo.absolute;
  throw StateError('Could not locate apps/viewer_flutter/lib/src.');
}
