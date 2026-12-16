import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'glb_packer.dart';
import 'model_import_types.dart';

class FbxImporter {
  static const String _binaryMagic = 'Kaydara FBX Binary  ';

  static Uint8List convertToGlb(Uint8List bytes) {
    final header = latin1.decode(
      bytes.sublist(0, math.min(bytes.length, 32)),
      allowInvalid: true,
    );
    if (header.startsWith(_binaryMagic)) {
      return _convertBinaryFbx(bytes);
    }
    return _convertAsciiFbx(utf8.decode(bytes, allowMalformed: true));
  }

  static Uint8List _convertBinaryFbx(Uint8List bytes) {
    if (bytes.length < 27) {
      throw const FormatException('Binary FBX fayli to‘liq emas yoki shikastlangan.');
    }
    final bd = ByteData.sublistView(bytes);
    final version = bd.getUint32(23, Endian.little);
    final is64Bit = version >= 7500;
    final reader = _BinaryFbxReader(bytes, bd, is64Bit: is64Bit);

    final topNodes = <_FbxNode>[];
    while (reader.offset < bytes.length - (is64Bit ? 25 : 13)) {
      final node = reader.readNode();
      if (node == null) break;
      topNodes.add(node);
    }
    if (topNodes.isEmpty) {
      throw const FormatException('Binary FBX fayli bo‘sh yoki noto‘g‘ri tuzilgan.');
    }

    var unitScale = 1.0;
    var upAxis = 1; // 1 = Y-up, 2 = Z-up
    final globalSettings = topNodes.where((n) => n.name == 'GlobalSettings').firstOrNull;
    if (globalSettings != null) {
      final props = _extractProperties70(globalSettings);
      final us = props['UnitScaleFactor'];
      if (us != null && us.isNotEmpty) unitScale = us[0];
      final ua = props['UpAxis'];
      if (ua != null && ua.isNotEmpty) upAxis = ua[0].round();
    }

    final geometries = <int, _FbxGeometryData>{};
    final models = <int, _FbxModelData>{};
    final materials = <int, ImportedMaterial>{};

    final objectsNode = topNodes.where((n) => n.name == 'Objects').firstOrNull;
    if (objectsNode != null) {
      for (final child in objectsNode.children) {
        final id = _asInt(child.properties.firstOrNull);
        if (id == null) continue;
        final rawName = child.properties.length > 1 ? child.properties[1].toString() : '';
        final cleanName = _cleanFbxObjectName(rawName, fallback: 'FBX_$id');
        if (child.name == 'Geometry') {
          final geom = _parseBinaryGeometry(id, cleanName, child);
          if (geom != null) geometries[id] = geom;
        } else if (child.name == 'Model') {
          final props = _extractProperties70(child);
          final t = props['Lcl Translation'] ?? const [0.0, 0.0, 0.0];
          final r = props['Lcl Rotation'] ?? const [0.0, 0.0, 0.0];
          final s = props['Lcl Scaling'] ?? const [1.0, 1.0, 1.0];
          models[id] = _FbxModelData(
            id: id,
            name: cleanName,
            localMatrix: _composeTrsMatrix(t, r, s),
          );
        } else if (child.name == 'Material') {
          materials[id] = _parseMaterialNode(cleanName, child);
        }
      }
    }

    final modelToParent = <int, int>{};
    final modelToGeom = <int, List<int>>{};
    final modelToMaterials = <int, List<int>>{};
    final connectionsNode = topNodes.where((n) => n.name == 'Connections').firstOrNull;
    if (connectionsNode != null) {
      for (final c in connectionsNode.children) {
        if (c.name != 'C' || c.properties.length < 3) continue;
        final src = _asInt(c.properties[1]);
        final dst = _asInt(c.properties[2]);
        if (src == null || dst == null) continue;
        if (geometries.containsKey(src) && models.containsKey(dst)) {
          modelToGeom.putIfAbsent(dst, () => <int>[]).add(src);
        } else if (materials.containsKey(src) && models.containsKey(dst)) {
          modelToMaterials.putIfAbsent(dst, () => <int>[]).add(src);
        } else if (models.containsKey(src) && models.containsKey(dst)) {
          modelToParent[src] = dst;
        }
      }
    }

    return _emitFbxGlb(
      geometries: geometries,
      models: models,
      materials: materials,
      modelToParent: modelToParent,
      modelToGeom: modelToGeom,
      modelToMaterials: modelToMaterials,
      unitScale: unitScale,
      upAxis: upAxis,
    );
  }

