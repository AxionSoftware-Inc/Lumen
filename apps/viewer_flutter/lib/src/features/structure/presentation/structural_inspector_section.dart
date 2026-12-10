import 'package:flutter/material.dart';

import '../../../core/application/render_scene/render_scene_models.dart';
import '../../../core/domain/units/project_unit_settings.dart';
import '../../authoring/application/authoring_command_service.dart';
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
    _justification = params.verticalJustification;
  }

  @override
  void dispose() {
    _widthCtrl.dispose();
    _depthCtrl.dispose();
    _heightCtrl.dispose();
    _offsetCtrl.dispose();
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
    final unitSym = widget.units.lengthSymbol;
    final theme = Theme.of(context);

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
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

            ],
            const Divider(height: 14),
            _readOnlyRow(
              'Qavat',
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

          ],
        ),
      ),
    );
  }
}
