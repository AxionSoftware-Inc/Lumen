part of 'sheet_canvas.dart';

class _EmptySheetHint extends StatelessWidget {
  const _EmptySheetHint({
    required this.active,
    this.onAddView,
  });

  final bool active;
  final VoidCallback? onAddView;

  @override
  Widget build(BuildContext context) {
    final color = active
        ? Theme.of(context).colorScheme.primary
        : const Color(0xFF64748B);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.06),
        border: Border.all(color: color, style: BorderStyle.solid),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(Icons.drag_indicator, color: color, size: 30),
          const SizedBox(height: 8),
          Text(
            active ? 'Release here' : 'Sheet is empty',
            style: TextStyle(color: color, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 4),
          Text(
            'Long-press a Floor Plan or Section in the browser\nand drag it onto this sheet.',
            textAlign: TextAlign.center,
            style: TextStyle(color: color, fontSize: 11),
          ),
          if (onAddView != null) ...<Widget>[
            const SizedBox(height: 12),
            FilledButton.tonalIcon(
              onPressed: onAddView,
              icon: const Icon(Icons.add_to_photos_outlined, size: 18),
              label: const Text('View tanlash va qo\'shish'),
            ),
          ],
        ],
      ),
    );
  }
}

class _PlacedSheetViewport extends StatelessWidget {
  const _PlacedSheetViewport({
    required this.placement,
    required this.scene,
    required this.onMove,
    required this.onResize,
    required this.onRemove,
    required this.onPreset,
  });

