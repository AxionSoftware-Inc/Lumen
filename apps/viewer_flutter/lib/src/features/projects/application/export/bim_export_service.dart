import 'dart:io';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../core/infrastructure/storage/app_project_storage.dart';
import '../project_persistence_service.dart';
import 'bim_dxf_exporter.dart';
import 'bim_export_models.dart';
import 'bim_obj_exporter.dart';

/// Result of an export operation.
class BimExportResult {
  const BimExportResult({
    required this.success,
    this.savedPath,
    this.errorMessage,
    this.cancelled = false,
  });

  final bool success;
  final String? savedPath;
  final String? errorMessage;
  final bool cancelled;
}

/// Central application service to execute multi-format exports.
class BimExportService {
  const BimExportService({
    this.objExporter = const BimObjExporter(),
    this.dxfExporter = const BimDxfExporter(),
  });

  final BimObjExporter objExporter;
  final BimDxfExporter dxfExporter;

  static const MethodChannel _exportChannel = MethodChannel('tbe/file_export');

  /// Executes export according to [config].
  Future<BimExportResult> executeExport({
    required BimExportConfiguration config,
    required RenderScene? scene,
    required ProjectPersistenceService projectPersistence,
    Set<int>? selectedElementIds,
    int? activeLevelId,
    Uint8List? imageBytes,
    Uint8List? pdfBytes,
  }) async {
    try {
      final fileName = config.normalizedFileName;

      switch (config.format) {
        case BimExportFormat.ifc:
          return await _exportIfc(
            config: config,
            fileName: fileName,
            projectPersistence: projectPersistence,
          );

        case BimExportFormat.obj:
          if (scene == null) {
            return const BimExportResult(
              success: false,
              errorMessage: 'Faol 3D sahna mavjud emas.',
            );
          }
          final text = objExporter.export(
            scene: scene,
            config: config,
            selectedElementIds: selectedElementIds,
            activeLevelId: activeLevelId,
          );
          return await _saveTextFile(
            fileName: fileName,
            mimeType: config.format.mimeType,
            content: text,
          );

        case BimExportFormat.dxf:
          if (scene == null) {
            return const BimExportResult(
              success: false,
              errorMessage: 'Faol 3D sahna mavjud emas.',
            );
          }
          final text = dxfExporter.export(
            scene: scene,
            config: config,
            selectedElementIds: selectedElementIds,
            activeLevelId: activeLevelId,
          );
          return await _saveTextFile(
            fileName: fileName,
            mimeType: config.format.mimeType,
            content: text,
          );

        case BimExportFormat.json:
          final json = await projectPersistence.exportJson();
          return await _saveTextFile(
            fileName: fileName,
            mimeType: config.format.mimeType,
            content: json,
          );

        case BimExportFormat.binary:
          final binBytes = await projectPersistence.exportBinary();
          return await _saveBinaryFile(
            fileName: fileName,
            mimeType: config.format.mimeType,
            bytes: binBytes,
          );

        case BimExportFormat.pdf:
          if (pdfBytes == null || pdfBytes.isEmpty) {
            return const BimExportResult(
              success: false,
              errorMessage: 'Eksport uchun PDF ma’lumoti mavjud emas.',
            );
          }
          return await _saveBinaryFile(
            fileName: fileName,
            mimeType: config.format.mimeType,
            bytes: pdfBytes,
          );

        case BimExportFormat.png:
          if (imageBytes == null || imageBytes.isEmpty) {
            return const BimExportResult(
              success: false,
              errorMessage: 'Eksport uchun rasm ko‘rinishi olinmadi.',
            );
          }
          return await _saveBinaryFile(
            fileName: fileName,
            mimeType: config.format.mimeType,
            bytes: imageBytes,
          );
      }
    } catch (error) {
      return BimExportResult(
        success: false,
        errorMessage: error.toString(),
      );
    }
  }

  Future<BimExportResult> _exportIfc({
    required BimExportConfiguration config,
    required String fileName,
    required ProjectPersistenceService projectPersistence,
  }) async {
    // Configure units in engine if supported
    try {
      await projectPersistence.setUnitSettings(
        system: 'metric',
        length: config.unit.unitName,
        angle: 'degrees',
      );
    } catch (_) {}

    final projectDir = await AppProjectStorage.projectDirectory();
    final tempIfcFile = File(
      '${projectDir.path}${Platform.pathSeparator}temp_export_$fileName',
    );

    try {
      await projectPersistence.exportIfc(path: tempIfcFile.path);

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
      } else {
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
      }
    } finally {
      if (await tempIfcFile.exists()) {
        try {
          await tempIfcFile.delete();
        } catch (_) {}
      }
    }
  }

  Future<BimExportResult> _saveTextFile({
    required String fileName,
    required String mimeType,
    required String content,
  }) async {
    if (!kIsWeb && Platform.isAndroid) {
      try {
        final savedUri = await _exportChannel.invokeMethod<String>(
          'saveTextFile',
          <String, Object?>{
            'fileName': fileName,
            'mimeType': mimeType,
            'contents': content,
          },
        );
        if (savedUri == null || savedUri.isEmpty) {
          return const BimExportResult(success: false, cancelled: true);
        }
        return BimExportResult(success: true, savedPath: fileName);
      } catch (e) {
        // Fall back to storing locally
        final dir = await AppProjectStorage.projectDirectory();
        final localFile = File('${dir.path}${Platform.pathSeparator}$fileName');
        await localFile.writeAsString(content, flush: true);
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
      await file.writeAsString(content, flush: true);
      return BimExportResult(success: true, savedPath: location.path);
    } catch (e) {
      return BimExportResult(success: false, errorMessage: e.toString());
    }
  }

  Future<BimExportResult> _saveBinaryFile({
    required String fileName,
    required String mimeType,
    required Uint8List bytes,
  }) async {
    if (!kIsWeb && Platform.isAndroid) {
      try {
        final savedUri = await _exportChannel.invokeMethod<String>(
          'saveBinaryFile',
          <String, Object?>{
            'fileName': fileName,
            'mimeType': mimeType,
            'bytes': bytes,
          },
        );
        if (savedUri == null || savedUri.isEmpty) {
          return const BimExportResult(success: false, cancelled: true);
        }
        return BimExportResult(success: true, savedPath: fileName);
      } catch (e) {
        final dir = await AppProjectStorage.projectDirectory();
        final localFile = File('${dir.path}${Platform.pathSeparator}$fileName');
        await localFile.writeAsBytes(bytes, flush: true);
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
      await file.writeAsBytes(bytes, flush: true);
      return BimExportResult(success: true, savedPath: location.path);
    } catch (e) {
      return BimExportResult(success: false, errorMessage: e.toString());
    }
  }
}
