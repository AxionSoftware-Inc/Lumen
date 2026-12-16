import 'dart:math' as math;
import 'dart:typed_data';

import 'glb_packer.dart';
import 'model_import_types.dart';

class DaeImporter {
  static Uint8List convertToGlb(
    String xmlText, {
    Map<String, Uint8List> companionFiles = const <String, Uint8List>{},
    String baseDir = '',
  }) {
    if (!xmlText.contains('<COLLADA') && !xmlText.contains('<collada')) {
      throw const FormatException('DAE (Collada) fayli noto‘g‘ri.');
    }

    var meterScale = 1.0;
    final unitMatch = RegExp(r'<unit\b[^>]*\bmeter="([^"]+)"').firstMatch(xmlText);
    if (unitMatch != null) {
      meterScale = double.tryParse(unitMatch.group(1)!) ?? 1.0;
    }
    var upAxis = 'Y_UP';
    final upMatch = RegExp(r'<up_axis>\s*([^<\s]+)\s*</up_axis>').firstMatch(xmlText);
    if (upMatch != null) {
      upAxis = upMatch.group(1)!.trim().toUpperCase();
    }

    final effectMats = <String, ImportedMaterial>{};
    for (final m in RegExp(r'<effect\b[^>]*\bid="([^"]+)"[^>]*>([\s\S]*?)</effect>')
        .allMatches(xmlText)) {
      final id = m.group(1)!;
      final body = m.group(2)!;
      final mat = ImportedMaterial(id);
      final diffMatch = RegExp(r'<diffuse>[\s\S]*?<color[^>]*>([^<]+)</color>').firstMatch(body);
      if (diffMatch != null) {
        final nums = _parseDoubles(diffMatch.group(1)!);
        if (nums.length >= 3) {
          mat.r = nums[0].clamp(0.0, 1.0);
          mat.g = nums[1].clamp(0.0, 1.0);
          mat.b = nums[2].clamp(0.0, 1.0);
          if (nums.length >= 4) mat.alpha = nums[3].clamp(0.0, 1.0);
        }
      }
      effectMats[id] = mat;
    }

    final materialDefs = <String, ImportedMaterial>{};
    for (final m in RegExp(r'<material\b[^>]*\bid="([^"]+)"([^>]*)>([\s\S]*?)</material>')
        .allMatches(xmlText)) {
      final id = m.group(1)!;
      final nameAttr = _attr(m.group(2)!, 'name');
      final body = m.group(3)!;
      final effMatch = RegExp(r'<instance_effect\b[^>]*\burl="#([^"]+)"').firstMatch(body);
      final src = effMatch != null ? effectMats[effMatch.group(1)!] : null;
      final mat = ImportedMaterial(
        nameAttr ?? id,
        r: src?.r ?? 0.72,
        g: src?.g ?? 0.72,
        b: src?.b ?? 0.70,
        alpha: src?.alpha ?? 1.0,
      );
      materialDefs[id] = mat;
      materialDefs[mat.name] = mat;
    }

    final geometries = <String, _DaeGeometry>{};
    for (final gMatch in RegExp(r'<geometry\b[^>]*\bid="([^"]+)"[^>]*>([\s\S]*?)</geometry>')
        .allMatches(xmlText)) {
      final geomId = gMatch.group(1)!;
      final body = gMatch.group(2)!;
      final sources = <String, List<double>>{};
      for (final sMatch in RegExp(r'<source\b[^>]*\bid="([^"]+)"[^>]*>([\s\S]*?)</source>')
          .allMatches(body)) {
        final fMatch = RegExp(r'<float_array\b[^>]*>([\s\S]*?)</float_array>')
            .firstMatch(sMatch.group(2)!);
        if (fMatch != null) {
          sources[sMatch.group(1)!] = _parseDoubles(fMatch.group(1)!);
        }
      }

      final verticesAlias = <String, String>{};
      for (final vMatch in RegExp(r'<vertices\b[^>]*\bid="([^"]+)"[^>]*>([\s\S]*?)</vertices>')
          .allMatches(body)) {
        final vId = vMatch.group(1)!;
        final posIn = RegExp(r'<input\b[^>]*\bsemantic="POSITION"[^>]*\bsource="#([^"]+)"')
            .firstMatch(vMatch.group(2)!);
        if (posIn != null) verticesAlias[vId] = posIn.group(1)!;
      }

      final batches = <_DaeBatch>[];
      void parseBatch(String tag, String block, String? matRef) {
        final inputs = <_DaeInput>[];
        var maxOffset = 0;
        for (final inM in RegExp(r'<input\b([^>]+)/?>').allMatches(block)) {
          final attrs = inM.group(1)!;
          final sem = (_attr(attrs, 'semantic') ?? '').toUpperCase();
          final srcRaw = (_attr(attrs, 'source') ?? '').replaceFirst('#', '');
          final off = int.tryParse(_attr(attrs, 'offset') ?? '0') ?? 0;
          if (off > maxOffset) maxOffset = off;
          final resolved = sem == 'VERTEX' ? (verticesAlias[srcRaw] ?? srcRaw) : srcRaw;
          inputs.add(_DaeInput(sem, resolved, off));
        }
        final stride = maxOffset + 1;
        final posIn = inputs.where((i) => i.semantic == 'VERTEX' || i.semantic == 'POSITION').firstOrNull;
        final normIn = inputs.where((i) => i.semantic == 'NORMAL').firstOrNull;
        final uvIn = inputs.where((i) => i.semantic == 'TEXCOORD').firstOrNull;
        if (posIn == null) return;
        final posData = sources[posIn.source];
        if (posData == null || posData.length < 9) return;
        final normData = normIn != null ? sources[normIn.source] : null;
        final uvData = uvIn != null ? sources[uvIn.source] : null;

        final vcountM = RegExp(r'<vcount>([\s\S]*?)</vcount>').firstMatch(block);
        final vcounts = vcountM != null ? _parseInts(vcountM.group(1)!) : null;
        final pMatches = RegExp(r'<p>([\s\S]*?)</p>').allMatches(block).toList();
        if (pMatches.isEmpty) return;

        final polys = <List<int>>[];
        if (tag == 'triangles') {
          final ints = _parseInts(pMatches.first.group(1)!);
          final triStride = stride * 3;
          for (var i = 0; i + triStride <= ints.length; i += triStride) {
            polys.add(ints.sublist(i, i + triStride));
          }
        } else if (tag == 'polylist' && vcounts != null) {
          final ints = _parseInts(pMatches.first.group(1)!);
          var cursor = 0;
          for (final vc in vcounts) {
            final need = vc * stride;
            if (cursor + need > ints.length) break;
            if (vc >= 3) polys.add(ints.sublist(cursor, cursor + need));
            cursor += need;
          }
        } else {
          for (final pm in pMatches) {
            final ints = _parseInts(pm.group(1)!);
            if (ints.length >= stride * 3) polys.add(ints);
          }
        }

        if (polys.isNotEmpty) {
          batches.add(
            _DaeBatch(
              materialSymbol: matRef ?? 'DAE_Surface',
              stride: stride,
              posOffset: posIn.offset,
              normOffset: normIn?.offset,
              uvOffset: uvIn?.offset,
              positions: posData,
              normals: normData,
              uvs: uvData,
              polys: polys,
            ),
          );
        }
      }

      for (final tag in const ['triangles', 'polylist', 'polygons']) {
        for (final bM in RegExp('<$tag\\b([^>]*)>([\\s\\S]*?)</$tag>').allMatches(body)) {
          final matSym = _attr(bM.group(1)!, 'material');
          parseBatch(tag, bM.group(2)!, matSym);
        }
      }
      if (batches.isNotEmpty) {
        geometries[geomId] = _DaeGeometry(batches);
      }
    }

    if (geometries.isEmpty) {
      throw const FormatException('DAE faylida 3D geometriya topilmadi.');
    }

    final primsByMat = <String, MeshPrimitiveBuilder>{};
    void emitGeometry(_DaeGeometry geom, Float64List m, Map<String, String> boundMats) {
      for (final b in geom.batches) {
        final targetId = boundMats[b.materialSymbol] ?? b.materialSymbol;
        final matDef = materialDefs[targetId];
        final matKey = matDef?.name ?? targetId;
        final prim = primsByMat.putIfAbsent(matKey, () => MeshPrimitiveBuilder(matKey));
        if (matDef != null) materialDefs[matKey] = matDef;

        (double, double, double) xformPos(int vIdx) {
          final x = b.positions[vIdx * 3];
          final y = b.positions[vIdx * 3 + 1];
          final z = b.positions[vIdx * 3 + 2];
          final tx = (m[0] * x + m[4] * y + m[8] * z + m[12]) * meterScale;
          final ty = (m[1] * x + m[5] * y + m[9] * z + m[13]) * meterScale;
          final tz = (m[2] * x + m[6] * y + m[10] * z + m[14]) * meterScale;
          if (upAxis == 'Z_UP') return (tx, tz, -ty);
          return (tx, ty, tz);
        }

        (double, double, double)? xformNorm(int nIdx) {
          final norms = b.normals;
          if (norms == null || nIdx * 3 + 2 >= norms.length) return null;
          final x = norms[nIdx * 3];
          final y = norms[nIdx * 3 + 1];
          final z = norms[nIdx * 3 + 2];
          final tx = m[0] * x + m[4] * y + m[8] * z;
          final ty = m[1] * x + m[5] * y + m[9] * z;
          final tz = m[2] * x + m[6] * y + m[10] * z;
          final ax = tx;
          final ay = upAxis == 'Z_UP' ? tz : ty;
          final az = upAxis == 'Z_UP' ? -ty : tz;
          final len = math.sqrt(ax * ax + ay * ay + az * az);
          if (!len.isFinite || len < 1e-8) return null;
          return (ax / len, ay / len, az / len);
        }

        (double, double) getUv(int uIdx) {
          final uvs = b.uvs;
          if (uvs == null || uIdx * 2 + 1 >= uvs.length) return (0.0, 0.0);
          return (uvs[uIdx * 2], 1.0 - uvs[uIdx * 2 + 1]);
        }

        final vMax = b.positions.length ~/ 3;
        for (final poly in b.polys) {
          final vCount = poly.length ~/ b.stride;
          if (vCount < 3) continue;
          for (var i = 1; i < vCount - 1; i++) {
            const i0 = 0;
            final i1 = i * b.stride;
            final i2 = (i + 1) * b.stride;
            final p0Idx = poly[i0 + b.posOffset];
            final p1Idx = poly[i1 + b.posOffset];
            final p2Idx = poly[i2 + b.posOffset];
            if (p0Idx < 0 ||
                p1Idx < 0 ||
                p2Idx < 0 ||
                p0Idx >= vMax ||
                p1Idx >= vMax ||
                p2Idx >= vMax) {
              continue;
            }
            final p0 = xformPos(p0Idx);
            final p1 = xformPos(p1Idx);
            final p2 = xformPos(p2Idx);
            final n0 = b.normOffset != null ? xformNorm(poly[i0 + b.normOffset!]) : null;
            final n1 = b.normOffset != null ? xformNorm(poly[i1 + b.normOffset!]) : null;
            final n2 = b.normOffset != null ? xformNorm(poly[i2 + b.normOffset!]) : null;
            final u0 = b.uvOffset != null ? getUv(poly[i0 + b.uvOffset!]) : (0.0, 0.0);
            final u1 = b.uvOffset != null ? getUv(poly[i1 + b.uvOffset!]) : (0.0, 0.0);
            final u2 = b.uvOffset != null ? getUv(poly[i2 + b.uvOffset!]) : (0.0, 0.0);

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
              ua: u0.$1,
              va: u0.$2,
              ub: u1.$1,
              vb: u1.$2,
              uc: u2.$1,
              vc: u2.$2,
            );
          }
        }
      }
    }

