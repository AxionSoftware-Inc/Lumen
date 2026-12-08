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
  late TextEditingController _newOpeningWidthController;
  late TextEditingController _newOpeningHeightController;
  late TextEditingController _newOpeningSillController;
  late TextEditingController _newOpeningOffsetController;
  int? _expandedOpeningId;
  late TextEditingController _editOpeningWidthController;
  late TextEditingController _editOpeningHeightController;
  late TextEditingController _editOpeningSillController;
  late TextEditingController _editOpeningOffsetController;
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
    _newOpeningWidthController = TextEditingController();
    _newOpeningHeightController = TextEditingController();
    _newOpeningSillController = TextEditingController();
    _newOpeningOffsetController = TextEditingController();
    _editOpeningWidthController = TextEditingController();
    _editOpeningHeightController = TextEditingController();
    _editOpeningSillController = TextEditingController();
    _editOpeningOffsetController = TextEditingController();
    _initNewOpeningDefaults(parameters);
  }

  void _initNewOpeningDefaults(WallElementParameters parameters) {
    final wallLength = parameters.lengthMeters > 0.2 ? parameters.lengthMeters : 3.0;
    final wallHeight = (RenderSceneQueries.wallHeight(widget.object) ?? 2.7);
    final defaultWidth = math.min(1.2, math.max(0.4, wallLength * 0.4));
    final defaultHeight = math.min(2.1, math.max(0.5, wallHeight));
    final defaultOffset = wallLength * 0.5;
    _newOpeningWidthController.text =
        widget.units.formatLength(defaultWidth, withUnit: false);
    _newOpeningHeightController.text =
        widget.units.formatLength(defaultHeight, withUnit: false);
    _newOpeningSillController.text =
        widget.units.formatLength(0.0, withUnit: false);
    _newOpeningOffsetController.text =
        widget.units.formatLength(defaultOffset, withUnit: false);
  }

  @override
  void didUpdateWidget(covariant _WallPropertiesSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.object.elementId == widget.object.elementId &&
        oldWidget.object.revision == widget.object.revision &&
        oldWidget.units == widget.units) {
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
    if (oldWidget.object.elementId != widget.object.elementId) {
      _expandedOpeningId = null;
      _initNewOpeningDefaults(parameters);
    }
  }

  @override
  void dispose() {
    _baseOffsetController.dispose();
    _topOffsetController.dispose();
    _newOpeningWidthController.dispose();
    _newOpeningHeightController.dispose();
    _newOpeningSillController.dispose();
    _newOpeningOffsetController.dispose();
    _editOpeningWidthController.dispose();
    _editOpeningHeightController.dispose();
    _editOpeningSillController.dispose();
    _editOpeningOffsetController.dispose();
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

  Future<void> _setWallType(int nextTypeId) async {
    if (_busy || widget.object.elementId == null || nextTypeId == _wallTypeId) {
      return;
    }
    final previousTypeId = _wallTypeId;
    setState(() {
      _wallTypeId = nextTypeId;
      _busy = true;
    });
    try {
      final result = await widget.commands.setWallType(
        wallId: widget.object.elementId!,
        wallTypeId: nextTypeId,
      );
      if (result.scene == null) {
        if (mounted) setState(() => _wallTypeId = previousTypeId);
        return;
      }
      await widget.onApplied(result, 'Devor turi yangilandi.');
    } catch (_) {
      if (mounted) setState(() => _wallTypeId = previousTypeId);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _flipWall() async {
    if (_busy || widget.object.elementId == null) return;
    setState(() => _busy = true);
    try {
      final result = await widget.commands.flipWall(
        wallId: widget.object.elementId!,
      );
      if (result.scene != null) {
        await widget.onApplied(result, 'Devor yo‘nalishi aylantirildi.');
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

  List<RenderSceneObject> _hostedOpenings() {
    final wallId = widget.object.elementId;
    if (wallId == null) return const <RenderSceneObject>[];
    return widget.scene.objects.where((obj) {
      if (obj.kindKey != 'door' &&
          obj.kindKey != 'window' &&
          obj.kindKey != 'opening') {
        return false;
      }
      final params = OpeningElementParameters.fromObject(obj);
      return params.hostWallId == wallId;
    }).toList(growable: false);
  }

  void _toggleExpandOpening(RenderSceneObject opening) {
    final id = opening.elementId;
    if (id == null) return;
    if (_expandedOpeningId == id) {
      setState(() => _expandedOpeningId = null);
      return;
    }
    final params = OpeningElementParameters.fromObject(opening);
    _editOpeningWidthController.text =
        widget.units.formatLength(params.widthMeters ?? 0.9, withUnit: false);
    _editOpeningHeightController.text =
        widget.units.formatLength(params.heightMeters ?? 2.1, withUnit: false);
    _editOpeningSillController.text =
        widget.units.formatLength(params.sillHeightMeters ?? 0.0, withUnit: false);
    _editOpeningOffsetController.text =
        widget.units.formatLength(params.offsetMeters ?? 0.0, withUnit: false);
    setState(() => _expandedOpeningId = id);
  }

  Future<void> _addQuickWallOpening() async {
    final wallId = widget.object.elementId;
    if (wallId == null || _busy) return;
    if (RenderSceneQueries.isGlassWall(widget.scene, widget.object)) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text(RenderSceneQueries.glassWallOpeningMessage)),
      );
      return;
    }
    final rawW = double.tryParse(_newOpeningWidthController.text.trim());
    final rawH = double.tryParse(_newOpeningHeightController.text.trim());
    final rawS = double.tryParse(_newOpeningSillController.text.trim());
    final rawO = double.tryParse(_newOpeningOffsetController.text.trim());
    if (rawW == null || rawH == null || rawS == null || rawO == null) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('O‘yiq o‘lchamlarini to‘g‘ri kiriting.')),
      );
      return;
    }
    final widthMeters = widget.units.toMeters(rawW);
    final heightMeters = widget.units.toMeters(rawH);
    final sillMeters = widget.units.toMeters(rawS);
    final offsetMeters = widget.units.toMeters(rawO);
    if (widthMeters <= 0.05 ||
        heightMeters <= 0.05 ||
        sillMeters < 0.0 ||
        offsetMeters < 0.0) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Text('Kenglik va balandlik musbat, masofa manfiy bo‘lmasligi kerak.'),
        ),
      );
      return;
    }
    setState(() => _busy = true);
    try {
      final result = sillMeters > 0.0
          ? await widget.commands.createWindow(
              name: 'Wall Opening',
              hostWallId: wallId,
              offsetMeters: offsetMeters,
              widthMeters: widthMeters,
              heightMeters: heightMeters,
              sillHeightMeters: sillMeters,
            )
          : await widget.commands.createDoor(
              name: 'Wall Opening',
              hostWallId: wallId,
              offsetMeters: offsetMeters,
              widthMeters: widthMeters,
              heightMeters: heightMeters,
            );
      if (result.scene != null) {
        await widget.onApplied(result, 'Devor o‘yig‘i qo‘shildi.');
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text('O‘yiq qo‘shib bo‘lmadi: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveHostedOpeningDimensions(RenderSceneObject opening) async {
    if (opening.elementId == null || _busy) return;
    final rawW = double.tryParse(_editOpeningWidthController.text.trim());
    final rawH = double.tryParse(_editOpeningHeightController.text.trim());
    final rawS = double.tryParse(_editOpeningSillController.text.trim());
    final rawO = double.tryParse(_editOpeningOffsetController.text.trim());
    if (rawW == null || rawH == null || rawS == null || rawO == null) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('O‘yiq o‘lchamlarini to‘g‘ri kiriting.')),
      );
      return;
    }
    final widthMeters = widget.units.toMeters(rawW);
    final heightMeters = widget.units.toMeters(rawH);
    final sillMeters = widget.units.toMeters(rawS);
    final offsetMeters = widget.units.toMeters(rawO);
    if (widthMeters <= 0.05 ||
        heightMeters <= 0.05 ||
        sillMeters < 0.0 ||
        offsetMeters < 0.0) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Text('Kenglik va balandlik musbat, masofa manfiy bo‘lmasligi kerak.'),
        ),
      );
      return;
    }
    setState(() => _busy = true);
    try {
      final result = await widget.commands.updateOpening(
        object: opening,
        offsetMeters: offsetMeters,
        widthMeters: widthMeters,
        heightMeters: heightMeters,
        sillHeightMeters: sillMeters,
      );
      if (result.scene != null) {
        await widget.onApplied(result, 'O‘yiq o‘lchamlari yangilandi.');
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text('O‘zgartirishni saqlab bo‘lmadi: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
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
        // Wall Opening action button
        if (widget.onAddWallOpening != null) ...[
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: FilledButton.tonalIcon(
              key: const ValueKey('wall_opening_btn'),
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              icon: const Icon(Icons.crop_square_outlined, size: 18),
              label: const Text(
                'Devor o‘yig‘i (Wall Opening)',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold),
              ),
              onPressed: () => widget.onAddWallOpening!(widget.object),
            ),
          ),
        ],

        // Section 0: Wall Openings (Quick-add & Hosted Openings)
        Builder(
          builder: (context) {
            final hosted = _hostedOpenings();
            final unitSym = widget.units.lengthSymbol;
            return Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: _InspectorCollapsibleSection(
                title: 'Devor o‘yiqlari (Openings)',
                icon: Icons.crop_square_outlined,
                badge: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                  decoration: BoxDecoration(
                    color: colors.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    '${hosted.length}',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
                children: <Widget>[
                  if (hosted.isNotEmpty) ...<Widget>[
                    for (final op in hosted) ...<Widget>[
                      Builder(
                        builder: (context) {
                          final p = OpeningElementParameters.fromObject(op);
                          final w = p.widthMeters ?? 0.9;
                          final h = p.heightMeters ?? 2.1;
                          final s = p.sillHeightMeters ?? 0.0;
                          final isExpanded = op.elementId != null &&
                              _expandedOpeningId == op.elementId;
                          final opName = op.metadata['name']?.toString() ??
                              op.metadata['property.name']?.toString() ??
                              '';
                          final isOpeningRole = op.kindKey == 'opening' ||
                              op.kind.trim().toLowerCase() == 'opening' ||
                              opName == 'Wall Opening' ||
                              op.metadata['opening_role'] == 'wall_opening' ||
                              op.metadata['is_wall_opening'] == true;
                          final opIcon = isOpeningRole
                              ? Icons.crop_square_outlined
                              : (op.kindKey == 'window'
                                  ? Icons.window_outlined
                                  : Icons.door_front_door_outlined);
                          return Container(
                            margin: const EdgeInsets.only(bottom: 6),
                            decoration: BoxDecoration(
                              color: colors.surfaceContainerLowest,
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(
                                color: colors.outlineVariant.withValues(alpha: 0.6),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: <Widget>[
                                InkWell(
                                  borderRadius: BorderRadius.circular(6),
                                  onTap: () => _toggleExpandOpening(op),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 6,
                                    ),
                                    child: Row(
                                      children: <Widget>[
                                        Icon(opIcon, size: 15, color: colors.primary),
                                        const SizedBox(width: 6),
                                        Expanded(
                                          child: Text(
                                            opName.isNotEmpty
                                                ? opName
                                                : (isOpeningRole ? 'Wall Opening' : op.kind),
                                            style: const TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w600,
                                            ),
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                        Text(
                                          '${widget.units.formatLength(w, withUnit: false)}×${widget.units.formatLength(h)}'
                                          '${s > 0 ? ' (S:${widget.units.formatLength(s, withUnit: false)})' : ''}',
                                          style: TextStyle(
                                            fontSize: 11,
                                            color: colors.onSurfaceVariant,
                                          ),
                                        ),
                                        const SizedBox(width: 4),
                                        Icon(
                                          isExpanded
                                              ? Icons.expand_less
                                              : Icons.expand_more,
                                          size: 16,
                                          color: colors.onSurfaceVariant,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                if (isExpanded)
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(8, 2, 8, 8),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.stretch,
                                      children: <Widget>[
                                        _fieldPair(
                                          'Kenglik ($unitSym)',
                                          _editOpeningWidthController,
                                          'Balandlik ($unitSym)',
                                          _editOpeningHeightController,
                                          numeric: true,
                                          onEditingComplete: () => unawaited(
                                            _saveHostedOpeningDimensions(op),
                                          ),
                                        ),
                                        const SizedBox(height: 4),
                                        _fieldPair(
                                          'Pastki masofa ($unitSym)',
                                          _editOpeningSillController,
                                          'Masofa ($unitSym)',
                                          _editOpeningOffsetController,
                                          numeric: true,
                                          onEditingComplete: () => unawaited(
                                            _saveHostedOpeningDimensions(op),
                                          ),
                                        ),
                                        const SizedBox(height: 4),
                                        Align(
                                          alignment: Alignment.centerRight,
                                          child: FilledButton.tonalIcon(
                                            style: FilledButton.styleFrom(
                                              padding: const EdgeInsets.symmetric(
                                                horizontal: 10,
                                                vertical: 6,
                                              ),
                                              shape: RoundedRectangleBorder(
                                                borderRadius: BorderRadius.circular(6),
                                              ),
                                            ),
                                            icon: const Icon(Icons.check, size: 15),
                                            label: const Text(
                                              'Saqlash',
                                              style: TextStyle(fontSize: 11.5),
                                            ),
                                            onPressed: _busy
                                                ? null
                                                : () => unawaited(
                                                      _saveHostedOpeningDimensions(op),
                                                    ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                          );
                        },
                      ),
                    ],
                  ],
                  _sectionLabel('Yangi o‘yiq qo‘shish'),
                  _fieldPair(
                    'Kenglik ($unitSym)',
                    _newOpeningWidthController,
                    'Balandlik ($unitSym)',
                    _newOpeningHeightController,
                    numeric: true,
                  ),
                  const SizedBox(height: 4),
                  _fieldPair(
                    'Pastki masofa ($unitSym)',
                    _newOpeningSillController,
                    'Masofa ($unitSym)',
                    _newOpeningOffsetController,
                    numeric: true,
                  ),
                  const SizedBox(height: 6),
                  FilledButton.icon(
                    key: const ValueKey('wall_quick_add_opening_btn'),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    icon: const Icon(Icons.add_box_outlined, size: 17),
                    label: const Text(
                      'O‘yiq qo‘shish (Add Opening)',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                    ),
                    onPressed: _busy ? null : () => unawaited(_addQuickWallOpening()),
                  ),
                ],
              ),
            );
          },
        ),

        // Section 1: Wall Type & Orientation
        _InspectorCollapsibleSection(
          title: 'Devor turi va Yo‘nalishi',
          icon: Icons.layers_outlined,
          children: <Widget>[
            if (widget.scene.wallTypes.isNotEmpty) ...<Widget>[
              DropdownButtonFormField<int>(
                isExpanded: true,
                initialValue: widget.scene.wallTypes
                        .any((wallType) => wallType.id == _wallTypeId)
                    ? _wallTypeId
                    : null,
                decoration: _dropdownDecoration('Devor turi (Wall type)'),
                hint: const Text('Generic Wall'),
                items: <DropdownMenuItem<int>>[
                  for (final wallType in widget.scene.wallTypes)
                    DropdownMenuItem<int>(
                      value: wallType.id,
                      child: Text(
                        '${wallType.name} · ${wallType.categoryLabel}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: _busy
                    ? null
                    : (next) {
                        if (next != null) unawaited(_setWallType(next));
                      },
              ),
              const SizedBox(height: 6),
            ],
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    'Qalinlik: ${widget.units.formatLength(parameters.thicknessMeters)}',
                    style: TextStyle(fontSize: 11.5, color: colors.onSurfaceVariant),
                  ),
                ),
                Expanded(
                  child: Text(
                    'Uzunlik: ${widget.units.formatLength(parameters.lengthMeters)}',
                    textAlign: TextAlign.end,
                    style: TextStyle(fontSize: 11.5, color: colors.onSurfaceVariant),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            FilledButton.tonalIcon(
              key: const ValueKey('flip_wall_btn'),
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              icon: const Icon(Icons.swap_horiz_rounded, size: 18),
              label: const Text(
                'Yo‘nalishni aylantirish (Flip)',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
              ),
              onPressed: _busy ? null : () => unawaited(_flipWall()),
            ),
          ],
        ),
        const SizedBox(height: 6),

        // Section 2: Level & Constraints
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


