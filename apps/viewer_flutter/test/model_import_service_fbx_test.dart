import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/core/application/engine/viewer_project_session.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_models.dart';
import 'package:viewer_flutter/src/features/projects/application/import/model_import_models.dart';
import 'package:viewer_flutter/src/features/projects/infrastructure/import/model_import_service.dart';

class _FakeViewerProjectSession extends Fake implements ViewerEngineSession {
  _FakeViewerProjectSession(this._sceneJson);

  final String _sceneJson;
  bool disposed = false;

  @override
  Future<RenderSceneLoadResult> currentRenderScene() async {
    return parseRenderSceneJson(_sceneJson, source: 'test-fake');
  }

  @override
  Future<String> snapshotImportedProjectJson() async {
    return '{"name":"snapshot"}';
  }

  @override
  void dispose() {
    disposed = true;
  }
}

class _FakeSessionLoader implements ModelImportSessionLoader<_FakeViewerProjectSession> {
  String? lastProjectJson;

  @override
  Future<_FakeViewerProjectSession> loadIfc({
    required String projectName,
    required String ifcPath,
  }) async {
    throw UnimplementedError();
  }

  @override
  Future<_FakeViewerProjectSession> loadJson({
    required String projectName,
    required String json,
    String? sourcePath,
  }) async {
    lastProjectJson = json;
    final projectMap = jsonDecode(json) as Map<String, dynamic>;
    final elements = projectMap['elements'] as List<dynamic>;

    // Convert project JSON into a RenderScene JSON to simulate the C++ engine
    final sceneObjects = <Map<String, dynamic>>[];
    var vertexCount = 0;
    var indexCount = 0;

    for (final elem in elements) {
      if (elem['kind'] != 'Proxy') continue;
      final proxy = elem['proxy'] as Map<String, dynamic>;
      final mesh = proxy['mesh'] as Map<String, dynamic>;
      final vertices = (mesh['vertices'] as List).cast<Map<String, dynamic>>();
      final indices = (mesh['indices'] as List).cast<int>();
      vertexCount += vertices.length;
      indexCount += indices.length;

      sceneObjects.add(<String, dynamic>{
        'element_id': elem['id'],
        'kind': 'proxy',
        'level_id': proxy['level_id'],
        'selectable': true,
        'visible_by_default': true,
        'revision': 1,
        'bounds': <String, dynamic>{
          'min': <String, double>{'x': 0, 'y': 0, 'z': 0},
          'max': <String, double>{'x': proxy['width'], 'y': proxy['depth'], 'z': proxy['height']},
        },
        'mesh': <String, dynamic>{
          'positions': vertices,
          'indices': indices,
        },
        'material_category': 'generic',
        'metadata': elem['metadata'],
      });
    }

    final sceneJson = jsonEncode(<String, dynamic>{
      'scene_version': 1,
      'units': 'm',
      'coordinate_system': 'right-handed-z-up',
      'object_count': sceneObjects.length,
      'vertex_count': vertexCount,
      'index_count': indexCount,
      'bounds': <String, dynamic>{
        'min': <String, double>{'x': 0, 'y': 0, 'z': 0},
        'max': <String, double>{'x': 100, 'y': 100, 'z': 100},
      },
      'levels': <dynamic>[
        <String, dynamic>{
          'level_id': 1,
          'name': 'Level 1',
          'elevation_meters': 0.0,
        }
      ],
      'materials': const <dynamic>[],
      'sections': const <dynamic>[],
      'objects': sceneObjects,
    });

    return _FakeViewerProjectSession(sceneJson);
  }
}

