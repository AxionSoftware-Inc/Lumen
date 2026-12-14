import 'dart:ui';

import 'package:flutter/material.dart';

abstract final class ViewportStyle {
  static const panel = Color(0xCC0C1018);
  static const panelSheen = Color(0x16FFFFFF);
  static const surface = Color(0xAA161D29);
  static const surfaceHover = Color(0xCC1E2838);
  static const border = Color(0x22FFFFFF);
  static const borderStrong = Color(0x38FFFFFF);
  static const text = Color(0xFFF3F6FA);
  static const muted = Color(0xFF94A3B8);
  static const accent = Color(0xFF38BDF8);
  static const accentDeep = Color(0xFF0284C7);
  static const ink = Color(0xFF07131E);
  static const warning = Color(0xFFF87171);
  static const sun = Color(0xFFFBBF24);
  static const gap = 8.0;
  static const radius = 16.0;
  static const panelWidth = 264.0;

  static const title = TextStyle(
    fontSize: 14,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.2,
    color: text,
  );
  static const label = TextStyle(
    fontSize: 12,
    fontWeight: FontWeight.w600,
    color: text,
  );
  static const detail = TextStyle(
    fontSize: 11.5,
    color: muted,
  );
  static const value = TextStyle(
    fontSize: 11,
    fontWeight: FontWeight.w700,
    color: accent,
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
      dividerColor: border,
      chipTheme: const ChipThemeData(
        backgroundColor: surface,
        selectedColor: accent,
        side: BorderSide(color: border),
        labelStyle: detail,
        secondaryLabelStyle: TextStyle(color: ink, fontSize: 12),
      ),
      sliderTheme: base.sliderTheme.copyWith(
        trackHeight: 2.5,
        activeTrackColor: accent,
        inactiveTrackColor: const Color(0x33FFFFFF),
        thumbColor: Colors.white,
        overlayColor: accent.withValues(alpha: 0.16),
        thumbShape: const RoundSliderThumbShape(
          enabledThumbRadius: 6.5,
          elevation: 3,
        ),
      ),
    );
  }
}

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
              color: Color(0x66000000),
              blurRadius: 28,
              offset: Offset(0, 12),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(ViewportStyle.radius),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(ViewportStyle.radius),
                border: Border.all(color: ViewportStyle.border),
                gradient: const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Color(0xD8141B26),
                    Color(0xCC0B0F17),
                  ],
                ),
              ),
              child: Material(
                type: MaterialType.transparency,
                child: child,
              ),
            ),
          ),
        ),
      );
}

class ViewportTool extends StatelessWidget {
  const ViewportTool({
    super.key,
    required this.label,
    required this.icon,
    required this.onPressed,
    this.selected = false,
    this.compact = false,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onPressed;
  final bool selected;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final fg = selected ? ViewportStyle.ink : ViewportStyle.text;
    return Tooltip(
      message: label,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(11),
          gradient: selected
              ? const LinearGradient(
                  colors: [Color(0xFF38BDF8), Color(0xFF22D3EE)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                )
              : null,
          boxShadow: selected
              ? const [
                  BoxShadow(
                    color: Color(0x4438BDF8),
                    blurRadius: 12,
                    offset: Offset(0, 3),
                  ),
                ]
              : null,
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onPressed,
            borderRadius: BorderRadius.circular(11),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: compact ? 11 : 12,
                vertical: 9,
              ),
              child: compact
                  ? Icon(icon, size: 19, color: fg)
                  : Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(icon, size: 17, color: fg),
                        const SizedBox(width: 7),
                        Text(
                          label,
                          style: ViewportStyle.label.copyWith(color: fg),
                        ),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

class ViewportDock extends StatelessWidget {
  const ViewportDock({super.key, required this.tools});

  final List<Widget> tools;

  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(15),
          boxShadow: const [
            BoxShadow(
              color: Color(0x55000000),
              blurRadius: 20,
              offset: Offset(0, 8),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(15),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(15),
                border: Border.all(color: ViewportStyle.border),
                color: ViewportStyle.panel,
              ),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.all(4),
                child: Row(mainAxisSize: MainAxisSize.min, children: tools),
              ),
            ),
          ),
        ),
      );
}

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
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final (id, label) in items)
            _D5OptionPill(
              label: label,
              selected: selected == id,
              onTap: onSelected == null ? null : () => onSelected!(id),
            ),
        ],
      );
}

class _D5OptionPill extends StatefulWidget {
  const _D5OptionPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  State<_D5OptionPill> createState() => _D5OptionPillState();
}

class _D5OptionPillState extends State<_D5OptionPill> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) => AnimatedScale(
        scale: _pressed ? 0.94 : 1.0,
        duration: const Duration(milliseconds: 90),
        curve: Curves.easeOutCubic,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(9),
            gradient: widget.selected
                ? const LinearGradient(
                    colors: [Color(0xFF38BDF8), Color(0xFF0EA5E9)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  )
                : null,
            color: widget.selected ? null : ViewportStyle.surface,
            border: Border.all(
              color: widget.selected
                  ? const Color(0x00FFFFFF)
                  : ViewportStyle.border,
            ),
            boxShadow: widget.selected
                ? const [
                    BoxShadow(
                      color: Color(0x3838BDF8),
                      blurRadius: 10,
                      offset: Offset(0, 2),
                    ),
                  ]
                : null,
          ),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: widget.onTap,
              onHighlightChanged: (v) => setState(() => _pressed = v),
              borderRadius: BorderRadius.circular(9),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 9.5, vertical: 6),
                child: Text(
                  widget.label,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight:
                        widget.selected ? FontWeight.w700 : FontWeight.w500,
                    color: widget.selected
                        ? ViewportStyle.ink
                        : ViewportStyle.text,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
}

class ViewportSlider extends StatelessWidget {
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
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            Expanded(
              child: Text(
                label,
                style: ViewportStyle.label.copyWith(color: const Color(0xFFE2E8F0)),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: ViewportStyle.surface,
                borderRadius: BorderRadius.circular(7),
                border: Border.all(color: ViewportStyle.border),
              ),
              child: Text(display, style: ViewportStyle.value),
            ),
          ]),
          SizedBox(
            height: 36,
            child: Slider(
              value: value.clamp(min, max).toDouble(),
              min: min,
              max: max,
              onChanged: onChanged,
              onChangeEnd: onChangeEnd,
              semanticFormatterCallback: (_) => '$label, $display',
            ),
          ),
        ],
      );
}
