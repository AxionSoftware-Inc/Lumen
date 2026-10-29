import 'dart:io';

import 'package:viewer_flutter/src/core/application/engine/viewer_project_session.dart';
import 'package:viewer_flutter/src/features/projects/application/import/model_import_models.dart';
import 'package:viewer_flutter/src/features/projects/infrastructure/import/model_import_service.dart';
import 'package:viewer_flutter/src/features/projects/infrastructure/import/obj/obj_document.dart';

class ObjModelImportAdapter<T extends ViewerEngineSession>
    implements ModelImportAdapter<T> {
  ObjModelImportAdapter({
    required ModelImportSessionLoader<T> lifecycle,
    required this.descriptor,
  }) : _lifecycle = lifecycle;

  final ModelImportSessionLoader<T> _lifecycle;

  @override
  final ModelImportFormatDescriptor descriptor;

  @override
  Future<T> importSource(ModelImportSource source) async {
    final text = await File(source.path).readAsString();
    final doc = ObjDocument.parse(text, defaultName: source.displayName);
    if (doc.elements.isEmpty) {
      throw const FormatException('The OBJ file contains no renderable faces.');
    }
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
