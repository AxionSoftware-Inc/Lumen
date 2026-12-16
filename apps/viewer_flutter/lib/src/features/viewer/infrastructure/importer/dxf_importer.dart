import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'glb_packer.dart';
import 'model_import_types.dart';

class DxfImporter {
  static Uint8List convertToGlb(String text) {
    final lines = const LineSplitter().convert(text);
    final pairs = <(int, String)>[];
    for (var i = 0; i + 1 < lines.length; i += 2) {
      final code = int.tryParse(lines[i].trim());
      if (code == null) continue;
      pairs.add((code, lines[i + 1].trim()));
    }
    if (pairs.isEmpty) {
      throw const FormatException('DXF fayli bo‘sh yoki noto‘g‘ri.');
    }

    var insUnits = 0;
    final layerColors = <String, int>{};
    var section = '';
    var inLayerTable = false;
    String? curLayerName;

    var i = 0;
    while (i < pairs.length) {
      final (code, val) = pairs[i];
      if (code == 0 && val == 'SECTION') {
        if (i + 1 < pairs.length && pairs[i + 1].$1 == 2) {
          section = pairs[i + 1].$2.toUpperCase();
          i += 2;
          continue;
        }
      } else if (code == 0 && val == 'ENDSEC') {
        if (section == 'ENTITIES') break;
        section = '';
        inLayerTable = false;
      }

      if (section == 'HEADER' && code == 9 && val == r'$INSUNITS') {
        if (i + 1 < pairs.length && pairs[i + 1].$1 == 70) {
          insUnits = int.tryParse(pairs[i + 1].$2) ?? 0;
        }
      } else if (section == 'TABLES') {
        if (code == 0 && val == 'TABLE' && i + 1 < pairs.length && pairs[i + 1].$2 == 'LAYER') {
          inLayerTable = true;
        } else if (code == 0 && val == 'ENDTAB') {
          inLayerTable = false;
          curLayerName = null;
        } else if (inLayerTable) {
          if (code == 0 && val == 'LAYER') {
            curLayerName = null;
          } else if (code == 2) {
            curLayerName = val.toUpperCase();
          } else if (code == 62 && curLayerName != null) {
            layerColors[curLayerName] = int.tryParse(val) ?? 7;
          }
        }
      } else if (section == 'ENTITIES') {
        break;
      }
      i++;
    }

    // Parse ENTITIES.
    final faces3d = <_Dxf3DFace>[];
    final polylines = <_DxfPolyline>[];
    final lwPolylines = <_DxfLwPolyline>[];
    final lines2d = <_DxfLine>[];

    while (i < pairs.length) {
      final (code, val) = pairs[i];
      if (code == 0 && val == 'ENDSEC') break;
      if (code != 0) {
        i++;
        continue;
      }

      final type = val.toUpperCase();
      if (type == '3DFACE') {
        i++;
        var layer = '0';
        var x0 = 0.0, y0 = 0.0, z0 = 0.0;
        var x1 = 0.0, y1 = 0.0, z1 = 0.0;
        var x2 = 0.0, y2 = 0.0, z2 = 0.0;
        var x3 = 0.0, y3 = 0.0, z3 = 0.0;
        var has3 = false;
        while (i < pairs.length && pairs[i].$1 != 0) {
          final (c, v) = pairs[i++];
          final d = double.tryParse(v) ?? 0.0;
          switch (c) {
            case 8: layer = v.toUpperCase();
            case 10: x0 = d;
            case 20: y0 = d;
            case 30: z0 = d;
            case 11: x1 = d;
            case 21: y1 = d;
            case 31: z1 = d;
            case 12: x2 = d;
            case 22: y2 = d;
            case 32: z2 = d;
            case 13: x3 = d; has3 = true;
            case 23: y3 = d;
            case 33: z3 = d;
          }
        }
        faces3d.add(_Dxf3DFace(layer, x0, y0, z0, x1, y1, z1, x2, y2, z2, x3, y3, z3, has3));
      } else if (type == 'LINE') {
        i++;
        var layer = '0';
        var x0 = 0.0, y0 = 0.0, z0 = 0.0, x1 = 0.0, y1 = 0.0, z1 = 0.0;
        while (i < pairs.length && pairs[i].$1 != 0) {
          final (c, v) = pairs[i++];
          final d = double.tryParse(v) ?? 0.0;
          switch (c) {
            case 8: layer = v.toUpperCase();
            case 10: x0 = d;
            case 20: y0 = d;
            case 30: z0 = d;
            case 11: x1 = d;
            case 21: y1 = d;
            case 31: z1 = d;
          }
        }
        lines2d.add(_DxfLine(layer, x0, y0, z0, x1, y1, z1));
      } else if (type == 'LWPOLYLINE') {
        i++;
        var layer = '0';
        var closed = false;
        final pts = <(double, double)>[];
        double? pendingX;
        while (i < pairs.length && pairs[i].$1 != 0) {
          final (c, v) = pairs[i++];
          if (c == 8) {
            layer = v.toUpperCase();
          } else if (c == 70) {
            closed = ((int.tryParse(v) ?? 0) & 1) != 0;
          } else if (c == 10) {
            pendingX = double.tryParse(v) ?? 0.0;
          } else if (c == 20 && pendingX != null) {
            pts.add((pendingX, double.tryParse(v) ?? 0.0));
            pendingX = null;
          }
        }
        if (pts.length >= 2) {
          lwPolylines.add(_DxfLwPolyline(layer, pts, closed));
        }
      } else if (type == 'POLYLINE') {
        i++;
        var layer = '0';
        var flags = 0;
        while (i < pairs.length && pairs[i].$1 != 0) {
          final (c, v) = pairs[i++];
          if (c == 8) layer = v.toUpperCase();
          if (c == 70) flags = int.tryParse(v) ?? 0;
        }
        final verts = <(double, double, double)>[];
        final meshFaces = <List<int>>[];
        while (i < pairs.length) {
          final (vc, vv) = pairs[i];
          if (vc == 0 && vv.toUpperCase() == 'SEQEND') {
            i++;
            break;
          }
          if (vc == 0 && vv.toUpperCase() == 'VERTEX') {
            i++;
            var vx = 0.0, vy = 0.0, vz = 0.0;
            var vFlags = 0;
            final faceIdx = <int>[];
            while (i < pairs.length && pairs[i].$1 != 0) {
              final (c, v) = pairs[i++];
              switch (c) {
                case 10: vx = double.tryParse(v) ?? 0.0;
                case 20: vy = double.tryParse(v) ?? 0.0;
                case 30: vz = double.tryParse(v) ?? 0.0;
                case 70: vFlags = int.tryParse(v) ?? 0;
                case 71 || 72 || 73 || 74:
                  final idx = int.tryParse(v) ?? 0;
                  if (idx != 0) faceIdx.add(idx.abs() - 1);
              }
            }
            if ((vFlags & 128) != 0 && (vFlags & 64) == 0 && faceIdx.length >= 3) {
              meshFaces.add(faceIdx);
            } else {
              verts.add((vx, vy, vz));
            }
          } else {
            i++;
          }
        }
        polylines.add(_DxfPolyline(layer, flags, verts, meshFaces));
      } else {
        i++;
      }
    }

    var scale = _unitScale(insUnits);
    if (scale == null) {
      var maxCoord = 0.0;
      for (final f in faces3d) {
        maxCoord = math.max(maxCoord, math.max(f.x0.abs(), f.y0.abs()));
      }
      for (final l in lines2d) {
        maxCoord = math.max(maxCoord, math.max(l.x0.abs(), l.y1.abs()));
      }
      for (final p in lwPolylines) {
        for (final pt in p.points) {
          maxCoord = math.max(maxCoord, math.max(pt.$1.abs(), pt.$2.abs()));
        }
      }
      scale = maxCoord > 400.0 ? 0.001 : 1.0;
    }

    final primsByMat = <String, MeshPrimitiveBuilder>{};
    final mats = <String, ImportedMaterial>{};

    MeshPrimitiveBuilder primForLayer(String layer) {
      final key = layer.isEmpty ? 'DXF_LAYER' : layer;
      mats.putIfAbsent(key, () => _layerMaterial(key, layerColors[key]));
      return primsByMat.putIfAbsent(key, () => MeshPrimitiveBuilder(key));
    }

    // 1. Direct 3DFACE entities
    for (final f in faces3d) {
      final prim = primForLayer(f.layer);
      prim.addTriangle(
        f.x0 * scale, f.z0 * scale, -f.y0 * scale,
        f.x1 * scale, f.z1 * scale, -f.y1 * scale,
        f.x2 * scale, f.z2 * scale, -f.y2 * scale,
      );
      if (f.has3 &&
          ((f.x3 - f.x2).abs() > 1e-6 ||
              (f.y3 - f.y2).abs() > 1e-6 ||
              (f.z3 - f.z2).abs() > 1e-6)) {
        prim.addTriangle(
          f.x0 * scale, f.z0 * scale, -f.y0 * scale,
          f.x2 * scale, f.z2 * scale, -f.y2 * scale,
          f.x3 * scale, f.z3 * scale, -f.y3 * scale,
        );
      }
    }

    // 2. Polyface meshes & 2D/3D polylines
    for (final pl in polylines) {
      final prim = primForLayer(pl.layer);
      if (pl.meshFaces.isNotEmpty) {
        for (final face in pl.meshFaces) {
          for (var j = 1; j < face.length - 1; j++) {
            final a = face[0], b = face[j], c = face[j + 1];
            if (a >= pl.vertices.length || b >= pl.vertices.length || c >= pl.vertices.length) {
              continue;
            }
            final va = pl.vertices[a], vb = pl.vertices[b], vc = pl.vertices[c];
            prim.addTriangle(
              va.$1 * scale, va.$3 * scale, -va.$2 * scale,
              vb.$1 * scale, vb.$3 * scale, -vb.$2 * scale,
              vc.$1 * scale, vc.$3 * scale, -vc.$2 * scale,
            );
          }
        }
      } else if (pl.vertices.length >= 2) {
        final closed = (pl.flags & 1) != 0;
        final segCount = closed ? pl.vertices.length : pl.vertices.length - 1;
        for (var j = 0; j < segCount; j++) {
          final a = pl.vertices[j];
          final b = pl.vertices[(j + 1) % pl.vertices.length];
          _extrudeWallSegment(
            prim,
            pl.layer,
            a.$1 * scale,
            a.$2 * scale,
            b.$1 * scale,
            b.$2 * scale,
          );
        }
      }
    }

    // 3. Architectural LWPOLYLINE segments -> extruded walls
    for (final lw in lwPolylines) {
      final prim = primForLayer(lw.layer);
      final segCount = lw.closed ? lw.points.length : lw.points.length - 1;
      for (var j = 0; j < segCount; j++) {
        final a = lw.points[j];
        final b = lw.points[(j + 1) % lw.points.length];
        _extrudeWallSegment(
          prim,
          lw.layer,
          a.$1 * scale,
          a.$2 * scale,
          b.$1 * scale,
          b.$2 * scale,
        );
      }
    }

    // 4. LINE entities -> extruded 3D wall/member prisms
    for (final line in lines2d) {
      final prim = primForLayer(line.layer);
      _extrudeWallSegment(
        prim,
        line.layer,
        line.x0 * scale,
        line.y0 * scale,
        line.x1 * scale,
        line.y1 * scale,
      );
    }

    final validPrims = primsByMat.values.where((p) => p.vertexCount >= 3).toList();
    if (validPrims.isEmpty) {
      throw const FormatException('DXF faylida chiziladigan geometriya topilmadi.');
    }
    return GlbPacker.buildMultiPrimitiveGlb(validPrims, mats);
  }

