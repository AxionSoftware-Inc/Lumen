import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'glb_packer.dart';
import 'model_import_types.dart';

class StlImporter {
  static Uint8List convertToGlb(Uint8List bytes) {
    if (bytes.length < 15) {
      throw const FormatException('STL fayli to‘liq emas.');
    }

    final previewLen = math.min(bytes.length, 4096);
    final preview = latin1.decode(bytes.sublist(0, previewLen), allowInvalid: true);
    final looksAscii = preview.trimLeft().toLowerCase().startsWith('solid') &&
        (preview.contains('facet') ||
            preview.contains('vertex') ||
            preview.contains('endsolid'));

    final prim = MeshPrimitiveBuilder('STL_Surface');

    if (!looksAscii && bytes.length >= 84) {
      final data = ByteData.sublistView(bytes);
      final triCount = data.getUint32(80, Endian.little);
      final expectedBinarySize = 84 + triCount * 50;
      if (triCount > 0 &&
          triCount <= 10000000 &&
          bytes.length >= expectedBinarySize &&
          bytes.length <= expectedBinarySize + 256) {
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
          // Convert Z-up CAD STL into Y-up glTF (x, z, -y).
          prim.addTriangle(ax, az, -ay, bx, bz, -by, cx, cz, -cy);
          offset += 50;
        }
      }
    }

    if (prim.vertexCount < 3) {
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
          prim.addTriangle(
            tri[0],
            tri[2],
            -tri[1],
            tri[3],
            tri[5],
            -tri[4],
            tri[6],
            tri[8],
            -tri[7],
          );
          tri.clear();
        }
      }
    }

    if (prim.vertexCount < 3) {
      throw const FormatException('STL faylida 3D uchburchaklar topilmadi.');
    }
    return GlbPacker.buildMultiPrimitiveGlb([prim], const <String, ImportedMaterial>{});
  }
}
