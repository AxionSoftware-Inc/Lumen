import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../domain/viewport_models.dart';
import 'visualization_interior_lights_section.dart';
import 'visualization_style.dart';

export '../../domain/viewport_models.dart' show ViewportLighting;

class VisualizationLightingPanel extends StatefulWidget {
  const VisualizationLightingPanel({
    super.key,
    required this.values,
    required this.exterior,
    this.environmentOnly = false,
    required this.onPreview,
    required this.onCommit,
    required this.onGround,
    required this.onBackgroundCity,
    this.onCityConfig,
    this.onClayRender,
    this.onInteriorBackdrop,
    this.onWind,
    this.onGrass,
    this.onTreeDensity,
    this.onTreeHeight,
    this.onTreeFamily,
    this.onLandscapeZoneMode,
    this.onClearLandscapeZone,
    this.interiorLights = const InteriorLightsSnapshot(),
    this.lightBrowseMode = false,
    this.onSetInteriorLightsMode,
    this.onToggleLightPlaceCategory,
    this.onSetLightBrowseMode,
    this.onAddLightAtCamera,
    this.onSelectInteriorLight,
    this.onUpdateInteriorLight,
    this.onUpdateInteriorLightCategory,
    this.onDuplicateInteriorLight,
    this.onDeleteInteriorLight,
    this.onClearUserLights,
  });

  final ViewportLighting values;
  final bool exterior;
  final bool environmentOnly;
  final VoidCallback onPreview;
  final ValueChanged<bool> onCommit;
  final ValueChanged<String> onGround;
  final ValueChanged<bool> onBackgroundCity;
  final ValueChanged<Map<String, Object>>? onCityConfig;
  final ValueChanged<bool>? onClayRender;
  final ValueChanged<String>? onInteriorBackdrop;
  final ValueChanged<Map<String, Object>>? onWind;
  final ValueChanged<Map<String, Object>>? onGrass;
  final ValueChanged<double>? onTreeDensity;
  final ValueChanged<double>? onTreeHeight;
  final ValueChanged<String>? onTreeFamily;
  final void Function({
    required String mode,
    required double width,
    required double grassDensity,
    required double treeDensity,
  })? onLandscapeZoneMode;
  final VoidCallback? onClearLandscapeZone;
  final InteriorLightsSnapshot interiorLights;
  final bool lightBrowseMode;
  final ValueChanged<String>? onSetInteriorLightsMode;
  final ValueChanged<String>? onToggleLightPlaceCategory;
  final ValueChanged<bool>? onSetLightBrowseMode;
  final ValueChanged<String>? onAddLightAtCamera;
  final ValueChanged<String?>? onSelectInteriorLight;
  final void Function({
    required String id,
    bool? enabled,
    bool? castShadows,
    double? intensity,
    int? kelvin,
    double? outerConeDeg,
    double? py,
  })? onUpdateInteriorLight;
  final void Function({
    required String category,
    bool? enabled,
    double? intensity,
    int? kelvin,
  })? onUpdateInteriorLightCategory;
  final ValueChanged<String>? onDuplicateInteriorLight;
  final ValueChanged<String>? onDeleteInteriorLight;
  final VoidCallback? onClearUserLights;

  @override
  State<VisualizationLightingPanel> createState() => _LightingPanelState();
}

class _LightingPanelState extends State<VisualizationLightingPanel> {
  String _section = 'sun';
  bool _showAngles = false;
  String _landscapeZoneMode = 'grass';
  double _landscapeZoneWidth = 2.4;
  double _landscapeGrassDensity = .86;
  double _landscapeTreeDensity = .45;
  ViewportLighting get _value => widget.values;
  double get _minAltitude => -12;

