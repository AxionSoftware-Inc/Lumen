part of '../../property_editor.dart';

class _OpeningPropertiesSection extends StatefulWidget {
  const _OpeningPropertiesSection(
      {required this.object,
      required this.scene,
      required this.levels,
      required this.units,
      required this.commands,
      required this.familyCommands,
      required this.familyAssets,
      required this.onApplied});
  final RenderSceneObject object;
  final RenderScene scene;
  final List<RenderSceneLevel> levels;
  final ProjectUnitSettings units;
  final AuthoringCommandService commands;
  final FamilyCommandService? familyCommands;
  final FamilyAssetRepository familyAssets;
  final ApplyInspectorResult onApplied;
  @override
  State<_OpeningPropertiesSection> createState() =>
      _OpeningPropertiesSectionState();
}

class _OpeningPropertiesSectionState extends State<_OpeningPropertiesSection> {
  late OpeningPreset _preset;
  late int _levelId;
  bool _locked = true;
  bool _busy = false;
  late double _widthMeters;
  late double _heightMeters;
  late double _sillHeightMeters;
  late double _offsetMeters;
  late final TextEditingController _widthController;
  late final TextEditingController _heightController;
  late final TextEditingController _sillController;
  late final TextEditingController _offsetController;

  bool get _isWallOpening {
    final objName = widget.object.metadata['name']?.toString() ??
        widget.object.metadata['property.name']?.toString();
    return widget.object.kindKey == 'opening' ||
        widget.object.kind.trim().toLowerCase() == 'opening' ||
        objName == 'Wall Opening' ||
        widget.object.metadata['opening_role'] == 'wall_opening' ||
        widget.object.metadata['is_wall_opening'] == true;
  }

  @override
  void initState() {
    super.initState();
    _widthController = TextEditingController();
    _heightController = TextEditingController();
    _sillController = TextEditingController();
    _offsetController = TextEditingController();
    _loadFromObject(widget.object);
  }

