import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:viewer_flutter/src/core/application/engine/viewer_project_session.dart';
import 'package:viewer_flutter/src/features/projects/application/import/model_import_models.dart';
import 'package:viewer_flutter/src/features/projects/infrastructure/import/model_import_service.dart';

class ObjModelImportAdapter<T extends ViewerEngineSession>
    implements ModelImportAdapter<T> {
  ObjModelImportAdapter({
    required ModelImportSessionLoader<T> lifecycle,
    required this.descriptor,
  }) : _lifecycle = lifecycle;

  final ModelImportSessionLoader<T> _lifecycle;

  @override
  final ModelImportFormatDescriptor descriptor;

  @override
  Future<T> importSource(ModelImportSource source) async {
    final text = await File(source.path).readAsString();
    final projectJson = _objToProjectJson(text, projectName: source.displayName);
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

  static String _objToProjectJson(String text, {required String projectName}) {
    final allVertices = <List<double>>[];
    final objects = <_ObjGroup>[];
    _ObjGroup current = _ObjGroup(name: projectName);

    final lines = text.split(RegExp(r'\r?\n'));
    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith('#')) continue;

      if (line.startsWith('v ')) {
        final tokens = line.split(RegExp(r'\s+'));
        if (tokens.length >= 4) {
          final x = double.tryParse(tokens[1]) ?? 0.0;
          final y = double.tryParse(tokens[2]) ?? 0.0;
          final z = double.tryParse(tokens[3]) ?? 0.0;
          // In OBJ, Y is usually up, so x=x, y=-z, z=y for BIM Z-up
          allVertices.add(<double>[x, -z, y]);
        }
      } else if (line.startsWith('o ') || line.startsWith('g ')) {
        final name = line.substring(2).trim();
        if (current.faces.isNotEmpty) {
          objects.add(current);
        }
        current = _ObjGroup(name: name.isNotEmpty ? name : 'Object_${objects.length + 1}');
      } else if (line.startsWith('f ')) {
        final tokens = line.split(RegExp(r'\s+')).skip(1);
        final faceIndices = <int>[];
        for (final token in tokens) {
          final raw = token.split('/').first;
          final idx = int.tryParse(raw);
          if (idx != null) {
            // 1-based index (or negative relative index)
            final resolved = idx > 0 ? idx - 1 : allVertices.length + idx;
            if (resolved >= 0 && resolved < allVertices.length) {
              faceIndices.add(resolved);
            }
          }
        }
        if (faceIndices.length >= 3) {
          current.faces.add(faceIndices);
        }
      }
    }
    if (current.faces.isNotEmpty) {
      objects.add(current);
    }

    if (objects.isEmpty && allVertices.isNotEmpty) {
      objects.add(_ObjGroup(name: projectName));
    }

    final elementsJson = <Map<String, Object?>>[];
    elementsJson.add(<String, Object?>{
      'id': 1,
      'kind': 'Level',
      'name': 'Level 1',
      'revision': 0,
      'level': <String, Object?>{
        'elevation': 0.0,
        'is_story': true,
      },
    });

    var nextId = 2;
    for (final obj in objects) {
      if (obj.faces.isEmpty) continue;

      // Extract unique vertices for this object and re-index
      final vertexMap = <int, int>{};
      final objVertices = <List<double>>[];
      final objTriangles = <int>[];

      var minX = double.infinity, maxX = -double.infinity;
      var minY = double.infinity, maxY = -double.infinity;
      var minZ = double.infinity, maxZ = -double.infinity;

      for (final face in obj.faces) {
        final remappedFace = <int>[];
        for (final vIdx in face) {
          var mapped = vertexMap[vIdx];
          if (mapped == null) {
            mapped = objVertices.length;
            vertexMap[vIdx] = mapped;
            final v = allVertices[vIdx];
            objVertices.add(v);
            minX = math.min(minX, v[0]);
            maxX = math.max(maxX, v[0]);
            minY = math.min(minY, v[1]);
            maxY = math.max(maxY, v[1]);
            minZ = math.min(minZ, v[2]);
            maxZ = math.max(maxZ, v[2]);
          }
          remappedFace.add(mapped);
        }

        // Triangulate
        if (remappedFace.length == 3) {
          objTriangles.addAll(remappedFace);
        } else if (remappedFace.length == 4) {
          objTriangles.add(remappedFace[0]);
          objTriangles.add(remappedFace[1]);
          objTriangles.add(remappedFace[2]);

          objTriangles.add(remappedFace[0]);
          objTriangles.add(remappedFace[2]);
          objTriangles.add(remappedFace[3]);
        } else if (remappedFace.length > 4) {
          for (var i = 1; i < remappedFace.length - 1; i++) {
            objTriangles.add(remappedFace[0]);
            objTriangles.add(remappedFace[i]);
            objTriangles.add(remappedFace[i + 1]);
          }
        }
      }

      if (objVertices.isEmpty || objTriangles.isEmpty) continue;

      final width = math.max(0.01, maxX - minX);
      final depth = math.max(0.01, maxY - minY);
      final height = math.max(0.01, maxZ - minZ);
      final posX = (minX + maxX) * 0.5;
      final posY = (minY + maxY) * 0.5;

      elementsJson.add(<String, Object?>{
        'id': nextId++,
        'kind': 'Proxy',
        'name': obj.name,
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
            'vertices': objVertices
                .map((v) => <String, Object?>{
                      'x': v[0],
                      'y': v[1],
                      'z': v[2],
                    })
                .toList(growable: false),
            'indices': objTriangles,
            'triangle_material_ids': List<int>.filled(objTriangles.length ~/ 3, 0),
          },
        },
        'metadata': <String, Object?>{
          'source_format': 'obj',
          'element_name': obj.name,
          'ifc_guid': obj.name,
          'ifc_entity': 'OBJ_MODEL',
          'ifc_exact_geometry': true,
        },
      });
    }

    return jsonEncode(<String, Object?>{
      'name': projectName,
      'next_id': nextId + 10,
      'elements': elementsJson,
    });
  }
}

class _ObjGroup {
  _ObjGroup({required this.name});
  final String name;
  final List<List<int>> faces = <List<int>>[];
}
