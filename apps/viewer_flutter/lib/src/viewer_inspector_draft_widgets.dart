// ignore_for_file: unused_element, unused_element_parameter

part of 'viewer_app.dart';


class _DraftEditorCard extends StatefulWidget {
  const _DraftEditorCard({
    required this.interactionMode,
    required this.units,
    required this.draftWallStart,
    required this.draftWallEnd,
    required this.wallArcStart,
    required this.wallArcEnd,
    required this.wallArcControl,
    required this.draftSurfaceStart,
    required this.draftSurfaceEnd,
    required this.draftSurfacePointCount,
    required this.draftSurfaceWallCount,
    required this.draftSurfaceThicknessMeters,
    required this.draftSurfaceHeightMeters,
    required this.draftStairWidthMeters,
    required this.draftStairLandingDepthMeters,
    required this.stairLayoutKind,
    required this.stairRailingEnabled,
    required this.stairLevels,
    required this.stairBaseLevelId,
    required this.stairTopLevelId,
    required this.draftFloorTopElevationMeters,
    required this.surfaceDrawMode,
    required this.surfaceControlsEnabled,
    required this.canSurfaceUndo,
    required this.canCloseSurfaceBoundary,
    required this.surfaceBoundaryClosed,
    required this.wallDrawMode,
    required this.wallTypes,
    required this.wallTypeId,
    required this.floorTypes,
    required this.floorAssemblyId,
    required this.roofTypes,
    required this.roofAssemblyId,
    required this.roofType,
    required this.roofSlopeDegrees,
    required this.roofOverhangMeters,
    required this.draftHostWall,
    required this.openingKind,
    required this.openingWidthMeters,
    required this.openingHeightMeters,
    required this.openingSillHeightMeters,
    required this.trimFirstWall,
    required this.trimSecondWall,
    required this.trimPreview,
    required this.canConfirm,
    required this.onOpeningPresetChanged,
    required this.onSurfaceThicknessChanged,
    required this.onSurfaceHeightChanged,
    required this.onFloorTopElevationChanged,
    required this.onSurfaceDrawModeChanged,
    required this.onSurfaceUndo,
    required this.onSurfaceToggleBoundaryClosed,
    required this.onSurfaceRepairJoins,
    required this.onSurfaceTrimExtend,
    required this.onWallDrawModeChanged,
    required this.onWallTypeChanged,
    required this.onFloorAssemblyChanged,
    required this.onRoofAssemblyChanged,
    required this.onRoofTypeChanged,
    required this.onRoofSlopeChanged,
    required this.onRoofOverhangChanged,
    this.levels = const <RenderSceneLevel>[],
    this.roofLevelId,
    this.onRoofLevelChanged,
    required this.onStairWidthChanged,
    required this.onStairLandingDepthChanged,
    required this.onStairLayoutChanged,
    required this.onStairRailingChanged,
    required this.onStairBaseLevelChanged,
    required this.onStairTopLevelChanged,
    this.stairHeightMode = StairHeightMode.story,
    this.stairStepCount = 3,
    this.onStairHeightModeChanged,
    this.onStairStepCountChanged,
    this.stairFlipTurnDirection = false,
    this.onStairFlipTurnDirectionChanged,
    required this.onConfirm,
    required this.onCancel,
    required this.onResetMode,
  });

