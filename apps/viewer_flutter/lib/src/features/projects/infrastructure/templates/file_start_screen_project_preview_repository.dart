import 'dart:convert';
import 'dart:io';

import '../../../../core/infrastructure/io/atomic_file_writer.dart';
import '../../../../core/infrastructure/storage/app_project_storage.dart';
import '../../application/start_screen/start_screen_project_preview_repository.dart';

/// File-backed preview cache for start-screen cards.
///
/// Preview files are intentionally small, replaceable UX cache entries. A
/// corrupt or unavailable cache must never prevent the start screen from
/// opening, so reads and writes are best-effort at this boundary.
final class FileStartScreenProjectPreviewRepository
    implements StartScreenProjectPreviewRepository {
  const FileStartScreenProjectPreviewRepository();

  static const _fileName = 'start_screen_project_previews.json';
  static const _maxPreviewBytes = 2 * 1024 * 1024;
  static final SerializedFileWriter _writer = SerializedFileWriter();

  static Map<String, StartScreenProjectPreview>? _memoryCache;

  /// Synchronously returns previews cached in memory during this session.
  static Map<String, StartScreenProjectPreview> get cachedPreviews =>
      _memoryCache == null
          ? const <String, StartScreenProjectPreview>{}
          : Map<String, StartScreenProjectPreview>.unmodifiable(_memoryCache!);

  @override
  Map<String, StartScreenProjectPreview> get initialCachedPreviews =>
      cachedPreviews;

  @override
  Future<Map<String, StartScreenProjectPreview>> load() async {
    if (_memoryCache != null) {
      return Map<String, StartScreenProjectPreview>.of(_memoryCache!);
    }
    try {
      final file = await _file();
      if (!await file.exists()) {
        _memoryCache = <String, StartScreenProjectPreview>{};
        return <String, StartScreenProjectPreview>{};
      }
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map) {
        _memoryCache = <String, StartScreenProjectPreview>{};
        return <String, StartScreenProjectPreview>{};
      }

      final previews = <String, StartScreenProjectPreview>{};
      for (final entry in decoded.entries) {
        final key = entry.key.toString().trim();
        final value = entry.value;
        if (key.isEmpty || value is! Map) continue;
        final image = _decodeBytes(value['image']);
        final label = value['view_label']?.toString().trim() ?? '';
        final capturedAt = DateTime.tryParse(
          value['captured_at']?.toString() ?? '',
        );
        if (image == null ||
            image.isEmpty ||
            label.isEmpty ||
            capturedAt == null) {
          continue;
        }
        previews[key] = StartScreenProjectPreview(
          imageBytes: List<int>.unmodifiable(image),
          viewLabel: label,
          capturedAt: capturedAt,
          viewId: value['view_id']?.toString().trim().isEmpty == true
              ? null
              : value['view_id']?.toString().trim(),
          viewKind: value['view_kind']?.toString().trim().isEmpty == true
              ? null
              : value['view_kind']?.toString().trim(),
          viewLevelId: _parseInt(value['view_level_id']),
          viewProjectionMode:
              value['view_projection_mode']?.toString().trim().isEmpty == true
                  ? null
                  : value['view_projection_mode']?.toString().trim(),
        );
      }
      _memoryCache = previews;
      return Map<String, StartScreenProjectPreview>.of(previews);
    } catch (_) {
      return <String, StartScreenProjectPreview>{};
    }
  }

  @override
  Future<void> save(
    String projectKey,
    StartScreenProjectPreview preview,
  ) async {
    final key = projectKey.trim();
    if (key.isEmpty ||
        preview.imageBytes.isEmpty ||
        preview.imageBytes.length > _maxPreviewBytes) {
      return;
    }
    try {
      final previews = _memoryCache != null
          ? Map<String, StartScreenProjectPreview>.of(_memoryCache!)
          : await load();
      previews[key] = preview;
      _memoryCache = previews;
      final file = await _file();
      await _writer.write(
        file,
        jsonEncode(<String, Object?>{
          for (final entry in previews.entries)
            entry.key: <String, Object?>{
              'image': base64Encode(entry.value.imageBytes),
              'view_label': entry.value.viewLabel,
              'captured_at': entry.value.capturedAt.toIso8601String(),
              'view_id': entry.value.viewId,
              'view_kind': entry.value.viewKind,
              'view_level_id': entry.value.viewLevelId,
              'view_projection_mode': entry.value.viewProjectionMode,
            },
        }),
      );
    } catch (_) {
      // A visual cache is optional and must never block project closing.
    }
  }

  Future<File> _file() async {
    final directory = await AppProjectStorage.projectDirectory();
    return File('${directory.path}${Platform.pathSeparator}$_fileName');
  }

  List<int>? _decodeBytes(Object? value) {
    if (value is! String || value.isEmpty) return null;
    try {
      final decoded = base64Decode(value);
      return decoded.length > _maxPreviewBytes ? null : decoded;
    } catch (_) {
      return null;
    }
  }

  int? _parseInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '');
  }
}
