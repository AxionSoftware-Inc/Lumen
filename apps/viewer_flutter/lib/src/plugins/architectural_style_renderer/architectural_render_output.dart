import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

/// Encapsulates a complete multi-pass render output produced by the
/// [ArchitecturalDrawingRenderer].
///
/// Designed as a self-contained, transport-agnostic contract so future cloud AI
/// pipelines (ControlNet depth, normal, edge/lineart, material conditioning)
/// can consume exact pixel-aligned geometry passes without coupling to UI code.
class ArchitecturalRenderResult {
  const ArchitecturalRenderResult({
    required this.width,
    required this.height,
    required this.rgbaBytes,
    required this.depthMeters,
    required this.normalizedDepthBytes,
    required this.normalBytes,
    required this.edgeMaskBytes,
    required this.cameraMetadata,
  });

  final int width;
  final int height;

  /// Straight RGBA8888 pixel buffer (`width * height * 4`).
  final Uint8List rgbaBytes;

  /// Exact per-pixel camera-space depth in meters (`width * height`).
  /// Background/sky pixels hold [double.infinity].
  final Float32List depthMeters;

  /// 8-bit normalized depth map (`width * height`, 255 = nearest, 0 = far/sky),
  /// ready for ControlNet Depth conditioning.
  final Uint8List normalizedDepthBytes;

  /// RGB world-space normal map (`width * height * 3`, `128 + n * 127`),
  /// ready for ControlNet Normal conditioning.
  final Uint8List normalBytes;

  /// 8-bit crisp CAD edge mask (`width * height`, 255 = edge, 0 = background),
  /// ready for ControlNet Lineart/Canny conditioning.
  final Uint8List edgeMaskBytes;

  /// Camera and projection metadata (FOV, yaw, pitch, distance, near/far).
  final Map<String, Object?> cameraMetadata;

  /// Encodes the main RGBA render buffer into PNG bytes.
  Future<Uint8List> toColorPngBytes() => _encodeRgbaToPng(rgbaBytes, width, height);

  /// Encodes the normalized AI depth pass into a grayscale RGBA PNG.
  Future<Uint8List> toDepthPngBytes() {
    final rgba = Uint8List(width * height * 4);
    for (var i = 0; i < width * height; i++) {
      final v = normalizedDepthBytes[i];
      final o = i * 4;
      rgba[o] = v;
      rgba[o + 1] = v;
      rgba[o + 2] = v;
      rgba[o + 3] = 255;
    }
    return _encodeRgbaToPng(rgba, width, height);
  }

  /// Encodes the world-space normal pass into an RGB PNG.
  Future<Uint8List> toNormalPngBytes() {
    final rgba = Uint8List(width * height * 4);
    for (var i = 0; i < width * height; i++) {
      final n = i * 3;
      final o = i * 4;
      rgba[o] = normalBytes[n];
      rgba[o + 1] = normalBytes[n + 1];
      rgba[o + 2] = normalBytes[n + 2];
      rgba[o + 3] = 255;
    }
    return _encodeRgbaToPng(rgba, width, height);
  }

  /// Encodes the CAD edge mask into a black-on-white lineart PNG.
  Future<Uint8List> toEdgePngBytes() {
    final rgba = Uint8List(width * height * 4);
    for (var i = 0; i < width * height; i++) {
      final v = 255 - edgeMaskBytes[i];
      final o = i * 4;
      rgba[o] = v;
      rgba[o + 1] = v;
      rgba[o + 2] = v;
      rgba[o + 3] = 255;
    }
    return _encodeRgbaToPng(rgba, width, height);
  }

  static Future<Uint8List> _encodeRgbaToPng(
    Uint8List rgba,
    int width,
    int height,
  ) async {
    final completer = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      rgba,
      width,
      height,
      ui.PixelFormat.rgba8888,
      completer.complete,
    );
    final image = await completer.future;
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) {
        throw StateError('Failed to encode pixel buffer to PNG.');
      }
      return data.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  }
}
