import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'visualization_style.dart';

class ViewportLighting {
  String preset = 'daylight';
  String season = 'summer';
  double azimuth = 215;
  double altitude = 46;
  double exposure = 0;
  double cloudCover = .45;
  double haze = .40;
  double skyWarmth = .50;
  String tint = 'natural';
  double lightDensity = .45;
  double lightIntensity = 1;
  double lightWarmth = .72;
  String ground = 'site';
  bool backgroundCity = true;

  Map<String, Object> message(
          {required bool interactive, required bool rebake}) =>
      {
        'preset': preset,
        'season': season,
        'azimuthDegrees': azimuth,
        'altitudeDegrees': altitude,
        'exposureBias': exposure,
        'cloudCover': cloudCover,
        'skyHaze': haze,
        'skyWarmth': skyWarmth,
        'skyTint': tint,
        'buildingLightDensity': lightDensity,
        'buildingLightIntensity': lightIntensity,
        'buildingLightWarmth': lightWarmth,
        'reBakeShadows': rebake,
        'interactive': interactive,
      };
}

class VisualizationLightingPanel extends StatefulWidget {
  const VisualizationLightingPanel({
    super.key,
    required this.values,
    required this.exterior,
    required this.onPreview,
    required this.onCommit,
    required this.onGround,
    required this.onBackgroundCity,
  });

  final ViewportLighting values;
  final bool exterior;
  final VoidCallback onPreview;
  final ValueChanged<bool> onCommit;
  final ValueChanged<String> onGround;
  final ValueChanged<bool> onBackgroundCity;

  @override
  State<VisualizationLightingPanel> createState() => _LightingPanelState();
}

class _LightingPanelState extends State<VisualizationLightingPanel> {
  String _section = 'sun';
  ViewportLighting get _value => widget.values;
  double get _minAltitude => widget.exterior ? -12 : 12;