  static void _extrudeWallSegment(
    MeshPrimitiveBuilder prim,
    String layer,
    double x0,
    double y0,
    double x1,
    double y1,
  ) {
    final dx = x1 - x0;
    final dy = y1 - y0;
    final len = math.sqrt(dx * dx + dy * dy);
    if (!len.isFinite || len < 0.005) return;

    final upper = layer.toUpperCase();
    var yBottom = 0.0;
    var yTop = 2.8;
    var halfThick = 0.09;

    if (upper.contains('WINDOW') || upper.contains('GLAZ') || upper.contains('OYNA')) {
      yBottom = 0.9;
      yTop = 2.3;
      halfThick = 0.04;
    } else if (upper.contains('DOOR') || upper.contains('ESHIK')) {
      yBottom = 0.0;
      yTop = 2.1;
      halfThick = 0.05;
    } else if (upper.contains('COLUMN') || upper.contains('USTUN')) {
      yBottom = 0.0;
      yTop = 3.0;
      halfThick = 0.14;
    } else if (upper.contains('PARTITION') || upper.contains('PARD')) {
      yBottom = 0.0;
      yTop = 2.7;
      halfThick = 0.06;
    }

    // 2D CAD (x, y) -> glTF (x, height, -y). Normal perpendicular in XZ plane:
    final nx = (-dy / len) * halfThick;
    final ny = (dx / len) * halfThick;

    final p0x = x0 + nx, p0z = -(y0 + ny);
    final p1x = x1 + nx, p1z = -(y1 + ny);
    final p2x = x1 - nx, p2z = -(y1 - ny);
    final p3x = x0 - nx, p3z = -(y0 - ny);

    // Emit 6 quads (12 triangles) for watertight prism
    void quad(
      double ax, double ay, double az,
      double bx, double by, double bz,
      double cx, double cy, double cz,
      double dxp, double dyp, double dzp,
    ) {
      prim.addTriangle(ax, ay, az, bx, by, bz, cx, cy, cz);
      prim.addTriangle(ax, ay, az, cx, cy, cz, dxp, dyp, dzp);
    }

    // Sides
    quad(p0x, yBottom, p0z, p1x, yBottom, p1z, p1x, yTop, p1z, p0x, yTop, p0z);
    quad(p1x, yBottom, p1z, p2x, yBottom, p2z, p2x, yTop, p2z, p1x, yTop, p1z);
    quad(p2x, yBottom, p2z, p3x, yBottom, p3z, p3x, yTop, p3z, p2x, yTop, p2z);
    quad(p3x, yBottom, p3z, p0x, yBottom, p0z, p0x, yTop, p0z, p3x, yTop, p3z);
    // Top & bottom
    quad(p0x, yTop, p0z, p1x, yTop, p1z, p2x, yTop, p2z, p3x, yTop, p3z);
    quad(p3x, yBottom, p3z, p2x, yBottom, p2z, p1x, yBottom, p1z, p0x, yBottom, p0z);
  }

