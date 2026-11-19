// ignore_for_file: unused_element, unused_element_parameter

part of 'property_editor.dart';

class _PlanViewRangeSection extends StatefulWidget {
  const _PlanViewRangeSection({
    required this.level,
    required this.units,
    required this.value,
    required this.onChanged,
  });

  final RenderSceneLevel? level;
  final ProjectUnitSettings units;
  final double value;
  final Future<void> Function(double value) onChanged;

  @override
  State<_PlanViewRangeSection> createState() => _PlanViewRangeSectionState();
}

class _PlanViewRangeSectionState extends State<_PlanViewRangeSection> {
  late final TextEditingController _controller;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(
      text: _number(widget.value, units: widget.units, withUnit: false),
    );
  }

  @override
  void didUpdateWidget(covariant _PlanViewRangeSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_busy &&
        (oldWidget.value != widget.value || oldWidget.units != widget.units)) {
      _controller.text =
          _number(widget.value, units: widget.units, withUnit: false);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final displayValue = double.tryParse(_controller.text.trim());
    final value =
        displayValue == null ? null : widget.units.toMeters(displayValue);
    if (value == null || !value.isFinite || value <= 0.05 || value > 20.0) {
      _controller.text =
          _number(widget.value, units: widget.units, withUnit: false);
      return;
    }
    setState(() => _busy = true);
    try {
      await widget.onChanged(value);
    } catch (_) {
      if (mounted) {
        _controller.text =
            _number(widget.value, units: widget.units, withUnit: false);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => _InspectorCard(
        title: 'View range · ${widget.level?.name ?? 'Active level'}',
        icon: Icons.height_outlined,
        children: <Widget>[
          _field('Cut height (${widget.units.lengthSymbol})', _controller,
              numeric: true, onEditingComplete: _save),
        ],
      );
}

class _LevelPropertiesSection extends StatefulWidget {
  const _LevelPropertiesSection({
    super.key,
    required this.level,
    required this.scene,
    required this.units,
    required this.commands,
    required this.onApplied,
  });
  final RenderSceneLevel level;
  final RenderScene scene;
  final ProjectUnitSettings units;
  final AuthoringCommandService commands;
  final ApplyInspectorResult onApplied;

  @override
  State<_LevelPropertiesSection> createState() =>
      _LevelPropertiesSectionState();
}

class _LevelPropertiesSectionState extends State<_LevelPropertiesSection> {
  late final TextEditingController _name;
  late final TextEditingController _elevation;
  late final TextEditingController _height;
  bool _busy = false;
  bool _cascade = true;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.level.name);
    _elevation = TextEditingController(
        text: _number(widget.level.elevationMeters,
            units: widget.units, withUnit: false));
    _height = TextEditingController(
        text: _number(widget.level.defaultWallHeightMeters,
            units: widget.units, withUnit: false));
  }

  @override
  void didUpdateWidget(covariant _LevelPropertiesSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldElevation = _number(
      oldWidget.level.elevationMeters,
      units: oldWidget.units,
      withUnit: false,
    );
    final oldHeight = _number(
      oldWidget.level.defaultWallHeightMeters,
      units: oldWidget.units,
      withUnit: false,
    );
    if (oldWidget.units != widget.units || _elevation.text == oldElevation) {
      _elevation.text = _number(widget.level.elevationMeters,
          units: widget.units, withUnit: false);
    }
    if (oldWidget.units != widget.units || _height.text == oldHeight) {
      _height.text = _number(widget.level.defaultWallHeightMeters,
          units: widget.units, withUnit: false);
    }
    if (_name.text == oldWidget.level.name) _name.text = widget.level.name;
  }

  @override
  void dispose() {
    _name.dispose();
    _elevation.dispose();
    _height.dispose();
    super.dispose();
  }

  void _restoreFromLevel() {
    _name.text = widget.level.name;
    _elevation.text = _number(widget.level.elevationMeters,
        units: widget.units, withUnit: false);
    _height.text = _number(widget.level.defaultWallHeightMeters,
        units: widget.units, withUnit: false);
  }

  Future<void> _save() async {
    if (_busy) return;
    final displayElevation = double.tryParse(_elevation.text.trim());
    final displayHeight = double.tryParse(_height.text.trim());
    final elevation = displayElevation == null
        ? null
        : widget.units.toMeters(displayElevation);
    final height =
        displayHeight == null ? null : widget.units.toMeters(displayHeight);
    if (elevation == null ||
        height == null ||
        !elevation.isFinite ||
        !height.isFinite ||
        height <= 0 ||
        _name.text.trim().isEmpty) {
      _restoreFromLevel();
      return;
    }
    setState(() => _busy = true);
    try {
      final result = await LevelQuickActions.updateLevelWithCascade(
        scene: widget.scene,
        levelId: widget.level.levelId,
        newElevation: elevation,
        cascade: _cascade,
        authoringCommands: widget.commands,
        newName: _name.text.trim(),
        newDefaultWallHeight: height,
      );
      if (result == null || result.scene == null) {
        if (mounted) _restoreFromLevel();
        return;
      }
      await widget.onApplied(result, '${_name.text.trim()} updated.');
    } catch (_) {
      if (mounted) _restoreFromLevel();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _duplicateLevel() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final result = await LevelQuickActions.duplicateLevelWithContents(
        scene: widget.scene,
        sourceLevelId: widget.level.levelId,
        authoringCommands: widget.commands,
      );
      if (result != null && result.scene != null) {
        final newLevel = result.scene!.levels.last;
        await widget.onApplied(
          result,
          '${widget.level.name} nusxalandi va ${newLevel.name} yaratildi.',
        );
      }
    } catch (_) {
      // handled
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addLevelAbove() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final result = await LevelQuickActions.createLevelAbove(
        scene: widget.scene,
        referenceLevelId: widget.level.levelId,
        authoringCommands: widget.commands,
      );
      if (result != null && result.scene != null) {
        final newLevel = result.scene!.levels.last;
        await widget.onApplied(result, '${newLevel.name} qavati yaratildi.');
      }
    } catch (_) {
      // handled
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final storeyHeight = LevelQuickActions.getStoreyHeight(
      widget.level,
      widget.scene.levels,
    );
    return _InspectorCard(
      title: widget.level.name,
      icon: Icons.height_outlined,
      children: <Widget>[
        _field('Name', _name, onEditingComplete: _save),
        _fieldPair(
          'Elevation (${widget.units.lengthSymbol})',
          _elevation,
          'Default wall height (${widget.units.lengthSymbol})',
          _height,
          numeric: true,
          onEditingComplete: _save,
        ),
        _row('Qavat oralig\'i (Storey height)', widget.units.formatLength(storeyHeight)),
        const SizedBox(height: 6),
        _compactSwitch(
          label: 'Kaskadli siljitish (Cascade)',
          value: _cascade,
          onChanged: (val) => setState(() => _cascade = val),
        ),
        const SizedBox(height: 8),
        Row(
          children: <Widget>[
            Expanded(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                ),
                onPressed: _busy ? null : _duplicateLevel,
                icon: const Icon(Icons.copy_all_rounded, size: 16),
                label: const Text('Dublikat', style: TextStyle(fontSize: 12)),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                ),
                onPressed: _busy ? null : _addLevelAbove,
                icon: const Icon(Icons.add_rounded, size: 16),
                label: const Text('+ Qavat', style: TextStyle(fontSize: 12)),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

