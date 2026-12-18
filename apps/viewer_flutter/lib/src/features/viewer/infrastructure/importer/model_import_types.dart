import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

enum ModelImportFormat {
  glb('glb', 'GLB'),
  lumenpkg('lumenpkg', 'Lumen Package'),
  gltf('gltf', 'glTF'),
  obj('obj', 'OBJ'),
  fbx('fbx', 'FBX'),
  stl('stl', 'STL'),
  ply('ply', 'PLY'),
  dae('dae', 'DAE'),
  ifc('ifc', 'IFC'),
  dxf('dxf', 'DXF'),
  zip('zip', 'ZIP');

  const ModelImportFormat(this.extension, this.label);

  final String extension;
  final String label;

  static ModelImportFormat? fromExtension(String ext) {
    final lower = ext.trim().toLowerCase().replaceFirst(RegExp(r'^\.'), '');
    for (final value in values) {
      if (value.extension == lower) return value;
    }
    return null;
  }
}

class ImportedMaterial {
  ImportedMaterial(
    this.name, {
    this.r = 0.72,
    this.g = 0.72,
    this.b = 0.70,
    this.alpha = 1.0,
    this.metallic = 0.0,
    this.roughness = 0.78,
    this.doubleSided = true,
    this.baseColorTexture,
    this.baseColorMime,
    this.normalTexture,
    this.normalMime,
  });

  final String name;
  double r;
  double g;
  double b;
  double alpha;
  double metallic;
  double roughness;
  bool doubleSided;
  Uint8List? baseColorTexture;
  String? baseColorMime;
  Uint8List? normalTexture;
  String? normalMime;
}

class MeshPrimitiveBuilder {
  MeshPrimitiveBuilder(this.materialName);

  final String materialName;
  final positions = <double>[];
  final normals = <double>[];
  final uvs = <double>[];
  final colors = <double>[];
  bool hasColors = false;

  double minX = double.infinity;
  double minY = double.infinity;
  double minZ = double.infinity;
  double maxX = double.negativeInfinity;
  double maxY = double.negativeInfinity;
  double maxZ = double.negativeInfinity;

  int get vertexCount => positions.length ~/ 3;

  void addVertex(
    double x,
    double y,
    double z,
    double nx,
    double ny,
    double nz,
    double u,
    double v, {
    double? cr,
    double? cg,
    double? cb,
    double ca = 1.0,
  }) {
    final sx = x.isFinite ? x : 0.0;
    final sy = y.isFinite ? y : 0.0;
    final sz = z.isFinite ? z : 0.0;

    var snx = nx.isFinite ? nx : 0.0;
    var sny = ny.isFinite ? ny : 1.0;
    var snz = nz.isFinite ? nz : 0.0;
    final nLen = math.sqrt(snx * snx + sny * sny + snz * snz);
    if (nLen < 1e-8) {
      snx = 0.0;
      sny = 1.0;
      snz = 0.0;
    } else {
      snx /= nLen;
      sny /= nLen;
      snz /= nLen;
    }

    final su = u.isFinite ? u : 0.0;
    final sv = v.isFinite ? v : 0.0;

    if (cr != null && cg != null && cb != null && !hasColors) {
      final prevVerts = vertexCount;
      for (var i = 0; i < prevVerts; i++) {
        colors
          ..add(1.0)
          ..add(1.0)
          ..add(1.0)
          ..add(1.0);
      }
      hasColors = true;
    }

    positions
      ..add(sx)
      ..add(sy)
      ..add(sz);
    normals
      ..add(snx)
      ..add(sny)
      ..add(snz);
    uvs
      ..add(su)
      ..add(sv);

    if (hasColors) {
      colors
        ..add((cr ?? 1.0).clamp(0.0, 1.0))
        ..add((cg ?? 1.0).clamp(0.0, 1.0))
        ..add((cb ?? 1.0).clamp(0.0, 1.0))
        ..add(ca.clamp(0.0, 1.0));
    }

    if (sx < minX) minX = sx;
    if (sx > maxX) maxX = sx;
    if (sy < minY) minY = sy;
    if (sy > maxY) maxY = sy;
    if (sz < minZ) minZ = sz;
    if (sz > maxZ) maxZ = sz;
  }

