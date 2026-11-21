// ignore_for_file: unused_element, unused_element_parameter

part of 'viewer_app.dart';

InputDecoration _toolDropdownDecoration(String label) => InputDecoration(
      labelText: label,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
    );

Widget _buildStairLevelDrop({
  required String label,
  required int? value,
  required List<RenderSceneLevel> levels,
  required ProjectUnitSettings units,
  required ValueChanged<int?> onChanged,
}) {
  final hasCurrent =
      value != null && levels.any((level) => level.levelId == value);
  return Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: DropdownButtonFormField<int>(
      isExpanded: true,
      initialValue: hasCurrent ? value : null,
      decoration: _toolDropdownDecoration(label),
      hint: Text('Select $label'),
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

Widget _buildRoofLevelDrop({
  required List<RenderSceneLevel> levels,
  required int? roofLevelId,
  required ProjectUnitSettings units,
  required ValueChanged<int>? onRoofLevelChanged,
}) {
  if (levels.isEmpty) return const SizedBox.shrink();
  final currentLevelId = roofLevelId;
  final hasCurrent =
      currentLevelId != null && levels.any((l) => l.levelId == currentLevelId);
  return Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: DropdownButtonFormField<int>(
      isExpanded: true,
      initialValue: hasCurrent ? currentLevelId : levels.first.levelId,
      decoration: _toolDropdownDecoration('Roof level (Qavat)'),
      hint: const Text('Select roof level'),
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
      onChanged: (value) {
        if (value != null && onRoofLevelChanged != null) {
          onRoofLevelChanged(value);
        }
      },
    ),
  );
}

Widget _buildRoofAssemblyDrop({
  required List<FloorTypeDefinition> roofTypes,
  required int roofAssemblyId,
  required ProjectUnitSettings units,
  required ValueChanged<int> onRoofAssemblyChanged,
}) {
  if (roofTypes.isEmpty) {
    return const Padding(
      padding: EdgeInsets.only(bottom: 6),
      child: _InfoRow(label: 'Roof material', value: 'Default roof'),
    );
  }
  final hasCurrent = roofTypes.any((roofType) => roofType.id == roofAssemblyId);
  return Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: DropdownButtonFormField<int>(
      isExpanded: true,
      initialValue: hasCurrent ? roofAssemblyId : null,
      decoration: _toolDropdownDecoration('Roof material'),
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
  );
}

Widget _buildRoofTypeDrop({
  required int roofType,
  required ValueChanged<int> onRoofTypeChanged,
}) =>
    Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: DropdownButtonFormField<int>(
        isExpanded: true,
        initialValue: roofType,
        decoration: _toolDropdownDecoration('Roof type'),
        items: const <DropdownMenuItem<int>>[
          DropdownMenuItem(value: 0, child: Text('Flat')),
          DropdownMenuItem(value: 1, child: Text('Simple gable')),
          DropdownMenuItem(value: 2, child: Text('Auto footprint (L/U)')),
        ],
        onChanged: (value) {
          if (value != null) onRoofTypeChanged(value);
        },
      ),
    );

Widget _buildFloorTypeDrop({
  required List<FloorTypeDefinition> floorTypes,
  required int floorAssemblyId,
  required ValueChanged<int> onFloorAssemblyChanged,
}) {
  if (floorTypes.isEmpty) return const SizedBox.shrink();
  final hasCurrent =
      floorTypes.any((floorType) => floorType.id == floorAssemblyId);
  return Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: DropdownButtonFormField<int>(
      isExpanded: true,
      initialValue: hasCurrent ? floorAssemblyId : null,
      decoration: _toolDropdownDecoration('Floor type'),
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
  );
}

