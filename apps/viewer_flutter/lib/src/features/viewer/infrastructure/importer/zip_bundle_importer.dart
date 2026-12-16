import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../lumen_model_importer.dart';
import 'model_import_types.dart';

class ZipBundleImporter {
  static const List<ModelImportFormat> _priority = <ModelImportFormat>[
    ModelImportFormat.glb,
    ModelImportFormat.gltf,
    ModelImportFormat.fbx,
    ModelImportFormat.obj,
    ModelImportFormat.dae,
    ModelImportFormat.stl,
    ModelImportFormat.ply,
    ModelImportFormat.ifc,
    ModelImportFormat.dxf,
  ];

  static Uint8List convertToGlb(Uint8List zipBytes) {
    final Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(zipBytes);
    } catch (_) {
      throw const FormatException('ZIP arxivini ochib bo‘lmadi.');
    }

    final files = <String, Uint8List>{};
    for (final entry in archive.files) {
      if (!entry.isFile) continue;
      final normalized = CompanionResolver.normalizeRelativePath(entry.name);
      if (normalized.isEmpty ||
          normalized.startsWith('__MACOSX/') ||
          normalized.contains('/._') ||
          normalized.startsWith('._')) {
        continue;
      }
      files[normalized] = entry.content;
    }

    if (files.isEmpty) {
      throw const FormatException('ZIP arxivida fayllar topilmadi.');
    }

    for (final format in _priority) {
      final ext = '.${format.extension}';
      final candidates = files.entries
          .where((e) => e.key.toLowerCase().endsWith(ext))
          .toList();
      if (candidates.isEmpty) continue;

      candidates.sort((a, b) {
        final aLower = a.key.toLowerCase();
        final bLower = b.key.toLowerCase();
        final aLight = aLower.contains('lightweight') || aLower.contains('low');
        final bLight = bLower.contains('lightweight') || bLower.contains('low');
        if (aLight != bLight) return aLight ? 1 : -1;
        return b.value.length.compareTo(a.value.length);
      });

      final chosen = candidates.first;
      final slash = chosen.key.lastIndexOf('/');
      final baseDir = slash >= 0 ? chosen.key.substring(0, slash) : '';

      return LumenModelImporter.convertToGlb(
        filename: chosen.key,
        bytes: chosen.value,
        companionFiles: files,
        baseDir: baseDir,
      );
    }

    throw const FormatException(
      'ZIP ichida 3D model topilmadi (GLB, glTF, OBJ, FBX, STL, PLY, DAE, IFC yoki DXF).',
    );
  }
}