  final RenderSceneInteractionMode interactionMode;
  final ProjectUnitSettings units;
  final RenderScenePoint? draftWallStart;
  final RenderScenePoint? draftWallEnd;
  final RenderScenePoint? wallArcStart;
  final RenderScenePoint? wallArcEnd;
  final RenderScenePoint? wallArcControl;
  final RenderScenePoint? draftSurfaceStart;
  final RenderScenePoint? draftSurfaceEnd;
  final int draftSurfacePointCount;
  final int draftSurfaceWallCount;
  final double draftSurfaceThicknessMeters;
  final double draftSurfaceHeightMeters;
  final double draftStairWidthMeters;
  final double draftStairLandingDepthMeters;
  final int stairLayoutKind;
  final StairHeightMode stairHeightMode;
  final int stairStepCount;
  final ValueChanged<StairHeightMode>? onStairHeightModeChanged;
  final ValueChanged<int>? onStairStepCountChanged;
  final bool stairRailingEnabled;
  final bool stairFlipTurnDirection;
  final ValueChanged<bool>? onStairFlipTurnDirectionChanged;
  final List<RenderSceneLevel> stairLevels;
  final int? stairBaseLevelId;
  final int? stairTopLevelId;
  final double draftFloorTopElevationMeters;
  final RenderSceneSurfaceDrawMode surfaceDrawMode;
  final bool surfaceControlsEnabled;
  final bool canSurfaceUndo;
  final bool canCloseSurfaceBoundary;
  final bool surfaceBoundaryClosed;
  final WallDrawMode wallDrawMode;
  final List<WallTypeDefinition> wallTypes;
  final int wallTypeId;
  final List<FloorTypeDefinition> floorTypes;
  final int floorAssemblyId;
  final List<FloorTypeDefinition> roofTypes;
  final int roofAssemblyId;
  final int roofType;
  final double roofSlopeDegrees;
  final double roofOverhangMeters;
  final List<RenderSceneLevel> levels;
  final int? roofLevelId;
  final ValueChanged<int>? onRoofLevelChanged;
  final RenderSceneObject? draftHostWall;
  final String openingKind;
  final double openingWidthMeters;
  final double openingHeightMeters;
  final double openingSillHeightMeters;
  final TrimExtendWallSelection? trimFirstWall;
  final TrimExtendWallSelection? trimSecondWall;
  final PlanSketchTrimResult? trimPreview;
  final bool canConfirm;
  final ValueChanged<OpeningPreset> onOpeningPresetChanged;
  final ValueChanged<double> onSurfaceThicknessChanged;
  final ValueChanged<double> onSurfaceHeightChanged;
  final ValueChanged<double> onFloorTopElevationChanged;
  final ValueChanged<RenderSceneSurfaceDrawMode> onSurfaceDrawModeChanged;
  final VoidCallback onSurfaceUndo;
  final VoidCallback onSurfaceToggleBoundaryClosed;
  final VoidCallback onSurfaceRepairJoins;
  final VoidCallback onSurfaceTrimExtend;
  final ValueChanged<WallDrawMode> onWallDrawModeChanged;
  final ValueChanged<int> onWallTypeChanged;
  final ValueChanged<int> onFloorAssemblyChanged;
  final ValueChanged<int> onRoofAssemblyChanged;
  final ValueChanged<int> onRoofTypeChanged;
  final ValueChanged<double> onRoofSlopeChanged;
  final ValueChanged<double> onRoofOverhangChanged;
  final ValueChanged<double> onStairWidthChanged;
  final ValueChanged<double> onStairLandingDepthChanged;
  final ValueChanged<int> onStairLayoutChanged;
  final ValueChanged<bool> onStairRailingChanged;
  final ValueChanged<int?> onStairBaseLevelChanged;
  final ValueChanged<int?> onStairTopLevelChanged;
  final VoidCallback onConfirm;
  final VoidCallback onCancel;
  final VoidCallback onResetMode;

  @override
  State<_DraftEditorCard> createState() => _DraftEditorCardState();
}

class _DraftEditorCardState extends State<_DraftEditorCard> {
  TextEditingController? _surfaceThicknessController;
  TextEditingController? _surfaceHeightController;
  TextEditingController? _floorTopController;
  TextEditingController? _stairWidthController;
  TextEditingController? _stairLandingController;
  TextEditingController? _roofSlopeController;
  TextEditingController? _roofOverhangController;

  @override
  void initState() {
    super.initState();
    _ensureControllers();
  }

