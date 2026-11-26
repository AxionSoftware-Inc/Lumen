part of '../../property_editor.dart';

class _RoofPropertiesSection extends StatefulWidget {
  const _RoofPropertiesSection({
    required this.object,
    required this.scene,
    required this.units,
    required this.commands,
    required this.onApplied,
    this.onEditBoundary,
  });
  final RenderSceneObject object;
  final RenderScene scene;
  final ProjectUnitSettings units;
  final AuthoringCommandService commands;
  final ApplyInspectorResult onApplied;
  final ValueChanged<RenderSceneObject>? onEditBoundary;

  @override
  State<_RoofPropertiesSection> createState() => _RoofPropertiesSectionState();
}

class _RoofPropertiesSectionState extends State<_RoofPropertiesSection> {
  late int _assemblyId;
  late int _roofType;
  late int _levelId;
  late final TextEditingController _slope;
  late final TextEditingController _overhang;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _setInitialValues(widget.object, widget.units);
  }

  @override
  void didUpdateWidget(covariant _RoofPropertiesSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.object.elementId != widget.object.elementId ||
        oldWidget.object.revision != widget.object.revision ||
        oldWidget.object.levelId != widget.object.levelId ||
        oldWidget.units != widget.units) {
      _restoreFromObject();
    }
  }

  void _setInitialValues(
    RenderSceneObject object,
    ProjectUnitSettings units,
  ) {
    final parameters = RoofElementParameters.fromObject(object);
    _assemblyId = parameters.assemblyId;
    _roofType = parameters.roofType;
    _levelId = object.levelId ?? widget.scene.levels.firstOrNull?.levelId ?? 1;
    _slope = TextEditingController(
        text: (parameters.slopeDegrees ?? 25).toStringAsFixed(1));
    final overhang = parameters.overhangMeters ?? 0.0;
    _overhang = TextEditingController(
      text: units.formatLength(overhang, withUnit: false),
    );
  }

  void _restoreFromObject() {
    final parameters = RoofElementParameters.fromObject(widget.object);
    _assemblyId = parameters.assemblyId;
    _roofType = parameters.roofType;
    _levelId = widget.object.levelId ?? _levelId;
    _slope.text = (parameters.slopeDegrees ?? 25).toStringAsFixed(1);
    _overhang.text = widget.units.formatLength(
      parameters.overhangMeters ?? 0.0,
      withUnit: false,
    );
  }

  Future<void> _saveLevel(int previousLevelId, int nextLevelId) async {
    final id = widget.object.elementId;
    if (id == null || _busy) return;
    setState(() => _busy = true);
    try {
      final result = await widget.commands.setRoofLevel(
        roofId: id,
        levelId: nextLevelId,
      );
      if (result.scene == null) {
        if (mounted) setState(() => _levelId = previousLevelId);
        return;
      }
      await widget.onApplied(result, 'Roof level o\'zgartirildi.');
    } catch (_) {
      if (mounted) setState(() => _levelId = previousLevelId);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _slope.dispose();
    _overhang.dispose();
    super.dispose();
  }

  Future<void> _saveAssembly(int previousAssemblyId) async {
    final id = widget.object.elementId;
    if (id == null || _busy) return;
    setState(() => _busy = true);
    try {
      final result = await widget.commands.setElementAssembly(
        elementId: id,
        assemblyId: _assemblyId,
      );
      if (result.scene == null) {
        if (mounted) setState(() => _assemblyId = previousAssemblyId);
        return;
      }
      await widget.onApplied(result, 'Roof properties updated.');
    } catch (_) {
      if (mounted) setState(() => _assemblyId = previousAssemblyId);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveGeometry() async {
    final id = widget.object.elementId;
    final slope = double.tryParse(_slope.text.trim());
    final displayOverhang = double.tryParse(_overhang.text.trim());
    final overhang =
        displayOverhang == null ? null : widget.units.toMeters(displayOverhang);
    if (id == null ||
        overhang == null ||
        !overhang.isFinite ||
        overhang < 0 ||
        (_roofType != 0 &&
            (slope == null || !slope.isFinite || slope <= 0 || slope >= 75))) {
      if (mounted) _restoreFromObject();
      return;
    }
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final result = await widget.commands.updateRoofProperties(
        roofId: id,
        roofType: _roofType,
        slopeDegrees: _roofType == 0 ? null : slope,
        overhangMeters: overhang,
      );
      if (result.scene == null) {
        if (mounted) _restoreFromObject();
        return;
      }
      await widget.onApplied(result, 'Roof properties updated.');
    } catch (_) {
      if (mounted) _restoreFromObject();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => _InspectorCard(
        title: 'Tom sozlamalari',
        icon: _icon(widget.object.kindKey),
        children: <Widget>[
          if (widget.scene.levels.isNotEmpty)
            DropdownButtonFormField<int>(
              isExpanded: true,
              initialValue: widget.scene.levels.any((l) => l.levelId == _levelId)
                  ? _levelId
                  : null,
              decoration: _dropdownDecoration('Qavat (Level)'),
              hint: const Text('Qavatni tanlang'),
              items: <DropdownMenuItem<int>>[
                for (final level in widget.scene.levels)
                  DropdownMenuItem<int>(
                    value: level.levelId,
                    child: Text(
                      '${level.name} · ${widget.units.formatLength(level.elevationMeters)}',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (value) {
                if (value != null && !_busy && value != _levelId) {
                  final previous = _levelId;
                  setState(() => _levelId = value);
                  unawaited(_saveLevel(previous, value));
                }
              },
            ),
          if (widget.scene.roofTypes.isNotEmpty)
            DropdownButtonFormField<int>(
              isExpanded: true,
              initialValue: widget.scene.roofTypes.any(
                (roofType) => roofType.id == _assemblyId,
              )
                  ? _assemblyId
                  : null,
              decoration: _dropdownDecoration('Tom turi (Roof type)'),
              hint: const Text('Tom turini tanlang'),
              items: <DropdownMenuItem<int>>[
                for (final roofType in widget.scene.roofTypes)
                  DropdownMenuItem<int>(
                    value: roofType.id,
                    child: Text(
                      '${roofType.name} · ${widget.units.formatLength(roofType.totalThicknessMeters)}',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (value) {
                if (value != null && !_busy) {
                  final previous = _assemblyId;
                  setState(() => _assemblyId = value);
                  unawaited(_saveAssembly(previous));
                }
              },
            ),
          DropdownButtonFormField<int>(
            initialValue: _roofType,
            decoration: _dropdownDecoration('Tom shakli (Shape)'),
            items: const <DropdownMenuItem<int>>[
              DropdownMenuItem(value: 0, child: Text('Yassi (Flat)')),
              DropdownMenuItem(value: 1, child: Text('Ikki nishabli (Gable)')),
              DropdownMenuItem(value: 2, child: Text('Murakkab (L/U footprint)')),
            ],
            onChanged: (value) {
              if (value != null && !_busy) {
                setState(() => _roofType = value);
                unawaited(_saveGeometry());
              }
            },
          ),
          if (_roofType != 0)
            _fieldPair(
              'Nishab (Slope, °)',
              _slope,
              'Chiqish (${widget.units.lengthSymbol})',
              _overhang,
              numeric: true,
              onEditingComplete: _saveGeometry,
            )
          else
            _field('Chiqish (${widget.units.lengthSymbol})', _overhang,
                numeric: true, onEditingComplete: _saveGeometry),
          if (widget.onEditBoundary != null) ...[
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () => widget.onEditBoundary!(widget.object),
                icon: const Icon(Icons.polyline_outlined, size: 18),
                label: const Text('Chegarani tahrirlash (Edit boundary)'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: Theme.of(context).colorScheme.primary,
                  side: BorderSide(
                    color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.6),
                  ),
                  padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(ArvelaRadius.sm),
                  ),
                ),
              ),
            ),
          ],
        ],
      );
}
