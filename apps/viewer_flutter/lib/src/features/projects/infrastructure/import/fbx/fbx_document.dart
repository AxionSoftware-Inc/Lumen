import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'fbx_ascii_parser.dart';
import 'fbx_binary_parser.dart';
import 'fbx_matrix.dart';
import 'fbx_node.dart';

class FbxMeshElement {
  const FbxMeshElement({
    required this.name,
    required this.nodeId,
    required this.vertices,
    required this.indices,
    required this.width,
    required this.depth,
    required this.height,
    required this.position,
    this.materialName = '',
    this.colorHex = '#9E9E9E',
  });

  final String name;
  final int nodeId;
  final List<FbxPoint3> vertices;
  final List<int> indices;
  final double width;
  final double depth;
  final double height;
  final FbxPoint3 position;
  final String materialName;
  final String colorHex;
}

class FbxDocument {
  FbxDocument({
    required this.name,
    required this.elements,
    this.unitScale = 1.0,
    this.upAxis = 1,
  });

  final String name;
  final List<FbxMeshElement> elements;
  final double unitScale;
  final int upAxis;

  static FbxDocument fromBytes(
    Uint8List bytes, {
    String defaultName = 'Imported FBX',
  }) {
    final FbxNode root;
    if (FbxBinaryParser.isBinaryFbx(bytes)) {
      root = FbxBinaryParser(bytes).parse();
    } else {
      String source;
      try {
        source = utf8.decode(bytes);
      } catch (_) {
        source = latin1.decode(bytes);
      }
      root = FbxAsciiParser(source).parse();
    }

    return _buildDocument(root, defaultName: defaultName);
  }

