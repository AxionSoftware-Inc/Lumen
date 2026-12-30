import 'dart:ui';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Ultra-modern translucent frosted glass design system for the 3D viewport HUD.
abstract final class ViewportStyle {
  // Translucent frosted liquid-glass palette
  static const panel = Color(0x7211151F);
  static const panelBottom = Color(0x600A0D14);
  static const panelSheen = Color(0x1CFFFFFF);
  static const surface = Color(0x1CFFFFFF);
  static const surfaceSubtle = Color(0x12FFFFFF);
  static const surfaceHover = Color(0x2BFFFFFF);
  static const border = Color(0x28FFFFFF);
  static const borderStrong = Color(0x45FFFFFF);
  static const divider = Color(0x1CFFFFFF);

  // Refined luminous typography & accents (VisionOS / D5 Render Pro)
  static const text = Color(0xFFF8FAFC);
  static const muted = Color(0xFFA8B4C4);
  static const accent = Color(0xFFF8FAFC);
  static const accentGlow = Color(0xFF7DD3FC);
  static const accentDeep = Color(0xFF0EA5E9);
  static const ink = Color(0xFF0A0F1A);
  static const warning = Color(0xFFF87171);
  static const sun = Color(0xFFFBBF24);

  /// Suspends expensive live BackdropFilter re-blurs while dragging cards over
  /// the 3D PlatformView so floating drag sprites glide smoothly at 120Hz.
  static final ValueNotifier<bool> backdropBlurSuspended =
      ValueNotifier<bool>(false);

  static const gap = 8.0;
  static const radius = 20.0;
  static const panelWidth = 276.0;

  static const title = TextStyle(
    fontSize: 13.5,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.25,
    color: text,
  );
  static const sectionLabel = TextStyle(
    fontSize: 10.5,
    fontWeight: FontWeight.w600,
    letterSpacing: 0.45,
    color: muted,
  );
  static const label = TextStyle(
    fontSize: 12,
    fontWeight: FontWeight.w600,
    letterSpacing: -0.1,
    color: text,
  );
  static const detail = TextStyle(
    fontSize: 11.5,
    fontWeight: FontWeight.w500,
    color: muted,
  );
  static const value = TextStyle(
    fontSize: 11,
    fontWeight: FontWeight.w700,
    color: text,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  static ThemeData overlayTheme(BuildContext context) {
    final base = Theme.of(context);
    return base.copyWith(
      colorScheme: const ColorScheme.dark(
        primary: accent,
        onPrimary: ink,
        surface: panel,
        onSurface: text,
        onSurfaceVariant: muted,
        outline: border,
        secondaryContainer: accent,
        onSecondaryContainer: ink,
        error: warning,
      ),
      textTheme: base.textTheme.apply(bodyColor: text, displayColor: text),
      dividerColor: divider,
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected) ? ink : text),
        trackColor: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.selected)
                ? const Color(0xEEFFFFFF)
                : const Color(0x24FFFFFF)),
        trackOutlineColor: WidgetStateProperty.all(const Color(0x22FFFFFF)),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: const Color(0xEEFFFFFF),
          foregroundColor: ink,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          textStyle: const TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.1,
          ),
        ),
      ),
      chipTheme: const ChipThemeData(
        backgroundColor: surface,
        selectedColor: accent,
        side: BorderSide(color: border),
        labelStyle: detail,
        secondaryLabelStyle: TextStyle(color: ink, fontSize: 12),
      ),
      sliderTheme: base.sliderTheme.copyWith(
        trackHeight: 3,
        activeTrackColor: accent,
        inactiveTrackColor: const Color(0x28FFFFFF),
        thumbColor: Colors.white,
        overlayColor: accent.withValues(alpha: 0.14),
        thumbShape: const RoundSliderThumbShape(
          enabledThumbRadius: 6,
          elevation: 2,
        ),
      ),
    );
  }
}

/// Frosted liquid-glass floating inspector panel.
class ViewportPanel extends StatelessWidget {
  const ViewportPanel({
    super.key,
    required this.child,
    this.width = ViewportStyle.panelWidth,
  });

  final Widget child;
  final double width;

