import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

class GltfMeshElement {
  const GltfMeshElement({
    required this.name,
    required this.nodeIndex,
    required this.vertices,
    required this.indices,
    required this.width,
    required this.depth,
    required this.height,
    required this.position,
    this.materialName = '',
  });

  final String name;
  final int nodeIndex;
  final List<List<double>> vertices; // Each vertex is [x, y, z] in BIM Z-up (m)
  final List<int> indices;
  final double width;
  final double depth;
  final double height;
  final List<double> position;
  final String materialName;
}

class GltfDocument {
  const GltfDocument({
    required this.name,
    required this.elements,
  });

  final String name;
  final List<GltfMeshElement> elements;

  static GltfDocument fromBytes(
    Uint8List bytes, {
    String defaultName = 'Imported glTF',
  }) {
    Map<String, Object?>? jsonDoc;
    final buffers = <Uint8List>[];

    // Sniff GLB header (0x46546C67 = "glTF")
    if (bytes.length >= 20 &&
        bytes[0] == 0x67 &&
        bytes[1] == 0x6c &&
        bytes[2] == 0x54 &&
        bytes[3] == 0x46) {
      final header = ByteData.sublistView(bytes);
      final version = header.getUint32(4, Endian.little);
      final declaredLength = header.getUint32(8, Endian.little);
      if (version == 2 && declaredLength <= bytes.length) {
        var offset = 12;
        while (offset + 8 <= declaredLength) {
          final chunkLength = header.getUint32(offset, Endian.little);
          final chunkType = header.getUint32(offset + 4, Endian.little);
          final chunkStart = offset + 8;
          final chunkEnd = chunkStart + chunkLength;
          if (chunkEnd > bytes.length) break;

          final chunk = bytes.sublist(chunkStart, chunkEnd);
          if (chunkType == 0x4e4f534a) {
            // JSON chunk
            final decoded = jsonDecode(utf8.decode(chunk).trim());
            if (decoded is Map) {
              jsonDoc = decoded.cast<String, Object?>();
            }
          } else if (chunkType == 0x004e4942) {
            // BIN chunk
            buffers.add(Uint8List.fromList(chunk));
          }
          offset = chunkEnd;
        }
      }
    }

    if (jsonDoc == null) {
      // Try parsing as plain glTF JSON
      try {
        final decoded = jsonDecode(utf8.decode(bytes).trim());
        if (decoded is Map) {
          jsonDoc = decoded.cast<String, Object?>();
          final rawBuffers = jsonDoc['buffers'] as List<dynamic>?;
          if (rawBuffers != null) {
            for (final rb in rawBuffers) {
              if (rb is Map) {
                final uri = rb['uri'] as String?;
                if (uri != null && uri.startsWith('data:')) {
                  final comma = uri.indexOf(',');
                  if (comma != -1) {
                    buffers.add(base64Decode(uri.substring(comma + 1)));
                  }
                }
              }
            }
          }
        }
      } catch (_) {}
    }

    if (jsonDoc == null) {
      return GltfDocument(name: defaultName, elements: const []);
    }

    final elements = _parseGltfElements(jsonDoc, buffers, defaultName);
    return GltfDocument(name: defaultName, elements: elements);
  }