class _DraftStairEditorControls extends StatelessWidget {
  const _DraftStairEditorControls({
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
        SegmentedButton<int>(
          segments: const <ButtonSegment<int>>[
            ButtonSegment<int>(value: 0, label: Text('To\'g\'ri')),
            ButtonSegment<int>(value: 1, label: Text('L-shakl')),
            ButtonSegment<int>(value: 2, label: Text('U-shakl')),
          ],
          selected: <int>{stairLayoutKind},
          onSelectionChanged: (values) {
            if (values.isNotEmpty) {
              onStairLayoutChanged(values.first);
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
              final isSel = stairStepCount == steps;
              return ChoiceChip(
                label: Text('$steps pog\'ona'),
                selected: isSel,
                onSelected: (selected) {
                  if (selected) {
                    onStairStepCountChanged?.call(steps);
                  }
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
          _buildStairLevelDrop(
            label: 'Base level (Joylashgan qavat)',
            value: stairBaseLevelId,
            levels: stairLevels,
            units: units,
            onChanged: onStairBaseLevelChanged,
          ),
        ] else ...<Widget>[
          _buildStairLevelDrop(
            label: 'Base level',
            value: stairBaseLevelId,
            levels: stairLevels,
            units: units,
            onChanged: onStairBaseLevelChanged,
          ),
          _buildStairLevelDrop(
            label: 'Top level',
            value: stairTopLevelId,
            levels: stairLevels,
            units: units,
            onChanged: onStairTopLevelChanged,
          ),
        ],
        _WallDraftSummary(
          start: draftWallStart,
          end: draftWallEnd,
          units: units,
        ),
        const SizedBox(height: 8),
        _NumericField(
          label: 'Width (${units.lengthSymbol})',
          controller: stairWidthController,
          onChanged: (value) {
            final parsed = parse(value);
            if (parsed != null) onStairWidthChanged(parsed);
          },
          onEditingComplete: () {
            final parsed = parse(stairWidthController.text.trim());
            if (parsed != null) {
              onStairWidthChanged(parsed);
            } else {
              stairWidthController.text = format(draftStairWidthMeters);
            }
          },
        ),
        if (stairLayoutKind != 0) ...<Widget>[
          const SizedBox(height: 6),
          _NumericField(
            label: 'Landing (${units.lengthSymbol})',
            controller: stairLandingController,
            onChanged: (value) {
              final parsed = parse(value);
              if (parsed != null) {
                onStairLandingDepthChanged(parsed);
              }
            },
            onEditingComplete: () {
              final parsed = parse(stairLandingController.text.trim());
              if (parsed != null) {
                onStairLandingDepthChanged(parsed);
              } else {
                stairLandingController.text =
                    format(draftStairLandingDepthMeters);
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

class _DraftSurfaceRoofEditorControls extends StatelessWidget {
  const _DraftSurfaceRoofEditorControls({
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
        _SurfaceDraftSummary(
          mode: mode,
          units: units,
          start: draftSurfaceStart,
          end: draftSurfaceEnd,
          pointCount: draftSurfacePointCount,
          wallCount: draftSurfaceWallCount,
          drawMode: surfaceDrawMode,
        ),
        const SizedBox(height: 8),
        _SurfaceDrawingInspectorControls(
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
        _NumericField(
          label: 'Thickness (${units.lengthSymbol})',
          controller: surfaceThicknessController,
          onChanged: (value) {
            final parsed = parse(value);
            if (parsed != null) {
              onSurfaceThicknessChanged(parsed);
            }
          },
          onEditingComplete: () {
            final parsed = parse(surfaceThicknessController.text.trim());
            if (parsed != null) {
              onSurfaceThicknessChanged(parsed);
            } else {
              surfaceThicknessController.text =
                  format(draftSurfaceThicknessMeters);
            }
          },
        ),
        if (mode == RenderSceneInteractionMode.addFloor)
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _buildFloorTypeDrop(
                floorTypes: floorTypes,
                floorAssemblyId: floorAssemblyId,
                onFloorAssemblyChanged: onFloorAssemblyChanged,
              ),
              _NumericField(
                label: 'Top elevation (${units.lengthSymbol})',
                controller: floorTopController,
                onChanged: (value) {
                  final parsed = parse(value);
                  if (parsed != null) {
                    onFloorTopElevationChanged(parsed);
                  }
                },
                onEditingComplete: () {
                  final parsed = parse(floorTopController.text.trim());
                  if (parsed != null) {
                    onFloorTopElevationChanged(parsed);
                  } else {
                    floorTopController.text =
                        format(draftFloorTopElevationMeters);
                  }
                },
              ),
            ],
          )
        else if (mode == RenderSceneInteractionMode.addCeiling)
          _NumericField(
            label: 'Height offset (${units.lengthSymbol})',
            controller: surfaceHeightController,
            onChanged: (value) {
              final parsed = parse(value);
              if (parsed != null) {
                onSurfaceHeightChanged(parsed);
              }
            },
            onEditingComplete: () {
              final parsed = parse(surfaceHeightController.text.trim());
              if (parsed != null) {
                onSurfaceHeightChanged(parsed);
              } else {
                surfaceHeightController.text =
                    format(draftSurfaceHeightMeters);
              }
            },
          )
        else ...<Widget>[
          _buildRoofLevelDrop(
            levels: levels,
            roofLevelId: roofLevelId,
            units: units,
            onRoofLevelChanged: onRoofLevelChanged,
          ),
          _buildRoofAssemblyDrop(
            roofTypes: roofTypes,
            roofAssemblyId: roofAssemblyId,
            units: units,
            onRoofAssemblyChanged: onRoofAssemblyChanged,
          ),
          _buildRoofTypeDrop(
            roofType: roofType,
            onRoofTypeChanged: onRoofTypeChanged,
          ),
          if (roofType != 0)
            _NumericField(
              label: 'Slope (degrees)',
              controller: roofSlopeController,
              onChanged: (value) {
                final trimmed = value.trim();
                if (trimmed.isEmpty ||
                    trimmed == '-' ||
                    trimmed == '.' ||
                    trimmed == '-.') {
                  return;
                }
                final parsed = double.tryParse(trimmed);
                if (parsed != null) onRoofSlopeChanged(parsed);
              },
              onEditingComplete: () {
                final parsed = double.tryParse(roofSlopeController.text.trim());
                if (parsed != null) {
                  onRoofSlopeChanged(parsed);
                } else {
                  roofSlopeController.text = angleFormat(roofSlopeDegrees);
                }
              },
            ),
          _NumericField(
            label: 'Overhang (${units.lengthSymbol})',
            controller: roofOverhangController,
            onChanged: (value) {
              final trimmed = value.trim();
              if (trimmed.isEmpty ||
                  trimmed == '-' ||
                  trimmed == '.' ||
                  trimmed == '-.') {
                return;
              }
              final parsed = parse(trimmed);
              if (parsed != null) onRoofOverhangChanged(parsed);
            },
            onEditingComplete: () {
              final parsed = parse(roofOverhangController.text.trim());
              if (parsed != null) {
                onRoofOverhangChanged(parsed);
              } else {
                roofOverhangController.text = format(roofOverhangMeters);
              }
            },
          ),
        ],
      ],
    );
  }
}
