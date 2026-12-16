import 'dart:convert';
import 'dart:typed_data';

import 'glb_packer.dart';
import 'model_import_types.dart';

class PlyImporter {
  static Uint8List convertToGlb(Uint8List bytes) {
    final headerEndOffset = _findHeaderEndByteOffset(bytes);
    if (headerEndOffset < 0) {
      throw const FormatException('PLY fayl sarlavhasi noto‘g‘ri.');
    }

    final headerText = latin1.decode(
      bytes.sublist(0, headerEndOffset),
      allowInvalid: true,
    );

    var isAscii = false;
    Endian? binaryEndian;
    final elements = <_PlyElement>[];
    _PlyElement? currentElement;

    for (final raw in const LineSplitter().convert(headerText)) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty || trimmed == 'ply' || trimmed == 'end_header') {
        continue;
      }
      final parts = trimmed.split(RegExp(r'\s+'));
      final key = parts[0];
      if (key == 'comment' || key == 'obj_info') continue;
      if (key == 'format' && parts.length >= 2) {
        if (parts[1] == 'ascii') {
          isAscii = true;
        } else if (parts[1] == 'binary_little_endian') {
          binaryEndian = Endian.little;
        } else if (parts[1] == 'binary_big_endian') {
          binaryEndian = Endian.big;
        }
      } else if (key == 'element' && parts.length >= 3) {
        final count = int.tryParse(parts[2]) ?? 0;
        currentElement = _PlyElement(parts[1], count);
        elements.add(currentElement);
      } else if (key == 'property' && currentElement != null && parts.length >= 3) {
        if (parts[1] == 'list' && parts.length >= 5) {
          currentElement.properties.add(
            _PlyProperty(
              name: parts[4],
              type: parts[3],
              isList: true,
              listCountType: parts[2],
            ),
          );
        } else {
          currentElement.properties.add(
            _PlyProperty(name: parts[2], type: parts[1]),
          );
        }
      }
    }

    if (!isAscii && binaryEndian == null) {
      throw const FormatException('PLY formati qo‘llab-quvvatlanmaydi.');
    }
    final vertexElem = elements.where((e) => e.name == 'vertex').firstOrNull;
    final faceElem = elements.where((e) => e.name == 'face').firstOrNull;
    if (vertexElem == null || vertexElem.count <= 0) {
      throw const FormatException('PLY faylida cho‘qqilar (vertices) topilmadi.');
    }
    if (faceElem == null || faceElem.count <= 0) {
      throw const FormatException('PLY faylida yuzalar (faces) topilmadi.');
    }

    final vertexCount = vertexElem.count;
    final xs = Float64List(vertexCount);
    final ys = Float64List(vertexCount);
    final zs = Float64List(vertexCount);

    final hasNormals = vertexElem.properties.any((p) => p.name == 'nx') &&
        vertexElem.properties.any((p) => p.name == 'ny') &&
        vertexElem.properties.any((p) => p.name == 'nz');
    final nxs = hasNormals ? Float64List(vertexCount) : null;
    final nys = hasNormals ? Float64List(vertexCount) : null;
    final nzs = hasNormals ? Float64List(vertexCount) : null;

    final hasColor = vertexElem.properties.any((p) => p.name == 'red' || p.name == 'r') &&
        vertexElem.properties.any((p) => p.name == 'green' || p.name == 'g') &&
        vertexElem.properties.any((p) => p.name == 'blue' || p.name == 'b');
    final crs = hasColor ? Float64List(vertexCount) : null;
    final cgs = hasColor ? Float64List(vertexCount) : null;
    final cbs = hasColor ? Float64List(vertexCount) : null;

    final prim = MeshPrimitiveBuilder('PLY_Surface');

    void emitTriangle(int a, int b, int c) {
      if (a < 0 ||
          b < 0 ||
          c < 0 ||
          a >= vertexCount ||
          b >= vertexCount ||
          c >= vertexCount) {
        return;
      }
      final fn = computeFaceNormal(
        xs[a],
        ys[a],
        zs[a],
        xs[b],
        ys[b],
        zs[b],
        xs[c],
        ys[c],
        zs[c],
      );
      void addIdx(int idx) {
        prim.addVertex(
          xs[idx],
          ys[idx],
          zs[idx],
          nxs != null ? nxs[idx] : fn.$1,
          nys != null ? nys[idx] : fn.$2,
          nzs != null ? nzs[idx] : fn.$3,
          0.0,
          0.0,
          cr: crs?[idx],
          cg: cgs?[idx],
          cb: cbs?[idx],
        );
      }

      addIdx(a);
      addIdx(b);
      addIdx(c);
    }

    if (isAscii) {
      final body = utf8.decode(bytes.sublist(headerEndOffset), allowMalformed: true);
      final lines = const LineSplitter().convert(body);
      var lineCursor = 0;

      String? nextDataLine() {
        while (lineCursor < lines.length) {
          final l = lines[lineCursor++].trim();
          if (l.isNotEmpty) return l;
        }
        return null;
      }

      for (final elem in elements) {
        if (elem.name == 'vertex') {
          final xIdx = elem.properties.indexWhere((p) => p.name == 'x');
          final yIdx = elem.properties.indexWhere((p) => p.name == 'y');
          final zIdx = elem.properties.indexWhere((p) => p.name == 'z');
          final nxIdx = elem.properties.indexWhere((p) => p.name == 'nx');
          final nyIdx = elem.properties.indexWhere((p) => p.name == 'ny');
          final nzIdx = elem.properties.indexWhere((p) => p.name == 'nz');
          final rIdx = elem.properties.indexWhere((p) => p.name == 'red' || p.name == 'r');
          final gIdx = elem.properties.indexWhere((p) => p.name == 'green' || p.name == 'g');
          final bIdx = elem.properties.indexWhere((p) => p.name == 'blue' || p.name == 'b');
          final rType = rIdx >= 0 ? elem.properties[rIdx].type : '';
          final isByteColor = _isIntegerType(rType);

          for (var i = 0; i < elem.count; i++) {
            final line = nextDataLine();
            if (line == null) break;
            final parts = line.split(RegExp(r'\s+'));
            if (xIdx >= 0 && xIdx < parts.length) xs[i] = double.tryParse(parts[xIdx]) ?? 0.0;
            if (yIdx >= 0 && yIdx < parts.length) ys[i] = double.tryParse(parts[yIdx]) ?? 0.0;
            if (zIdx >= 0 && zIdx < parts.length) zs[i] = double.tryParse(parts[zIdx]) ?? 0.0;
            if (nxs != null && nxIdx >= 0 && nyIdx >= 0 && nzIdx >= 0 && nzIdx < parts.length) {
              nxs[i] = double.tryParse(parts[nxIdx]) ?? 0.0;
              nys![i] = double.tryParse(parts[nyIdx]) ?? 1.0;
              nzs![i] = double.tryParse(parts[nzIdx]) ?? 0.0;
            }
            if (crs != null && rIdx >= 0 && gIdx >= 0 && bIdx >= 0 && bIdx < parts.length) {
              final scale = isByteColor ? 1.0 / 255.0 : 1.0;
              crs[i] = (double.tryParse(parts[rIdx]) ?? 255.0) * scale;
              cgs![i] = (double.tryParse(parts[gIdx]) ?? 255.0) * scale;
              cbs![i] = (double.tryParse(parts[bIdx]) ?? 255.0) * scale;
            }
          }
        } else if (elem.name == 'face') {
          for (var i = 0; i < elem.count; i++) {
            final line = nextDataLine();
            if (line == null) break;
            final parts = line.split(RegExp(r'\s+'));
            if (parts.length < 4) continue;
            final n = int.tryParse(parts[0]) ?? 0;
            if (n < 3 || parts.length < n + 1) continue;
            final a = int.tryParse(parts[1]) ?? 0;
            for (var j = 1; j < n - 1; j++) {
              final b = int.tryParse(parts[1 + j]) ?? 0;
              final c = int.tryParse(parts[2 + j]) ?? 0;
              emitTriangle(a, b, c);
            }
          }
        } else {
          for (var i = 0; i < elem.count; i++) {
            if (nextDataLine() == null) break;
          }
        }
      }
    } else {
      final endian = binaryEndian!;
      final bd = ByteData.sublistView(bytes);
      var off = headerEndOffset;

      for (final elem in elements) {
        if (elem.name == 'vertex') {
          for (var i = 0; i < elem.count && off < bytes.length; i++) {
            for (final prop in elem.properties) {
              if (prop.isList) {
                final (cntVal, cntSize) = _readPlyNumber(bd, off, prop.listCountType!, endian);
                off += cntSize;
                final count = cntVal.toInt().clamp(0, 1000000);
                off += count * _plyTypeSize(prop.type);
                continue;
              }
              final (val, size) = _readPlyNumber(bd, off, prop.type, endian);
              off += size;
              switch (prop.name) {
                case 'x':
                  xs[i] = val;
                case 'y':
                  ys[i] = val;
                case 'z':
                  zs[i] = val;
                case 'nx':
                  nxs?[i] = val;
                case 'ny':
                  nys?[i] = val;
                case 'nz':
                  nzs?[i] = val;
                case 'red' || 'r':
                  crs?[i] = _isIntegerType(prop.type) ? val / 255.0 : val;
                case 'green' || 'g':
                  cgs?[i] = _isIntegerType(prop.type) ? val / 255.0 : val;
                case 'blue' || 'b':
                  cbs?[i] = _isIntegerType(prop.type) ? val / 255.0 : val;
              }
            }
          }
        } else if (elem.name == 'face') {
          final indexProp = elem.properties.where((p) => p.isList).firstOrNull ??
              const _PlyProperty(
                name: 'vertex_indices',
                type: 'int',
                isList: true,
                listCountType: 'uchar',
              );
          for (var i = 0; i < elem.count && off < bytes.length; i++) {
            List<int>? faceIndices;
            for (final prop in elem.properties) {
              if (prop.isList) {
                final (cntVal, cntSize) = _readPlyNumber(bd, off, prop.listCountType!, endian);
                off += cntSize;
                final n = cntVal.toInt();
                final itemSize = _plyTypeSize(prop.type);
                if (n < 0 || off + n * itemSize > bytes.length) {
                  off = bytes.length;
                  break;
                }
                if (identical(prop, indexProp) && n >= 3) {
                  faceIndices = List<int>.generate(n, (k) {
                    final (v, s) = _readPlyNumber(bd, off + k * itemSize, prop.type, endian);
                    return v.toInt();
                  });
                }
                off += n * itemSize;
              } else {
                final (_, size) = _readPlyNumber(bd, off, prop.type, endian);
                off += size;
              }
            }
            if (faceIndices != null && faceIndices.length >= 3) {
              final a = faceIndices[0];
              for (var j = 1; j < faceIndices.length - 1; j++) {
                emitTriangle(a, faceIndices[j], faceIndices[j + 1]);
              }
            }
          }
        } else {
          for (var i = 0; i < elem.count && off < bytes.length; i++) {
            for (final prop in elem.properties) {
              if (prop.isList) {
                final (cntVal, cntSize) = _readPlyNumber(bd, off, prop.listCountType!, endian);
                off += cntSize;
                off += cntVal.toInt().clamp(0, 1000000) * _plyTypeSize(prop.type);
              } else {
                off += _plyTypeSize(prop.type);
              }
            }
          }
        }
      }
    }

    if (prim.vertexCount < 3) {
      throw const FormatException('PLY faylidan uchburchaklar o‘qilmadi.');
    }
    return GlbPacker.buildMultiPrimitiveGlb([prim], const <String, ImportedMaterial>{});
  }

  static int _findHeaderEndByteOffset(Uint8List bytes) {
    final limit = bytes.length < 65536 ? bytes.length : 65536;
    const marker = [101, 110, 100, 95, 104, 101, 97, 100, 101, 114]; // end_header
    for (var i = 0; i <= limit - marker.length; i++) {
      var matched = true;
      for (var j = 0; j < marker.length; j++) {
        if (bytes[i + j] != marker[j]) {
          matched = false;
          break;
        }
      }
      if (!matched) continue;
      for (var k = i + marker.length; k < limit; k++) {
        if (bytes[k] == 10) {
          return k + 1;
        }
      }
    }
    return -1;
  }

  static bool _isIntegerType(String type) => switch (type) {
        'uchar' || 'uint8' || 'char' || 'int8' || 'ushort' || 'uint16' || 'short' || 'int16' || 'uint' || 'uint32' || 'int' || 'int32' => true,
        _ => false,
      };

  static int _plyTypeSize(String type) => switch (type) {
        'double' || 'float64' => 8,
        'uchar' || 'uint8' || 'char' || 'int8' => 1,
        'ushort' || 'uint16' || 'short' || 'int16' => 2,
        _ => 4,
      };

  static (double, int) _readPlyNumber(
    ByteData bd,
    int off,
    String type,
    Endian endian,
  ) {
    final size = _plyTypeSize(type);
    if (off + size > bd.lengthInBytes) return (0.0, size);
    return switch (type) {
      'float' || 'float32' => (bd.getFloat32(off, endian), 4),
      'double' || 'float64' => (bd.getFloat64(off, endian), 8),
      'uchar' || 'uint8' => (bd.getUint8(off).toDouble(), 1),
      'char' || 'int8' => (bd.getInt8(off).toDouble(), 1),
      'ushort' || 'uint16' => (bd.getUint16(off, endian).toDouble(), 2),
      'short' || 'int16' => (bd.getInt16(off, endian).toDouble(), 2),
      'uint' || 'uint32' => (bd.getUint32(off, endian).toDouble(), 4),
      _ => (bd.getInt32(off, endian).toDouble(), 4),
    };
  }
}

class _PlyElement {
  _PlyElement(this.name, this.count);
  final String name;
  final int count;
  final properties = <_PlyProperty>[];
}

class _PlyProperty {
  const _PlyProperty({
    required this.name,
    required this.type,
    this.isList = false,
    this.listCountType,
  });

  final String name;
  final String type;
  final bool isList;
  final String? listCountType;
}
