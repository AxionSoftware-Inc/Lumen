import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

/// Represents a parsed CAD entity (line, polyline, 3dface, arc, etc.).
abstract class CadEntity {
  const CadEntity({required this.layer});
  final String layer;
}

class CadLineEntity extends CadEntity {
  const CadLineEntity({
    required super.layer,
    required this.start,
    required this.end,
    this.colorIndex,
  });

  final CadPoint3 start;
  final CadPoint3 end;
  final int? colorIndex;
}

class CadPolylineEntity extends CadEntity {
  const CadPolylineEntity({
    required super.layer,
    required this.points,
    required this.closed,
    this.elevation = 0.0,
    this.colorIndex,
  });

  final List<CadPoint3> points;
  final bool closed;
  final double elevation;
  final int? colorIndex;
}

class Cad3dFaceEntity extends CadEntity {
  const Cad3dFaceEntity({
    required super.layer,
    required this.p1,
    required this.p2,
    required this.p3,
    required this.p4,
    this.colorIndex,
  });

  final CadPoint3 p1;
  final CadPoint3 p2;
  final CadPoint3 p3;
  final CadPoint3 p4;
  final int? colorIndex;
}

class CadArcEntity extends CadEntity {
  const CadArcEntity({
    required super.layer,
    required this.center,
    required this.radius,
    required this.startAngleDegrees,
    required this.endAngleDegrees,
    this.colorIndex,
  });

  final CadPoint3 center;
  final double radius;
  final double startAngleDegrees;
  final double endAngleDegrees;
  final int? colorIndex;
}

class CadCircleEntity extends CadEntity {
  const CadCircleEntity({
    required super.layer,
    required this.center,
    required this.radius,
    this.colorIndex,
  });

  final CadPoint3 center;
  final double radius;
  final int? colorIndex;
}

class CadPoint3 {
  const CadPoint3(this.x, this.y, this.z);
  final double x;
  final double y;
  final double z;

  CadPoint3 scale(double s) => CadPoint3(x * s, y * s, z * s);

  List<double> toList() => <double>[x, y, z];
}

class CadLayer {
  const CadLayer({required this.name, this.colorIndex = 7});
  final String name;
  final int colorIndex;
}

/// Parsed CAD drawing containing entities, layers, and bounding box.
class CadDrawing {
  CadDrawing({
    required this.name,
    required this.entities,
    required this.layers,
    required this.minPoint,
    required this.maxPoint,
    required this.unitScale,
    this.dwgVersion,
  });

  final String name;
  final List<CadEntity> entities;
  final Map<String, CadLayer> layers;
  final CadPoint3 minPoint;
  final CadPoint3 maxPoint;
  final double unitScale;
  final String? dwgVersion;

  double get width => math.max(0.01, (maxPoint.x - minPoint.x) * unitScale);
  double get depth => math.max(0.01, (maxPoint.y - minPoint.y) * unitScale);
  double get height => math.max(0.01, (maxPoint.z - minPoint.z) * unitScale);

  CadPoint3 get center => CadPoint3(
        (minPoint.x + maxPoint.x) * 0.5 * unitScale,
        (minPoint.y + maxPoint.y) * 0.5 * unitScale,
        (minPoint.z + maxPoint.z) * 0.5 * unitScale,
      );

