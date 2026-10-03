import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/core/application/engine/viewer_project_session.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_models.dart';
import 'package:viewer_flutter/src/features/projects/application/import/model_import_models.dart';
import 'package:viewer_flutter/src/features/projects/infrastructure/import/adapters/dwg_model_import_adapter.dart';
import 'package:viewer_flutter/src/features/projects/infrastructure/import/adapters/image_model_import_adapter.dart';
import 'package:viewer_flutter/src/features/projects/infrastructure/import/cad/cad_drawing_parser.dart';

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

    final sceneObjects = <Map<String, dynamic>>[];
    var vertexCount = 0;
    var indexCount = 0;

    for (final elem in elements) {
      if (elem['kind'] != 'Proxy') continue;
      final proxy = elem['proxy'] as Map<String, dynamic>;
      final mesh = proxy['mesh'] as Map<String, dynamic>?;
      final rawVertices = mesh?['vertices'] as List<dynamic>? ??
          proxy['vertices'] as List<dynamic>? ??
          <dynamic>[];
      final rawIndices = mesh?['indices'] as List<dynamic>? ??
          proxy['indices'] as List<dynamic>? ??
          <dynamic>[];

      vertexCount += rawVertices.length;
      indexCount += rawIndices.length;

      sceneObjects.add(<String, dynamic>{
        'id': elem['id'],
        'name': elem['name'],
        'element_type': 'FamilyProxy',
        'element_id': elem['id'],
        'category': 'Site',
        'material_name': 'Default',
        'color': <String, dynamic>{
          'r': 0.8,
          'g': 0.8,
          'b': 0.8,
          'a': 1.0,
        },
        'opaque': true,
        'index_count': rawIndices.length,
        'first_index': 0,
        'vertex_count': rawVertices.length,
      });
    }

    final sceneJson = jsonEncode(<String, dynamic>{
      'document_id': 'cad_or_image_test_doc',
      'source_file': projectName,
      'stats': <String, dynamic>{
        'total_objects': sceneObjects.length,
        'opaque_objects': sceneObjects.length,
        'transparent_objects': 0,
        'total_vertices': vertexCount,
        'total_indices': indexCount,
      },
      'objects': sceneObjects,
      'levels': <dynamic>[
        <String, dynamic>{
          'level_id': 1,
          'name': 'Level 1',
          'elevation': 0.0,
          'is_story': true,
        }
      ],
    });

    return _FakeViewerProjectSession(sceneJson);
  }
}

