import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'importer/dae_importer.dart';
import 'importer/dxf_importer.dart';
import 'importer/fbx_importer.dart';
import 'importer/glb_packer.dart';
import 'importer/gltf_importer.dart';
import 'importer/ifc_importer.dart';
import 'importer/model_import_types.dart';
import 'importer/obj_importer.dart';
import 'importer/ply_importer.dart';
import 'importer/stl_importer.dart';
import 'importer/zip_bundle_importer.dart';

/// Public facade for detecting, validating, and converting 3D/CAD/BIM models
/// into self-contained GLB 2.0 buffers ready for Filament.
class LumenModelImporter {
  static const supportedExtensions = <String>[
    'lumenpkg',
    'glb',
    'gltf',
    'obj',
    'fbx',
    'stl',
    'ply',
    'dae',
    'ifc',
    'dxf',
    'zip',
  ];

  static final extensionPattern = RegExp(
    r'\.(lumenpkg|glb|gltf|obj|fbx|stl|ply|dae|ifc|dxf|zip)$',
    caseSensitive: false,
  );

  static bool isSupportedFilename(String filename) =>
      extensionPattern.hasMatch(filename.trim());

  static String stripExtension(String filename) =>
      filename.replaceFirst(extensionPattern, '').trim();

  static ModelImportFormat? detectFormat({
    required String filename,
    Uint8List? headerBytes,
  }) =>
      ModelFormatSniffer.detect(filename: filename, headerBytes: headerBytes);

  static String formatLabel(ModelImportFormat format) => format.label;

  static void validateGlb(Uint8List bytes) => GlbPacker.validateGlb(bytes);

  static Future<Uint8List> convertToGlbAsync({
    required String filename,
    required Uint8List bytes,
    Map<String, Uint8List> companionFiles = const <String, Uint8List>{},
    String baseDir = '',
  }) =>
      Isolate.run(
        () => convertToGlb(
          filename: filename,
          bytes: bytes,
          companionFiles: companionFiles,
          baseDir: baseDir,
        ),
      );

  /// Converts a supported 3D file into a validated, self-contained GLB 2.0 buffer.
  static Uint8List convertToGlb({
    required String filename,
    required Uint8List bytes,
    Map<String, Uint8List> companionFiles = const <String, Uint8List>{},
    String baseDir = '',
  }) {
    final format = detectFormat(filename: filename, headerBytes: bytes);
    switch (format) {
      case ModelImportFormat.glb:
        return GlbPacker.normalizeGlbBytes(bytes);
      case ModelImportFormat.lumenpkg:
        return bytes;
      case ModelImportFormat.zip:
        return ZipBundleImporter.convertToGlb(bytes);
      case ModelImportFormat.gltf:
        return GltfImporter.convertToGlb(
          utf8.decode(bytes, allowMalformed: true),
          companionFiles: companionFiles,
          baseDir: baseDir,
        );
      case ModelImportFormat.obj:
        return ObjImporter.convertToGlb(
          utf8.decode(bytes, allowMalformed: true),
          companionFiles: companionFiles,
          baseDir: baseDir,
        );
      case ModelImportFormat.stl:
        return StlImporter.convertToGlb(bytes);
      case ModelImportFormat.ply:
        return PlyImporter.convertToGlb(bytes);
      case ModelImportFormat.fbx:
        return FbxImporter.convertToGlb(bytes);
      case ModelImportFormat.dae:
        return DaeImporter.convertToGlb(
          utf8.decode(bytes, allowMalformed: true),
          companionFiles: companionFiles,
          baseDir: baseDir,
        );
      case ModelImportFormat.ifc:
        return IfcImporter.convertToGlb(
          utf8.decode(bytes, allowMalformed: true),
        );
      case ModelImportFormat.dxf:
        return DxfImporter.convertToGlb(
          utf8.decode(bytes, allowMalformed: true),
        );
      case null:
        throw const FormatException(
          'Qo‘llab-quvvatlanadigan formatlar: GLB, glTF, OBJ, FBX, STL, PLY, DAE, IFC, DXF yoki ZIP.',
        );
    }
  }
}