  final SheetViewportPlacement placement;
  final RenderScene scene;
  final ValueChanged<Offset> onMove;
  final ValueChanged<Offset> onResize;
  final VoidCallback onRemove;
  final ValueChanged<SheetViewportLayoutPreset> onPreset;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: const Color(0xFF94A3B8), width: 1.2),
        boxShadow: const <BoxShadow>[
          BoxShadow(
            color: Color(0x14000000),
            blurRadius: 4,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Stack(
        fit: StackFit.expand,
        clipBehavior: Clip.none,
        children: <Widget>[
          // Preview area
          Positioned.fill(
            bottom: 26,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanUpdate: (details) => onMove(details.delta),
              child: ClipRect(
                child: placement.view.kind == SheetViewKind.schedule
                    ? _SheetSchedulePreview(
                        scene: scene,
                        scheduleKind: placement.view.scheduleKind ??
                            ProjectScheduleKind.doors,
                      )
                    : _SheetViewPreview(
                        scene: scene,
                        reference: placement.view,
                      ),
              ),
            ),
          ),
          // Title / drag bar at bottom
          Positioned(
            left: 0,
            right: 36,
            bottom: 0,
            height: 26,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanUpdate: (details) => onMove(details.delta),
              child: DecoratedBox(
                decoration: const BoxDecoration(
                  color: Color(0xFFF8FAFC),
                  border: Border(top: BorderSide(color: Color(0xFF94A3B8), width: 1)),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Row(
                    children: <Widget>[
                      const Icon(Icons.drag_indicator, size: 14, color: Color(0xFF64748B)),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          placement.view.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: Color(0xFF1E293B)),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          // Preset layout button at top-left
          Positioned(
            left: 2,
            top: 2,
            child: PopupMenuButton<SheetViewportLayoutPreset>(
              tooltip: 'Format va joylashuv (Preset)',
              padding: EdgeInsets.zero,
              icon: Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.9),
                  shape: BoxShape.circle,
                  border: Border.all(color: const Color(0xFFCBD5E1)),
                ),
                child: const Icon(Icons.dashboard_customize_outlined, size: 14, color: Color(0xFF475569)),
              ),
              onSelected: onPreset,
              itemBuilder: (context) => const <PopupMenuEntry<SheetViewportLayoutPreset>>[
                PopupMenuItem(
                  value: SheetViewportLayoutPreset.center,
                  child: Row(
                    children: <Widget>[
                      Icon(Icons.crop_square_outlined, size: 18),
                      SizedBox(width: 8),
                      Text('Markaz (Standard)'),
                    ],
                  ),
                ),
                PopupMenuItem(
                  value: SheetViewportLayoutPreset.leftHalf,
                  child: Row(
                    children: <Widget>[
                      Icon(Icons.splitscreen_outlined, size: 18),
                      SizedBox(width: 8),
                      Text('Chap yarim'),
                    ],
                  ),
                ),
                PopupMenuItem(
                  value: SheetViewportLayoutPreset.rightHalf,
                  child: Row(
                    children: <Widget>[
                      Icon(Icons.splitscreen_outlined, size: 18),
                      SizedBox(width: 8),
                      Text('O\'ng yarim'),
                    ],
                  ),
                ),
                PopupMenuItem(
                  value: SheetViewportLayoutPreset.fullSheet,
                  child: Row(
                    children: <Widget>[
                      Icon(Icons.fullscreen_outlined, size: 18),
                      SizedBox(width: 8),
                      Text('Butun varaq'),
                    ],
                  ),
                ),
              ],
            ),
          ),
          // Close / Remove button at top-right (enlarged touch target >= 40dp)
          Positioned(
            right: -6,
            top: -6,
            width: 40,
            height: 40,
            child: Center(
              child: InkResponse(
                radius: 18,
                onTap: onRemove,
                child: Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    shape: BoxShape.circle,
                    border: Border.all(color: const Color(0xFFCBD5E1), width: 1.2),
                    boxShadow: const <BoxShadow>[
                      BoxShadow(color: Color(0x22000000), blurRadius: 4, offset: Offset(0, 1)),
                    ],
                  ),
                  child: const Icon(Icons.close, size: 15, color: Color(0xFFDC2626)),
                ),
              ),
            ),
          ),
          // Resize corner handle at bottom-right (generous 36x36 dp touch target)
          Positioned(
            right: 0,
            bottom: 0,
            width: 36,
            height: 36,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanUpdate: (details) => onResize(details.delta),
              child: Container(
                decoration: const BoxDecoration(
                  color: Color(0xFFF1F5F9),
                  border: Border(
                    top: BorderSide(color: Color(0xFF94A3B8), width: 1),
                    left: BorderSide(color: Color(0xFF94A3B8), width: 1),
                  ),
                ),
                child: const Center(
                  child: Icon(Icons.filter_none, size: 14, color: Color(0xFF475569)),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SheetViewPreview extends StatelessWidget {
  const _SheetViewPreview({
    required this.scene,
    required this.reference,
  });

  final RenderScene scene;
  final SheetViewReference reference;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        final planCamera = _fitPlanCamera(
          scene.bounds,
          reference.projectionMode,
          size,
        );
        final maxExtent = math.max(
          math.max(scene.bounds.width, scene.bounds.depth),
          scene.bounds.height,
        );
        final camera = RenderSceneCameraState(
          center: scene.bounds.center,
          distance: math.max(maxExtent * 2.6, 10),
          yawRadians: math.pi / 4,
          pitchRadians: math.pi / 5.2,
          // The fallback perspective projection is normalized by camera
          // distance. A sheet viewport has no interactive Fit command, so a
          // stable framing multiplier fills the placed rectangle directly.
          zoomScale: 4.2,
        );
        return CustomPaint(
          painter: FallbackRenderScenePainter(
            scene: scene,
            visibleKinds: const <String>{},
            selectedElementIds: const <String>{},
            activeElementId: null,
            selectedLevelId: reference.levelId,
            highlightedElementId: null,
            projectionMode: reference.projectionMode,
            orbitProjectionStyle: reference.orbitProjectionStyle,
            displayStyle: reference.displayStyle,
            camera: camera,
            planCamera: planCamera,
            draftWallStart: null,
            draftWallEnd: null,
            draftOpening: null,
            draftSurface: null,
            draftWallThicknessMeters: 0.2,
            draftWallHeightMeters: 3,
            showObjectLabels: false,
            showReferenceGrid: false,
          ),
          size: Size.infinite,
        );
      },
    );
  }
}

class _SheetSchedulePreview extends StatelessWidget {
  const _SheetSchedulePreview({
    required this.scene,
    required this.scheduleKind,
  });

  final RenderScene scene;
  final ProjectScheduleKind scheduleKind;

  @override
  Widget build(BuildContext context) {
    final tableData = resolveScheduleTableData(scene, scheduleKind);

    return Container(
      color: Colors.white,
      padding: const EdgeInsets.all(4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            color: const Color(0xFF0F766E),
            child: Text(
              tableData.title,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 9.5,
                fontWeight: FontWeight.bold,
                letterSpacing: 0.5,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(height: 2),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.vertical,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: DataTable(
                  headingRowHeight: 22,
                  dataRowMinHeight: 20,
                  dataRowMaxHeight: 24,
                  horizontalMargin: 8,
                  columnSpacing: 12,
                  headingRowColor: WidgetStateProperty.all(const Color(0xFFF1F5F9)),
                  columns: <DataColumn>[
                    for (final h in tableData.headers)
                      DataColumn(
                        label: Text(
                          h,
                          style: const TextStyle(
                            fontSize: 8.5,
                            fontWeight: FontWeight.bold,
                            color: Color(0xFF1E293B),
                          ),
                        ),
                      ),
                  ],
                  rows: <DataRow>[
                    for (var rIdx = 0; rIdx < tableData.rows.length; rIdx++)
                      DataRow(
                        color: WidgetStateProperty.all(
                          rIdx.isEven ? Colors.white : const Color(0xFFF8FAFC),
                        ),
                        cells: <DataCell>[
                          for (final cell in tableData.rows[rIdx])
                            DataCell(
                              Text(
                                cell,
                                style: const TextStyle(
                                  fontSize: 8,
                                  color: Color(0xFF334155),
                                ),
                              ),
                            ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

