import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';

import '../../../core/infrastructure/io/atomic_file_writer.dart';
import '../../../core/infrastructure/storage/app_project_storage.dart';
import 'importer/model_import_types.dart';
import 'lumen_model_importer.dart';

class LumenProject {
  const LumenProject({
    required this.id,
    required this.name,
    required this.isExterior,
    this.templateId,
    this.modelPath,
    this.sizeBytes = 0,
    this.sourceFormat,
  });

  final String id;
  final String name;
  final bool isExterior;
  final String? templateId;
  final String? modelPath;
  final int sizeBytes;
  final String? sourceFormat;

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
    List<XFile> companionFiles = const <XFile>[],
  }) async {
    final title = name.trim();
    if (title.isEmpty || title.runes.length > 64) {
      throw const FormatException(
          'Loyiha nomi 1–64 ta belgidan iborat bo‘lsin.');
    }
    final directory = await (await _directory()).createTemp('project-');
    try {
      final copied = model == null
          ? null
          : await _copyModel(directory, model, companionFiles);
      await _write(
        directory,
        title,
        isExterior,
        templateId,
        copied?.$1,
        sourceFormat: copied?.$2,
      );
      return await _read(directory);
    } catch (_) {
      await directory.delete(recursive: true);
      rethrow;
    }
  }

  Future<LumenProject> addModel(
    LumenProject project,
    XFile model, {
    List<XFile> companionFiles = const <XFile>[],
  }) async {
    if (!project.isEmpty ||
        !RegExp(r'^project-[A-Za-z0-9_-]+$').hasMatch(project.id)) {
      throw const FormatException('Bu loyihada sahna mavjud.');
    }
    final directory = Directory(_join((await _directory()).path, project.id));
    final latest = await _read(directory);
    if (!latest.isEmpty) {
      throw const FormatException('Bu loyihada sahna mavjud.');
    }
    final (filename, sourceFormat) =
        await _copyModel(directory, model, companionFiles);
    try {
      await _write(
        directory,
        latest.name,
        latest.isExterior,
        null,
        filename,
        sourceFormat: sourceFormat,
      );
    } catch (_) {
      await File(_join(directory.path, filename)).delete();
      rethrow;
    }
    return _read(directory);
  }

  Future<void> delete(LumenProject project) async {
    if (!RegExp(r'^project-[A-Za-z0-9_-]+$').hasMatch(project.id)) {
      throw const FormatException('Loyiha identifikatori noto‘g‘ri.');
    }
    final directory = Directory(_join((await _directory()).path, project.id));
    if (await directory.exists()) {
      await directory.delete(recursive: true);
    }
  }

  Future<(String, String)> _copyModel(
    Directory directory,
    XFile source,
    List<XFile> explicitCompanions,
  ) async {
    final rawName = source.name.split(RegExp(r'[/\\]')).last.trim();
    final headerSnippet = await _readHeaderSnippet(source);
    final format = LumenModelImporter.detectFormat(
      filename: rawName,
      headerBytes: headerSnippet,
    );
    if (format == null) {
      throw const FormatException(
        'Qo‘llab-quvvatlanadigan 3D modelni tanlang: GLB, glTF, OBJ, FBX, STL, PLY, DAE, IFC, DXF yoki ZIP.',
      );
    }

    final stripped = LumenModelImporter.stripExtension(rawName)
        .replaceAll(RegExp(r'[^a-zA-Z0-9_.-]'), '_');
    final safeBase = stripped.isEmpty ? 'model' : stripped;
    final outExt = format == ModelImportFormat.lumenpkg ? 'lumenpkg' : 'glb';
    final filename = '$safeBase.$outExt';
    final effectiveFilename = LumenModelImporter.isSupportedFilename(rawName)
        ? rawName
        : '$safeBase.${format.extension}';

    final target = File(_join(directory.path, filename));
    final staged = File(_join(directory.path, 'model.part'));
    try {
      if (format == ModelImportFormat.lumenpkg) {
        final output = staged.openWrite();
        try {
          await output.addStream(source.openRead());
        } finally {
          await output.close();
        }
        final input = await staged.open();
        try {
          final header = await input.read(4);
          if (header.length != 4 || header[0] != 0x50 || header[1] != 0x4B) {
            throw const FormatException('Lumen Package (.lumenpkg) fayli yaroqsiz.');
          }
        } finally {
          await input.close();
        }
      } else if (format == ModelImportFormat.glb) {
        final output = staged.openWrite();
        try {
          await output.addStream(source.openRead());
        } finally {
          await output.close();
        }
        int? trimLength;
        final input = await staged.open();
        try {
          final header = await input.read(20);
          if (header.length != 20) {
            throw const FormatException('GLB fayli to‘liq emas.');
          }
          final data = ByteData.sublistView(header);
          final fileLength = await input.length();
          final declaredLength = data.getUint32(8, Endian.little);
          final jsonLength = data.getUint32(12, Endian.little);
          final trailing = fileLength - declaredLength;
          if (data.getUint32(0, Endian.little) != 0x46546c67 ||
              data.getUint32(4, Endian.little) != 2 ||
              declaredLength < 20 ||
              declaredLength > fileLength ||
              trailing > 4 ||
              data.getUint32(16, Endian.little) != 0x4e4f534a ||
              jsonLength == 0 ||
              jsonLength % 4 != 0 ||
              jsonLength > declaredLength - 20) {
            throw const FormatException('GLB fayli yaroqsiz yoki to‘liq emas.');
          }
          if (trailing > 0) trimLength = declaredLength;
        } finally {
          await input.close();
        }
        if (trimLength != null) {
          final raf = await staged.open(mode: FileMode.append);
          try {
            await raf.truncate(trimLength);
          } finally {
            await raf.close();
          }
        }
      } else {
        final rawBytes = await source.readAsBytes();
        final companions = await _loadCompanionFiles(
          source.path,
          explicitCompanions,
        );
        final glbBytes = await LumenModelImporter.convertToGlbAsync(
          filename: effectiveFilename,
          bytes: rawBytes,
          companionFiles: companions,
        );
        LumenModelImporter.validateGlb(glbBytes);
        await staged.writeAsBytes(glbBytes, flush: true);
      }
      await staged.rename(target.path);
      return (filename, format.label);
    } finally {
      if (await staged.exists()) await staged.delete();
    }
  }

  Future<Uint8List> _readHeaderSnippet(XFile source) async {
    try {
      final builder = BytesBuilder(copy: false);
      await for (final chunk in source.openRead(0, 8192)) {
        builder.add(chunk);
        if (builder.length >= 8192) break;
      }
      return builder.toBytes();
    } catch (_) {
      return Uint8List(0);
    }
  }

  Future<Map<String, Uint8List>> _loadCompanionFiles(
    String path,
    List<XFile> explicitCompanions,
  ) async {
    final result = <String, Uint8List>{};
    if (path.isNotEmpty) {
      try {
        final parent = File(path).parent;
        if (await parent.exists()) {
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
        }
      } catch (_) {
        // Android content:// URIs or restricted folders may not expose siblings.
      }
    }

    for (final companion in explicitCompanions) {
      try {
        final bytes = await companion.readAsBytes();
        if (bytes.isEmpty || bytes.length > 64 * 1024 * 1024) continue;
        final base = companion.name.split(RegExp(r'[/\\]')).last;
        if (base.isEmpty) continue;
        result[base] = bytes;
        result[base.toLowerCase()] = bytes;
      } catch (_) {
        // Ignore unreadable explicit companion.
      }
    }
    return result;
  }

  Future<void> _write(
    Directory directory,
    String name,
    bool exterior,
    String? template,
    String? model, {
    String? sourceFormat,
  }) =>
      atomicWriteString(
          File(_join(directory.path, 'project.json')),
          jsonEncode({
            'name': name,
            'exterior': exterior,
            'template': template,
            'model': model,
            if (sourceFormat != null) 'sourceFormat': sourceFormat,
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
            !RegExp(r'^[\w.-]+\.(glb|lumenpkg)$', caseSensitive: false)
                .hasMatch(model))) {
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
      sourceFormat: data['sourceFormat'] is String
          ? data['sourceFormat'] as String
          : null,
    );
  }

  static String _join(String left, String right) =>
      '$left${Platform.pathSeparator}$right';
}
