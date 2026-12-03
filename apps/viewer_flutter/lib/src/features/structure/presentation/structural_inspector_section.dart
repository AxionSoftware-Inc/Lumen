import 'package:flutter/material.dart';

import '../../../core/application/render_scene/render_scene_models.dart';
import '../../../core/domain/units/project_unit_settings.dart';
import '../../authoring/application/authoring_command_service.dart';
import '../../elements/application/element_parameter_values.dart';
import '../../elements/application/parameters/linear_element_parameters.dart';
import '../../viewer/presentation/inspector/numeric_field.dart';
import '../domain/structural_presets.dart';

/// Interactive Inspector panel for Structural Columns and Beams.
class StructuralInspectorSection extends StatefulWidget {
  const StructuralInspectorSection({
    super.key,
    required this.object,
    required this.scene,
    required this.units,
    required this.commands,
    required this.onApplied,
  });

  final RenderSceneObject object;
  final RenderScene scene;
  final ProjectUnitSettings units;
  final AuthoringCommandService commands;
  final Future<void> Function(RenderSceneLoadResult result, String message)
      onApplied;

  @override
  State<StructuralInspectorSection> createState() =>
      _StructuralInspectorSectionState();
}

class _StructuralInspectorSectionState
    extends State<StructuralInspectorSection> {
  late final TextEditingController _widthCtrl;
  late final TextEditingController _depthCtrl;
  late final TextEditingController _heightCtrl;
  late final TextEditingController _offsetCtrl;
  late final TextEditingController _startCutbackCtrl;
  late final TextEditingController _endCutbackCtrl;
  late BeamVerticalJustificationOption _justification;
  bool _busy = false;

  bool get _isColumn => widget.object.kindKey == 'column';

  @override
  void initState() {
    super.initState();
    _widthCtrl = TextEditingController();
    _depthCtrl = TextEditingController();
    _heightCtrl = TextEditingController();
    _offsetCtrl = TextEditingController();
    _startCutbackCtrl = TextEditingController();
    _endCutbackCtrl = TextEditingController();
    _syncFromObject();
  }

  @override
  void didUpdateWidget(covariant StructuralInspectorSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.object.elementId != widget.object.elementId ||
        oldWidget.object.revision != widget.object.revision ||
        oldWidget.units.length != widget.units.length) {
      _syncFromObject();
    }
  }

  void _syncFromObject() {
    final params = LinearElementParameters.fromObject(widget.object);
    _widthCtrl.text = widget.units.formatLength(
      params.widthMeters ??
          (_isColumn
              ? StructuralPresets.defaultColumnWidthMeters
              : StructuralPresets.defaultBeamWidthMeters),
      withUnit: false,
    );
    _depthCtrl.text = widget.units.formatLength(
      params.depthMeters ?? StructuralPresets.defaultColumnDepthMeters,
      withUnit: false,
    );
    _heightCtrl.text = widget.units.formatLength(
      params.heightMeters ??
          (_isColumn ? 3.20 : StructuralPresets.defaultBeamHeightMeters),
      withUnit: false,
    );
    _offsetCtrl.text = widget.units.formatLength(
      params.elevationOffsetMeters,
      withUnit: false,
    );
    _startCutbackCtrl.text = widget.units.formatLength(
      params.startCutbackMeters,
      withUnit: false,
    );
    _endCutbackCtrl.text = widget.units.formatLength(
      params.endCutbackMeters,
      withUnit: false,
    );
    _justification = params.verticalJustification;
  }

  @override
  void dispose() {
    _widthCtrl.dispose();
    _depthCtrl.dispose();
    _heightCtrl.dispose();
    _offsetCtrl.dispose();
    _startCutbackCtrl.dispose();
    _endCutbackCtrl.dispose();
    super.dispose();
  }

  double? _parseLength(String raw) {
    final parsed = double.tryParse(raw.trim().replaceAll(',', '.'));
    if (parsed == null || !parsed.isFinite) return null;
    return widget.units.toMeters(parsed);
  }

  Future<void> _commitColumn({
    double? widthMeters,
    double? depthMeters,
    double? heightMeters,
  }) async {
    final elementId = widget.object.elementId;
    if (elementId == null || _busy) return;
    final w = widthMeters ?? _parseLength(_widthCtrl.text);
    final d = depthMeters ?? _parseLength(_depthCtrl.text);
    final h = heightMeters ?? _parseLength(_heightCtrl.text);
    if (w == null || d == null || h == null || w <= 0 || d <= 0 || h <= 0) {
      return;
    }
    setState(() => _busy = true);
    try {
      final res = await widget.commands.updateColumn(
        columnId: elementId,
        widthMeters: w,
        depthMeters: d,
        heightMeters: h,
      );
      await widget.onApplied(res, 'Ustun o‘lchamlari yangilandi.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _commitBeam({
    double? widthMeters,
    double? heightMeters,
    double? elevationOffsetMeters,
    BeamVerticalJustificationOption? justification,
  }) async {
    final elementId = widget.object.elementId;
    if (elementId == null || _busy) return;
    final params = LinearElementParameters.fromObject(widget.object);
    final sx = params.startX;
    final sy = params.startY;
    final ex = params.endX;
    final ey = params.endY;
    if (sx == null || sy == null || ex == null || ey == null) return;
    final w = widthMeters ?? _parseLength(_widthCtrl.text);
    final h = heightMeters ?? _parseLength(_heightCtrl.text);
    final offset = elevationOffsetMeters ?? _parseLength(_offsetCtrl.text) ?? 0;
    final just = justification ?? _justification;
    if (w == null || h == null || w <= 0 || h <= 0) return;

    setState(() => _busy = true);
    try {
      final res = await widget.commands.updateBeam(
        beamId: elementId,
        start: RenderScenePoint(x: sx, y: sy, z: 0),
        end: RenderScenePoint(x: ex, y: ey, z: 0),
        widthMeters: w,
        heightMeters: h,
        elevationOffsetMeters: offset,
        verticalJustification: just.value,
      );
      await widget.onApplied(res, 'Balka sozlamalari yangilandi.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _commitCutbacks() async {
    final elementId = widget.object.elementId;
    if (elementId == null || _busy) return;
    final s = _parseLength(_startCutbackCtrl.text);
    final e = _parseLength(_endCutbackCtrl.text);
    if (s == null || e == null || s < 0 || e < 0) return;
    setState(() => _busy = true);
    try {
      final res = await widget.commands.setBeamCutbacks(
        beamId: elementId,
        startCutbackMeters: s,
        endCutbackMeters: e,
      );
      await widget.onApplied(res, 'Balka kesimi (coping) yangilandi.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _readOnlyRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(label, style: const TextStyle(fontSize: 12)),
          ),
          Text(
            value,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final params = LinearElementParameters.fromObject(widget.object);
    final level = widget.scene.levelById(widget.object.levelId);
    final familyName = elementParameterText(widget.object, 'property.family_name');
    final familyType =
        elementParameterText(widget.object, 'property.family_type_name');
    final unitSym = widget.units.lengthSymbol;
    final theme = Theme.of(context);

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(
                  _isColumn
                      ? Icons.view_column_outlined
                      : Icons.horizontal_rule,
                  size: 18,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _isColumn
                        ? 'Strukturaviy ustun (Column)'
                        : 'Strukturaviy balka (Beam)',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              'TEZ KESIM (PRESETLAR)',
              style: theme.textTheme.labelSmall?.copyWith(
                fontWeight: FontWeight.w700,
                letterSpacing: 0.4,
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: _isColumn
                  ? StructuralPresets.columnPresets
                      .map(
                        (preset) => ActionChip(
                          label: Text(
                            preset.label,
                            style: const TextStyle(fontSize: 11.5),
                          ),
                          visualDensity: VisualDensity.compact,
                          onPressed: _busy
                              ? null
                              : () {
                                  _widthCtrl.text = widget.units.formatLength(
                                    preset.widthMeters,
                                    withUnit: false,
                                  );
                                  _depthCtrl.text = widget.units.formatLength(
                                    preset.depthMeters,
                                    withUnit: false,
                                  );
                                  _commitColumn(
                                    widthMeters: preset.widthMeters,
                                    depthMeters: preset.depthMeters,
                                  );
                                },
                        ),
                      )
                      .toList(growable: false)
                  : StructuralPresets.beamPresets
                      .map(
                        (preset) => ActionChip(
                          label: Text(
                            preset.label,
                            style: const TextStyle(fontSize: 11.5),
                          ),
                          visualDensity: VisualDensity.compact,
                          onPressed: _busy
                              ? null
                              : () {
                                  _widthCtrl.text = widget.units.formatLength(
                                    preset.widthMeters,
                                    withUnit: false,
                                  );
                                  _heightCtrl.text = widget.units.formatLength(
                                    preset.heightMeters,
                                    withUnit: false,
                                  );
                                  _commitBeam(
                                    widthMeters: preset.widthMeters,
                                    heightMeters: preset.heightMeters,
                                  );
                                },
                        ),
                      )
                      .toList(growable: false),
            ),
            const SizedBox(height: 10),
            if (_isColumn) ...<Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: NumericField(
                      label: 'Kenglik ($unitSym)',
                      controller: _widthCtrl,
                      onChanged: (_) {},
                      onEditingComplete: _commitColumn,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: NumericField(
                      label: 'Chuqurlik ($unitSym)',
                      controller: _depthCtrl,
                      onChanged: (_) {},
                      onEditingComplete: _commitColumn,
                    ),
                  ),
                ],
              ),
              NumericField(
                label: 'Balandlik ($unitSym)',
                controller: _heightCtrl,
                onChanged: (_) {},
                onEditingComplete: _commitColumn,
              ),
            ] else ...<Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: NumericField(
                      label: 'Kenglik ($unitSym)',
                      controller: _widthCtrl,
                      onChanged: (_) {},
                      onEditingComplete: _commitBeam,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: NumericField(
                      label: 'Balandlik ($unitSym)',
                      controller: _heightCtrl,
                      onChanged: (_) {},
                      onEditingComplete: _commitBeam,
                    ),
                  ),
                ],
              ),
              NumericField(
                label: 'Vertikal siljish ($unitSym)',
                controller: _offsetCtrl,
                onChanged: (_) {},
                onEditingComplete: _commitBeam,
              ),
              Text(
                'VERTIKAL JOYLASHTIRISH',
                style: theme.textTheme.labelSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.4,
                ),
              ),
              const SizedBox(height: 6),
              SegmentedButton<BeamVerticalJustificationOption>(
                showSelectedIcon: false,
                style: ButtonStyle(
                  visualDensity: VisualDensity.compact,
                  textStyle: WidgetStateProperty.all(
                    const TextStyle(fontSize: 11.5),
                  ),
                ),
                segments: BeamVerticalJustificationOption.values
                    .map(
                      (option) => ButtonSegment<BeamVerticalJustificationOption>(
                        value: option,
                        label: Text(option.label),
                      ),
                    )
                    .toList(growable: false),
                selected: <BeamVerticalJustificationOption>{_justification},
                onSelectionChanged: _busy
                    ? null
                    : (selection) {
                        final next = selection.first;
                        setState(() => _justification = next);
                        _commitBeam(justification: next);
                      },
              ),
              const SizedBox(height: 10),
              Row(
                children: <Widget>[
                  Expanded(
                    child: NumericField(
                      label: 'Bosh kesim ($unitSym)',
                      controller: _startCutbackCtrl,
                      onChanged: (_) {},
                      onEditingComplete: _commitCutbacks,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: NumericField(
                      label: 'Oxir kesim ($unitSym)',
                      controller: _endCutbackCtrl,
                      onChanged: (_) {},
                      onEditingComplete: _commitCutbacks,
                    ),
                  ),
                ],
              ),
            ],
            const Divider(height: 14),
            if (familyName != null) _readOnlyRow('Family', familyName),
            if (familyType != null) _readOnlyRow('Type', familyType),
            _readOnlyRow(
              'Qavat (Level)',
              level?.name ??
                  (widget.object.levelId != null
                      ? 'Qavat ${widget.object.levelId}'
                      : '-'),
            ),
            if (!_isColumn && params.lengthMeters != null)
              _readOnlyRow(
                'Uzunlik ($unitSym)',
                widget.units.formatLength(params.lengthMeters!),
              ),
            if (params.volumeCubicMeters != null &&
                params.volumeCubicMeters! > 0)
              _readOnlyRow(
                'Hajm (m³)',
                '${params.volumeCubicMeters!.toStringAsFixed(3)} m³',
              ),
          ],
        ),
      ),
    );
  }
}