  @override
  void didUpdateWidget(covariant _OpeningPropertiesSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.object.elementId != widget.object.elementId ||
        oldWidget.object.revision != widget.object.revision ||
        oldWidget.units != widget.units) {
      _loadFromObject(widget.object);
    }
  }

  @override
  void dispose() {
    _widthController.dispose();
    _heightController.dispose();
    _sillController.dispose();
    _offsetController.dispose();
    super.dispose();
  }

  void _syncDimensionControllers() {
    _widthController.text =
        widget.units.formatLength(_widthMeters, withUnit: false);
    _heightController.text =
        widget.units.formatLength(_heightMeters, withUnit: false);
    _sillController.text =
        widget.units.formatLength(_sillHeightMeters, withUnit: false);
    _offsetController.text =
        widget.units.formatLength(_offsetMeters, withUnit: false);
  }

  void _loadFromObject(RenderSceneObject object) {
    final parameters = OpeningElementParameters.fromObject(object);
    final typeStr = object.metadata['opening_type']?.toString() ??
        object.metadata['opening_preset_id']?.toString() ??
        object.metadata['preset_id']?.toString();
    OpeningPresetType? preferredType;
    if (typeStr != null) {
      preferredType = OpeningPresetType.values
          .where((e) => e.name == typeStr || typeStr.contains(e.name))
          .firstOrNull;
    }
    _widthMeters = parameters.widthMeters ?? 0.9;
    _heightMeters =
        parameters.heightMeters ?? (object.kindKey == 'window' ? 1.2 : 2.1);
    _sillHeightMeters = parameters.sillHeightMeters ??
        (object.kindKey == 'window' ? 0.9 : 0.0);
    _offsetMeters = parameters.offsetMeters ?? 0.0;
    _preset = openingPresetForValues(
      kind: object.kindKey,
      widthMeters: _widthMeters,
      heightMeters: _heightMeters,
      sillHeightMeters: _sillHeightMeters,
      preferredType: preferredType,
    );
    _levelId = parameters.levelId ??
        (widget.levels.isNotEmpty ? widget.levels.first.levelId : 0);
    _locked = parameters.levelLocked;
    _syncDimensionControllers();
  }

  Future<bool> _runSave({
    required Future<RenderSceneLoadResult> Function() operation,
    required VoidCallback restore,
    String? errorMessage,
  }) async {
    if (_busy) return false;
    setState(() => _busy = true);
    try {
      final result = await operation();
      if (result.scene == null) {
        if (mounted) {
          restore();
          if (errorMessage != null) {
            ScaffoldMessenger.maybeOf(context)?.showSnackBar(
              SnackBar(content: Text(errorMessage)),
            );
          }
        }
        return false;
      }
      await widget.onApplied(result, '${_label(widget.object)} updated.');
      return true;
    } catch (e) {
      if (mounted) {
        restore();
        final displayMsg = errorMessage ??
            (e.toString().contains('taller than host wall')
                ? 'Eshik/deraza devor balandligidan oshib ketdi yoki mos devor topilmadi.'
                : 'O‘zgartirishni saqlab bo‘lmadi: $e');
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text(displayMsg)),
        );
      }
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _savePreset(
    OpeningPreset previous,
    OpeningPreset next,
  ) async {
    final parameters = OpeningElementParameters.fromObject(widget.object);
    final offset = parameters.offsetMeters;
    final id = widget.object.elementId;
    if (offset == null ||
        !offset.isFinite ||
        next.widthMeters <= 0 ||
        next.heightMeters <= 0 ||
        id == null) {
      if (mounted) setState(() => _preset = previous);
      return;
    }
    widget.object.metadata['opening_preset_id'] = next.id;
    widget.object.metadata['opening_type'] = next.type.name;
    widget.object.metadata['preset_id'] = next.id;
    widget.object.metadata['name'] = next.label.split(' · ').first;
    await _runSave(
      operation: () => widget.commands.updateOpening(
          object: widget.object,
          offsetMeters: offset,
          widthMeters: next.widthMeters,
          heightMeters: next.heightMeters,
          sillHeightMeters: next.sillHeightMeters),
      restore: () {
        setState(() => _preset = previous);
      },
    );
  }

  Future<void> _applyDimensions() async {
    final id = widget.object.elementId;
    if (id == null || _busy) return;
    final rawWidth = double.tryParse(_widthController.text.trim());
    final rawHeight = double.tryParse(_heightController.text.trim());
    final rawSill = double.tryParse(_sillController.text.trim());
    final rawOffset = double.tryParse(_offsetController.text.trim());
    if (rawWidth == null ||
        rawHeight == null ||
        rawSill == null ||
        rawOffset == null) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('O‘lcham qiymatlarini to‘g‘ri kiriting.')),
      );
      return;
    }
    final nextWidth = widget.units.toMeters(rawWidth);
    final nextHeight = widget.units.toMeters(rawHeight);
    final nextSill = widget.units.toMeters(rawSill);
    final nextOffset = widget.units.toMeters(rawOffset);
    if (nextWidth <= 0.05 ||
        nextHeight <= 0.05 ||
        nextSill < 0.0 ||
        nextOffset < 0.0) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Text('Kenglik va balandlik musbat, masofa manfiy bo‘lmasligi kerak.'),
        ),
      );
      return;
    }

    final prevWidth = _widthMeters;
    final prevHeight = _heightMeters;
    final prevSill = _sillHeightMeters;
    final prevOffset = _offsetMeters;

    setState(() {
      _widthMeters = nextWidth;
      _heightMeters = nextHeight;
      _sillHeightMeters = nextSill;
      _offsetMeters = nextOffset;
    });

    await _runSave(
      operation: () => widget.commands.updateOpening(
        object: widget.object,
        offsetMeters: nextOffset,
        widthMeters: nextWidth,
        heightMeters: nextHeight,
        sillHeightMeters:
            (_isWallOpening || widget.object.kindKey.contains('window'))
                ? nextSill
                : 0.0,
      ),
      restore: () {
        setState(() {
          _widthMeters = prevWidth;
          _heightMeters = prevHeight;
          _sillHeightMeters = prevSill;
          _offsetMeters = prevOffset;
          _syncDimensionControllers();
        });
      },
    );
  }

  Future<void> _saveLevel(int previousLevelId, int nextLevelId) async {
    final parameters = OpeningElementParameters.fromObject(widget.object);
    final id = widget.object.elementId;
    if (id == null) return;
    await _runSave(
      operation: () => widget.commands.setOpeningLevelConstraint(
        openingId: id,
        levelId: nextLevelId,
        levelOffsetMeters: parameters.levelOffsetMeters,
      ),
      restore: () {
        setState(() => _levelId = previousLevelId);
      },
    );
  }

  Future<void> _saveLock(bool previousLocked, bool nextLocked) async {
    final id = widget.object.elementId;
    if (id == null) return;
    await _runSave(
      operation: () => widget.commands.setOpeningLevelLock(
        openingId: id,
        locked: nextLocked,
      ),
      restore: () {
        setState(() => _locked = previousLocked);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final isWindow = widget.object.kindKey.contains('window');
    final isWallOpening = _isWallOpening;
    final hostWallId =
        OpeningElementParameters.fromObject(widget.object).hostWallId;
    final unitSym = widget.units.lengthSymbol;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _InspectorCard(
          title: isWallOpening
              ? 'Devor o‘yig‘i (Wall Opening)'
              : (isWindow ? 'Oyna sozlamalari' : 'Eshik sozlamalari'),
          icon: isWallOpening
              ? Icons.crop_square_outlined
              : _icon(widget.object.kindKey),
          children: <Widget>[
            if (!isWallOpening) ...<Widget>[
              _openingPresetDrop(),
              const SizedBox(height: 6),
            ],
            _fieldPair(
              'Kenglik ($unitSym)',
              _widthController,
              'Balandlik ($unitSym)',
              _heightController,
              numeric: true,
              onEditingComplete: () => unawaited(_applyDimensions()),
            ),
            const SizedBox(height: 4),
            if (isWallOpening || isWindow)
              _fieldPair(
                'Pastki masofa ($unitSym)',
                _sillController,
                'Masofa ($unitSym)',
                _offsetController,
                numeric: true,
                onEditingComplete: () => unawaited(_applyDimensions()),
              )
            else
              _field(
                'Devor bo‘ylab masofa ($unitSym)',
                _offsetController,
                numeric: true,
                onEditingComplete: () => unawaited(_applyDimensions()),
              ),
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.tonalIcon(
                key: const ValueKey('opening_apply_dimensions_btn'),
                style: FilledButton.styleFrom(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                icon: const Icon(Icons.check_rounded, size: 16),
                label: const Text(
                  'O‘lchamni saqlash',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                ),
                onPressed: _busy ? null : () => unawaited(_applyDimensions()),
              ),
            ),
            const SizedBox(height: 8),
            _openingLevelDrop(),
            const SizedBox(height: 4),
            _compactSwitch(
              label: 'Qavatga bog‘lash (Lock to level)',
              value: _locked,
              onChanged: (value) {
                if (_busy) return;
                final previous = _locked;
                setState(() => _locked = value);
                unawaited(_saveLock(previous, value));
              },
            ),
            const SizedBox(height: 4),
            _propertyRow(
              'Asosiy devor (Host)',
              hostWallId != null ? 'Devor #$hostWallId' : 'Bog‘lanmagan',
            ),
          ],
        ),
      ],
    );
  }

  Widget _openingPresetDrop() {
    final presets = openingPresetsForKind(widget.object.kindKey);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: DropdownButtonFormField<String>(
        isExpanded: true,
        initialValue: _preset.id,
        decoration: _dropdownDecoration('Type'),
        items: <DropdownMenuItem<String>>[
          for (final preset in presets)
            DropdownMenuItem<String>(
              value: preset.id,
              child: Text(
                preset.labelFor(widget.units),
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
        onChanged: (id) {
          if (id == null || _busy) return;
          final previous = _preset;
          final next = presets.firstWhere((preset) => preset.id == id);
          setState(() {
            _preset = next;
          });
          unawaited(_savePreset(previous, next));
        },
      ),
    );
  }

  Widget _openingLevelDrop() => DropdownButtonFormField<int>(
        isExpanded: true,
        initialValue: widget.levels.any((level) => level.levelId == _levelId)
            ? _levelId
            : (widget.levels.isNotEmpty ? widget.levels.first.levelId : null),
        decoration: _dropdownDecoration('Base level'),
        items: <DropdownMenuItem<int>>[
          for (final level in widget.levels)
            DropdownMenuItem<int>(
              value: level.levelId,
              child: Text(
                '${level.name} (${_number(level.elevationMeters, units: widget.units)})',
              ),
            ),
        ],
        onChanged: widget.levels.isEmpty
            ? null
            : (value) {
                if (value != null && !_busy) {
                  final previous = _levelId;
                  setState(() => _levelId = value);
                  unawaited(_saveLevel(previous, value));
                }
              },
      );
}
