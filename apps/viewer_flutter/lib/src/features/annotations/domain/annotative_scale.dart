import 'dart:math' as math;

/// Represents an architectural annotative scale (e.g. 1:50, 1:100).
///
/// In BIM and CAD documentation:
/// - When sheet scale changes (1:50 -> 1:100), the model geometry scales down,
///   but printed paper text height (e.g. 2.5 mm), dimension arrowheads, and
///   line markers stay constant on paper.
/// - In model space, text and arrows scale proportionally to maintain their
///   target size when plotted at the assigned drawing scale.
final class AnnotativeScale {
  const AnnotativeScale({
    required this.ratio,
    this.name,
    this.targetPaperTextHeightMm = 2.5,
    this.targetPaperArrowSizeMm = 2.5,
  }) : assert(ratio > 0, 'Scale ratio must be positive');

  /// Standard scale definitions common in architectural practice.
  static const AnnotativeScale full = AnnotativeScale(ratio: 1, name: '1:1');
  static const AnnotativeScale scale1_5 = AnnotativeScale(ratio: 5, name: '1:5');
  static const AnnotativeScale scale1_10 = AnnotativeScale(ratio: 10, name: '1:10');
  static const AnnotativeScale scale1_20 = AnnotativeScale(ratio: 20, name: '1:20');
  static const AnnotativeScale scale1_50 = AnnotativeScale(ratio: 50, name: '1:50');
  static const AnnotativeScale scale1_100 = AnnotativeScale(ratio: 100, name: '1:100');
  static const AnnotativeScale scale1_200 = AnnotativeScale(ratio: 200, name: '1:200');
  static const AnnotativeScale scale1_500 = AnnotativeScale(ratio: 500, name: '1:500');

  /// Common presets list.
  static const List<AnnotativeScale> standardScales = <AnnotativeScale>[
    scale1_1,
    scale1_5,
    scale1_10,
    scale1_20,
    scale1_50,
    scale1_100,
    scale1_200,
    scale1_500,
  ];

  static const AnnotativeScale scale1_1 = full;

  /// The denominator of the scale: for 1:100, [ratio] is 100.
  final double ratio;

  /// Human readable name, e.g. "1:100".
  final String? name;

  /// Standard target text height on printed sheet / paper in millimeters.
  /// ISO standard for architectural drawings is 2.5 mm or 3.5 mm.
  final double targetPaperTextHeightMm;

  /// Standard target dimension arrowhead size on paper in millimeters.
  final double targetPaperArrowSizeMm;

  /// Display label for UI widgets and view titles.
  String get label => name ?? '1:${ratio.toInt() == ratio ? ratio.toInt() : ratio.toStringAsFixed(1)}';

  /// Text height in model meters at this scale.
  /// (e.g. at 1:100, 2.5 mm paper height = 0.25 m in the model).
  double get modelTextHeightMeters => (targetPaperTextHeightMm / 1000.0) * ratio;

  /// Arrowhead size in model meters at this scale.
  double get modelArrowSizeMeters => (targetPaperArrowSizeMm / 1000.0) * ratio;

  /// Converts an integer ratio (e.g. 100) or preset to an [AnnotativeScale].
  factory AnnotativeScale.fromRatio(num ratio, {String? name}) {
    final r = ratio.toDouble();
    if (r <= 0) return scale1_100;
    if (r == 1) return scale1_1;
    if (r == 20) return scale1_20;
    if (r == 50) return scale1_50;
    if (r == 100) return scale1_100;
    if (r == 200) return scale1_200;
    if (r == 500) return scale1_500;
    return AnnotativeScale(ratio: r, name: name);
  }

  /// Calculates the screen font size in logical pixels for interactive rendering.
  ///
  /// [styleTextHeightMeters]: the nominal text height from [AnnotationStyle] (e.g. 0.0025m).
  /// [viewportZoomScale]: optional projection zoom scale if in model viewport.
  /// [isPaperSpace]: true if rendering directly on a 2D sheet canvas (A3, A4, etc.).
  double computeScreenFontSize({
    double styleTextHeightMeters = 0.0025,
    double viewportZoomScale = 1.0,
    bool isPaperSpace = false,
  }) {
    if (isPaperSpace) {
      // In sheet space, 1mm on paper typically maps to ~3.78 logical pixels (96 DPI)
      // or whatever scaling factor the sheet layout has applied.
      const pixelsPerMm = 3.7795;
      final paperMm = styleTextHeightMeters > 0
          ? styleTextHeightMeters * 1000.0
          : targetPaperTextHeightMm;
      return math.max(8.0, paperMm * pixelsPerMm * viewportZoomScale);
    }

    // In model viewport: maintain clear legibility according to the active scale.
    // Base scale is calibrated around 1:100 yielding ~12-14px standard text.
    final scaleMultiplier = math.sqrt(100.0 / ratio).clamp(0.6, 2.0);
    final baseSize = math.max(11.0, styleTextHeightMeters * 5000);
    return (baseSize * scaleMultiplier).clamp(9.0, 28.0);
  }

  /// Calculates arrowhead length in logical pixels.
  double computeScreenArrowSize({
    double styleArrowSizeMeters = 0.0025,
    bool isPaperSpace = false,
    double viewportZoomScale = 1.0,
  }) {
    if (isPaperSpace) {
      const pixelsPerMm = 3.7795;
      final paperMm = styleArrowSizeMeters > 0
          ? styleArrowSizeMeters * 1000.0
          : targetPaperArrowSizeMm;
      return math.max(6.0, paperMm * pixelsPerMm * viewportZoomScale);
    }
    final scaleMultiplier = math.sqrt(100.0 / ratio).clamp(0.6, 1.8);
    return (8.0 * scaleMultiplier).clamp(6.0, 18.0);
  }

  /// Calculates dimension tick/extension line offset in logical pixels.
  double computeScreenDimensionOffset({
    required double baseOffsetMeters,
    bool isPaperSpace = false,
  }) {
    if (isPaperSpace) {
      return 14.0 + baseOffsetMeters * 8.0;
    }
    final scaleMultiplier = math.sqrt(100.0 / ratio).clamp(0.7, 1.5);
    return (16.0 + baseOffsetMeters * 10.0) * scaleMultiplier;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AnnotativeScale &&
          runtimeType == other.runtimeType &&
          ratio == other.ratio;

  @override
  int get hashCode => ratio.hashCode;

  @override
  String toString() => 'AnnotativeScale($label)';
}