  static _FbxGeometryData? _parseBinaryGeometry(int id, String name, _FbxNode node) {
    final vertNode = node.children.where((c) => c.name == 'Vertices').firstOrNull;
    final idxNode = node.children.where((c) => c.name == 'PolygonVertexIndex').firstOrNull;
    if (vertNode == null || idxNode == null) return null;

    final verts = _asDoubleList(vertNode.properties.firstOrNull);
    final indices = _asIntList(idxNode.properties.firstOrNull);
    if (verts == null || indices == null || verts.length < 9 || indices.length < 3) {
      return null;
    }

    List<double>? normals;
    List<int>? normalIndices;
    var normalMapping = '';
    var normalRef = '';
    final normalLayer = node.children.where((c) => c.name == 'LayerElementNormal').firstOrNull;
    if (normalLayer != null) {
      normals = _asDoubleList(normalLayer.children.where((c) => c.name == 'Normals').firstOrNull?.properties.firstOrNull);
      normalIndices = _asIntList(normalLayer.children.where((c) => c.name == 'NormalsIndex').firstOrNull?.properties.firstOrNull);
      normalMapping = normalLayer.children.where((c) => c.name == 'MappingInformationType').firstOrNull?.properties.firstOrNull?.toString() ?? '';
      normalRef = normalLayer.children.where((c) => c.name == 'ReferenceInformationType').firstOrNull?.properties.firstOrNull?.toString() ?? '';
    }

    List<double>? uvs;
    List<int>? uvIndices;
    var uvMapping = '';
    var uvRef = '';
    final uvLayer = node.children.where((c) => c.name == 'LayerElementUV').firstOrNull;
    if (uvLayer != null) {
      uvs = _asDoubleList(uvLayer.children.where((c) => c.name == 'UV').firstOrNull?.properties.firstOrNull);
      uvIndices = _asIntList(uvLayer.children.where((c) => c.name == 'UVIndex').firstOrNull?.properties.firstOrNull);
      uvMapping = uvLayer.children.where((c) => c.name == 'MappingInformationType').firstOrNull?.properties.firstOrNull?.toString() ?? '';
      uvRef = uvLayer.children.where((c) => c.name == 'ReferenceInformationType').firstOrNull?.properties.firstOrNull?.toString() ?? '';
    }

    List<int>? polyMatIndices;
    var matMapping = '';
    final matLayer = node.children.where((c) => c.name == 'LayerElementMaterial').firstOrNull;
    if (matLayer != null) {
      polyMatIndices = _asIntList(matLayer.children.where((c) => c.name == 'Materials').firstOrNull?.properties.firstOrNull);
      matMapping = matLayer.children.where((c) => c.name == 'MappingInformationType').firstOrNull?.properties.firstOrNull?.toString() ?? '';
    }

    return _FbxGeometryData(
      id: id,
      name: name,
      vertices: verts,
      polygonVertexIndex: indices,
      normals: normals,
      normalIndices: normalIndices,
      normalMapping: normalMapping,
      normalRef: normalRef,
      uvs: uvs,
      uvIndices: uvIndices,
      uvMapping: uvMapping,
      uvRef: uvRef,
      polyMaterialIndices: polyMatIndices,
      materialMapping: matMapping,
    );
  }

  static ImportedMaterial _parseMaterialNode(String name, _FbxNode node) {
    final props = _extractProperties70(node);
    final mat = ImportedMaterial(name);
    final diff = props['DiffuseColor'];
    if (diff != null && diff.length >= 3) {
      mat.r = diff[0].clamp(0.0, 1.0);
      mat.g = diff[1].clamp(0.0, 1.0);
      mat.b = diff[2].clamp(0.0, 1.0);
    }
    final opacity = props['Opacity'];
    if (opacity != null && opacity.isNotEmpty) {
      mat.alpha = opacity[0].clamp(0.0, 1.0);
    } else {
      final transp = props['TransparencyFactor'];
      if (transp != null && transp.isNotEmpty) {
        // FBX TransparencyFactor is often 0..1 where 1 means fully opaque or transparent depending on exporter;
        // ignore ambiguous 0/1 unless explicit Opacity or Diffuse alpha is set, or handle common 0 < t < 1.
        if (transp[0] > 0.01 && transp[0] < 0.99) {
          mat.alpha = (1.0 - transp[0]).clamp(0.05, 1.0);
        }
      }
    }
    final rough = props['Roughness'];
    if (rough != null && rough.isNotEmpty) {
      mat.roughness = rough[0].clamp(0.05, 1.0);
    }
    final metal = props['Metallic'];
    if (metal != null && metal.isNotEmpty) {
      mat.metallic = metal[0].clamp(0.0, 1.0);
    }
    return mat;
  }

