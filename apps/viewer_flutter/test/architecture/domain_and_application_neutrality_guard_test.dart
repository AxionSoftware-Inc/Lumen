import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('domain and application neutrality', () {
    test('viewer domain and application directories are populated', () {
      final root = _sourceRoot();
      final domainFiles =
          _dartFiles(Directory('${root.path}/features/viewer/domain')).toList();
      final appFiles =
          _dartFiles(Directory('${root.path}/features/viewer/application'))
              .toList();

      expect(domainFiles, isNotEmpty);
      expect(appFiles, isNotEmpty);
    });

    test('domain files stay pure Dart without higher layers or platform IO', () {
      final root = _sourceRoot();
      final violations = <String>[];
      const forbidden = <String>[
        "import 'dart:io'",
        "import 'dart:ffi'",
        'package:flutter/',
        'package:file_selector/',
        '/application/',
        '/infrastructure/',
        '/presentation/',
      ];

      for (final file in _dartFiles(root)) {
        final relative = _relativeTo(root, file);
        if (!relative.contains('/domain/')) continue;
        final text = file.readAsStringSync();
        for (final token in forbidden) {
          if (text.contains(token)) {
            violations.add('$relative -> $token');
          }
        }
      }

      expect(
        violations,
        isEmpty,
        reason: 'Domain modules must remain pure Dart and must not depend on '
            'application, infrastructure, presentation, Flutter, or platform I/O.',
      );
    });

    test('application files stay pure Dart without infrastructure or UI', () {
      final root = _sourceRoot();
      final violations = <String>[];
      const forbidden = <String>[
        "import 'dart:io'",
        "import 'dart:ffi'",
        'package:flutter/',
        'package:file_selector/',
        '/infrastructure/',
        '/presentation/',
      ];

      for (final file in _dartFiles(root)) {
        final relative = _relativeTo(root, file);
        if (!relative.contains('/application/')) continue;
        final text = file.readAsStringSync();
        for (final token in forbidden) {
          if (text.contains(token)) {
            violations.add('$relative -> $token');
          }
        }
      }

      expect(
        violations,
        isEmpty,
        reason: 'Application controllers must talk to ports only and remain '
            'free of Flutter, FFI, platform I/O, infrastructure, and UI imports.',
      );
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
