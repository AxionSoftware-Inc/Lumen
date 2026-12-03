import 'package:flutter/material.dart';

import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../core/domain/assemblies/floor_type_catalog.dart';
import '../../../../core/domain/units/project_unit_settings.dart';
import '../../../authoring/presentation/tools/stair_tool_controller.dart';
import '../viewport/render_scene_viewport_types.dart';
import 'draft_summary_widgets.dart';
import 'inspector_info_widgets.dart';
import 'numeric_field.dart';

/// Shared input decoration for authoring tool dropdowns.
InputDecoration toolDropdownDecoration(String label) => InputDecoration(
      labelText: label,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
    );

Widget _buildLevelDropdown({
  required String label,
  required int? value,
  required List<RenderSceneLevel> levels,
  required ProjectUnitSettings units,
  required ValueChanged<int?>? onChanged,
  String? hintText,
}) {
  final hasCurrent =
      value != null && levels.any((level) => level.levelId == value);
  return Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: DropdownButtonFormField<int>(
      isExpanded: true,
      initialValue: hasCurrent ? value : null,
      decoration: toolDropdownDecoration(label),
      hint: Text(hintText ?? 'Select $label'),
      items: <DropdownMenuItem<int>>[
        for (final level in levels)
          DropdownMenuItem<int>(
            value: level.levelId,
            child: Text(
              '${level.name} (${units.formatLength(level.elevationMeters)})',
              overflow: TextOverflow.ellipsis,
            ),
          ),
      ],
      onChanged: levels.isEmpty ? null : onChanged,
    ),
  );
}

Widget _buildNumericDraftField({
  required String label,
  required TextEditingController controller,
  required double fallbackValue,
  required ValueChanged<double> onValueChanged,
  required String Function(double) format,
  required double? Function(String) parse,
  bool ignoreIncompleteInput = false,
}) {
  return NumericField(
    label: label,
    controller: controller,
    onChanged: (value) {
      if (ignoreIncompleteInput) {
        final trimmed = value.trim();
        if (trimmed.isEmpty ||
            trimmed == '-' ||
            trimmed == '.' ||
            trimmed == '-.') {
          return;
        }
      }
      final parsed = parse(value);
      if (parsed != null) onValueChanged(parsed);
    },
    onEditingComplete: () {
      final parsed = parse(controller.text.trim());
      if (parsed != null) {
        onValueChanged(parsed);
      } else {
        controller.text = format(fallbackValue);
      }
    },
  );
}

/// Stair authoring controls for layout, height mode, levels, and dimensions.
class DraftStairEditorControls extends StatelessWidget {
  const DraftStairEditorControls({
    super.key,
    required this.stairLayoutKind,
    required this.stairHeightMode,
    required this.stairStepCount,
    required this.stairLevels,
    required this.stairBaseLevelId,
    required this.stairTopLevelId,
    required this.draftWallStart,
    required this.draftWallEnd,
    required this.units,
    required this.stairWidthController,
    required this.stairLandingController,
    required this.draftStairWidthMeters,
    required this.draftStairLandingDepthMeters,
    required this.stairFlipTurnDirection,
    required this.stairRailingEnabled,
    required this.onStairLayoutChanged,
    this.onStairHeightModeChanged,
    this.onStairStepCountChanged,
    required this.onStairBaseLevelChanged,
    required this.onStairTopLevelChanged,
    required this.onStairWidthChanged,
    required this.onStairLandingDepthChanged,
    this.onStairFlipTurnDirectionChanged,
    required this.onStairRailingChanged,
    required this.format,
    required this.parse,
  });