  static Uint8List _convertAsciiFbx(String text) {
    var unitScale = 1.0;
    var upAxis = 1;
    final usMatch = RegExp(r'P:\s*"UnitScaleFactor"[^,]*,[^,]*,[^,]*,[^,]*,\s*([-\d.eE+]+)').firstMatch(text);
    if (usMatch != null) {
      unitScale = double.tryParse(usMatch.group(1)!) ?? 1.0;
    }
    final uaMatch = RegExp(r'P:\s*"UpAxis"[^,]*,[^,]*,[^,]*,[^,]*,\s*([-\d]+)').firstMatch(text);
    if (uaMatch != null) {
      upAxis = int.tryParse(uaMatch.group(1)!) ?? 1;
    }

    final geometries = <int, _FbxGeometryData>{};
    final models = <int, _FbxModelData>{};
    final materials = <int, ImportedMaterial>{};

    final geomHeaderRe = RegExp(r'Geometry:\s*(\d+)\s*,\s*"([^"]*)"\s*,\s*"Mesh"\s*\{');
    for (final m in geomHeaderRe.allMatches(text)) {
      final id = int.parse(m.group(1)!);
      final name = _cleanFbxObjectName(m.group(2)!, fallback: 'FBX_Geom_$id');
      final block = _extractBracedBlock(text, m.end - 1);
      final vertM = RegExp(r'Vertices:\s*\*?\d*\s*\{\s*a:\s*([-\d.,eE+\s]+)\}').firstMatch(block);
      final idxM = RegExp(r'PolygonVertexIndex:\s*\*?\d*\s*\{\s*a:\s*([-\d,\s]+)\}').firstMatch(block);
      if (vertM == null || idxM == null) continue;
      final verts = vertM
          .group(1)!
          .split(',')
          .map((s) => double.tryParse(s.trim()))
          .whereType<double>()
          .toList();
      final indices = idxM
          .group(1)!
          .split(',')
          .map((s) => int.tryParse(s.trim()))
          .whereType<int>()
          .toList();
      if (verts.length >= 9 && indices.length >= 3) {
        geometries[id] = _FbxGeometryData(
          id: id,
          name: name,
          vertices: verts,
          polygonVertexIndex: indices,
        );
      }
    }

    final modelHeaderRe = RegExp(r'Model:\s*(\d+)\s*,\s*"([^"]*)"\s*,\s*"([^"]*)"\s*\{');
    for (final m in modelHeaderRe.allMatches(text)) {
      final id = int.parse(m.group(1)!);
      final name = _cleanFbxObjectName(m.group(2)!, fallback: 'FBX_Model_$id');
      final block = _extractBracedBlock(text, m.end - 1);
      final t = _extractAsciiVec3(block, 'Lcl Translation') ?? const [0.0, 0.0, 0.0];
      final r = _extractAsciiVec3(block, 'Lcl Rotation') ?? const [0.0, 0.0, 0.0];
      final s = _extractAsciiVec3(block, 'Lcl Scaling') ?? const [1.0, 1.0, 1.0];
      models[id] = _FbxModelData(
        id: id,
        name: name,
        localMatrix: _composeTrsMatrix(t, r, s),
      );
    }

    final matHeaderRe = RegExp(r'Material:\s*(\d+)\s*,\s*"([^"]*)"\s*,\s*"[^"]*"\s*\{');
    for (final m in matHeaderRe.allMatches(text)) {
      final id = int.parse(m.group(1)!);
      final name = _cleanFbxObjectName(m.group(2)!, fallback: 'FBX_Mat_$id');
      final block = _extractBracedBlock(text, m.end - 1);
      final mat = ImportedMaterial(name);
      final diff = _extractAsciiVec3(block, 'DiffuseColor');
      if (diff != null) {
        mat.r = diff[0].clamp(0.0, 1.0);
        mat.g = diff[1].clamp(0.0, 1.0);
        mat.b = diff[2].clamp(0.0, 1.0);
      }
      materials[id] = mat;
    }

    final modelToParent = <int, int>{};
    final modelToGeom = <int, List<int>>{};
    final modelToMaterials = <int, List<int>>{};
    final connRe = RegExp(r'C:\s*"O[OP]"\s*,\s*(\d+)\s*,\s*(\d+)');
    for (final m in connRe.allMatches(text)) {
      final src = int.parse(m.group(1)!);
      final dst = int.parse(m.group(2)!);
      if (geometries.containsKey(src) && models.containsKey(dst)) {
        modelToGeom.putIfAbsent(dst, () => <int>[]).add(src);
      } else if (materials.containsKey(src) && models.containsKey(dst)) {
        modelToMaterials.putIfAbsent(dst, () => <int>[]).add(src);
      } else if (models.containsKey(src) && models.containsKey(dst)) {
        modelToParent[src] = dst;
      }
    }

    // Fallback for minimal ASCII FBX with bare Vertices/PolygonVertexIndex blocks.
    if (geometries.isEmpty) {
      final vertMatches = RegExp(r'Vertices:\s*\*?\d*\s*\{\s*a:\s*([-\d.,eE+\s]+)\}')
          .allMatches(text)
          .toList();
      final idxMatches = RegExp(r'PolygonVertexIndex:\s*\*?\d*\s*\{\s*a:\s*([-\d,\s]+)\}')
          .allMatches(text)
          .toList();
      final count = math.min(vertMatches.length, idxMatches.length);
      for (var i = 0; i < count; i++) {
        final verts = vertMatches[i]
            .group(1)!
            .split(',')
            .map((s) => double.tryParse(s.trim()))
            .whereType<double>()
            .toList();
        final indices = idxMatches[i]
            .group(1)!
            .split(',')
            .map((s) => int.tryParse(s.trim()))
            .whereType<int>()
            .toList();
        if (verts.length >= 9 && indices.length >= 3) {
          geometries[i + 1] = _FbxGeometryData(
            id: i + 1,
            name: 'FBX_Mesh_${i + 1}',
            vertices: verts,
            polygonVertexIndex: indices,
          );
        }
      }
    }

    if (geometries.isEmpty) {
      throw const FormatException(
        'FBX faylida o‘qiladigan geometriya topilmadi.',
      );
    }

    return _emitFbxGlb(
      geometries: geometries,
      models: models,
      materials: materials,
      modelToParent: modelToParent,
      modelToGeom: modelToGeom,
      modelToMaterials: modelToMaterials,
      unitScale: unitScale,
      upAxis: upAxis,
    );
  }