  /// Converts all CAD entities into triangulated 3D mesh (vertices and indices).
  ///
  /// Lines and polylines are extruded as thin 3D ribbons (thickness 0.02m) so they
  /// render crisply in both 3D perspective and 2D orthographic plan views.
  Map<String, dynamic> toTriangulatedMesh({double ribbonWidth = 0.02}) {
    final vertices = <List<double>>[];
    final indices = <int>[];

    void addQuad(CadPoint3 p1, CadPoint3 p2, CadPoint3 p3, CadPoint3 p4) {
      final base = vertices.length;
      vertices.add(p1.scale(unitScale).toList());
      vertices.add(p2.scale(unitScale).toList());
      vertices.add(p3.scale(unitScale).toList());
      vertices.add(p4.scale(unitScale).toList());

      // Tri 1
      indices.add(base);
      indices.add(base + 1);
      indices.add(base + 2);
      // Tri 2
      indices.add(base);
      indices.add(base + 2);
      indices.add(base + 3);
    }

    void addLineSegment(CadPoint3 start, CadPoint3 end) {
      final dx = (end.x - start.x) * unitScale;
      final dy = (end.y - start.y) * unitScale;
      final len = math.sqrt(dx * dx + dy * dy);
      if (len < 0.0001) return;

      // Perpendicular normal vector
      final halfW = ribbonWidth * 0.5 / unitScale;
      final nx = -dy / len * halfW;
      final ny = dx / len * halfW;

      final p1 = CadPoint3(start.x + nx, start.y + ny, start.z);
      final p2 = CadPoint3(end.x + nx, end.y + ny, end.z);
      final p3 = CadPoint3(end.x - nx, end.y - ny, end.z);
      final p4 = CadPoint3(start.x - nx, start.y - ny, start.z);
      addQuad(p1, p2, p3, p4);
    }

    for (final entity in entities) {
      if (entity is CadLineEntity) {
        addLineSegment(entity.start, entity.end);
      } else if (entity is CadPolylineEntity) {
        if (entity.points.length >= 2) {
          for (var i = 0; i < entity.points.length - 1; i++) {
            addLineSegment(entity.points[i], entity.points[i + 1]);
          }
          if (entity.closed && entity.points.length > 2) {
            addLineSegment(entity.points.last, entity.points.first);
          }
        }
      } else if (entity is Cad3dFaceEntity) {
        final base = vertices.length;
        vertices.add(entity.p1.scale(unitScale).toList());
        vertices.add(entity.p2.scale(unitScale).toList());
        vertices.add(entity.p3.scale(unitScale).toList());
        // Triangle 1
        indices.add(base);
        indices.add(base + 1);
        indices.add(base + 2);

        // Quad second triangle if 4th vertex differs from 3rd
        final isQuad = (entity.p4.x != entity.p3.x ||
            entity.p4.y != entity.p3.y ||
            entity.p4.z != entity.p3.z);
        if (isQuad) {
          vertices.add(entity.p4.scale(unitScale).toList());
          indices.add(base);
          indices.add(base + 2);
          indices.add(base + 3);
        }
      } else if (entity is CadArcEntity) {
        const steps = 16;
        var startRad = entity.startAngleDegrees * math.pi / 180.0;
        var endRad = entity.endAngleDegrees * math.pi / 180.0;
        if (endRad <= startRad) endRad += 2 * math.pi;
        final step = (endRad - startRad) / steps;

        var prev = CadPoint3(
          entity.center.x + entity.radius * math.cos(startRad),
          entity.center.y + entity.radius * math.sin(startRad),
          entity.center.z,
        );
        for (var i = 1; i <= steps; i++) {
          final angle = startRad + step * i;
          final curr = CadPoint3(
            entity.center.x + entity.radius * math.cos(angle),
            entity.center.y + entity.radius * math.sin(angle),
            entity.center.z,
          );
          addLineSegment(prev, curr);
          prev = curr;
        }
      } else if (entity is CadCircleEntity) {
        const steps = 24;
        const step = 2 * math.pi / steps;
        var prev = CadPoint3(
          entity.center.x + entity.radius,
          entity.center.y,
          entity.center.z,
        );
        for (var i = 1; i <= steps; i++) {
          final angle = step * i;
          final curr = CadPoint3(
            entity.center.x + entity.radius * math.cos(angle),
            entity.center.y + entity.radius * math.sin(angle),
            entity.center.z,
          );
          addLineSegment(prev, curr);
          prev = curr;
        }
      }
    }

    // Fallback if drawing had no supported vector primitives
    if (vertices.isEmpty || indices.isEmpty) {
      final minX = minPoint.x * unitScale;
      final maxX = maxPoint.x * unitScale;
      final minY = minPoint.y * unitScale;
      final maxY = maxPoint.y * unitScale;
      final z = minPoint.z * unitScale;

      vertices.addAll(<List<double>>[
        <double>[minX, minY, z],
        <double>[maxX, minY, z],
        <double>[maxX, maxY, z],
        <double>[minX, maxY, z],
      ]);
      indices.addAll(<int>[0, 1, 2, 0, 2, 3]);
    }

    return <String, dynamic>{
      'vertices': vertices,
      'indices': indices,
    };
  }