    var emittedViaNodes = false;
    final visMatch = RegExp(r'<visual_scene\b[^>]*>([\s\S]*?)</visual_scene>').firstMatch(xmlText);
    if (visMatch != null) {
      final sceneBody = visMatch.group(1)!;
      _walkDaeNodes(sceneBody, _identity(), (nodeContent, worldMat) {
        for (final inst in RegExp(
                r'<instance_geometry\b[^>]*\burl="#([^"]+)"[^>]*(?:/>|>([\s\S]*?)</instance_geometry>)')
            .allMatches(nodeContent)) {
          final gId = inst.group(1)!;
          final geom = geometries[gId];
          if (geom == null) continue;
          final bindings = <String, String>{};
          final inner = inst.group(2) ?? '';
          for (final bm in RegExp(r'<instance_material\b([^>]+)/?>').allMatches(inner)) {
            final attrs = bm.group(1)!;
            final sym = _attr(attrs, 'symbol');
            final tgt = _attr(attrs, 'target')?.replaceFirst('#', '');
            if (sym != null && tgt != null) bindings[sym] = tgt;
          }
          emittedViaNodes = true;
          emitGeometry(geom, worldMat, bindings);
        }
      });
    }

    if (!emittedViaNodes) {
      for (final geom in geometries.values) {
        emitGeometry(geom, _identity(), const <String, String>{});
      }
    }

