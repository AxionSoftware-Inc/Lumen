import 'dart:convert';
import 'dart:io';

import 'package:viewer_flutter/src/core/application/engine/viewer_project_session.dart';
import 'package:viewer_flutter/src/features/projects/application/import/model_import_models.dart';
import 'package:viewer_flutter/src/features/projects/infrastructure/import/model_import_service.dart';

class ImageModelImportAdapter<T extends ViewerEngineSession>
    implements ModelImportAdapter<T> {
  ImageModelImportAdapter({
    required ModelImportSessionLoader<T> lifecycle,
    required this.descriptor,
  }) : _lifecycle = lifecycle;

  final ModelImportSessionLoader<T> _lifecycle;

  @override
  final ModelImportFormatDescriptor descriptor;

  @override
  Future<T> importSource(ModelImportSource source) async {
    final file = File(source.path);
    final bytes = await file.readAsBytes();

    final dimensions = extractDimensions(bytes);
    final pixelWidth = dimensions.$1;
    final pixelHeight = dimensions.$2;

    const targetWidth = 10.0;
    final targetDepth = (pixelWidth > 0 && pixelHeight > 0)
        ? targetWidth * (pixelHeight / pixelWidth)
        : 7.5;

    const halfW = targetWidth * 0.5;
    final halfD = targetDepth * 0.5;

    final elementsJson = <Map<String, Object?>>[
      <String, Object?>{
        'id': 1,
        'kind': 'Level',
        'name': 'Level 1',
        'revision': 0,
        'level': <String, Object?>{
          'elevation': 0.0,
          'is_story': true,
        },
      },
      <String, Object?>{
        'id': 2,
        'kind': 'Proxy',
        'name': source.displayName,
        'revision': 0,
        'proxy': <String, Object?>{
          'level_id': 1,
          'position': <String, Object?>{
            'x': 0.0,
            'y': 0.0,
          },
          'width': targetWidth,
          'depth': targetDepth,
          'height': 0.01,
          'mesh': <String, Object?>{
            'vertices': <Map<String, double>>[
              <String, double>{'x': -halfW, 'y': -halfD, 'z': 0.0},
              <String, double>{'x': halfW, 'y': -halfD, 'z': 0.0},
              <String, double>{'x': halfW, 'y': halfD, 'z': 0.0},
              <String, double>{'x': -halfW, 'y': halfD, 'z': 0.0},
            ],
            'indices': <int>[0, 1, 2, 0, 2, 3],
            'triangle_material_ids': <int>[0, 0],
          },
        },
        'metadata': <String, Object?>{
          'source_format': 'image',
          'element_name': source.displayName,
          'image_path': source.path,
          'pixel_width': pixelWidth.toString(),
          'pixel_height': pixelHeight.toString(),
          'ifc_guid': source.displayName,
          'ifc_entity': 'IMAGE_MODEL',
          'ifc_exact_geometry': true,
        },
      },
    ];

    final projectJson = jsonEncode(<String, Object?>{
      'name': source.displayName,
      'next_id': 10,
      'elements': elementsJson,
    });

    return _lifecycle.loadJson(
      projectName: source.displayName,
      json: projectJson,
      sourcePath: source.path,
    );
  }

  @override
  Future<String> semanticCheckpoint(T session) {
    return session.snapshotImportedProjectJson();
  }

  static (int, int) extractDimensions(List<int> bytes) {
    // Check PNG: 8-byte signature, IHDR chunk at offset 16
    if (bytes.length >= 24 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      final w = (bytes[16] << 24) | (bytes[17] << 16) | (bytes[18] << 8) | bytes[19];
      final h = (bytes[20] << 24) | (bytes[21] << 16) | (bytes[22] << 8) | bytes[23];
      return (w, h);
    }

    // Check JPEG: starts with 0xFF, 0xD8
    if (bytes.length >= 4 && bytes[0] == 0xFF && bytes[1] == 0xD8) {
      var offset = 2;
      while (offset + 9 < bytes.length) {
        if (bytes[offset] == 0xFF) {
          final marker = bytes[offset + 1];
          // SOF0, SOF1, SOF2 markers contain image dimensions
          if ((marker >= 0xC0 && marker <= 0xC3) ||
              (marker >= 0xC5 && marker <= 0xC7) ||
              (marker >= 0xC9 && marker <= 0xCB) ||
              (marker >= 0xCD && marker <= 0xCF)) {
            final h = (bytes[offset + 5] << 8) | bytes[offset + 6];
            final w = (bytes[offset + 7] << 8) | bytes[offset + 8];
            return (w, h);
          }
          final length = (bytes[offset + 2] << 8) | bytes[offset + 3];
          offset += 2 + length;
        } else {
          offset++;
        }
      }
    }

    // Check BMP: starts with 'BM'
    if (bytes.length >= 26 && bytes[0] == 0x42 && bytes[1] == 0x4D) {
      final w = bytes[18] | (bytes[19] << 8) | (bytes[20] << 16) | (bytes[21] << 24);
      final h = bytes[22] | (bytes[23] << 8) | (bytes[24] << 16) | (bytes[25] << 24);
      return (w.abs(), h.abs());
    }

    return (1920, 1080);
  }
}