  @override
  Widget build(BuildContext context) => Container(
        width: width,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(ViewportStyle.radius),
          boxShadow: const [
            BoxShadow(
              color: Color(0x4D000000),
              blurRadius: 34,
              spreadRadius: -4,
              offset: Offset(0, 14),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(ViewportStyle.radius),
          child: ValueListenableBuilder<bool>(
            valueListenable: ViewportStyle.backdropBlurSuspended,
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(ViewportStyle.radius),
                border: Border.all(
                  color: ViewportStyle.border,
                  width: 0.9,
                ),
                gradient: const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Color(0x9A171D2A),
                    Color(0x880B0F17),
                  ],
                ),
              ),
              child: DecoratedBox(
                // Subtle top-edge specular glass sheen
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(ViewportStyle.radius),
                  gradient: const LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment(0, -0.55),
                    colors: [
                      Color(0x1AFFFFFF),
                      Color(0x00FFFFFF),
                    ],
                  ),
                ),
                child: Material(
                  type: MaterialType.transparency,
                  child: child,
                ),
              ),
            ),
            builder: (_, suspended, inner) => suspended
                ? DecoratedBox(
                    decoration: const BoxDecoration(color: Color(0xD8111622)),
                    child: inner,
                  )
                : BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                    child: inner,
                  ),
          ),
        ),
      );
}

/// Frosted glass capsule toolbar button.
class ViewportTool extends StatefulWidget {
  const ViewportTool({
    super.key,
    required this.label,
    required this.icon,
    required this.onPressed,
    this.selected = false,
    this.compact = false,
    this.iconOnly = false,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onPressed;
  final bool selected;
  final bool compact;

  /// Keeps the label available to accessibility/tooltips while hiding it from
  /// the HUD.
  final bool iconOnly;

  @override
  State<ViewportTool> createState() => _ViewportToolState();
}

class _ViewportToolState extends State<ViewportTool> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final disabled = widget.onPressed == null;
    final fg = widget.selected
        ? ViewportStyle.ink
        : (disabled
            ? ViewportStyle.muted.withValues(alpha: 0.45)
            : ViewportStyle.text);
    return Tooltip(
      message: widget.label,
      child: AnimatedScale(
        scale: _pressed ? 0.94 : 1.0,
        duration: const Duration(milliseconds: 95),
        curve: Curves.easeOutCubic,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            color: widget.selected
                ? const Color(0xF0FFFFFF)
                : (_pressed ? const Color(0x24FFFFFF) : Colors.transparent),
            boxShadow: widget.selected
                ? const [
                    BoxShadow(
                      color: Color(0x30FFFFFF),
                      blurRadius: 12,
                      offset: Offset(0, 2),
                    ),
                  ]
                : null,
          ),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: widget.onPressed == null
                  ? null
                  : () {
                      HapticFeedback.selectionClick();
                      widget.onPressed!();
                    },
              onHighlightChanged: (v) {
                if (_pressed != v) setState(() => _pressed = v);
              },
              borderRadius: BorderRadius.circular(999),
              splashColor: const Color(0x1EFFFFFF),
              highlightColor: Colors.transparent,
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: widget.iconOnly || widget.compact ? 10.5 : 13,
                  vertical: 8.5,
                ),
                child: widget.iconOnly || widget.compact
                    ? Icon(widget.icon, size: 18, color: fg)
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(widget.icon, size: 16.5, color: fg),
                          const SizedBox(width: 6.5),
                          Text(
                            widget.label,
                            style: ViewportStyle.label.copyWith(
                              color: fg,
                              fontWeight: widget.selected
                                  ? FontWeight.w700
                                  : FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Floating frosted-glass pill dock for top & bottom viewport controls.
class ViewportDock extends StatelessWidget {
  const ViewportDock({super.key, required this.tools});

  final List<Widget> tools;

  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          boxShadow: const [
            BoxShadow(
              color: Color(0x45000000),
              blurRadius: 24,
              spreadRadius: -2,
              offset: Offset(0, 8),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: ValueListenableBuilder<bool>(
            valueListenable: ViewportStyle.backdropBlurSuspended,
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: ViewportStyle.border,
                  width: 0.9,
                ),
                gradient: const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color(0x94181F2D),
                    Color(0x820B0F18),
                  ],
                ),
              ),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.all(3.5),
                child: Row(mainAxisSize: MainAxisSize.min, children: tools),
              ),
            ),
            builder: (_, suspended, inner) => suspended
                ? DecoratedBox(
                    decoration: const BoxDecoration(color: Color(0xD4121723)),
                    child: inner,
                  )
                : BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                    child: inner,
                  ),
          ),
        ),
      );
}

/// Single-row frosted glass segmented control with a smoothly sliding indicator.
class ViewportSegmentedControl extends StatelessWidget {
  const ViewportSegmentedControl({
    super.key,
    required this.items,
    required this.selected,
    required this.onSelected,
  });

  final List<(String, String)> items;
  final String selected;
  final ValueChanged<String>? onSelected;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    final idx =
        items.indexWhere((e) => e.$1 == selected).clamp(0, items.length - 1);
    final alignX =
        items.length <= 1 ? 0.0 : -1.0 + 2.0 * idx / (items.length - 1);

