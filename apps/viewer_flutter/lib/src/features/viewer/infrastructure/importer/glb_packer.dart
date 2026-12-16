import 'dart:convert';
import 'dart:typed_data';

import 'model_import_types.dart';

class GlbPacker {
  static const int _glbMagic = 0x46546C67; // 'glTF'
  static const int _jsonChunkType = 0x4E4F534A; // 'JSON'
  static const int _binChunkType = 0x004E4942; // 'BIN\0'

  /// Validates a GLB 2.0 header and chunk layout.
  /// Allows up to 4 bytes of trailing padding that some exporters append.
  static void validateGlb(Uint8List bytes) {
    if (bytes.length < 20) {
      throw const FormatException('GLB fayli to‘liq emas.');
    }
    final data = ByteData.sublistView(bytes);
    final magic = data.getUint32(0, Endian.little);
    final version = data.getUint32(4, Endian.little);
    final declaredLength = data.getUint32(8, Endian.little);
    final jsonLength = data.getUint32(12, Endian.little);
    final jsonType = data.getUint32(16, Endian.little);

    final trailing = bytes.length - declaredLength;
    if (magic != _glbMagic ||
        version != 2 ||
        declaredLength < 20 ||
        declaredLength > bytes.length ||
        trailing > 4 ||
        jsonType != _jsonChunkType ||
        jsonLength == 0 ||
        jsonLength % 4 != 0 ||
        jsonLength > declaredLength - 20) {
      throw const FormatException('GLB fayli yaroqsiz yoki to‘liq emas.');
    }
  }

  /// Validates GLB bytes and trims any 1..4 trailing padding bytes if present.
  static Uint8List normalizeGlbBytes(Uint8List bytes) {
    validateGlb(bytes);
    final declaredLength = ByteData.sublistView(bytes).getUint32(8, Endian.little);
    if (declaredLength == bytes.length) return bytes;
    return Uint8List.sublistView(bytes, 0, declaredLength);
  }

  /// Packs a glTF root map + binary buffer into a 4-byte-aligned GLB 2.0 byte array.
  static Uint8List packGlb(Map<String, dynamic> root, Uint8List binBytes) {
    final jsonRaw = utf8.encode(jsonEncode(root));
    final jsonPad = (4 - (jsonRaw.length % 4)) % 4;
    final jsonLen = jsonRaw.length + jsonPad;
    final binPad = (4 - (binBytes.length % 4)) % 4;
    final binLen = binBytes.length + binPad;
    final totalLen = 12 + 8 + jsonLen + (binLen > 0 ? 8 + binLen : 0);

    final out = Uint8List(totalLen);
    final bd = ByteData.sublistView(out);
    bd.setUint32(0, _glbMagic, Endian.little);
    bd.setUint32(4, 2, Endian.little);
    bd.setUint32(8, totalLen, Endian.little);

    bd.setUint32(12, jsonLen, Endian.little);
    bd.setUint32(16, _jsonChunkType, Endian.little);
    out.setRange(20, 20 + jsonRaw.length, jsonRaw);
    for (var i = 0; i < jsonPad; i++) {
      out[20 + jsonRaw.length + i] = 0x20;
    }

    if (binLen > 0) {
      final binHeader = 20 + jsonLen;
      bd.setUint32(binHeader, binLen, Endian.little);
      bd.setUint32(binHeader + 4, _binChunkType, Endian.little);
      out.setRange(binHeader + 8, binHeader + 8 + binBytes.length, binBytes);
    }
    return out;
  }

