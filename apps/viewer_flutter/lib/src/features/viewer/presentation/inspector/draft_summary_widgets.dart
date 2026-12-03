import 'package:flutter/material.dart';

import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../core/domain/units/project_unit_settings.dart';
import '../../../authoring/application/geometry/plan_sketch_geometry.dart';
import '../../../authoring/application/geometry/wall_authoring_geometry.dart';
import '../../../authoring/presentation/tools/trim_extend_tool_controller.dart';
import '../../../authoring/presentation/tools/wall_tool_controller.dart';
import '../../../elements/domain/types/opening_type_catalog.dart';
import '../viewport/render_scene_viewport_types.dart';
import 'inspector_info_widgets.dart';

/// Controls for choosing a floor/ceiling/roof boundary drawing mode and actions.
class SurfaceDrawingInspectorControls extends StatelessWidget {
  const SurfaceDrawingInspectorControls({
    super.key,
    required this.mode,
    required this.drawMode,
    required this.enabled,
    required this.canUndo,
    required this.canCloseBoundary,
    required this.boundaryClosed,
    required this.onDrawModeChanged,
    required this.onUndo,
    required this.onToggleBoundaryClosed,
    required this.onRepairJoins,
    required this.onTrimExtend,
  });

  final RenderSceneInteractionMode mode;
  final RenderSceneSurfaceDrawMode drawMode;
  final bool enabled;
  final bool canUndo;
  final bool canCloseBoundary;
  final bool boundaryClosed;
  final ValueChanged<RenderSceneSurfaceDrawMode> onDrawModeChanged;
  final VoidCallback onUndo;
  final VoidCallback onToggleBoundaryClosed;
  final VoidCallback onRepairJoins;
  final VoidCallback onTrimExtend;

  bool get _supportsAutoRoom =>
      mode == RenderSceneInteractionMode.addFloor ||
      mode == RenderSceneInteractionMode.addSlab ||
      mode == RenderSceneInteractionMode.addCeiling;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final modes = <RenderSceneSurfaceDrawMode>[
      RenderSceneSurfaceDrawMode.pickWalls,
      RenderSceneSurfaceDrawMode.polyline,
      RenderSceneSurfaceDrawMode.rectangle,
      if (_supportsAutoRoom) RenderSceneSurfaceDrawMode.autoRoom,
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text('Boundary method', style: theme.textTheme.labelMedium),
        const SizedBox(height: 5),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: <Widget>[
            for (final option in modes)
              Tooltip(
                message: _surfaceDrawModeHint(option),
                child: ChoiceChip(
                  avatar: Icon(_surfaceDrawModeIcon(option), size: 16),
                  label: Text(_surfaceDrawModeLabel(option)),
                  selected: drawMode == option,
                  onSelected: enabled ? (_) => onDrawModeChanged(option) : null,
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: <Widget>[
            Tooltip(
              message: drawMode == RenderSceneSurfaceDrawMode.polyline &&
                      boundaryClosed
                  ? 'Reopen the boundary before removing a point'
                  : 'Remove the last point or picked wall',
              child: IconButton.filledTonal(
                onPressed: enabled && canUndo ? onUndo : null,
                icon: const Icon(Icons.undo, size: 19),
              ),
            ),
            if (drawMode == RenderSceneSurfaceDrawMode.polyline)
              OutlinedButton.icon(
                onPressed: enabled && (boundaryClosed || canCloseBoundary)
                    ? onToggleBoundaryClosed
                    : null,
                icon: Icon(
                  boundaryClosed
                      ? Icons.lock_open_outlined
                      : Icons.link_outlined,
                  size: 18,
                ),
                label: Text(boundaryClosed ? 'Reopen' : 'Close contour'),
              ),
            PopupMenuButton<_SurfaceDrawingMoreAction>(
              tooltip: 'More surface actions',
              enabled: enabled,
              icon: const Icon(Icons.more_horiz),
              onSelected: (action) {
                switch (action) {
                  case _SurfaceDrawingMoreAction.repairJoins:
                    onRepairJoins();
                  case _SurfaceDrawingMoreAction.trimExtend:
                    onTrimExtend();
                }
              },
              itemBuilder: (context) =>
                  const <PopupMenuEntry<_SurfaceDrawingMoreAction>>[
                PopupMenuItem<_SurfaceDrawingMoreAction>(
                  value: _SurfaceDrawingMoreAction.repairJoins,
                  child: Text('Repair joins'),
                ),
                PopupMenuItem<_SurfaceDrawingMoreAction>(
                  value: _SurfaceDrawingMoreAction.trimExtend,
                  child: Text('Trim / Extend'),
                ),
              ],
            ),
          ],
        ),
      ],
    );
  }
}

enum _SurfaceDrawingMoreAction { repairJoins, trimExtend }

IconData _surfaceDrawModeIcon(RenderSceneSurfaceDrawMode mode) =>
    switch (mode) {
      RenderSceneSurfaceDrawMode.polyline => Icons.polyline_outlined,
      RenderSceneSurfaceDrawMode.rectangle => Icons.crop_square,
      RenderSceneSurfaceDrawMode.pickWalls => Icons.ads_click_outlined,
      RenderSceneSurfaceDrawMode.autoRoom => Icons.meeting_room_outlined,
    };