void main() {
  group('ModelImportRegistry CAD & Image Registration', () {
    test('standard registry contains dwg and image descriptors', () {
      final registry = ModelImportRegistry.standard();

      final dwgDesc = registry.resolvePath('test.dwg');
      expect(dwgDesc, isNotNull);
      expect(dwgDesc!.id, 'dwg');

      final dxfDesc = registry.resolvePath('plan.dxf');
      expect(dxfDesc, isNotNull);
      expect(dxfDesc!.id, 'dwg');

      final pngDesc = registry.resolvePath('site_plan.png');
      expect(pngDesc, isNotNull);
      expect(pngDesc!.id, 'image');

      final jpgDesc = registry.resolvePath('scan.jpg');
      expect(jpgDesc, isNotNull);
      expect(jpgDesc!.id, 'image');

      final bmpDesc = registry.resolvePath('facade.bmp');
      expect(bmpDesc, isNotNull);
      expect(bmpDesc!.id, 'image');
    });
  });

  group('CadDrawingParser DXF parsing', () {
    test('parses DXF lines, polylines, circles and 3dfaces', () {
      const dxfContent = '''
0
SECTION
2
HEADER
9
\$INSUNITS
70
4
0
ENDSEC
0
SECTION
2
ENTITIES
0
LINE
8
WALLS
10
0.0
20
0.0
30
0.0
11
5000.0
21
0.0
31
0.0
0
CIRCLE
8
COLUMNS
10
2500.0
20
2500.0
30
0.0
40
500.0
0
3DFACE
8
SLAB
10
0.0
20
0.0
30
0.0
11
5000.0
21
0.0
31
0.0
12
5000.0
22
5000.0
32
0.0
13
0.0
23
5000.0
33
0.0
0
ENDSEC
0
EOF
''';

      final bytes = Uint8List.fromList(utf8.encode(dxfContent));
      final drawing = CadDrawingParser.parseBytes(bytes, name: 'test.dxf');

      expect(drawing.entities.whereType<CadLineEntity>().length, 1);
      expect(drawing.entities.whereType<CadCircleEntity>().length, 1);
      expect(drawing.entities.whereType<Cad3dFaceEntity>().length, 1);
      expect(drawing.layers.length, 3);
      expect(drawing.layers.keys, containsAll(<String>['WALLS', 'COLUMNS', 'SLAB']));

      // In mm units (INSUNITS = 4), unitScale is 0.001
      expect(drawing.unitScale, closeTo(0.001, 1e-6));

      // 5000mm scaled to meters is 5.0m
      expect(drawing.width, closeTo(5.0, 0.1));
      expect(drawing.depth, closeTo(5.0, 0.1));

      final meshData = drawing.toTriangulatedMesh();
      final vertices = meshData['vertices'] as List<List<double>>;
      final indices = meshData['indices'] as List<int>;

      expect(vertices.isNotEmpty, isTrue);
      expect(indices.isNotEmpty, isTrue);
      expect(indices.length % 3, 0); // Must be triangles
    });
  });

  group('ImageModelImportAdapter', () {
    test('extracts PNG dimensions accurately', () {
      // Create a 100x50 PNG header
      final pngHeader = Uint8List.fromList(<int>[
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, // PNG signature
        0x00, 0x00, 0x00, 0x0D, // IHDR chunk length (13)
        0x49, 0x48, 0x44, 0x52, // 'IHDR'
        0x00, 0x00, 0x00, 0x64, // Width = 100
        0x00, 0x00, 0x00, 0x32, // Height = 50
        0x08, 0x02, 0x00, 0x00, 0x00, // bit depth, color type, etc.
        0x00, 0x00, 0x00, 0x00, // CRC placeholder
      ]);

      final dims = ImageModelImportAdapter.extractDimensions(pngHeader);
      expect(dims.$1, 100);
      expect(dims.$2, 50);
    });

    test('extracts BMP dimensions accurately', () {
      // Create an 80x40 BMP header
      final bmpHeader = Uint8List(54);
      bmpHeader[0] = 0x42; // 'B'
      bmpHeader[1] = 0x4D; // 'M'
      // Width at offset 18 (little endian)
      bmpHeader[18] = 80;
      // Height at offset 22 (little endian)
      bmpHeader[22] = 40;

      final dims = ImageModelImportAdapter.extractDimensions(bmpHeader);
      expect(dims.$1, 80);
      expect(dims.$2, 40);
    });

    test('imports image file into proxy element in project JSON', () async {
      final tempDir = await Directory.systemTemp.createTemp('image_import_test');
      try {
        final imgFile = File('${tempDir.path}/test_plan.png');
        final pngBytes = Uint8List.fromList(<int>[
          0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
          0x00, 0x00, 0x00, 0x0D,
          0x49, 0x48, 0x44, 0x52,
          0x00, 0x00, 0x00, 0xC8, // Width = 200
          0x00, 0x00, 0x00, 0x64, // Height = 100
          0x08, 0x02, 0x00, 0x00, 0x00,
          0x00, 0x00, 0x00, 0x00,
        ]);
        await imgFile.writeAsBytes(pngBytes);

        final descriptor = ModelImportRegistry.standard().resolvePath('test_plan.png')!;
        final loader = _FakeSessionLoader();
        final adapter = ImageModelImportAdapter<_FakeViewerProjectSession>(
          lifecycle: loader,
          descriptor: descriptor,
        );

        final session = await adapter.importSource(ModelImportSource(
          path: imgFile.path,
          displayName: 'test_plan.png',
          format: descriptor,
          byteSize: pngBytes.length,
          modifiedMilliseconds: 0,
        ));

        expect(session, isNotNull);
        expect(loader.lastProjectJson, isNotNull);

        final projectMap = jsonDecode(loader.lastProjectJson!) as Map<String, dynamic>;
        final elements = projectMap['elements'] as List<dynamic>;
        expect(elements.length, 2); // Level and Proxy

        final proxy = elements.firstWhere((e) => e['kind'] == 'Proxy') as Map<String, dynamic>;
        expect(proxy['name'], 'test_plan.png');
        final proxyData = proxy['proxy'] as Map<String, dynamic>;
        expect(proxyData['width'], 10.0);
        // Aspect ratio 200:100 -> height is 5.0m
        expect(proxyData['depth'], closeTo(5.0, 0.01));
      } finally {
        await tempDir.delete(recursive: true);
      }
    });
  });

  group('DwgModelImportAdapter', () {
    test('imports DXF file into proxy element in project JSON', () async {
      final tempDir = await Directory.systemTemp.createTemp('dwg_import_test');
      try {
        final dxfFile = File('${tempDir.path}/site.dxf');
        const dxf = '''
0
SECTION
2
ENTITIES
0
LINE
8
WALL
10
0.0
20
0.0
30
0.0
11
10.0
21
0.0
31
0.0
0
ENDSEC
0
EOF
''';
        await dxfFile.writeAsString(dxf);

        final descriptor = ModelImportRegistry.standard().resolvePath('site.dxf')!;
        final loader = _FakeSessionLoader();
        final adapter = DwgModelImportAdapter<_FakeViewerProjectSession>(
          lifecycle: loader,
          descriptor: descriptor,
        );

        final session = await adapter.importSource(ModelImportSource(
          path: dxfFile.path,
          displayName: 'site.dxf',
          format: descriptor,
          byteSize: dxf.length,
          modifiedMilliseconds: 0,
        ));

        expect(session, isNotNull);
        expect(loader.lastProjectJson, isNotNull);

        final projectMap = jsonDecode(loader.lastProjectJson!) as Map<String, dynamic>;
        final elements = projectMap['elements'] as List<dynamic>;
        expect(elements.length, 2);

        final proxy = elements.firstWhere((e) => e['kind'] == 'Proxy') as Map<String, dynamic>;
        expect(proxy['name'], 'site.dxf');
        final proxyData = proxy['proxy'] as Map<String, dynamic>;
        final mesh = proxyData['mesh'] as Map<String, dynamic>?;
        expect(mesh, isNotNull);
        expect(mesh!['vertices'], isNotNull);
        expect(mesh['indices'], isNotNull);
      } finally {
        await tempDir.delete(recursive: true);
      }
    });
  });
}
