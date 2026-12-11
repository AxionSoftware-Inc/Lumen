part of 'sheet_canvas.dart';

/// Real 2D BIM Viewport for Sheets (millimeter paper space).
///
/// Renders the sheet paper, Revit-style vertical title block, placed live
/// viewports, alignment guides, and "Activate View" editing inside a single
/// unified 2D pan/zoom canvas — matching Revit's Sheet architecture.
class _Sheet2dViewport extends StatefulWidget {
  const _Sheet2dViewport({
    required this.sheet,
    required this.controller,
    required this.fallbackScene,
    required this.resolvedScenes,
    required this.onPlaceView,
    required this.onAddView,
    required this.onEditSheet,
    required this.onOpenPdf,
    required this.onClose,
    this.onOpenView,
  });

  final ProjectSheet sheet;
  final SheetWorkspaceController controller;
  final RenderScene fallbackScene;
  final Map<String, RenderScene> resolvedScenes;
  final SheetViewDropCallback onPlaceView;
  final VoidCallback onAddView;
  final VoidCallback onEditSheet;
  final VoidCallback onOpenPdf;
  final VoidCallback onClose;
  final ValueChanged<SheetViewReference>? onOpenView;

  @override
  State<_Sheet2dViewport> createState() => _Sheet2dViewportState();
}

enum _SheetDragAction {
  none,
  panCamera,
  movePlacement,
  resizeBottomRight,
  panActivatedModel,
}

class _Sheet2dViewportState extends State<_Sheet2dViewport> {
  static const double _titleBarMm = 18.0;
  static const double _marginMm = 10.0;
  static const double _minZoom = 0.2;
  static const double _maxZoom = 18.0;

  static final Map<String, ui.Picture> _vectorCache = <String, ui.Picture>{};
  static const int _maxCacheEntries = 32;

  final Map<String, RenderScene> _localSceneCache = <String, RenderScene>{};
  RenderScene? _lastFallbackScene;

  String? _fittedSheetId;
  Size? _lastViewportSize;
  Offset _cameraCenterMm = Offset.zero;
  double _zoomPxPerMm = 1.0;

  String? _selectedPlacementId;
  String? _activatedPlacementId;
  bool _dragHover = false;

  // Gesture state
  _SheetDragAction _dragAction = _SheetDragAction.none;
  Offset _startFocal = Offset.zero;
  Offset _startCameraCenterMm = Offset.zero;
  double _startZoom = 1.0;
  List<double> _activeAlignGuidesXMm = const <double>[];
  List<double> _activeAlignGuidesYMm = const <double>[];

  // Throttle picture recording notifications
  final Set<String> _pendingRecordKeys = <String>{};

