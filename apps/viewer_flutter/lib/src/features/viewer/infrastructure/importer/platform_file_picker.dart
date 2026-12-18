import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';

import '../lumen_model_importer.dart';
import 'model_import_types.dart';

class PickedModelSelection {
  const PickedModelSelection({
    required this.primary,
    this.companions = const <XFile>[],
    this.stagingDir,
  });

  final XFile primary;
  final List<XFile> companions;
  final String? stagingDir;
}

class PlatformFilePicker {
  static const MethodChannel _channel = MethodChannel('lumen/file_import');

  static const List<ModelImportFormat> _selectionPriority = <ModelImportFormat>[
    ModelImportFormat.lumenpkg,
    ModelImportFormat.glb,
    ModelImportFormat.gltf,
    ModelImportFormat.zip,
    ModelImportFormat.fbx,
    ModelImportFormat.obj,
    ModelImportFormat.dae,
    ModelImportFormat.stl,
    ModelImportFormat.ply,
    ModelImportFormat.ifc,
    ModelImportFormat.dxf,
  ];

  static Future<PickedModelSelection?> pickModelFiles() async {
    if (Platform.isAndroid) {
      final raw = await _channel.invokeMethod<Map<Object?, Object?>>('pickModelFiles');
      if (raw == null) return null;
      final stagingDir = raw['stagingDir']?.toString();
      final rawFiles = raw['files'] as List<Object?>? ?? const <Object?>[];
      final picked = <XFile>[];
      for (final item in rawFiles) {
        if (item is! Map) continue;
        final path = item['path']?.toString() ?? '';
        final name = item['name']?.toString() ?? '';
        final mime = item['mimeType']?.toString();
        final size = (item['sizeBytes'] as num?)?.toInt();
        if (path.isEmpty) continue;
        picked.add(
          XFile(
            path,
            name: name.isNotEmpty ? name : path.split('/').last,
            length: size,
            mimeType: mime,
          ),
        );
      }
      if (picked.isEmpty) {
        await cleanupStaging(stagingDir);
        return null;
      }
      return _selectPrimary(picked, stagingDir: stagingDir);
    }

    final files = await openFiles(
      acceptedTypeGroups: const [
        XTypeGroup(
          label: '3D Modellar (GLB, glTF, OBJ, FBX, STL, PLY, DAE, IFC, DXF, ZIP)',
          extensions: LumenModelImporter.supportedExtensions,
        ),
        XTypeGroup(label: 'Barcha fayllar'),
      ],
    );
    if (files.isEmpty) return null;
    return _selectPrimary(files);
  }

  static Future<void> cleanupStaging(String? stagingDir) async {
    if (!Platform.isAndroid || stagingDir == null || stagingDir.isEmpty) return;
    try {
      await _channel.invokeMethod<void>('clearStagingDir', {'path': stagingDir});
    } catch (_) {
      // Best-effort staging cleanup only.
    }
  }

  static PickedModelSelection _selectPrimary(
    List<XFile> files, {
    String? stagingDir,
  }) {
    if (files.length == 1) {
      return PickedModelSelection(primary: files.first, stagingDir: stagingDir);
    }

    XFile? primary;
    for (final format in _selectionPriority) {
      final ext = '.${format.extension}';
      for (final file in files) {
        if (file.name.trim().toLowerCase().endsWith(ext)) {
          primary = file;
          break;
        }
      }
      if (primary != null) break;
    }

    primary ??= files.first;
    final companions = files.where((f) => !identical(f, primary)).toList(growable: false);
    return PickedModelSelection(
      primary: primary,
      companions: companions,
      stagingDir: stagingDir,
    );
  }
}
