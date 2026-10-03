import 'dart:io';

import 'package:viewer_flutter/src/core/application/engine/viewer_project_session.dart';
import 'package:viewer_flutter/src/features/projects/application/import/model_import_models.dart';
import 'package:viewer_flutter/src/features/projects/infrastructure/import/fbx/fbx_document.dart';
import 'package:viewer_flutter/src/features/projects/infrastructure/import/model_import_service.dart';

class FbxModelImportAdapter<T extends ViewerEngineSession>
    implements ModelImportAdapter<T> {
  FbxModelImportAdapter({
    required ModelImportSessionLoader<T> lifecycle,
    required this.descriptor,
  }) : _lifecycle = lifecycle;

  final ModelImportSessionLoader<T> _lifecycle;

  @override
  final ModelImportFormatDescriptor descriptor;

  @override
  Future<T> importSource(ModelImportSource source) async {
    final bytes = await File(source.path).readAsBytes();
    final doc = FbxDocument.fromBytes(bytes, defaultName: source.displayName);
    final projectJson = doc.toProjectJson(projectName: source.displayName);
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