  @override
  void didUpdateWidget(covariant _Sheet2dViewport oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sheet.id != widget.sheet.id) {
      _fittedSheetId = null;
      _selectedPlacementId = null;
      _activatedPlacementId = null;
      _activeAlignGuidesXMm = const <double>[];
      _activeAlignGuidesYMm = const <double>[];
    }
    if (!identical(oldWidget.fallbackScene, widget.fallbackScene)) {
      _localSceneCache.clear();
      _lastFallbackScene = widget.fallbackScene;
    }
  }

  void _ensureCameraFitted(Size viewportSize) {
    if (viewportSize.width < 16 || viewportSize.height < 16) return;
    _lastViewportSize = viewportSize;
    if (_fittedSheetId == widget.sheet.id) return;
    _fittedSheetId = widget.sheet.id;
    const paddingPx = 28.0;
    final usableW = math.max(1.0, viewportSize.width - paddingPx * 2);
    final usableH = math.max(1.0, viewportSize.height - paddingPx * 2);
    _zoomPxPerMm = math
        .min(usableW / widget.sheet.widthMm, usableH / widget.sheet.heightMm)
        .clamp(_minZoom, _maxZoom);
    _cameraCenterMm = Offset(
      widget.sheet.widthMm * 0.5,
      widget.sheet.heightMm * 0.5,
    );
  }

  Offset _paperToScreen(Offset mm, Size size) => Offset(
        size.width * 0.5 + (mm.dx - _cameraCenterMm.dx) * _zoomPxPerMm,
        size.height * 0.5 + (mm.dy - _cameraCenterMm.dy) * _zoomPxPerMm,
      );

  Offset _screenToPaper(Offset px, Size size) => Offset(
        _cameraCenterMm.dx + (px.dx - size.width * 0.5) / _zoomPxPerMm,
        _cameraCenterMm.dy + (px.dy - size.height * 0.5) / _zoomPxPerMm,
      );

  Rect _placementRectMm(SheetViewportPlacement p) => Rect.fromLTWH(
        p.left * widget.sheet.widthMm,
        p.top * widget.sheet.heightMm,
        p.width * widget.sheet.widthMm,
        p.height * widget.sheet.heightMm,
      );

  Rect _placementDrawRectMm(SheetViewportPlacement p) {
    final full = _placementRectMm(p);
    final bar = math.min(_titleBarMm, full.height * 0.25);
    return Rect.fromLTRB(full.left, full.top, full.right, full.bottom - bar);
  }

  double _titleBlockWidthMm() =>
      (widget.sheet.widthMm * 0.13).clamp(115.0, 160.0);

  Rect _titleBlockRectMm() {
    final tbW = _titleBlockWidthMm();
    return Rect.fromLTRB(
      widget.sheet.widthMm - _marginMm - tbW,
      _marginMm,
      widget.sheet.widthMm - _marginMm,
      widget.sheet.heightMm - _marginMm,
    );
  }

  RenderScene _resolvePlacementScene(SheetViewportPlacement placement) {
    final preResolved = widget.resolvedScenes[placement.view.id];
    if (preResolved != null) return preResolved;
    if (!identical(_lastFallbackScene, widget.fallbackScene)) {
      _localSceneCache.clear();
      _lastFallbackScene = widget.fallbackScene;
    }
    return _localSceneCache.putIfAbsent(
      placement.view.id,
      () => _sceneForReference(widget.fallbackScene, placement.view),
    );
  }

  String _pictureKeyFor(
    SheetViewportPlacement placement,
    RenderScene scene,
    Size drawMmSize,
  ) {
    final cb = placement.view.cropBounds;
    final cropKey = cb != null && cb.isFinite
        ? '${cb.min.x.toStringAsFixed(2)},${cb.min.y.toStringAsFixed(2)},${cb.max.x.toStringAsFixed(2)},${cb.max.y.toStringAsFixed(2)}'
        : 'full';
    return 's2d|${scene.sceneVersion}|${scene.objectCount}|'
        '${placement.view.id}|${placement.view.levelId}|$cropKey|'
        '${placement.view.projectionMode.name}|${placement.view.displayStyle.name}|'
        '${placement.scale}|${placement.panX.toStringAsFixed(2)}|${placement.panY.toStringAsFixed(2)}|'
        '${drawMmSize.width.round()}x${drawMmSize.height.round()}';
  }

  ui.Picture? _getOrSchedulePicture(
    SheetViewportPlacement placement,
    RenderScene scene,
    Size drawMmSize,
  ) {
    if (drawMmSize.width < 4 || drawMmSize.height < 4) return null;
    final key = _pictureKeyFor(placement, scene, drawMmSize);
    final cached = _vectorCache[key];
    if (cached != null) return cached;

    if (_pendingRecordKeys.add(key)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _pendingRecordKeys.remove(key);
        if (!mounted || _vectorCache.containsKey(key)) return;
        final picture = _recordViewportVectorPicture(
          placement: placement,
          scene: scene,
          drawMmSize: drawMmSize,
        );
        if (_vectorCache.length >= _maxCacheEntries) {
          final oldestKey = _vectorCache.keys.first;
          _vectorCache.remove(oldestKey)?.dispose();
        }
        _vectorCache[key] = picture;
        if (mounted) setState(() {});
      });
    }
    return null;
  }

  ui.Picture _recordViewportVectorPicture({
    required SheetViewportPlacement placement,
    required RenderScene scene,
    required Size drawMmSize,
  }) {
    // Record at 1 logical px = 1 paper mm so canvas.scale(_zoomPxPerMm) keeps
    // every line, duct, pipe, and label razor-sharp at any zoom magnification.
    final planCamera = _fitPlanCamera(
      scene.bounds,
      placement.view.projectionMode,
      drawMmSize,
      cropBounds: placement.view.cropBounds,
      scale: placement.scale,
      paperPixelsPerMm: 1.0,
      panX: placement.panX,
      panY: placement.panY,
    );
    final maxExtent = math.max(
      math.max(scene.bounds.width, scene.bounds.depth),
      scene.bounds.height,
    );
    final aspect = drawMmSize.width / math.max(drawMmSize.height, 1.0);
    final zoomScale = (aspect < 1.0 ? 1.75 * aspect : 1.75).clamp(0.6, 2.2);
    final RenderSceneCameraState camera;
    final importedCam = placement.view.camera;
    if (importedCam != null) {
      final fx = importedCam.forward.x;
      final fy = importedCam.forward.y;
      final fz = importedCam.forward.z;
      final fLen = math.sqrt(fx * fx + fy * fy + fz * fz);
      final nfx = fLen > 1e-6 ? fx / fLen : 0.7071;
      final nfy = fLen > 1e-6 ? fy / fLen : 0.7071;
      final nfz = fLen > 1e-6 ? fz / fLen : -0.35;
      final bc = scene.bounds.center;
      final dist = math
          .sqrt((bc.x - importedCam.eye.x) * (bc.x - importedCam.eye.x) +
              (bc.y - importedCam.eye.y) * (bc.y - importedCam.eye.y) +
              (bc.z - importedCam.eye.z) * (bc.z - importedCam.eye.z))
          .clamp(4.0, 120.0);
      camera = RenderSceneCameraState(
        center: RenderScenePoint(
          x: importedCam.eye.x + nfx * dist + placement.panX,
          y: importedCam.eye.y + nfy * dist + placement.panY,
          z: importedCam.eye.z + nfz * dist,
        ),
        distance: dist,
        yawRadians: math.atan2(nfy, -nfx),
        pitchRadians: math.asin((-nfz).clamp(-0.98, 0.98)),
        zoomScale: 1.0,
        fovDegrees: importedCam.isPerspective ? 48.0 : 35.0,
      );
    } else {
      camera = RenderSceneCameraState(
        center: RenderScenePoint(
          x: scene.bounds.center.x + placement.panX,
          y: scene.bounds.center.y + placement.panY,
          z: scene.bounds.center.z,
        ),
        distance: math.max(maxExtent * 2.6, 10),
        yawRadians: math.pi / 4,
        pitchRadians: math.pi / 5.2,
        zoomScale: zoomScale,
      );
    }

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder, Offset.zero & drawMmSize);
    final painter = FallbackRenderScenePainter(
      scene: scene,
      visibleKinds: const <String>{},
      selectedElementIds: const <String>{},
      activeElementId: null,
      selectedLevelId: placement.view.levelId,
      highlightedElementId: null,
      projectionMode: placement.view.projectionMode,
      orbitProjectionStyle: placement.view.orbitProjectionStyle,
      displayStyle: placement.view.displayStyle,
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
      isSheetViewport: true,
    );
    painter.paint(canvas, drawMmSize);
    return recorder.endRecording();
  }

  SheetViewportPlacement? _hitTestPlacement(Offset paperMm) {
    final placements = widget.sheet.placements;
    for (var i = placements.length - 1; i >= 0; i--) {
      if (_placementRectMm(placements[i]).contains(paperMm)) {
        return placements[i];
      }
    }
    return null;
  }

  bool _hitTestResizeCorner(Offset screenPos, Size viewportSize) {
    if (_selectedPlacementId == null) return false;
    final p = widget.sheet.placements
        .where((e) => e.id == _selectedPlacementId)
        .firstOrNull;
    if (p == null) return false;
    final brScreen = _paperToScreen(_placementRectMm(p).bottomRight, viewportSize);
    return (screenPos - brScreen).distance <= 22.0;
  }

  void _handleTapAt(Offset localPos, Size viewportSize) {
    final paperMm = _screenToPaper(localPos, viewportSize);
    final hit = _hitTestPlacement(paperMm);
    if (hit != null) {
      if (_activatedPlacementId != null && _activatedPlacementId != hit.id) {
        setState(() => _activatedPlacementId = null);
      }
      setState(() => _selectedPlacementId = hit.id);
      widget.controller.reorderPlacement(hit.id, bringToFront: true);
      return;
    }

    if (_activatedPlacementId != null) {
      setState(() => _activatedPlacementId = null);
      return;
    }

    if (_titleBlockRectMm().contains(paperMm)) {
      widget.onEditSheet();
      return;
    }

    if (_selectedPlacementId != null) {
      setState(() => _selectedPlacementId = null);
    }
  }

  void _handleDoubleTapAt(Offset localPos, Size viewportSize) {
    final paperMm = _screenToPaper(localPos, viewportSize);
    final hit = _hitTestPlacement(paperMm);
    if (hit == null) {
      // Double-tap empty sheet to fit sheet to screen
      setState(() {
        _fittedSheetId = null;
        _ensureCameraFitted(viewportSize);
      });
      return;
    }
    // Activate View in place (or open full view editor)
    if (_activatedPlacementId == hit.id) {
      widget.onOpenView?.call(hit.view);
    } else {
      setState(() {
        _selectedPlacementId = hit.id;
        _activatedPlacementId = hit.id;
      });
    }
  }

  void _handlePointerSignal(PointerSignalEvent event, Size viewportSize) {
    if (event is! PointerScrollEvent) return;
    final factor = event.scrollDelta.dy < 0 ? 1.12 : 0.89;
    final nextZoom = (_zoomPxPerMm * factor).clamp(_minZoom, _maxZoom);
    final focalMm = _screenToPaper(event.localPosition, viewportSize);
    setState(() {
      _zoomPxPerMm = nextZoom;
      _cameraCenterMm = Offset(
        focalMm.dx - (event.localPosition.dx - viewportSize.width * 0.5) / nextZoom,
        focalMm.dy - (event.localPosition.dy - viewportSize.height * 0.5) / nextZoom,
      );
    });
  }

  void _handleScaleStart(ScaleStartDetails details, Size viewportSize) {
    _startFocal = details.localFocalPoint;
    _startCameraCenterMm = _cameraCenterMm;
    _startZoom = _zoomPxPerMm;
    _activeAlignGuidesXMm = const <double>[];
    _activeAlignGuidesYMm = const <double>[];

    if (details.pointerCount >= 2) {
      _dragAction = _SheetDragAction.panCamera;
      return;
    }

    if (_hitTestResizeCorner(details.localFocalPoint, viewportSize)) {
      _dragAction = _SheetDragAction.resizeBottomRight;
      return;
    }

    final paperMm = _screenToPaper(details.localFocalPoint, viewportSize);
    if (_activatedPlacementId != null) {
      final active = widget.sheet.placements
          .where((e) => e.id == _activatedPlacementId)
          .firstOrNull;
      if (active != null && _placementDrawRectMm(active).contains(paperMm)) {
        _dragAction = _SheetDragAction.panActivatedModel;
        return;
      }
    }

    if (_selectedPlacementId != null) {
      final sel = widget.sheet.placements
          .where((e) => e.id == _selectedPlacementId)
          .firstOrNull;
      if (sel != null && _placementRectMm(sel).contains(paperMm)) {
        _dragAction = _SheetDragAction.movePlacement;
        return;
      }
    }

    _dragAction = _SheetDragAction.panCamera;
  }

  void _handleScaleUpdate(ScaleUpdateDetails details, Size viewportSize) {
    if (details.pointerCount >= 2 || _dragAction == _SheetDragAction.panCamera) {
      final nextZoom = (_startZoom * details.scale).clamp(_minZoom, _maxZoom);
      final focalDelta = details.localFocalPoint - _startFocal;
      setState(() {
        _zoomPxPerMm = nextZoom;
        _cameraCenterMm =
            _startCameraCenterMm - focalDelta / math.max(nextZoom, 1e-4);
      });
      return;
    }

    final deltaScreen = details.focalPointDelta;
    if (deltaScreen == Offset.zero) return;

    if (_dragAction == _SheetDragAction.movePlacement &&
        _selectedPlacementId != null) {
      final dxNorm = (deltaScreen.dx / _zoomPxPerMm) / widget.sheet.widthMm;
      final dyNorm = (deltaScreen.dy / _zoomPxPerMm) / widget.sheet.heightMm;
      widget.controller.movePlacement(_selectedPlacementId!, dxNorm, dyNorm);
      _updateAlignmentGuides();
      return;
    }

    if (_dragAction == _SheetDragAction.resizeBottomRight &&
        _selectedPlacementId != null) {
      final dwNorm = (deltaScreen.dx / _zoomPxPerMm) / widget.sheet.widthMm;
      final dhNorm = (deltaScreen.dy / _zoomPxPerMm) / widget.sheet.heightMm;
      widget.controller.resizePlacement(_selectedPlacementId!, dwNorm, dhNorm);
      return;
    }

    if (_dragAction == _SheetDragAction.panActivatedModel &&
        _activatedPlacementId != null) {
      final p = widget.sheet.placements
          .where((e) => e.id == _activatedPlacementId)
          .firstOrNull;
      if (p == null) return;
      final scene = _resolvePlacementScene(p);
      final drawMm = _placementDrawRectMm(p).size;
      final cam = _fitPlanCamera(
        scene.bounds,
        p.view.projectionMode,
        drawMm,
        cropBounds: p.view.cropBounds,
        scale: p.scale,
        paperPixelsPerMm: 1.0,
        panX: p.panX,
        panY: p.panY,
      );
      final deltaMm = deltaScreen / _zoomPxPerMm;
      final deltaMetersX = -deltaMm.dx / math.max(cam.zoom, 1e-4);
      final deltaMetersY = deltaMm.dy / math.max(cam.zoom, 1e-4);
      widget.controller
          .panPlacementModel(_activatedPlacementId!, deltaMetersX, deltaMetersY);
    }
  }

  void _updateAlignmentGuides() {
    final selId = _selectedPlacementId;
    if (selId == null) return;
    final sel =
        widget.sheet.placements.where((e) => e.id == selId).firstOrNull;
    if (sel == null) return;
    final selRect = _placementRectMm(sel);
    const tolMm = 6.0;
    final gx = <double>[];
    final gy = <double>[];
    for (final other in widget.sheet.placements) {
      if (other.id == selId) continue;
      final oRect = _placementRectMm(other);
      if ((selRect.left - oRect.left).abs() <= tolMm) gx.add(oRect.left);
      if ((selRect.center.dx - oRect.center.dx).abs() <= tolMm) {
        gx.add(oRect.center.dx);
      }
      if ((selRect.top - oRect.top).abs() <= tolMm) gy.add(oRect.top);
      if ((selRect.bottom - oRect.bottom).abs() <= tolMm) gy.add(oRect.bottom);
    }
    setState(() {
      _activeAlignGuidesXMm = gx;
      _activeAlignGuidesYMm = gy;
    });
  }

  void _handleScaleEnd(ScaleEndDetails details) {
    _dragAction = _SheetDragAction.none;
    if (_activeAlignGuidesXMm.isNotEmpty || _activeAlignGuidesYMm.isNotEmpty) {
      setState(() {
        _activeAlignGuidesXMm = const <double>[];
        _activeAlignGuidesYMm = const <double>[];
      });
    }
  }

  Future<void> _acceptDrop(
    DragTargetDetails<SheetViewReference> details,
    Size viewportSize,
  ) async {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final local = box.globalToLocal(details.offset);
    final paperMm = _screenToPaper(local, viewportSize);
    final accepted = await widget.onPlaceView(
      details.data,
      (paperMm.dx / widget.sheet.widthMm).clamp(0.0, 1.0),
      (paperMm.dy / widget.sheet.heightMm).clamp(0.0, 1.0),
    );
    if (!mounted || accepted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('${details.data.label} bu sheetda allaqachon bor.'),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final viewportSize = constraints.biggest;
        _ensureCameraFitted(viewportSize);

        // Prepare pure-vector ui.Pictures for all placed views in 1px=1mm space
        final pictures = <String, ui.Picture>{};
        for (final p in widget.sheet.placements) {
          if (p.view.kind == SheetViewKind.schedule) continue;
          final scene = _resolvePlacementScene(p);
          final drawSize = _placementDrawRectMm(p).size;
          final pic = _getOrSchedulePicture(p, scene, drawSize);
          if (pic != null) pictures[p.id] = pic;
        }

        final selected = _selectedPlacementId == null
            ? null
            : widget.sheet.placements
                .where((e) => e.id == _selectedPlacementId)
                .firstOrNull;

        final isDarkSurround = Theme.of(context).brightness == Brightness.dark;
        Offset? lastTapDownLocal;

        return DragTarget<SheetViewReference>(
          onWillAcceptWithDetails: (_) {
            setState(() => _dragHover = true);
            return true;
          },
          onLeave: (_) => setState(() => _dragHover = false),
          onAcceptWithDetails: (details) {
            setState(() => _dragHover = false);
            unawaited(_acceptDrop(details, viewportSize));
          },
          builder: (context, _, __) {
            return Listener(
              onPointerSignal: (e) => _handlePointerSignal(e, viewportSize),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (d) => lastTapDownLocal = d.localPosition,
                onTap: () {
                  if (lastTapDownLocal != null) {
                    _handleTapAt(lastTapDownLocal!, viewportSize);
                  }
                },
                onDoubleTapDown: (d) => lastTapDownLocal = d.localPosition,
                onDoubleTap: () {
                  if (lastTapDownLocal != null) {
                    _handleDoubleTapAt(lastTapDownLocal!, viewportSize);
                  }
                },
                onScaleStart: (d) => _handleScaleStart(d, viewportSize),
                onScaleUpdate: (d) => _handleScaleUpdate(d, viewportSize),
                onScaleEnd: _handleScaleEnd,
                child: Stack(
                  fit: StackFit.expand,
                  children: <Widget>[
                    // Unified 2D BIM Sheet Canvas (paper + title block + live vector viewports)
                    RepaintBoundary(
                      child: CustomPaint(
                        painter: _Sheet2dViewportPainter(
                          sheet: widget.sheet,
                          cameraCenterMm: _cameraCenterMm,
                          zoomPxPerMm: _zoomPxPerMm,
                          isDarkSurround: isDarkSurround,
                          showGrid: widget.controller.showGrid,
                          dragHover: _dragHover,
                          selectedPlacementId: _selectedPlacementId,
                          activatedPlacementId: _activatedPlacementId,
                          pictures: pictures,
                          titleBarMm: _titleBarMm,
                          marginMm: _marginMm,
                          titleBlockWidthMm: _titleBlockWidthMm(),
                          alignGuidesXMm: _activeAlignGuidesXMm,
                          alignGuidesYMm: _activeAlignGuidesYMm,
                        ),
                        size: Size.infinite,
                      ),
                    ),

                    // Interactive Schedule tables positioned in screen space
                    for (final p in widget.sheet.placements)
                      if (p.view.kind == SheetViewKind.schedule)
                        _buildScheduleOverlay(p, viewportSize),

                    // Empty sheet call-to-action
                    if (widget.sheet.placements.isEmpty)
                      Center(
                        child: _EmptySheetHint(
                          active: _dragHover,
                          onAddView: widget.onAddView,
                        ),
                      ),

                    // Floating Revit Viewport contextual toolbar & corner delete when selected
                    if (selected != null) ...[
                      _buildSelectedToolbar(selected, viewportSize),
                      _buildSelectedCornerDelete(selected, viewportSize),
                    ],

                    // Compact floating Sheet tools at top-right (replaces heavy top bar)
                    _buildCompactSheetTools(context),

                    // Activated View status pill (Revit "Activate View" mode)
                    if (_activatedPlacementId != null)
                      Positioned(
                        top: 10,
                        left: 0,
                        right: 0,
                        child: Center(
                          child: Material(
                            color: const Color(0xFF0F766E),
                            borderRadius: BorderRadius.circular(20),
                            elevation: 3,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 5,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  const Icon(Icons.layers_outlined,
                                      size: 14, color: Colors.white),
                                  const SizedBox(width: 6),
                                  const Text(
                                    'View faol — modelni siljiting yoki ikki marta bosing',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                      color: Colors.white,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  GestureDetector(
                                    onTap: () => setState(
                                        () => _activatedPlacementId = null),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: Colors.white
                                            .withValues(alpha: 0.22),
                                        borderRadius:
                                            BorderRadius.circular(12),
                                      ),
                                      child: const Text(
                                        'Yopish',
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w700,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildScheduleOverlay(
    SheetViewportPlacement p,
    Size viewportSize,
  ) {
    final drawMm = _placementDrawRectMm(p);
    final tl = _paperToScreen(drawMm.topLeft, viewportSize);
    final w = drawMm.width * _zoomPxPerMm;
    final h = drawMm.height * _zoomPxPerMm;
    if (w < 24 || h < 24) return const SizedBox.shrink();
    return Positioned(
      left: tl.dx,
      top: tl.dy,
      width: w,
      height: h,
      child: ClipRect(
        child: _SheetSchedulePreview(
          scene: _resolvePlacementScene(p),
          scheduleKind: p.view.scheduleKind ?? ProjectScheduleKind.doors,
        ),
      ),
    );
  }

  Widget _buildSelectedToolbar(
    SheetViewportPlacement selected,
    Size viewportSize,
  ) {
    final rectMm = _placementRectMm(selected);
    final topLeft = _paperToScreen(rectMm.topLeft, viewportSize);
    final isActivated = _activatedPlacementId == selected.id;
    final left = topLeft.dx
        .clamp(8.0, math.max(8.0, viewportSize.width - 290.0))
        .toDouble();
    final top = (topLeft.dy - 38.0)
        .clamp(8.0, math.max(8.0, viewportSize.height - 44.0))
        .toDouble();

    return Positioned(
      left: left,
      top: top,
      child: Material(
        color: Colors.white.withValues(alpha: 0.96),
        elevation: 4,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: const Color(0xFFCBD5E1)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (widget.onOpenView != null &&
                  selected.view.kind != SheetViewKind.schedule)
                IconButton(
                  tooltip: 'Viewni to\'liq ochish',
                  constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                  padding: EdgeInsets.zero,
                  iconSize: 16,
                  icon: const Icon(Icons.open_in_new, color: Color(0xFF2563EB)),
                  onPressed: () => widget.onOpenView!(selected.view),
                ),
              IconButton(
                tooltip: isActivated ? 'Viewni yopish' : 'Activate View',
                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                padding: EdgeInsets.zero,
                iconSize: 16,
                icon: Icon(
                  isActivated ? Icons.layers_clear : Icons.layers_outlined,
                  color: isActivated
                      ? const Color(0xFF0F766E)
                      : const Color(0xFF475569),
                ),
                onPressed: () => setState(() {
                  _activatedPlacementId = isActivated ? null : selected.id;
                }),
              ),
              if (selected.panX != 0.0 || selected.panY != 0.0)
                IconButton(
                  tooltip: 'Modelni markazga qaytarish',
                  constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                  padding: EdgeInsets.zero,
                  iconSize: 16,
                  icon: const Icon(Icons.center_focus_strong,
                      color: Color(0xFF0F766E)),
                  onPressed: () =>
                      widget.controller.resetPlacementPan(selected.id),
                ),
              PopupMenuButton<String>(
                tooltip: 'Masshtab',
                padding: EdgeInsets.zero,
                onSelected: (s) =>
                    widget.controller.updatePlacementScale(selected.id, s),
                itemBuilder: (_) => _PlacedSheetViewport._scaleOptions
                    .map(
                      (s) => PopupMenuItem<String>(
                        value: s,
                        height: 32,
                        child: Text(s),
                      ),
                    )
                    .toList(),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                  child: Text(
                    selected.scale,
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                ),
              ),
              PopupMenuButton<SheetAlignment>(
                tooltip: 'Tekislash',
                padding: EdgeInsets.zero,
                iconSize: 16,
                icon: const Icon(Icons.align_horizontal_left_outlined,
                    color: Color(0xFF475569)),
                onSelected: (a) =>
                    widget.controller.alignPlacement(selected.id, a),
                itemBuilder: (_) => const <PopupMenuEntry<SheetAlignment>>[
                  PopupMenuItem(
                      value: SheetAlignment.alignLeft, child: Text('Chapga')),
                  PopupMenuItem(
                      value: SheetAlignment.centerHorizontal,
                      child: Text('Gorizontal markazga')),
                  PopupMenuItem(
                      value: SheetAlignment.alignRight, child: Text('O\'ngga')),
                  PopupMenuItem(
                      value: SheetAlignment.alignTop, child: Text('Tepaga')),
                  PopupMenuItem(
                      value: SheetAlignment.centerVertical,
                      child: Text('Vertikal markazga')),
                  PopupMenuItem(
                      value: SheetAlignment.alignBottom, child: Text('Pastga')),
                ],
              ),
              IconButton(
                tooltip: 'Olib tashlash',
                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                padding: EdgeInsets.zero,
                iconSize: 16,
                icon: const Icon(Icons.delete_outline, color: Color(0xFFDC2626)),
                onPressed: () {
                  widget.controller.removePlacement(selected.id);
                  setState(() {
                    _selectedPlacementId = null;
                    if (_activatedPlacementId == selected.id) {
                      _activatedPlacementId = null;
                    }
                  });
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSelectedCornerDelete(
    SheetViewportPlacement selected,
    Size viewportSize,
  ) {
    final tr = _paperToScreen(_placementRectMm(selected).topRight, viewportSize);
    return Positioned(
      left: (tr.dx - 14.0).clamp(4.0, math.max(4.0, viewportSize.width - 32.0)),
      top: (tr.dy - 14.0).clamp(4.0, math.max(4.0, viewportSize.height - 32.0)),
      child: GestureDetector(
        onTap: () {
          widget.controller.removePlacement(selected.id);
          setState(() {
            _selectedPlacementId = null;
            if (_activatedPlacementId == selected.id) {
              _activatedPlacementId = null;
            }
          });
        },
        child: Container(
          width: 26,
          height: 26,
          decoration: BoxDecoration(
            color: Colors.white,
            shape: BoxShape.circle,
            border: Border.all(color: const Color(0xFFDC2626), width: 1.4),
            boxShadow: const <BoxShadow>[
              BoxShadow(
                  color: Color(0x28000000), blurRadius: 4, offset: Offset(0, 1)),
            ],
          ),
          child: const Icon(Icons.close, size: 15, color: Color(0xFFDC2626)),
        ),
      ),
    );
  }

  Widget _buildCompactSheetTools(BuildContext context) {
    return Positioned(
      top: 10,
      left: 16,
      child: Material(
        color: Colors.white.withValues(alpha: 0.94),
        elevation: 2,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: const Color(0xFFCBD5E1)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              IconButton(
                tooltip: 'View qo\'shish',
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                padding: EdgeInsets.zero,
                iconSize: 18,
                icon: const Icon(Icons.add_to_photos_outlined,
                    color: Color(0xFF0F172A)),
                onPressed: widget.onAddView,
              ),
              IconButton(
                tooltip: 'PDF eksport',
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                padding: EdgeInsets.zero,
                iconSize: 18,
                icon: const Icon(Icons.picture_as_pdf_outlined,
                    color: Color(0xFF0F172A)),
                onPressed: widget.onOpenPdf,
              ),
              PopupMenuButton<String>(
                tooltip: 'Sheet amallari',
                padding: EdgeInsets.zero,
                iconSize: 18,
                icon: const Icon(Icons.more_vert, color: Color(0xFF0F172A)),
                onSelected: (action) {
                  switch (action) {
                    case 'format':
                      _showPaperFormatPicker(
                        context: context,
                        sheet: widget.sheet,
                        controller: widget.controller,
                      );
                      break;
                    case 'grid':
                      widget.controller.toggleGrid();
                      break;
                    case 'snap':
                      widget.controller.toggleSnap();
                      break;
                    case 'edit':
                      widget.onEditSheet();
                      break;
                    case 'duplicate':
                      widget.controller.duplicateSheet(widget.sheet.id);
                      break;
                    case 'delete':
                      _showDeleteSheetDialog(
                        context: context,
                        sheet: widget.sheet,
                        controller: widget.controller,
                        onClose: widget.onClose,
                      );
                      break;
                  }
                },
                itemBuilder: (_) => <PopupMenuEntry<String>>[
                  PopupMenuItem(
                    value: 'format',
                    child: Text('Format (${widget.sheet.formatLabel})'),
                  ),
                  PopupMenuItem(
                    value: 'grid',
                    child: Text(widget.controller.showGrid
                        ? 'Setkani yashirish'
                        : 'Setkani ko\'rsatish'),
                  ),
                  PopupMenuItem(
                    value: 'snap',
                    child: Text(widget.controller.snapToGrid
                        ? 'Snap o\'chirish'
                        : 'Snap yoqish'),
                  ),
                  const PopupMenuItem(
                    value: 'edit',
                    child: Text('Shtampni tahrirlash'),
                  ),
                  const PopupMenuItem(
                    value: 'duplicate',
                    child: Text('Nusxa olish'),
                  ),
                  const PopupMenuItem(
                    value: 'delete',
                    child: Text('Sheetni o\'chirish',
                        style: TextStyle(color: Color(0xFFDC2626))),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Sheet2dViewportPainter extends CustomPainter {
  const _Sheet2dViewportPainter({
    required this.sheet,
    required this.cameraCenterMm,
    required this.zoomPxPerMm,
    required this.isDarkSurround,
    required this.showGrid,
    required this.dragHover,
    required this.selectedPlacementId,
    required this.activatedPlacementId,
    required this.pictures,
    required this.titleBarMm,
    required this.marginMm,
    required this.titleBlockWidthMm,
    required this.alignGuidesXMm,
    required this.alignGuidesYMm,
  });

  final ProjectSheet sheet;
  final Offset cameraCenterMm;
  final double zoomPxPerMm;
  final bool isDarkSurround;
  final bool showGrid;
  final bool dragHover;
  final String? selectedPlacementId;
  final String? activatedPlacementId;
  final Map<String, ui.Picture> pictures;
  final double titleBarMm;
  final double marginMm;
  final double titleBlockWidthMm;
  final List<double> alignGuidesXMm;
  final List<double> alignGuidesYMm;

  Offset _mmToPx(double xMm, double yMm, Size size) => Offset(
        size.width * 0.5 + (xMm - cameraCenterMm.dx) * zoomPxPerMm,
        size.height * 0.5 + (yMm - cameraCenterMm.dy) * zoomPxPerMm,
      );

  Rect _mmRectToPx(Rect mm, Size size) {
    final tl = _mmToPx(mm.left, mm.top, size);
    return Rect.fromLTWH(
      tl.dx,
      tl.dy,
      mm.width * zoomPxPerMm,
      mm.height * zoomPxPerMm,
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    // 1. Surround background bound to theme settings (light/white in Light mode)
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..color =
            isDarkSurround ? const Color(0xFF1E242B) : const Color(0xFFF8FAFC),
    );

    final paperPx = _mmRectToPx(
      Rect.fromLTWH(0, 0, sheet.widthMm, sheet.heightMm),
      size,
    );

    // 2. Paper drop shadow & crisp white sheet paper
    canvas.drawRect(
      paperPx.shift(const Offset(0, 6)),
      Paint()
        ..color = isDarkSurround
            ? const Color(0x55000000)
            : const Color(0x220F172A)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 14),
    );
    canvas.drawRect(paperPx, Paint()..color = Colors.white);
    if (!isDarkSurround) {
      canvas.drawRect(
        paperPx,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.8
          ..color = const Color(0xFFCBD5E1),
      );
    }

    // Clip all sheet contents to paper bounds
    canvas.save();
    canvas.clipRect(paperPx);

    // 3. Optional paper grid (20mm pitch)
    if (showGrid) {
      final gridPaint = Paint()
        ..color = const Color(0x140F172A)
        ..strokeWidth = 0.6;
      for (double x = 20; x < sheet.widthMm; x += 20) {
        final px = _mmToPx(x, 0, size).dx;
        canvas.drawLine(
            Offset(px, paperPx.top), Offset(px, paperPx.bottom), gridPaint);
      }
      for (double y = 20; y < sheet.heightMm; y += 20) {
        final py = _mmToPx(0, y, size).dy;
        canvas.drawLine(
            Offset(paperPx.left, py), Offset(paperPx.right, py), gridPaint);
      }
    }

    // 4. Live 2D Viewports (each drawn directly in vector at 1px = 1mm scaled)
    final viewportBounds = Offset.zero & size;
    for (final p in sheet.placements) {
      final fullMm = Rect.fromLTWH(
        p.left * sheet.widthMm,
        p.top * sheet.heightMm,
        p.width * sheet.widthMm,
        p.height * sheet.heightMm,
      );
      final fullPx = _mmRectToPx(fullMm, size);
      if (!fullPx.overlaps(viewportBounds)) continue;
      final barMm = math.min(titleBarMm, fullMm.height * 0.25);
      final drawMm = Rect.fromLTRB(
          fullMm.left, fullMm.top, fullMm.right, fullMm.bottom - barMm);
      final drawPx = _mmRectToPx(drawMm, size);

      if (p.view.kind != SheetViewKind.schedule) {
        final pic = pictures[p.id];
        if (pic != null) {
          canvas.save();
          canvas.clipRect(drawPx);
          canvas.translate(drawPx.left, drawPx.top);
          canvas.scale(zoomPxPerMm, zoomPxPerMm);
          canvas.drawPicture(pic);
          canvas.restore();
        }
      }

      // Revit Viewport Title (circle badge + title + line + scale)
      _paintViewportTitle(canvas, p, fullPx, drawPx);

      // Dim non-activated viewports when "Activate View" is active
      if (activatedPlacementId != null && activatedPlacementId != p.id) {
        canvas.drawRect(
          fullPx,
          Paint()..color = Colors.white.withValues(alpha: 0.55),
        );
      }

      // Selection / Active View border & resize handles
      final isSelected = p.id == selectedPlacementId;
      final isActivated = p.id == activatedPlacementId;
      if (isSelected || isActivated) {
        final frameColor =
            isActivated ? const Color(0xFF0F766E) : const Color(0xFF2563EB);
        canvas.drawRect(
          fullPx,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = isActivated ? 2.0 : 1.5
            ..color = frameColor,
        );
        if (isSelected && !isActivated) {
          final handlePaint = Paint()..color = frameColor;
          for (final corner in <Offset>[
            fullPx.topLeft,
            fullPx.topRight,
            fullPx.bottomLeft,
            fullPx.bottomRight,
          ]) {
            canvas.drawRect(
              Rect.fromCenter(center: corner, width: 8, height: 8),
              handlePaint,
            );
          }
        }
      }
    }

    // 5. Revit blue dashed alignment guides while dragging
    if (alignGuidesXMm.isNotEmpty || alignGuidesYMm.isNotEmpty) {
      final guidePaint = Paint()
        ..color = const Color(0xFF2563EB)
        ..strokeWidth = 1.0;
      for (final xMm in alignGuidesXMm) {
        final xPx = _mmToPx(xMm, 0, size).dx;
        _drawDashedLine(
          canvas,
          Offset(xPx, paperPx.top),
          Offset(xPx, paperPx.bottom),
          guidePaint,
        );
      }
      for (final yMm in alignGuidesYMm) {
        final yPx = _mmToPx(0, yMm, size).dy;
        _drawDashedLine(
          canvas,
          Offset(paperPx.left, yPx),
          Offset(paperPx.right, yPx),
          guidePaint,
        );
      }
    }

    // 6. Architectural margin frame + Right-side Vertical Revit Title Block
    final frameMm = Rect.fromLTRB(
      marginMm,
      marginMm,
      sheet.widthMm - marginMm,
      sheet.heightMm - marginMm,
    );
    final framePx = _mmRectToPx(frameMm, size);
    canvas.drawRect(
      framePx,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = dragHover ? 3.0 : 1.4
        ..color = dragHover ? const Color(0xFF2563EB) : const Color(0xFF111827),
    );
    _paintRightTitleBlock(canvas, size, framePx);

    canvas.restore();
  }

  void _paintViewportTitle(
    Canvas canvas,
    SheetViewportPlacement p,
    Rect fullPx,
    Rect drawPx,
  ) {
    final barTop = drawPx.bottom;
    final barHeight = fullPx.bottom - barTop;
    if (barHeight < 6) return;

    final circleRadius = (barHeight * 0.34).clamp(5.0, 11.0);
    final centerY = barTop + barHeight * 0.5;
    final circleCenter = Offset(fullPx.left + circleRadius + 4, centerY);

    canvas.drawCircle(
      circleCenter,
      circleRadius,
      Paint()..color = Colors.white,
    );
    canvas.drawCircle(
      circleCenter,
      circleRadius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = const Color(0xFF0F172A),
    );

    final numFontSize = (circleRadius * 1.05).clamp(6.0, 11.0);
    final numTp = TextPainter(
      text: TextSpan(
        text: '${p.viewNumber}',
        style: TextStyle(
          fontSize: numFontSize,
          fontWeight: FontWeight.w800,
          color: const Color(0xFF0F172A),
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    numTp.paint(
      canvas,
      Offset(circleCenter.dx - numTp.width * 0.5,
          circleCenter.dy - numTp.height * 0.5),
    );

    final textLeft = circleCenter.dx + circleRadius + 6;
    final maxTextW = math.max(10.0, fullPx.right - textLeft - 56);
    final titleFontSize = (barHeight * 0.42).clamp(6.5, 11.5);
    final titleTp = TextPainter(
      text: TextSpan(
        text: p.view.label.toUpperCase(),
        style: TextStyle(
          fontSize: titleFontSize,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.3,
          color: const Color(0xFF0F172A),
        ),
      ),
      maxLines: 1,
      ellipsis: '...',
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: maxTextW);
    titleTp.paint(canvas, Offset(textLeft, centerY - titleTp.height - 1));

    // Revit horizontal extension line under title + inline Scale on right
    final lineY = centerY + 1;
    canvas.drawLine(
      Offset(textLeft, lineY),
      Offset(fullPx.right - 4, lineY),
      Paint()
        ..color = const Color(0xFF0F172A)
        ..strokeWidth = 1.1,
    );

    final scaleTp = TextPainter(
      text: TextSpan(
        text: 'Scale ${p.scale}',
        style: TextStyle(
          fontSize: (titleFontSize * 0.82).clamp(5.5, 9.0),
          fontWeight: FontWeight.w600,
          color: const Color(0xFF334155),
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    scaleTp.paint(
      canvas,
      Offset(
        math.max(textLeft, fullPx.right - scaleTp.width - 4),
        centerY - scaleTp.height - 1,
      ),
    );
  }

  static final Map<String, ui.Picture> _titleBlockCache = <String, ui.Picture>{};

  void _paintRightTitleBlock(Canvas canvas, Size size, Rect framePx) {
    final tbMm = Rect.fromLTRB(
      sheet.widthMm - marginMm - titleBlockWidthMm,
      marginMm,
      sheet.widthMm - marginMm,
      sheet.heightMm - marginMm,
    );
    final tbPx = _mmRectToPx(tbMm, size);
    if (!tbPx.overlaps(Offset.zero & size)) return;

    final dateStr =
        sheet.date.isEmpty ? DateTime.now().year.toString() : sheet.date;
    final tbKey =
        '${sheet.id}|${sheet.number}|${sheet.title}|${sheet.projectName}|'
        '${sheet.revision}|$dateStr|${sheet.designer}|${sheet.checker}|'
        '${sheet.formatLabel}|${tbMm.width.round()}x${tbMm.height.round()}';

    final cached = _titleBlockCache[tbKey];
    final ui.Picture pic;
    if (cached != null) {
      pic = cached;
    } else {
      pic = _recordTitleBlockPicture(tbMm.size, dateStr);
      if (_titleBlockCache.length >= 16) {
        final oldest = _titleBlockCache.keys.first;
        _titleBlockCache.remove(oldest)?.dispose();
      }
      _titleBlockCache[tbKey] = pic;
    }

    canvas.save();
    canvas.clipRect(tbPx);
    canvas.translate(tbPx.left, tbPx.top);
    canvas.scale(zoomPxPerMm, zoomPxPerMm);
    canvas.drawPicture(pic);
    canvas.restore();
  }

  ui.Picture _recordTitleBlockPicture(Size tbSizeMm, String dateStr) {
    final recorder = ui.PictureRecorder();
    final c = Canvas(recorder, Offset.zero & tbSizeMm);
    const lineColor = Color(0xFF111827);
    final borderPaint = Paint()
      ..color = lineColor
      ..strokeWidth = 1.1;
    final thinPaint = Paint()
      ..color = const Color(0xFFCBD5E1)
      ..strokeWidth = 0.55;

    c.drawRect(Offset.zero & tbSizeMm, Paint()..color = Colors.white);
    c.drawLine(Offset.zero, Offset(0, tbSizeMm.height), borderPaint);

    void drawText(
      String text,
      Offset pos, {
      double fontSizeMm = 4.2,
      FontWeight weight = FontWeight.w600,
      Color color = lineColor,
      int maxLines = 1,
    }) {
      final tp = TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(fontSize: fontSizeMm, fontWeight: weight, color: color),
        ),
        maxLines: maxLines,
        ellipsis: '...',
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: math.max(8.0, tbSizeMm.width - 12.0));
      tp.paint(c, pos);
    }

    double yMm = 0.0;
    void divider(double nextYMm) {
      c.drawLine(Offset(0, nextYMm), Offset(tbSizeMm.width, nextYMm), borderPaint);
      yMm = nextYMm;
    }

    const padX = 6.0;
    // 1. KANSO Logo header
    drawText('KANSO', Offset(padX, yMm + 8),
        fontSizeMm: 10.5, weight: FontWeight.w900);
    drawText('BIM DOCUMENTATION', Offset(padX, yMm + 24),
        fontSizeMm: 4.5, color: const Color(0xFF64748B));
    divider(yMm + 40);

    // 2. Drawn / Checked / Format
    drawText('DRAWN BY', Offset(padX, yMm + 5),
        fontSizeMm: 4.2, color: const Color(0xFF64748B));
    drawText(sheet.designer, Offset(padX, yMm + 11), fontSizeMm: 5.5);
    drawText('CHECKED BY', Offset(padX, yMm + 24),
        fontSizeMm: 4.2, color: const Color(0xFF64748B));
    drawText(sheet.checker, Offset(padX, yMm + 30), fontSizeMm: 5.5);
    drawText('FORMAT', Offset(padX, yMm + 43),
        fontSizeMm: 4.2, color: const Color(0xFF64748B));
    drawText(sheet.formatLabel, Offset(padX, yMm + 49), fontSizeMm: 5.5);
    divider(yMm + 64);

    // 3. Revisions table
    final bottomStartMm = tbSizeMm.height - 175;
    if (bottomStartMm > yMm + 36) {
      drawText('No.  Description       Date', Offset(padX, yMm + 5),
          fontSizeMm: 4.4, color: const Color(0xFF475569));
      c.drawLine(
          Offset(0, yMm + 14), Offset(tbSizeMm.width, yMm + 14), borderPaint);
      drawText('${sheet.revision}    Issued            $dateStr',
          Offset(padX, yMm + 18),
          fontSizeMm: 4.5);
      for (double ry = yMm + 30; ry < bottomStartMm - 4; ry += 14) {
        c.drawLine(Offset(0, ry), Offset(tbSizeMm.width, ry), thinPaint);
      }
      divider(bottomStartMm);
    }

    // 4. PROJECT
    drawText('PROJECT', Offset(padX, yMm + 6),
        fontSizeMm: 4.4, color: const Color(0xFF64748B));
    drawText(sheet.projectName.toUpperCase(), Offset(padX, yMm + 14),
        fontSizeMm: 7.5, weight: FontWeight.w800, maxLines: 2);
    divider(yMm + 50);

    // 5. SHEET NAME
    drawText('SHEET NAME', Offset(padX, yMm + 6),
        fontSizeMm: 4.4, color: const Color(0xFF64748B));
    drawText(sheet.title.toUpperCase(), Offset(padX, yMm + 14),
        fontSizeMm: 6.8, weight: FontWeight.w700, maxLines: 2);
    divider(yMm + 60);

    // 6. SHEET NUMBER
    drawText('SHEET NUMBER', Offset(padX, yMm + 8),
        fontSizeMm: 4.4, color: const Color(0xFF64748B));
    drawText(sheet.number, Offset(padX, yMm + 20),
        fontSizeMm: 16.0, weight: FontWeight.w900);

    return recorder.endRecording();
  }

  void _drawDashedLine(Canvas canvas, Offset a, Offset b, Paint paint) {
    const dash = 6.0;
    const gap = 4.0;
    final total = (b - a).distance;
    if (total <= 1e-3) return;
    final dir = (b - a) / total;
    for (double d = 0; d < total; d += dash + gap) {
      final p1 = a + dir * d;
      final p2 = a + dir * math.min(d + dash, total);
      canvas.drawLine(p1, p2, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _Sheet2dViewportPainter old) =>
      old.sheet != sheet ||
      old.cameraCenterMm != cameraCenterMm ||
      old.zoomPxPerMm != zoomPxPerMm ||
      old.isDarkSurround != isDarkSurround ||
      old.showGrid != showGrid ||
      old.dragHover != dragHover ||
      old.selectedPlacementId != selectedPlacementId ||
      old.activatedPlacementId != activatedPlacementId ||
      old.pictures.length != pictures.length ||
      old.alignGuidesXMm.length != alignGuidesXMm.length ||
      old.alignGuidesYMm.length != alignGuidesYMm.length;
}
