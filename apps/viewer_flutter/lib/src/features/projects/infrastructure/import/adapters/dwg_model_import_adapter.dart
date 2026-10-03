import 'dart:io';

import 'package:viewer_flutter/src/core/application/engine/viewer_project_session.dart';
import 'package:viewer_flutter/src/features/projects/application/import/model_import_models.dart';
import 'package:viewer_flutter/src/features/projects/infrastructure/import/cad/cad_drawing_parser.dart';
import 'package:viewer_flutter/src/features/projects/infrastructure/import/model_import_service.dart';

class DwgModelImportAdapter<T extends ViewerEngineSession>
    implements ModelImportAdapter<T> {
  DwgModelImportAdapter({
    required ModelImportSessionLoader<T> lifecycle,
    required this.descriptor,
  }) : _lifecycle = lifecycle;

  final ModelImportSessionLoader<T> _lifecycle;

  @override
  final ModelImportFormatDescriptor descriptor;

  @override
  Future<T> importSource(ModelImportSource source) async {
    final file = File(source.path);
    final bytes = await file.readAsBytes();
    final drawing = CadDrawingParser.parseBytes(bytes, name: source.displayName);
    final projectJson = drawing.toProjectJson(projectName: source.displayName);

    return _lifecycle.loadJson(
      projectName: source.displayName,
      json: projectJson,
      sourcePath: source.path,
    );
  }

  @override
  Future<String> semanticCheckpoint(T session) {
    return session.snapshotImportedProjectJson();
  }
}