  static Uint8List _emitFbxGlb({
    required Map<int, _FbxGeometryData> geometries,
    required Map<int, _FbxModelData> models,
    required Map<int, ImportedMaterial> materials,
    required Map<int, int> modelToParent,
    required Map<int, List<int>> modelToGeom,
    required Map<int, List<int>> modelToMaterials,
    required double unitScale,
    required int upAxis,
  }) {
    final primsByMat = <String, MeshPrimitiveBuilder>{};
    final matDefsByName = <String, ImportedMaterial>{};
    for (final mat in materials.values) {
      matDefsByName[mat.name] = mat;
    }

    Float64List worldMatrix(int modelId) {
      final chain = <Float64List>[];
      var cur = modelId;
      final visited = <int>{};
      while (models.containsKey(cur) && visited.add(cur)) {
        chain.add(models[cur]!.localMatrix);
        final parent = modelToParent[cur];
        if (parent == null || parent == 0) break;
        cur = parent;
      }
      var acc = _identityMatrix();
      for (var i = chain.length - 1; i >= 0; i--) {
        acc = _mulMatrix(acc, chain[i]);
      }
      return acc;
    }

    // Standard FBX UnitScaleFactor=1.0 corresponds to cm (0.01 m). If authored directly in meters
    // with small bounds <= 8 units and unitScale==1, preserve 1:1 scale; otherwise scale to meters.
    var maxExtent = 0.0;
    for (final g in geometries.values) {
      for (final v in g.vertices) {
        final av = v.abs();
        if (av > maxExtent) maxExtent = av;
      }
    }
    final meterScale = (unitScale == 1.0 && maxExtent <= 8.0)
        ? 1.0
        : (unitScale > 0 ? unitScale * 0.01 : 0.01);

    void appendGeometry(
      _FbxGeometryData geom,
      Float64List xform,
      List<ImportedMaterial> modelMats,
    ) {
      final vTotal = geom.vertices.length ~/ 3;
      if (vTotal <= 0) return;

      final polyVertPositions = <int>[]; // vertex index per polygon-vertex slot
      final polySlotIndices = <int>[]; // index into polygonVertexIndex
      var polyIndex = 0;

      for (var slot = 0; slot < geom.polygonVertexIndex.length; slot++) {
        final raw = geom.polygonVertexIndex[slot];
        final isEnd = raw < 0;
        final vIdx = isEnd ? (-raw - 1) : raw;
        if (vIdx >= 0 && vIdx < vTotal) {
          polyVertPositions.add(vIdx);
          polySlotIndices.add(slot);
        }
        if (isEnd) {
          if (polyVertPositions.length >= 3) {
            final matIdx = _resolvePolyMaterialIndex(geom, polyIndex);
            final mat = matIdx >= 0 && matIdx < modelMats.length
                ? modelMats[matIdx]
                : (modelMats.isNotEmpty ? modelMats.first : null);
            final matName = mat?.name ?? 'FBX_Surface';
            if (mat != null) matDefsByName.putIfAbsent(matName, () => mat);
            final prim = primsByMat.putIfAbsent(
              matName,
              () => MeshPrimitiveBuilder(matName),
            );

            for (var i = 1; i < polyVertPositions.length - 1; i++) {
              final p0 = _transformPoint(xform, geom.vertices, polyVertPositions[0], meterScale, upAxis);
              final p1 = _transformPoint(xform, geom.vertices, polyVertPositions[i], meterScale, upAxis);
              final p2 = _transformPoint(xform, geom.vertices, polyVertPositions[i + 1], meterScale, upAxis);

              final n0 = _resolveNormal(geom, polySlotIndices[0], polyVertPositions[0], xform, upAxis);
              final n1 = _resolveNormal(geom, polySlotIndices[i], polyVertPositions[i], xform, upAxis);
              final n2 = _resolveNormal(geom, polySlotIndices[i + 1], polyVertPositions[i + 1], xform, upAxis);

              final uv0 = _resolveUv(geom, polySlotIndices[0], polyVertPositions[0]);
              final uv1 = _resolveUv(geom, polySlotIndices[i], polyVertPositions[i]);
              final uv2 = _resolveUv(geom, polySlotIndices[i + 1], polyVertPositions[i + 1]);

              prim.addTriangle(
                p0.$1,
                p0.$2,
                p0.$3,
                p1.$1,
                p1.$2,
                p1.$3,
                p2.$1,
                p2.$2,
                p2.$3,
                nax: n0?.$1,
                nay: n0?.$2,
                naz: n0?.$3,
                nbx: n1?.$1,
                nby: n1?.$2,
                nbz: n1?.$3,
                ncx: n2?.$1,
                ncy: n2?.$2,
                ncz: n2?.$3,
                ua: uv0.$1,
                va: uv0.$2,
                ub: uv1.$1,
                vb: uv1.$2,
                uc: uv2.$1,
                vc: uv2.$2,
              );
            }
          }
          polyVertPositions.clear();
          polySlotIndices.clear();
          polyIndex++;
        }
      }
    }

    final emittedGeomIds = <int>{};
    for (final entry in modelToGeom.entries) {
      final mId = entry.key;
      final xform = worldMatrix(mId);
      final modelMats = <ImportedMaterial>[
        for (final matId in modelToMaterials[mId] ?? const <int>[])
          if (materials.containsKey(matId)) materials[matId]!,
      ];
      for (final gId in entry.value) {
        final geom = geometries[gId];
        if (geom == null) continue;
        emittedGeomIds.add(gId);
        appendGeometry(geom, xform, modelMats);
      }
    }

    // Fallback: emit any geometries without Model connections directly.
    for (final geom in geometries.values) {
      if (emittedGeomIds.contains(geom.id)) continue;
      appendGeometry(geom, _identityMatrix(), const <ImportedMaterial>[]);
    }

    final validPrims = primsByMat.values.where((p) => p.vertexCount >= 3).toList();
    if (validPrims.isEmpty) {
      throw const FormatException('FBX faylida 3D uchburchaklar topilmadi.');
    }
    return GlbPacker.buildMultiPrimitiveGlb(validPrims, matDefsByName);
  }