    final validPrims = primsByMat.values.where((p) => p.vertexCount >= 3).toList();
    if (validPrims.isEmpty) {
      throw const FormatException('DAE faylida uchburchaklar topilmadi.');
    }
    return GlbPacker.buildMultiPrimitiveGlb(validPrims, materialDefs);
  }

  static void _walkDaeNodes(
    String xmlSlice,
    Float64List parentMat,
    void Function(String directNodeBody, Float64List worldMat) visitor,
  ) {
    var cursor = 0;
    while (cursor < xmlSlice.length) {
      final openIdx = xmlSlice.indexOf('<node', cursor);
      if (openIdx < 0) break;
      final tagEnd = xmlSlice.indexOf('>', openIdx);
      if (tagEnd < 0) break;
      if (xmlSlice[tagEnd - 1] == '/') {
        cursor = tagEnd + 1;
        continue;
      }

      // Find matching </node>
      var depth = 1;
      var search = tagEnd + 1;
      var closeIdx = -1;
      while (search < xmlSlice.length) {
        final nextOpen = xmlSlice.indexOf('<node', search);
        final nextClose = xmlSlice.indexOf('</node>', search);
        if (nextClose < 0) break;
        if (nextOpen >= 0 && nextOpen < nextClose) {
          final nextEnd = xmlSlice.indexOf('>', nextOpen);
          if (nextEnd >= 0 && xmlSlice[nextEnd - 1] != '/') {
            depth++;
          }
          search = (nextEnd >= 0 ? nextEnd : nextOpen) + 1;
        } else {
          depth--;
          if (depth == 0) {
            closeIdx = nextClose;
            break;
          }
          search = nextClose + 7;
        }
      }
      if (closeIdx < 0) break;

      final inner = xmlSlice.substring(tagEnd + 1, closeIdx);
      final firstChild = inner.indexOf('<node');
      final directContent = firstChild >= 0 ? inner.substring(0, firstChild) : inner;

      var localMat = _identity();
      final matM = RegExp(r'<matrix[^>]*>([^<]+)</matrix>').firstMatch(directContent);
      if (matM != null) {
        final vals = _parseDoubles(matM.group(1)!);
        if (vals.length == 16) {
          // Collada <matrix> is row-major; convert to column-major.
          localMat = Float64List.fromList([
            vals[0], vals[4], vals[8], vals[12],
            vals[1], vals[5], vals[9], vals[13],
            vals[2], vals[6], vals[10], vals[14],
            vals[3], vals[7], vals[11], vals[15],
          ]);
        }
      } else {
        final trM = RegExp(r'<translate[^>]*>([^<]+)</translate>').firstMatch(directContent);
        if (trM != null) {
          final v = _parseDoubles(trM.group(1)!);
          if (v.length >= 3) {
            localMat[12] = v[0];
            localMat[13] = v[1];
            localMat[14] = v[2];
          }
        }
      }

      final worldMat = _mul(parentMat, localMat);
      visitor(directContent, worldMat);
      if (firstChild >= 0) {
        _walkDaeNodes(inner.substring(firstChild), worldMat, visitor);
      }

      cursor = closeIdx + 7;
    }
  }

  static String? _attr(String attrs, String name) {
    final m = RegExp('$name\\s*=\\s*"([^"]*)"').firstMatch(attrs);
    return m?.group(1);
  }

  static List<double> _parseDoubles(String s) {
    final out = <double>[];
    for (final t in s.trim().split(RegExp(r'\s+'))) {
      if (t.isEmpty) continue;
      final v = double.tryParse(t);
      if (v != null) out.add(v);
    }
    return out;
  }

  static List<int> _parseInts(String s) {
    final out = <int>[];
    for (final t in s.trim().split(RegExp(r'\s+'))) {
      if (t.isEmpty) continue;
      final v = int.tryParse(t);
      if (v != null) out.add(v);
    }
    return out;
  }

  static Float64List _identity() => Float64List.fromList([
        1, 0, 0, 0,
        0, 1, 0, 0,
        0, 0, 1, 0,
        0, 0, 0, 1,
      ]);

  static Float64List _mul(Float64List a, Float64List b) {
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
}

class _DaeInput {
  _DaeInput(this.semantic, this.source, this.offset);
  final String semantic;
  final String source;
  final int offset;
}

class _DaeBatch {
  _DaeBatch({
    required this.materialSymbol,
    required this.stride,
    required this.posOffset,
    required this.normOffset,
    required this.uvOffset,
    required this.positions,
    required this.normals,
    required this.uvs,
    required this.polys,
  });

  final String materialSymbol;
  final int stride;
  final int posOffset;
  final int? normOffset;
  final int? uvOffset;
  final List<double> positions;
  final List<double>? normals;
  final List<double>? uvs;
  final List<List<int>> polys;
}

class _DaeGeometry {
  _DaeGeometry(this.batches);
  final List<_DaeBatch> batches;
}
