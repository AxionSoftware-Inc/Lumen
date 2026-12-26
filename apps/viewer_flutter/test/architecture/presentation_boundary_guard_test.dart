import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('presentation boundaries', () {
    test('viewer presentation never imports infrastructure or settings store',
        () {
      final root = _sourceRoot();
      final presentationDir =
          Directory('${root.path}/features/viewer/presentation');
      final violations = <String>[];

      for (final file in _dartFiles(presentationDir)) {
        final relative = _relativeTo(root, file);
        final text = file.readAsStringSync();
        if (text.contains('/infrastructure/') ||
            text.contains('../infrastructure/') ||
            text.contains('app_settings_store.dart')) {
          violations.add(relative);
        }
      }

      expect(
        violations,
        isEmpty,
        reason: 'Presentation code must depend on domain/application contracts '
            'and composition dependencies, never directly on infrastructure.',
      );
    });

    test('lumen_start_screen stays free of IO, MethodChannel, and infra', () {
      final root = _sourceRoot();
      final file = File(
        '${root.path}/features/viewer/presentation/lumen_start_screen.dart',
      );
      final source = file.readAsStringSync();

      expect(source, isNot(contains("import 'dart:io'")));
      expect(source, isNot(contains('MethodChannel')));
      expect(source, isNot(contains('infrastructure/')));
    });

    test('viewer_app_shell stays lean and delegates state to controllers', () {
      final root = _sourceRoot();
      final shell = File(
        '${root.path}/features/viewer/presentation/viewer_app_shell.dart',
      );
      final lines = shell.readAsLinesSync();
      final source = lines.join('\n');

      expect(
        lines.length,
        lessThan(600),
        reason: 'viewer_app_shell.dart should remain a thin presentation shell.',
      );
      expect(source, isNot(contains('MethodChannel(')));
      expect(source, contains('ViewerProjectController'));
      expect(source, contains('ViewportSessionController'));
    });

    test('viewer_app has no legacy part-of files', () {
      final root = _sourceRoot();
      final unexpected = <String>[];

      for (final file in _dartFiles(root)) {
        if (file.readAsStringSync().contains("part of 'viewer_app.dart';")) {
          unexpected.add(_relativeTo(root, file));
        }
      }

      expect(unexpected, isEmpty);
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

Iterable<File> _dartFiles(Directory root) sync* {
  if (!root.existsSync()) return;
  for (final entity in root.listSync(recursive: true, followLinks: false)) {
    if (entity is File && entity.path.endsWith('.dart')) yield entity;
  }
}

String _relativeTo(Directory root, File file) {
  final normalizedRoot = root.path.replaceAll('\\', '/');
  final normalizedFile = file.path.replaceAll('\\', '/');
  if (normalizedFile.startsWith('$normalizedRoot/')) {
    return normalizedFile.substring(normalizedRoot.length + 1);
  }
  return normalizedFile;
}