  static int _resolvePolyMaterialIndex(_FbxGeometryData geom, int polyIdx) {
    final list = geom.polyMaterialIndices;
    if (list == null || list.isEmpty) return 0;
    if (geom.materialMapping == 'AllSame') return list[0];
    if (polyIdx >= 0 && polyIdx < list.length) return list[polyIdx];
    return 0;
  }

  static (double, double, double) _transformPoint(
    Float64List m,
    List<double> verts,
    int vIdx,
    double scale,
    int upAxis,
  ) {
    final x = verts[vIdx * 3];
    final y = verts[vIdx * 3 + 1];
    final z = verts[vIdx * 3 + 2];
    final tx = (m[0] * x + m[4] * y + m[8] * z + m[12]) * scale;
    final ty = (m[1] * x + m[5] * y + m[9] * z + m[13]) * scale;
    final tz = (m[2] * x + m[6] * y + m[10] * z + m[14]) * scale;
    if (upAxis == 2) {
      return (tx, tz, -ty);
    }
    return (tx, ty, tz);
  }

  static (double, double, double)? _resolveNormal(
    _FbxGeometryData geom,
    int polySlot,
    int vertIdx,
    Float64List m,
    int upAxis,
  ) {
    final normals = geom.normals;
    if (normals == null || normals.length < 3) return null;
    int idx;
    if (geom.normalMapping == 'ByVertice') {
      idx = vertIdx;
    } else if (geom.normalMapping == 'ByPolygonVertex') {
      if (geom.normalRef == 'IndexToDirect' &&
          geom.normalIndices != null &&
          polySlot < geom.normalIndices!.length) {
        idx = geom.normalIndices![polySlot];
      } else {
        idx = polySlot;
      }
    } else {
      return null;
    }
    if (idx < 0 || idx * 3 + 2 >= normals.length) return null;
    final nx = normals[idx * 3];
    final ny = normals[idx * 3 + 1];
    final nz = normals[idx * 3 + 2];
    final tx = m[0] * nx + m[4] * ny + m[8] * nz;
    final ty = m[1] * nx + m[5] * ny + m[9] * nz;
    final tz = m[2] * nx + m[6] * ny + m[10] * nz;
    final ax = tx;
    final ay = upAxis == 2 ? tz : ty;
    final az = upAxis == 2 ? -ty : tz;
    final len = math.sqrt(ax * ax + ay * ay + az * az);
    if (!len.isFinite || len < 1e-8) return null;
    return (ax / len, ay / len, az / len);
  }