  void _change(VoidCallback update,
      {bool preview = false, bool shadows = false, bool animate = false}) {
    setState(() {
      _value.animate = animate;
      update();
    });
    if (preview) {
      widget.onPreview();
    } else {
      widget.onCommit(shadows);
    }
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) {
          final section = widget.environmentOnly
              ? 'site'
              : (_section == 'site' ? 'sun' : _section);
          return ViewportPanel(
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
                        Text(widget.environmentOnly ? 'Muhit' : 'Yoritish',
                            style: ViewportStyle.title),
                        if (widget.environmentOnly) ...[
                          const SizedBox(height: 3),
                          const Text('Yer, o‘t, daraxt va fon',
                              style: ViewportStyle.detail),
                        ] else ...[
                          const SizedBox(height: 8),
                          ViewportSegmentedControl(
                            items: const [
                              ('sun', 'Quyosh'),
                              ('sky', 'Osmon'),
                              ('lights', 'Chiroqlar'),
                            ],
                            selected: section,
                            onSelected: (next) =>
                                setState(() => _section = next),
                          ),
                        ],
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
                        key: ValueKey(section),
                        padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
                        child: switch (section) {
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
          );
        },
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
              _value.altitude = switch (preset) {
                'golden' => 7,
                'evening' => -3.5,
                'night' => -10.5,
                'studio' => 56,
                _ => 46,
              };
            }, shadows: true, animate: true),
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
              onTapTarget: (azimuth, altitude) => _change(() {
                _value.azimuth = azimuth;
                _value.altitude = altitude;
              }, shadows: true, animate: true),
              onChangeEnd: () {
                _value.animate = false;
                widget.onCommit(true);
              },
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
          if (widget.onClayRender != null)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: const Text('Oq maket (Clay)', style: ViewportStyle.label),
              value: _value.clayRender,
              onChanged: (enabled) {
                setState(() => _value.clayRender = enabled);
                widget.onClayRender!(enabled);
              },
            ),
          InkWell(
            onTap: () => setState(() => _showAngles = !_showAngles),
            borderRadius: BorderRadius.circular(10),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
              child: Row(
                children: [
                  const Expanded(
                    child: Text('Aniq burchaklar', style: ViewportStyle.detail),
                  ),
                  AnimatedRotation(
                    turns: _showAngles ? 0.5 : 0.0,
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOutCubic,
                    child: const Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 18,
                      color: ViewportStyle.muted,
                    ),
                  ),
                ],
              ),
            ),
          ),
          AnimatedCrossFade(
            duration: const Duration(milliseconds: 200),
            sizeCurve: Curves.easeOutCubic,
            crossFadeState: _showAngles
                ? CrossFadeState.showSecond
                : CrossFadeState.showFirst,
            firstChild: const SizedBox.shrink(),
            secondChild: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Column(
                children: [
                  _slider(
                      'Yo‘nalish', _value.azimuth, (v) => _value.azimuth = v,
                      max: 360,
                      display: '${_value.azimuth.round()}°',
                      shadows: true),
                  _slider(
                      'Balandlik', _value.altitude, (v) => _value.altitude = v,
                      min: _minAltitude,
                      max: 78,
                      display: '${_value.altitude.round()}°',
                      shadows: true),
                ],
              ),
            ),
          ),
        ],
      );

  String _windCompass(double deg) {
    final d = ((deg % 360) + 360) % 360;
    const dirs = ['Sh', 'Sh-Shq', 'Shq', 'J-Shq', 'J', 'J-G‘', 'G‘', 'Sh-G‘'];
    return '${d.round()}° ${dirs[((d + 22.5) ~/ 45) % 8]}';
  }

  void _emitWind() {
    widget.onWind?.call({
      'strength': _value.windStrength,
      'directionDegrees': _value.windDirection,
      'gustiness': _value.windGustiness,
    });
  }

  Widget _sky() => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Osmon manbasi', style: ViewportStyle.sectionLabel),
          const SizedBox(height: 6),
          ViewportOptions(
            items: const [
              ('procedural', 'Procedural'),
              ('daylight_hdr', 'Daylight HDRI'),
              ('studio_hdr', 'Studio HDRI'),
            ],
            selected: _value.hdri,
            onSelected: (hdri) =>
                _change(() => _value.hdri = hdri, shadows: true, animate: true),
          ),
          const SizedBox(height: 6),
          Text(
            _value.hdri == 'procedural'
                ? 'Fotorealistik procedural osmon, fasl va vaqt bilan avtomatik o‘zgaradi.'
                : 'HDRI fon, reflection va atrof-muhit yoritishini birgalikda almashtiradi.',
            style: ViewportStyle.detail,
          ),
          const SizedBox(height: 14),
          if (_value.hdri == 'procedural') ...[
            _slider(
                'Bulutlar', _value.cloudCover, (v) => _value.cloudCover = v),
            _slider('Ufq tumani', _value.haze, (v) => _value.haze = v),
            _slider('Osmon iliqligi', _value.skyWarmth,
                (v) => _value.skyWarmth = v),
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
              onSelected: (tint) =>
                  _change(() => _value.tint = tint, animate: true),
            ),
          ],
          if (widget.exterior) ...[
            const SizedBox(height: 12),
            const Text('Shamol', style: ViewportStyle.sectionLabel),
            const SizedBox(height: 4),
            ViewportSlider(
              label: 'Kuchi',
              value: _value.windStrength,
              min: 0.0,
              max: 1.0,
              display: '${(_value.windStrength * 100).round()}%',
              onChanged: (v) {
                setState(() => _value.windStrength = v);
                _emitWind();
              },
              onChangeEnd: (_) => _emitWind(),
            ),
            ViewportSlider(
              label: 'Yo‘nalishi',
              value: _value.windDirection,
              min: 0.0,
              max: 360.0,
              display: _windCompass(_value.windDirection),
              onChanged: (v) {
                setState(() => _value.windDirection = v);
                _emitWind();
              },
              onChangeEnd: (_) => _emitWind(),
            ),
            ViewportSlider(
              label: 'Tabiiy esish',
              value: _value.windGustiness,
              min: 0.0,
              max: 1.0,
              display: '${(_value.windGustiness * 100).round()}%',
              onChanged: (v) {
                setState(() => _value.windGustiness = v);
                _emitWind();
              },
              onChangeEnd: (_) => _emitWind(),
            ),
          ],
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
        if (!widget.exterior && onSetInteriorLightsModeNotNull)
          VisualizationInteriorLightsSection(
            snapshot: widget.interiorLights,
            browseMode: widget.lightBrowseMode,
            onModeChanged: widget.onSetInteriorLightsMode!,
            onTogglePlaceCategory: widget.onToggleLightPlaceCategory!,
            onBrowseModeChanged: widget.onSetLightBrowseMode!,
            onAddAtCamera: widget.onAddLightAtCamera!,
            onSelectLight: widget.onSelectInteriorLight!,
            onUpdateLight: widget.onUpdateInteriorLight!,
            onUpdateCategory: widget.onUpdateInteriorLightCategory!,
            onDuplicateLight: widget.onDuplicateInteriorLight!,
            onDeleteLight: widget.onDeleteInteriorLight!,
            onClearUserLights: widget.onClearUserLights!,
          ),
      ]);

  bool get onSetInteriorLightsModeNotNull =>
      widget.onSetInteriorLightsMode != null &&
      widget.onToggleLightPlaceCategory != null &&
      widget.onSetLightBrowseMode != null &&
      widget.onAddLightAtCamera != null &&
      widget.onSelectInteriorLight != null &&
      widget.onUpdateInteriorLight != null &&
      widget.onUpdateInteriorLightCategory != null &&
      widget.onDuplicateInteriorLight != null &&
      widget.onDeleteInteriorLight != null &&
      widget.onClearUserLights != null;

  Widget _site() => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Fasl', style: ViewportStyle.sectionLabel),
          const SizedBox(height: 6),
          ViewportSegmentedControl(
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
            }, animate: true),
          ),
          const SizedBox(height: 12),
          if (!widget.exterior) ...[
            const Text('Deraza orti muhiti', style: ViewportStyle.sectionLabel),
            const SizedBox(height: 6),
            ViewportOptions(
              items: const [
                ('garden', 'Bog‘'),
                ('city', 'Shahar'),
                ('mountain', 'Tog‘'),
                ('highrise', 'Baland qavat'),
                ('overcast', 'Bulutli'),
              ],
              selected: _value.interiorBackdrop,
              onSelected: (mode) {
                setState(() => _value.interiorBackdrop = mode);
                widget.onInteriorBackdrop?.call(mode);
              },
            ),
          ] else ...[
            const Text('Yer qoplami', style: ViewportStyle.sectionLabel),
            const SizedBox(height: 6),
            ViewportSegmentedControl(
              items: const [
                ('site', 'Ko‘cha'),
                ('grass', 'Maysazor'),
                ('sand', 'Qum'),
                ('rock', 'Toshloq'),
                ('clay', 'Loy'),
                ('soil', 'Tuproq'),
              ],
              selected: _value.ground,
              onSelected: (ground) {
                setState(() => _value.ground = ground);
                widget.onGround(ground);
              },
            ),
            if (_value.ground != 'sand') ...[
              const SizedBox(height: 8),
              ViewportSlider(
                label: 'Daraxtlar soni',
                value: _value.treeDensity,
                min: 0.0,
                max: 1.0,
                display: '${(_value.treeDensity * 100).round()}%',
                onChanged: (v) {
                  setState(() => _value.treeDensity = v);
                  widget.onTreeDensity?.call(v);
                },
                onChangeEnd: (v) => widget.onTreeDensity?.call(v),
              ),
              if (_value.treeDensity > 0.01) ...[
                ViewportSlider(
                  label: 'Daraxt balandligi',
                  value: _value.treeHeight,
                  min: 0.45,
                  max: 2.4,
                  display: '${_value.treeHeight.toStringAsFixed(1)}×',
                  onChanged: (v) {
                    setState(() => _value.treeHeight = v);
                    widget.onTreeHeight?.call(v);
                  },
                  onChangeEnd: (v) => widget.onTreeHeight?.call(v),
                ),
                const SizedBox(height: 4),
                const Text('Daraxt oilasi', style: ViewportStyle.sectionLabel),
                const SizedBox(height: 6),
                ViewportOptions(
                  items: const [
                    ('mixed', 'Aralash'),
                    ('oak', 'Eman'),
                    ('pine', 'Qarag‘ay'),
                    ('cypress', 'Sarv'),
                    ('birch', 'Oq qayin'),
                    ('maple', 'Chinor'),
                    ('spruce', 'Yel'),
                    ('cedar', 'Kedr'),
                    ('willow', 'Tol'),
                    ('acacia', 'Akatsiya'),
                    ('palm', 'Palma'),
                  ],
                  selected: _value.treeFamily,
                  onSelected: (family) {
                    setState(() => _value.treeFamily = family);
                    widget.onTreeFamily?.call(family);
                  },
                ),
                const SizedBox(height: 6),
              ],
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: const Text('Jonli o‘tloq (ufqqacha tebranadi)',
                    style: ViewportStyle.label),
                value: _value.grassEnabled,
                onChanged: (enabled) {
                  setState(() => _value.grassEnabled = enabled);
                  _emitGrass();
                },
              ),
              if (_value.grassEnabled) ...[
                ViewportSlider(
                  label: 'Zichlik',
                  value: _value.grassDensity,
                  min: 0.0,
                  max: 1.0,
                  display: '${(_value.grassDensity * 100).round()}%',
                  onChanged: (v) {
                    // The tablet hit area ends a few pixels before the panel edge;
                    // make the final 3% an explicit 100% state so full density is
                    // reachable and always means a continuous meadow.
                    final normalized = v >= 0.97 ? 1.0 : v;
                    setState(() => _value.grassDensity = normalized);
                    _emitGrass();
                  },
                  onChangeEnd: (_) => _emitGrass(),
                ),
                ViewportSlider(
                  label: 'Balandlik',
                  value: _value.grassHeight,
                  min: 0.4,
                  max: 2.2,
                  display: '${_value.grassHeight.toStringAsFixed(1)}×',
                  onChanged: (v) {
                    setState(() => _value.grassHeight = v);
                    _emitGrass();
                  },
                  onChangeEnd: (_) => _emitGrass(),
                ),
                ViewportSlider(
                  label: 'Quriqlik',
                  value: _value.grassDryness,
                  min: 0.0,
                  max: 1.0,
                  display: '${(_value.grassDryness * 100).round()}%',
                  onChanged: (v) {
                    setState(() => _value.grassDryness = v);
                    _emitGrass();
                  },
                  onChangeEnd: (_) => _emitGrass(),
                ),
              ],
              const SizedBox(height: 14),
              const Text('Landshaft zonasi', style: ViewportStyle.sectionLabel),
              const SizedBox(height: 5),
              const Text(
                'Uy maketida aniq yo‘lak yoki zona chizing. O‘t va daraxtlar faqat chizilgan yo‘nalishda paydo bo‘ladi.',
                style: ViewportStyle.detail,
              ),
              const SizedBox(height: 7),
              ViewportSegmentedControl(
                items: const [
                  ('grass', 'O‘t'),
                  ('trees', 'Daraxt'),
                  ('both', 'O‘t + daraxt'),
                ],
                selected: _landscapeZoneMode,
                onSelected: (mode) => setState(() => _landscapeZoneMode = mode),
              ),
              ViewportSlider(
                label: 'Zona kengligi',
                value: _landscapeZoneWidth,
                min: 0.5,
                max: 10.0,
                display: '${_landscapeZoneWidth.toStringAsFixed(1)} m',
                onChanged: (v) => setState(() => _landscapeZoneWidth = v),
              ),
              if (_landscapeZoneMode != 'trees')
                ViewportSlider(
                  label: 'O‘t zichligi',
                  value: _landscapeGrassDensity,
                  min: 0.15,
                  max: 1.0,
                  display: '${(_landscapeGrassDensity * 100).round()}%',
                  onChanged: (v) => setState(() => _landscapeGrassDensity = v),
                ),
              if (_landscapeZoneMode != 'grass')
                ViewportSlider(
                  label: 'Daraxt zichligi',
                  value: _landscapeTreeDensity,
                  min: 0.05,
                  max: 1.0,
                  display: '${(_landscapeTreeDensity * 100).round()}%',
                  onChanged: (v) => setState(() => _landscapeTreeDensity = v),
                ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: widget.onLandscapeZoneMode == null
                          ? null
                          : () => widget.onLandscapeZoneMode!(
                                mode: _landscapeZoneMode,
                                width: _landscapeZoneWidth,
                                grassDensity: _landscapeGrassDensity,
                                treeDensity: _landscapeTreeDensity,
                              ),
                      icon: const Icon(Icons.gesture_rounded, size: 16),
                      label: const Text('Path chizish'),
                    ),
                  ),
                  const SizedBox(width: 6),
                  IconButton(
                    tooltip: 'Zonani tozalash',
                    onPressed: widget.onClearLandscapeZone,
                    icon: const Icon(Icons.clear_rounded),
                  ),
                ],
              ),
            ],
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
            if (_value.backgroundCity) ...[
              ViewportSlider(
                label: 'Bino balandligi',
                value: _value.cityHeightScale,
                min: 0.4,
                max: 2.2,
                display: '${(_value.cityHeightScale * 100).round()}%',
                onChanged: (v) => setState(() => _value.cityHeightScale = v),
                onChangeEnd: (_) => _emitCityConfig(),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title:
                    const Text('Magistral yo‘llar', style: ViewportStyle.label),
                value: _value.cityRoads,
                onChanged: (enabled) {
                  setState(() => _value.cityRoads = enabled);
                  _emitCityConfig();
                },
              ),
              if (_value.cityRoads)
                ViewportSlider(
                  label: 'Ko‘cha chiroqlari',
                  value: _value.cityStreetLights,
                  min: 0.0,
                  max: 2.0,
                  display: '${(_value.cityStreetLights * 100).round()}%',
                  onChanged: (v) {
                    setState(() => _value.cityStreetLights = v);
                    _emitCityConfig();
                  },
                  onChangeEnd: (_) => _emitCityConfig(),
                ),
            ],
          ],
        ],
      );

  void _emitCityConfig() {
    widget.onCityConfig?.call({
      'heightScale': _value.cityHeightScale,
      'roadsEnabled': _value.cityRoads,
      'streetLightIntensity': _value.cityStreetLights,
    });
  }

  void _emitGrass() {
    widget.onGrass?.call({
      'enabled': _value.grassEnabled,
      'density': _value.grassDensity,
      'heightScale': _value.grassHeight,
      'dryness': _value.grassDryness,
    });
  }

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
        onChangeEnd: (_) {
          _value.animate = false;
          widget.onCommit(shadows);
        },
      );
}