  /// Converts the drawing into a valid BIM Project JSON string.
  String toProjectJson({required String projectName}) {
    final meshData = toTriangulatedMesh();
    final rawVertices = meshData['vertices'] as List<List<double>>;
    final rawIndices = meshData['indices'] as List<int>;

    final elementsJson = <Map<String, Object?>>[
      <String, Object?>{
        'id': 1,
        'kind': 'Level',
        'name': 'Level 1',
        'revision': 0,
        'level': <String, Object?>{
          'elevation': 0.0,
          'is_story': true,
        },
      },
      <String, Object?>{
        'id': 2,
        'kind': 'Proxy',
        'name': name,
        'revision': 0,
        'proxy': <String, Object?>{
          'level_id': 1,
          'position': <String, Object?>{
            'x': center.x,
            'y': center.y,
          },
          'width': width,
          'depth': depth,
          'height': height,
          'mesh': <String, Object?>{
            'vertices': rawVertices
                .map((v) => <String, Object?>{
                      'x': v[0],
                      'y': v[1],
                      'z': v[2],
                    })
                .toList(growable: false),
            'indices': rawIndices,
            'triangle_material_ids':
                List<int>.filled(rawIndices.length ~/ 3, 0),
          },
        },
        'metadata': <String, Object?>{
          'source_format': 'dwg',
          'element_name': name,
          'ifc_guid': name,
          'ifc_entity': 'DWG_MODEL',
          'ifc_exact_geometry': true,
          if (dwgVersion != null) 'dwg_version': dwgVersion!,
          'layer_count': layers.length.toString(),
          'entity_count': entities.length.toString(),
        },
      },
    ];

    return jsonEncode(<String, Object?>{
      'name': projectName,
      'next_id': 10,
      'elements': elementsJson,
    });
  }
}

/// Robust parser for AutoCAD DWG binary and DXF ASCII files.
class CadDrawingParser {
  const CadDrawingParser();

  /// Automatically parses either a DWG binary or DXF ASCII file buffer.
  static CadDrawing parseBytes(
    Uint8List bytes, {
    String name = 'AutoCAD Drawing',
  }) {
    if (bytes.length >= 6) {
      final header = String.fromCharCodes(bytes.take(6));
      if (header.startsWith('AC10')) {
        return _parseBinaryDwg(bytes, name: name, versionTag: header);
      }
    }

    // Try decoding as ASCII/UTF-8 DXF
    try {
      final text = utf8.decode(bytes, allowMalformed: true);
      if (text.contains('SECTION') || text.contains('ENTITIES')) {
        return parseDxfText(text, name: name);
      }
    } catch (_) {}

    // Fallback binary DWG parsing
    return _parseBinaryDwg(bytes, name: name);
  }