  /// Converts one or more built mesh primitives and materials into a complete GLB 2.0 buffer.
  static Uint8List buildMultiPrimitiveGlb(
    List<MeshPrimitiveBuilder> primitives,
    Map<String, ImportedMaterial> materialDefs, {
    String generator = 'LumenModelImporter',
  }) {
    final validPrimitives =
        primitives.where((p) => p.vertexCount >= 3).toList(growable: false);
    if (validPrimitives.isEmpty) {
      throw const FormatException('Modelda yaroqli 3D uchburchaklar topilmadi.');
    }

    final bin = BytesBuilder(copy: false);
    final bufferViews = <Map<String, dynamic>>[];
    final accessors = <Map<String, dynamic>>[];
    final materials = <Map<String, dynamic>>[];
    final gltfPrims = <Map<String, dynamic>>[];
    final images = <Map<String, dynamic>>[];
    final textures = <Map<String, dynamic>>[];
    final textureByIdentity = <Uint8List, int>{};

    int pushBufferView(Uint8List data, {int? target}) {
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
        if (target != null) 'target': target,
      });
      return idx;
    }

    int? embedTexture(Uint8List? imageBytes, String? mime) {
      if (imageBytes == null || imageBytes.isEmpty) return null;
      final cached = textureByIdentity[imageBytes];
      if (cached != null) return cached;
      final viewIdx = pushBufferView(imageBytes);
      final imgIdx = images.length;
      images.add(<String, dynamic>{
        'bufferView': viewIdx,
        'mimeType': mime ?? guessImageMime('', imageBytes),
      });
      final texIdx = textures.length;
      textures.add(<String, dynamic>{
        'sampler': 0,
        'source': imgIdx,
      });
      textureByIdentity[imageBytes] = texIdx;
      return texIdx;
    }

    for (final p in validPrimitives) {
      final matIndex = materials.length;
      final mat = materialDefs[p.materialName];
      final baseTexIdx = embedTexture(mat?.baseColorTexture, mat?.baseColorMime);
      final normalTexIdx = embedTexture(mat?.normalTexture, mat?.normalMime);

      final pbr = <String, dynamic>{
        'baseColorFactor': <double>[
          mat?.r ?? 0.72,
          mat?.g ?? 0.72,
          mat?.b ?? 0.70,
          mat?.alpha ?? 1.0,
        ],
        'metallicFactor': mat?.metallic ?? 0.0,
        'roughnessFactor': mat?.roughness ?? 0.78,
        if (baseTexIdx != null)
          'baseColorTexture': <String, dynamic>{'index': baseTexIdx},
      };

      materials.add(<String, dynamic>{
        'name': p.materialName,
        'doubleSided': mat?.doubleSided ?? true,
        'pbrMetallicRoughness': pbr,
        if (normalTexIdx != null)
          'normalTexture': <String, dynamic>{'index': normalTexIdx},
        if ((mat?.alpha ?? 1.0) < 0.99) 'alphaMode': 'BLEND',
      });

      final posBytes = Float32List.fromList(p.positions).buffer.asUint8List();
      final normBytes = Float32List.fromList(p.normals).buffer.asUint8List();
      final uvBytes = Float32List.fromList(p.uvs).buffer.asUint8List();

      final posView = pushBufferView(posBytes, target: 34962);
      final normView = pushBufferView(normBytes, target: 34962);
      final uvView = pushBufferView(uvBytes, target: 34962);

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

      final attrs = <String, int>{
        'POSITION': posAcc,
        'NORMAL': normAcc,
        'TEXCOORD_0': uvAcc,
      };

      if (p.hasColors && p.colors.length == p.vertexCount * 4) {
        final colBytes = Float32List.fromList(p.colors).buffer.asUint8List();
        final colView = pushBufferView(colBytes, target: 34962);
        final colAcc = accessors.length;
        accessors.add(<String, dynamic>{
          'bufferView': colView,
          'componentType': 5126,
          'count': p.vertexCount,
          'type': 'VEC4',
        });
        attrs['COLOR_0'] = colAcc;
      }

      gltfPrims.add(<String, dynamic>{
        'attributes': attrs,
        'material': matIndex,
      });
    }

    final binBytes = bin.toBytes();
    final root = <String, dynamic>{
      'asset': <String, String>{
        'version': '2.0',
        'generator': generator,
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
      if (images.isNotEmpty)
        'samplers': const <Map<String, dynamic>>[
          <String, int>{
            'magFilter': 9729,
            'minFilter': 9987,
            'wrapS': 10497,
            'wrapT': 10497,
          },
        ],
      if (images.isNotEmpty) 'images': images,
      if (textures.isNotEmpty) 'textures': textures,
      'materials': materials,
      'accessors': accessors,
      'bufferViews': bufferViews,
      'buffers': <Map<String, dynamic>>[
        <String, dynamic>{'byteLength': binBytes.length},
      ],
    };
    return packGlb(root, binBytes);
  }
}
