import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../../../core/infrastructure/storage/app_project_storage.dart';
import '../../application/export/bim_export_file_saver.dart';

/// Platform adapter for saving exported BIM/CAD files on Android and desktop.
final class PlatformBimExportFileSaver implements BimExportFileSaver {
  const PlatformBimExportFileSaver();

  static const MethodChannel _exportChannel = MethodChannel('tbe/file_export');

  @override
  Future<BimExportResult> saveIfc({
    required String fileName,
    required Future<void> Function(String tempFilePath) writeIfcFile,
  }) async {
    final projectDir = await AppProjectStorage.projectDirectory();
    final tempIfcFile = File(
      '${projectDir.path}${Platform.pathSeparator}temp_export_$fileName',
    );

    try {
      await writeIfcFile(tempIfcFile.path);
      if (!await tempIfcFile.exists()) {
        throw StateError('IFC eksport fayli hosil bo‘lmadi.');
      }

      if (!kIsWeb && Platform.isAndroid) {
        final ifcContent = await tempIfcFile.readAsString();
        final savedUri = await _exportChannel.invokeMethod<String>(
          'saveTextFile',
          <String, Object?>{
            'fileName': fileName,
            'mimeType': 'application/x-step',
            'contents': ifcContent,
          },
        );
        if (savedUri == null || savedUri.isEmpty) {
          return const BimExportResult(success: false, cancelled: true);
        }
        return BimExportResult(success: true, savedPath: fileName);
      }

      const typeGroup = XTypeGroup(
        label: 'IFC model',
        extensions: <String>['ifc'],
      );
      final location = await getSaveLocation(
        acceptedTypeGroups: <XTypeGroup>[typeGroup],
        suggestedName: fileName,
      );
      if (location == null) {
        return const BimExportResult(success: false, cancelled: true);
      }

      await tempIfcFile.copy(location.path);
      return BimExportResult(success: true, savedPath: location.path);
    } finally {
      if (await tempIfcFile.exists()) {
        try {
          await tempIfcFile.delete();
        } catch (_) {}
      }
    }
  }

  @override
  Future<BimExportResult> saveTextFile({
    required String fileName,
    required String mimeType,
    required String content,
  }) {
    return _savePayload(
      fileName: fileName,
      mimeType: mimeType,
      androidMethod: 'saveTextFile',
      androidPayloadKey: 'contents',
      androidPayloadValue: content,
      writeToFile: (file) => file.writeAsString(content, flush: true),
    );
  }

  @override
  Future<BimExportResult> saveBinaryFile({
    required String fileName,
    required String mimeType,
    required Uint8List bytes,
  }) {
    return _savePayload(
      fileName: fileName,
      mimeType: mimeType,
      androidMethod: 'saveBinaryFile',
      androidPayloadKey: 'bytes',
      androidPayloadValue: bytes,
      writeToFile: (file) => file.writeAsBytes(bytes, flush: true),
    );
  }

  Future<BimExportResult> _savePayload({
    required String fileName,
    required String mimeType,
    required String androidMethod,
    required String androidPayloadKey,
    required Object androidPayloadValue,
    required Future<void> Function(File file) writeToFile,
  }) async {
    if (!kIsWeb && Platform.isAndroid) {
      try {
        final savedUri = await _exportChannel.invokeMethod<String>(
          androidMethod,
          <String, Object?>{
            'fileName': fileName,
            'mimeType': mimeType,
            androidPayloadKey: androidPayloadValue,
          },
        );
        if (savedUri == null || savedUri.isEmpty) {
          return const BimExportResult(success: false, cancelled: true);
        }
        return BimExportResult(success: true, savedPath: fileName);
      } catch (_) {
        final dir = await AppProjectStorage.projectDirectory();
        final localFile = File('${dir.path}${Platform.pathSeparator}$fileName');
        await writeToFile(localFile);
        return BimExportResult(success: true, savedPath: localFile.path);
      }
    }

    try {
      final ext = fileName.split('.').last;
      final typeGroup = XTypeGroup(
        label: '$ext fayli',
        extensions: <String>[ext],
      );
      final location = await getSaveLocation(
        acceptedTypeGroups: <XTypeGroup>[typeGroup],
        suggestedName: fileName,
      );
      if (location == null) {
        return const BimExportResult(success: false, cancelled: true);
      }
      final file = File(location.path);
      await writeToFile(file);
      return BimExportResult(success: true, savedPath: location.path);
    } catch (e) {
      return BimExportResult(success: false, errorMessage: e.toString());
    }
  }
}