  static List<GltfMeshElement> _parseGltfElements(
    Map<String, Object?> doc,
    List<Uint8List> buffers,
    String defaultName,
  ) {
    final accessors = (doc['accessors'] as List<dynamic>?) ?? const [];
    final bufferViews = (doc['bufferViews'] as List<dynamic>?) ?? const [];
    final meshes = (doc['meshes'] as List<dynamic>?) ?? const [];
    final nodes = (doc['nodes'] as List<dynamic>?) ?? const [];

    List<double> readAccessorFloats(int accessorIndex) {
      if (accessorIndex < 0 || accessorIndex >= accessors.length) return const [];
      final acc = accessors[accessorIndex] as Map<String, dynamic>;
      final viewIndex = acc['bufferView'] as int?;
      if (viewIndex == null || viewIndex < 0 || viewIndex >= bufferViews.length) return const [];
      final view = bufferViews[viewIndex] as Map<String, dynamic>;
      final bufIndex = (view['buffer'] as int?) ?? 0;
      if (bufIndex < 0 || bufIndex >= buffers.length) return const [];

      final buffer = buffers[bufIndex];
      final viewOffset = (view['byteOffset'] as int?) ?? 0;
      final accOffset = (acc['byteOffset'] as int?) ?? 0;
      final offset = viewOffset + accOffset;
      final count = acc['count'] as int;
      final type = acc['type'] as String;

      var componentsPerElement = 1;
      if (type == 'VEC2') componentsPerElement = 2;
      else if (type == 'VEC3') componentsPerElement = 3;
      else if (type == 'VEC4') componentsPerElement = 4;

      final totalFloats = count * componentsPerElement;
      final result = <double>[];
      final byteData = ByteData.sublistView(buffer, offset);
      for (var i = 0; i < totalFloats; i++) {
        result.add(byteData.getFloat32(i * 4, Endian.little));
      }
      return result;
    }

    List<int> readIndices(int accessorIndex) {
      if (accessorIndex < 0 || accessorIndex >= accessors.length) return const [];
      final acc = accessors[accessorIndex] as Map<String, dynamic>;
      final viewIndex = acc['bufferView'] as int?;
      if (viewIndex == null || viewIndex < 0 || viewIndex >= bufferViews.length) return const [];
      final view = bufferViews[viewIndex] as Map<String, dynamic>;
      final bufIndex = (view['buffer'] as int?) ?? 0;
      if (bufIndex < 0 || bufIndex >= buffers.length) return const [];

      final buffer = buffers[bufIndex];
      final viewOffset = (view['byteOffset'] as int?) ?? 0;
      final accOffset = (acc['byteOffset'] as int?) ?? 0;
      final offset = viewOffset + accOffset;
      final count = acc['count'] as int;
      final compType = acc['componentType'] as int;

      final result = <int>[];
      final byteData = ByteData.sublistView(buffer, offset);
      if (compType == 5121) {
        // UNSIGNED_BYTE
        for (var i = 0; i < count; i++) result.add(byteData.getUint8(i));
      } else if (compType == 5123) {
        // UNSIGNED_SHORT
        for (var i = 0; i < count; i++) result.add(byteData.getUint16(i * 2, Endian.little));
      } else if (compType == 5125) {
        // UNSIGNED_INT
        for (var i = 0; i < count; i++) result.add(byteData.getUint32(i * 4, Endian.little));
      }
      return result;
    }

    // Node matrix / transform computation
    final nodeTransforms = <int, List<double>>{};
    List<double> getNodeTransform(int nodeIdx) {
      if (nodeTransforms.containsKey(nodeIdx)) return nodeTransforms[nodeIdx]!;
      if (nodeIdx < 0 || nodeIdx >= nodes.length) {
        return <double>[
          1, 0, 0, 0,
          0, 1, 0, 0,
          0, 0, 1, 0,
          0, 0, 0, 1,
        ];
      }
      final node = nodes[nodeIdx] as Map<String, dynamic>;
      final matrix = node['matrix'] as List<dynamic>?;
      if (matrix != null && matrix.length == 16) {
        final m = matrix.map((e) => (e as num).toDouble()).toList();
        nodeTransforms[nodeIdx] = m;
        return m;
      }

      // Compute from translation, rotation, scale
      final t = (node['translation'] as List<dynamic>?)?.map((e) => (e as num).toDouble()).toList() ?? [0.0, 0.0, 0.0];
      final r = (node['rotation'] as List<dynamic>?)?.map((e) => (e as num).toDouble()).toList() ?? [0.0, 0.0, 0.0, 1.0];
      final s = (node['scale'] as List<dynamic>?)?.map((e) => (e as num).toDouble()).toList() ?? [1.0, 1.0, 1.0];

      final qx = r[0], qy = r[1], qz = r[2], qw = r[3];
      final x2 = qx + qx, y2 = qy + qy, z2 = qz + qz;
      final xx = qx * x2, xy = qx * y2, xz = qx * z2;
      final yy = qy * y2, yz = qy * z2, zz = qz * z2;
      final wx = qw * x2, wy = qw * y2, wz = qw * z2;

      final m = <double>[
        (1.0 - (yy + zz)) * s[0], (xy + wz) * s[0], (xz - wy) * s[0], 0.0,
        (xy - wz) * s[1], (1.0 - (xx + zz)) * s[1], (yz + wx) * s[1], 0.0,
        (xz + wy) * s[2], (yz - wx) * s[2], (1.0 - (xx + yy)) * s[2], 0.0,
        t[0], t[1], t[2], 1.0,
      ];
      nodeTransforms[nodeIdx] = m;
      return m;
    }

    final elements = <GltfMeshElement>[];
    final usedNames = <String, int>{};

    String resolveUniqueName(String baseName) {
      final clean = baseName.trim().isEmpty ? 'Element' : baseName.trim();
      final count = usedNames[clean] ?? 0;
      usedNames[clean] = count + 1;
      return count == 0 ? clean : '${clean}_${count + 1}';
    }

    // Process nodes with meshes
    if (nodes.isNotEmpty) {
      for (var nodeIdx = 0; nodeIdx < nodes.length; nodeIdx++) {
        final node = nodes[nodeIdx] as Map<String, dynamic>;
        final meshIdx = node['mesh'] as int?;
        if (meshIdx == null || meshIdx < 0 || meshIdx >= meshes.length) continue;

        final mesh = meshes[meshIdx] as Map<String, dynamic>;
        final rawName = (node['name'] as String?) ?? (mesh['name'] as String?) ?? 'Part_${elements.length + 1}';
        final uniqueName = resolveUniqueName(rawName);

        final primitives = (mesh['primitives'] as List<dynamic>?) ?? const [];
        final meshVertices = <List<double>>[];
        final meshIndices = <int>[];
        var vertexOffset = 0;

        final transform = getNodeTransform(nodeIdx);

        for (final prim in primitives) {
          if (prim is! Map<String, dynamic>) continue;
          final attrs = prim['attributes'] as Map<String, dynamic>?;
          if (attrs == null) continue;
          final posAccessor = attrs['POSITION'] as int?;
          if (posAccessor == null) continue;

          final positions = readAccessorFloats(posAccessor);
          final indices = prim['indices'] != null
              ? readIndices(prim['indices'] as int)
              : List<int>.generate(positions.length ~/ 3, (i) => i);

          for (var i = 0; i + 2 < positions.length; i += 3) {
            final lx = positions[i];
            final ly = positions[i + 1];
            final lz = positions[i + 2];

            // Apply node transform
            final wx = lx * transform[0] + ly * transform[4] + lz * transform[8] + transform[12];
            final wy = lx * transform[1] + ly * transform[5] + lz * transform[9] + transform[13];
            final wz = lx * transform[2] + ly * transform[6] + lz * transform[10] + transform[14];

            // glTF is Y-up, convert to BIM Z-up (x = wx, y = -wz, z = wy)
            meshVertices.add(<double>[wx, -wz, wy]);
          }

          for (final idx in indices) {
            meshIndices.add(idx + vertexOffset);
          }
          vertexOffset += positions.length ~/ 3;
        }

        if (meshVertices.isEmpty || meshIndices.isEmpty) continue;

        var minX = double.infinity, maxX = -double.infinity;
        var minY = double.infinity, maxY = -double.infinity;
        var minZ = double.infinity, maxZ = -double.infinity;
        for (final v in meshVertices) {
          minX = math.min(minX, v[0]);
          maxX = math.max(maxX, v[0]);
          minY = math.min(minY, v[1]);
          maxY = math.max(maxY, v[1]);
          minZ = math.min(minZ, v[2]);
          maxZ = math.max(maxZ, v[2]);
        }

        elements.add(GltfMeshElement(
          name: uniqueName,
          nodeIndex: nodeIdx,
          vertices: meshVertices,
          indices: meshIndices,
          width: math.max(0.01, maxX - minX),
          depth: math.max(0.01, maxY - minY),
          height: math.max(0.01, maxZ - minZ),
          position: <double>[(minX + maxX) * 0.5, (minY + maxY) * 0.5, (minZ + maxZ) * 0.5],
        ));
      }
    }

    // If no nodes with meshes were found, fallback directly to meshes
    if (elements.isEmpty && meshes.isNotEmpty) {
      for (var meshIdx = 0; meshIdx < meshes.length; meshIdx++) {
        final mesh = meshes[meshIdx] as Map<String, dynamic>;
        final rawName = (mesh['name'] as String?) ?? 'Part_${meshIdx + 1}';
        final uniqueName = resolveUniqueName(rawName);

        final primitives = (mesh['primitives'] as List<dynamic>?) ?? const [];
        final meshVertices = <List<double>>[];
        final meshIndices = <int>[];
        var vertexOffset = 0;

        for (final prim in primitives) {
          if (prim is! Map<String, dynamic>) continue;
          final attrs = prim['attributes'] as Map<String, dynamic>?;
          if (attrs == null) continue;
          final posAccessor = attrs['POSITION'] as int?;
          if (posAccessor == null) continue;

          final positions = readAccessorFloats(posAccessor);
          final indices = prim['indices'] != null
              ? readIndices(prim['indices'] as int)
              : List<int>.generate(positions.length ~/ 3, (i) => i);

          for (var i = 0; i + 2 < positions.length; i += 3) {
            final lx = positions[i];
            final ly = positions[i + 1];
            final lz = positions[i + 2];
            // glTF Y-up to BIM Z-up
            meshVertices.add(<double>[lx, -lz, ly]);
          }

          for (final idx in indices) {
            meshIndices.add(idx + vertexOffset);
          }
          vertexOffset += positions.length ~/ 3;
        }

        if (meshVertices.isEmpty || meshIndices.isEmpty) continue;

        var minX = double.infinity, maxX = -double.infinity;
        var minY = double.infinity, maxY = -double.infinity;
        var minZ = double.infinity, maxZ = -double.infinity;
        for (final v in meshVertices) {
          minX = math.min(minX, v[0]);
          maxX = math.max(maxX, v[0]);
          minY = math.min(minY, v[1]);
          maxY = math.max(maxY, v[1]);
          minZ = math.min(minZ, v[2]);
          maxZ = math.max(maxZ, v[2]);
        }

        elements.add(GltfMeshElement(
          name: uniqueName,
          nodeIndex: meshIdx,
          vertices: meshVertices,
          indices: meshIndices,
          width: math.max(0.01, maxX - minX),
          depth: math.max(0.01, maxY - minY),
          height: math.max(0.01, maxZ - minZ),
          position: <double>[(minX + maxX) * 0.5, (minY + maxY) * 0.5, (minZ + maxZ) * 0.5],
        ));
      }
    }

    return elements;
  }

  String toProjectJson({required String projectName}) {
    final elementsJson = <Map<String, Object?>>[];
    elementsJson.add(<String, Object?>{
      'id': 1,
      'kind': 'Level',
      'name': 'Level 1',
      'revision': 0,
      'level': <String, Object?>{
        'name': 'Level 1',
        'elevation': 0.0,
        'default_wall_height': 3.0,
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
          'source_format': 'gltf',
          'element_name': elem.name,
          'ifc_guid': elem.name,
          'ifc_entity': 'GLTF_MODEL',
          'ifc_exact_geometry': 'true',
        },
      });
    }

    return jsonEncode(<String, Object?>{
      'schema': 'tbe.project.v1',
      'project_name': projectName,
      'document': <String, Object?>{
        'schema': 'tbe.document.v1',
        'name': projectName,
        'next_id': nextId + 10,
        'elements': elementsJson,
      },
    });
  }
}