  static FbxDocument _buildDocument(FbxNode root, {required String defaultName}) {
    // 1. Read GlobalSettings
    var rawUnitScale = 1.0;
    var upAxis = 1; // 1 = Y, 2 = Z

    final globalSettings = root.child('GlobalSettings');
    final globalProps = globalSettings?.child('Properties70') ??
        globalSettings?.child('Properties60');
    if (globalProps != null) {
      for (final p in globalProps.childrenNamed('P')) {
        final propName = p.stringProperty(0) ?? '';
        if (propName == 'UnitScaleFactor') {
          rawUnitScale = _extractNumericProperty(p) ?? rawUnitScale;
        } else if (propName == 'UpAxis') {
          upAxis = _extractIntProperty(p) ?? upAxis;
        }
      }
    }

    // 2. Read Objects (Geometry, Model, Material)
    final objectsNode = root.child('Objects');
    final rawGeometries = <int, _FbxRawGeometry>{};
    final rawModels = <int, _FbxRawModel>{};
    final rawMaterials = <int, _FbxRawMaterial>{};

    if (objectsNode != null) {
      for (final child in objectsNode.children) {
        final kind = child.name.toLowerCase();
        if (kind == 'geometry') {
          final geom = _parseGeometry(child);
          if (geom != null) rawGeometries[geom.id] = geom;
        } else if (kind == 'model') {
          final model = _parseModel(child);
          if (model != null) rawModels[model.id] = model;
        } else if (kind == 'material') {
          final mat = _parseMaterial(child);
          if (mat != null) rawMaterials[mat.id] = mat;
        }
      }
    }

    // 3. Read Connections
    final connectionsNode = root.child('Connections');
    final geometryToModel = <int, List<int>>{};
    final modelToParent = <int, int>{};
    final modelToMaterial = <int, int>{};

    if (connectionsNode != null) {
      for (final c in connectionsNode.childrenNamed('C')) {
        final connType = c.stringProperty(0)?.trim() ?? '';
        final childId = _asInt(c.propertyAt(1));
        final parentId = _asInt(c.propertyAt(2));
        if (childId == null || parentId == null) continue;

        if (connType.startsWith('OO') || connType.startsWith('OP')) {
          if (rawGeometries.containsKey(childId) && rawModels.containsKey(parentId)) {
            geometryToModel.putIfAbsent(childId, () => <int>[]).add(parentId);
          } else if (rawModels.containsKey(childId)) {
            modelToParent[childId] = parentId;
          } else if (rawMaterials.containsKey(childId) && rawModels.containsKey(parentId)) {
            modelToMaterial[parentId] = childId;
          }
        }
      }
    }

    // If no explicit connections were mapped for geometries, fallback to matching by index or single model
    if (geometryToModel.isEmpty && rawGeometries.isNotEmpty && rawModels.isNotEmpty) {
      if (rawGeometries.length == 1 && rawModels.length == 1) {
        geometryToModel[rawGeometries.keys.first] = <int>[rawModels.keys.first];
      } else {
        final geomKeys = rawGeometries.keys.toList();
        final modelKeys = rawModels.keys.toList();
        for (var i = 0; i < geomKeys.length && i < modelKeys.length; i++) {
          geometryToModel[geomKeys[i]] = <int>[modelKeys[i]];
        }
      }
    }

    // 4. Determine smart unit scale (e.g. cm vs m vs mm)
    var effectiveUnitScale = 1.0;
    if ((rawUnitScale - 100.0).abs() < 0.01) {
      // 100 cm = 1 meter
      effectiveUnitScale = 1.0;
    } else if ((rawUnitScale - 1000.0).abs() < 0.01) {
      // 1000 mm = 1 meter
      effectiveUnitScale = 0.001;
    } else if ((rawUnitScale - 1.0).abs() < 0.01) {
      // UnitScaleFactor is 1.0. Check raw vertex coordinates to see if authored in cm or m
      var maxCoord = 0.0;
      var sampled = 0;
      for (final geom in rawGeometries.values) {
        for (var i = 0; i < geom.rawVertices.length && sampled < 100; i += 3) {
          maxCoord = math.max(maxCoord, geom.rawVertices[i].abs());
          maxCoord = math.max(maxCoord, geom.rawVertices[i + 1].abs());
          maxCoord = math.max(maxCoord, geom.rawVertices[i + 2].abs());
          sampled++;
        }
      }
      if (maxCoord > 60.0) {
        // Typical architectural dimension > 60 is in cm
        effectiveUnitScale = 0.01;
      } else {
        // Authored directly in meters
        effectiveUnitScale = 1.0;
      }
    } else if (rawUnitScale > 0.0) {
      effectiveUnitScale = rawUnitScale * 0.01;
    }

    // 5. Build hierarchy and compute world transforms
    final modelChildren = <int, List<int>>{};
    final rootModels = <int>[];

    for (final model in rawModels.values) {
      final parentId = modelToParent[model.id] ?? 0;
      if (parentId == 0 || !rawModels.containsKey(parentId)) {
        rootModels.add(model.id);
      } else {
        modelChildren.putIfAbsent(parentId, () => <int>[]).add(model.id);
      }
    }

    final worldTransforms = <int, FbxMatrix4>{};
    void computeWorldTransforms(int modelId, FbxMatrix4 parentWorld) {
      final model = rawModels[modelId];
      if (model == null) return;
      final world = parentWorld.multiply(model.localTransform);
      worldTransforms[modelId] = world;
      final children = modelChildren[modelId];
      if (children != null) {
        for (final childId in children) {
          computeWorldTransforms(childId, world);
        }
      }
    }

    for (final rootId in rootModels) {
      computeWorldTransforms(rootId, FbxMatrix4.identity());
    }

    // 6. Build Mesh Elements
    final elements = <FbxMeshElement>[];

    // Invert geometryToModel to modelToGeometries
    final modelToGeometries = <int, List<_FbxRawGeometry>>{};
    for (final entry in geometryToModel.entries) {
      final geom = rawGeometries[entry.key];
      if (geom == null) continue;
      for (final modelId in entry.value) {
        modelToGeometries.putIfAbsent(modelId, () => <_FbxRawGeometry>[]).add(geom);
      }
    }

    for (final model in rawModels.values) {
      final geoms = modelToGeometries[model.id];
      if (geoms == null || geoms.isEmpty) {
        // Pure group/transform node without geometry: do NOT emit dummy box!
        continue;
      }

      final worldTransform = worldTransforms[model.id] ?? model.localTransform;
      final finalTransform = worldTransform.multiply(model.geometricTransform);

      final matId = modelToMaterial[model.id];
      final material = matId != null ? rawMaterials[matId] : null;

      for (var gIdx = 0; gIdx < geoms.length; gIdx++) {
        final geom = geoms[gIdx];
        final triangulated = geom.triangulate();
        if (triangulated.vertices.isEmpty || triangulated.indices.isEmpty) {
          continue;
        }

        // Transform vertices to world coordinates and convert to BIM Z-up
        final transformedVertices = <FbxPoint3>[];
        var minX = double.infinity;
        var maxX = -double.infinity;
        var minY = double.infinity;
        var maxY = -double.infinity;
        var minZ = double.infinity;
        var maxZ = -double.infinity;

        for (final localPt in triangulated.vertices) {
          final pt = finalTransform.transformPoint(localPt);
          final double bx;
          final double by;
          final double bz;

          if (upAxis == 1) {
            // Y is Up in FBX -> Z is Up in BIM, X stays X, -Z is Y
            bx = pt.x * effectiveUnitScale;
            by = -pt.z * effectiveUnitScale;
            bz = pt.y * effectiveUnitScale;
          } else {
            // Z is already Up
            bx = pt.x * effectiveUnitScale;
            by = pt.y * effectiveUnitScale;
            bz = pt.z * effectiveUnitScale;
          }

          minX = math.min(minX, bx);
          maxX = math.max(maxX, bx);
          minY = math.min(minY, by);
          maxY = math.max(maxY, by);
          minZ = math.min(minZ, bz);
          maxZ = math.max(maxZ, bz);

          transformedVertices.add(FbxPoint3(bx, by, bz));
        }

        if (!minX.isFinite || !maxX.isFinite) continue;

        final width = math.max(0.01, maxX - minX);
        final depth = math.max(0.01, maxY - minY);
        final height = math.max(0.01, maxZ - minZ);
        final position = FbxPoint3(
          (minX + maxX) * 0.5,
          (minY + maxY) * 0.5,
          (minZ + maxZ) * 0.5,
        );

        final elementName = geoms.length > 1
            ? '${model.cleanName}_part${gIdx + 1}'
            : model.cleanName;

        elements.add(
          FbxMeshElement(
            name: elementName,
            nodeId: model.id,
            vertices: transformedVertices,
            indices: triangulated.indices,
            width: width,
            depth: depth,
            height: height,
            position: position,
            materialName: material?.name ?? '',
            colorHex: material?.colorHex ?? '#9E9E9E',
          ),
        );
      }
    }

    return FbxDocument(
      name: defaultName,
      elements: elements,
      unitScale: effectiveUnitScale,
      upAxis: upAxis,
    );
  }