  final int stairLayoutKind;
  final StairHeightMode stairHeightMode;
  final int stairStepCount;
  final List<RenderSceneLevel> stairLevels;
  final int? stairBaseLevelId;
  final int? stairTopLevelId;
  final RenderScenePoint? draftWallStart;
  final RenderScenePoint? draftWallEnd;
  final ProjectUnitSettings units;
  final TextEditingController stairWidthController;
  final TextEditingController stairLandingController;
  final double draftStairWidthMeters;
  final double draftStairLandingDepthMeters;
  final bool stairFlipTurnDirection;
  final bool stairRailingEnabled;
  final ValueChanged<int> onStairLayoutChanged;
  final ValueChanged<StairHeightMode>? onStairHeightModeChanged;
  final ValueChanged<int>? onStairStepCountChanged;
  final ValueChanged<int?> onStairBaseLevelChanged;
  final ValueChanged<int?> onStairTopLevelChanged;
  final ValueChanged<double> onStairWidthChanged;
  final ValueChanged<double> onStairLandingDepthChanged;
  final ValueChanged<bool>? onStairFlipTurnDirectionChanged;
  final ValueChanged<bool> onStairRailingChanged;
  final String Function(double) format;
  final double? Function(String) parse;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        const Text(
          'Zina shaklini tanlang va qavat/pog\'onalarni moslang:',
          style: TextStyle(fontSize: 12),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: <Widget>[
            for (final item in const <(int, String)>[
              (0, 'To\'g\'ri'),
              (1, 'L-shakl'),
              (2, 'U-shakl'),
              (3, 'Erkin'),
            ])
              ChoiceChip(
                label: Text(item.$2, softWrap: false),
                selected: stairLayoutKind == item.$1,
                onSelected: (selected) {
                  if (selected) onStairLayoutChanged(item.$1);
                },
              ),
          ],
        ),
        if (stairLayoutKind == 1 || stairLayoutKind == 2) ...<Widget>[
          const SizedBox(height: 6),
          OutlinedButton.icon(
            onPressed: () =>
                onStairFlipTurnDirectionChanged?.call(!stairFlipTurnDirection),
            icon: const Icon(Icons.swap_horiz, size: 18),
            label: Text(
              stairFlipTurnDirection
                  ? 'Burilish: O\'ngga (Aylantirish)'
                  : 'Burilish: Chapga (Aylantirish)',
            ),
          ),
        ],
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
          selected: <StairHeightMode>{stairHeightMode},
          onSelectionChanged: (values) {
            if (values.isNotEmpty) {
              onStairHeightModeChanged?.call(values.first);
            }
          },
        ),
        const SizedBox(height: 8),
        if (stairHeightMode == StairHeightMode.shortSteps) ...<Widget>[
          const Text(
            'Pog\'onalar soni:',
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 6,
            children: <int>[2, 3, 4, 5, 6, 8].map((steps) {
              return ChoiceChip(
                label: Text('$steps pog\'ona'),
                selected: stairStepCount == steps,
                onSelected: (selected) {
                  if (selected) onStairStepCountChanged?.call(steps);
                },
              );
            }).toList(),
          ),
          const SizedBox(height: 4),
          Text(
            'Balandlik: ~${(stairStepCount * 0.175).toStringAsFixed(2)} m (har biri 17.5 sm)',
            style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
          ),
          const SizedBox(height: 6),
          _buildLevelDropdown(
            label: 'Base level (Joylashgan qavat)',
            value: stairBaseLevelId,
            levels: stairLevels,
            units: units,
            onChanged: onStairBaseLevelChanged,
            hintText: 'Select Base level',
          ),
        ] else ...<Widget>[
          _buildLevelDropdown(
            label: 'Base level',
            value: stairBaseLevelId,
            levels: stairLevels,
            units: units,
            onChanged: onStairBaseLevelChanged,
          ),
          _buildLevelDropdown(
            label: 'Top level',
            value: stairTopLevelId,
            levels: stairLevels,
            units: units,
            onChanged: onStairTopLevelChanged,
          ),
        ],
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Text(
            stairLayoutKind == 3
                ? 'Rejada boshlang\'ich va burilish nuqtalarini ketma-ket bosing, so\'ng Confirm tugmasini bosing.'
                : stairLayoutKind == 0
                    ? 'Rejada boshlang\'ich va oxirgi nuqtani bosing.'
                    : 'Rejada birinchi marshni belgilang yoki barcha burilish nuqtalarini bosing.',
            style: const TextStyle(fontSize: 11.5, color: Color(0xFF475569)),
          ),
        ),
        const SizedBox(height: 8),
        _buildNumericDraftField(
          label: 'Width (${units.lengthSymbol})',
          controller: stairWidthController,
          fallbackValue: draftStairWidthMeters,
          onValueChanged: onStairWidthChanged,
          format: format,
          parse: parse,
        ),
        if (stairLayoutKind != 0) ...<Widget>[
          const SizedBox(height: 6),
          _buildNumericDraftField(
            label: 'Landing (${units.lengthSymbol})',
            controller: stairLandingController,
            fallbackValue: draftStairLandingDepthMeters,
            onValueChanged: onStairLandingDepthChanged,
            format: format,
            parse: parse,
          ),
          const SizedBox(height: 6),
          Row(
            children: <Widget>[
              const Text('Burilish:', style: TextStyle(fontSize: 12)),
              const SizedBox(width: 8),
              ChoiceChip(
                label: const Text('↰ Chapga'),
                selected: !stairFlipTurnDirection,
                onSelected: onStairFlipTurnDirectionChanged == null
                    ? null
                    : (_) => onStairFlipTurnDirectionChanged!(false),
              ),
              const SizedBox(width: 6),
              ChoiceChip(
                label: const Text('↱ O\'ngga'),
                selected: stairFlipTurnDirection,
                onSelected: onStairFlipTurnDirectionChanged == null
                    ? null
                    : (_) => onStairFlipTurnDirectionChanged!(true),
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
            value: stairRailingEnabled,
            onChanged: onStairRailingChanged,
          ),
        ],
      ],
    );
  }
}