/// Top projection of the sky dome, with an outer band for the sun below the horizon.
class SolarHemisphere extends StatefulWidget {
  const SolarHemisphere({
    super.key,
    required this.azimuth,
    required this.altitude,
    required this.minAltitude,
    required this.onChanged,
    required this.onChangeEnd,
    this.onTapTarget,
  });

  static const diameter = 160.0;
  static const _radius = 64.0;
  static const _center = Offset(diameter / 2, diameter / 2);

  final double azimuth;
  final double altitude;
  final double minAltitude;
  final void Function(double azimuth, double altitude) onChanged;
  final void Function(double azimuth, double altitude)? onTapTarget;
  final VoidCallback onChangeEnd;

  @override
  State<SolarHemisphere> createState() => _SolarHemisphereState();
}

class _SolarHemisphereState extends State<SolarHemisphere>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1050),
  );
  late final Animation<double> _curve = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeInOutCubic,
  );

  late double _fromAz = widget.azimuth;
  late double _toAz = widget.azimuth;
  late double _fromAlt = widget.altitude;
  late double _toAlt = widget.altitude;

  bool _dragging = false;
  Offset? _downPos;
  bool _movedBeyondSlop = false;

  double get _currentAz {
    if (!_controller.isAnimating) return _toAz;
    final delta = ((_toAz - _fromAz + 540) % 360 + 360) % 360 - 180;
    return (_fromAz + delta * _curve.value + 360) % 360;
  }

  double get _currentAlt {
    if (!_controller.isAnimating) return _toAlt;
    return _fromAlt + (_toAlt - _fromAlt) * _curve.value;
  }

  @override
  void didUpdateWidget(covariant SolarHemisphere oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_dragging) {
      _fromAz = widget.azimuth;
      _toAz = widget.azimuth;
      _fromAlt = widget.altitude;
      _toAlt = widget.altitude;
      return;
    }
    final azDelta =
        (((widget.azimuth - _toAz + 540) % 360 + 360) % 360 - 180).abs();
    final altDelta = (widget.altitude - _toAlt).abs();
    if (azDelta > 0.4 || altDelta > 0.3) {
      _fromAz = _currentAz;
      _fromAlt = _currentAlt;
      _toAz = widget.azimuth;
      _toAlt = widget.altitude;
      final bigJump = altDelta >= 12 || azDelta >= 30;
      _controller.duration = Duration(milliseconds: bigJump ? 1100 : 520);
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  (double, double) _coordsFor(Offset localPosition) {
    final vector = localPosition - SolarHemisphere._center;
    final direction = vector.distance < 1
        ? _currentAz
        : (math.atan2(vector.dx, -vector.dy) * 180 / math.pi + 360) % 360;
    final elevation = 90 - vector.distance / SolarHemisphere._radius * 102;
    return (direction, elevation.clamp(widget.minAltitude, 78).toDouble());
  }

  @override
  Widget build(BuildContext context) => Semantics(
        label: 'Quyosh yarimshari',
        value:
            '${widget.azimuth.round()}° yo‘nalish, ${widget.altitude.round()}° balandlik',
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
            onPointerDown: (event) {
              _downPos = event.localPosition;
              _movedBeyondSlop = false;
              _dragging = false;
            },
            onPointerMove: (event) {
              final down = _downPos;
              if (!_movedBeyondSlop &&
                  down != null &&
                  (event.localPosition - down).distance > 6) {
                _movedBeyondSlop = true;
                _dragging = true;
                _controller.stop();
              }
              if (_dragging) {
                final (az, alt) = _coordsFor(event.localPosition);
                _fromAz = az;
                _toAz = az;
                _fromAlt = alt;
                _toAlt = alt;
                widget.onChanged(az, alt);
              }
            },
            onPointerUp: (event) {
              if (_dragging) {
                _dragging = false;
                widget.onChangeEnd();
              } else {
                final (az, alt) = _coordsFor(event.localPosition);
                if (widget.onTapTarget != null) {
                  widget.onTapTarget!(az, alt);
                } else {
                  widget.onChanged(az, alt);
                  widget.onChangeEnd();
                }
              }
              _downPos = null;
            },
            onPointerCancel: (_) {
              if (_dragging) {
                _dragging = false;
                widget.onChangeEnd();
              }
              _downPos = null;
            },
            child: RepaintBoundary(
              child: AnimatedBuilder(
                animation: _controller,
                builder: (_, __) => CustomPaint(
                  size: const Size.square(SolarHemisphere.diameter),
                  painter: _SolarDome(_currentAz, _currentAlt),
                ),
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

    // Smoothly shift sky dome tint across Day -> Golden Hour -> Dusk -> Night.
    final dayT = ((altitude - 4) / 28).clamp(0.0, 1.0);
    final goldenT = (1.0 - ((altitude - 6).abs() / 16)).clamp(0.0, 1.0);
    final nightT = ((-altitude + 2) / 14).clamp(0.0, 1.0);

    Color topColor = Color.lerp(
      const Color(0xFF1D2944),
      const Color(0xFF466B92),
      dayT,
    )!;
    topColor = Color.lerp(topColor, const Color(0xFFB36D3E), goldenT * 0.65)!;
    topColor = Color.lerp(topColor, const Color(0xFF121A2C), nightT * 0.85)!;

    Color midColor = Color.lerp(
      const Color(0xFF151E31),
      const Color(0xFF233646),
      dayT,
    )!;
    midColor = Color.lerp(midColor, const Color(0xFF48313D), goldenT * 0.55)!;
    midColor = Color.lerp(midColor, const Color(0xFF0E1422), nightT * 0.80)!;

    final gradient = RadialGradient(
      center: const Alignment(-.24, -.35),
      colors: [topColor, midColor, const Color(0xFF151E28)],
      stops: const [0, .74, 1],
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
    final markerColor = Color.lerp(
      ViewportStyle.sun,
      const Color(0xFF9AC4FF),
      nightT,
    )!;
    canvas.drawLine(
        center, marker, Paint()..color = markerColor.withValues(alpha: .70));
    canvas.drawCircle(
        marker, 15, Paint()..color = markerColor.withValues(alpha: .12));
    canvas.drawCircle(
        marker, 10, Paint()..color = markerColor.withValues(alpha: .26));
    canvas.drawCircle(marker, 5.5, Paint()..color = markerColor);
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
