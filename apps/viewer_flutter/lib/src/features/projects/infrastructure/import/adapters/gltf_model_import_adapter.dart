import 'dart:convert';
import 'dart:math' as math;

import 'package:viewer_flutter/src/core/application/engine/viewer_project_session.dart';
import 'package:viewer_flutter/src/family_authoring/family_mesh_importer.dart';
import 'package:viewer_flutter/src/features/families/domain/document/family_document.dart';
import 'package:viewer_flutter/src/features/projects/application/import/model_import_models.dart';
import 'package:viewer_flutter/src/features/projects/infrastructure/import/model_import_service.dart';

class GltfModelImportAdapter<T extends ViewerEngineSession>
    implements ModelImportAdapter<T> {
  GltfModelImportAdapter({
    required ModelImportSessionLoader<T> lifecycle,
    required this.descriptor,
  }) : _lifecycle = lifecycle;

  final ModelImportSessionLoader<T> _lifecycle;

  @override
  final ModelImportFormatDescriptor descriptor;

  @override
  Future<T> importSource(ModelImportSource source) async {
    final result = await FamilyMeshImporter.fromGltfFile(source.path);
    final meshFeature = result.document.features.firstWhere(
      (f) => f.kind == FamilyFeatureKind.freeformMesh,
      orElse: () => throw const FormatException('No renderable geometry found in glTF file.'),
    );

    final rawVertices = meshFeature.parameters['vertices'] as List<dynamic>? ?? const [];
    final rawFaces = meshFeature.parameters['faces'] as List<dynamic>? ?? const [];

    final points = <List<double>>[];
    for (final v in rawVertices) {
      if (v is List && v.length >= 3) {
        points.add(<double>[
          (v[0] as num).toDouble(),
          (v[1] as num).toDouble(),
          (v[2] as num).toDouble(),
        ]);
      }
    }

    final flatIndices = <int>[];
    for (final face in rawFaces) {
      if (face is List) {
        for (final idx in face) {
          if (idx is num) flatIndices.add(idx.toInt());
        }
      }
    }

    if (points.isEmpty || flatIndices.isEmpty) {
      throw const FormatException('No renderable triangles found in glTF file.');
    }

    var minX = double.infinity, maxX = -double.infinity;
    var minY = double.infinity, maxY = -double.infinity;
    var minZ = double.infinity, maxZ = -double.infinity;
    for (final p in points) {
      minX = math.min(minX, p[0]);
      maxX = math.max(maxX, p[0]);
      minY = math.min(minY, p[1]);
      maxY = math.max(maxY, p[1]);
      minZ = math.min(minZ, p[2]);
      maxZ = math.max(maxZ, p[2]);
    }

    final width = math.max(0.01, maxX - minX);
    final depth = math.max(0.01, maxY - minY);
    final height = math.max(0.01, maxZ - minZ);
    final posX = (minX + maxX) * 0.5;
    final posY = (minY + maxY) * 0.5;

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
            'x': posX,
            'y': posY,
          },
          'width': width,
          'depth': depth,
          'height': height,
          'mesh': <String, Object?>{
            'vertices': points
                .map((v) => <String, Object?>{
                      'x': v[0],
                      'y': v[1],
                      'z': v[2],
                    })
                .toList(growable: false),
            'indices': flatIndices,
            'triangle_material_ids': List<int>.filled(flatIndices.length ~/ 3, 0),
          },
        },
        'metadata': <String, Object?>{
          'source_format': 'gltf',
          'element_name': source.displayName,
          'ifc_guid': source.displayName,
          'ifc_entity': 'GLTF_MODEL',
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
}