String _surfaceDrawModeLabel(RenderSceneSurfaceDrawMode mode) => switch (mode) {
      RenderSceneSurfaceDrawMode.polyline => 'Boundary',
      RenderSceneSurfaceDrawMode.rectangle => 'Rectangle',
      RenderSceneSurfaceDrawMode.pickWalls => 'Pick Walls',
      RenderSceneSurfaceDrawMode.autoRoom => 'Auto Room',
    };

String _surfaceDrawModeHint(RenderSceneSurfaceDrawMode mode) => switch (mode) {
      RenderSceneSurfaceDrawMode.polyline =>
        'Draw straight boundary segments, then close the loop',
      RenderSceneSurfaceDrawMode.rectangle => 'Set two opposite corners',
      RenderSceneSurfaceDrawMode.pickWalls =>
        'Select enclosing walls to derive the footprint',
      RenderSceneSurfaceDrawMode.autoRoom =>
        'Select a room to create the system from its boundary',
    };

/// Preset selector for door/window authoring dimensions.
class OpeningPresetField extends StatelessWidget {
  const OpeningPresetField({
    super.key,
    required this.kind,
    required this.widthMeters,
    required this.heightMeters,
    required this.sillHeightMeters,
    required this.onChanged,
    required this.units,
  });

  final String kind;
  final double widthMeters;
  final double heightMeters;
  final double sillHeightMeters;
  final ValueChanged<OpeningPreset> onChanged;
  final ProjectUnitSettings units;

  @override
  Widget build(BuildContext context) {
    final presets = openingPresetsForKind(kind);
    final selected = openingPresetForValues(
      kind: kind,
      widthMeters: widthMeters,
      heightMeters: heightMeters,
      sillHeightMeters: sillHeightMeters,
    );
    return DropdownButtonFormField<String>(
      isExpanded: true,
      initialValue: selected.id,
      decoration: InputDecoration(
        labelText: '${kind == 'window' ? 'Window' : 'Door'} type',
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
      ),
      items: <DropdownMenuItem<String>>[
        for (final preset in presets)
          DropdownMenuItem<String>(
            value: preset.id,
            child: Text(
              preset.labelFor(units),
              overflow: TextOverflow.ellipsis,
            ),
          ),
      ],
      onChanged: (id) {
        if (id == null) return;
        onChanged(presets.firstWhere((preset) => preset.id == id));
      },
    );
  }
}

/// Live geometric summary for straight, rectangle, or arc wall drafts.
class WallDraftSummary extends StatelessWidget {
  const WallDraftSummary({
    super.key,
    required this.start,
    required this.end,
    required this.units,
    this.drawMode = WallDrawMode.straight,
    this.arcStart,
    this.arcEnd,
    this.arcControl,
  });

  final RenderScenePoint? start;
  final RenderScenePoint? end;
  final ProjectUnitSettings units;
  final WallDrawMode drawMode;
  final RenderScenePoint? arcStart;
  final RenderScenePoint? arcEnd;
  final RenderScenePoint? arcControl;

  @override
  Widget build(BuildContext context) {
    if (drawMode == WallDrawMode.arc) {
      return _buildArcSummary();
    }
    if (start == null || end == null) {
      return Text(
        drawMode == WallDrawMode.rectangle
            ? 'Tap once to set the first rectangle corner.'
            : 'Tap once to set the wall start point.',
      );
    }

    final width = (end!.x - start!.x).abs();
    final depth = (end!.y - start!.y).abs();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        InfoRow(
          label: 'Start',
          value: '(${units.formatLength(start!.x, withUnit: false)}, '
              '${units.formatLength(start!.y, withUnit: false)})',
        ),
        InfoRow(
          label: 'End',
          value: '(${units.formatLength(end!.x, withUnit: false)}, '
              '${units.formatLength(end!.y, withUnit: false)})',
        ),
        if (drawMode == WallDrawMode.rectangle) ...<Widget>[
          InfoRow(label: 'Width', value: units.formatLength(width)),
          InfoRow(label: 'Depth', value: units.formatLength(depth)),
        ] else
          InfoRow(
            label: 'Length',
            value: units.formatLength(start!.distanceTo(end!)),
          ),
      ],
    );
  }

  Widget _buildArcSummary() {
    final firstPoint = arcStart;
    final secondPoint = arcEnd;
    final bendPoint = arcControl;
    if (firstPoint == null) {
      return const Text('Tap the first point of the curved wall.');
    }
    if (secondPoint == null) {
      return InfoRow(
        label: 'First point',
        value: '(${units.formatLength(firstPoint.x, withUnit: false)}, '
            '${units.formatLength(firstPoint.y, withUnit: false)}) · '
            'tap second point',
      );
    }
    if (bendPoint == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          InfoRow(
            label: 'Chord',
            value: units.formatLength(firstPoint.distanceTo(secondPoint)),
          ),
          const Text(
              'The midpoint handle is ready. Drag it to set the radius.'),
        ],
      );
    }
    final geometry = WallAuthoringGeometry.arcFromThreePoints(
      first: firstPoint,
      second: secondPoint,
      bend: bendPoint,
    );
    if (geometry == null) {
      return const Text('Arc needs a larger radius and a visible bend.');
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        InfoRow(
          label: 'Radius',
          value: units.formatLength(geometry.radiusMeters),
        ),
        InfoRow(
          label: 'Angle',
          value: '${geometry.sweepDegrees.abs().toStringAsFixed(1)}°',
        ),
        const InfoRow(
          label: 'Model',
          value: '1 curved wall',
        ),
      ],
    );
  }
}

