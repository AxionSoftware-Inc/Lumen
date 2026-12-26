import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../application/viewer_ports.dart';
import '../domain/viewer_project_item.dart';
import 'importer/platform_file_picker.dart';
import 'lumen_model_importer.dart';
import 'lumen_project_store.dart';

/// Concrete repository backed by [LumenProjectStore], [PlatformFilePicker],
/// and the `lumen/visualization_models` MethodChannel.
final class LocalViewerProjectRepository
    implements ViewerProjectRepository, LibraryAssetFilePicker {
  const LocalViewerProjectRepository({
    LumenProjectStore projectStore = const LumenProjectStore(),
  }) : _projectStore = projectStore;

  static const MethodChannel _modelsChannel =
      MethodChannel('lumen/visualization_models');

  final LumenProjectStore _projectStore;

  @override
  Future<List<LumenProject>> listSaved() => _projectStore.list();

  @override
  Future<List<ViewerProjectItem>> listExternalModels() async {
    final raw =
        await _modelsChannel.invokeMethod<List<Object?>>('listExternalModels');
    if (raw == null) return const <ViewerProjectItem>[];
    final items = <ViewerProjectItem>[];
    for (final entry in raw) {
      if (entry is! Map) continue;
      final name = entry['name']?.toString() ?? '';
      final path = entry['path']?.toString() ?? '';
      final bytes = (entry['sizeBytes'] as num?)?.toDouble() ?? 0.0;
      if (name.isEmpty || path.isEmpty) continue;
      final lower = name.toLowerCase();
      final isExterior = isExteriorProjectName(lower);
      final isPkg = lower.endsWith('.lumenpkg');
      final mb = (bytes / (1024 * 1024)).toStringAsFixed(1);
      final displayName = name
          .replaceAll(RegExp(r'\.(glb|lumenpkg)$', caseSensitive: false), '')
          .replaceAll('-', ' ')
          .replaceAll('_', ' ')
          .trim();
      items.add(
        ViewerProjectItem(
          id: lower == 'modern-apartment-4k.glb' ? 'apartment4k' : path,
          title: displayName.isEmpty ? name : displayName,
          subtitle: isPkg
              ? 'PC Pre-Bake Paket (Tezkor .lumenpkg)'
              : 'Qurilma xotirasidagi 3D GLB sahna',
          category: isExterior ? 'Eksteryer' : 'Interyer 4K',
          sizeLabel: '$mb MB',
          isExterior: isExterior,
          filePath: path,
        ),
      );
    }
    return items;
  }

  @override
  Future<LumenProject> createProject({
    required String name,
    required bool isExterior,
    String? templateId,
  }) =>
      _projectStore.create(
        name: name,
        isExterior: isExterior,
        templateId: templateId,
      );

  @override
  Future<LumenProject?> importProjectFromPicker({LumenProject? into}) async {
    try {
      final selection = await PlatformFilePicker.pickModelFiles();
      if (selection == null) return null;
      try {
        final selected = selection.primary;
        if (into != null) {
          return await _projectStore.addModel(
            into,
            selected,
            companionFiles: selection.companions,
          );
        }
        final name = LumenModelImporter.stripExtension(selected.name);
        return await _projectStore.create(
          name: name.isEmpty
              ? 'Import qilingan loyiha'
              : String.fromCharCodes(name.runes.take(64)),
          isExterior: isExteriorProjectName(name),
          model: selected,
          companionFiles: selection.companions,
        );
      } finally {
        await PlatformFilePicker.cleanupStaging(selection.stagingDir);
      }
    } on PlatformException catch (error, stackTrace) {
      debugPrint('Lumen import platform error: $error\n$stackTrace');
      throw ViewerOperationException(
        error.message ?? 'Fayl tanlashda xatolik yuz berdi.',
      );
    } on FileSystemException catch (error, stackTrace) {
      debugPrint('Lumen import IO error: $error\n$stackTrace');
      throw const ViewerOperationException(
          'Faylni o‘qib yoki saqlab bo‘lmadi.');
    }
  }

  @override
  Future<void> deleteProject(LumenProject project) =>
      _projectStore.delete(project);

  @override
  Future<PickedLibraryAsset?> pickLibraryAsset() async {
    final selection = await PlatformFilePicker.pickModelFiles();
    if (selection == null) return null;
    return PickedLibraryAsset(
      path: selection.primary.path,
      cleanup: () => PlatformFilePicker.cleanupStaging(selection.stagingDir),
    );
  }
}
