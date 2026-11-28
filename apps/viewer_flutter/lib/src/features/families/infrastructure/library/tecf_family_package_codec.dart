import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../../domain/document/family_document.dart';
import '../../domain/validation/family_validation.dart';

/// Decoded contents of a `.tecf` (Tecton Family Package) ZIP container.
class TecfFamilyPackage {
  const TecfFamilyPackage({
    required this.manifest,
    required this.document,
    this.geometryBinary,
    this.symbol2dBinary,
    this.connectorsJson,
    this.previewPng,
  });

  final TecfFamilyManifest manifest;
  final FamilyDocument document;
  final Uint8List? geometryBinary;
  final Uint8List? symbol2dBinary;
  final List<Map<String, Object?>>? connectorsJson;
  final Uint8List? previewPng;
}

/// Typed representation of `manifest.json` inside a `.tecf` package.
class TecfFamilyManifest {
  const TecfFamilyManifest({
    required this.format,
    required this.formatVersion,
    required this.minEngineVersion,
    required this.familyId,
    required this.name,
    required this.category,
    required this.hosting,
  });

  static const String currentFormat = 'tecton.family';
  static const int currentFormatVersion = 1;

  final String format;
  final int formatVersion;
  final String minEngineVersion;
  final String familyId;
  final String name;
  final String category;
  final String hosting;

  Map<String, Object?> toJson() => <String, Object?>{
        'format': format,
        'formatVersion': formatVersion,
        'minEngineVersion': minEngineVersion,
        'familyId': familyId,
        'name': name,
        'category': category,
        'hosting': hosting,
        'units': const <String, String>{
          'length': 'meter',
          'angle': 'radian',
        },
        'coordinateSystem': 'RIGHT_HANDED_Z_UP',
      };

  static TecfFamilyManifest fromJson(Map<String, Object?> json) {
    final format = json['format'];
    if (format != currentFormat) {
      throw FormatException(
        'Invalid .tecf manifest format "$format". Expected "$currentFormat".',
      );
    }

    final rawVersion = json['formatVersion'];
    final formatVersion = rawVersion is int ? rawVersion : -1;
    if (formatVersion <= 0 || formatVersion > currentFormatVersion) {
      throw FormatException(
        'Unsupported .tecf formatVersion $rawVersion. '
        'Max supported version is $currentFormatVersion.',
      );
    }

    return TecfFamilyManifest(
      format: currentFormat,
      formatVersion: formatVersion,
      minEngineVersion: (json['minEngineVersion'] as String?) ?? '0.1.0',
      familyId: (json['familyId'] as String?) ?? '',
      name: (json['name'] as String?) ?? 'Unnamed Family',
      category: (json['category'] as String?) ?? 'Generic',
      hosting: (json['hosting'] as String?) ?? 'free',
    );
  }
}

/// Codec for reading and writing `.tecf` (Tecton Family Package) files.
///
/// A `.tecf` file is a standard ZIP container holding `manifest.json`,
/// `document.bimfamily` (lossless parametric family definition), plus optional
/// `geometry.tbe.bin`, `symbol_2d.bin`, `connectors.json`, and `preview.png`.
abstract final class TecfFamilyPackageCodec {
  static const String fileExtension = 'tecf';

  static bool isTecfZipBytes(List<int> bytes) {
    return bytes.length >= 4 &&
        bytes[0] == 0x50 &&
        bytes[1] == 0x4B &&
        bytes[2] == 0x03 &&
        bytes[3] == 0x04;
  }

