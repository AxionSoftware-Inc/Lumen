import 'dart:typed_data';

import '../../../../core/application/render_scene/render_scene_models.dart';
import '../project_persistence_service.dart';
import 'bim_dxf_exporter.dart';
import 'bim_export_file_saver.dart';
import 'bim_export_models.dart';
import 'bim_obj_exporter.dart';

export 'bim_export_file_saver.dart' show BimExportResult, BimExportFileSaver;

/// Central application service to execute multi-format exports.
class BimExportService {
  const BimExportService({
    required this.fileSaver,
    this.objExporter = const BimObjExporter(),
    this.dxfExporter = const BimDxfExporter(),
  });

  final BimExportFileSaver fileSaver;
  final BimObjExporter objExporter;
  final BimDxfExporter dxfExporter;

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
          return await fileSaver.saveTextFile(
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
          return await fileSaver.saveTextFile(
            fileName: fileName,
            mimeType: config.format.mimeType,
            content: text,
          );

        case BimExportFormat.json:
          final json = await projectPersistence.exportJson();
          return await fileSaver.saveTextFile(
            fileName: fileName,
            mimeType: config.format.mimeType,
            content: json,
          );

        case BimExportFormat.binary:
          final binBytes = await projectPersistence.exportBinary();
          return await fileSaver.saveBinaryFile(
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
          return await fileSaver.saveBinaryFile(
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
          return await fileSaver.saveBinaryFile(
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
    try {
      await projectPersistence.setUnitSettings(
        system: 'metric',
        length: config.unit.unitName,
        angle: 'degrees',
      );
    } catch (_) {}

    return fileSaver.saveIfc(
      fileName: fileName,
      writeIfcFile: (tempPath) => projectPersistence.exportIfc(path: tempPath),
    );
  }
}