  @override
  void didUpdateWidget(covariant _DraftEditorCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.units != widget.units) {
      _surfaceThicknessController?.text =
          _format(widget.draftSurfaceThicknessMeters);
      _surfaceHeightController?.text = _format(widget.draftSurfaceHeightMeters);
      _floorTopController?.text = _format(widget.draftFloorTopElevationMeters);
      _stairWidthController?.text = _format(widget.draftStairWidthMeters);
      _stairLandingController?.text =
          _format(widget.draftStairLandingDepthMeters);
      _roofSlopeController?.text = _angleFormat(widget.roofSlopeDegrees);
      _roofOverhangController?.text = _format(widget.roofOverhangMeters);
      return;
    }
    _syncController(
        _surfaceThicknessController,
        widget.draftSurfaceThicknessMeters,
        oldWidget.draftSurfaceThicknessMeters);
    _syncController(_surfaceHeightController, widget.draftSurfaceHeightMeters,
        oldWidget.draftSurfaceHeightMeters);
    _syncController(_floorTopController, widget.draftFloorTopElevationMeters,
        oldWidget.draftFloorTopElevationMeters);
    _syncController(_stairWidthController, widget.draftStairWidthMeters,
        oldWidget.draftStairWidthMeters);
    _syncController(
      _stairLandingController,
      widget.draftStairLandingDepthMeters,
      oldWidget.draftStairLandingDepthMeters,
    );
    _syncController(
      _roofSlopeController,
      widget.roofSlopeDegrees,
      oldWidget.roofSlopeDegrees,
      unitAware: false,
    );
    _syncController(
      _roofOverhangController,
      widget.roofOverhangMeters,
      oldWidget.roofOverhangMeters,
    );
  }

  @override
  void dispose() {
    _surfaceThicknessController?.dispose();
    _surfaceHeightController?.dispose();
    _floorTopController?.dispose();
    _stairWidthController?.dispose();
    _stairLandingController?.dispose();
    _roofSlopeController?.dispose();
    _roofOverhangController?.dispose();
    super.dispose();
  }

  void _syncController(
    TextEditingController? controller,
    double next,
    double previous, {
    bool unitAware = true,
  }) {
    if (controller == null) {
      return;
    }
    if ((next - previous).abs() < 1e-9) {
      return;
    }
    final trimmed = controller.text.trim();
    if (trimmed.isEmpty || trimmed == '-' || trimmed == '.' || trimmed == '-.') {
      return;
    }
    final currentParsed = unitAware
        ? _parse(controller.text)
        : double.tryParse(trimmed);
    if (currentParsed != null && (currentParsed - next).abs() < 1e-6) {
      return;
    }
    final newText = unitAware ? _format(next) : _angleFormat(next);
    controller.value = TextEditingValue(
      text: newText,
      selection: TextSelection.collapsed(offset: newText.length),
    );
  }

  void _ensureControllers() {
    _surfaceThicknessController ??= TextEditingController(
      text: _format(widget.draftSurfaceThicknessMeters),
    );
    _surfaceHeightController ??=
        TextEditingController(text: _format(widget.draftSurfaceHeightMeters));
    _floorTopController ??= TextEditingController(
        text: _format(widget.draftFloorTopElevationMeters));
    _stairWidthController ??=
        TextEditingController(text: _format(widget.draftStairWidthMeters));
    _stairLandingController ??= TextEditingController(
      text: _format(widget.draftStairLandingDepthMeters),
    );
    _roofSlopeController ??=
        TextEditingController(text: _angleFormat(widget.roofSlopeDegrees));
    _roofOverhangController ??= TextEditingController(
      text: _format(widget.roofOverhangMeters),
    );
  }

  String _format(double value) {
    return widget.units.formatLength(value, withUnit: false);
  }

  double? _parse(String text) {
    final displayValue = double.tryParse(text.trim());
    return displayValue == null ? null : widget.units.toMeters(displayValue);
  }

  String _angleFormat(double value) => value.toStringAsFixed(1);

  @override
  Widget build(BuildContext context) {
    _ensureControllers();
    final mode = widget.interactionMode;
    final wall = widget.draftHostWall;

    return _InfoCard(
      title: mode.authoringLabel,
      icon: _toolIcon(mode),
      children: <Widget>[
        if (mode == RenderSceneInteractionMode.select)
          const Text('Select mode: tap objects to inspect them.')
        else if (mode == RenderSceneInteractionMode.addLevel)
          _LevelDraftSummary(
            start: widget.draftWallStart,
            end: widget.draftWallEnd,
            units: widget.units,
          )
        else if (mode == RenderSceneInteractionMode.moveLevel)
          _LevelDraftSummary(
            start: widget.draftWallStart,
            end: widget.draftWallEnd,
            units: widget.units,
          )
        else if (mode == RenderSceneInteractionMode.addWall)
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _wallDrawModeButtons(),
              _wallTypeDrop(),
              _WallDraftSummary(
                start: widget.draftWallStart,
                end: widget.draftWallEnd,
                units: widget.units,
                drawMode: widget.wallDrawMode,
                arcStart: widget.wallArcStart,
                arcEnd: widget.wallArcEnd,
                arcControl: widget.wallArcControl,
              ),
            ],
          )
        else if (mode == RenderSceneInteractionMode.addStair)
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              const Text(
                'Zina shaklini tanlang va qavat/pog\'onalarni moslang:',
                style: TextStyle(fontSize: 12),
              ),
              const SizedBox(height: 8),
              SegmentedButton<int>(
                segments: const <ButtonSegment<int>>[
                  ButtonSegment<int>(value: 0, label: Text('To\'g\'ri')),
                  ButtonSegment<int>(value: 1, label: Text('L-shakl')),
                  ButtonSegment<int>(value: 2, label: Text('U-shakl')),
                ],
                selected: <int>{widget.stairLayoutKind},
                onSelectionChanged: (values) {
                  if (values.isNotEmpty) {
                    widget.onStairLayoutChanged(values.first);
                  }
                },
              ),
              const SizedBox(height: 10),
              SegmentedButton<StairHeightMode>(
                segments: const <ButtonSegment<StairHeightMode>>[
                  ButtonSegment<StairHeightMode>(
                    value: StairHeightMode.story,
                    label: Text('To\'liq qavat'),
                  ),
                  ButtonSegment<StairHeightMode>(
                    value: StairHeightMode.shortSteps,
                    label: Text('Qisqa zina'),
                  ),
                ],
                selected: <StairHeightMode>{widget.stairHeightMode},
                onSelectionChanged: (values) {
                  if (values.isNotEmpty) {
                    widget.onStairHeightModeChanged?.call(values.first);
                  }
                },
              ),
              const SizedBox(height: 8),
              if (widget.stairHeightMode == StairHeightMode.shortSteps) ...<Widget>[
                const Text(
                  'Pog\'onalar soni:',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 6,
                  children: <int>[2, 3, 4, 5, 6, 8].map((steps) {
                    final isSel = widget.stairStepCount == steps;
                    return ChoiceChip(
                      label: Text('$steps pog\'ona'),
                      selected: isSel,
                      onSelected: (selected) {
                        if (selected) {
                          widget.onStairStepCountChanged?.call(steps);
                        }
                      },
                    );
                  }).toList(),
                ),
                const SizedBox(height: 4),
                Text(
                  'Balandlik: ~${(widget.stairStepCount * 0.175).toStringAsFixed(2)} m (har biri 17.5 sm)',
                  style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                ),
                const SizedBox(height: 6),
                _stairLevelDrop(
                  label: 'Base level (Joylashgan qavat)',
                  value: widget.stairBaseLevelId,
                  onChanged: widget.onStairBaseLevelChanged,
                ),
              ] else ...<Widget>[
                _stairLevelDrop(
                  label: 'Base level',
                  value: widget.stairBaseLevelId,
                  onChanged: widget.onStairBaseLevelChanged,
                ),
                _stairLevelDrop(
                  label: 'Top level',
                  value: widget.stairTopLevelId,
                  onChanged: widget.onStairTopLevelChanged,
                ),
              ],
              _WallDraftSummary(
                start: widget.draftWallStart,
                end: widget.draftWallEnd,
                units: widget.units,
              ),
              const SizedBox(height: 8),
              _NumericField(
                label: 'Width (${widget.units.lengthSymbol})',
                controller: _stairWidthController!,
                onChanged: (value) {
                  final parsed = _parse(value);
                  if (parsed != null) widget.onStairWidthChanged(parsed);
                },
                onEditingComplete: () {
                  final parsed = _parse(_stairWidthController!.text.trim());
                  if (parsed != null) {
                    widget.onStairWidthChanged(parsed);
                  } else {
                    _stairWidthController!.text =
                        _format(widget.draftStairWidthMeters);
                  }
                },
              ),
              if (widget.stairLayoutKind != 0) ...<Widget>[
                const SizedBox(height: 6),
                _NumericField(
                  label: 'Landing (${widget.units.lengthSymbol})',
                  controller: _stairLandingController!,
                  onChanged: (value) {
                    final parsed = _parse(value);
                    if (parsed != null) {
                      widget.onStairLandingDepthChanged(parsed);
                    }
                  },
                  onEditingComplete: () {
                    final parsed =
                        _parse(_stairLandingController!.text.trim());
                    if (parsed != null) {
                      widget.onStairLandingDepthChanged(parsed);
                    } else {
                      _stairLandingController!.text =
                          _format(widget.draftStairLandingDepthMeters);
                    }
                  },
                ),
                const SizedBox(height: 6),
                Row(
                  children: <Widget>[
                    const Text('Burilish:', style: TextStyle(fontSize: 12)),
                    const SizedBox(width: 8),
                    ChoiceChip(
                      label: const Text('↰ Chapga'),
                      selected: !widget.stairFlipTurnDirection,
                      onSelected: widget.onStairFlipTurnDirectionChanged == null
                          ? null
                          : (_) => widget.onStairFlipTurnDirectionChanged!(false),
                    ),
                    const SizedBox(width: 6),
                    ChoiceChip(
                      label: const Text('↱ O\'ngga'),
                      selected: widget.stairFlipTurnDirection,
                      onSelected: widget.onStairFlipTurnDirectionChanged == null
                          ? null
                          : (_) => widget.onStairFlipTurnDirectionChanged!(true),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                const Text(
                  'Planshetda 2 nuqta (boshlanish va 1-parvoz) qo\'yib, ✓ bosish orqali to\'liq zinapoyani avtomatik hosil qilish mumkin.',
                  style: TextStyle(fontSize: 10, color: Color(0xFF64748B)),
                ),
                SwitchListTile.adaptive(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Railing'),
                  value: widget.stairRailingEnabled,
                  onChanged: widget.onStairRailingChanged,
                ),
              ],
            ],
          )
        else if (mode == RenderSceneInteractionMode.moveWall)
          _WallDraftSummary(
            start: widget.draftWallStart,
            end: widget.draftWallEnd,
            units: widget.units,
          )
        else if (mode == RenderSceneInteractionMode.trimExtend)
          _TrimExtendDraftSummary(
            first: widget.trimFirstWall,
            second: widget.trimSecondWall,
            preview: widget.trimPreview,
            units: widget.units,
          )
        else if (mode == RenderSceneInteractionMode.addFloor ||
            mode == RenderSceneInteractionMode.addCeiling ||
            mode == RenderSceneInteractionMode.addRoof)
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _SurfaceDraftSummary(
                mode: mode,
                units: widget.units,
                start: widget.draftSurfaceStart,
                end: widget.draftSurfaceEnd,
                pointCount: widget.draftSurfacePointCount,
                wallCount: widget.draftSurfaceWallCount,
                drawMode: widget.surfaceDrawMode,
              ),
              const SizedBox(height: 8),
              _SurfaceDrawingInspectorControls(
                mode: mode,
                drawMode: widget.surfaceDrawMode,
                enabled: widget.surfaceControlsEnabled,
                canUndo: widget.canSurfaceUndo,
                canCloseBoundary: widget.canCloseSurfaceBoundary,
                boundaryClosed: widget.surfaceBoundaryClosed,
                onDrawModeChanged: widget.onSurfaceDrawModeChanged,
                onUndo: widget.onSurfaceUndo,
                onToggleBoundaryClosed: widget.onSurfaceToggleBoundaryClosed,
                onRepairJoins: widget.onSurfaceRepairJoins,
                onTrimExtend: widget.onSurfaceTrimExtend,
              ),
              const SizedBox(height: 8),
              _NumericField(
                label: 'Thickness (${widget.units.lengthSymbol})',
                controller: _surfaceThicknessController!,
                onChanged: (value) {
                  final parsed = _parse(value);
                  if (parsed != null) {
                    widget.onSurfaceThicknessChanged(parsed);
                  }
                },
                onEditingComplete: () {
                  final parsed =
                      _parse(_surfaceThicknessController!.text.trim());
                  if (parsed != null) {
                    widget.onSurfaceThicknessChanged(parsed);
                  } else {
                    _surfaceThicknessController!.text =
                        _format(widget.draftSurfaceThicknessMeters);
                  }
                },
              ),
              if (mode == RenderSceneInteractionMode.addFloor)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    _floorTypeDrop(),
                    _NumericField(
                      label: 'Top elevation (${widget.units.lengthSymbol})',
                      controller: _floorTopController!,
                      onChanged: (value) {
                        final parsed = _parse(value);
                        if (parsed != null) {
                          widget.onFloorTopElevationChanged(parsed);
                        }
                      },
                      onEditingComplete: () {
                        final parsed =
                            _parse(_floorTopController!.text.trim());
                        if (parsed != null) {
                          widget.onFloorTopElevationChanged(parsed);
                        } else {
                          _floorTopController!.text =
                              _format(widget.draftFloorTopElevationMeters);
                        }
                      },
                    ),
                  ],
                )
              else if (mode == RenderSceneInteractionMode.addCeiling)
                _NumericField(
                  label: 'Height offset (${widget.units.lengthSymbol})',
                  controller: _surfaceHeightController!,
                  onChanged: (value) {
                    final parsed = _parse(value);
                    if (parsed != null) {
                      widget.onSurfaceHeightChanged(parsed);
                    }
                  },
                  onEditingComplete: () {
                    final parsed =
                        _parse(_surfaceHeightController!.text.trim());
                    if (parsed != null) {
                      widget.onSurfaceHeightChanged(parsed);
                    } else {
                      _surfaceHeightController!.text =
                          _format(widget.draftSurfaceHeightMeters);
                    }
                  },
                )
              else ...<Widget>[
                _roofLevelDrop(),
                _roofAssemblyDrop(),
                _roofTypeDrop(),
                if (widget.roofType != 0)
                  _NumericField(
                    label: 'Slope (degrees)',
                    controller: _roofSlopeController!,
                    onChanged: (value) {
                      final trimmed = value.trim();
                      if (trimmed.isEmpty ||
                          trimmed == '-' ||
                          trimmed == '.' ||
                          trimmed == '-.') {
                        return;
                      }
                      final parsed = double.tryParse(trimmed);
                      if (parsed != null) widget.onRoofSlopeChanged(parsed);
                    },
                    onEditingComplete: () {
                      final parsed =
                          double.tryParse(_roofSlopeController!.text.trim());
                      if (parsed != null) {
                        widget.onRoofSlopeChanged(parsed);
                      } else {
                        _roofSlopeController!.text =
                            _angleFormat(widget.roofSlopeDegrees);
                      }
                    },
                  ),
                _NumericField(
                  label: 'Overhang (${widget.units.lengthSymbol})',
                  controller: _roofOverhangController!,
                  onChanged: (value) {
                    final trimmed = value.trim();
                    if (trimmed.isEmpty ||
                        trimmed == '-' ||
                        trimmed == '.' ||
                        trimmed == '-.') {
                      return;
                    }
                    final parsed = _parse(trimmed);
                    if (parsed != null) widget.onRoofOverhangChanged(parsed);
                  },
                  onEditingComplete: () {
                    final parsed =
                        _parse(_roofOverhangController!.text.trim());
                    if (parsed != null) {
                      widget.onRoofOverhangChanged(parsed);
                    } else {
                      _roofOverhangController!.text =
                          _format(widget.roofOverhangMeters);
                    }
                  },
                ),
              ],
            ],
          )
        else if (mode == RenderSceneInteractionMode.addSection)
          const Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text(
                'Revit kabi 2D rejada 2 nuqtani bosish yoki sichqoncha/barmoq bilan sudrab qirqim chizig\'ini chizing.',
              ),
              SizedBox(height: 12),
              _InfoRow(
                label: 'Rejim',
                value: '2D reja qirqimi (Section)',
              ),
              SizedBox(height: 8),
              _InfoRow(
                label: 'Qo\'llanma',
                value: 'Rejada 2 nuqtani bosing yoki torting',
              ),
            ],
          )
        else
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _InfoRow(
                label: 'Host wall',
                value: wall?.elementId?.toString() ?? 'Select a wall',
              ),
              const SizedBox(height: 8),
              _OpeningPresetField(
                kind: widget.openingKind,
                units: widget.units,
                widthMeters: widget.openingWidthMeters,
                heightMeters: widget.openingHeightMeters,
                sillHeightMeters: widget.openingSillHeightMeters,
                onChanged: widget.onOpeningPresetChanged,
              ),
              const SizedBox(height: 6),
              const _InfoRow(
                label: 'Placement',
                value: 'Tap or drag on the host wall',
              ),
              const SizedBox(height: 8),
              _InfoRow(
                label: 'Preview',
                value: wall == null ? 'No wall selected' : 'Ready',
              ),
            ],
          ),
        const SizedBox(height: 12),
        Row(
          children: <Widget>[
            Expanded(
              child: FilledButton(
                onPressed: widget.canConfirm ? widget.onConfirm : null,
                child: Text(
                  mode == RenderSceneInteractionMode.trimExtend
                      ? 'Trim / Extend'
                      : mode == RenderSceneInteractionMode.addFloor ||
                              mode == RenderSceneInteractionMode.addCeiling ||
                              mode == RenderSceneInteractionMode.addRoof
                          ? 'Finish'
                          : mode == RenderSceneInteractionMode.addSection
                              ? 'Qirqimni saqlash'
                              : 'Confirm',
                ),
              ),
            ),
            const SizedBox(width: 8),
            OutlinedButton(
              onPressed: widget.onCancel,
              child: const Text('Cancel'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        TextButton(
          onPressed: widget.onResetMode,
          child: const Text('Exit tool'),
        ),
      ],
    );
  }

  IconData _toolIcon(RenderSceneInteractionMode mode) => switch (mode) {
        RenderSceneInteractionMode.addWall ||
        RenderSceneInteractionMode.moveWall ||
        RenderSceneInteractionMode.trimExtend =>
          Icons.view_week_outlined,
        RenderSceneInteractionMode.addFloor => Icons.layers_outlined,
        RenderSceneInteractionMode.addCeiling => Icons.layers_clear_outlined,
        RenderSceneInteractionMode.addRoof => Icons.roofing_outlined,
        RenderSceneInteractionMode.addRoom => Icons.meeting_room_outlined,
        RenderSceneInteractionMode.addDoor ||
        RenderSceneInteractionMode.addWindow ||
        RenderSceneInteractionMode.moveOpening =>
          Icons.open_in_new_outlined,
        RenderSceneInteractionMode.addStair => Icons.stairs_outlined,
        RenderSceneInteractionMode.addSection => Icons.content_cut_outlined,
        RenderSceneInteractionMode.addLevel ||
        RenderSceneInteractionMode.moveLevel =>
          Icons.straighten_outlined,
        RenderSceneInteractionMode.select => Icons.ads_click_outlined,
      };

  Widget _roofLevelDrop() {
    if (widget.levels.isEmpty) return const SizedBox.shrink();
    final currentLevelId = widget.roofLevelId;
    final hasCurrent = currentLevelId != null &&
        widget.levels.any((l) => l.levelId == currentLevelId);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: DropdownButtonFormField<int>(
        isExpanded: true,
        initialValue: hasCurrent ? currentLevelId : widget.levels.first.levelId,
        decoration: _toolDropdownDecoration('Roof level (Qavat)'),
        hint: const Text('Select roof level'),
        items: <DropdownMenuItem<int>>[
          for (final level in widget.levels)
            DropdownMenuItem<int>(
              value: level.levelId,
              child: Text(
                '${level.name} (${widget.units.formatLength(level.elevationMeters)})',
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
        onChanged: (value) {
          if (value != null && widget.onRoofLevelChanged != null) {
            widget.onRoofLevelChanged!(value);
          }
        },
      ),
    );
  }

  Widget _roofAssemblyDrop() {
    if (widget.roofTypes.isEmpty) {
      return const Padding(
        padding: EdgeInsets.only(bottom: 6),
        child: _InfoRow(label: 'Roof material', value: 'Default roof'),
      );
    }
    final hasCurrent = widget.roofTypes.any(
      (roofType) => roofType.id == widget.roofAssemblyId,
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: DropdownButtonFormField<int>(
        isExpanded: true,
        initialValue: hasCurrent ? widget.roofAssemblyId : null,
        decoration: _toolDropdownDecoration('Roof material'),
        hint: const Text('Select roof material'),
        items: <DropdownMenuItem<int>>[
          for (final roofType in widget.roofTypes)
            DropdownMenuItem<int>(
              value: roofType.id,
              child: Text(
                '${roofType.name} · ${widget.units.formatLength(roofType.totalThicknessMeters)}',
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
        onChanged: (value) {
          if (value != null) widget.onRoofAssemblyChanged(value);
        },
      ),
    );
  }

  Widget _roofTypeDrop() => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: DropdownButtonFormField<int>(
          isExpanded: true,
          initialValue: widget.roofType,
          decoration: _toolDropdownDecoration('Roof type'),
          items: const <DropdownMenuItem<int>>[
            DropdownMenuItem(value: 0, child: Text('Flat')),
            DropdownMenuItem(value: 1, child: Text('Simple gable')),
            DropdownMenuItem(value: 2, child: Text('Auto footprint (L/U)')),
          ],
          onChanged: (value) {
            if (value != null) widget.onRoofTypeChanged(value);
          },
        ),
      );

  InputDecoration _toolDropdownDecoration(String label) => InputDecoration(
        labelText: label,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
      );

  Widget _wallTypeDrop() {
    if (widget.wallTypes.isEmpty) return const SizedBox.shrink();
    final hasCurrent = widget.wallTypes.any(
      (wallType) => wallType.id == widget.wallTypeId,
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: DropdownButtonFormField<int>(
        isExpanded: true,
        initialValue: hasCurrent ? widget.wallTypeId : null,
        decoration: _toolDropdownDecoration('Wall type'),
        hint: const Text('Select wall type'),
        items: <DropdownMenuItem<int>>[
          for (final wallType in widget.wallTypes)
            DropdownMenuItem<int>(
              value: wallType.id,
              child: Text(
                '${wallType.name} · ${wallType.categoryLabel}',
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
        onChanged: (value) {
          if (value != null) widget.onWallTypeChanged(value);
        },
      ),
    );
  }

  IconData _wallDrawModeIcon(WallDrawMode mode) => switch (mode) {
        WallDrawMode.straight => Icons.straighten,
        WallDrawMode.rectangle => Icons.crop_square,
        WallDrawMode.arc => Icons.rounded_corner,
      };

  Widget _wallDrawModeButtons() {
    final theme = Theme.of(context);
    const modes = WallDrawMode.values;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text('Wall draw mode', style: theme.textTheme.labelMedium),
          const SizedBox(height: 4),
          Row(
            children: <Widget>[
              for (var index = 0; index < modes.length; index++)
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(
                      right: index == modes.length - 1 ? 0 : 6,
                    ),
                    child: Tooltip(
                      message: modes[index].label,
                      child: Semantics(
                        container: true,
                        button: true,
                        selected: widget.wallDrawMode == modes[index],
                        label: 'Wall draw mode ${modes[index].label}',
                        child: InkWell(
                          onTap: () =>
                              widget.onWallDrawModeChanged(modes[index]),
                          borderRadius: BorderRadius.circular(8),
                          child: Container(
                            height: 50,
                            decoration: BoxDecoration(
                              color: widget.wallDrawMode == modes[index]
                                  ? theme.colorScheme.primaryContainer
                                  : theme.colorScheme.surface,
                              border: Border.all(
                                color: widget.wallDrawMode == modes[index]
                                    ? theme.colorScheme.primary
                                    : theme.colorScheme.outline,
                              ),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Icon(
                              _wallDrawModeIcon(modes[index]),
                              color: widget.wallDrawMode == modes[index]
                                  ? theme.colorScheme.primary
                                  : theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _floorTypeDrop() {
    if (widget.floorTypes.isEmpty) return const SizedBox.shrink();
    final hasCurrent = widget.floorTypes.any(
      (floorType) => floorType.id == widget.floorAssemblyId,
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: DropdownButtonFormField<int>(
        isExpanded: true,
        initialValue: hasCurrent ? widget.floorAssemblyId : null,
        decoration: _toolDropdownDecoration('Floor type'),
        hint: const Text('Select floor type'),
        items: <DropdownMenuItem<int>>[
          for (final floorType in widget.floorTypes)
            DropdownMenuItem<int>(
              value: floorType.id,
              child: Text(
                '${floorType.name} · ${floorType.surfaceLabel}',
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
        onChanged: (value) {
          if (value != null) widget.onFloorAssemblyChanged(value);
        },
      ),
    );
  }

  Widget _stairLevelDrop({
    required String label,
    required int? value,
    required ValueChanged<int?> onChanged,
  }) {
    final hasCurrent = value != null &&
        widget.stairLevels.any((level) => level.levelId == value);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: DropdownButtonFormField<int>(
        isExpanded: true,
        initialValue: hasCurrent ? value : null,
        decoration: _toolDropdownDecoration(label),
        hint: Text('Select $label'),
        items: <DropdownMenuItem<int>>[
          for (final level in widget.stairLevels)
            DropdownMenuItem<int>(
              value: level.levelId,
              child: Text(
                '${level.name} (${widget.units.formatLength(level.elevationMeters)})',
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
        onChanged: widget.stairLevels.isEmpty ? null : onChanged,
      ),
    );
  }
}