  /// Converts this FBX document into a valid Project Document JSON string
  /// that can be loaded seamlessly by the native BIM engine.
  String toProjectJson({required String projectName}) {
    final elementsJson = <Map<String, Object?>>[];

    // 1. Default Ground Level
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

    // 2. Each mesh element as a BIM Proxy with its genuine 3D mesh
    var nextId = 2;
    for (final elem in elements) {
      final id = nextId++;
      elementsJson.add(<String, Object?>{
        'id': id,
        'kind': 'Proxy',
        'name': elem.name,
        'revision': 0,
        'proxy': <String, Object?>{
          'level_id': 1,
          'position': <String, Object?>{
            'x': elem.position.x,
            'y': elem.position.y,
          },
          'width': elem.width,
          'depth': elem.depth,
          'height': elem.height,
          'mesh': <String, Object?>{
            'vertices': elem.vertices
                .map((v) => <String, Object?>{
                      'x': v.x,
                      'y': v.y,
                      'z': v.z,
                    })
                .toList(growable: false),
            'indices': elem.indices,
            'triangle_material_ids': List<int>.filled(elem.indices.length ~/ 3, 0),
          },
        },
        'metadata': <String, Object?>{
          'source_format': 'fbx',
          'element_name': elem.name,
          'fbx_node_id': elem.nodeId.toString(),
          'material': elem.materialName,
          'color': elem.colorHex,
          'ifc_guid': elem.name,
          'ifc_entity': 'FBX_MODEL',
          'ifc_exact_geometry': true,
        },
      });
    }

    final projectMap = <String, Object?>{
      'name': projectName,
      'next_id': nextId + 10,
      'elements': elementsJson,
    };

    return jsonEncode(projectMap);
  }

  static double? _extractNumericProperty(FbxNode node) {
    if (node.properties.length > 4) {
      final val = node.propertyAt<double>(4);
      if (val != null) return val;
    }
    for (var i = node.properties.length - 1; i >= 1; i--) {
      final val = node.propertyAt<double>(i);
      if (val != null) return val;
    }
    return null;
  }

