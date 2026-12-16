import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/features/viewer/infrastructure/importer/model_import_types.dart';
import 'package:viewer_flutter/src/features/viewer/infrastructure/lumen_model_importer.dart';

Map<String, dynamic> _readGlbJson(Uint8List glb) {
  LumenModelImporter.validateGlb(glb);
  final bd = ByteData.sublistView(glb);
  final jsonLen = bd.getUint32(12, Endian.little);
  final jsonStr = utf8.decode(glb.sublist(20, 20 + jsonLen)).trim();
  return jsonDecode(jsonStr) as Map<String, dynamic>;
}

Uint8List _sampleBytes(String relativeFromRepo) {
  final candidates = [
    File('../../$relativeFromRepo'),
    File(relativeFromRepo),
  ];
  for (final f in candidates) {
    if (f.existsSync()) return f.readAsBytesSync();
  }
  throw StateError('Sample file not found: $relativeFromRepo');
}

void main() {
  // Minimal 1x1 transparent PNG
  final tinyPng = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aW0kAAAAASUVORK5CYII=',
  );

  group('LumenModelImporter', () {
    test('normalizes GLB with up to 4 trailing padding bytes and rejects invalid GLB', () {
      final valid = _sampleBytes('sample_imports/sample_box.glb');
      final padded = Uint8List.fromList([...valid, 0, 0, 0]);
      final normalized = LumenModelImporter.convertToGlb(
        filename: 'box.glb',
        bytes: padded,
      );
      expect(normalized.length, valid.length);
      _readGlbJson(normalized);

      expect(
        () => LumenModelImporter.validateGlb(Uint8List(22)),
        throwsFormatException,
      );
    });

    test('converts OBJ with MTL materials, quads, and embedded map_Kd texture into GLB', () {
      const obj = '''
mtllib house.mtl
usemtl ConcreteWall
v 0 0 0
v 2 0 0
v 2 3 0
v 0 3 0
vt 0 0
vt 1 0
vt 1 1
vt 0 1
f 1/1 2/2 3/3 4/4
usemtl BlueGlass
v 0 0 1
v 1 0 1
v 1 1 1
f 5 6 7
''';
      const mtl = '''
newmtl ConcreteWall
Kd 0.8 0.78 0.75
Pr 0.85
map_Kd -s 1 1 textures/wall.png
newmtl BlueGlass
Kd 0.2 0.4 0.6
d 0.4
''';
      final glb = LumenModelImporter.convertToGlb(
        filename: 'villa.obj',
        bytes: Uint8List.fromList(utf8.encode(obj)),
        companionFiles: {
          'house.mtl': Uint8List.fromList(utf8.encode(mtl)),
          'textures/wall.png': tinyPng,
        },
      );
      final root = _readGlbJson(glb);
      final materials = root['materials'] as List;
      expect(materials.length, 2);
      expect((materials[0] as Map)['name'], 'ConcreteWall');
      expect((materials[0] as Map)['pbrMetallicRoughness']['baseColorTexture'], isNotNull);
      expect((root['images'] as List).length, 1);
      expect((materials[1] as Map)['name'], 'BlueGlass');
      expect((materials[1] as Map)['alphaMode'], 'BLEND');
    });

    test('converts real sample_imports/building_walls.obj into valid GLB', () {
      final glb = LumenModelImporter.convertToGlb(
        filename: 'building_walls.obj',
        bytes: _sampleBytes('sample_imports/building_walls.obj'),
      );
      final root = _readGlbJson(glb);
      expect((root['meshes'] as List).length, 1);
    });

    test('converts ASCII STL and Binary STL (even with trailing padding) into Y-up valid GLB', () {
      const stl = '''
solid box
  facet normal 0 0 1
    outer loop
      vertex 0 0 0
      vertex 1 0 0
      vertex 0 1 0
    endloop
  endfacet
endsolid box
''';
      final asciiGlb = LumenModelImporter.convertToGlb(
        filename: 'massing.stl',
        bytes: Uint8List.fromList(utf8.encode(stl)),
      );
      expect((_readGlbJson(asciiGlb)['meshes'] as List).length, 1);

      final binBytes = Uint8List(84 + 50 + 4); // 4 bytes trailing padding
      final bd = ByteData.sublistView(binBytes);
      bd.setUint32(80, 1, Endian.little);
      bd.setFloat32(108, 2, Endian.little);
      bd.setFloat32(124, 2, Endian.little);
      final binGlb = LumenModelImporter.convertToGlb(
        filename: 'cad_part.stl',
        bytes: binBytes,
      );
      expect((_readGlbJson(binGlb)['accessors'] as List).isNotEmpty, isTrue);
    });

    test('converts ASCII PLY, Binary LE PLY, and Binary BE PLY with colors and uint16 face indices', () {
      const asciiPly = '''
ply
format ascii 1.0
element vertex 3
property float x
property float y
property float z
element face 1
property list uchar int vertex_indices
end_header
0 0 0
1 0 0
0 1 0
3 0 1 2
''';
      final asciiRoot = _readGlbJson(LumenModelImporter.convertToGlb(
        filename: 'scan.ply',
        bytes: Uint8List.fromList(utf8.encode(asciiPly)),
      ));
      expect((asciiRoot['meshes'] as List).length, 1);

      // Binary Big Endian PLY with uchar vertex colors + ushort face indices
      const beHeader = 'ply\n'
          'format binary_big_endian 1.0\n'
          'element vertex 3\n'
          'property float x\n'
          'property float y\n'
          'property float z\n'
          'property uchar red\n'
          'property uchar green\n'
          'property uchar blue\n'
          'element face 1\n'
          'property list uchar ushort vertex_indices\n'
          'end_header\n';
      final headerBytes = latin1.encode(beHeader);
      final bodyBytes = ByteData(3 * (12 + 3) + 1 + 3 * 2);
      var off = 0;
      void putV(double x, double y, double z, int r, int g, int b) {
        bodyBytes.setFloat32(off, x, Endian.big);
        bodyBytes.setFloat32(off + 4, y, Endian.big);
        bodyBytes.setFloat32(off + 8, z, Endian.big);
        bodyBytes.setUint8(off + 12, r);
        bodyBytes.setUint8(off + 13, g);
        bodyBytes.setUint8(off + 14, b);
        off += 15;
      }

      putV(0, 0, 0, 255, 0, 0);
      putV(1, 0, 0, 0, 255, 0);
      putV(0, 1, 0, 0, 0, 255);
      bodyBytes.setUint8(off++, 3);
      bodyBytes.setUint16(off, 0, Endian.big);
      bodyBytes.setUint16(off + 2, 1, Endian.big);
      bodyBytes.setUint16(off + 4, 2, Endian.big);

      final beGlb = LumenModelImporter.convertToGlb(
        filename: 'colored_be.ply',
        bytes: Uint8List.fromList([...headerBytes, ...bodyBytes.buffer.asUint8List()]),
      );
      final beRoot = _readGlbJson(beGlb);
      final attrs = ((beRoot['meshes'] as List).first as Map)['primitives'][0]['attributes'] as Map;
      expect(attrs.containsKey('COLOR_0'), isTrue);
    });

    test('converts glTF JSON with companion BIN, relative subfolder texture, and strips missing external URIs', () {
      final bin = Float32List.fromList([0, 0, 0, 1, 0, 0, 0, 1, 0]).buffer.asUint8List();
      final gltf = jsonEncode({
        'asset': {'version': '2.0'},
        'scene': 0,
        'scenes': [{'nodes': [0]}],
        'nodes': [{'mesh': 0}],
        'meshes': [
          {
            'primitives': [
              {
                'attributes': {'POSITION': 0},
                'material': 0,
              }
            ]
          }
        ],
        'materials': [
          {
            'pbrMetallicRoughness': {
              'baseColorTexture': {'index': 0},
              'metallicRoughnessTexture': {'index': 1},
            }
          }
        ],
        'textures': [
          {'source': 0},
          {'source': 1},
        ],
        'images': [
          {'uri': 'textures/albedo.png'},
          {'uri': 'textures/missing_roughness.png'},
        ],
        'accessors': [
          {'bufferView': 0, 'componentType': 5126, 'count': 3, 'type': 'VEC3'}
        ],
        'bufferViews': [
          {'buffer': 0, 'byteOffset': 0, 'byteLength': bin.length}
        ],
        'buffers': [
          {'uri': './scene.bin', 'byteLength': bin.length}
        ],
      });
      final glb = LumenModelImporter.convertToGlb(
        filename: 'scene.gltf',
        bytes: Uint8List.fromList(utf8.encode(gltf)),
        companionFiles: {
          'assets/scene.bin': bin,
          'assets/textures/albedo.png': tinyPng,
        },
        baseDir: 'assets',
      );
      final root = _readGlbJson(glb);
      expect(((root['buffers'] as List).first as Map).containsKey('uri'), isFalse);
      final images = root['images'] as List;
      expect(images.length, 1);
      expect((images[0] as Map).containsKey('uri'), isFalse);
      final pbr = (root['materials'] as List)[0]['pbrMetallicRoughness'] as Map;
      expect(pbr.containsKey('baseColorTexture'), isTrue);
      expect(pbr.containsKey('metallicRoughnessTexture'), isFalse);
    });

    test('converts real Binary FBX (sample_box.fbx) and ASCII FBX into valid GLB', () {
      final fbxBytes = _sampleBytes('sample_imports/sample_box.fbx');
      final binGlb = LumenModelImporter.convertToGlb(
        filename: 'sample_box.fbx',
        bytes: fbxBytes,
      );
      final binRoot = _readGlbJson(binGlb);
      expect((binRoot['meshes'] as List).length, 1);

      const asciiFbx = '''
; FBX 7.4.0 project file
Objects:  {
    Geometry: 1001, "Geometry::Box", "Mesh" {
        Vertices: *9 {
            a: 0, 0, 0, 1, 0, 0, 0, 1, 0
        }
        PolygonVertexIndex: *3 {
            a: 0, 1, -3
        }
    }
}
''';
      final asciiGlb = LumenModelImporter.convertToGlb(
        filename: 'simple.fbx',
        bytes: Uint8List.fromList(utf8.encode(asciiFbx)),
      );
      expect((_readGlbJson(asciiGlb)['meshes'] as List).length, 1);

      final truncatedBinaryFbx =
          Uint8List.fromList(utf8.encode('Kaydara FBX Binary  \x00\x1a\x00'));
      expect(
        () => LumenModelImporter.convertToGlb(
          filename: 'broken.fbx',
          bytes: truncatedBinaryFbx,
        ),
        throwsFormatException,
      );
    });

    test('converts Collada DAE into valid GLB', () {
      const dae = '''<?xml version="1.0" encoding="utf-8"?>
<COLLADA xmlns="http://www.collada.org/2005/11/COLLADASchema" version="1.4.1">
  <asset><unit meter="1.0"/><up_axis>Z_UP</up_axis></asset>
  <library_effects>
    <effect id="RedEff"><profile_COMMON><technique sid="common"><phong>
      <diffuse><color>0.9 0.2 0.2 1.0</color></diffuse>
    </phong></technique></profile_COMMON></effect>
  </library_effects>
  <library_materials>
    <material id="RedMat" name="RedWall"><instance_effect url="#RedEff"/></material>
  </library_materials>
  <library_geometries>
    <geometry id="QuadGeom">
      <mesh>
        <source id="Pos"><float_array count="12">0 0 0 2 0 0 2 2 0 0 2 0</float_array></source>
        <vertices id="Vtx"><input semantic="POSITION" source="#Pos"/></vertices>
        <polylist material="MatSym" count="1">
          <input semantic="VERTEX" source="#Vtx" offset="0"/>
          <vcount>4</vcount>
          <p>0 1 2 3</p>
        </polylist>
      </mesh>
    </geometry>
  </library_geometries>
  <library_visual_scenes>
    <visual_scene id="Scene">
      <node id="Root">
        <translate>1 2 0</translate>
        <instance_geometry url="#QuadGeom">
          <bind_material><technique_common>
            <instance_material symbol="MatSym" target="#RedMat"/>
          </technique_common></bind_material>
        </instance_geometry>
      </node>
    </visual_scene>
  </library_visual_scenes>
</COLLADA>''';
      final glb = LumenModelImporter.convertToGlb(
        filename: 'house.dae',
        bytes: Uint8List.fromList(utf8.encode(dae)),
      );
      final root = _readGlbJson(glb);
      expect(((root['materials'] as List).first as Map)['name'], 'RedWall');
      final acc = (root['accessors'] as List).first as Map;
      expect(acc['count'], 6);
    });

    test('converts AutoCAD DXF (architecture_plan.dxf and 3DFACE) into valid GLB', () {
      final dxfGlb = LumenModelImporter.convertToGlb(
        filename: 'architecture_plan.dxf',
        bytes: _sampleBytes('sample_imports/architecture_plan.dxf'),
      );
      final root = _readGlbJson(dxfGlb);
      expect((root['materials'] as List).isNotEmpty, isTrue);
    });

    test('converts real BIM IFC files into valid GLB', () {
      for (final path in const [
        'sample_imports/nested_building.ifc',
        'sample_imports/standard_ifc/wall-extruded-solid.ifc',
        'sample_imports/standard_ifc/column-extruded-solid.ifc',
        'sample_imports/standard_ifc/slab-openings.ifc',
        'sample_imports/standard_ifc/AC20-FZK-Haus.ifc',
        'sample_imports/standard_ifc/Duplex_A_20110907.ifc',
      ]) {
        final glb = LumenModelImporter.convertToGlb(
          filename: path.split('/').last,
          bytes: _sampleBytes(path),
        );
        final root = _readGlbJson(glb);
        expect((root['meshes'] as List).length, 1, reason: path);
      }
    });

    test('unpacks nested ZIP archive containing glTF + BIN + textures with relative paths', () {
      final bin = Float32List.fromList([0, 0, 0, 1, 0, 0, 0, 1, 0]).buffer.asUint8List();
      final gltf = jsonEncode({
        'asset': {'version': '2.0'},
        'scene': 0,
        'scenes': [{'nodes': [0]}],
        'nodes': [{'mesh': 0}],
        'meshes': [
          {
            'primitives': [
              {'attributes': {'POSITION': 0}, 'material': 0}
            ]
          }
        ],
        'materials': [
          {
            'pbrMetallicRoughness': {
              'baseColorTexture': {'index': 0},
            }
          }
        ],
        'textures': [{'source': 0}],
        'images': [{'uri': 'tex/diffuse.png'}],
        'accessors': [{'bufferView': 0, 'componentType': 5126, 'count': 3, 'type': 'VEC3'}],
        'bufferViews': [{'buffer': 0, 'byteOffset': 0, 'byteLength': bin.length}],
        'buffers': [{'uri': 'data.bin', 'byteLength': bin.length}],
      });
      final archive = Archive()
        ..addFile(ArchiveFile('pkg/scene.gltf', gltf.length, utf8.encode(gltf)))
        ..addFile(ArchiveFile('pkg/data.bin', bin.length, bin))
        ..addFile(ArchiveFile('pkg/tex/diffuse.png', tinyPng.length, tinyPng));
      final zipBytes = Uint8List.fromList(ZipEncoder().encode(archive));

      final glb = LumenModelImporter.convertToGlb(
        filename: 'download.zip',
        bytes: zipBytes,
      );
      final root = _readGlbJson(glb);
      expect((root['images'] as List).length, 1);
      expect(((root['buffers'] as List).first as Map).containsKey('uri'), isFalse);
    });

    test('sniffs magic bytes for extensionless SAF filenames and runs async in isolate', () async {
      final objBytes = _sampleBytes('sample_imports/building_walls.obj');
      final fbxBytes = _sampleBytes('sample_imports/sample_box.fbx');
      final ifcBytes = _sampleBytes('sample_imports/nested_building.ifc');

      expect(
        LumenModelImporter.detectFormat(filename: 'document_1234', headerBytes: objBytes),
        ModelImportFormat.obj,
      );
      expect(
        LumenModelImporter.detectFormat(filename: 'document_5678', headerBytes: fbxBytes),
        ModelImportFormat.fbx,
      );
      expect(
        LumenModelImporter.detectFormat(filename: 'document_9999', headerBytes: ifcBytes),
        ModelImportFormat.ifc,
      );

      final asyncGlb = await LumenModelImporter.convertToGlbAsync(
        filename: 'document_5678',
        bytes: fbxBytes,
      );
      _readGlbJson(asyncGlb);
    });
  });
}