  void addTriangle(
    double ax,
    double ay,
    double az,
    double bx,
    double by,
    double bz,
    double cx,
    double cy,
    double cz, {
    double? nax,
    double? nay,
    double? naz,
    double? nbx,
    double? nby,
    double? nbz,
    double? ncx,
    double? ncy,
    double? ncz,
    double ua = 0.0,
    double va = 0.0,
    double ub = 0.0,
    double vb = 0.0,
    double uc = 0.0,
    double vc = 0.0,
  }) {
    if (!ax.isFinite ||
        !ay.isFinite ||
        !az.isFinite ||
        !bx.isFinite ||
        !by.isFinite ||
        !bz.isFinite ||
        !cx.isFinite ||
        !cy.isFinite ||
        !cz.isFinite) {
      return;
    }
    final fn = computeFaceNormal(ax, ay, az, bx, by, bz, cx, cy, cz);
    addVertex(
      ax,
      ay,
      az,
      nax ?? fn.$1,
      nay ?? fn.$2,
      naz ?? fn.$3,
      ua,
      va,
    );
    addVertex(
      bx,
      by,
      bz,
      nbx ?? fn.$1,
      nby ?? fn.$2,
      nbz ?? fn.$3,
      ub,
      vb,
    );
    addVertex(
      cx,
      cy,
      cz,
      ncx ?? fn.$1,
      ncy ?? fn.$2,
      ncz ?? fn.$3,
      uc,
      vc,
    );
  }
}

(double, double, double) computeFaceNormal(
  double ax,
  double ay,
  double az,
  double bx,
  double by,
  double bz,
  double cx,
  double cy,
  double cz,
) {
  final ux = bx - ax;
  final uy = by - ay;
  final uz = bz - az;
  final vx = cx - ax;
  final vy = cy - ay;
  final vz = cz - az;
  final nx = uy * vz - uz * vy;
  final ny = uz * vx - ux * vz;
  final nz = ux * vy - uy * vx;
  final len = math.sqrt(nx * nx + ny * ny + nz * nz);
  if (!len.isFinite || len < 1e-8) return (0.0, 1.0, 0.0);
  return (nx / len, ny / len, nz / len);
}

String guessImageMime(String uri, [Uint8List? bytes]) {
  if (bytes != null && bytes.length >= 12) {
    if (bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return 'image/png';
    }
    if (bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) {
      return 'image/jpeg';
    }
    if (bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return 'image/webp';
    }
    if (bytes[0] == 0xAB &&
        bytes[1] == 0x4B &&
        bytes[2] == 0x54 &&
        bytes[3] == 0x58 &&
        bytes[4] == 0x20 &&
        bytes[5] == 0x32 &&
        bytes[6] == 0x30 &&
        bytes[7] == 0xBB) {
      return 'image/ktx2';
    }
  }
  final lower = uri.toLowerCase();
  if (lower.startsWith('data:image/png') || lower.endsWith('.png')) {
    return 'image/png';
  }
  if (lower.startsWith('data:image/webp') || lower.endsWith('.webp')) {
    return 'image/webp';
  }
  if (lower.startsWith('data:image/ktx2') || lower.endsWith('.ktx2')) {
    return 'image/ktx2';
  }
  return 'image/jpeg';
}

class CompanionResolver {
  CompanionResolver(
    Map<String, Uint8List> rawCompanions, {
    String baseDir = '',
  })  : _baseDir = normalizeRelativePath(baseDir),
        _exact = <String, Uint8List>{},
        _lower = <String, Uint8List>{},
        _byBasename = <String, Uint8List>{} {
    for (final entry in rawCompanions.entries) {
      final norm = normalizeRelativePath(entry.key);
      if (norm.isEmpty) continue;
      _exact[norm] = entry.value;
      _lower.putIfAbsent(norm.toLowerCase(), () => entry.value);
      final base = norm.split('/').last.toLowerCase();
      _byBasename.putIfAbsent(base, () => entry.value);
    }
  }

  final String _baseDir;
  final Map<String, Uint8List> _exact;
  final Map<String, Uint8List> _lower;
  final Map<String, Uint8List> _byBasename;

  Uint8List? resolve(String rawUri) {
    final trimmed = rawUri.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed.startsWith('data:')) {
      final comma = trimmed.indexOf(',');
      if (comma < 0) return null;
      final payload = trimmed.substring(comma + 1).replaceAll(RegExp(r'\s+'), '');
      try {
        return base64Decode(payload);
      } catch (_) {
        return null;
      }
    }

