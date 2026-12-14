import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';

import '../../../core/infrastructure/io/atomic_file_writer.dart';
import '../../../core/infrastructure/storage/app_project_storage.dart';
import 'lumen_model_importer.dart';

class LumenProject {
  const LumenProject({
    required this.id,
    required this.name,
    required this.isExterior,
    this.templateId,
    this.modelPath,
    this.sizeBytes = 0,
  });

  final String id;
  final String name;
  final bool isExterior;
  final String? templateId;
  final String? modelPath;
  final int sizeBytes;

  bool get isEmpty => templateId == null && modelPath == null;
}

/// Keeps project records and imported models in app-owned persistent storage.
class LumenProjectStore {
  const LumenProjectStore({this.root});

  final Directory? root;

  Future<Directory> _directory() async {
    final directory = root ??
        Directory(_join(
            (await AppProjectStorage.projectDirectory()).path, 'lumen-scenes'));
    return directory.create(recursive: true);
  }

  Future<List<LumenProject>> list() async {
    final root = await _directory();
    final projects = <(LumenProject, DateTime)>[];
    await for (final item in root.list(followLinks: false)) {
      if (item is! Directory) continue;
      try {
        final project = await _read(item);
        final changed =
            await File(_join(item.path, 'project.json')).lastModified();
        projects.add((project, changed));
      } on FormatException {
        // One unreadable record does not hide other projects.
      } on FileSystemException {
        // An interrupted import may still be staging its record.
      }
    }
    projects.sort((a, b) => b.$2.compareTo(a.$2));
    return projects.map((item) => item.$1).toList();
  }

  Future<LumenProject> create({
    required String name,
    required bool isExterior,
    String? templateId,
    XFile? model,
  }) async {
    final title = name.trim();
    if (title.isEmpty || title.runes.length > 64) {
      throw const FormatException(
          'Loyiha nomi 1–64 ta belgidan iborat bo‘lsin.');
    }
    final directory = await (await _directory()).createTemp('project-');
    try {
      final filename =
          model == null ? null : await _copyModel(directory, model);
      await _write(directory, title, isExterior, templateId, filename);
      return await _read(directory);
    } catch (_) {
      await directory.delete(recursive: true);
      rethrow;
    }
  }

  Future<LumenProject> addModel(LumenProject project, XFile model) async {
    if (!project.isEmpty ||
        !RegExp(r'^project-[A-Za-z0-9_-]+$').hasMatch(project.id)) {
      throw const FormatException('Bu loyihada sahna mavjud.');
    }
    final directory = Directory(_join((await _directory()).path, project.id));
    final latest = await _read(directory);
    if (!latest.isEmpty) {
      throw const FormatException('Bu loyihada sahna mavjud.');
    }
    final filename = await _copyModel(directory, model);
    try {
      await _write(directory, latest.name, latest.isExterior, null, filename);
    } catch (_) {
      await File(_join(directory.path, filename)).delete();
      rethrow;
    }
    return _read(directory);
  }

