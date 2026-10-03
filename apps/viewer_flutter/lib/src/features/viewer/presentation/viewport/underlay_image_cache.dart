import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

/// Global in-memory cache for floor plan underlay raster images.
class UnderlayImageCache {
  UnderlayImageCache._();

  static final Map<String, ui.Image> _cache = <String, ui.Image>{};
  static final Set<String> _loading = <String>{};

  /// Returns the decoded [ui.Image] if available in cache, or begins decoding
  /// it asynchronously and invokes [onLoaded] when ready.
  static ui.Image? getImage(String path, {ui.VoidCallback? onLoaded}) {
    if (path.isEmpty) return null;
    final cached = _cache[path];
    if (cached != null) return cached;

    if (_loading.contains(path)) return null;
    _loading.add(path);

    unawaited(() async {
      try {
        final file = File(path);
        if (!await file.exists()) {
          _loading.remove(path);
          return;
        }
        final bytes = await file.readAsBytes();
        final codec = await ui.instantiateImageCodec(bytes);
        final frame = await codec.getNextFrame();
        _cache[path] = frame.image;
        _loading.remove(path);
        onLoaded?.call();
      } catch (_) {
        _loading.remove(path);
      }
    }());

    return null;
  }

  /// Manually registers an image buffer into the cache.
  static Future<void> registerBytes(String key, Uint8List bytes) async {
    try {
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      _cache[key] = frame.image;
    } catch (_) {}
  }

  /// Clears the underlay cache.
  static void clear() {
    _cache.clear();
    _loading.clear();
  }
}