    String decoded;
    try {
      decoded = Uri.decodeFull(trimmed);
    } catch (_) {
      decoded = trimmed;
    }
    final clean = normalizeRelativePath(decoded);
    if (clean.isEmpty) return null;

    if (_baseDir.isNotEmpty) {
      final joined = normalizeRelativePath('$_baseDir/$clean');
      final hit = _exact[joined] ?? _lower[joined.toLowerCase()];
      if (hit != null) return hit;
    }

    final direct = _exact[clean] ?? _lower[clean.toLowerCase()];
    if (direct != null) return direct;

    final base = clean.split('/').last.toLowerCase();
    return _byBasename[base];
  }

  static String normalizeRelativePath(String path) {
    final replaced = path.replaceAll('\\', '/').trim();
    if (replaced.isEmpty) return '';
    final segments = <String>[];
    for (final part in replaced.split('/')) {
      if (part.isEmpty || part == '.') continue;
      if (part == '..') {
        if (segments.isNotEmpty) segments.removeLast();
        continue;
      }
      segments.add(part);
    }
    return segments.join('/');
  }
}

class ModelFormatSniffer {
  static ModelImportFormat? detect({
    required String filename,
    Uint8List? headerBytes,
  }) {
    final cleanName = filename.trim();
    final dot = cleanName.lastIndexOf('.');
    if (dot >= 0 && dot < cleanName.length - 1) {
      final byExt = ModelImportFormat.fromExtension(cleanName.substring(dot + 1));
      if (byExt != null) return byExt;
    }
    if (headerBytes == null || headerBytes.isEmpty) return null;
    return sniffBytes(headerBytes);
  }

  static ModelImportFormat? sniffBytes(Uint8List bytes) {
    if (bytes.length >= 4 &&
        bytes[0] == 0x67 &&
        bytes[1] == 0x6C &&
        bytes[2] == 0x54 &&
        bytes[3] == 0x46) {
      return ModelImportFormat.glb;
    }
    if (bytes.length >= 4 &&
        bytes[0] == 0x50 &&
        bytes[1] == 0x4B &&
        ((bytes[2] == 0x03 && bytes[3] == 0x04) ||
            (bytes[2] == 0x05 && bytes[3] == 0x06))) {
      return ModelImportFormat.zip;
    }
    final previewLen = math.min(bytes.length, 8192);
    final preview = latin1.decode(bytes.sublist(0, previewLen), allowInvalid: true);
    if (preview.startsWith('Kaydara FBX Binary')) {
      return ModelImportFormat.fbx;
    }
    final trimmedStart = preview.trimLeft();
    if (trimmedStart.startsWith('ply\n') || trimmedStart.startsWith('ply\r\n')) {
      return ModelImportFormat.ply;
    }
    if (trimmedStart.startsWith('ISO-10303-21')) {
      return ModelImportFormat.ifc;
    }
    if (preview.contains('<COLLADA') || preview.contains('<collada')) {
      return ModelImportFormat.dae;
    }
    if (preview.contains('FBXHeaderExtension')) {
      return ModelImportFormat.fbx;
    }
    if (trimmedStart.startsWith('{') &&
        preview.contains('"asset"') &&
        (preview.contains('"version"') || preview.contains('"meshes"') || preview.contains('"scenes"'))) {
      return ModelImportFormat.gltf;
    }
    if (RegExp(r'(^|\r?\n)\s*0\r?\n\s*SECTION\r?\n', caseSensitive: false)
        .hasMatch(preview)) {
      return ModelImportFormat.dxf;
    }
    if (trimmedStart.toLowerCase().startsWith('solid ') &&
        (preview.contains('facet') || preview.contains('endsolid'))) {
      return ModelImportFormat.stl;
    }
    if (RegExp(r'(^|\r?\n)v\s+[-\d.+eE]+\s+[-\d.+eE]+\s+[-\d.+eE]+')
            .hasMatch(preview) &&
        RegExp(r'(^|\r?\n)(f|mtllib|usemtl)\s+').hasMatch(preview)) {
      return ModelImportFormat.obj;
    }
    return null;
  }
}