  void _change(VoidCallback update,
      {bool preview = false, bool shadows = false}) {
    setState(update);
    if (preview) {
      widget.onPreview();
    } else {
      widget.onCommit(shadows);
    }
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) => ViewportPanel(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: constraints.maxHeight),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Yoritish', style: ViewportStyle.title),
                      const SizedBox(height: 7),
                      ViewportOptions(
                        items: [
                          ('sun', 'Quyosh'),
                          if (widget.exterior) ...[
                            ('sky', 'Osmon'),
                            ('lights', 'Chiroqlar')
                          ],
                          ('site', 'Muhit'),
                        ],
                        selected: _section,
                        onSelected: (section) =>
                            setState(() => _section = section),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Flexible(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 190),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    transitionBuilder: (child, anim) => FadeTransition(
                      opacity: anim,
                      child: SlideTransition(
                        position: Tween<Offset>(
                          begin: const Offset(0, 0.03),
                          end: Offset.zero,
                        ).animate(anim),
                        child: child,
                      ),
                    ),
                    child: SingleChildScrollView(
                      key: ValueKey(_section),
                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
                      child: switch (_section) {
                        'sky' => _sky(),
                        'lights' => _lights(),
                        'site' => _site(),
                        _ => _sun(),
                      },
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );

  Widget _sun() => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ViewportOptions(
            items: const [
              ('daylight', 'Kunduz'),
              ('golden', 'Oltin soat'),
              ('studio', 'Studiya'),
              ('evening', 'Kechki'),
              ('night', 'Tun')
            ],
            selected: _value.preset,
            onSelected: (preset) => _change(() {
              _value.preset = preset;
              if (widget.exterior) {
                _value.altitude = switch (preset) {
                  'golden' => 7,
                  'evening' => -3.5,
                  'night' => -10.5,
                  'studio' => 56,
                  _ => 46,
                };
              }
            }, shadows: true),
          ),
          const SizedBox(height: 8),
          Center(
            child: SolarHemisphere(
              azimuth: _value.azimuth,
              altitude: _value.altitude,
              minAltitude: _minAltitude,
              onChanged: (azimuth, altitude) => _change(() {
                _value.azimuth = azimuth;
                _value.altitude = altitude;
              }, preview: true),
              onChangeEnd: () => widget.onCommit(true),
            ),
          ),
          Wrap(alignment: WrapAlignment.spaceBetween, spacing: 6, children: [
            Text('Yo‘nalish ${_value.azimuth.round()}°',
                style: ViewportStyle.detail),
            Text('Balandlik ${_value.altitude.round()}°',
                style: ViewportStyle.value),
          ]),
          const SizedBox(height: 8),
          _slider('Ekspozitsiya', _value.exposure, (v) => _value.exposure = v,
              min: -1.5,
              max: 1.5,
              display: '${_value.exposure.toStringAsFixed(1)} EV'),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: const Text('Aniq burchaklar', style: ViewportStyle.label),
            visualDensity: VisualDensity.compact,
            children: [
              _slider('Yo‘nalish', _value.azimuth, (v) => _value.azimuth = v,
                  max: 360,
                  display: '${_value.azimuth.round()}°',
                  shadows: true),
              _slider('Balandlik', _value.altitude, (v) => _value.altitude = v,
                  min: _minAltitude,
                  max: 78,
                  display: '${_value.altitude.round()}°',
                  shadows: true),
            ],
          ),
        ],
      );

  Widget _sky() => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _slider('Bulutlar', _value.cloudCover, (v) => _value.cloudCover = v),
          _slider('Ufq tumani', _value.haze, (v) => _value.haze = v),
          _slider(
              'Osmon iliqligi', _value.skyWarmth, (v) => _value.skyWarmth = v),
          const Text('Osmon tusi', style: ViewportStyle.label),
          const SizedBox(height: 6),
          ViewportOptions(
            items: const [
              ('natural', 'Tabiiy'),
              ('rose', 'Pushti'),
              ('peach', 'Shaftoli'),
              ('lavender', 'Binafsha'),
              ('cyan', 'Moviy')
            ],
            selected: _value.tint,
            onSelected: (tint) => _change(() => _value.tint = tint),
          ),
        ],
      );

  Widget _lights() => Column(children: [
        _slider('Yoniq derazalar', _value.lightDensity,
            (v) => _value.lightDensity = v),
        _slider('Chiroqlar kuchi', _value.lightIntensity,
            (v) => _value.lightIntensity = v,
            max: 2),
        _slider('Chiroqlar iliqligi', _value.lightWarmth,
            (v) => _value.lightWarmth = v),
      ]);

  Widget _site() => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Fasl', style: ViewportStyle.label),
          const SizedBox(height: 6),
          ViewportOptions(
            items: const [
              ('spring', 'Bahor'),
              ('summer', 'Yoz'),
              ('autumn', 'Kuz'),
              ('winter', 'Qish')
            ],
            selected: _value.season,
            onSelected: (season) => _change(() {
              // A season grades the scene and foliage. The solar control owns the sun angle.
              _value.season = season;
            }),
          ),
          if (widget.exterior) ...[
            const SizedBox(height: 12),
            const Text('Yer qoplami', style: ViewportStyle.label),
            const SizedBox(height: 6),
            ViewportOptions(
              items: const [
                ('site', 'Ko‘cha'),
                ('grass', 'Maysazor'),
                ('sand', 'Qum')
              ],
              selected: _value.ground,
              onSelected: (ground) {
                setState(() => _value.ground = ground);
                widget.onGround(ground);
              },
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: const Text('Orqa fon shahri', style: ViewportStyle.label),
              value: _value.backgroundCity,
              onChanged: (enabled) {
                setState(() => _value.backgroundCity = enabled);
                widget.onBackgroundCity(enabled);
              },
            ),
          ],
        ],
      );

  Widget _slider(
    String label,
    double value,
    ValueChanged<double> update, {
    double min = 0,
    double max = 1,
    String? display,
    bool shadows = false,
  }) =>
      ViewportSlider(
        label: label,
        value: value,
        min: min,
        max: max,
        display: display ?? '${(value * 100).round()}%',
        onChanged: (v) => _change(() => update(v), preview: true),
        onChangeEnd: (_) => widget.onCommit(shadows),
      );
}

/// Top projection of the sky dome, with an outer band for the sun below the horizon.
class SolarHemisphere extends StatelessWidget {
  const SolarHemisphere({
    super.key,
    required this.azimuth,
    required this.altitude,
    required this.minAltitude,
    required this.onChanged,
    required this.onChangeEnd,
  });

