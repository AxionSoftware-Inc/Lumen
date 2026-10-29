import 'dart:convert';
import 'dart:math' as math;

class ObjMeshElement {
  const ObjMeshElement({
    required this.name,
    required this.vertices,
    required this.indices,
    required this.width,
    required this.depth,
    required this.height,
    required this.position,
  });

  final String name;
  final List<List<double>> vertices;
  final List<int> indices;
  final double width;
  final double depth;
  final double height;
  final List<double> position;
}

class ObjDocument {
  const ObjDocument({
    required this.name,
    required this.elements,
  });

  final String name;
  final List<ObjMeshElement> elements;

  static ObjDocument parse(String text, {required String defaultName}) {
    final allVertices = <List<double>>[];
    final rawGroups = <_RawGroup>[];
    _RawGroup current = _RawGroup(name: defaultName);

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
          // OBJ Y-up to BIM Z-up (x = x, y = -z, z = y)
          allVertices.add(<double>[x, -z, y]);
        }
      } else if (line.startsWith('o ') || line.startsWith('g ') || line.startsWith('usemtl ')) {
        final name = line.substring(line.indexOf(' ') + 1).trim();
        if (current.faces.isNotEmpty) {
          rawGroups.add(current);
          current = _RawGroup(name: name.isNotEmpty ? name : 'Object_${rawGroups.length + 1}');
        } else if (name.isNotEmpty) {
          current = _RawGroup(name: name);
        }
      } else if (line.startsWith('f ')) {
        final tokens = line.split(RegExp(r'\s+')).skip(1);
        final faceIndices = <int>[];
        for (final token in tokens) {
          final raw = token.split('/').first;
          final idx = int.tryParse(raw);
          if (idx != null) {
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
      rawGroups.add(current);
    }

    if (rawGroups.isEmpty && allVertices.isNotEmpty) {
      rawGroups.add(_RawGroup(name: defaultName));
    }

    // Resolve unique names and build triangulated elements
    final usedNames = <String, int>{};
    String resolveUnique(String base) {
      final clean = base.trim().isEmpty ? 'Object' : base.trim();
      final count = usedNames[clean] ?? 0;
      usedNames[clean] = count + 1;
      return count == 0 ? clean : '${clean}_${count + 1}';
    }

    final elements = <ObjMeshElement>[];
    for (final group in rawGroups) {
      if (group.faces.isEmpty) continue;

      final vertexMap = <int, int>{};
      final objVertices = <List<double>>[];
      final objTriangles = <int>[];

      var minX = double.infinity, maxX = -double.infinity;
      var minY = double.infinity, maxY = -double.infinity;
      var minZ = double.infinity, maxZ = -double.infinity;

      for (final face in group.faces) {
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
      final posZ = (minZ + maxZ) * 0.5;

      elements.add(ObjMeshElement(
        name: resolveUnique(group.name),
        vertices: objVertices,
        indices: objTriangles,
        width: width,
        depth: depth,
        height: height,
        position: <double>[posX, posY, posZ],
      ));
    }

    return ObjDocument(name: defaultName, elements: elements);
  }

  String toProjectJson({required String projectName}) {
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
    for (final elem in elements) {
      elementsJson.add(<String, Object?>{
        'id': nextId++,
        'kind': 'Proxy',
        'name': elem.name,
        'revision': 0,
        'proxy': <String, Object?>{
          'level_id': 1,
          'position': <String, Object?>{
            'x': elem.position[0],
            'y': elem.position[1],
          },
          'width': elem.width,
          'depth': elem.depth,
          'height': elem.height,
          'mesh': <String, Object?>{
            'vertices': elem.vertices
                .map((v) => <String, Object?>{'x': v[0], 'y': v[1], 'z': v[2]})
                .toList(growable: false),
            'indices': elem.indices,
            'triangle_material_ids': List<int>.filled(elem.indices.length ~/ 3, 0),
          },
        },
        'metadata': <String, Object?>{
          'source_format': 'obj',
          'element_name': elem.name,
          'ifc_guid': elem.name,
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

class _RawGroup {
  _RawGroup({required this.name});
  final String name;
  final List<List<int>> faces = <List<int>>[];
}