  static double? _unitScale(int insUnits) => switch (insUnits) {
        1 => 0.0254, // inches
        2 => 0.3048, // feet
        4 => 0.001, // mm
        5 => 0.01, // cm
        6 => 1.0, // meters
        _ => null,
      };

  static ImportedMaterial _layerMaterial(String layer, int? aci) {
    final upper = layer.toUpperCase();
    if (upper.contains('WINDOW') || upper.contains('OYNA')) {
      return ImportedMaterial(layer, r: 0.65, g: 0.82, b: 0.92, alpha: 0.45, roughness: 0.12);
    }
    if (upper.contains('DOOR') || upper.contains('ESHIK')) {
      return ImportedMaterial(layer, r: 0.56, g: 0.38, b: 0.24, roughness: 0.55);
    }
    if (upper.contains('WALL') || upper.contains('DEVOR')) {
      return ImportedMaterial(layer, r: 0.88, g: 0.86, b: 0.82, roughness: 0.82);
    }
    if (upper.contains('PARTITION')) {
      return ImportedMaterial(layer, r: 0.82, g: 0.81, b: 0.78, roughness: 0.80);
    }
    if (upper.contains('COLUMN') || upper.contains('BEAM')) {
      return ImportedMaterial(layer, r: 0.66, g: 0.67, b: 0.69, roughness: 0.72);
    }
    return switch (aci) {
      1 => ImportedMaterial(layer, r: 0.82, g: 0.28, b: 0.25),
      2 => ImportedMaterial(layer, r: 0.85, g: 0.76, b: 0.35),
      3 => ImportedMaterial(layer, r: 0.32, g: 0.72, b: 0.42),
      4 => ImportedMaterial(layer, r: 0.32, g: 0.72, b: 0.82),
      5 => ImportedMaterial(layer, r: 0.32, g: 0.45, b: 0.82),
      _ => ImportedMaterial(layer, r: 0.78, g: 0.77, b: 0.74),
    };
  }
}

class _Dxf3DFace {
  _Dxf3DFace(
    this.layer,
    this.x0, this.y0, this.z0,
    this.x1, this.y1, this.z1,
    this.x2, this.y2, this.z2,
    this.x3, this.y3, this.z3,
    this.has3,
  );
  final String layer;
  final double x0, y0, z0, x1, y1, z1, x2, y2, z2, x3, y3, z3;
  final bool has3;
}

class _DxfLine {
  _DxfLine(this.layer, this.x0, this.y0, this.z0, this.x1, this.y1, this.z1);
  final String layer;
  final double x0, y0, z0, x1, y1, z1;
}

class _DxfLwPolyline {
  _DxfLwPolyline(this.layer, this.points, this.closed);
  final String layer;
  final List<(double, double)> points;
  final bool closed;
}

class _DxfPolyline {
  _DxfPolyline(this.layer, this.flags, this.vertices, this.meshFaces);
  final String layer;
  final int flags;
  final List<(double, double, double)> vertices;
  final List<List<int>> meshFaces;
}
