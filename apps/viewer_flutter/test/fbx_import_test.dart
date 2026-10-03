import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/features/projects/infrastructure/import/fbx/fbx_document.dart';
import 'package:viewer_flutter/src/features/projects/infrastructure/import/fbx/fbx_matrix.dart';
import 'package:viewer_flutter/src/features/projects/infrastructure/import/fbx/fbx_binary_parser.dart';

void main() {
  group('FBX Matrix and Math', () {
    test('FbxMatrix4 identity and translation', () {
      final identity = FbxMatrix4.identity();
      const p = FbxPoint3(1, 2, 3);
      final pIdentity = identity.transformPoint(p);
      expect(pIdentity.x, 1);
      expect(pIdentity.y, 2);
      expect(pIdentity.z, 3);

      final trans = FbxMatrix4.translation(10, -5, 2);
      final pTrans = trans.transformPoint(p);
      expect(pTrans.x, 11);
      expect(pTrans.y, -3);
      expect(pTrans.z, 5);
    });

    test('FbxMatrix4 hierarchical multiplication', () {
      final parent = FbxMatrix4.translation(10, 0, 0);
      final child = FbxMatrix4.translation(0, 5, 0);
      final world = parent.multiply(child);
      final p = world.transformPoint(const FbxPoint3(0, 0, 0));
      expect(p.x, 10);
      expect(p.y, 5);
      expect(p.z, 0);
    });
  });

  group('FBX ASCII Parser', () {
    test('parses ASCII FBX with quads, materials, and hierarchy', () {
      const asciiFbx = '''
; FBX 7.4.0 project file
FBXHeaderExtension:  {
    FBXHeaderVersion: 1003
    FBXVersion: 7400
}
GlobalSettings:  {
    Version: 1000
    Properties70:  {
        P: "UnitScaleFactor", "double", "Number", "", 1.0
        P: "UpAxis", "int", "Integer", "", 1
    }
}
Objects:  {
    Geometry: 1001, "Geometry::WallMesh", "Mesh" {
        Vertices: *12 {
            a: 0.0, 0.0, 0.0, 4.0, 0.0, 0.0, 4.0, 3.0, 0.0, 0.0, 3.0, 0.0
        }
        PolygonVertexIndex: *4 {
            ; Quad: 0, 1, 2, 3 where 3 is negated as ~3 = -4
            a: 0, 1, 2, -4
        }
    }
    Model: 2001, "Model::Wall_01", "Mesh" {
        Properties70:  {
            P: "Lcl Translation", "Lcl Translation", "", "A", 2.0, 0.0, 1.0
            P: "Lcl Rotation", "Lcl Rotation", "", "A", 0.0, 0.0, 0.0
            P: "Lcl Scaling", "Lcl Scaling", "", "A", 1.0, 1.0, 1.0
        }
    }
    Model: 2002, "Model::GroupNode", "Null" {
        ; Empty group node with no geometry
        Properties70:  {
            P: "Lcl Translation", "Lcl Translation", "", "A", 10.0, 0.0, 0.0
        }
    }
    Model: 2003, "Model::ChildChair", "Mesh" {
        Properties70:  {
            P: "Lcl Translation", "Lcl Translation", "", "A", 1.0, 0.0, 0.0
        }
    }
    Geometry: 1002, "Geometry::ChairMesh", "Mesh" {
        Vertices: *9 {
            a: 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.5, 1.0, 0.0
        }
        PolygonVertexIndex: *3 {
            ; Triangle: 0, 1, 2 where 2 is negated as ~2 = -3
            a: 0, 1, -3
        }
    }
    Material: 3001, "Material::BrickRed", "" {
        Properties70:  {
            P: "DiffuseColor", "Color", "", "A", 0.8, 0.2, 0.2
        }
    }
}
Connections:  {
    C: "OO", 1001, 2001
    C: "OO", 3001, 2001
    C: "OO", 2001, 0
    C: "OO", 2002, 0
    C: "OO", 2003, 2002
    C: "OO", 1002, 2003
}
''';

      final bytes = Uint8List.fromList(utf8.encode(asciiFbx));
      final doc = FbxDocument.fromBytes(bytes, defaultName: 'TestWallProject');

      expect(doc.elements.length, 2,
          reason: 'GroupNode has no mesh and should not emit dummy box, but Wall and ChildChair must both be extracted!');

      // First element: Wall_01
      final wall = doc.elements.firstWhere((e) => e.name == 'Wall_01');
      expect(wall.indices.length, 6, reason: 'Quad must be triangulated into 2 triangles (6 indices)');
      expect(wall.indices, equals(<int>[0, 1, 2, 0, 2, 3]));
      expect(wall.colorHex, '#cc3333');

      // Second element: ChildChair (nested under GroupNode)
      final chair = doc.elements.firstWhere((e) => e.name == 'ChildChair');
      expect(chair.indices.length, 3, reason: 'Triangle has 3 indices');
      // ChildChair translation: parent (10, 0, 0) + local (1, 0, 0) = x=11
      expect(chair.vertices.first.x, closeTo(11.0, 0.01));

      // Test JSON generation
      final jsonStr = doc.toProjectJson(projectName: 'TestWallProject');
      final decoded = jsonDecode(jsonStr) as Map<String, Object?>;
      expect(decoded['name'], 'TestWallProject');
      final elements = decoded['elements'] as List<dynamic>;
      expect(elements.length, 3, reason: 'Level 1 + 2 proxy elements');
      expect(elements[0]['kind'], 'Level');
      expect(elements[1]['kind'], 'Proxy');
      expect(elements[1]['proxy']['mesh']['indices'], isNotEmpty);
      expect(elements[2]['kind'], 'Proxy');
      expect(elements[2]['proxy']['mesh']['indices'], isNotEmpty);
    });
  });

  group('FBX Binary Parser', () {
    test('parses binary FBX buffer with compressed arrays', () {
      // Construct a minimal valid binary FBX buffer
      final builder = BytesBuilder();
      // Magic: 21 bytes "Kaydara FBX Binary  \0" + 0x1a, 0x00
      builder.add(utf8.encode('Kaydara FBX Binary  \x00'));
      builder.add(<int>[0x1a, 0x00]);
      // Version: uint32 7400
      final versionData = ByteData(4)..setUint32(0, 7400, Endian.little);
      builder.add(versionData.buffer.asUint8List());

      // Helper to append 32-bit node
      void appendNode({
        required String name,
        List<int> propertyBytes = const <int>[],
        List<int> childrenBytes = const <int>[],
        int numProps = 0,
      }) {
        final startOffset = builder.length;
        final nameBytes = utf8.encode(name);
        final headerSize = 13 + nameBytes.length;
        final totalNodeSize = headerSize + propertyBytes.length + childrenBytes.length;
        final endOffset = startOffset + totalNodeSize;

        final nodeHeader = ByteData(13);
        nodeHeader.setUint32(0, endOffset, Endian.little);
        nodeHeader.setUint32(4, numProps, Endian.little);
        nodeHeader.setUint32(8, propertyBytes.length, Endian.little);
        nodeHeader.setUint8(12, nameBytes.length);

        builder.add(nodeHeader.buffer.asUint8List());
        builder.add(nameBytes);
        builder.add(propertyBytes);
        builder.add(childrenBytes);
      }

      // Root level node: "TestNode" with string prop "Hello"
      final propData = BytesBuilder();
      propData.addByte('S'.codeUnitAt(0)); // string
      final strBytes = utf8.encode('Hello');
      final strLen = ByteData(4)..setUint32(0, strBytes.length, Endian.little);
      propData.add(strLen.buffer.asUint8List());
      propData.add(strBytes);

      appendNode(
        name: 'TestNode',
        numProps: 1,
        propertyBytes: propData.toBytes(),
      );

      // Node with zlib compressed float array ('f')
      final rawFloats = ByteData(12);
      rawFloats.setFloat32(0, 1.5, Endian.little);
      rawFloats.setFloat32(4, 2.5, Endian.little);
      rawFloats.setFloat32(8, 3.5, Endian.little);
      final compressedFloats = zlib.encode(rawFloats.buffer.asUint8List());

      final arrayPropData = BytesBuilder();
      arrayPropData.addByte('f'.codeUnitAt(0)); // float array
      final arrayHeader = ByteData(12);
      arrayHeader.setUint32(0, 3, Endian.little); // 3 items
      arrayHeader.setUint32(4, 1, Endian.little); // encoding = 1 (zlib compressed)
      arrayHeader.setUint32(8, compressedFloats.length, Endian.little);
      arrayPropData.add(arrayHeader.buffer.asUint8List());
      arrayPropData.add(compressedFloats);

      appendNode(
        name: 'FloatArrayNode',
        numProps: 1,
        propertyBytes: arrayPropData.toBytes(),
      );

      // Append null record at the end of file (13 zero bytes)
      builder.add(List<int>.filled(13, 0));

      final fbxBytes = builder.toBytes();
      expect(FbxBinaryParser.isBinaryFbx(fbxBytes), isTrue);

      final root = FbxBinaryParser(fbxBytes).parse();
      expect(root.children.length, 2);
      final testNode = root.children.first;
      expect(testNode.name, 'TestNode');
      expect(testNode.stringProperty(0), 'Hello');

      final floatNode = root.children[1];
      expect(floatNode.name, 'FloatArrayNode');
      final floats = floatNode.floatArray();
      expect(floats.length, 3);
      expect(floats[0], closeTo(1.5, 0.001));
      expect(floats[1], closeTo(2.5, 0.001));
      expect(floats[2], closeTo(3.5, 0.001));
    });
  });
}

