import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';

/// Supported 3D model import formats converted to self-contained GLB 2.0.
class LumenModelImporter {
  static const supportedExtensions = <String>[
    'glb',
    'gltf',
    'obj',
    'stl',
    'ply',
    'zip',
    'fbx',
  ];

  static final extensionPattern = RegExp(
    r'\.(glb|gltf|obj|stl|ply|zip|fbx)$',
    caseSensitive: false,
  );

  static bool isSupportedFilename(String filename) =>
      extensionPattern.hasMatch(filename.trim());

  static String stripExtension(String filename) =>
      filename.replaceFirst(extensionPattern, '').trim();

  /// Converts a supported 3D file into a validated, self-contained GLB 2.0 buffer.
  static Uint8List convertToGlb({
    required String filename,
    required Uint8List bytes,
    Map<String, Uint8List> companionFiles = const <String, Uint8List>{},
  }) {
    final lower = filename.trim().toLowerCase();
    if (lower.endsWith('.glb')) {
      validateGlb(bytes);
      return bytes;
    }
    if (lower.endsWith('.zip')) {
      return _convertZip(bytes);
    }
    if (lower.endsWith('.gltf')) {
      return _convertGltf(utf8.decode(bytes, allowMalformed: true), companionFiles);
    }
    if (lower.endsWith('.obj')) {
      return _convertObj(utf8.decode(bytes, allowMalformed: true), companionFiles);
    }
    if (lower.endsWith('.stl')) {
      return _convertStl(bytes);
    }
    if (lower.endsWith('.ply')) {
      return _convertPly(bytes);
    }
    if (lower.endsWith('.fbx')) {
      return _convertFbx(bytes);
    }
    throw const FormatException(
      'Qo‘llab-quvvatlanadigan formatlar: GLB, glTF, OBJ, STL, PLY yoki ZIP.',
    );
  }

  /// Validates a GLB 2.0 header and chunk layout.
  static void validateGlb(Uint8List bytes) {
    if (bytes.length < 20) {
      throw const FormatException('GLB fayli to‘liq emas.');
    }
    final data = ByteData.sublistView(bytes);
    final jsonLength = data.getUint32(12, Endian.little);
    if (data.getUint32(0, Endian.little) != 0x46546c67 ||
        data.getUint32(4, Endian.little) != 2 ||
        data.getUint32(8, Endian.little) != bytes.length ||
        data.getUint32(16, Endian.little) != 0x4e4f534a ||
        jsonLength == 0 ||
        jsonLength % 4 != 0 ||
        jsonLength > bytes.length - 20) {
      throw const FormatException('GLB fayli yaroqsiz yoki to‘liq emas.');
    }
  }