  Future<String> _copyModel(Directory directory, XFile source) async {
    final name = source.name.split(RegExp(r'[/\\]')).last;
    if (!LumenModelImporter.isSupportedFilename(name)) {
      throw const FormatException(
        'Qo‘llab-quvvatlanadigan 3D modelni tanlang: GLB, glTF, OBJ, STL, PLY yoki ZIP.',
      );
    }
    final isNativeGlb = name.toLowerCase().endsWith('.glb');
    final baseName = LumenModelImporter.stripExtension(name)
        .replaceAll(RegExp(r'[^a-zA-Z0-9_.-]'), '_');
    final filename = '${baseName.isEmpty ? 'model' : baseName}.glb';
    final target = File(_join(directory.path, filename));
    final staged = File(_join(directory.path, 'model.part'));
    try {
      if (isNativeGlb) {
        final output = staged.openWrite();
        try {
          await output.addStream(source.openRead());
        } finally {
          await output.close();
        }
        final input = await staged.open();
        try {
          final header = await input.read(20);
          if (header.length != 20) {
            throw const FormatException('GLB fayli to‘liq emas.');
          }
          final data = ByteData.sublistView(header);
          final length = await input.length();
          final jsonLength = data.getUint32(12, Endian.little);
          if (data.getUint32(0, Endian.little) != 0x46546c67 ||
              data.getUint32(4, Endian.little) != 2 ||
              data.getUint32(8, Endian.little) != length ||
              data.getUint32(16, Endian.little) != 0x4e4f534a ||
              jsonLength == 0 ||
              jsonLength % 4 != 0 ||
              jsonLength > length - 20) {
            throw const FormatException('GLB fayli yaroqsiz yoki to‘liq emas.');
          }
        } finally {
          await input.close();
        }
      } else {
        final rawBytes = await source.readAsBytes();
        final companions = await _loadCompanionFiles(source.path);
        final glbBytes = LumenModelImporter.convertToGlb(
          filename: name,
          bytes: rawBytes,
          companionFiles: companions,
        );
        LumenModelImporter.validateGlb(glbBytes);
        await staged.writeAsBytes(glbBytes, flush: true);
      }
      await staged.rename(target.path);
      return filename;
    } finally {
      if (await staged.exists()) await staged.delete();
    }
  }

  Future<Map<String, Uint8List>> _loadCompanionFiles(String path) async {
    if (path.isEmpty) return const <String, Uint8List>{};
    final result = <String, Uint8List>{};
    try {
      final parent = File(path).parent;
      if (!await parent.exists()) return result;
      await for (final entity in parent.list(followLinks: false)) {
        if (entity is! File) continue;
        final lower = entity.path.toLowerCase();
        if (lower.endsWith('.bin') ||
            lower.endsWith('.mtl') ||
            lower.endsWith('.png') ||
            lower.endsWith('.jpg') ||
            lower.endsWith('.jpeg') ||
            lower.endsWith('.webp')) {
          final len = await entity.length();
          if (len > 0 && len <= 64 * 1024 * 1024) {
            final bytes = await entity.readAsBytes();
            final base = entity.path.split(RegExp(r'[/\\]')).last;
            result[base] = bytes;
            result[base.toLowerCase()] = bytes;
          }
        }
      }
    } catch (_) {
      // Android content:// URIs may not expose sibling files; ZIP bundles handle those.
    }
    return result;
  }

  Future<void> _write(Directory directory, String name, bool exterior,
          String? template, String? model) =>
      atomicWriteString(
          File(_join(directory.path, 'project.json')),
          jsonEncode({
            'name': name,
            'exterior': exterior,
            'template': template,
            'model': model,
          }));

  Future<LumenProject> _read(Directory directory) async {
    final manifest = File(_join(directory.path, 'project.json'));
    final data = jsonDecode(await manifest.readAsString());
    if (data is! Map || data['name'] is! String || data['exterior'] is! bool) {
      throw const FormatException('Loyiha ma’lumotlari yaroqsiz.');
    }
    final model = data['model'];
    if (model != null &&
        (model is! String ||
            !RegExp(r'^[\w.-]+\.glb$', caseSensitive: false).hasMatch(model))) {
      throw const FormatException('Loyiha modelining yo‘li yaroqsiz.');
    }
    final file = model is String ? File(_join(directory.path, model)) : null;
    return LumenProject(
      id: directory.path.split(Platform.pathSeparator).last,
      name: data['name'] as String,
      isExterior: data['exterior'] as bool,
      templateId:
          data['template'] is String ? data['template'] as String : null,
      modelPath: file?.path,
      sizeBytes: file == null ? 0 : await file.length(),
    );
  }

  static String _join(String left, String right) =>
      '$left${Platform.pathSeparator}$right';
}
