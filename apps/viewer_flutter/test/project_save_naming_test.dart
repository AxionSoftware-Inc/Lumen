import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/core/application/engine/viewer_engine_contracts.dart';
import 'package:viewer_flutter/src/core/application/engine/viewer_project_gateway.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_models.dart';
import 'package:viewer_flutter/src/features/projects/application/project_persistence_service.dart';
import 'package:viewer_flutter/src/features/projects/infrastructure/persistence/native_project_save_path_resolver.dart';

class _MockViewerProjectGateway implements ViewerProjectGateway {
  String? lastCustomProjectName;
  int saveCount = 0;

  @override
  Future<Object> saveProjectToDefaultLocation({String? customProjectName}) async {
    saveCount++;
    lastCustomProjectName = customProjectName;
    final name = (customProjectName != null && customProjectName.isNotEmpty)
        ? customProjectName.replaceAll(' ', '_')
        : 'default_project';
    return File('/data/user/0/com.arvela.bim/files/projects/$name.tbe.json');
  }

  @override
  Future<String> saveProjectJson() async => '{"schema_version": 1}';

  @override
  Future<Uint8List> saveProjectBinary() async => Uint8List(0);

  @override
  Future<ViewerLoadResult> loadFromJson({
    required String projectName,
    required String json,
    String? sourcePath,
  }) async =>
      throw UnimplementedError();

  @override
  Future<ViewerLoadResult> loadFromPackage({required String packagePath}) async =>
      throw UnimplementedError();

  @override
  Future<ViewerLoadResult> loadFromIfc({required String ifcPath}) async =>
      throw UnimplementedError();

  @override
  Future<void> exportIfc({required String path}) async =>
      throw UnimplementedError();

  @override
  Future<Map<String, dynamic>> getUnitSettings() async => <String, dynamic>{};

  @override
  Future<void> setUnitSettings({
    required String system,
    required String length,
    required String angle,
  }) async {}

  @override
  Future<ViewerLoadResult> reloadCurrent() async => throw UnimplementedError();

  @override
  Future<RenderSceneLoadResult> undo() async => throw UnimplementedError();

  @override
  Future<RenderSceneLoadResult> redo() async => throw UnimplementedError();

  @override
  Future<({int undoCount, int redoCount})> historyCounts() async =>
      (undoCount: 0, redoCount: 0);

  @override
  Future<String> snapshotProjectJson() async => '{"schema_version": 1}';

  @override
  Future<String> snapshotImportedProjectJson() async => '{"schema_version": 1}';
}

void main() {
  group('Project Save Naming and Overwrite Tests', () {
    test('NativeProjectSavePathResolver forwards customProjectName to gateway', () async {
      final gateway = _MockViewerProjectGateway();
      const resolver = NativeProjectSavePathResolver();

      final path = await resolver.savePath(
        gateway,
        customProjectName: 'Mening Yangi Uyim',
      );

      expect(gateway.lastCustomProjectName, 'Mening Yangi Uyim');
      expect(
        path,
        '/data/user/0/com.arvela.bim/files/projects/Mening_Yangi_Uyim.tbe.json',
      );
    });

    test('ProjectPersistenceService passes customProjectName to resolver', () async {
      final gateway = _MockViewerProjectGateway();
      final service = ProjectPersistenceService(
        repository: () => gateway,
        engineEnabled: () => true,
        savePathResolver: const NativeProjectSavePathResolver(),
      );

      final loc = await service.saveToDefaultLocation(
        customProjectName: 'Bosh bino 2026',
      );

      expect(gateway.saveCount, 1);
      expect(gateway.lastCustomProjectName, 'Bosh bino 2026');
      expect(
        loc.path,
        '/data/user/0/com.arvela.bim/files/projects/Bosh_bino_2026.tbe.json',
      );
    });

    test('Multiple saves with same project name target identical path without creating duplicates', () async {
      final gateway = _MockViewerProjectGateway();
      final service = ProjectPersistenceService(
        repository: () => gateway,
        engineEnabled: () => true,
        savePathResolver: const NativeProjectSavePathResolver(),
      );

      final firstSave = await service.saveToDefaultLocation(
        customProjectName: 'Shahar markazi',
      );
      final secondSave = await service.saveToDefaultLocation(
        customProjectName: 'Shahar markazi',
      );
      final tenthSave = await service.saveToDefaultLocation(
        customProjectName: 'Shahar markazi',
      );

      expect(gateway.saveCount, 3);
      expect(firstSave.path, secondSave.path);
      expect(secondSave.path, tenthSave.path);
      expect(
        tenthSave.path,
        '/data/user/0/com.arvela.bim/files/projects/Shahar_markazi.tbe.json',
      );
    });
  });
}