/// Floor, ceiling, and roof authoring controls.
class DraftSurfaceRoofEditorControls extends StatelessWidget {
  const DraftSurfaceRoofEditorControls({
    super.key,
    required this.mode,
    required this.units,
    required this.draftSurfaceStart,
    required this.draftSurfaceEnd,
    required this.draftSurfacePointCount,
    required this.draftSurfaceWallCount,
    required this.surfaceDrawMode,
    required this.surfaceControlsEnabled,
    required this.canSurfaceUndo,
    required this.canCloseSurfaceBoundary,
    required this.surfaceBoundaryClosed,
    required this.onSurfaceDrawModeChanged,
    required this.onSurfaceUndo,
    required this.onSurfaceToggleBoundaryClosed,
    required this.onSurfaceRepairJoins,
    required this.onSurfaceTrimExtend,
    required this.surfaceThicknessController,
    required this.surfaceHeightController,
    required this.floorTopController,
    required this.roofSlopeController,
    required this.roofOverhangController,
    required this.draftSurfaceThicknessMeters,
    required this.draftSurfaceHeightMeters,
    required this.draftFloorTopElevationMeters,
    required this.roofSlopeDegrees,
    required this.roofOverhangMeters,
    required this.onSurfaceThicknessChanged,
    required this.onSurfaceHeightChanged,
    required this.onFloorTopElevationChanged,
    required this.onRoofSlopeChanged,
    required this.onRoofOverhangChanged,
    required this.floorTypes,
    required this.floorAssemblyId,
    required this.onFloorAssemblyChanged,
    required this.levels,
    required this.roofLevelId,
    this.onRoofLevelChanged,
    required this.roofTypes,
    required this.roofAssemblyId,
    required this.onRoofAssemblyChanged,
    required this.roofType,
    required this.onRoofTypeChanged,
    required this.format,
    required this.parse,
    required this.angleFormat,
  });