  static int? _extractIntProperty(FbxNode node) {
    if (node.properties.length > 4) {
      final val = node.propertyAt<int>(4);
      if (val != null) return val;
    }
    for (var i = node.properties.length - 1; i >= 1; i--) {
      final val = node.propertyAt<int>(i);
      if (val != null) return val;
    }
    return null;
  }

  static int? _asInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value);
    return null;
  }

  static _FbxRawGeometry? _parseGeometry(FbxNode node) {
    final id = _asInt(node.propertyAt(0));
    if (id == null) return null;
    final rawName = node.stringProperty(1) ?? 'Geometry';

    List<double> rawVertices = const <double>[];
    List<int> polygonIndices = const <int>[];

    final verticesNode = node.child('Vertices');
    if (verticesNode != null) {
      rawVertices = verticesNode.floatArray();
    }

    final indicesNode = node.child('PolygonVertexIndex');
    if (indicesNode != null) {
      polygonIndices = indicesNode.intArray();
    }

    return _FbxRawGeometry(
      id: id,
      name: rawName,
      rawVertices: rawVertices,
      polygonVertexIndices: polygonIndices,
    );
  }

  static _FbxRawModel? _parseModel(FbxNode node) {
    final id = _asInt(node.propertyAt(0));
    if (id == null) return null;
    final rawName = node.stringProperty(1) ?? 'Model';

    var tx = 0.0, ty = 0.0, tz = 0.0;
    var rx = 0.0, ry = 0.0, rz = 0.0;
    var sx = 1.0, sy = 1.0, sz = 1.0;
    var gtx = 0.0, gty = 0.0, gtz = 0.0;
    var grx = 0.0, gry = 0.0, grz = 0.0;
    var gsx = 1.0, gsy = 1.0, gsz = 1.0;

    final props = node.child('Properties70') ?? node.child('Properties60');
    if (props != null) {
      for (final p in props.childrenNamed('P')) {
        final propName = p.stringProperty(0) ?? '';
        switch (propName) {
          case 'Lcl Translation':
            tx = p.doubleProperty(4) ?? tx;
            ty = p.doubleProperty(5) ?? ty;
            tz = p.doubleProperty(6) ?? tz;
            break;
          case 'Lcl Rotation':
            rx = p.doubleProperty(4) ?? rx;
            ry = p.doubleProperty(5) ?? ry;
            rz = p.doubleProperty(6) ?? rz;
            break;
          case 'Lcl Scaling':
            sx = p.doubleProperty(4) ?? sx;
            sy = p.doubleProperty(5) ?? sy;
            sz = p.doubleProperty(6) ?? sz;
            break;
          case 'GeometricTranslation':
            gtx = p.doubleProperty(4) ?? gtx;
            gty = p.doubleProperty(5) ?? gty;
            gtz = p.doubleProperty(6) ?? gtz;
            break;
          case 'GeometricRotation':
            grx = p.doubleProperty(4) ?? grx;
            gry = p.doubleProperty(5) ?? gry;
            grz = p.doubleProperty(6) ?? grz;
            break;
          case 'GeometricScaling':
            gsx = p.doubleProperty(4) ?? gsx;
            gsy = p.doubleProperty(5) ?? gsy;
            gsz = p.doubleProperty(6) ?? gsz;
            break;
        }
      }
    }

    final tMat = FbxMatrix4.translation(tx, ty, tz);
    final rMat = FbxMatrix4.rotationEulerXYZ(rx, ry, rz);
    final sMat = FbxMatrix4.scale(sx, sy, sz);
    final localMat = tMat.multiply(rMat).multiply(sMat);

    final gtMat = FbxMatrix4.translation(gtx, gty, gtz);
    final grMat = FbxMatrix4.rotationEulerXYZ(grx, gry, grz);
    final gsMat = FbxMatrix4.scale(gsx, gsy, gsz);
    final geomMat = gtMat.multiply(grMat).multiply(gsMat);

    return _FbxRawModel(
      id: id,
      name: rawName,
      localTransform: localMat,
      geometricTransform: geomMat,
    );
  }

  static _FbxRawMaterial? _parseMaterial(FbxNode node) {
    final id = _asInt(node.propertyAt(0));
    if (id == null) return null;
    final rawName = node.stringProperty(1) ?? 'Material';

    var r = 0.6, g = 0.6, b = 0.6;
    final props = node.child('Properties70') ?? node.child('Properties60');
    if (props != null) {
      for (final p in props.childrenNamed('P')) {
        final propName = p.stringProperty(0) ?? '';
        if (propName == 'DiffuseColor' || propName == 'Diffuse' || propName == 'Color') {
          r = p.doubleProperty(4) ?? r;
          g = p.doubleProperty(5) ?? g;
          b = p.doubleProperty(6) ?? b;
        }
      }
    }

    final hexR = (r.clamp(0.0, 1.0) * 255).round().toRadixString(16).padLeft(2, '0');
    final hexG = (g.clamp(0.0, 1.0) * 255).round().toRadixString(16).padLeft(2, '0');
    final hexB = (b.clamp(0.0, 1.0) * 255).round().toRadixString(16).padLeft(2, '0');

    return _FbxRawMaterial(
      id: id,
      name: _cleanName(rawName),
      colorHex: '#$hexR$hexG$hexB',
    );
  }

  static String _cleanName(String raw) {
    final parts = raw.split('::');
    final name = parts.length > 1 ? parts.sublist(1).join('::') : raw;
    final cleaned = name.replaceAll(RegExp(r'[\x00-\x1F]'), '').trim();
    return cleaned.isEmpty ? 'Element' : cleaned;
  }
}