  static Uint8List encode({
    required FamilyDocument document,
    String hosting = 'free',
    Uint8List? geometryBinary,
    Uint8List? symbol2dBinary,
    List<Map<String, Object?>>? connectorsJson,
    Uint8List? previewPng,
  }) {
    final validation = FamilyDocumentValidator.validate(document);
    if (!validation.isValid) {
      throw FormatException(validation.errors.join('; '));
    }

    final manifest = TecfFamilyManifest(
      format: TecfFamilyManifest.currentFormat,
      formatVersion: TecfFamilyManifest.currentFormatVersion,
      minEngineVersion: '0.1.0',
      familyId: document.id,
      name: document.name,
      category: document.category.name,
      hosting: hosting,
    );

    final archive = Archive();
    final manifestBytes = utf8.encode(
      const JsonEncoder.withIndent('  ').convert(manifest.toJson()),
    );
    archive.addFile(
      ArchiveFile('manifest.json', manifestBytes.length, manifestBytes),
    );

    final docBytes = utf8.encode(document.toJsonText());
    archive.addFile(
      ArchiveFile('document.bimfamily', docBytes.length, docBytes),
    );

    if (geometryBinary != null && geometryBinary.isNotEmpty) {
      archive.addFile(
        ArchiveFile('geometry.tbe.bin', geometryBinary.length, geometryBinary),
      );
    }
    if (symbol2dBinary != null && symbol2dBinary.isNotEmpty) {
      archive.addFile(
        ArchiveFile('symbol_2d.bin', symbol2dBinary.length, symbol2dBinary),
      );
    }
    if (connectorsJson != null) {
      final connBytes = utf8.encode(
        const JsonEncoder.withIndent('  ').convert(connectorsJson),
      );
      archive.addFile(
        ArchiveFile('connectors.json', connBytes.length, connBytes),
      );
    }
    if (previewPng != null && previewPng.isNotEmpty) {
      archive.addFile(
        ArchiveFile('preview.png', previewPng.length, previewPng),
      );
    }

    return Uint8List.fromList(ZipEncoder().encode(archive));
  }

  static TecfFamilyPackage decode(Uint8List bytes) {
    if (!isTecfZipBytes(bytes)) {
      throw const FormatException('File is not a valid .tecf ZIP package.');
    }

    final archive = ZipDecoder().decodeBytes(bytes);
    final filesByName = <String, ArchiveFile>{};
    for (final file in archive.files) {
      if (!file.isFile) continue;
      filesByName[file.name.replaceAll('\\', '/')] = file;
    }

    final manifestFile = filesByName['manifest.json'];
    if (manifestFile == null) {
      throw const FormatException('Missing manifest.json in .tecf package.');
    }

    final decodedManifest = jsonDecode(utf8.decode(manifestFile.content));
    if (decodedManifest is! Map) {
      throw const FormatException('Invalid manifest.json structure in .tecf package.');
    }
    final manifest = TecfFamilyManifest.fromJson(
      decodedManifest.cast<String, Object?>(),
    );

    final docFile = filesByName['document.bimfamily'];
    if (docFile == null) {
      throw const FormatException(
        'Missing document.bimfamily in .tecf package.',
      );
    }

    final document = FamilyDocument.fromJson(
      jsonDecode(utf8.decode(docFile.content)),
    );
    if (document == null) {
      throw const FormatException(
        'Invalid document.bimfamily payload in .tecf package.',
      );
    }
    final validation = FamilyDocumentValidator.validate(document);
    if (!validation.isValid) {
      throw FormatException(validation.errors.join('; '));
    }

    List<Map<String, Object?>>? connectors;
    final connectorsFile = filesByName['connectors.json'];
    if (connectorsFile != null) {
      final rawConn = jsonDecode(utf8.decode(connectorsFile.content));
      if (rawConn is List) {
        connectors = rawConn
            .whereType<Map>()
            .map((e) => e.cast<String, Object?>())
            .toList(growable: false);
      }
    }

    final geomFile = filesByName['geometry.tbe.bin'];
    final symFile = filesByName['symbol_2d.bin'];
    final previewFile = filesByName['preview.png'];

    return TecfFamilyPackage(
      manifest: manifest,
      document: document,
      geometryBinary:
          geomFile != null ? Uint8List.fromList(geomFile.content) : null,
      symbol2dBinary:
          symFile != null ? Uint8List.fromList(symFile.content) : null,
      connectorsJson: connectors,
      previewPng:
          previewFile != null ? Uint8List.fromList(previewFile.content) : null,
    );
  }
}
