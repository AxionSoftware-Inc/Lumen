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
    this.onOpeningWidthChanged,
    this.onOpeningHeightChanged,
    this.onOpeningSillHeightChanged,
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
  final ValueChanged<double>? onOpeningWidthChanged;
  final ValueChanged<double>? onOpeningHeightChanged;
  final ValueChanged<double>? onOpeningSillHeightChanged;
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
          _DraftStairEditorControls(
            stairLayoutKind: widget.stairLayoutKind,
            stairHeightMode: widget.stairHeightMode,
            stairStepCount: widget.stairStepCount,
            stairLevels: widget.stairLevels,
            stairBaseLevelId: widget.stairBaseLevelId,
            stairTopLevelId: widget.stairTopLevelId,
            draftWallStart: widget.draftWallStart,
            draftWallEnd: widget.draftWallEnd,
            units: widget.units,
            stairWidthController: _stairWidthController!,
            stairLandingController: _stairLandingController!,
            draftStairWidthMeters: widget.draftStairWidthMeters,
            draftStairLandingDepthMeters: widget.draftStairLandingDepthMeters,
            stairFlipTurnDirection: widget.stairFlipTurnDirection,
            stairRailingEnabled: widget.stairRailingEnabled,
            onStairLayoutChanged: widget.onStairLayoutChanged,
            onStairHeightModeChanged: widget.onStairHeightModeChanged,
            onStairStepCountChanged: widget.onStairStepCountChanged,
            onStairBaseLevelChanged: widget.onStairBaseLevelChanged,
            onStairTopLevelChanged: widget.onStairTopLevelChanged,
            onStairWidthChanged: widget.onStairWidthChanged,
            onStairLandingDepthChanged: widget.onStairLandingDepthChanged,
            onStairFlipTurnDirectionChanged:
                widget.onStairFlipTurnDirectionChanged,
            onStairRailingChanged: widget.onStairRailingChanged,
            format: _format,
            parse: _parse,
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
          _DraftSurfaceRoofEditorControls(
            mode: mode,
            units: widget.units,
            draftSurfaceStart: widget.draftSurfaceStart,
            draftSurfaceEnd: widget.draftSurfaceEnd,
            draftSurfacePointCount: widget.draftSurfacePointCount,
            draftSurfaceWallCount: widget.draftSurfaceWallCount,
            surfaceDrawMode: widget.surfaceDrawMode,
            surfaceControlsEnabled: widget.surfaceControlsEnabled,
            canSurfaceUndo: widget.canSurfaceUndo,
            canCloseSurfaceBoundary: widget.canCloseSurfaceBoundary,
            surfaceBoundaryClosed: widget.surfaceBoundaryClosed,
            onSurfaceDrawModeChanged: widget.onSurfaceDrawModeChanged,
            onSurfaceUndo: widget.onSurfaceUndo,
            onSurfaceToggleBoundaryClosed: widget.onSurfaceToggleBoundaryClosed,
            onSurfaceRepairJoins: widget.onSurfaceRepairJoins,
            onSurfaceTrimExtend: widget.onSurfaceTrimExtend,
            surfaceThicknessController: _surfaceThicknessController!,
            surfaceHeightController: _surfaceHeightController!,
            floorTopController: _floorTopController!,
            roofSlopeController: _roofSlopeController!,
            roofOverhangController: _roofOverhangController!,
            draftSurfaceThicknessMeters: widget.draftSurfaceThicknessMeters,
            draftSurfaceHeightMeters: widget.draftSurfaceHeightMeters,
            draftFloorTopElevationMeters: widget.draftFloorTopElevationMeters,
            roofSlopeDegrees: widget.roofSlopeDegrees,
            roofOverhangMeters: widget.roofOverhangMeters,
            onSurfaceThicknessChanged: widget.onSurfaceThicknessChanged,
            onSurfaceHeightChanged: widget.onSurfaceHeightChanged,
            onFloorTopElevationChanged: widget.onFloorTopElevationChanged,
            onRoofSlopeChanged: widget.onRoofSlopeChanged,
            onRoofOverhangChanged: widget.onRoofOverhangChanged,
            floorTypes: widget.floorTypes,
            floorAssemblyId: widget.floorAssemblyId,
            onFloorAssemblyChanged: widget.onFloorAssemblyChanged,
            levels: widget.levels,
            roofLevelId: widget.roofLevelId,
            onRoofLevelChanged: widget.onRoofLevelChanged,
            roofTypes: widget.roofTypes,
            roofAssemblyId: widget.roofAssemblyId,
            onRoofAssemblyChanged: widget.onRoofAssemblyChanged,
            roofType: widget.roofType,
            onRoofTypeChanged: widget.onRoofTypeChanged,
            format: _format,
            parse: _parse,
            angleFormat: _angleFormat,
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
        else if (mode == RenderSceneInteractionMode.addWallOpening)
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _InfoRow(
                label: 'Asosiy devor',
                value: wall?.elementId != null
                    ? 'Element #${wall!.elementId}'
                    : 'Devor tanlanmagan',
              ),
              const SizedBox(height: 8),
              // Uzunlik (Width / Length)
              Row(
                children: [
                  Expanded(
                    child: _InfoRow(
                      label: 'Uzunlik (Length)',
                      value: widget.units
                          .formatLength(widget.openingWidthMeters),
                    ),
                  ),
                  IconButton.filledTonal(
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.remove, size: 16),
                    onPressed: widget.onOpeningWidthChanged != null &&
                            widget.openingWidthMeters > 0.2
                        ? () => widget.onOpeningWidthChanged!(
                              (widget.openingWidthMeters - 0.1)
                                  .clamp(0.2, 20.0),
                            )
                        : null,
                  ),
                  const SizedBox(width: 4),
                  IconButton.filledTonal(
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.add, size: 16),
                    onPressed: widget.onOpeningWidthChanged != null
                        ? () => widget.onOpeningWidthChanged!(
                              (widget.openingWidthMeters + 0.1)
                                  .clamp(0.2, 20.0),
                            )
                        : null,
                  ),
                ],
              ),
              const SizedBox(height: 8),
              // Balandlik (Height)
              Row(
                children: [
                  Expanded(
                    child: _InfoRow(
                      label: 'Balandlik (Height)',
                      value: widget.units
                          .formatLength(widget.openingHeightMeters),
                    ),
                  ),
                  IconButton.filledTonal(
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.remove, size: 16),
                    onPressed: widget.onOpeningHeightChanged != null &&
                            widget.openingHeightMeters > 0.3
                        ? () => widget.onOpeningHeightChanged!(
                              (widget.openingHeightMeters - 0.1)
                                  .clamp(0.3, 10.0),
                            )
                        : null,
                  ),
                  const SizedBox(width: 4),
                  IconButton.filledTonal(
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.add, size: 16),
                    onPressed: widget.onOpeningHeightChanged != null
                        ? () => widget.onOpeningHeightChanged!(
                              (widget.openingHeightMeters + 0.1)
                                  .clamp(0.3, 10.0),
                            )
                        : null,
                  ),
                ],
              ),
              const SizedBox(height: 8),
              // Pastki chekinish (Sill height)
              Row(
                children: [
                  Expanded(
                    child: _InfoRow(
                      label: 'Pastki masofa (Sill)',
                      value: widget.units
                          .formatLength(widget.openingSillHeightMeters),
                    ),
                  ),
                  IconButton.filledTonal(
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.remove, size: 16),
                    onPressed: widget.onOpeningSillHeightChanged != null &&
                            widget.openingSillHeightMeters > 0.05
                        ? () => widget.onOpeningSillHeightChanged!(
                              (widget.openingSillHeightMeters - 0.1)
                                  .clamp(0.0, 5.0),
                            )
                        : null,
                  ),
                  const SizedBox(width: 4),
                  IconButton.filledTonal(
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.add, size: 16),
                    onPressed: widget.onOpeningSillHeightChanged != null
                        ? () => widget.onOpeningSillHeightChanged!(
                              (widget.openingSillHeightMeters + 0.1)
                                  .clamp(0.0, 5.0),
                            )
                        : null,
                  ),
                ],
              ),
              const SizedBox(height: 8),
              const _InfoRow(
                label: 'Chizish',
                value: 'Devorda suring yoki nuqtani bosing',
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
                              mode == RenderSceneInteractionMode.addRoof ||
                              mode == RenderSceneInteractionMode.addWallOpening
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
        RenderSceneInteractionMode.addWallOpening => Icons.crop_square_outlined,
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
}

