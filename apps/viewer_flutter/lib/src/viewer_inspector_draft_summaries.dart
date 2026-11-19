// ignore_for_file: unused_element, unused_element_parameter

part of 'viewer_app.dart';

class _SurfaceDrawingInspectorControls extends StatelessWidget {
  const _SurfaceDrawingInspectorControls({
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

class _OpeningPresetField extends StatelessWidget {
  const _OpeningPresetField({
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

class _WallDraftSummary extends StatelessWidget {
  const _WallDraftSummary({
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
        _InfoRow(
          label: 'Start',
          value: '(${units.formatLength(start!.x, withUnit: false)}, '
              '${units.formatLength(start!.y, withUnit: false)})',
        ),
        _InfoRow(
          label: 'End',
          value: '(${units.formatLength(end!.x, withUnit: false)}, '
              '${units.formatLength(end!.y, withUnit: false)})',
        ),
        if (drawMode == WallDrawMode.rectangle) ...<Widget>[
          _InfoRow(label: 'Width', value: units.formatLength(width)),
          _InfoRow(label: 'Depth', value: units.formatLength(depth)),
        ] else
          _InfoRow(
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
      return _InfoRow(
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
          _InfoRow(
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
        _InfoRow(
          label: 'Radius',
          value: units.formatLength(geometry.radiusMeters),
        ),
        _InfoRow(
          label: 'Angle',
          value: '${geometry.sweepDegrees.abs().toStringAsFixed(1)}°',
        ),
        const _InfoRow(
          label: 'Model',
          value: '1 curved wall',
        ),
      ],
    );
  }
}

class _TrimExtendDraftSummary extends StatelessWidget {
  const _TrimExtendDraftSummary({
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
        _InfoRow(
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
          _InfoRow(
            label: 'Second wall',
            value:
                '#${second!.wall.elementId} · ${_endpointLabel(second!.endpoint)}',
          ),
          if (preview != null)
            _InfoRow(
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

class _LevelDraftSummary extends StatelessWidget {
  const _LevelDraftSummary({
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
        'In elevation view, tap twice: the first tap sets height and the second sets the level line length.',
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _InfoRow(
          label: 'Elevation',
          value: units.formatLength(end!.z),
        ),
        _InfoRow(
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

class _SurfaceDraftSummary extends StatelessWidget {
  const _SurfaceDraftSummary({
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
          _InfoRow(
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