    return Container(
      height: 32,
      padding: const EdgeInsets.all(2.5),
      decoration: BoxDecoration(
        color: const Color(0x36000000),
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: const Color(0x1EFFFFFF), width: 0.8),
      ),
      child: Stack(
        children: [
          AnimatedAlign(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            alignment: Alignment(alignX, 0),
            child: FractionallySizedBox(
              widthFactor: 1 / items.length,
              heightFactor: 1,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: const Color(0xEEFFFFFF),
                  borderRadius: BorderRadius.circular(8.5),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x28000000),
                      blurRadius: 6,
                      offset: Offset(0, 1.5),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Row(
            children: [
              for (final (id, label) in items)
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: onSelected == null
                        ? null
                        : () {
                            if (id != selected) {
                              HapticFeedback.selectionClick();
                              onSelected!(id);
                            }
                          },
                    child: Center(
                      child: AnimatedDefaultTextStyle(
                        duration: const Duration(milliseconds: 160),
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: selected == id
                              ? FontWeight.w700
                              : FontWeight.w500,
                          letterSpacing: -0.1,
                          color: selected == id
                              ? ViewportStyle.ink
                              : ViewportStyle.text.withValues(alpha: 0.82),
                        ),
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Multi-choice frosted glass option pills.
class ViewportOptions extends StatelessWidget {
  const ViewportOptions({
    super.key,
    required this.items,
    required this.selected,
    required this.onSelected,
  });

  final List<(String, String)> items;
  final String selected;
  final ValueChanged<String>? onSelected;

  @override
  Widget build(BuildContext context) => Wrap(
        spacing: 5.5,
        runSpacing: 5.5,
        children: [
          for (final (id, label) in items)
            _GlassOptionPill(
              label: label,
              selected: selected == id,
              onTap: onSelected == null ? null : () => onSelected!(id),
            ),
        ],
      );
}

class _GlassOptionPill extends StatefulWidget {
  const _GlassOptionPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  State<_GlassOptionPill> createState() => _GlassOptionPillState();
}

class _GlassOptionPillState extends State<_GlassOptionPill> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) => AnimatedScale(
        scale: _pressed ? 0.94 : 1.0,
        duration: const Duration(milliseconds: 90),
        curve: Curves.easeOutCubic,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 170),
          curve: Curves.easeOutCubic,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            color: widget.selected
                ? const Color(0xF0FFFFFF)
                : const Color(0x1AFFFFFF),
            border: Border.all(
              color: widget.selected
                  ? const Color(0x00FFFFFF)
                  : const Color(0x20FFFFFF),
              width: 0.8,
            ),
            boxShadow: widget.selected
                ? const [
                    BoxShadow(
                      color: Color(0x24FFFFFF),
                      blurRadius: 10,
                      offset: Offset(0, 2),
                    ),
                  ]
                : null,
          ),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: widget.onTap == null
                  ? null
                  : () {
                      HapticFeedback.selectionClick();
                      widget.onTap!();
                    },
              onHighlightChanged: (v) {
                if (_pressed != v) setState(() => _pressed = v);
              },
              borderRadius: BorderRadius.circular(10),
              splashColor: const Color(0x18FFFFFF),
              highlightColor: Colors.transparent,
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6.5),
                child: Text(
                  widget.label,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight:
                        widget.selected ? FontWeight.w700 : FontWeight.w500,
                    letterSpacing: -0.1,
                    color: widget.selected
                        ? ViewportStyle.ink
                        : ViewportStyle.text.withValues(alpha: 0.92),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
}

/// Modern 120fps liquid-glass scrub-bar slider (D5 Render / Blender / VisionOS style).
///
/// Tracks finger position locally for zero-jank visual response while throttling
/// callbacks to ~60Hz and winning horizontal drags cleanly over parent scroll views.
class ViewportSlider extends StatefulWidget {
  const ViewportSlider({
    super.key,
    required this.label,
    required this.display,
    required this.value,
    required this.onChanged,
    this.min = 0,
    this.max = 1,
    this.onChangeEnd,
  });

  final String label;
  final String display;
  final double value;
  final double min;
  final double max;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeEnd;

  @override
  State<ViewportSlider> createState() => _ViewportSliderState();
}

class _ViewportSliderState extends State<ViewportSlider> {
  double? _localValue;
  bool _dragging = false;
  int _lastEmitMicros = 0;
  double _width = 1;

  double get _effectiveValue =>
      (_localValue ?? widget.value).clamp(widget.min, widget.max).toDouble();

  double get _fraction {
    final span = widget.max - widget.min;
    if (span <= 0) return 0;
    return ((_effectiveValue - widget.min) / span).clamp(0.0, 1.0);
  }

  @override
  void didUpdateWidget(covariant ViewportSlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_dragging) {
      _localValue = null;
    }
  }

  double _valueFromDx(double dx) {
    final t = (dx / _width).clamp(0.0, 1.0);
    return widget.min + (widget.max - widget.min) * t;
  }

  void _emitThrottled(double next, {bool force = false}) {
    final now = DateTime.now().microsecondsSinceEpoch;
    if (force || now - _lastEmitMicros >= 16000) {
      _lastEmitMicros = now;
      widget.onChanged?.call(next);
    }
  }

  void _startScrub(double dx) {
    if (widget.onChanged == null) return;
    HapticFeedback.selectionClick();
    final next = _valueFromDx(dx);
    setState(() {
      _dragging = true;
      _localValue = next;
    });
    _emitThrottled(next, force: true);
  }

  void _updateScrub(double dx) {
    if (widget.onChanged == null) return;
    final next = _valueFromDx(dx);
    setState(() => _localValue = next);
    _emitThrottled(next);
  }

  void _endScrub() {
    if (!_dragging) return;
    final finalValue = _effectiveValue;
    setState(() {
      _dragging = false;
      _localValue = null;
    });
    _emitThrottled(finalValue, force: true);
    widget.onChangeEnd?.call(finalValue);
  }

  @override
  Widget build(BuildContext context) {
    final disabled = widget.onChanged == null;
    final frac = _fraction;
    return Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: Semantics(
        slider: true,
        label: widget.label,
        value: widget.display,
        child: LayoutBuilder(
          builder: (context, constraints) {
            _width = constraints.maxWidth.clamp(1.0, double.infinity);
            return RawGestureDetector(
              behavior: HitTestBehavior.opaque,
              gestures: {
                HorizontalDragGestureRecognizer:
                    GestureRecognizerFactoryWithHandlers<
                        HorizontalDragGestureRecognizer>(
                  HorizontalDragGestureRecognizer.new,
                  (instance) {
                    instance.onDown = (d) {
                      if (!disabled) _startScrub(d.localPosition.dx);
                    };
                    instance.onUpdate = (d) {
                      if (!disabled) _updateScrub(d.localPosition.dx);
                    };
                    instance.onEnd = (_) => _endScrub();
                    instance.onCancel = _endScrub;
                  },
                ),
                TapGestureRecognizer:
                    GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
                  TapGestureRecognizer.new,
                  (instance) {
                    instance.onTapUp = (d) {
                      if (disabled) return;
                      final next = _valueFromDx(d.localPosition.dx);
                      HapticFeedback.selectionClick();
                      setState(() {
                        _dragging = false;
                        _localValue = null;
                      });
                      widget.onChanged?.call(next);
                      widget.onChangeEnd?.call(next);
                    };
                  },
                ),
              },
              child: AnimatedScale(
                scale: _dragging ? 1.015 : 1.0,
                duration: const Duration(milliseconds: 110),
                curve: Curves.easeOutCubic,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 140),
                  height: 36,
                  decoration: BoxDecoration(
                    color: _dragging
                        ? const Color(0x48000000)
                        : const Color(0x34000000),
                    borderRadius: BorderRadius.circular(11),
                    border: Border.all(
                      color: _dragging
                          ? const Color(0x52FFFFFF)
                          : const Color(0x1EFFFFFF),
                      width: _dragging ? 1.0 : 0.8,
                    ),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10.2),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        // Luminous liquid-glass fill bar
                        Align(
                          alignment: Alignment.centerLeft,
                          child: FractionallySizedBox(
                            widthFactor: frac,
                            heightFactor: 1,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.centerLeft,
                                  end: Alignment.centerRight,
                                  colors: _dragging
                                      ? const [
                                          Color(0x36FFFFFF),
                                          Color(0x64FFFFFF),
                                        ]
                                      : const [
                                          Color(0x26FFFFFF),
                                          Color(0x48FFFFFF),
                                        ],
                                ),
                              ),
                              child: Align(
                                alignment: Alignment.centerRight,
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 120),
                                  width: _dragging ? 2.5 : 1.5,
                                  margin:
                                      const EdgeInsets.symmetric(vertical: 6),
                                  decoration: BoxDecoration(
                                    color: _dragging
                                        ? Colors.white
                                        : const Color(0xBBFFFFFF),
                                    borderRadius: BorderRadius.circular(2),
                                    boxShadow: _dragging
                                        ? const [
                                            BoxShadow(
                                              color: Color(0x88FFFFFF),
                                              blurRadius: 8,
                                            ),
                                          ]
                                        : null,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        // Label & tabular numeric readout inside the capsule
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 11),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  widget.label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: ViewportStyle.label.copyWith(
                                    fontSize: 11.5,
                                    color: disabled
                                        ? ViewportStyle.muted
                                        : ViewportStyle.text,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                widget.display,
                                style: ViewportStyle.value.copyWith(
                                  color: _dragging
                                      ? Colors.white
                                      : ViewportStyle.text
                                          .withValues(alpha: 0.90),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
