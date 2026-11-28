import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/features/families/domain/document/family_document.dart';
import 'package:viewer_flutter/src/features/families/infrastructure/library/tecf_family_package_codec.dart';
import 'package:viewer_flutter/src/features/projects/infrastructure/persistence/tec_project_package_codec.dart';

void main() {
  group('.tec project package', () {
    test('encodes and decodes manifest + TBEB v2 binary + preview', () {
      // Minimal TBEB v2 header ('TBEB', version=2, flags=0, reserved=0) + END! chunk
      final modelBytes = Uint8List.fromList(<int>[
        0x54, 0x42, 0x45, 0x42, // magic TBEB
        0x02, 0x00, 0x00, 0x00, // version 2
        0x00, 0x00, 0x00, 0x00, // flags
        0x00, 0x00, 0x00, 0x00, // reserved
        0x45, 0x4E, 0x44, 0x21, // END!
        0x00, 0x00, 0x01, 0x00, // flags=0, version=1
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, // payload_size=0
      ]);
      final preview = Uint8List.fromList(<int>[0x89, 0x50, 0x4E, 0x47]);

      final encoded = TecProjectPackageCodec.encode(
        projectName: 'Alpha Villa',
        modelBinary: modelBytes,
        levelCount: 2,
        elementCount: 18,
        previewPng: preview,
      );

      expect(TecProjectPackageCodec.isTecZipBytes(encoded), isTrue);

      final decoded = TecProjectPackageCodec.decode(encoded);
      expect(decoded.manifest.format, TecProjectManifest.currentFormat);
      expect(decoded.manifest.formatVersion, 1);
      expect(decoded.manifest.name, 'Alpha Villa');
      expect(decoded.manifest.levelCount, 2);
      expect(decoded.manifest.elementCount, 18);
      expect(decoded.modelBinary, orderedEquals(modelBytes));
      expect(decoded.previewPng, orderedEquals(preview));
    });

    test('rejects unsupported future formatVersion and tolerates extra fields', () {
      final archive = Archive();
      final badManifest = utf8.encode(jsonEncode(<String, Object?>{
        'format': 'tecton.project',
        'formatVersion': 99,
        'name': 'Future',
        'entryPoint': 'model.tbe.bin',
      }));
      archive.addFile(ArchiveFile('manifest.json', badManifest.length, badManifest));
      archive.addFile(ArchiveFile('model.tbe.bin', 4, <int>[0x54, 0x42, 0x45, 0x42]));
      final badBytes = Uint8List.fromList(ZipEncoder().encode(archive));

      expect(
        () => TecProjectPackageCodec.decode(badBytes),
        throwsFormatException,
      );

      // Extra unknown fields and extra extension files must be tolerated in v1
      final forwardArchive = Archive();
      final v1WithExtras = utf8.encode(jsonEncode(<String, Object?>{
        'format': 'tecton.project',
        'formatVersion': 1,
        'name': 'Forward Compat',
        'entryPoint': 'model.tbe.bin',
        'futureSection': <String, Object?>{'enabled': true},
      }));
      forwardArchive.addFile(ArchiveFile('manifest.json', v1WithExtras.length, v1WithExtras));
      forwardArchive.addFile(ArchiveFile('model.tbe.bin', 4, <int>[0x54, 0x42, 0x45, 0x42]));
      forwardArchive.addFile(ArchiveFile('extensions/custom.json', 2, utf8.encode('{}')));
      final forwardBytes = Uint8List.fromList(ZipEncoder().encode(forwardArchive));

      final decoded = TecProjectPackageCodec.decode(forwardBytes);
      expect(decoded.manifest.name, 'Forward Compat');
    });
  });

  group('.tecf family package', () {
    test('round-trips FamilyDocument + connectors + preview', () {
      const family = FamilyDocument(
        id: 'tecton_test_pump',
        name: 'Booster Pump',
        category: FamilyCategory.furniture,
        parameters: <FamilyParameterDefinition>[
          FamilyParameterDefinition(
            id: 'width',
            label: 'Width',
            kind: FamilyParameterKind.length,
            defaultValue: 0.8,
          ),
        ],
        types: <FamilyTypeDefinition>[
          FamilyTypeDefinition(
            id: 'default',
            name: 'Default',
            values: <String, Object?>{'width': 0.8},
          ),
        ],
        features: <FamilyFeature>[
          FamilyFeature(
            id: 'body',
            kind: FamilyFeatureKind.box,
            parameters: <String, Object?>{
              'x': 0.0,
              'y': 0.0,
              'z': 0.0,
              'width': 0.8,
              'depth': 0.6,
              'height': 1.1,
            },
          ),
        ],
      );

      final connectors = <Map<String, Object?>>[
        <String, Object?>{
          'id': 'inlet',
          'domain': 'piping',
          'diameterMeters': 0.05,
        },
      ];
      final preview = Uint8List.fromList(<int>[0x89, 0x50, 0x4E, 0x47]);

      final encoded = TecfFamilyPackageCodec.encode(
        document: family,
        hosting: 'free',
        connectorsJson: connectors,
        previewPng: preview,
      );

      expect(TecfFamilyPackageCodec.isTecfZipBytes(encoded), isTrue);

      final decoded = TecfFamilyPackageCodec.decode(encoded);
      expect(decoded.manifest.format, TecfFamilyManifest.currentFormat);
      expect(decoded.manifest.familyId, 'tecton_test_pump');
      expect(decoded.manifest.name, 'Booster Pump');
      expect(decoded.document.id, family.id);
      expect(decoded.document.parameters.first.defaultValue, 0.8);
      expect(decoded.connectorsJson, hasLength(1));
      expect(decoded.previewPng, orderedEquals(preview));
    });
  });
}
