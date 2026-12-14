import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/features/viewer/infrastructure/lumen_model_importer.dart';

Map<String, dynamic> _readGlbJson(Uint8List glb) {
  LumenModelImporter.validateGlb(glb);
  final bd = ByteData.sublistView(glb);
  final jsonLen = bd.getUint32(12, Endian.little);
  final jsonStr = utf8.decode(glb.sublist(20, 20 + jsonLen)).trim();
  return jsonDecode(jsonStr) as Map<String, dynamic>;
}

void main() {
  group('LumenModelImporter', () {
    test('converts OBJ with MTL materials and quads into valid GLB', () {
      const obj = '''
mtllib house.mtl
usemtl ConcreteWall
v 0 0 0
v 2 0 0
v 2 3 0
v 0 3 0
f 1 2 3 4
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
newmtl BlueGlass
Kd 0.2 0.4 0.6
d 0.4
''';
      final glb = LumenModelImporter.convertToGlb(
        filename: 'villa.obj',
        bytes: Uint8List.fromList(utf8.encode(obj)),
        companionFiles: {
          'house.mtl': Uint8List.fromList(utf8.encode(mtl)),
        },
      );
      final root = _readGlbJson(glb);
      final materials = root['materials'] as List;
      expect(materials.length, 2);
      expect((materials[0] as Map)['name'], 'ConcreteWall');
      expect((materials[1] as Map)['name'], 'BlueGlass');
      expect((materials[1] as Map)['alphaMode'], 'BLEND');
    });

    test('converts ASCII STL into Y-up valid GLB', () {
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
      final glb = LumenModelImporter.convertToGlb(
        filename: 'massing.stl',
        bytes: Uint8List.fromList(utf8.encode(stl)),
      );
      final root = _readGlbJson(glb);
      expect((root['meshes'] as List).length, 1);
    });

    test('converts Binary STL into valid GLB', () {
      final bytes = Uint8List(84 + 50);
      final bd = ByteData.sublistView(bytes);
      bd.setUint32(80, 1, Endian.little);
      // Triangle vertices at offsets 84+12..84+48
      bd.setFloat32(96, 0, Endian.little);
      bd.setFloat32(100, 0, Endian.little);
      bd.setFloat32(104, 0, Endian.little);
      bd.setFloat32(108, 2, Endian.little);
      bd.setFloat32(112, 0, Endian.little);
      bd.setFloat32(116, 0, Endian.little);
      bd.setFloat32(120, 0, Endian.little);
      bd.setFloat32(124, 2, Endian.little);
      bd.setFloat32(128, 0, Endian.little);

      final glb = LumenModelImporter.convertToGlb(
        filename: 'cad_part.stl',
        bytes: bytes,
      );
      final root = _readGlbJson(glb);
      expect((root['accessors'] as List).isNotEmpty, isTrue);
    });

    test('converts ASCII PLY into valid GLB', () {
      const ply = '''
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
      final glb = LumenModelImporter.convertToGlb(
        filename: 'scan.ply',
        bytes: Uint8List.fromList(utf8.encode(ply)),
      );
      final root = _readGlbJson(glb);
      expect((root['meshes'] as List).length, 1);
    });

    test('converts glTF JSON with companion BIN into self-contained GLB', () {
      final bin = Float32List.fromList([0, 0, 0, 1, 0, 0, 0, 1, 0]).buffer.asUint8List();
      final gltf = jsonEncode({
        'asset': {'version': '2.0'},
        'scene': 0,
        'scenes': [{'nodes': [0]}],
        'nodes': [{'mesh': 0}],
        'meshes': [{'primitives': [{'attributes': {'POSITION': 0}}]}],
        'accessors': [{'bufferView': 0, 'componentType': 5126, 'count': 3, 'type': 'VEC3'}],
        'bufferViews': [{'buffer': 0, 'byteOffset': 0, 'byteLength': bin.length}],
        'buffers': [{'uri': 'scene.bin', 'byteLength': bin.length}],
      });
      final glb = LumenModelImporter.convertToGlb(
        filename: 'scene.gltf',
        bytes: Uint8List.fromList(utf8.encode(gltf)),
        companionFiles: {'scene.bin': bin},
      );
      final root = _readGlbJson(glb);
      expect(((root['buffers'] as List).first as Map).containsKey('uri'), isFalse);
    });

    test('unpacks ZIP archive containing OBJ + MTL into valid GLB', () {
      const obj = 'mtllib m.mtl\nusemtl Stone\nv 0 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 3\n';
      const mtl = 'newmtl Stone\nKd 0.6 0.6 0.55\n';
      final archive = Archive()
        ..addFile(ArchiveFile('pkg/model.obj', obj.length, utf8.encode(obj)))
        ..addFile(ArchiveFile('pkg/m.mtl', mtl.length, utf8.encode(mtl)));
      final zipBytes = Uint8List.fromList(ZipEncoder().encode(archive));

      final glb = LumenModelImporter.convertToGlb(
        filename: 'download.zip',
        bytes: zipBytes,
      );
      final root = _readGlbJson(glb);
      expect(((root['materials'] as List).first as Map)['name'], 'Stone');
    });

    test('returns clear Uzbek FormatException for proprietary Binary FBX', () {
      final fakeBinaryFbx = Uint8List.fromList(utf8.encode('Kaydara FBX Binary  \x00\x1a\x00'));
      expect(
        () => LumenModelImporter.convertToGlb(
          filename: 'building.fbx',
          bytes: fakeBinaryFbx,
        ),
        throwsA(isA<FormatException>()),
      );
    });
  });
}
