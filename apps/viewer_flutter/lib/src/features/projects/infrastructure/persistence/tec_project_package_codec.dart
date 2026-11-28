import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

/// Decoded contents of a `.tec` (Tecton Project Package) ZIP container.
class TecProjectPackage {
  const TecProjectPackage({
    required this.manifest,
    required this.modelBinary,
    this.previewPng,
  });

  final TecProjectManifest manifest;
  final Uint8List modelBinary;
  final Uint8List? previewPng;
}

/// Typed representation of `manifest.json` inside a `.tec` package.
class TecProjectManifest {
  const TecProjectManifest({
    required this.format,
    required this.formatVersion,
    required this.minEngineVersion,
    required this.appVersion,
    required this.projectId,
    required this.name,
    required this.createdAt,
    required this.modifiedAt,
    required this.entryPoint,
    required this.binaryVersion,
    this.levelCount = 0,
    this.elementCount = 0,
  });

  static const String currentFormat = 'tecton.project';
  static const int currentFormatVersion = 1;

  final String format;
  final int formatVersion;
  final String minEngineVersion;
  final String appVersion;
  final String projectId;
  final String name;
  final String createdAt;
  final String modifiedAt;
  final String entryPoint;
  final int binaryVersion;
  final int levelCount;
  final int elementCount;

  Map<String, Object?> toJson() => <String, Object?>{
        'format': format,
        'formatVersion': formatVersion,
        'minEngineVersion': minEngineVersion,
        'appVersion': appVersion,
        'projectId': projectId,
        'name': name,
        'createdAt': createdAt,
        'modifiedAt': modifiedAt,
        'units': const <String, String>{
          'length': 'meter',
          'angle': 'radian',
        },
        'coordinateSystem': 'RIGHT_HANDED_Z_UP',
        'stats': <String, int>{
          'levelCount': levelCount,
          'elementCount': elementCount,
        },
        'entryPoint': entryPoint,
        'binaryVersion': binaryVersion,
      };

  static TecProjectManifest fromJson(Map<String, Object?> json) {
    final format = json['format'];
    if (format != currentFormat) {
      throw FormatException(
        'Invalid .tec manifest format "$format". Expected "$currentFormat".',
      );
    }

    final rawVersion = json['formatVersion'];
    final formatVersion = rawVersion is int ? rawVersion : -1;
    if (formatVersion <= 0 || formatVersion > currentFormatVersion) {
      throw FormatException(
        'Unsupported .tec formatVersion $rawVersion. '
        'Max supported version is $currentFormatVersion.',
      );
    }

    final name = (json['name'] as String?)?.trim();
    final entryPoint = (json['entryPoint'] as String?)?.trim();
    final stats = json['stats'];
    int levelCount = 0;
    int elementCount = 0;
    if (stats is Map) {
      final rawLevels = stats['levelCount'];
      final rawElems = stats['elementCount'];
      if (rawLevels is int) levelCount = rawLevels;
      if (rawElems is int) elementCount = rawElems;
    }

    return TecProjectManifest(
      format: currentFormat,
      formatVersion: formatVersion,
      minEngineVersion: (json['minEngineVersion'] as String?) ?? '0.1.0',
      appVersion: (json['appVersion'] as String?) ?? '0.1.0-alpha',
      projectId: (json['projectId'] as String?) ?? '',
      name: (name != null && name.isNotEmpty) ? name : 'Tecton Project',
      createdAt: (json['createdAt'] as String?) ?? '',
      modifiedAt: (json['modifiedAt'] as String?) ?? '',
      entryPoint: (entryPoint != null && entryPoint.isNotEmpty)
          ? entryPoint
          : 'model.tbe.bin',
      binaryVersion: (json['binaryVersion'] as int?) ?? 2,
      levelCount: levelCount,
      elementCount: elementCount,
    );
  }
}

/// Codec for reading and writing `.tec` (Tecton Project Package) files.
///
/// A `.tec` file is a standard ZIP container holding `manifest.json`,
/// `model.tbe.bin` (TBEB v1/v2 binary stream), and optional `preview.png`.
abstract final class TecProjectPackageCodec {
  static bool isTecZipBytes(List<int> bytes) {
    return bytes.length >= 4 &&
        bytes[0] == 0x50 &&
        bytes[1] == 0x4B &&
        bytes[2] == 0x03 &&
        bytes[3] == 0x04;
  }

  static Uint8List encode({
    required String projectName,
    required Uint8List modelBinary,
    String projectId = '',
    String appVersion = '0.1.0-alpha',
    int binaryVersion = 2,
    int levelCount = 0,
    int elementCount = 0,
    Uint8List? previewPng,
  }) {
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final manifest = TecProjectManifest(
      format: TecProjectManifest.currentFormat,
      formatVersion: TecProjectManifest.currentFormatVersion,
      minEngineVersion: '0.1.0',
      appVersion: appVersion,
      projectId: projectId.isNotEmpty
          ? projectId
          : 'proj_${DateTime.now().microsecondsSinceEpoch}',
      name: projectName.trim().isNotEmpty ? projectName.trim() : 'Tecton Project',
      createdAt: nowIso,
      modifiedAt: nowIso,
      entryPoint: 'model.tbe.bin',
      binaryVersion: binaryVersion,
      levelCount: levelCount,
      elementCount: elementCount,
    );

    final archive = Archive();
    final manifestBytes = utf8.encode(
      const JsonEncoder.withIndent('  ').convert(manifest.toJson()),
    );
    archive.addFile(
      ArchiveFile('manifest.json', manifestBytes.length, manifestBytes),
    );
    archive.addFile(
      ArchiveFile('model.tbe.bin', modelBinary.length, modelBinary),
    );
    if (previewPng != null && previewPng.isNotEmpty) {
      archive.addFile(
        ArchiveFile('preview.png', previewPng.length, previewPng),
      );
    }

    final encoded = ZipEncoder().encode(archive);
    return Uint8List.fromList(encoded);
  }

  static TecProjectPackage decode(Uint8List bytes) {
    if (!isTecZipBytes(bytes)) {
      throw const FormatException('File is not a valid .tec ZIP package.');
    }

    final archive = ZipDecoder().decodeBytes(bytes);
    ArchiveFile? manifestFile;
    final filesByName = <String, ArchiveFile>{};
    for (final file in archive.files) {
      if (!file.isFile) continue;
      final normalized = file.name.replaceAll('\\', '/');
      filesByName[normalized] = file;
      if (normalized == 'manifest.json') {
        manifestFile = file;
      }
    }

    if (manifestFile == null) {
      throw const FormatException('Missing manifest.json in .tec package.');
    }

    final decodedJson = jsonDecode(utf8.decode(manifestFile.content));
    if (decodedJson is! Map) {
      throw const FormatException('Invalid manifest.json structure in .tec package.');
    }
    final manifest = TecProjectManifest.fromJson(
      decodedJson.cast<String, Object?>(),
    );

    final modelFile = filesByName[manifest.entryPoint] ??
        filesByName['model.tbe.bin'];
    if (modelFile == null) {
      throw FormatException(
        'Missing binary model entry "${manifest.entryPoint}" in .tec package.',
      );
    }

    final previewFile = filesByName['preview.png'];
    return TecProjectPackage(
      manifest: manifest,
      modelBinary: Uint8List.fromList(modelFile.content),
      previewPng: previewFile != null
          ? Uint8List.fromList(previewFile.content)
          : null,
    );
  }
}