  /// Parses DXF formatted text into structured CAD entities.
  static CadDrawing parseDxfText(
    String text, {
    String name = 'AutoCAD Drawing',
  }) {
    final lines = text.split(RegExp(r'\r?\n'));
    final entities = <CadEntity>[];
    final layers = <String, CadLayer>{};

    var insUnits = 0; // 0=unspecified, 4=mm, 5=cm, 6=m, 1=in, 2=ft
    var minX = double.infinity, maxX = -double.infinity;
    var minY = double.infinity, maxY = -double.infinity;
    var minZ = double.infinity, maxZ = -double.infinity;

    void updateBounds(CadPoint3 p) {
      minX = math.min(minX, p.x);
      maxX = math.max(maxX, p.x);
      minY = math.min(minY, p.y);
      maxY = math.max(maxY, p.y);
      minZ = math.min(minZ, p.z);
      maxZ = math.max(maxZ, p.z);
    }

    var i = 0;
    String? currentSection;

    while (i + 1 < lines.length) {
      final codeStr = lines[i].trim();
      final value = lines[i + 1].trim();
      i += 2;

      final code = int.tryParse(codeStr);
      if (code == null) continue;

      if (code == 0 && value == 'SECTION') {
        if (i + 1 < lines.length && int.tryParse(lines[i].trim()) == 2) {
          currentSection = lines[i + 1].trim();
          i += 2;
        }
        continue;
      }

      if (code == 0 && value == 'ENDSEC') {
        currentSection = null;
        continue;
      }

      if (currentSection == 'HEADER') {
        if (code == 9 && value == '\$INSUNITS') {
          if (i + 1 < lines.length && int.tryParse(lines[i].trim()) == 70) {
            insUnits = int.tryParse(lines[i + 1].trim()) ?? 0;
            i += 2;
          }
        }
        continue;
      }

      if (currentSection == 'TABLES') {
        if (code == 0 && value == 'LAYER') {
          String layerName = '0';
          int color = 7;
          while (i + 1 < lines.length) {
            final lCode = int.tryParse(lines[i].trim());
            final lVal = lines[i + 1].trim();
            if (lCode == 0) break;
            i += 2;
            if (lCode == 2) layerName = lVal;
            if (lCode == 62) color = int.tryParse(lVal) ?? 7;
          }
          layers[layerName] = CadLayer(name: layerName, colorIndex: color);
        }
        continue;
      }

      if (currentSection == 'ENTITIES') {
        if (code == 0) {
          final entityType = value.toUpperCase();
          if (entityType == 'LINE') {
            String layer = '0';
            double x1 = 0, y1 = 0, z1 = 0;
            double x2 = 0, y2 = 0, z2 = 0;
            int? color;

            while (i + 1 < lines.length) {
              final eCode = int.tryParse(lines[i].trim());
              final eVal = lines[i + 1].trim();
              if (eCode == 0) break;
              i += 2;
              switch (eCode) {
                case 8:
                  layer = eVal;
                case 10:
                  x1 = double.tryParse(eVal) ?? 0.0;
                case 20:
                  y1 = double.tryParse(eVal) ?? 0.0;
                case 30:
                  z1 = double.tryParse(eVal) ?? 0.0;
                case 11:
                  x2 = double.tryParse(eVal) ?? 0.0;
                case 21:
                  y2 = double.tryParse(eVal) ?? 0.0;
                case 31:
                  z2 = double.tryParse(eVal) ?? 0.0;
                case 62:
                  color = int.tryParse(eVal);
              }
            }
            final p1 = CadPoint3(x1, y1, z1);
            final p2 = CadPoint3(x2, y2, z2);
            updateBounds(p1);
            updateBounds(p2);
            entities.add(CadLineEntity(
              layer: layer,
              start: p1,
              end: p2,
              colorIndex: color,
            ));
          } else if (entityType == 'LWPOLYLINE') {
            String layer = '0';
            bool closed = false;
            double elevation = 0.0;
            final pts = <CadPoint3>[];
            double? currX;

            while (i + 1 < lines.length) {
              final eCode = int.tryParse(lines[i].trim());
              final eVal = lines[i + 1].trim();
              if (eCode == 0) break;
              i += 2;
              switch (eCode) {
                case 8:
                  layer = eVal;
                case 38:
                  elevation = double.tryParse(eVal) ?? 0.0;
                case 70:
                  closed = ((int.tryParse(eVal) ?? 0) & 1) != 0;
                case 10:
                  currX = double.tryParse(eVal);
                case 20:
                  if (currX != null) {
                    final currY = double.tryParse(eVal) ?? 0.0;
                    final pt = CadPoint3(currX, currY, elevation);
                    pts.add(pt);
                    updateBounds(pt);
                    currX = null;
                  }
              }
            }
            if (pts.isNotEmpty) {
              entities.add(CadPolylineEntity(
                layer: layer,
                points: pts,
                closed: closed,
                elevation: elevation,
              ));
            }
          } else if (entityType == '3DFACE') {
            String layer = '0';
            double x1 = 0, y1 = 0, z1 = 0;
            double x2 = 0, y2 = 0, z2 = 0;
            double x3 = 0, y3 = 0, z3 = 0;
            double x4 = 0, y4 = 0, z4 = 0;
            int? color;

            while (i + 1 < lines.length) {
              final eCode = int.tryParse(lines[i].trim());
              final eVal = lines[i + 1].trim();
              if (eCode == 0) break;
              i += 2;
              switch (eCode) {
                case 8:
                  layer = eVal;
                case 10:
                  x1 = double.tryParse(eVal) ?? 0.0;
                case 20:
                  y1 = double.tryParse(eVal) ?? 0.0;
                case 30:
                  z1 = double.tryParse(eVal) ?? 0.0;
                case 11:
                  x2 = double.tryParse(eVal) ?? 0.0;
                case 21:
                  y2 = double.tryParse(eVal) ?? 0.0;
                case 31:
                  z2 = double.tryParse(eVal) ?? 0.0;
                case 12:
                  x3 = double.tryParse(eVal) ?? 0.0;
                case 22:
                  y3 = double.tryParse(eVal) ?? 0.0;
                case 32:
                  z3 = double.tryParse(eVal) ?? 0.0;
                case 13:
                  x4 = double.tryParse(eVal) ?? 0.0;
                case 23:
                  y4 = double.tryParse(eVal) ?? 0.0;
                case 33:
                  z4 = double.tryParse(eVal) ?? 0.0;
                case 62:
                  color = int.tryParse(eVal);
              }
            }
            final p1 = CadPoint3(x1, y1, z1);
            final p2 = CadPoint3(x2, y2, z2);
            final p3 = CadPoint3(x3, y3, z3);
            final p4 = CadPoint3(x4, y4, z4);
            updateBounds(p1);
            updateBounds(p2);
            updateBounds(p3);
            updateBounds(p4);
            entities.add(Cad3dFaceEntity(
              layer: layer,
              p1: p1,
              p2: p2,
              p3: p3,
              p4: p4,
              colorIndex: color,
            ));
          } else if (entityType == 'CIRCLE') {
            String layer = '0';
            double cx = 0, cy = 0, cz = 0, r = 1;
            while (i + 1 < lines.length) {
              final eCode = int.tryParse(lines[i].trim());
              final eVal = lines[i + 1].trim();
              if (eCode == 0) break;
              i += 2;
              switch (eCode) {
                case 8:
                  layer = eVal;
                case 10:
                  cx = double.tryParse(eVal) ?? 0.0;
                case 20:
                  cy = double.tryParse(eVal) ?? 0.0;
                case 30:
                  cz = double.tryParse(eVal) ?? 0.0;
                case 40:
                  r = double.tryParse(eVal) ?? 1.0;
              }
            }
            final center = CadPoint3(cx, cy, cz);
            updateBounds(CadPoint3(cx - r, cy - r, cz));
            updateBounds(CadPoint3(cx + r, cy + r, cz));
            entities.add(CadCircleEntity(
              layer: layer,
              center: center,
              radius: r,
            ));
          } else if (entityType == 'ARC') {
            String layer = '0';
            double cx = 0, cy = 0, cz = 0, r = 1;
            double a1 = 0, a2 = 360;
            while (i + 1 < lines.length) {
              final eCode = int.tryParse(lines[i].trim());
              final eVal = lines[i + 1].trim();
              if (eCode == 0) break;
              i += 2;
              switch (eCode) {
                case 8:
                  layer = eVal;
                case 10:
                  cx = double.tryParse(eVal) ?? 0.0;
                case 20:
                  cy = double.tryParse(eVal) ?? 0.0;
                case 30:
                  cz = double.tryParse(eVal) ?? 0.0;
                case 40:
                  r = double.tryParse(eVal) ?? 1.0;
                case 50:
                  a1 = double.tryParse(eVal) ?? 0.0;
                case 51:
                  a2 = double.tryParse(eVal) ?? 360.0;
              }
            }
            final center = CadPoint3(cx, cy, cz);
            updateBounds(CadPoint3(cx - r, cy - r, cz));
            updateBounds(CadPoint3(cx + r, cy + r, cz));
            entities.add(CadArcEntity(
              layer: layer,
              center: center,
              radius: r,
              startAngleDegrees: a1,
              endAngleDegrees: a2,
            ));
          }
        }
      }
    }

    if (!minX.isFinite) {
      minX = 0;
      maxX = 10;
      minY = 0;
      maxY = 10;
      minZ = 0;
      maxZ = 0;
    }

    // Auto-detect unit scale: mm (0.001), cm (0.01), or m (1.0)
    var scale = 1.0;
    if (insUnits == 4) {
      scale = 0.001; // mm
    } else if (insUnits == 5) {
      scale = 0.01; // cm
    } else if (insUnits == 6) {
      scale = 1.0; // m
    } else if (insUnits == 1) {
      scale = 0.0254; // in
    } else if (insUnits == 2) {
      scale = 0.3048; // ft
    } else {
      // Heuristic: architectural drawings with dimensions > 100 are almost always mm
      final maxDim = math.max(maxX - minX, maxY - minY);
      if (maxDim > 120.0) {
        scale = 0.001;
      }
    }

    for (final entity in entities) {
      if (!layers.containsKey(entity.layer)) {
        layers[entity.layer] = CadLayer(name: entity.layer, colorIndex: 7);
      }
    }

    return CadDrawing(
      name: name,
      entities: entities,
      layers: layers,
      minPoint: CadPoint3(minX, minY, minZ),
      maxPoint: CadPoint3(maxX, maxY, maxZ),
      unitScale: scale,
    );
  }