  static Uint8List _convertZip(Uint8List zipBytes) {
    final Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(zipBytes);
    } catch (_) {
      throw const FormatException('ZIP arxivini ochib bo‘lmadi.');
    }
    final files = <String, Uint8List>{};
    for (final entry in archive.files) {
      if (!entry.isFile) continue;
      final normalized = entry.name.replaceAll('\\', '/');
      if (normalized.startsWith('__MACOSX/') || normalized.contains('/._')) {
        continue;
      }
      final content = entry.content;
      final data = content is Uint8List
          ? content
          : Uint8List.fromList(List<int>.from(content as List));
      files[normalized] = data;
      final base = normalized.split('/').last.toLowerCase();
      files.putIfAbsent(base, () => data);
    }
    // Prefer GLB > glTF > OBJ > STL > PLY > FBX.
    for (final ext in const ['.glb', '.gltf', '.obj', '.stl', '.ply', '.fbx']) {
      for (final entry in files.entries) {
        if (entry.key.toLowerCase().endsWith(ext) && entry.key.contains('/') ||
            entry.key.toLowerCase().endsWith(ext)) {
          return convertToGlb(
            filename: entry.key,
            bytes: entry.value,
            companionFiles: files,
          );
        }
      }
    }
    throw const FormatException(
      'ZIP ichida 3D model topilmadi (GLB, glTF, OBJ, STL yoki PLY).',
    );
  }

  static Uint8List _convertGltf(
    String jsonText,
    Map<String, Uint8List> companions,
  ) {
    final dynamic decoded;
    try {
      decoded = jsonDecode(jsonText);
    } catch (_) {
      throw const FormatException('glTF JSON fayli yaroqsiz.');
    }
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('glTF tuzilmasi noto‘g‘ri.');
    }
    final root = Map<String, dynamic>.from(decoded);
    final binBuilder = BytesBuilder(copy: false);
    final bufferOffsets = <int>[];

    Uint8List? resolveUri(String uri) {
      if (uri.startsWith('data:')) {
        final comma = uri.indexOf(',');
        if (comma < 0) return null;
        return base64Decode(uri.substring(comma + 1));
      }
      final clean = Uri.decodeFull(uri).replaceAll('\\', '/');
      final base = clean.split('/').last.toLowerCase();
      return companions[clean] ?? companions[base];
    }

    int appendChunk(Uint8List chunk) {
      final pad = (4 - (binBuilder.length % 4)) % 4;
      for (var i = 0; i < pad; i++) {
        binBuilder.addByte(0);
      }
      final offset = binBuilder.length;
      binBuilder.add(chunk);
      return offset;
    }

    final rawBuffers = (root['buffers'] as List?) ?? const <dynamic>[];
    for (final item in rawBuffers) {
      if (item is! Map) continue;
      final uri = item['uri'] as String?;
      if (uri == null || uri.isEmpty) {
        bufferOffsets.add(0);
        continue;
      }
      final bytes = resolveUri(uri);
      if (bytes == null) {
        throw FormatException(
          'glTF tashqi fayli topilmadi: $uri. Barcha fayllarni bitta ZIP qilib yuklang.',
        );
      }
      bufferOffsets.add(appendChunk(bytes));
    }

    final bufferViews = <Map<String, dynamic>>[];
    final rawViews = (root['bufferViews'] as List?) ?? const <dynamic>[];
    for (final item in rawViews) {
      if (item is! Map) continue;
      final view = Map<String, dynamic>.from(item);
      final bufIdx = (view['buffer'] as num?)?.toInt() ?? 0;
      final baseOffset =
          bufIdx >= 0 && bufIdx < bufferOffsets.length ? bufferOffsets[bufIdx] : 0;
      view['buffer'] = 0;
      view['byteOffset'] = ((view['byteOffset'] as num?)?.toInt() ?? 0) + baseOffset;
      bufferViews.add(view);
    }

    // Inline external or data-URI images into the single binary buffer.
    final rawImages = (root['images'] as List?) ?? const <dynamic>[];
    if (rawImages.isNotEmpty) {
      final images = <Map<String, dynamic>>[];
      for (final item in rawImages) {
        if (item is! Map) continue;
        final img = Map<String, dynamic>.from(item);
        final uri = img['uri'] as String?;
        if (uri != null && uri.isNotEmpty) {
          final bytes = resolveUri(uri);
          if (bytes != null) {
            final offset = appendChunk(bytes);
            final viewIndex = bufferViews.length;
            bufferViews.add(<String, dynamic>{
              'buffer': 0,
              'byteOffset': offset,
              'byteLength': bytes.length,
            });
            img.remove('uri');
            img['bufferView'] = viewIndex;
            img['mimeType'] ??= _guessMime(uri);
          }
        }
        images.add(img);
      }
      root['images'] = images;
    }

    final binBytes = binBuilder.toBytes();
    root['bufferViews'] = bufferViews;
    root['buffers'] = <Map<String, dynamic>>[
      <String, dynamic>{'byteLength': binBytes.length},
    ];
    return _packGlb(root, binBytes);
  }

  static String _guessMime(String uri) {
    final lower = uri.toLowerCase();
    if (lower.startsWith('data:image/png') || lower.endsWith('.png')) {
      return 'image/png';
    }
    if (lower.startsWith('data:image/webp') || lower.endsWith('.webp')) {
      return 'image/webp';
    }
    return 'image/jpeg';
  }

  static Uint8List _convertObj(
    String objText,
    Map<String, Uint8List> companions,
  ) {
    final pos = <double>[];
    final norm = <double>[];
    final uv = <double>[];
    final mtlDefs = <String, _ObjMaterial>{};
    final groups = <String, _MeshPrimitiveBuilder>{};
    var currentMat = 'default';

    void parseMtl(String mtlText) {
      String? active;
      for (final raw in const LineSplitter().convert(mtlText)) {
        final line = raw.trim();
        if (line.isEmpty || line.startsWith('#')) continue;
        final parts = line.split(RegExp(r'\s+'));
        final key = parts[0].toLowerCase();
        if (key == 'newmtl' && parts.length >= 2) {
          active = line.substring(parts[0].length).trim();
          mtlDefs.putIfAbsent(active, () => _ObjMaterial(active!));
        } else if (active != null) {
          final m = mtlDefs[active]!;
          if (key == 'kd' && parts.length >= 4) {
            m.r = double.tryParse(parts[1]) ?? m.r;
            m.g = double.tryParse(parts[2]) ?? m.g;
            m.b = double.tryParse(parts[3]) ?? m.b;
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
            final mtlName = line.substring(parts[0].length).trim().replaceAll('\\', '/');
            final bytes = companions[mtlName] ?? companions[mtlName.split('/').last.toLowerCase()];
            if (bytes != null) {
              parseMtl(utf8.decode(bytes, allowMalformed: true));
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
            () => _MeshPrimitiveBuilder(currentMat),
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
          // Fan triangulation for triangles, quads, and arbitrary polygons.
          for (var i = 1; i < faceVerts.length - 1; i++) {
            final a = faceVerts[0];
            final b = faceVerts[i];
            final c = faceVerts[i + 1];
            final ax = pos[a.v * 3], ay = pos[a.v * 3 + 1], az = pos[a.v * 3 + 2];
            final bx = pos[b.v * 3], by = pos[b.v * 3 + 1], bz = pos[b.v * 3 + 2];
            final cx = pos[c.v * 3], cy = pos[c.v * 3 + 1], cz = pos[c.v * 3 + 2];
            final fn = _faceNormal(ax, ay, az, bx, by, bz, cx, cy, cz);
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
    return _buildMultiPrimitiveGlb(validPrims, mtlDefs);
  }

  static int _resolveObjIndex(int raw, int count) {
    if (raw == 0 || count == 0) return -1;
    final idx = raw > 0 ? raw - 1 : count + raw;
    return idx >= 0 && idx < count ? idx : -1;
  }

  static Uint8List _convertStl(Uint8List bytes) {
    if (bytes.length < 84) {
      throw const FormatException('STL fayli to‘liq emas.');
    }
    final data = ByteData.sublistView(bytes);
    final triCount = data.getUint32(80, Endian.little);
    final expectedBinarySize = 84 + triCount * 50;
    final prim = _MeshPrimitiveBuilder('STL_Surface');

    if (triCount > 0 && expectedBinarySize == bytes.length) {
      // Binary STL
      var offset = 84;
      for (var i = 0; i < triCount; i++) {
        final ax = data.getFloat32(offset + 12, Endian.little);
        final ay = data.getFloat32(offset + 16, Endian.little);
        final az = data.getFloat32(offset + 20, Endian.little);
        final bx = data.getFloat32(offset + 24, Endian.little);
        final by = data.getFloat32(offset + 28, Endian.little);
        final bz = data.getFloat32(offset + 32, Endian.little);
        final cx = data.getFloat32(offset + 36, Endian.little);
        final cy = data.getFloat32(offset + 40, Endian.little);
        final cz = data.getFloat32(offset + 44, Endian.little);
        final fn = _faceNormal(ax, ay, az, bx, by, bz, cx, cy, cz);
        // Convert Z-up CAD STL into Y-up glTF (x, z, -y).
        prim.addVertex(ax, az, -ay, fn.$1, fn.$3, -fn.$2, 0, 0);
        prim.addVertex(bx, bz, -by, fn.$1, fn.$3, -fn.$2, 0, 0);
        prim.addVertex(cx, cz, -cy, fn.$1, fn.$3, -fn.$2, 0, 0);
        offset += 50;
      }
    } else {
      // ASCII STL
      final text = utf8.decode(bytes, allowMalformed: true);
      final tri = <double>[];
      for (final raw in const LineSplitter().convert(text)) {
        final line = raw.trim();
        if (!line.startsWith('vertex')) continue;
        final parts = line.split(RegExp(r'\s+'));
        if (parts.length < 4) continue;
        tri.add(double.tryParse(parts[1]) ?? 0.0);
        tri.add(double.tryParse(parts[2]) ?? 0.0);
        tri.add(double.tryParse(parts[3]) ?? 0.0);
        if (tri.length == 9) {
          final fn = _faceNormal(
            tri[0], tri[1], tri[2],
            tri[3], tri[4], tri[5],
            tri[6], tri[7], tri[8],
          );
          prim.addVertex(tri[0], tri[2], -tri[1], fn.$1, fn.$3, -fn.$2, 0, 0);
          prim.addVertex(tri[3], tri[5], -tri[4], fn.$1, fn.$3, -fn.$2, 0, 0);
          prim.addVertex(tri[6], tri[8], -tri[7], fn.$1, fn.$3, -fn.$2, 0, 0);
          tri.clear();
        }
      }
    }

    if (prim.vertexCount < 3) {
      throw const FormatException('STL faylida 3D uchburchaklar topilmadi.');
    }
    return _buildMultiPrimitiveGlb([prim], const <String, _ObjMaterial>{});
  }

  static Uint8List _convertPly(Uint8List bytes) {
    final textPreview = latin1.decode(
      bytes.sublist(0, math.min(bytes.length, 4096)),
      allowInvalid: true,
    );
    final endMarker = textPreview.indexOf('end_header');
    if (endMarker < 0) {
      throw const FormatException('PLY fayl sarlavhasi noto‘g‘ri.');
    }
    final headerEnd = textPreview.indexOf('\n', endMarker);
    if (headerEnd < 0) {
      throw const FormatException('PLY fayli to‘liq emas.');
    }
    final header = textPreview.substring(0, headerEnd);
    var isAscii = false;
    var isBinaryLe = false;
    var vertexCount = 0;
    var faceCount = 0;
    var inVertex = false;
    final vertexProps = <(String, String)>[];

    for (final raw in const LineSplitter().convert(header)) {
      final parts = raw.trim().split(RegExp(r'\s+'));
      if (parts.isEmpty) continue;
      if (parts[0] == 'format' && parts.length >= 2) {
        isAscii = parts[1] == 'ascii';
        isBinaryLe = parts[1] == 'binary_little_endian';
      } else if (parts[0] == 'element' && parts.length >= 3) {
        inVertex = parts[1] == 'vertex';
        if (parts[1] == 'vertex') vertexCount = int.tryParse(parts[2]) ?? 0;
        if (parts[1] == 'face') faceCount = int.tryParse(parts[2]) ?? 0;
      } else if (parts[0] == 'property' && inVertex && parts.length >= 3) {
        vertexProps.add((parts[1], parts[2]));
      }
    }
    if (!isAscii && !isBinaryLe) {
      throw const FormatException('Faqat ASCII yoki Binary Little-Endian PLY qo‘llab-quvvatlanadi.');
    }
    if (vertexCount <= 0 || faceCount <= 0) {
      throw const FormatException('PLY faylida yuzalar (faces) topilmadi.');
    }

    final xs = Float64List(vertexCount);
    final ys = Float64List(vertexCount);
    final zs = Float64List(vertexCount);
    final prim = _MeshPrimitiveBuilder('PLY_Surface');

    if (isAscii) {
      final body = utf8.decode(bytes.sublist(headerEnd + 1), allowMalformed: true);
      final lines = const LineSplitter().convert(body);
      var lineIdx = 0;
      final xIdx = vertexProps.indexWhere((p) => p.$2 == 'x');
      final yIdx = vertexProps.indexWhere((p) => p.$2 == 'y');
      final zIdx = vertexProps.indexWhere((p) => p.$2 == 'z');
      for (var i = 0; i < vertexCount && lineIdx < lines.length; i++, lineIdx++) {
        final parts = lines[lineIdx].trim().split(RegExp(r'\s+'));
        if (parts.length <= math.max(xIdx, math.max(yIdx, zIdx))) continue;
        xs[i] = double.tryParse(parts[xIdx]) ?? 0.0;
        ys[i] = double.tryParse(parts[yIdx]) ?? 0.0;
        zs[i] = double.tryParse(parts[zIdx]) ?? 0.0;
      }
      for (var i = 0; i < faceCount && lineIdx < lines.length; i++, lineIdx++) {
        final parts = lines[lineIdx].trim().split(RegExp(r'\s+'));
        if (parts.length < 4) continue;
        final n = int.tryParse(parts[0]) ?? 0;
        if (n < 3 || parts.length < n + 1) continue;
        final a = int.tryParse(parts[1]) ?? 0;
        for (var j = 1; j < n - 1; j++) {
          final b = int.tryParse(parts[1 + j]) ?? 0;
          final c = int.tryParse(parts[2 + j]) ?? 0;
          if (a >= vertexCount || b >= vertexCount || c >= vertexCount) continue;
          final fn = _faceNormal(xs[a], ys[a], zs[a], xs[b], ys[b], zs[b], xs[c], ys[c], zs[c]);
          prim.addVertex(xs[a], ys[a], zs[a], fn.$1, fn.$2, fn.$3, 0, 0);
          prim.addVertex(xs[b], ys[b], zs[b], fn.$1, fn.$2, fn.$3, 0, 0);
          prim.addVertex(xs[c], ys[c], zs[c], fn.$1, fn.$2, fn.$3, 0, 0);
        }
      }
    } else {
      final bd = ByteData.sublistView(bytes);
      var off = headerEnd + 1;
      for (var i = 0; i < vertexCount; i++) {
        for (final (type, name) in vertexProps) {
          final (val, size) = _readPlyNumber(bd, off, type);
          off += size;
          if (name == 'x') xs[i] = val;
          if (name == 'y') ys[i] = val;
          if (name == 'z') zs[i] = val;
        }
      }
      for (var i = 0; i < faceCount && off < bytes.length; i++) {
        final n = bd.getUint8(off++);
        if (n < 3 || off + n * 4 > bytes.length) break;
        final a = bd.getInt32(off, Endian.little);
        for (var j = 1; j < n - 1; j++) {
          final b = bd.getInt32(off + j * 4, Endian.little);
          final c = bd.getInt32(off + (j + 1) * 4, Endian.little);
          if (a < 0 || b < 0 || c < 0 || a >= vertexCount || b >= vertexCount || c >= vertexCount) continue;
          final fn = _faceNormal(xs[a], ys[a], zs[a], xs[b], ys[b], zs[b], xs[c], ys[c], zs[c]);
          prim.addVertex(xs[a], ys[a], zs[a], fn.$1, fn.$2, fn.$3, 0, 0);
          prim.addVertex(xs[b], ys[b], zs[b], fn.$1, fn.$2, fn.$3, 0, 0);
          prim.addVertex(xs[c], ys[c], zs[c], fn.$1, fn.$2, fn.$3, 0, 0);
        }
        off += n * 4;
      }
    }

    if (prim.vertexCount < 3) {
      throw const FormatException('PLY faylidan uchburchaklar o‘qilmadi.');
    }
    return _buildMultiPrimitiveGlb([prim], const <String, _ObjMaterial>{});
  }

  static (double, int) _readPlyNumber(ByteData bd, int off, String type) {
    return switch (type) {
      'float' || 'float32' => (bd.getFloat32(off, Endian.little), 4),
      'double' || 'float64' => (bd.getFloat64(off, Endian.little), 8),
      'uchar' || 'uint8' => (bd.getUint8(off).toDouble(), 1),
      'char' || 'int8' => (bd.getInt8(off).toDouble(), 1),
      'ushort' || 'uint16' => (bd.getUint16(off, Endian.little).toDouble(), 2),
      'short' || 'int16' => (bd.getInt16(off, Endian.little).toDouble(), 2),
      'uint' || 'uint32' => (bd.getUint32(off, Endian.little).toDouble(), 4),
      _ => (bd.getInt32(off, Endian.little).toDouble(), 4),
    };
  }

  /// Parses ASCII FBX meshes; gives a clear message for proprietary Binary FBX.
  static Uint8List _convertFbx(Uint8List bytes) {
    final header = latin1.decode(
      bytes.sublist(0, math.min(bytes.length, 32)),
      allowInvalid: true,
    );
    if (header.startsWith('Kaydara FBX Binary')) {
      throw const FormatException(
        'Binary FBX yopiq format. Blender/Revit/3ds Max’dan GLB, glTF yoki OBJ (yoki ZIP) qilib eksport qiling.',
      );
    }
    final text = utf8.decode(bytes, allowMalformed: true);
    final vertMatches = RegExp(r'Vertices:\s*\*?\d*\s*\{\s*a:\s*([-\d.,eE\s]+)\}')
        .allMatches(text)
        .toList();
    final idxMatches =
        RegExp(r'PolygonVertexIndex:\s*\*?\d*\s*\{\s*a:\s*([-\d,\s]+)\}')
            .allMatches(text)
            .toList();
    if (vertMatches.isEmpty || idxMatches.isEmpty) {
      throw const FormatException(
        'FBX faylida o‘qiladigan geometriya topilmadi. GLB, glTF yoki OBJ formatidan foydalaning.',
      );
    }
    final prim = _MeshPrimitiveBuilder('FBX_Surface');
    final count = math.min(vertMatches.length, idxMatches.length);
    for (var m = 0; m < count; m++) {
      final rawVerts = vertMatches[m]
          .group(1)!
          .split(',')
          .map((s) => double.tryParse(s.trim()))
          .whereType<double>()
          .toList();
      final rawIdx = idxMatches[m]
          .group(1)!
          .split(',')
          .map((s) => int.tryParse(s.trim()))
          .whereType<int>()
          .toList();
      final vTotal = rawVerts.length ~/ 3;
      final poly = <int>[];
      for (final raw in rawIdx) {
        final isEnd = raw < 0;
        final idx = isEnd ? (-raw - 1) : raw;
        if (idx >= 0 && idx < vTotal) poly.add(idx);
        if (isEnd) {
          for (var i = 1; i < poly.length - 1; i++) {
            final a = poly[0], b = poly[i], c = poly[i + 1];
            final ax = rawVerts[a * 3], ay = rawVerts[a * 3 + 1], az = rawVerts[a * 3 + 2];
            final bx = rawVerts[b * 3], by = rawVerts[b * 3 + 1], bz = rawVerts[b * 3 + 2];
            final cx = rawVerts[c * 3], cy = rawVerts[c * 3 + 1], cz = rawVerts[c * 3 + 2];
            final fn = _faceNormal(ax, ay, az, bx, by, bz, cx, cy, cz);
            prim.addVertex(ax, ay, az, fn.$1, fn.$2, fn.$3, 0, 0);
            prim.addVertex(bx, by, bz, fn.$1, fn.$2, fn.$3, 0, 0);
            prim.addVertex(cx, cy, cz, fn.$1, fn.$2, fn.$3, 0, 0);
          }
          poly.clear();
        }
      }
    }
    if (prim.vertexCount < 3) {
      throw const FormatException('ASCII FBX faylida uchburchaklar topilmadi.');
    }
    return _buildMultiPrimitiveGlb([prim], const <String, _ObjMaterial>{});
  }

  static (double, double, double) _faceNormal(
    double ax, double ay, double az,
    double bx, double by, double bz,
    double cx, double cy, double cz,
  ) {
    final ux = bx - ax, uy = by - ay, uz = bz - az;
    final vx = cx - ax, vy = cy - ay, vz = cz - az;
    final nx = uy * vz - uz * vy;
    final ny = uz * vx - ux * vz;
    final nz = ux * vy - uy * vx;
    final len = math.sqrt(nx * nx + ny * ny + nz * nz);
    if (len < 1e-8) return (0.0, 1.0, 0.0);
    return (nx / len, ny / len, nz / len);
  }

  static Uint8List _buildMultiPrimitiveGlb(
    List<_MeshPrimitiveBuilder> primitives,
    Map<String, _ObjMaterial> mtlDefs,
  ) {
    final bin = BytesBuilder(copy: false);
    final bufferViews = <Map<String, dynamic>>[];
    final accessors = <Map<String, dynamic>>[];
    final materials = <Map<String, dynamic>>[];
    final gltfPrims = <Map<String, dynamic>>[];

    int pushBufferView(Uint8List data, int target) {
      final pad = (4 - (bin.length % 4)) % 4;
      for (var i = 0; i < pad; i++) {
        bin.addByte(0);
      }
      final offset = bin.length;
      bin.add(data);
      final idx = bufferViews.length;
      bufferViews.add(<String, dynamic>{
        'buffer': 0,
        'byteOffset': offset,
        'byteLength': data.length,
        'target': target,
      });
      return idx;
    }

    for (final p in primitives) {
      final matIndex = materials.length;
      final mtl = mtlDefs[p.materialName];
      materials.add(<String, dynamic>{
        'name': p.materialName,
        'doubleSided': true,
        'pbrMetallicRoughness': <String, dynamic>{
          'baseColorFactor': <double>[
            mtl?.r ?? 0.72,
            mtl?.g ?? 0.72,
            mtl?.b ?? 0.70,
            mtl?.alpha ?? 1.0,
          ],
          'metallicFactor': mtl?.metallic ?? 0.0,
          'roughnessFactor': mtl?.roughness ?? 0.78,
        },
        if ((mtl?.alpha ?? 1.0) < 0.99) 'alphaMode': 'BLEND',
      });

      final posBytes = Float32List.fromList(p.positions).buffer.asUint8List();
      final normBytes = Float32List.fromList(p.normals).buffer.asUint8List();
      final uvBytes = Float32List.fromList(p.uvs).buffer.asUint8List();

      final posView = pushBufferView(posBytes, 34962);
      final normView = pushBufferView(normBytes, 34962);
      final uvView = pushBufferView(uvBytes, 34962);

      final posAcc = accessors.length;
      accessors.add(<String, dynamic>{
        'bufferView': posView,
        'componentType': 5126,
        'count': p.vertexCount,
        'type': 'VEC3',
        'min': <double>[p.minX, p.minY, p.minZ],
        'max': <double>[p.maxX, p.maxY, p.maxZ],
      });
      final normAcc = accessors.length;
      accessors.add(<String, dynamic>{
        'bufferView': normView,
        'componentType': 5126,
        'count': p.vertexCount,
        'type': 'VEC3',
      });
      final uvAcc = accessors.length;
      accessors.add(<String, dynamic>{
        'bufferView': uvView,
        'componentType': 5126,
        'count': p.vertexCount,
        'type': 'VEC2',
      });

      gltfPrims.add(<String, dynamic>{
        'attributes': <String, int>{
          'POSITION': posAcc,
          'NORMAL': normAcc,
          'TEXCOORD_0': uvAcc,
        },
        'material': matIndex,
      });
    }

    final binBytes = bin.toBytes();
    final root = <String, dynamic>{
      'asset': const <String, String>{
        'version': '2.0',
        'generator': 'LumenModelImporter',
      },
      'scene': 0,
      'scenes': const <Map<String, dynamic>>[
        <String, dynamic>{'nodes': <int>[0]},
      ],
      'nodes': const <Map<String, dynamic>>[
        <String, dynamic>{'name': 'ImportedModel', 'mesh': 0},
      ],
      'meshes': <Map<String, dynamic>>[
        <String, dynamic>{'name': 'ImportedMesh', 'primitives': gltfPrims},
      ],
      'materials': materials,
      'accessors': accessors,
      'bufferViews': bufferViews,
      'buffers': <Map<String, dynamic>>[
        <String, dynamic>{'byteLength': binBytes.length},
      ],
    };
    return _packGlb(root, binBytes);
  }

  static Uint8List _packGlb(Map<String, dynamic> root, Uint8List binBytes) {
    final jsonRaw = utf8.encode(jsonEncode(root));
    final jsonPad = (4 - (jsonRaw.length % 4)) % 4;
    final jsonLen = jsonRaw.length + jsonPad;
    final binPad = (4 - (binBytes.length % 4)) % 4;
    final binLen = binBytes.length + binPad;
    final totalLen = 12 + 8 + jsonLen + (binLen > 0 ? 8 + binLen : 0);

    final out = Uint8List(totalLen);
    final bd = ByteData.sublistView(out);
    bd.setUint32(0, 0x46546c67, Endian.little); // 'glTF'
    bd.setUint32(4, 2, Endian.little);
    bd.setUint32(8, totalLen, Endian.little);

    bd.setUint32(12, jsonLen, Endian.little);
    bd.setUint32(16, 0x4e4f534a, Endian.little); // 'JSON'
    out.setRange(20, 20 + jsonRaw.length, jsonRaw);
    for (var i = 0; i < jsonPad; i++) {
      out[20 + jsonRaw.length + i] = 0x20;
    }

    if (binLen > 0) {
      final binHeader = 20 + jsonLen;
      bd.setUint32(binHeader, binLen, Endian.little);
      bd.setUint32(binHeader + 4, 0x004e4942, Endian.little); // 'BIN\0'
      out.setRange(binHeader + 8, binHeader + 8 + binBytes.length, binBytes);
    }
    return out;
  }
}

class _ObjMaterial {
  _ObjMaterial(this.name);
  final String name;
  double r = 0.72;
  double g = 0.72;
  double b = 0.70;
  double alpha = 1.0;
  double roughness = 0.78;
  double metallic = 0.0;
}

class _ObjFaceVertex {
  const _ObjFaceVertex(this.v, this.t, this.n);
  final int v;
  final int t;
  final int n;
}

class _MeshPrimitiveBuilder {
  _MeshPrimitiveBuilder(this.materialName);
  final String materialName;
  final positions = <double>[];
  final normals = <double>[];
  final uvs = <double>[];
  double minX = double.infinity, minY = double.infinity, minZ = double.infinity;
  double maxX = double.negativeInfinity, maxY = double.negativeInfinity, maxZ = double.negativeInfinity;

  int get vertexCount => positions.length ~/ 3;

  void addVertex(
    double x, double y, double z,
    double nx, double ny, double nz,
    double u, double v,
  ) {
    positions..add(x)..add(y)..add(z);
    normals..add(nx)..add(ny)..add(nz);
    uvs..add(u)..add(v);
    if (x < minX) minX = x; if (x > maxX) maxX = x;
    if (y < minY) minY = y; if (y > maxY) maxY = y;
    if (z < minZ) minZ = z; if (z > maxZ) maxZ = z;
  }
}