  final RenderSceneInteractionMode mode;
  final ProjectUnitSettings units;
  final RenderScenePoint? draftSurfaceStart;
  final RenderScenePoint? draftSurfaceEnd;
  final int draftSurfacePointCount;
  final int draftSurfaceWallCount;
  final RenderSceneSurfaceDrawMode surfaceDrawMode;
  final bool surfaceControlsEnabled;
  final bool canSurfaceUndo;
  final bool canCloseSurfaceBoundary;
  final bool surfaceBoundaryClosed;
  final ValueChanged<RenderSceneSurfaceDrawMode> onSurfaceDrawModeChanged;
  final VoidCallback onSurfaceUndo;
  final VoidCallback onSurfaceToggleBoundaryClosed;
  final VoidCallback onSurfaceRepairJoins;
  final VoidCallback onSurfaceTrimExtend;
  final TextEditingController surfaceThicknessController;
  final TextEditingController surfaceHeightController;
  final TextEditingController floorTopController;
  final TextEditingController roofSlopeController;
  final TextEditingController roofOverhangController;
  final double draftSurfaceThicknessMeters;
  final double draftSurfaceHeightMeters;
  final double draftFloorTopElevationMeters;
  final double roofSlopeDegrees;
  final double roofOverhangMeters;
  final ValueChanged<double> onSurfaceThicknessChanged;
  final ValueChanged<double> onSurfaceHeightChanged;
  final ValueChanged<double> onFloorTopElevationChanged;
  final ValueChanged<double> onRoofSlopeChanged;
  final ValueChanged<double> onRoofOverhangChanged;
  final List<FloorTypeDefinition> floorTypes;
  final int floorAssemblyId;
  final ValueChanged<int> onFloorAssemblyChanged;
  final List<RenderSceneLevel> levels;
  final int? roofLevelId;
  final ValueChanged<int>? onRoofLevelChanged;
  final List<FloorTypeDefinition> roofTypes;
  final int roofAssemblyId;
  final ValueChanged<int> onRoofAssemblyChanged;
  final int roofType;
  final ValueChanged<int> onRoofTypeChanged;
  final String Function(double) format;
  final double? Function(String) parse;
  final String Function(double) angleFormat;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        SurfaceDraftSummary(
          mode: mode,
          units: units,
          start: draftSurfaceStart,
          end: draftSurfaceEnd,
          pointCount: draftSurfacePointCount,
          wallCount: draftSurfaceWallCount,
          drawMode: surfaceDrawMode,
        ),
        const SizedBox(height: 8),
        SurfaceDrawingInspectorControls(
          mode: mode,
          drawMode: surfaceDrawMode,
          enabled: surfaceControlsEnabled,
          canUndo: canSurfaceUndo,
          canCloseBoundary: canCloseSurfaceBoundary,
          boundaryClosed: surfaceBoundaryClosed,
          onDrawModeChanged: onSurfaceDrawModeChanged,
          onUndo: onSurfaceUndo,
          onToggleBoundaryClosed: onSurfaceToggleBoundaryClosed,
          onRepairJoins: onSurfaceRepairJoins,
          onTrimExtend: onSurfaceTrimExtend,
        ),
        const SizedBox(height: 8),
        _buildNumericDraftField(
          label: 'Thickness (${units.lengthSymbol})',
          controller: surfaceThicknessController,
          fallbackValue: draftSurfaceThicknessMeters,
          onValueChanged: onSurfaceThicknessChanged,
          format: format,
          parse: parse,
        ),
        if (mode == RenderSceneInteractionMode.addFloor ||
            mode == RenderSceneInteractionMode.addSlab) ...<Widget>[
          if (floorTypes.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: DropdownButtonFormField<int>(
                isExpanded: true,
                initialValue: floorTypes.any((t) => t.id == floorAssemblyId)
                    ? floorAssemblyId
                    : null,
                decoration: toolDropdownDecoration('Floor type'),
                hint: const Text('Select floor type'),
                items: <DropdownMenuItem<int>>[
                  for (final floorType in floorTypes)
                    DropdownMenuItem<int>(
                      value: floorType.id,
                      child: Text(
                        '${floorType.name} · ${floorType.surfaceLabel}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (value) {
                  if (value != null) onFloorAssemblyChanged(value);
                },
              ),
            ),
          _buildNumericDraftField(
            label: 'Top elevation (${units.lengthSymbol})',
            controller: floorTopController,
            fallbackValue: draftFloorTopElevationMeters,
            onValueChanged: onFloorTopElevationChanged,
            format: format,
            parse: parse,
          ),
        ] else if (mode == RenderSceneInteractionMode.addCeiling)
          _buildNumericDraftField(
            label: 'Height offset (${units.lengthSymbol})',
            controller: surfaceHeightController,
            fallbackValue: draftSurfaceHeightMeters,
            onValueChanged: onSurfaceHeightChanged,
            format: format,
            parse: parse,
          )
        else ...<Widget>[
          if (levels.isNotEmpty)
            _buildLevelDropdown(
              label: 'Roof level (Qavat)',
              value: levels.any((l) => l.levelId == roofLevelId)
                  ? roofLevelId
                  : levels.first.levelId,
              levels: levels,
              units: units,
              onChanged: (value) {
                if (value != null && onRoofLevelChanged != null) {
                  onRoofLevelChanged!(value);
                }
              },
              hintText: 'Select roof level',
            ),
          if (roofTypes.isEmpty)
            const Padding(
              padding: EdgeInsets.only(bottom: 6),
              child: InfoRow(label: 'Roof material', value: 'Default roof'),
            )
          else
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: DropdownButtonFormField<int>(
                isExpanded: true,
                initialValue: roofTypes.any((t) => t.id == roofAssemblyId)
                    ? roofAssemblyId
                    : null,
                decoration: toolDropdownDecoration('Roof material'),
                hint: const Text('Select roof material'),
                items: <DropdownMenuItem<int>>[
                  for (final roofType in roofTypes)
                    DropdownMenuItem<int>(
                      value: roofType.id,
                      child: Text(
                        '${roofType.name} · ${units.formatLength(roofType.totalThicknessMeters)}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (value) {
                  if (value != null) onRoofAssemblyChanged(value);
                },
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: DropdownButtonFormField<int>(
              isExpanded: true,
              initialValue: roofType,
              decoration: toolDropdownDecoration('Roof type'),
              items: const <DropdownMenuItem<int>>[
                DropdownMenuItem(value: 0, child: Text('Flat')),
                DropdownMenuItem(value: 1, child: Text('Simple gable')),
                DropdownMenuItem(
                  value: 2,
                  child: Text('Auto footprint (L/U)'),
                ),
              ],
              onChanged: (value) {
                if (value != null) onRoofTypeChanged(value);
              },
            ),
          ),
          if (roofType != 0)
            _buildNumericDraftField(
              label: 'Slope (degrees)',
              controller: roofSlopeController,
              fallbackValue: roofSlopeDegrees,
              onValueChanged: onRoofSlopeChanged,
              format: angleFormat,
              parse: (v) => double.tryParse(v.trim()),
              ignoreIncompleteInput: true,
            ),
          _buildNumericDraftField(
            label: 'Overhang (${units.lengthSymbol})',
            controller: roofOverhangController,
            fallbackValue: roofOverhangMeters,
            onValueChanged: onRoofOverhangChanged,
            format: format,
            parse: parse,
            ignoreIncompleteInput: true,
          ),
        ],
      ],
    );
  }
}