  static (double, double) _resolveUv(
    _FbxGeometryData geom,
    int polySlot,
    int vertIdx,
  ) {
    final uvs = geom.uvs;
    if (uvs == null || uvs.length < 2) return (0.0, 0.0);
    int idx;
    if (geom.uvMapping == 'ByVertice') {
      idx = vertIdx;
    } else if (geom.uvMapping == 'ByPolygonVertex') {
      if (geom.uvRef == 'IndexToDirect' &&
          geom.uvIndices != null &&
          polySlot < geom.uvIndices!.length) {
        idx = geom.uvIndices![polySlot];
      } else {
        idx = polySlot;
      }
    } else {
      return (0.0, 0.0);
    }
    if (idx < 0 || idx * 2 + 1 >= uvs.length) return (0.0, 0.0);
    return (uvs[idx * 2], 1.0 - uvs[idx * 2 + 1]);
  }

  static Map<String, List<double>> _extractProperties70(_FbxNode node) {
    final out = <String, List<double>>{};
    final p70 = node.children.where((c) => c.name == 'Properties70').firstOrNull;
    if (p70 == null) return out;
    for (final p in p70.children) {
      if (p.name != 'P' || p.properties.length < 5) continue;
      final key = p.properties[0].toString();
      final nums = <double>[];
      for (var i = 4; i < p.properties.length; i++) {
        final val = _asDouble(p.properties[i]);
        if (val != null) nums.add(val);
      }
      if (nums.isNotEmpty) out[key] = nums;
    }
    return out;
  }

  static String _cleanFbxObjectName(String raw, {required String fallback}) {
    final cleaned = raw.replaceAll('\x00', '::').split('::').where((s) => s.trim().isNotEmpty).lastOrNull;
    if (cleaned == null) return fallback;
    final trimmed = cleaned.trim();
    if (trimmed == 'Geometry' || trimmed == 'Model' || trimmed == 'Material' || trimmed.isEmpty) {
      return fallback;
    }
    return trimmed;
  }

  static String _extractBracedBlock(String text, int openBraceIndex) {
    if (openBraceIndex < 0 || openBraceIndex >= text.length || text[openBraceIndex] != '{') {
      return '';
    }
    var depth = 0;
    for (var i = openBraceIndex; i < text.length; i++) {
      final ch = text.codeUnitAt(i);
      if (ch == 123) {
        depth++;
      } else if (ch == 125) {
        depth--;
        if (depth == 0) {
          return text.substring(openBraceIndex, i + 1);
        }
      }
    }
    return text.substring(openBraceIndex);
  }

