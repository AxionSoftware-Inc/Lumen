import 'package:flutter/material.dart';

import 'architectural_render_mode.dart';

/// Reactive controller managing active architectural styles and presets.
///
/// Can be plugged into any widget hierarchy or used standalone.
class ArchitecturalStyleController extends ChangeNotifier {
  ArchitecturalStyleController({
    ArchitecturalStyleOptions? initialOptions,
    bool isEnabled = true,
  })  : _options = initialOptions ?? const ArchitecturalStyleOptions(),
        _isEnabled = isEnabled;

  ArchitecturalStyleOptions _options;
  bool _isEnabled;

  /// Current visual configuration options.
  ArchitecturalStyleOptions get options => _options;

  /// Whether the style enhancer is actively applied or bypassed.
  bool get isEnabled => _isEnabled;

  /// The active render mode (Clay, Hidden Line, Shaded with Edges).
  ArchitecturalRenderMode get mode => _options.mode;

  /// Active clay tone (Warm plaster, cool white, alabaster, graphite, blueprint).
  ClayTone get clayTone => _options.clayTone;

  /// Whether feature edges are visible.
  bool get showEdges => _options.showEdges;

  /// Edge stroke width in pixels.
  double get edgeWidth => _options.edgeWidth;

  /// Ambient occlusion contact intensity (0.0 to 1.0).
  double get ambientOcclusionIntensity => _options.ambientOcclusionIntensity;

  /// Toggles the plugin on or off. When disabled, the standard renderer takes over.
  void setEnabled(bool enabled) {
    if (_isEnabled == enabled) return;
    _isEnabled = enabled;
    notifyListeners();
  }

  /// Sets the active architectural render mode.
  void setMode(ArchitecturalRenderMode mode) {
    if (_options.mode == mode) return;
    _options = _options.copyWith(mode: mode);
    notifyListeners();
  }

  /// Sets the palette tone for Clay mode.
  void setClayTone(ClayTone tone) {
    if (_options.clayTone == tone) return;
    _options = _options.copyWith(clayTone: tone);
    notifyListeners();
  }

  /// Toggles edge rendering.
  void setShowEdges(bool show) {
    if (_options.showEdges == show) return;
    _options = _options.copyWith(showEdges: show);
    notifyListeners();
  }

  /// Updates edge stroke width.
  void setEdgeWidth(double width) {
    if (_options.edgeWidth == width) return;
    _options = _options.copyWith(edgeWidth: width);
    notifyListeners();
  }

  /// Updates ambient occlusion intensity.
  void setAmbientOcclusionIntensity(double intensity) {
    if (_options.ambientOcclusionIntensity == intensity) return;
    _options = _options.copyWith(ambientOcclusionIntensity: intensity);
    notifyListeners();
  }

  /// Quick apply: switch directly to Clay preset.
  void applyClayPreset([ClayTone tone = ClayTone.warmPlaster]) {
    _options = ArchitecturalStyleOptions.clayPreset.copyWith(clayTone: tone);
    _isEnabled = true;
    notifyListeners();
  }

  /// Quick apply: switch directly to Hidden Line / Blueprint preset.
  void applyHiddenLinePreset() {
    _options = ArchitecturalStyleOptions.hiddenLinePreset;
    _isEnabled = true;
    notifyListeners();
  }

  /// Quick apply: switch directly to Shaded with Edges preset.
  void applyShadedPreset() {
    _options = ArchitecturalStyleOptions.shadedEdgesPreset;
    _isEnabled = true;
    notifyListeners();
  }

  /// Directly updates full options.
  void updateOptions(ArchitecturalStyleOptions options) {
    if (_options == options) return;
    _options = options;
    notifyListeners();
  }

  /// Cycle to the next mode for quick single-tap switching.
  void cycleNextMode() {
    final next = switch (_options.mode) {
      ArchitecturalRenderMode.clay => ArchitecturalRenderMode.hiddenLine,
      ArchitecturalRenderMode.hiddenLine =>
        ArchitecturalRenderMode.shadedWithEdges,
      ArchitecturalRenderMode.shadedWithEdges => ArchitecturalRenderMode.clay,
    };
    setMode(next);
  }
}
