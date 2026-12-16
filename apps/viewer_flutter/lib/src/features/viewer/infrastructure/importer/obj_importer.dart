import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'glb_packer.dart';
import 'model_import_types.dart';

class ObjImporter {
  static Uint8List convertToGlb(
    String objText, {
    Map<String, Uint8List> companionFiles = const <String, Uint8List>{},
    String baseDir = '',
  }) {
    final pos = <double>[];
    final norm = <double>[];
    final uv = <double>[];
    final mtlDefs = <String, ImportedMaterial>{};
    final groups = <String, MeshPrimitiveBuilder>{};
    final resolver = CompanionResolver(companionFiles, baseDir: baseDir);
    final loadedMtls = <String>{};
    var currentMat = 'default';

    void attachTexture(ImportedMaterial mat, String rawTexPath, {required bool isNormal}) {
      final texPath = _extractMtlTexturePath(rawTexPath);
      if (texPath == null) return;
      final texBytes = resolver.resolve(texPath);
      if (texBytes == null || texBytes.isEmpty) return;
      final mime = guessImageMime(texPath, texBytes);
      if (isNormal) {
        mat.normalTexture ??= texBytes;
        mat.normalMime ??= mime;
      } else {
        mat.baseColorTexture ??= texBytes;
        mat.baseColorMime ??= mime;
      }
    }

    void parseMtl(String mtlText) {
      String? active;
      for (final raw in const LineSplitter().convert(mtlText)) {
        final line = raw.trim();
        if (line.isEmpty || line.startsWith('#')) continue;
        final parts = line.split(RegExp(r'\s+'));
        final key = parts[0].toLowerCase();
        if (key == 'newmtl' && parts.length >= 2) {
          active = line.substring(parts[0].length).trim();
          mtlDefs.putIfAbsent(active, () => ImportedMaterial(active!));
        } else if (active != null) {
          final m = mtlDefs[active]!;
          if (key == 'kd' && parts.length >= 4) {
            m.r = (double.tryParse(parts[1]) ?? m.r).clamp(0.0, 1.0);
            m.g = (double.tryParse(parts[2]) ?? m.g).clamp(0.0, 1.0);
            m.b = (double.tryParse(parts[3]) ?? m.b).clamp(0.0, 1.0);
          } else if (key == 'd' && parts.length >= 2) {
            m.alpha = (double.tryParse(parts[1]) ?? 1.0).clamp(0.0, 1.0);
          } else if (key == 'tr' && parts.length >= 2) {
            m.alpha = (1.0 - (double.tryParse(parts[1]) ?? 0.0)).clamp(0.0, 1.0);
          } else if (key == 'pr' && parts.length >= 2) {
            m.roughness = (double.tryParse(parts[1]) ?? m.roughness).clamp(0.05, 1.0);
          } else if (key == 'pm' && parts.length >= 2) {
            m.metallic = (double.tryParse(parts[1]) ?? m.metallic).clamp(0.0, 1.0);
          } else if (key == 'ns' && parts.length >= 2) {
            final ns = (double.tryParse(parts[1]) ?? 32.0).clamp(0.0, 1000.0);
            m.roughness = (1.0 - math.sqrt(ns / 1000.0)).clamp(0.12, 0.95);
          } else if (key == 'map_kd') {
            attachTexture(m, line.substring(parts[0].length), isNormal: false);
          } else if (key == 'map_bump' || key == 'bump' || key == 'norm') {
            attachTexture(m, line.substring(parts[0].length), isNormal: true);
          }
        }
      }
    }

    for (final raw in const LineSplitter().convert(objText)) {
      final line = raw.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      final parts = line.split(RegExp(r'\s+'));
      switch (parts[0]) {
        case 'v':
          if (parts.length >= 4) {
            pos.add(double.tryParse(parts[1]) ?? 0.0);
            pos.add(double.tryParse(parts[2]) ?? 0.0);
            pos.add(double.tryParse(parts[3]) ?? 0.0);
          }
        case 'vn':
          if (parts.length >= 4) {
            norm.add(double.tryParse(parts[1]) ?? 0.0);
            norm.add(double.tryParse(parts[2]) ?? 1.0);
            norm.add(double.tryParse(parts[3]) ?? 0.0);
          }
        case 'vt':
          if (parts.length >= 3) {
            uv.add(double.tryParse(parts[1]) ?? 0.0);
            uv.add(1.0 - (double.tryParse(parts[2]) ?? 0.0));
          }
        case 'mtllib':
          if (parts.length >= 2) {
            final arg = line.substring(parts[0].length).trim();
            final direct = resolver.resolve(arg);
            if (direct != null) {
              if (loadedMtls.add(arg.toLowerCase())) {
                parseMtl(utf8.decode(direct, allowMalformed: true));
              }
            } else {
              for (final token in parts.skip(1)) {
                final bytes = resolver.resolve(token);
                if (bytes != null && loadedMtls.add(token.toLowerCase())) {
                  parseMtl(utf8.decode(bytes, allowMalformed: true));
                }
              }
            }
          }
        case 'usemtl':
          if (parts.length >= 2) {
            currentMat = line.substring(parts[0].length).trim();
          }
        case 'f':
          if (parts.length < 4) break;
          final prim = groups.putIfAbsent(
            currentMat,
            () => MeshPrimitiveBuilder(currentMat),
          );
          final faceVerts = <_ObjFaceVertex>[];
          final posCount = pos.length ~/ 3;
          final uvCount = uv.length ~/ 2;
          final normCount = norm.length ~/ 3;
          for (var i = 1; i < parts.length; i++) {
            final segs = parts[i].split('/');
            final vi = _resolveObjIndex(int.tryParse(segs[0]) ?? 0, posCount);
            if (vi < 0) continue;
            final ti = segs.length > 1 && segs[1].isNotEmpty
                ? _resolveObjIndex(int.tryParse(segs[1]) ?? 0, uvCount)
                : -1;
            final ni = segs.length > 2 && segs[2].isNotEmpty
                ? _resolveObjIndex(int.tryParse(segs[2]) ?? 0, normCount)
                : -1;
            faceVerts.add(_ObjFaceVertex(vi, ti, ni));
          }
          if (faceVerts.length < 3) break;
          for (var i = 1; i < faceVerts.length - 1; i++) {
            final a = faceVerts[0];
            final b = faceVerts[i];
            final c = faceVerts[i + 1];
            final ax = pos[a.v * 3], ay = pos[a.v * 3 + 1], az = pos[a.v * 3 + 2];
            final bx = pos[b.v * 3], by = pos[b.v * 3 + 1], bz = pos[b.v * 3 + 2];
            final cx = pos[c.v * 3], cy = pos[c.v * 3 + 1], cz = pos[c.v * 3 + 2];
            final fn = computeFaceNormal(ax, ay, az, bx, by, bz, cx, cy, cz);
            void emit(_ObjFaceVertex fv, double x, double y, double z) {
              final nx = fv.n >= 0 ? norm[fv.n * 3] : fn.$1;
              final ny = fv.n >= 0 ? norm[fv.n * 3 + 1] : fn.$2;
              final nz = fv.n >= 0 ? norm[fv.n * 3 + 2] : fn.$3;
              final u = fv.t >= 0 ? uv[fv.t * 2] : 0.0;
              final v = fv.t >= 0 ? uv[fv.t * 2 + 1] : 0.0;
              prim.addVertex(x, y, z, nx, ny, nz, u, v);
            }

            emit(a, ax, ay, az);
            emit(b, bx, by, bz);
            emit(c, cx, cy, cz);
          }
      }
    }

    final validPrims = groups.values.where((p) => p.vertexCount >= 3).toList();
    if (validPrims.isEmpty) {
      throw const FormatException('OBJ faylida 3D geometriya topilmadi.');
    }
    return GlbPacker.buildMultiPrimitiveGlb(validPrims, mtlDefs);
  }