  static List<double>? _extractAsciiVec3(String block, String propName) {
    final m = RegExp(
      'P:\\s*"${RegExp.escape(propName)}"[^,]*,[^,]*,[^,]*,[^,]*,\\s*([-\\d.eE+]+)\\s*,\\s*([-\\d.eE+]+)\\s*,\\s*([-\\d.eE+]+)',
    ).firstMatch(block);
    if (m == null) return null;
    final x = double.tryParse(m.group(1)!);
    final y = double.tryParse(m.group(2)!);
    final z = double.tryParse(m.group(3)!);
    if (x == null || y == null || z == null) return null;
    return [x, y, z];
  }

  static Float64List _identityMatrix() => Float64List.fromList([
        1, 0, 0, 0,
        0, 1, 0, 0,
        0, 0, 1, 0,
        0, 0, 0, 1,
      ]);

  static Float64List _composeTrsMatrix(
    List<double> t,
    List<double> rDeg,
    List<double> s,
  ) {
    final tx = t.isNotEmpty ? t[0] : 0.0;
    final ty = t.length > 1 ? t[1] : 0.0;
    final tz = t.length > 2 ? t[2] : 0.0;
    final rx = (rDeg.isNotEmpty ? rDeg[0] : 0.0) * math.pi / 180.0;
    final ry = (rDeg.length > 1 ? rDeg[1] : 0.0) * math.pi / 180.0;
    final rz = (rDeg.length > 2 ? rDeg[2] : 0.0) * math.pi / 180.0;
    final sx = s.isNotEmpty ? s[0] : 1.0;
    final sy = s.length > 1 ? s[1] : 1.0;
    final sz = s.length > 2 ? s[2] : 1.0;

    final cx = math.cos(rx), sinx = math.sin(rx);
    final cy = math.cos(ry), siny = math.sin(ry);
    final cz = math.cos(rz), sinz = math.sin(rz);

    // R = Rz * Ry * Rx (column-major)
    final r00 = cy * cz;
    final r10 = cy * sinz;
    final r20 = -siny;

    final r01 = cz * sinx * siny - cx * sinz;
    final r11 = cx * cz + sinx * siny * sinz;
    final r21 = cy * sinx;

    final r02 = cx * cz * siny + sinx * sinz;
    final r12 = -cz * sinx + cx * siny * sinz;
    final r22 = cx * cy;

    return Float64List.fromList([
      r00 * sx, r10 * sx, r20 * sx, 0,
      r01 * sy, r11 * sy, r21 * sy, 0,
      r02 * sz, r12 * sz, r22 * sz, 0,
      tx, ty, tz, 1,
    ]);
  }

  static Float64List _mulMatrix(Float64List a, Float64List b) {
    final out = Float64List(16);
    for (var c = 0; c < 4; c++) {
      for (var r = 0; r < 4; r++) {
        out[c * 4 + r] = a[r] * b[c * 4] +
            a[4 + r] * b[c * 4 + 1] +
            a[8 + r] * b[c * 4 + 2] +
            a[12 + r] * b[c * 4 + 3];
      }
    }
    return out;
  }

  static int? _asInt(Object? v) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    return null;
  }

  static double? _asDouble(Object? v) {
    if (v is num) return v.toDouble();
    return null;
  }

  static List<double>? _asDoubleList(Object? v) {
    if (v is List<double>) return v;
    if (v is List<num>) return v.map((e) => e.toDouble()).toList(growable: false);
    return null;
  }

  static List<int>? _asIntList(Object? v) {
    if (v is List<int>) return v;
    if (v is List<num>) return v.map((e) => e.toInt()).toList(growable: false);
    return null;
  }
}

class _FbxGeometryData {
  _FbxGeometryData({
    required this.id,
    required this.name,
    required this.vertices,
    required this.polygonVertexIndex,
    this.normals,
    this.normalIndices,
    this.normalMapping = '',
    this.normalRef = '',
    this.uvs,
    this.uvIndices,
    this.uvMapping = '',
    this.uvRef = '',
    this.polyMaterialIndices,
    this.materialMapping = '',
  });

  final int id;
  final String name;
  final List<double> vertices;
  final List<int> polygonVertexIndex;
  final List<double>? normals;
  final List<int>? normalIndices;
  final String normalMapping;
  final String normalRef;
  final List<double>? uvs;
  final List<int>? uvIndices;
  final String uvMapping;
  final String uvRef;
  final List<int>? polyMaterialIndices;
  final String materialMapping;
}

class _FbxModelData {
  _FbxModelData({
    required this.id,
    required this.name,
    required this.localMatrix,
  });

  final int id;
  final String name;
  final Float64List localMatrix;
}

class _FbxNode {
  _FbxNode(this.name, this.properties, this.children);
  final String name;
  final List<Object?> properties;
  final List<_FbxNode> children;
}

