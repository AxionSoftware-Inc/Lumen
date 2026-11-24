part of '../../property_editor.dart';

class _WallPropertiesSection extends StatefulWidget {
  const _WallPropertiesSection({
    required this.object,
    required this.scene,
    required this.levels,
    required this.units,
    required this.commands,
    this.styleRegistry,
    this.onAddWallOpening,
    required this.onApplied,
  });
  final RenderSceneObject object;
  final RenderScene scene;
  final List<RenderSceneLevel> levels;
  final ProjectUnitSettings units;
  final AuthoringCommandService commands;
  final ObjectStyleRegistry? styleRegistry;
  final ValueChanged<RenderSceneObject>? onAddWallOpening;
  final ApplyInspectorResult onApplied;
  @override
  State<_WallPropertiesSection> createState() => _WallPropertiesSectionState();
}

class _WallPropertiesSectionState extends State<_WallPropertiesSection> {
  late int _base;
  late int _top;
  late int _wallTypeId;
  late bool _connected;
  late double _baseOffset;
  late double _topOffset;
  late TextEditingController _baseOffsetController;
  late TextEditingController _topOffsetController;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final parameters = WallElementParameters.fromObject(widget.object);
    _base = parameters.baseLevelId ??
        widget.object.levelId ??
        (widget.levels.isNotEmpty ? widget.levels.first.levelId : 0);
    _top = parameters.topLevelId ?? 0;
    _wallTypeId = parameters.wallTypeId;
    _connected = parameters.isTopConnected;
    _baseOffset = parameters.baseOffsetMeters;
    _topOffset = parameters.topOffsetMeters;
    _baseOffsetController = TextEditingController(
      text: widget.units.formatLength(_baseOffset, withUnit: false),
    );
    _topOffsetController = TextEditingController(
      text: widget.units.formatLength(_topOffset, withUnit: false),
    );
  }

  @override
  void didUpdateWidget(covariant _WallPropertiesSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.object.elementId == widget.object.elementId &&
        oldWidget.object.revision == widget.object.revision) {
      return;
    }
    final parameters = WallElementParameters.fromObject(widget.object);
    _base = parameters.baseLevelId ??
        widget.object.levelId ??
        (widget.levels.isNotEmpty ? widget.levels.first.levelId : 0);
    _top = parameters.topLevelId ?? 0;
    _wallTypeId = parameters.wallTypeId;
    _connected = parameters.isTopConnected;
    _baseOffset = parameters.baseOffsetMeters;
    _topOffset = parameters.topOffsetMeters;
    _baseOffsetController.text =
        widget.units.formatLength(_baseOffset, withUnit: false);
    _topOffsetController.text =
        widget.units.formatLength(_topOffset, withUnit: false);
  }

  @override
  void dispose() {
    _baseOffsetController.dispose();
    _topOffsetController.dispose();
    super.dispose();
  }

  Future<void> _saveConstraints({
    required int previousBase,
    required int previousTop,
    required bool previousConnected,
    double? newBaseOffset,
    double? newTopOffset,
  }) async {
    if (widget.levels.isEmpty || widget.object.elementId == null) return;
    if (_connected && _top == _base) {
      if (mounted) {
        setState(() {
          _base = previousBase;
          _top = previousTop;
          _connected = previousConnected;
        });
      }
      return;
    }
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final baseOffsetToSave = newBaseOffset ?? _baseOffset;
      final topOffsetToSave = newTopOffset ?? _topOffset;
      final top =
          _connected ? (_top == 0 ? widget.levels.last.levelId : _top) : 0;
      final result = await widget.commands.setWallConstraints(
          wallId: widget.object.elementId!,
          baseLevelId: _base,
          topLevelId: top,
          heightMode: _connected ? 1 : 0,
          baseOffsetMeters: baseOffsetToSave,
          topOffsetMeters: topOffsetToSave);
      if (result.scene == null) {
        if (mounted) {
          setState(() {
            _base = previousBase;
            _top = previousTop;
            _connected = previousConnected;
          });
        }
        return;
      }
      _baseOffset = baseOffsetToSave;
      _topOffset = topOffsetToSave;
      _baseOffsetController.text =
          widget.units.formatLength(_baseOffset, withUnit: false);
      _topOffsetController.text =
          widget.units.formatLength(_topOffset, withUnit: false);
      await widget.onApplied(result, 'Wall constraints updated.');
    } catch (_) {
      if (mounted) {
        setState(() {
          _base = previousBase;
          _top = previousTop;
          _connected = previousConnected;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _submitBaseOffset() {
    final parsed = double.tryParse(_baseOffsetController.text.trim());
    if (parsed == null || (parsed - _baseOffset).abs() < 1e-5) return;
    unawaited(_saveConstraints(
      previousBase: _base,
      previousTop: _top,
      previousConnected: _connected,
      newBaseOffset: parsed,
    ));
  }

  void _submitTopOffset() {
    final parsed = double.tryParse(_topOffsetController.text.trim());
    if (parsed == null || (parsed - _topOffset).abs() < 1e-5) return;
    unawaited(_saveConstraints(
      previousBase: _base,
      previousTop: _top,
      previousConnected: _connected,
      newTopOffset: parsed,
    ));
  }

  @override
  Widget build(BuildContext context) {
    if (widget.object.kindKey != 'wall') {
      return const SizedBox.shrink();
    }
    final parameters = WallElementParameters.fromObject(widget.object);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        // Header Identity Bar
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          margin: const EdgeInsets.only(bottom: 8),
          decoration: BoxDecoration(
            color: colors.primaryContainer.withValues(alpha: 0.35),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: colors.primary.withValues(alpha: 0.2),
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: colors.primary,
                  borderRadius: BorderRadius.circular(6),
                ),
                alignment: Alignment.center,
                child: const Icon(
                  Icons.architecture_outlined,
                  size: 16,
                  color: Colors.white,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Devor xususiyatlari',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                      ),
                    ),
                    Text(
                      'Element #${widget.object.elementId ?? '-'} · ${parameters.wallTypeCategory ?? 'Standart'}',
                      style: TextStyle(
                        fontSize: 10.5,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),

        // Wall Opening action button
        if (widget.onAddWallOpening != null) ...[
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: OutlinedButton.icon(
              key: const ValueKey('wall_opening_btn'),
              style: OutlinedButton.styleFrom(
                foregroundColor: colors.primary,
                side: BorderSide(color: colors.primary.withValues(alpha: 0.35)),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              icon: const Icon(Icons.crop_square_outlined, size: 18),
              label: const Text(
                'Devor o‘yig‘i (Wall Opening)',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
              ),
              onPressed: () => widget.onAddWallOpening!(widget.object),
            ),
          ),
        ],

        // Section 1: Level & Constraints
        _InspectorCollapsibleSection(
          title: 'Qavat va Chegaralar',
          icon: Icons.straighten_outlined,
          badge: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
            decoration: BoxDecoration(
              color: colors.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              _connected ? 'Bog‘langan' : 'Erkin',
              style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: colors.onSurfaceVariant),
            ),
          ),
          children: <Widget>[
            _levelDrop(
              'Asosiy qavat (Base level)',
              _base,
              (value) {
                if (_busy) return;
                final previousBase = _base;
                final previousTop = _top;
                final previousConnected = _connected;
                setState(() => _base = value);
                unawaited(_saveConstraints(
                  previousBase: previousBase,
                  previousTop: previousTop,
                  previousConnected: previousConnected,
                ));
              },
            ),
            const SizedBox(height: 6),
            _field(
              'Pastki chekinish (Base offset, ${widget.units.lengthSymbol})',
              _baseOffsetController,
              numeric: true,
              onEditingComplete: _submitBaseOffset,
            ),
            const SizedBox(height: 4),
            _compactSwitch(
              label: 'Yuqori qavatga bog‘lash (Top constraint)',
              value: _connected,
              onChanged: widget.levels.isEmpty
                  ? null
                  : (value) {
                      if (_busy) return;
                      final previousBase = _base;
                      final previousTop = _top;
                      final previousConnected = _connected;
                      setState(() => _connected = value);
                      unawaited(_saveConstraints(
                        previousBase: previousBase,
                        previousTop: previousTop,
                        previousConnected: previousConnected,
                      ));
                    },
            ),
            if (_connected && widget.levels.isNotEmpty) ...<Widget>[
              const SizedBox(height: 4),
              _levelDrop(
                'Yuqori qavat (Top level)',
                _top == 0 ? widget.levels.last.levelId : _top,
                (value) {
                  if (_busy) return;
                  final previousBase = _base;
                  final previousTop = _top;
                  final previousConnected = _connected;
                  setState(() => _top = value);
                  unawaited(_saveConstraints(
                    previousBase: previousBase,
                    previousTop: previousTop,
                    previousConnected: previousConnected,
                  ));
                },
              ),
              const SizedBox(height: 6),
              _field(
                'Yuqori chekinish (Top offset, ${widget.units.lengthSymbol})',
                _topOffsetController,
                numeric: true,
                onEditingComplete: _submitTopOffset,
              ),
            ],
          ],
        ),
      ],
    );
  }

  Widget _levelDrop(String label, int value, ValueChanged<int> onChanged) =>
      DropdownButtonFormField<int>(
          isExpanded: true,
          initialValue: widget.levels.any((level) => level.levelId == value)
              ? value
              : (widget.levels.isNotEmpty ? widget.levels.first.levelId : null),
          decoration: _dropdownDecoration(label),
          items: [
            for (final level in widget.levels)
              DropdownMenuItem(
                  value: level.levelId,
                  child: Text(
                      '${level.name} (${_number(level.elevationMeters, units: widget.units)})'))
          ],
          onChanged: widget.levels.isEmpty
              ? null
              : (next) {
                  if (next != null) onChanged(next);
                });
}