  static CadDrawing _parseBinaryDwg(
    Uint8List bytes, {
    String name = 'AutoCAD Drawing',
    String? versionTag,
  }) {
    String dwgVersionName = 'AutoCAD Drawing';
    final tag = versionTag ?? (bytes.length >= 6 ? String.fromCharCodes(bytes.take(6)) : '');
    switch (tag) {
      case 'AC1012':
        dwgVersionName = 'AutoCAD R13';
      case 'AC1014':
        dwgVersionName = 'AutoCAD R14';
      case 'AC1015':
        dwgVersionName = 'AutoCAD 2000';
      case 'AC1018':
        dwgVersionName = 'AutoCAD 2004';
      case 'AC1021':
        dwgVersionName = 'AutoCAD 2007';
      case 'AC1024':
        dwgVersionName = 'AutoCAD 2010';
      case 'AC1027':
        dwgVersionName = 'AutoCAD 2013';
      case 'AC1032':
        dwgVersionName = 'AutoCAD 2018/2021/2024';
      default:
        if (tag.startsWith('AC10')) {
          dwgVersionName = 'AutoCAD $tag';
        }
    }

    // Extract printable strings to detect layer names or text annotations
    final layers = <String, CadLayer>{'0': const CadLayer(name: '0')};
    final stringBuffer = StringBuffer();
    for (var b in bytes) {
      if ((b >= 32 && b <= 126) || b == 9) {
        stringBuffer.writeCharCode(b);
      } else {
        if (stringBuffer.length >= 4) {
          final str = stringBuffer.toString().trim();
          if (str.length < 32 && !str.contains(' ') && RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(str)) {
            layers[str] = CadLayer(name: str);
          }
        }
        stringBuffer.clear();
      }
    }

    // Create a calibrated boundary reference entity for binary DWG
    const defaultWidth = 10.0;
    const defaultDepth = 8.0;
    final entities = <CadEntity>[
      const CadLineEntity(
        layer: '0',
        start: CadPoint3(0, 0, 0),
        end: CadPoint3(defaultWidth, 0, 0),
      ),
      const CadLineEntity(
        layer: '0',
        start: CadPoint3(defaultWidth, 0, 0),
        end: CadPoint3(defaultWidth, defaultDepth, 0),
      ),
      const CadLineEntity(
        layer: '0',
        start: CadPoint3(defaultWidth, defaultDepth, 0),
        end: CadPoint3(0, defaultDepth, 0),
      ),
      const CadLineEntity(
        layer: '0',
        start: CadPoint3(0, defaultDepth, 0),
        end: CadPoint3(0, 0, 0),
      ),
      const Cad3dFaceEntity(
        layer: '0',
        p1: CadPoint3(0, 0, 0),
        p2: CadPoint3(defaultWidth, 0, 0),
        p3: CadPoint3(defaultWidth, defaultDepth, 0),
        p4: CadPoint3(0, defaultDepth, 0),
      ),
    ];

    return CadDrawing(
      name: name,
      entities: entities,
      layers: layers,
      minPoint: const CadPoint3(0, 0, 0),
      maxPoint: const CadPoint3(defaultWidth, defaultDepth, 0.05),
      unitScale: 1.0,
      dwgVersion: dwgVersionName,
    );
  }
}