void main() {
  test('ModelImportService prepares and audits multi-element FBX model with zero element loss', () async {
    final tempDir = await Directory.systemTemp.createTemp('tbe_fbx_test_');
    addTearDown(() => tempDir.delete(recursive: true));

    const fbxSource = '''
; FBX 7.4.0 project file
Objects:  {
    Geometry: 101, "Geometry::WallMesh", "Mesh" {
        Vertices: *12 {
            a: 0.0, 0.0, 0.0, 4.0, 0.0, 0.0, 4.0, 3.0, 0.0, 0.0, 3.0, 0.0
        }
        PolygonVertexIndex: *4 {
            ; Quad
            a: 0, 1, 2, -4
        }
    }
    Model: 201, "Model::Wall_South", "Mesh" {
        Properties70:  {
            P: "Lcl Translation", "Lcl Translation", "", "A", 0.0, 0.0, 0.0
        }
    }
    Geometry: 102, "Geometry::ColumnMesh", "Mesh" {
        Vertices: *9 {
            a: 0.0, 0.0, 0.0, 0.5, 0.0, 0.0, 0.0, 0.5, 0.0
        }
        PolygonVertexIndex: *3 {
            ; Triangle
            a: 0, 1, -3
        }
    }
    Model: 202, "Model::Column_A1", "Mesh" {
        Properties70:  {
            P: "Lcl Translation", "Lcl Translation", "", "A", 5.0, 0.0, 0.0
        }
    }
    Model: 203, "Model::EmptyAssemblyGroup", "Null" {
        ; Pure grouping node with no geometry
        Properties70:  {
            P: "Lcl Translation", "Lcl Translation", "", "A", 10.0, 0.0, 0.0
        }
    }
    Model: 204, "Model::Table_Desk", "Mesh" {
        Properties70:  {
            P: "Lcl Translation", "Lcl Translation", "", "A", 2.0, 0.0, 0.0
        }
    }
    Geometry: 103, "Geometry::TableMesh", "Mesh" {
        Vertices: *9 {
            a: 0.0, 0.0, 0.0, 1.2, 0.0, 0.0, 0.0, 0.8, 0.0
        }
        PolygonVertexIndex: *3 {
            a: 0, 1, -3
        }
    }
}
Connections:  {
    C: "OO", 101, 201
    C: "OO", 201, 0
    C: "OO", 102, 202
    C: "OO", 202, 0
    C: "OO", 203, 0
    C: "OO", 204, 203
    C: "OO", 103, 204
}
''';

    final fbxFile = File('${tempDir.path}/villa_structure.fbx');
    await fbxFile.writeAsString(fbxSource);

    final loader = _FakeSessionLoader();
    final service = ModelImportService<_FakeViewerProjectSession>.standard(
      lifecycle: loader,
    );

    final candidate = await service.prepare(
      path: fbxFile.path,
      displayName: 'villa_structure.fbx',
    );

    expect(candidate.source.format.id, 'fbx');
    expect(candidate.origin, ModelImportOrigin.sourceFile);

    // Audit quality checks
    final audit = candidate.audit;
    expect(audit.sourcePhysicalProducts, 3, reason: 'Wall_South, Column_A1, Table_Desk (EmptyAssemblyGroup has no mesh and must not be a dummy box!)');
    expect(audit.importedSourceProducts, 3);
    expect(audit.exactSourceMeshProducts, 3, reason: 'All 3 imported products must have exact meshes!');
    expect(audit.unmatchedSourceProducts, 0, reason: 'Zero dropped or lost elements!');
    expect(audit.coverageRatio, 1.0);
    expect(audit.isComplete, isTrue);
    expect(audit.compactSummary, contains('FBX coverage 3/3 (100.0%)'));

    // Scene checks
    final scene = candidate.initialScene.scene!;
    expect(scene.objects.length, 3);
    for (final obj in scene.objects) {
      expect(obj.mesh.hasGeometry, isTrue, reason: 'No element may be an empty box or have empty mesh!');
      expect(obj.kindKey, 'proxy');
      expect(obj.metadata['source_format'], 'fbx');
    }

    final tableDesk = scene.objects.firstWhere((o) => o.metadata['element_name'] == 'Table_Desk');
    // Table_Desk x coordinate: parent EmptyAssemblyGroup (10.0) + local (2.0) = 12.0
    expect(tableDesk.mesh.positions.first.x, closeTo(12.0, 0.01));
  });

  test('ModelImportService prepares OBJ model correctly', () async {
    final tempDir = await Directory.systemTemp.createTemp('tbe_obj_test_');
    addTearDown(() => tempDir.delete(recursive: true));

    const objSource = '''
# OBJ test
v 0.0 0.0 0.0
v 2.0 0.0 0.0
v 2.0 3.0 0.0
v 0.0 3.0 0.0
o Wall_A
f 1 2 3 4
''';

    final objFile = File('${tempDir.path}/sample.obj');
    await objFile.writeAsString(objSource);

    final loader = _FakeSessionLoader();
    final service = ModelImportService<_FakeViewerProjectSession>.standard(
      lifecycle: loader,
    );

    final candidate = await service.prepare(
      path: objFile.path,
      displayName: 'sample.obj',
    );

    expect(candidate.source.format.id, 'obj');
    final audit = candidate.audit;
    expect(audit.sourcePhysicalProducts, 1);
    expect(audit.importedSourceProducts, 1);
    expect(audit.exactSourceMeshProducts, 1);
    expect(audit.coverageRatio, 1.0);
    expect(audit.compactSummary, contains('OBJ coverage 1/1 (100.0%)'));
  });
}
