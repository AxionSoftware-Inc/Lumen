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

class _PlacedSheetViewport extends StatefulWidget {
  const _PlacedSheetViewport({
    super.key,
    required this.placement,
    required this.scene,
    required this.onMove,
    required this.onResize,
    required this.onRemove,
    required this.onPreset,
    this.onScaleChanged,
    this.onAlign,
    this.onBringToFront,
    this.onOpenView,
    this.onPanModel,
    this.onResetPan,
    this.paperPixelsPerMm,
  });

  final SheetViewportPlacement placement;
  final RenderScene scene;
  final ValueChanged<Offset> onMove;
  final ValueChanged<Offset> onResize;
  final VoidCallback onRemove;
  final ValueChanged<SheetViewportLayoutPreset> onPreset;
  final ValueChanged<String>? onScaleChanged;
  final ValueChanged<SheetAlignment>? onAlign;
  final VoidCallback? onBringToFront;
  final VoidCallback? onOpenView;
  final void Function(double deltaX, double deltaY)? onPanModel;
  final VoidCallback? onResetPan;
  final double? paperPixelsPerMm;

  static const List<String> _scaleOptions = <String>[
    'Fit',
    '1:20',
    '1:50',
    '1:100',
    '1:200',
    '1:500',
    'NTS',
  ];

  @override
  State<_PlacedSheetViewport> createState() => _PlacedSheetViewportState();
}

class _PlacedSheetViewportState extends State<_PlacedSheetViewport> {
  bool _panModelMode = false;

  void _handlePan(DragUpdateDetails details) {
    if (_panModelMode && widget.onPanModel != null) {
      final scale = widget.placement.scale;
      double zoom = 50.0;
      if (scale.startsWith('1:') &&
          widget.paperPixelsPerMm != null &&
          widget.paperPixelsPerMm! > 0) {
        final denom = int.tryParse(scale.substring(2).trim());
        if (denom != null && denom > 0) {
          zoom = (1000.0 / denom) * widget.paperPixelsPerMm!;
        }
      }
      final deltaMetersX = -details.delta.dx / zoom;
      final deltaMetersY = details.delta.dy / zoom;
      widget.onPanModel!(deltaMetersX, deltaMetersY);
    } else {
      widget.onMove(details.delta);
    }
  }

