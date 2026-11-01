import 'dart:io';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Platform-agnostic image export service for rendered architectural snapshots.
class RenderImageExportService {
  const RenderImageExportService();

  static const MethodChannel _androidChannel = MethodChannel('tbe/file_export');

  /// Saves the rendered PNG bytes to device storage or user-selected directory.
  ///
  /// Returns the saved destination path/URI or null if cancelled.
  Future<String?> saveImageFile({
    required String suggestedName,
    required Uint8List bytes,
  }) async {
    if (!kIsWeb && Platform.isAndroid) {
      try {
        final path = await _androidChannel.invokeMethod<String>(
          'saveBinaryFile',
          <String, Object?>{
            'fileName': suggestedName.endsWith('.png')
                ? suggestedName
                : '$suggestedName.png',
            'mimeType': 'image/png',
            'bytes': bytes,
          },
        );
        if (path != null && path.isNotEmpty) {
          return path;
        }
      } catch (_) {
        // Fall back to file_selector or standard local storage
      }
    }

    try {
      final fileName = suggestedName.endsWith('.png')
          ? suggestedName
          : '$suggestedName.png';
      final location = await getSaveLocation(
        suggestedName: fileName,
        acceptedTypeGroups: const <XTypeGroup>[
          XTypeGroup(
            label: 'PNG Image',
            extensions: <String>['png'],
            mimeTypes: <String>['image/png'],
          ),
        ],
      );

      if (location == null) return null;

      final file = File(location.path);
      await file.writeAsBytes(bytes, flush: true);
      return location.path;
    } catch (_) {
      return null;
    }
  }
}