  static String? _extractMtlTexturePath(String rawArgs) {
    final trimmed = rawArgs.trim();
    if (trimmed.isEmpty) return null;
    final tokens = trimmed.split(RegExp(r'\s+'));
    var i = 0;
    while (i < tokens.length) {
      final t = tokens[i];
      if (t == '-s' || t == '-o' || t == '-t') {
        i++;
        while (i < tokens.length && num.tryParse(tokens[i]) != null) {
          i++;
        }
        continue;
      }
      if (t == '-bm' ||
          t == '-mm' ||
          t == '-imfchan' ||
          t == '-texres' ||
          t == '-boost') {
        i += 2;
        if (t == '-mm' && i < tokens.length && num.tryParse(tokens[i]) != null) {
          i++;
        }
        continue;
      }
      if (t.startsWith('-') && i + 1 < tokens.length) {
        i += 2;
        continue;
      }
      return tokens.sublist(i).join(' ');
    }
    return null;
  }

  static int _resolveObjIndex(int raw, int count) {
    if (raw == 0 || count == 0) return -1;
    final idx = raw > 0 ? raw - 1 : count + raw;
    return idx >= 0 && idx < count ? idx : -1;
  }
}

class _ObjFaceVertex {
  const _ObjFaceVertex(this.v, this.t, this.n);
  final int v;
  final int t;
  final int n;
}