  static const diameter = 160.0;
  static const _radius = 64.0;
  static const _center = Offset(diameter / 2, diameter / 2);

  final double azimuth;
  final double altitude;
  final double minAltitude;
  final void Function(double azimuth, double altitude) onChanged;
  final VoidCallback onChangeEnd;

  void _update(Offset localPosition) {
    final vector = localPosition - _center;
    final direction = vector.distance < 1
        ? azimuth
        : (math.atan2(vector.dx, -vector.dy) * 180 / math.pi + 360) % 360;
    final elevation = 90 - vector.distance / _radius * 102;
    onChanged(direction, elevation.clamp(minAltitude, 78).toDouble());
  }

  @override
  Widget build(BuildContext context) => Semantics(
        label: 'Quyosh yarimshari',
        value: '${azimuth.round()}° yo‘nalish, ${altitude.round()}° balandlik',
        hint: 'Aniq sozlash uchun burchak slayderlari mavjud',
        child: RawGestureDetector(
          gestures: {
            EagerGestureRecognizer:
                GestureRecognizerFactoryWithHandlers<EagerGestureRecognizer>(
              EagerGestureRecognizer.new,
              (_) {},
            ),
          },
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: (event) => _update(event.localPosition),
            onPointerMove: (event) => _update(event.localPosition),
            onPointerUp: (_) => onChangeEnd(),
            onPointerCancel: (_) => onChangeEnd(),
            child: RepaintBoundary(
              child: CustomPaint(
                size: const Size.square(diameter),
                painter: _SolarDome(azimuth, altitude),
              ),
            ),
          ),
        ),
      );
}

class _SolarDome extends CustomPainter {
  const _SolarDome(this.azimuth, this.altitude);

  final double azimuth;
  final double altitude;

  @override
  void paint(Canvas canvas, Size size) {
    const center = SolarHemisphere._center;
    const radius = SolarHemisphere._radius;
    const horizon = radius * 90 / 102;
    const gradient = RadialGradient(
      center: Alignment(-.24, -.35),
      colors: [Color(0xFF425D76), Color(0xFF233646), Color(0xFF1B2631)],
      stops: [0, .74, 1],
    );
    canvas.drawCircle(center, radius, Paint()..color = ViewportStyle.surface);
    canvas.drawCircle(
        center,
        horizon,
        Paint()
          ..shader = gradient
              .createShader(Rect.fromCircle(center: center, radius: horizon)));
    final grid = Paint()
      ..color = ViewportStyle.muted.withValues(alpha: .24)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    for (final ring in [horizon / 3, horizon * 2 / 3, horizon, radius]) {
      canvas.drawCircle(center, ring, grid);
    }
    for (var i = 0; i < 8; i++) {
      final angle = i * math.pi / 4;
      canvas.drawLine(center,
          center + Offset(math.sin(angle), -math.cos(angle)) * horizon, grid);
    }
    final angle = azimuth * math.pi / 180;
    final marker = center +
        Offset(math.sin(angle), -math.cos(angle)) *
            ((90 - altitude) / 102 * radius);
    canvas.drawLine(center, marker,
        Paint()..color = ViewportStyle.sun.withValues(alpha: .70));
    canvas.drawCircle(
        marker, 11, Paint()..color = ViewportStyle.sun.withValues(alpha: .20));
    canvas.drawCircle(marker, 6, Paint()..color = ViewportStyle.sun);
    _label(canvas, '0°', Offset(center.dx, 6));
    _label(canvas, '90°', Offset(150, center.dy));
    _label(canvas, '180°', Offset(center.dx, 154));
    _label(canvas, '270°', Offset(10, center.dy));
  }

  void _label(Canvas canvas, String label, Offset center) {
    final painter = TextPainter(
      text: TextSpan(
          text: label,
          style: const TextStyle(color: ViewportStyle.muted, fontSize: 8)),
      textDirection: TextDirection.ltr,
    )..layout();
    painter.paint(
        canvas, center - Offset(painter.width / 2, painter.height / 2));
  }

  @override
  bool shouldRepaint(covariant _SolarDome oldDelegate) =>
      azimuth != oldDelegate.azimuth || altitude != oldDelegate.altitude;
}
