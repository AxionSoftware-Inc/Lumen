import 'dart:async';

import 'package:flutter/material.dart';

import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../core/domain/assemblies/floor_type_catalog.dart';
import '../../../../core/domain/assemblies/wall_type_catalog.dart';
import '../../../../core/domain/units/project_unit_settings.dart';
import '../../../authoring/application/geometry/plan_sketch_geometry.dart';
import '../../../authoring/presentation/tools/stair_tool_controller.dart';
import '../../../authoring/presentation/tools/trim_extend_tool_controller.dart';
import '../../../authoring/presentation/tools/wall_tool_controller.dart';
import '../../../elements/domain/types/opening_type_catalog.dart';
import '../viewport/render_scene_viewport_types.dart';
import 'draft_summary_widgets.dart';
import 'draft_tool_controls.dart';
import 'inspector_info_widgets.dart';

/// Active authoring tool card shown in the inspector side panel.
class DraftEditorCard extends StatefulWidget {
  const DraftEditorCard({
    super.key,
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
    this.cameraEyeOffsetMeters = 1.65,
    this.cameraTargetOffsetMeters = 1.65,
    this.cameraFovDegrees = 45.0,
    this.onCameraEyeOffsetChanged,
    this.onCameraTargetOffsetChanged,
    this.onCameraFovChanged,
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
  final double cameraEyeOffsetMeters;
  final double cameraTargetOffsetMeters;
  final double cameraFovDegrees;
  final ValueChanged<double>? onCameraEyeOffsetChanged;
  final ValueChanged<double>? onCameraTargetOffsetChanged;
  final ValueChanged<double>? onCameraFovChanged;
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
  State<DraftEditorCard> createState() => _DraftEditorCardState();
}

class _DraftEditorCardState extends State<DraftEditorCard> {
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
  void didUpdateWidget(covariant DraftEditorCard oldWidget) {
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
      oldWidget.draftSurfaceThicknessMeters,
    );
    _syncController(
      _surfaceHeightController,
      widget.draftSurfaceHeightMeters,
      oldWidget.draftSurfaceHeightMeters,
    );
    _syncController(
      _floorTopController,
      widget.draftFloorTopElevationMeters,
      oldWidget.draftFloorTopElevationMeters,
    );
    _syncController(
      _stairWidthController,
      widget.draftStairWidthMeters,
      oldWidget.draftStairWidthMeters,
    );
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
    if (controller == null || (next - previous).abs() < 1e-9) return;
    final trimmed = controller.text.trim();
    if (trimmed.isEmpty ||
        trimmed == '-' ||
        trimmed == '.' ||
        trimmed == '-.') {
      return;
    }
    final currentParsed =
        unitAware ? _parse(controller.text) : double.tryParse(trimmed);
    if (currentParsed != null && (currentParsed - next).abs() < 1e-6) return;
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
    _surfaceHeightController ??= TextEditingController(
      text: _format(widget.draftSurfaceHeightMeters),
    );
    _floorTopController ??= TextEditingController(
      text: _format(widget.draftFloorTopElevationMeters),
    );
    _stairWidthController ??= TextEditingController(
      text: _format(widget.draftStairWidthMeters),
    );
    _stairLandingController ??= TextEditingController(
      text: _format(widget.draftStairLandingDepthMeters),
    );
    _roofSlopeController ??= TextEditingController(
      text: _angleFormat(widget.roofSlopeDegrees),
    );
    _roofOverhangController ??= TextEditingController(
      text: _format(widget.roofOverhangMeters),
    );
  }

  String _format(double value) =>
      widget.units.formatLength(value, withUnit: false);

  double? _parse(String text) {
    final displayValue = double.tryParse(text.trim());
    return displayValue == null ? null : widget.units.toMeters(displayValue);
  }

  String _angleFormat(double value) => value.toStringAsFixed(1);

  @override
  Widget build(BuildContext context) {
    _ensureControllers();
    final mode = widget.interactionMode;

    return InfoCard(
      title: mode.authoringLabel,
      icon: _toolIcon(mode),
      children: <Widget>[
        _buildBody(mode),
        const SizedBox(height: 12),
        Row(
          children: <Widget>[
            Expanded(
              child: FilledButton(
                onPressed: widget.canConfirm ? widget.onConfirm : null,
                child: Text(_confirmLabel(mode)),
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

  String _confirmLabel(RenderSceneInteractionMode mode) => switch (mode) {
        RenderSceneInteractionMode.trimExtend => 'Trim / Extend',
        RenderSceneInteractionMode.addFloor ||
        RenderSceneInteractionMode.addCeiling ||
        RenderSceneInteractionMode.addRoof ||
        RenderSceneInteractionMode.addWallOpening =>
          'Finish',
        RenderSceneInteractionMode.addSection => 'Qirqimni saqlash',
        RenderSceneInteractionMode.addCamera => 'Kamerani ochish',
        _ => 'Confirm',
      };

  Widget _buildBody(RenderSceneInteractionMode mode) {
    final wall = widget.draftHostWall;
    switch (mode) {
      case RenderSceneInteractionMode.select:
        return const Text('Select mode: tap objects to inspect them.');
      case RenderSceneInteractionMode.addLevel:
      case RenderSceneInteractionMode.moveLevel:
        return LevelDraftSummary(
          start: widget.draftWallStart,
          end: widget.draftWallEnd,
          units: widget.units,
        );
      case RenderSceneInteractionMode.addWall:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            _wallDrawModeButtons(),
            _wallTypeDrop(),
            WallDraftSummary(
              start: widget.draftWallStart,
              end: widget.draftWallEnd,
              units: widget.units,
              drawMode: widget.wallDrawMode,
              arcStart: widget.wallArcStart,
              arcEnd: widget.wallArcEnd,
              arcControl: widget.wallArcControl,
            ),
          ],
        );
      case RenderSceneInteractionMode.addStair:
        return DraftStairEditorControls(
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
        );
      case RenderSceneInteractionMode.moveWall:
        return WallDraftSummary(
          start: widget.draftWallStart,
          end: widget.draftWallEnd,
          units: widget.units,
        );
      case RenderSceneInteractionMode.trimExtend:
        return TrimExtendDraftSummary(
          first: widget.trimFirstWall,
          second: widget.trimSecondWall,
          preview: widget.trimPreview,
          units: widget.units,
        );
      case RenderSceneInteractionMode.addFloor:
      case RenderSceneInteractionMode.addSlab:
      case RenderSceneInteractionMode.addCeiling:
      case RenderSceneInteractionMode.addRoof:
        return DraftSurfaceRoofEditorControls(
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
        );
      case RenderSceneInteractionMode.addColumn:
        return const Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              'Ustun qo‘yish: 2D rejada ustun joylashadigan nuqtani bosing (o‘q va devor burchaklariga avtomatik bog‘lanadi).',
            ),
            SizedBox(height: 10),
            InfoRow(label: 'Standart kesim', value: '400 × 400 mm'),
            SizedBox(height: 4),
            InfoRow(label: 'Avto-kesish', value: 'Devor va balkaga bog‘lanadi'),
          ],
        );
      case RenderSceneInteractionMode.addBeam:
        return const Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              'Balka chizish: ikki ustun yoki nuqta orasini bosing yoxud sudrab torting.',
            ),
            SizedBox(height: 10),
            InfoRow(label: 'Standart kesim', value: '300 × 500 mm (Yuqori)'),
            SizedBox(height: 4),
            InfoRow(label: 'Coping', value: 'Ustunga avtomatik moslashadi'),
          ],
        );
      case RenderSceneInteractionMode.addSection:
        return const Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              'Revit kabi 2D rejada 2 nuqtani bosish yoki sichqoncha/barmoq bilan sudrab qirqim chizig\'ini chizing.',
            ),
            SizedBox(height: 12),
            InfoRow(label: 'Rejim', value: '2D reja qirqimi (Section)'),
            SizedBox(height: 8),
            InfoRow(
              label: 'Qo\'llanma',
              value: 'Rejada 2 nuqtani bosing yoki torting',
            ),
          ],
        );
      case RenderSceneInteractionMode.addCamera:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            const Text(
              'Revit usulida: 1-nuqta kamera turadigan joy, 2-nuqta kamera qaraydigan nishon.',
            ),
            const SizedBox(height: 12),
            _stepperInfoRow(
              label: 'Kamera balandligi (Eye)',
              value: widget.cameraEyeOffsetMeters,
              min: 0.3,
              max: 30.0,
              step: 0.25,
              onChanged: widget.onCameraEyeOffsetChanged,
            ),
            const SizedBox(height: 8),
            _stepperInfoRow(
              label: 'Nishon balandligi (Target)',
              value: widget.cameraTargetOffsetMeters,
              min: 0.0,
              max: 30.0,
              step: 0.25,
              onChanged: widget.onCameraTargetOffsetChanged,
            ),
            const SizedBox(height: 8),
            _stepperInfoRow(
              label: 'Ko‘rish burchagi (FOV °)',
              value: widget.cameraFovDegrees,
              min: 20.0,
              max: 90.0,
              step: 5.0,
              isRawNumber: true,
              onChanged: widget.onCameraFovChanged,
            ),
          ],
        );
      case RenderSceneInteractionMode.addWallOpening:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            InfoRow(
              label: 'Asosiy devor',
              value: wall?.elementId != null
                  ? 'Element #${wall!.elementId}'
                  : 'Devor tanlanmagan',
            ),
            const SizedBox(height: 8),
            _stepperInfoRow(
              label: 'Uzunlik (Length)',
              value: widget.openingWidthMeters,
              min: 0.2,
              max: 20.0,
              allowDirectEdit: true,
              onChanged: widget.onOpeningWidthChanged,
            ),
            const SizedBox(height: 8),
            _stepperInfoRow(
              label: 'Balandlik (Height)',
              value: widget.openingHeightMeters,
              min: 0.3,
              max: 10.0,
              allowDirectEdit: true,
              onChanged: widget.onOpeningHeightChanged,
            ),
            const SizedBox(height: 8),
            _stepperInfoRow(
              label: 'Pastki masofa (Sill)',
              value: widget.openingSillHeightMeters,
              min: 0.0,
              max: 5.0,
              decrementGuardMin: 0.0,
              allowDirectEdit: true,
              onChanged: widget.onOpeningSillHeightChanged,
            ),
            const SizedBox(height: 8),
            const InfoRow(
              label: 'Chizish',
              value: 'Devorda suring yoki nuqtani bosing',
            ),
          ],
        );
      case RenderSceneInteractionMode.addRoom:
      case RenderSceneInteractionMode.addDoor:
      case RenderSceneInteractionMode.addWindow:
      case RenderSceneInteractionMode.moveOpening:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            InfoRow(
              label: 'Host wall',
              value: wall?.elementId?.toString() ?? 'Select a wall',
            ),
            const SizedBox(height: 8),
            OpeningPresetField(
              kind: widget.openingKind,
              units: widget.units,
              widthMeters: widget.openingWidthMeters,
              heightMeters: widget.openingHeightMeters,
              sillHeightMeters: widget.openingSillHeightMeters,
              onChanged: widget.onOpeningPresetChanged,
            ),
            const SizedBox(height: 6),
            const InfoRow(
              label: 'Placement',
              value: 'Tap or drag on the host wall',
            ),
            const SizedBox(height: 8),
            InfoRow(
              label: 'Preview',
              value: wall == null ? 'No wall selected' : 'Ready',
            ),
          ],
        );
    }
  }

  Future<void> _promptNumericValue({
    required String label,
    required double currentValue,
    required double min,
    required double max,
    required bool isRawNumber,
    required ValueChanged<double> onChanged,
  }) async {
    final controller = TextEditingController(
      text: isRawNumber
          ? currentValue.toStringAsFixed(0)
          : widget.units.formatLength(currentValue, withUnit: false),
    );
    final result = await showDialog<double>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(label, style: const TextStyle(fontSize: 16)),
        content: TextField(
          controller: controller,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(
            suffixText: isRawNumber ? '' : widget.units.lengthSymbol,
            border: const OutlineInputBorder(),
          ),
          onSubmitted: (raw) {
            final parsed = double.tryParse(raw.trim());
            if (parsed != null) {
              final meters =
                  isRawNumber ? parsed : widget.units.toMeters(parsed);
              Navigator.of(dialogContext).pop(meters.clamp(min, max));
            }
          },
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Bekor qilish'),
          ),
          FilledButton(
            onPressed: () {
              final parsed = double.tryParse(controller.text.trim());
              if (parsed == null) {
                Navigator.of(dialogContext).pop();
                return;
              }
              final meters =
                  isRawNumber ? parsed : widget.units.toMeters(parsed);
              Navigator.of(dialogContext).pop(meters.clamp(min, max));
            },
            child: const Text('Saqlash'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (result != null && mounted) {
      onChanged(result);
    }
  }

  Widget _stepperInfoRow({
    required String label,
    required double value,
    required double min,
    required double max,
    double step = 0.1,
    bool isRawNumber = false,
    bool allowDirectEdit = false,
    double? decrementGuardMin,
    required ValueChanged<double>? onChanged,
  }) {
    final canDecrement =
        onChanged != null && value > (decrementGuardMin ?? min);
    return Row(
      children: <Widget>[
        Expanded(
          child: InkWell(
            borderRadius: BorderRadius.circular(6),
            onTap: allowDirectEdit && onChanged != null
                ? () => unawaited(_promptNumericValue(
                      label: label,
                      currentValue: value,
                      min: min,
                      max: max,
                      isRawNumber: isRawNumber,
                      onChanged: onChanged,
                    ))
                : null,
            child: InfoRow(
              label: label,
              value: isRawNumber
                  ? value.toStringAsFixed(0)
                  : widget.units.formatLength(value),
            ),
          ),
        ),
        IconButton.filledTonal(
          visualDensity: VisualDensity.compact,
          icon: const Icon(Icons.remove, size: 16),
          onPressed: canDecrement
              ? () => onChanged((value - step).clamp(min, max))
              : null,
        ),
        const SizedBox(width: 4),
        IconButton.filledTonal(
          visualDensity: VisualDensity.compact,
          icon: const Icon(Icons.add, size: 16),
          onPressed: onChanged != null
              ? () => onChanged((value + step).clamp(min, max))
              : null,
        ),
      ],
    );
  }

  IconData _toolIcon(RenderSceneInteractionMode mode) => switch (mode) {
        RenderSceneInteractionMode.addWall ||
        RenderSceneInteractionMode.moveWall ||
        RenderSceneInteractionMode.trimExtend =>
          Icons.view_week_outlined,
        RenderSceneInteractionMode.addFloor ||
        RenderSceneInteractionMode.addSlab =>
          Icons.layers_outlined,
        RenderSceneInteractionMode.addCeiling => Icons.layers_clear_outlined,
        RenderSceneInteractionMode.addRoof => Icons.roofing_outlined,
        RenderSceneInteractionMode.addColumn => Icons.view_column_outlined,
        RenderSceneInteractionMode.addBeam => Icons.horizontal_rule,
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
        RenderSceneInteractionMode.addCamera => Icons.videocam_outlined,
        RenderSceneInteractionMode.select => Icons.ads_click_outlined,
      };

  Widget _wallTypeDrop() {
    if (widget.wallTypes.isEmpty) return const SizedBox.shrink();
    final hasCurrent = widget.wallTypes.any(
      (wallType) => wallType.id == widget.wallTypeId,
    );
    int? initialId = hasCurrent ? widget.wallTypeId : null;
    if (initialId == null && widget.wallTypeId == 0) {
      initialId = (widget.wallTypes
                  .where((t) => t.name.toLowerCase() == 'basic wall')
                  .firstOrNull ??
              widget.wallTypes
                  .where((t) => t.category == WallTypeCategory.generic)
                  .firstOrNull)
          ?.id;
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: DropdownButtonFormField<int>(
        isExpanded: true,
        initialValue: initialId,
        decoration: toolDropdownDecoration('Wall type'),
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