/// Summary of selected wall endpoints for Trim/Extend.
class TrimExtendDraftSummary extends StatelessWidget {
  const TrimExtendDraftSummary({
    super.key,
    required this.first,
    required this.second,
    required this.preview,
    required this.units,
  });

  final TrimExtendWallSelection? first;
  final TrimExtendWallSelection? second;
  final PlanSketchTrimResult? preview;
  final ProjectUnitSettings units;

  String _endpointLabel(PlanSketchEndpoint endpoint) =>
      endpoint == PlanSketchEndpoint.start ? 'Start' : 'End';

  @override
  Widget build(BuildContext context) {
    if (first == null) {
      return const Text(
        'Tap the first wall near the endpoint you want to edit.',
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        InfoRow(
          label: 'First wall',
          value:
              '#${first!.wall.elementId} · ${_endpointLabel(first!.endpoint)}',
        ),
        if (second == null)
          const Padding(
            padding: EdgeInsets.only(top: 6),
            child: Text(
              'Now tap the second wall near the endpoint to trim or extend.',
            ),
          )
        else ...<Widget>[
          InfoRow(
            label: 'Second wall',
            value:
                '#${second!.wall.elementId} · ${_endpointLabel(second!.endpoint)}',
          ),
          if (preview != null)
            InfoRow(
              label: 'Join point',
              value:
                  '(${units.formatLength(preview!.intersection.x, withUnit: false)}, '
                  '${units.formatLength(preview!.intersection.y, withUnit: false)})',
            )
          else
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text(
                'These endpoints would create a parallel or very short result. Choose another endpoint.',
              ),
            ),
        ],
      ],
    );
  }
}

/// Summary of elevation and line coordinates for level drafting/moving.
class LevelDraftSummary extends StatelessWidget {
  const LevelDraftSummary({
    super.key,
    required this.start,
    required this.end,
    required this.units,
  });

  final RenderScenePoint? start;
  final RenderScenePoint? end;
  final ProjectUnitSettings units;

  @override
  Widget build(BuildContext context) {
    if (start == null || end == null) {
      return const Text(
        'Fasad (Elevation) ko‘rinishida kerakli balandlikni bosing yoki barmoq bilan chiziq torting. Balandlik avtomatik 0.1m va qavat balandligiga snap bo‘ladi.',
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        InfoRow(
          label: 'Elevation',
          value: units.formatLength(end!.z),
        ),
        InfoRow(
          label: 'Line',
          value: '(${units.formatLength(start!.x, withUnit: false)}, '
              '${units.formatLength(start!.z, withUnit: false)}) → '
              '(${units.formatLength(end!.x, withUnit: false)}, '
              '${units.formatLength(end!.z, withUnit: false)})',
        ),
      ],
    );
  }
}

/// Summary of boundary points/walls/bounds for floor, ceiling, and roof drafts.
class SurfaceDraftSummary extends StatelessWidget {
  const SurfaceDraftSummary({
    super.key,
    required this.mode,
    required this.start,
    required this.end,
    required this.pointCount,
    required this.wallCount,
    required this.drawMode,
    required this.units,
  });

  final RenderSceneInteractionMode mode;
  final RenderScenePoint? start;
  final RenderScenePoint? end;
  final int pointCount;
  final int wallCount;
  final RenderSceneSurfaceDrawMode drawMode;
  final ProjectUnitSettings units;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = switch (drawMode) {
      RenderSceneSurfaceDrawMode.pickWalls => wallCount == 0
          ? 'No boundary walls selected'
          : wallCount == 1
              ? '1 boundary wall selected'
              : '$wallCount boundary walls selected',
      RenderSceneSurfaceDrawMode.polyline => '$pointCount boundary points',
      RenderSceneSurfaceDrawMode.autoRoom =>
        mode == RenderSceneInteractionMode.addRoof
            ? 'Auto Room unavailable for roofs'
            : 'Room boundary detection',
      RenderSceneSurfaceDrawMode.rectangle => start == null || end == null
          ? 'Rectangle not started'
          : 'Rectangle ready',
    };
    final hasBounds = start != null && end != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          status,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        if (hasBounds) ...<Widget>[
          const SizedBox(height: 4),
          InfoRow(
            label: 'Bounds',
            value:
                '${units.formatLength((end!.x - start!.x).abs(), withUnit: false)} × '
                '${units.formatLength((end!.y - start!.y).abs())}',
          ),
        ],
      ],
    );
  }
}
