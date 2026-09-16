import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/features/families/domain/document/family_document.dart';
import 'package:viewer_flutter/src/features/families/domain/validation/family_validation.dart';
import 'package:viewer_flutter/src/features/families/infrastructure/import/axion_family_package_importer.dart';

void main() {
  test('imports an Axion Family v2 manifest and its active GLB', () async {
    final directory = await Directory.systemTemp.createTemp('axion-family-');
    try {
      final glb = File('${directory.path}${Platform.pathSeparator}chair.glb');
      await glb.writeAsBytes(_triangleGlb());
      final manifest = File(
        '${directory.path}${Platform.pathSeparator}chair.family.json',
      );
      await manifest.writeAsString(jsonEncode(_manifest('chair.glb')));

      final document = await AxionFamilyPackageImporter.tryFromManifestFile(
        manifest.path,
      );

      expect(document, isNotNull);
      expect(document!.id, 'axion-chair');
      expect(document.name, 'Axion Chair');
      expect(document.category, FamilyCategory.furniture);
      expect(document.types.single.name, 'Standard');
      expect(document.types.single.values['seat_height'], 0.45);
      expect(document.parameters.map((parameter) => parameter.id),
          contains('seat_height'));
      final feature = document.features.single;
      expect(feature.kind, FamilyFeatureKind.freeformMesh);
      expect((feature.parameters['vertices'] as List).length, 3);
      expect((feature.parameters['faces'] as List).length, 1);
      expect(FamilyDocumentValidator.validate(document).isValid, isTrue);
    } finally {
      await directory.delete(recursive: true);
    }
  });

  test('rejects an Axion asset URI that escapes the package', () async {
    final directory = await Directory.systemTemp.createTemp('axion-family-');
    try {
      final manifest = File(
        '${directory.path}${Platform.pathSeparator}chair.family.json',
      );
      await manifest.writeAsString(jsonEncode(_manifest('../chair.glb')));

      expect(
        () => AxionFamilyPackageImporter.tryFromManifestFile(manifest.path),
        throwsFormatException,
      );
    } finally {
      await directory.delete(recursive: true);
    }
  });

  test('rejects geometry metadata that disagrees with the active variant',
      () async {
    final directory = await Directory.systemTemp.createTemp('axion-family-');
    try {
      final manifestData = _manifest('chair.glb');
      (manifestData['geometryStrategy']
          as Map<String, Object?>)['variantCount'] = 2;
      final manifest = File(
        '${directory.path}${Platform.pathSeparator}chair.family.json',
      );
      await manifest.writeAsString(jsonEncode(manifestData));

      expect(
        () => AxionFamilyPackageImporter.tryFromManifestFile(manifest.path),
        throwsFormatException,
      );
    } finally {
      await directory.delete(recursive: true);
    }
  });
}

Map<String, Object?> _manifest(String geometryUri) => <String, Object?>{
      'schema': 'axion.family',
      'schemaVersion': 2,
      'familyId': 'axion-chair',
      'familyKind': 'chair',
      'name': 'Axion Chair',
      'units': <String, Object?>{'length': 'meter'},
      'coordinateSystems': <String, Object?>{
        'family': 'RIGHT_HANDED_Z_UP',
        'geometry': 'GLTF_RIGHT_HANDED_Y_UP',
      },
      'baseDimensions': <String, Object?>{
        'width': 1.0,
        'depth': 0.5,
        'height': 1.1,
      },
      'dimensions': <String, Object?>{
        'width': 1.0,
        'depth': 0.5,
        'height': 1.1,
      },
      'activeType': 'Standard',
      'types': <String, Object?>{
        'Standard': <String, Object?>{
          'width': 1.0,
          'depth': 0.5,
          'height': 1.1,
          'semanticParameters': <String, Object?>{'seat_height': 0.45},
        },
      },
      'semanticParameters': <String, Object?>{
        'manufacturer': 'Axion',
        'foldable': false,
      },
      'familyProfile': <String, Object?>{
        'parameters': <String>['seat_height', 'manufacturer', 'foldable'],
      },
      'geometryVariants': <String, Object?>{
        'Standard': <String, Object?>{
          'uri': geometryUri,
          'baked': true,
          'primary': true,
        },
      },
      'geometryStrategy': <String, Object?>{
        'mode': 'BAKED_ACTIVE_TYPE',
        'activeType': 'Standard',
        'variantCount': 1,
      },
      'members': <Object?>[
        <String, Object?>{
          'name': 'Chair',
          'type': 'MESH',
          'role': 'BODY',
          'rules': <String, Object?>{
            'x': 'STRETCH',
            'y': 'STRETCH',
            'z': 'STRETCH',
          },
        },
      ],
      'materials': <Object?>[],
      'quality': <String, Object?>{},
      'generator': <String, Object?>{},
    };

Uint8List _triangleGlb() {
  final binary = Uint8List(36);
  final data = ByteData.sublistView(binary);
  const points = <List<double>>[
    <double>[0, 0, 0],
    <double>[1, 0, 0],
    <double>[0, 1, 1],
  ];
  var offset = 0;
  for (final point in points) {
    for (final component in point) {
      data.setFloat32(offset, component, Endian.little);
      offset += 4;
    }
  }

  final document = <String, Object?>{
    'asset': <String, Object?>{'version': '2.0'},
    'buffers': <Object?>[
      <String, Object?>{'byteLength': binary.length},
    ],
    'bufferViews': <Object?>[
      <String, Object?>{
        'buffer': 0,
        'byteOffset': 0,
        'byteLength': binary.length,
      },
    ],
    'accessors': <Object?>[
      <String, Object?>{
        'bufferView': 0,
        'componentType': 5126,
        'count': 3,
        'type': 'VEC3',
      },
    ],
    'meshes': <Object?>[
      <String, Object?>{
        'primitives': <Object?>[
          <String, Object?>{
            'attributes': <String, Object?>{'POSITION': 0},
            'mode': 4,
          },
        ],
      },
    ],
    'nodes': <Object?>[
      <String, Object?>{'mesh': 0},
    ],
    'scenes': <Object?>[
      <String, Object?>{
        'nodes': <int>[0],
      },
    ],
    'scene': 0,
  };

  var jsonBytes = Uint8List.fromList(utf8.encode(jsonEncode(document)));
  final jsonPadding = (4 - jsonBytes.length % 4) % 4;
  if (jsonPadding != 0) {
    jsonBytes = Uint8List.fromList(<int>[
      ...jsonBytes,
      ...List<int>.filled(jsonPadding, 0x20),
    ]);
  }
  final totalLength = 12 + 8 + jsonBytes.length + 8 + binary.length;
  final output = Uint8List(totalLength);
  final header = ByteData.sublistView(output);
  header.setUint32(0, 0x46546c67, Endian.little);
  header.setUint32(4, 2, Endian.little);
  header.setUint32(8, totalLength, Endian.little);

  var cursor = 12;
  header.setUint32(cursor, jsonBytes.length, Endian.little);
  header.setUint32(cursor + 4, 0x4e4f534a, Endian.little);
  cursor += 8;
  output.setRange(cursor, cursor + jsonBytes.length, jsonBytes);
  cursor += jsonBytes.length;
  header.setUint32(cursor, binary.length, Endian.little);
  header.setUint32(cursor + 4, 0x004e4942, Endian.little);
  cursor += 8;
  output.setRange(cursor, cursor + binary.length, binary);
  return output;
}