class _FbxRawGeometry {
  const _FbxRawGeometry({
    required this.id,
    required this.name,
    required this.rawVertices,
    required this.polygonVertexIndices,
  });

  final int id;
  final String name;
  final List<double> rawVertices;
  final List<int> polygonVertexIndices;

  _TriangulatedMesh triangulate() {
    final points = <FbxPoint3>[];
    for (var i = 0; i + 2 < rawVertices.length; i += 3) {
      points.add(FbxPoint3(rawVertices[i], rawVertices[i + 1], rawVertices[i + 2]));
    }

    final triangles = <int>[];
    var currentPoly = <int>[];

    for (final rawIndex in polygonVertexIndices) {
      if (rawIndex >= 0) {
        currentPoly.add(rawIndex);
      } else {
        // Bitwise inverted negative index signals the end of a polygon!
        currentPoly.add(-rawIndex - 1);
        final count = currentPoly.length;
        if (count == 3) {
          triangles.add(currentPoly[0]);
          triangles.add(currentPoly[1]);
          triangles.add(currentPoly[2]);
        } else if (count == 4) {
          // Quad triangulation (two triangles)
          triangles.add(currentPoly[0]);
          triangles.add(currentPoly[1]);
          triangles.add(currentPoly[2]);

          triangles.add(currentPoly[0]);
          triangles.add(currentPoly[2]);
          triangles.add(currentPoly[3]);
        } else if (count > 4) {
          // Fan triangulation for arbitrary n-gons
          for (var i = 1; i < count - 1; i++) {
            triangles.add(currentPoly[0]);
            triangles.add(currentPoly[i]);
            triangles.add(currentPoly[i + 1]);
          }
        }
        currentPoly = <int>[];
      }
    }

    if (currentPoly.length >= 3) {
      for (var i = 1; i < currentPoly.length - 1; i++) {
        triangles.add(currentPoly[0]);
        triangles.add(currentPoly[i]);
        triangles.add(currentPoly[i + 1]);
      }
    }

    return _TriangulatedMesh(vertices: points, indices: triangles);
  }
}

class _TriangulatedMesh {
  const _TriangulatedMesh({
    required this.vertices,
    required this.indices,
  });

  final List<FbxPoint3> vertices;
  final List<int> indices;
}

class _FbxRawModel {
  const _FbxRawModel({
    required this.id,
    required this.name,
    required this.localTransform,
    required this.geometricTransform,
  });

  final int id;
  final String name;
  final FbxMatrix4 localTransform;
  final FbxMatrix4 geometricTransform;

  String get cleanName => FbxDocument._cleanName(name);
}

class _FbxRawMaterial {
  const _FbxRawMaterial({
    required this.id,
    required this.name,
    required this.colorHex,
  });

  final int id;
  final String name;
  final String colorHex;
}
