import 'dart:convert';
import 'dart:typed_data';

import 'glb_packer.dart';
import 'model_import_types.dart';

class GltfImporter {
  static Uint8List convertToGlb(
    String jsonText, {
    Map<String, Uint8List> companionFiles = const <String, Uint8List>{},
    String baseDir = '',
  }) {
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
    final resolver = CompanionResolver(companionFiles, baseDir: baseDir);
    final binBuilder = BytesBuilder(copy: false);
    final bufferOffsets = <int>[];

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
      final bytes = resolver.resolve(uri);
      if (bytes == null) {
        throw FormatException(
          'glTF tashqi fayli topilmadi: $uri. .gltf bilan birga .bin faylini ham tanlang yoki ZIP qilib yuklang.',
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

    // Inline external/data-URI images; strip unresolved external image URIs
    // so Filament never fails with "External glTF resources are not supported".
    final rawImages = (root['images'] as List?) ?? const <dynamic>[];
    final imageRemap = <int, int?>{};
    if (rawImages.isNotEmpty) {
      final images = <Map<String, dynamic>>[];
      for (var i = 0; i < rawImages.length; i++) {
        final item = rawImages[i];
        if (item is! Map) {
          imageRemap[i] = null;
          continue;
        }
        final img = Map<String, dynamic>.from(item);
        final uri = img['uri'] as String?;
        if (uri != null && uri.isNotEmpty) {
          final bytes = resolver.resolve(uri);
          if (bytes == null) {
            imageRemap[i] = null;
            continue;
          }
          final offset = appendChunk(bytes);
          final viewIndex = bufferViews.length;
          bufferViews.add(<String, dynamic>{
            'buffer': 0,
            'byteOffset': offset,
            'byteLength': bytes.length,
          });
          img.remove('uri');
          img['bufferView'] = viewIndex;
          img['mimeType'] ??= guessImageMime(uri, bytes);
        } else if (img['bufferView'] == null) {
          imageRemap[i] = null;
          continue;
        }
        imageRemap[i] = images.length;
        images.add(img);
      }

      if (images.isEmpty) {
        root.remove('images');
      } else {
        root['images'] = images;
      }
      _remapTexturesAndMaterials(root, imageRemap);
    }

    final binBytes = binBuilder.toBytes();
    root['bufferViews'] = bufferViews;
    root['buffers'] = <Map<String, dynamic>>[
      <String, dynamic>{'byteLength': binBytes.length},
    ];
    return GlbPacker.packGlb(root, binBytes);
  }

  static void _remapTexturesAndMaterials(
    Map<String, dynamic> root,
    Map<int, int?> imageRemap,
  ) {
    final rawTextures = root['textures'] as List?;
    if (rawTextures == null) return;

    final textureRemap = <int, int?>{};
    final keptTextures = <Map<String, dynamic>>[];
    for (var i = 0; i < rawTextures.length; i++) {
      final item = rawTextures[i];
      if (item is! Map) {
        textureRemap[i] = null;
        continue;
      }
      final tex = Map<String, dynamic>.from(item);
      final ext = tex['extensions'] is Map
          ? Map<String, dynamic>.from(tex['extensions'] as Map)
          : null;
      final basisu = ext?['KHR_texture_basisu'] is Map
          ? Map<String, dynamic>.from(ext!['KHR_texture_basisu'] as Map)
          : null;
      if (basisu != null) {
        final bSrc = (basisu['source'] as num?)?.toInt();
        if (bSrc != null) {
          final mapped = imageRemap[bSrc];
          if (mapped == null) {
            textureRemap[i] = null;
            continue;
          }
          basisu['source'] = mapped;
          ext!['KHR_texture_basisu'] = basisu;
          tex['extensions'] = ext;
        }
      }
      final src = (tex['source'] as num?)?.toInt();
      if (src == null) {
        textureRemap[i] = keptTextures.length;
        keptTextures.add(tex);
        continue;
      }
      final mappedSrc = imageRemap[src];
      if (mappedSrc == null) {
        textureRemap[i] = null;
        continue;
      }
      tex['source'] = mappedSrc;
      textureRemap[i] = keptTextures.length;
      keptTextures.add(tex);
    }

    if (keptTextures.isEmpty) {
      root.remove('textures');
      root.remove('samplers');
    } else {
      root['textures'] = keptTextures;
    }

    void updateTexSlot(Map<String, dynamic> container, String key) {
      final slot = container[key];
      if (slot is! Map) return;
      final idx = (slot['index'] as num?)?.toInt();
      if (idx == null) return;
      final mapped = textureRemap[idx];
      if (mapped == null) {
        container.remove(key);
      } else {
        final copy = Map<String, dynamic>.from(slot);
        copy['index'] = mapped;
        container[key] = copy;
      }
    }

    final rawMaterials = root['materials'] as List?;
    if (rawMaterials == null) return;
    final updatedMaterials = <Map<String, dynamic>>[];
    for (final item in rawMaterials) {
      if (item is! Map) continue;
      final mat = Map<String, dynamic>.from(item);
      final pbr = mat['pbrMetallicRoughness'];
      if (pbr is Map) {
        final pbrCopy = Map<String, dynamic>.from(pbr);
        updateTexSlot(pbrCopy, 'baseColorTexture');
        updateTexSlot(pbrCopy, 'metallicRoughnessTexture');
        mat['pbrMetallicRoughness'] = pbrCopy;
      }
      updateTexSlot(mat, 'normalTexture');
      updateTexSlot(mat, 'occlusionTexture');
      updateTexSlot(mat, 'emissiveTexture');
      updatedMaterials.add(mat);
    }
    root['materials'] = updatedMaterials;
  }
}