class _BinaryFbxReader {
  _BinaryFbxReader(this.bytes, this.bd, {required this.is64Bit});

  final Uint8List bytes;
  final ByteData bd;
  final bool is64Bit;
  int offset = 27;

  int _readUintPtr() {
    if (is64Bit) {
      final v = bd.getUint64(offset, Endian.little);
      offset += 8;
      return v;
    }
    final v = bd.getUint32(offset, Endian.little);
    offset += 4;
    return v;
  }

  _FbxNode? readNode() {
    final headerSize = is64Bit ? 25 : 13;
    if (offset + headerSize > bytes.length) return null;

    final endOffset = _readUintPtr();
    final numProperties = _readUintPtr();
    final propertyListLen = _readUintPtr();
    final nameLen = bd.getUint8(offset++);

    if (endOffset == 0) {
      return null;
    }
    if (endOffset > bytes.length || offset + nameLen + propertyListLen > endOffset) {
      throw const FormatException('Binary FBX tuguni noto‘g‘ri.');
    }

    final name = utf8.decode(bytes.sublist(offset, offset + nameLen), allowMalformed: true);
    offset += nameLen;

    final propEnd = offset + propertyListLen;
    final props = <Object?>[];
    for (var i = 0; i < numProperties && offset < propEnd; i++) {
      props.add(_readProperty());
    }
    offset = propEnd;

    final children = <_FbxNode>[];
    if (offset < endOffset) {
      while (offset < endOffset) {
        final child = readNode();
        if (child == null) break;
        children.add(child);
      }
      offset = endOffset;
    }
    return _FbxNode(name, props, children);
  }

  Object? _readProperty() {
    final type = String.fromCharCode(bd.getUint8(offset++));
    switch (type) {
      case 'Y':
        final v = bd.getInt16(offset, Endian.little);
        offset += 2;
        return v;
      case 'C':
        return bd.getUint8(offset++) != 0;
      case 'I':
        final v = bd.getInt32(offset, Endian.little);
        offset += 4;
        return v;
      case 'F':
        final v = bd.getFloat32(offset, Endian.little);
        offset += 4;
        return v;
      case 'D':
        final v = bd.getFloat64(offset, Endian.little);
        offset += 8;
        return v;
      case 'L':
        final v = bd.getInt64(offset, Endian.little);
        offset += 8;
        return v;
      case 'S':
        final len = bd.getUint32(offset, Endian.little);
        offset += 4;
        final s = utf8.decode(bytes.sublist(offset, offset + len), allowMalformed: true);
        offset += len;
        return s;
      case 'R':
        final len = bd.getUint32(offset, Endian.little);
        offset += 4;
        final raw = Uint8List.sublistView(bytes, offset, offset + len);
        offset += len;
        return raw;
      case 'f':
      case 'd':
      case 'l':
      case 'i':
      case 'b':
      case 'c':
        final arrayLen = bd.getUint32(offset, Endian.little);
        final encoding = bd.getUint32(offset + 4, Endian.little);
        final compLen = bd.getUint32(offset + 8, Endian.little);
        offset += 12;
        final slice = Uint8List.sublistView(bytes, offset, offset + compLen);
        offset += compLen;
        final raw = encoding == 1
            ? Uint8List.fromList(const ZLibDecoder().decodeBytes(slice))
            : slice;
        return _decodeArray(type, arrayLen, raw);
      default:
        throw FormatException('Noma’lum FBX xususiyat turi: $type');
    }
  }

  Object _decodeArray(String type, int count, Uint8List raw) {
    final abd = ByteData.sublistView(raw);
    switch (type) {
      case 'd':
        final out = Float64List(math.min(count, raw.length ~/ 8));
        for (var i = 0; i < out.length; i++) {
          out[i] = abd.getFloat64(i * 8, Endian.little);
        }
        return out;
      case 'f':
        final out = Float64List(math.min(count, raw.length ~/ 4));
        for (var i = 0; i < out.length; i++) {
          out[i] = abd.getFloat32(i * 4, Endian.little);
        }
        return out;
      case 'i':
        final out = Int32List(math.min(count, raw.length ~/ 4));
        for (var i = 0; i < out.length; i++) {
          out[i] = abd.getInt32(i * 4, Endian.little);
        }
        return out;
      case 'l':
        final out = Int64List(math.min(count, raw.length ~/ 8));
        for (var i = 0; i < out.length; i++) {
          out[i] = abd.getInt64(i * 8, Endian.little);
        }
        return out;
      default:
        return raw;
    }
  }
}