  @override
  Widget build(BuildContext context) {
    const bottomBarHeight = 32.0;
    final placement = widget.placement;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: const Color(0xFF64748B), width: 1.2),
        boxShadow: const <BoxShadow>[
          BoxShadow(
            color: Color(0x18000000),
            blurRadius: 5,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Stack(
        fit: StackFit.expand,
        clipBehavior: Clip.none,
        children: <Widget>[
          // Preview area wrapped in RepaintBoundary for isolated, lag-free raster rendering
          Positioned.fill(
            bottom: bottomBarHeight,
            child: RepaintBoundary(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanUpdate: _handlePan,
                child: ClipRect(
                  child: placement.view.kind == SheetViewKind.schedule
                      ? _SheetSchedulePreview(
                          scene: widget.scene,
                          scheduleKind: placement.view.scheduleKind ??
                              ProjectScheduleKind.doors,
                        )
                      : _SheetViewPreview(
                          scene: widget.scene,
                          reference: placement.view,
                          scale: placement.scale,
                          paperPixelsPerMm: widget.paperPixelsPerMm,
                          panX: placement.panX,
                          panY: placement.panY,
                        ),
                ),
              ),
            ),
          ),
          // Pan mode active indicator banner
          if (_panModelMode)
            Positioned(
              top: 4,
              left: 0,
              right: 0,
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0F766E).withValues(alpha: 0.95),
                    borderRadius: BorderRadius.circular(4),
                    boxShadow: const <BoxShadow>[
                      BoxShadow(color: Color(0x24000000), blurRadius: 4, offset: Offset(0, 1)),
                    ],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      const Text(
                        'Pan Mode: Modelni siljiting',
                        style: TextStyle(
                          fontSize: 9,
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      if (widget.onResetPan != null &&
                          (placement.panX != 0.0 || placement.panY != 0.0)) ...[
                        const SizedBox(width: 6),
                        GestureDetector(
                          onTap: widget.onResetPan,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.25),
                              borderRadius: BorderRadius.circular(2),
                            ),
                            child: const Text(
                              'Markazga',
                              style: TextStyle(fontSize: 8.5, color: Colors.white, fontWeight: FontWeight.bold),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          // Architectural View Title Block at bottom
          Positioned(
            left: 0,
            right: 36,
            bottom: 0,
            height: bottomBarHeight,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanUpdate: (details) => widget.onMove(details.delta),
              child: Container(
                decoration: const BoxDecoration(
                  color: Color(0xFFF8FAFC),
                  border: Border(
                    top: BorderSide(color: Color(0xFF64748B), width: 1),
                  ),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Row(
                  children: <Widget>[
                    // View number badge circle
                    Container(
                      width: 18,
                      height: 18,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: const Color(0xFF0F172A), width: 1.2),
                        color: Colors.white,
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        '${placement.viewNumber}',
                        style: const TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            placement.view.label.toUpperCase(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.3,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                          Container(
                            margin: const EdgeInsets.only(top: 1),
                            height: 1,
                            color: const Color(0xFF0F172A),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    // Scale selector chip
                    PopupMenuButton<String>(
                      tooltip: 'Masshtabni o\'zgartirish',
                      padding: EdgeInsets.zero,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(3),
                          border: Border.all(color: const Color(0xFFCBD5E1)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Text(
                              placement.scale,
                              style: const TextStyle(
                                fontSize: 8.5,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF0284C7),
                              ),
                            ),
                            const Icon(Icons.arrow_drop_down, size: 12, color: Color(0xFF0284C7)),
                          ],
                        ),
                      ),
                      onSelected: (scale) => widget.onScaleChanged?.call(scale),
                      itemBuilder: (context) => _PlacedSheetViewport._scaleOptions.map((scale) {
                        final isCurrent = placement.scale == scale;
                        return PopupMenuItem<String>(
                          value: scale,
                          height: 32,
                          child: Text(
                            scale,
                            style: TextStyle(
                              fontWeight: isCurrent ? FontWeight.bold : FontWeight.normal,
                              color: isCurrent ? const Color(0xFF0284C7) : null,
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ],
                ),
              ),
            ),
          ),
          // Top action buttons bar
          Positioned(
            left: 2,
            top: 2,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                // Open View button
                if (widget.onOpenView != null) ...[
                  Tooltip(
                    message: 'Viewni ochish va tahrirlash (Open View)',
                    child: InkResponse(
                      radius: 14,
                      onTap: widget.onOpenView,
                      child: Container(
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0284C7),
                          shape: BoxShape.circle,
                          border: Border.all(color: const Color(0xFF0369A1)),
                          boxShadow: const <BoxShadow>[
                            BoxShadow(color: Color(0x22000000), blurRadius: 3, offset: Offset(0, 1)),
                          ],
                        ),
                        child: const Icon(Icons.open_in_new, size: 12, color: Colors.white),
                      ),
                    ),
                  ),
                  const SizedBox(width: 2),
                ],
                // Pan model toggle
                if (placement.view.kind != SheetViewKind.schedule && widget.onPanModel != null) ...[
                  Tooltip(
                    message: _panModelMode
                        ? 'Model siljitish faol (Pan Mode yoqilgan)'
                        : 'Modelni crop-box ichida siljitish (Pan Model)',
                    child: InkResponse(
                      radius: 14,
                      onTap: () => setState(() => _panModelMode = !_panModelMode),
                      child: Container(
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                          color: _panModelMode ? const Color(0xFF0F766E) : Colors.white.withValues(alpha: 0.92),
                          shape: BoxShape.circle,
                          border: Border.all(color: _panModelMode ? const Color(0xFF0D9488) : const Color(0xFFCBD5E1)),
                          boxShadow: const <BoxShadow>[
                            BoxShadow(color: Color(0x18000000), blurRadius: 3, offset: Offset(0, 1)),
                          ],
                        ),
                        child: Icon(
                          _panModelMode ? Icons.pan_tool : Icons.pan_tool_outlined,
                          size: 12,
                          color: _panModelMode ? Colors.white : const Color(0xFF475569),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 2),
                ],
                // Preset layout button
                PopupMenuButton<SheetViewportLayoutPreset>(
                  tooltip: 'Format va joylashuv (Preset)',
                  padding: EdgeInsets.zero,
                  icon: Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.92),
                      shape: BoxShape.circle,
                      border: Border.all(color: const Color(0xFFCBD5E1)),
                    ),
                    child: const Icon(Icons.dashboard_customize_outlined, size: 13, color: Color(0xFF475569)),
                  ),
                  onSelected: widget.onPreset,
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
                const SizedBox(width: 2),
                // Alignment tools popup
                if (widget.onAlign != null)
                  PopupMenuButton<SheetAlignment>(
                    tooltip: 'Tekislash (Align)',
                    padding: EdgeInsets.zero,
                    icon: Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.92),
                        shape: BoxShape.circle,
                        border: Border.all(color: const Color(0xFFCBD5E1)),
                      ),
                      child: const Icon(Icons.align_horizontal_left_outlined, size: 13, color: Color(0xFF475569)),
                    ),
                    onSelected: widget.onAlign,
                    itemBuilder: (context) => const <PopupMenuEntry<SheetAlignment>>[
                      PopupMenuItem(
                        value: SheetAlignment.alignLeft,
                        child: Row(
                          children: <Widget>[
                            Icon(Icons.align_horizontal_left, size: 18),
                            SizedBox(width: 8),
                            Text('Chap tomonga'),
                          ],
                        ),
                      ),
                      PopupMenuItem(
                        value: SheetAlignment.centerHorizontal,
                        child: Row(
                          children: <Widget>[
                            Icon(Icons.align_horizontal_center, size: 18),
                            SizedBox(width: 8),
                            Text('Gorizontal markazga'),
                          ],
                        ),
                      ),
                      PopupMenuItem(
                        value: SheetAlignment.alignRight,
                        child: Row(
                          children: <Widget>[
                            Icon(Icons.align_horizontal_right, size: 18),
                            SizedBox(width: 8),
                            Text('O\'ng tomonga'),
                          ],
                        ),
                      ),
                      PopupMenuItem(
                        value: SheetAlignment.alignTop,
                        child: Row(
                          children: <Widget>[
                            Icon(Icons.align_vertical_top, size: 18),
                            SizedBox(width: 8),
                            Text('Tepaga'),
                          ],
                        ),
                      ),
                      PopupMenuItem(
                        value: SheetAlignment.centerVertical,
                        child: Row(
                          children: <Widget>[
                            Icon(Icons.align_vertical_center, size: 18),
                            SizedBox(width: 8),
                            Text('Vertikal markazga'),
                          ],
                        ),
                      ),
                      PopupMenuItem(
                        value: SheetAlignment.alignBottom,
                        child: Row(
                          children: <Widget>[
                            Icon(Icons.align_vertical_bottom, size: 18),
                            SizedBox(width: 8),
                            Text('Pastga'),
                          ],
                        ),
                      ),
                    ],
                  ),
                const SizedBox(width: 2),
                // Bring to front
                if (widget.onBringToFront != null)
                  InkResponse(
                    radius: 14,
                    onTap: widget.onBringToFront,
                    child: Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.92),
                        shape: BoxShape.circle,
                        border: Border.all(color: const Color(0xFFCBD5E1)),
                      ),
                      child: const Icon(Icons.flip_to_front_outlined, size: 13, color: Color(0xFF475569)),
                    ),
                  ),
              ],
            ),
          ),
          // Close / Remove button at top-right
          Positioned(
            right: -6,
            top: -6,
            width: 40,
            height: 40,
            child: Center(
              child: InkResponse(
                radius: 18,
                onTap: widget.onRemove,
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
          // Resize corner handle at bottom-right
          Positioned(
            right: 0,
            bottom: 0,
            width: 36,
            height: 36,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanUpdate: (details) => widget.onResize(details.delta),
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
    this.scale = 'Fit',
    this.paperPixelsPerMm,
    this.panX = 0.0,
    this.panY = 0.0,
  });

  final RenderScene scene;
  final SheetViewReference reference;
  final String scale;
  final double? paperPixelsPerMm;
  final double panX;
  final double panY;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        final planCamera = _fitPlanCamera(
          scene.bounds,
          reference.projectionMode,
          size,
          scale: scale,
          paperPixelsPerMm: paperPixelsPerMm,
          panX: panX,
          panY: panY,
        );
        final maxExtent = math.max(
          math.max(scene.bounds.width, scene.bounds.depth),
          scene.bounds.height,
        );
        final aspect = size.width / math.max(size.height, 1.0);
        final zoomScale = (aspect < 1.0 ? 1.75 * aspect : 1.75).clamp(0.6, 2.2);
        final camera = RenderSceneCameraState(
          center: RenderScenePoint(
            x: scene.bounds.center.x + panX,
            y: scene.bounds.center.y + panY,
            z: scene.bounds.center.z,
          ),
          distance: math.max(maxExtent * 2.6, 10),
          yawRadians: math.pi / 4,
          pitchRadians: math.pi / 5.2,
          zoomScale: zoomScale,
        );
        return RepaintBoundary(
          child: CustomPaint(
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
          ),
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

