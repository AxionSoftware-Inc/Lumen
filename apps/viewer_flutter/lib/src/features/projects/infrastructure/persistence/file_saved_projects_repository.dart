import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import '../../../../core/infrastructure/storage/app_project_storage.dart';
import '../../application/start_screen/saved_projects_repository.dart';
import '../../application/start_screen/start_screen_models.dart';

/// File-system based implementation of [SavedProjectsRepository].
///
/// Discovers and manages `.tbe.json` and `.bim.json` files stored in
/// canonical application project storage.
final class FileSavedProjectsRepository implements SavedProjectsRepository {
  const FileSavedProjectsRepository();

  static List<SavedProjectSummary>? _memoryCache;
  static Future<void>? _bundledProjectsFuture;

  /// Synchronously returns saved projects cached in memory during this session.
  static List<SavedProjectSummary> get cachedProjects =>
      _memoryCache == null
          ? const <SavedProjectSummary>[]
          : List<SavedProjectSummary>.unmodifiable(_memoryCache!);

  @override
  List<SavedProjectSummary> get initialCachedProjects => cachedProjects;

  static void invalidateMemoryCache() {
    _memoryCache = null;
  }

  static Future<void> _ensureBundledDefaultProjects(Directory directory) {
    return _bundledProjectsFuture ??= _copyBundledDefaultProjects(directory);
  }

  static Future<void> _copyBundledDefaultProjects(Directory directory) async {
    // Eski Revit eksportini tozalash
    try {
      final legacy = File(
        '${directory.path}${Platform.pathSeparator}Snowdon Towers Sample Architectural.tbe.bin',
      );
      if (await legacy.exists()) {
        await legacy.delete();
      }
    } catch (_) {}

    const bundledFileNames = <String>[
      'Structural.tbe.bin',
      'Electrical.tbe.bin',
      'HVAC.tbe.bin',
      'Plumbing.tbe.bin',
    ];
    for (final fileName in bundledFileNames) {
      try {
        final target = File(
          '${directory.path}${Platform.pathSeparator}$fileName',
        );
        final byteData = await rootBundle.load('assets/projects/$fileName');
        if (!await target.exists() ||
            await target.length() != byteData.lengthInBytes) {
          final bytes = byteData.buffer.asUint8List(
            byteData.offsetInBytes,
            byteData.lengthInBytes,
          );
          await target.writeAsBytes(bytes, flush: true);
        }
      } catch (_) {
        // Bundled assets are optional or might not exist in headless environments
      }
    }
  }

  @override
  Future<List<SavedProjectSummary>> list() async {
    try {
      final directory = await AppProjectStorage.projectDirectory();
      if (!await directory.exists()) {
        _memoryCache = const <SavedProjectSummary>[];
        return const <SavedProjectSummary>[];
      }

      await _ensureBundledDefaultProjects(directory);

      final entries = <SavedProjectSummary>[];
      final systemFiles = <String>{
        'start_screen_project_previews.json',
        '.ifc-fidelity-cache-v5',
      };

      await for (final entity in directory.list(followLinks: false)) {
        if (entity is! File) continue;
        final name = entity.uri.pathSegments.last;
        if (systemFiles.contains(name) || name.startsWith('.')) continue;

        final isProjectJson = name.endsWith('.tec') ||
            name.endsWith('.tbe.json') ||
            name.endsWith('.bim.json') ||
            name.endsWith('.tbe.bin') ||
            name.endsWith('.bin') ||
            name.endsWith('.json');
        if (!isProjectJson) continue;

        // Skip recovery, settings, preferences, caches
        if (name.contains('.recovery.') ||
            name.contains('.tmp-') ||
            name.contains('settings') ||
            name.contains('preferences') ||
            name.contains('cache')) {
          continue;
        }

        try {
          final stat = await entity.stat();
          final displayName = _extractDisplayName(name, entity, stat.size);
          entries.add(
            SavedProjectSummary(
              id: entity.path,
              name: displayName,
              path: entity.path,
              modifiedAt: stat.modified,
              fileSizeBytes: stat.size,
            ),
          );
        } catch (_) {
          // If stat fails for a file, continue with others
        }
      }

      entries.sort((a, b) => b.modifiedAt.compareTo(a.modifiedAt));
      final result = List<SavedProjectSummary>.unmodifiable(entries);
      _memoryCache = result;
      return result;
    } catch (_) {
      return _memoryCache ?? const <SavedProjectSummary>[];
    }
  }

  @override
  Future<String> readJson(SavedProjectSummary entry) async {
    final lower = entry.path.toLowerCase();
    if (lower.endsWith('.tec') ||
        lower.endsWith('.bin') ||
        lower.endsWith('.tbe.bin')) {
      return '';
    }
    final file = File(entry.path);
    return file.readAsString();
  }

  @override
  Future<void> delete(SavedProjectSummary entry) async {
    final file = File(entry.path);
    if (await file.exists()) {
      await file.delete();
    }
    invalidateMemoryCache();
  }

  @override
  Future<SavedProjectSummary> rename(
    SavedProjectSummary entry,
    String newName,
  ) async {
    final cleanName = newName.trim();
    if (cleanName.isEmpty) return entry;

    final file = File(entry.path);
    if (!await file.exists()) return entry;

    final sanitized = cleanName
        .replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '_')
        .replaceAll(RegExp(r'_+'), '_');
    final directory = file.parent;
    final newPath =
        '${directory.path}${Platform.pathSeparator}$sanitized.tbe.json';
    final targetFile = File(newPath);

    if (targetFile.path != file.path) {
      await file.rename(targetFile.path);
    }

    invalidateMemoryCache();
    final stat = await targetFile.stat();
    return SavedProjectSummary(
      id: targetFile.path,
      name: cleanName,
      path: targetFile.path,
      modifiedAt: stat.modified,
      fileSizeBytes: stat.size,
    );
  }

  static String _extractDisplayName(String fileName, [File? file, int fileSizeBytes = 0]) {
    // Only attempt lightweight reading for tiny files (< 32KB) so startup never blocks
    if (file != null && fileSizeBytes > 0 && fileSizeBytes < 32 * 1024) {
      try {
        final raw = file.readAsStringSync();
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          final doc = decoded['document'];
          if (doc is Map<String, dynamic>) {
            final title = doc['title'] ?? doc['name'] ?? doc['projectName'];
            if (title is String && title.trim().isNotEmpty) {
              return title.trim();
            }
          }
          final topName = decoded['name'] ?? decoded['projectName'];
          if (topName is String && topName.trim().isNotEmpty) {
            return topName.trim();
          }
        }
      } catch (_) {
        // Fallback to filename sanitization below
      }
    }

    var base = fileName;
    if (base.endsWith('.tec')) {
      base = base.substring(0, base.length - '.tec'.length);
    } else if (base.endsWith('.tbe.bin')) {
      base = base.substring(0, base.length - '.tbe.bin'.length);
    } else if (base.endsWith('.bin')) {
      base = base.substring(0, base.length - '.bin'.length);
    } else if (base.endsWith('.tbe.json')) {
      base = base.substring(0, base.length - '.tbe.json'.length);
    } else if (base.endsWith('.bim.json')) {
      base = base.substring(0, base.length - '.bim.json'.length);
    } else if (base.endsWith('.json')) {
      base = base.substring(0, base.length - '.json'.length);
    }

    return base.replaceAll('_', ' ').replaceAll('-', ' ').trim();
  }
}
