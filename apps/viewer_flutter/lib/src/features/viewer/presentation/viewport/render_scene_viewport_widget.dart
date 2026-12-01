import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../annotations/application/annotation_snap_service.dart';
import '../../../annotations/application/dynamic_tag_resolver.dart';
import '../../../annotations/application/chain_dimension_service.dart';
import '../../../annotations/application/curved_dimension_calculator.dart';
import '../../../annotations/application/room_area_calculator.dart';
import '../../../annotations/application/hatch_geometry_engine.dart';
import '../../../annotations/domain/hatch_pattern.dart';
import '../../../annotations/presentation/architectural_datum_heads.dart';
import '../../../annotations/presentation/annotation_history_controls.dart';
import '../../../annotations/presentation/annotation_hit_test.dart';
import '../../../annotations/presentation/annotation_interaction_overlay.dart';
import '../../../annotations/presentation/annotation_selection_controls.dart';
import '../../../annotations/domain/annotation_store.dart';
import '../../../annotations/domain/annotative_scale.dart';
import '../../../families/presentation/runtime/family_2d_viewport_overlay.dart';
import '../../../authoring/application/scene/render_scene_editor.dart';
import 'render_scene_level_overlay.dart';
import '../../../../core/application/render_scene/render_scene_models.dart';
import 'render_scene_native_overlay_painter.dart';
import '../../../../core/domain/units/project_unit_settings.dart';
import 'render_scene_viewport_hit_test.dart';
import 'render_scene_viewport_controller.dart';
import 'render_scene_viewport_painter.dart';
import 'render_scene_viewport_planar.dart';
import 'render_scene_viewport_projection.dart';
import 'render_scene_viewport_types.dart';
import 'render_scene_touch_predictor.dart';
import 'viewport_interaction.dart';
import 'viewport_gesture_controller.dart';
import 'render_scene_viewport_fallback.dart';
import 'render_scene_viewport_fallback_canvas.dart';
import 'viewport_view_cube.dart';

export 'viewport_view_cube.dart';
import '../../../annotations/application/annotation_workspace_runtime.dart';
import '../../../annotations/domain/annotation_view_key.dart';
import '../../../annotations/presentation/annotation_viewport_overlay.dart';
import '../../application/workspace/opened_view_tab.dart';
import 'viewport_tool_selection.dart';

part 'render_scene_viewport_annotation_host.dart';
part 'render_scene_viewport_annotation_snapping.dart';
part 'render_scene_viewport_annotation_gestures.dart';
part 'render_scene_viewport_annotation_tap_handler.dart';

class RenderSceneViewport extends StatefulWidget {
  const RenderSceneViewport({
    super.key,
    required this.controller,
    this.activeView,
    this.showViewCube = true,
    this.interactionMode = RenderSceneInteractionMode.select,
    this.onViewCubeChanged,
    this.onViewCubeOrbitChanged,
    this.onSceneTap,
    this.onSceneDragStart,
    this.onSceneDragUpdate,
    this.onSceneDragEnd,
    this.onSceneMultiTouchStart,
    this.onSceneMultiTouchEnd,
    this.onSceneSecondaryTap,
    this.onSceneHover,
    this.authoringPickKinds = const <String>{},
    this.directSurfaceDrag = false,
    this.planPickResolver,
    this.onLevelElevationSubmitted,
    this.draftSurfaceWallIds = const <int>{},
    this.draftWallThicknessMeters =
        RenderSceneEditor.defaultWallThicknessMeters,
    this.draftWallHeightMeters = RenderSceneEditor.defaultWallHeightMeters,
    this.draftWallEditElementId,
    this.showDiagnostics = false,
    this.units = const ProjectUnitSettings.defaults(),
  });

  final RenderSceneViewportController controller;
  final OpenedViewTab? activeView;

  /// Keeps the navigation cube as a viewport-only overlay.
  ///
  /// Project-card previews disable this overlay while capturing so the
  /// ViewCube cannot become part of the saved camera/view image.
  final bool showViewCube;
  final RenderSceneInteractionMode interactionMode;
  final ValueChanged<ViewportViewCubeView>? onViewCubeChanged;
  final ValueChanged<ViewportViewCubeView>? onViewCubeOrbitChanged;
  final ValueChanged<RenderSceneTapDetails>? onSceneTap;
  final ValueChanged<RenderSceneTapDetails>? onSceneDragStart;
  final ValueChanged<RenderSceneTapDetails>? onSceneDragUpdate;
  final ValueChanged<RenderSceneTapDetails>? onSceneDragEnd;
  final VoidCallback? onSceneMultiTouchStart;
  final VoidCallback? onSceneMultiTouchEnd;
  final ValueChanged<RenderSceneTapDetails>? onSceneSecondaryTap;
  final ValueChanged<RenderSceneTapDetails>? onSceneHover;
  final Set<String> authoringPickKinds;
  final bool directSurfaceDrag;
  final RenderScenePlanPickResolver? planPickResolver;
  final Future<void> Function(RenderSceneLevel level, String value)?
      onLevelElevationSubmitted;
  final Set<int> draftSurfaceWallIds;
  final double draftWallThicknessMeters;
  final double draftWallHeightMeters;
  final int? draftWallEditElementId;
  final bool showDiagnostics;
  final ProjectUnitSettings units;

  @override
  State<RenderSceneViewport> createState() => _RenderSceneViewportState();
}

class _RenderSceneViewportState extends State<RenderSceneViewport> {
  TextEditingController? _annotationTextController;
  FocusNode? _annotationTextFocusNode;
  Completer<String?>? _annotationTextCompleter;
  String _annotationTextTitle = '';
  String _annotationTextHint = '';
  String _annotationTextActionLabel = 'Place';
  AnnotationSnapResult? _annotationSnapPreview;
  Offset? _annotationDraftStartScreen;
  Offset? _annotationDraftEndScreen;
  Offset? _annotationDragStartScreen;
  Offset? _annotationDragEndScreen;
  int? _annotationDragId;
  RenderScenePoint? _annotationDragOrigin;
  bool _annotationDragMoved = false;
  bool _annotationDraftDragging = false;
  final List<RenderScenePoint> _chainPoints = <RenderScenePoint>[];
  final List<int?> _chainRefIds = <int?>[];
  final List<RenderScenePoint> _angularPoints = <RenderScenePoint>[];
  HatchPattern _selectedHatchPattern = HatchPattern.diagonal;
  String _selectedSymbolKey = 'builtin:marker';

  RenderScene? _structuralScene;
  RenderSceneProjectionMode? _structuralProjectionMode;
  RenderSceneDisplayStyle? _structuralDisplayStyle;
  RenderSceneViewportTheme? _structuralViewportTheme;
  Set<String>? _structuralVisibleKinds;
  Set<String>? _structuralSelectedElementIds;
  String? _structuralActiveElementId;
  int? _structuralSelectedLevelId;
  Rect? _structuralSelectionRectangle;
  bool? _structuralSelectionRectangleCrossing;
  String? _structuralHighlightedElementId;
  RenderScenePoint? _structuralDraftWallStart;
  RenderScenePoint? _structuralDraftWallEnd;
  RenderSceneWallArcDraft? _structuralDraftWallArc;
  RenderSceneOpeningDraft? _structuralDraftOpening;
  RenderSceneSurfaceDraft? _structuralDraftSurface;
  RenderSceneObjectMoveDraft? _structuralDraftObjectMove;
  RenderSceneSection? _structuralDraftSection;
  RenderSceneCameraDraft? _structuralDraftCamera;
  RenderSceneViewportBackend? _structuralBackend;
  bool? _structuralNativeClipOwnsInteraction;

  void _rememberStructuralControllerState() {
    final c = widget.controller;
    _structuralScene = c.scene;
    _structuralProjectionMode = c.projectionMode;
    _structuralDisplayStyle = c.displayStyle;
    _structuralViewportTheme = c.viewportTheme;
    _structuralVisibleKinds = Set<String>.from(c.visibleKinds);
    _structuralSelectedElementIds = Set<String>.from(c.selectedElementIds);
    _structuralActiveElementId = c.activeElementId;
    _structuralSelectedLevelId = c.selectedLevelId;
    _structuralSelectionRectangle = c.selectionRectangle;
    _structuralSelectionRectangleCrossing = c.selectionRectangleCrossing;
    _structuralHighlightedElementId = c.highlightedElementId;
    _structuralDraftWallStart = c.draftWallStart;
    _structuralDraftWallEnd = c.draftWallEnd;
    _structuralDraftWallArc = c.draftWallArc;
    _structuralDraftOpening = c.draftOpening;
    _structuralDraftSurface = c.draftSurface;
    _structuralDraftObjectMove = c.draftObjectMove;
    _structuralDraftSection = c.draftSection;
    _structuralDraftCamera = c.draftCamera;
    _structuralBackend = c.backend;
    _structuralNativeClipOwnsInteraction = c.nativeOwnsClipGestures;
  }

  bool _hasStructuralControllerChanges() {
    final c = widget.controller;
    if (_structuralScene != c.scene) return true;
    if (_structuralProjectionMode != c.projectionMode) return true;
    if (_structuralDisplayStyle != c.displayStyle) return true;
    if (_structuralViewportTheme != c.viewportTheme) return true;
    if (_structuralBackend != c.backend) return true;
    if (_structuralNativeClipOwnsInteraction != c.nativeOwnsClipGestures) return true;
    if (_structuralActiveElementId != c.activeElementId) return true;
    if (_structuralSelectedLevelId != c.selectedLevelId) return true;
    if (_structuralHighlightedElementId != c.highlightedElementId) return true;
    if (_structuralSelectionRectangle != c.selectionRectangle) return true;
    if (_structuralSelectionRectangleCrossing != c.selectionRectangleCrossing) return true;
    if (_structuralDraftWallStart != c.draftWallStart) return true;
    if (_structuralDraftWallEnd != c.draftWallEnd) return true;
    if (_structuralDraftWallArc != c.draftWallArc) return true;
    if (_structuralDraftOpening != c.draftOpening) return true;
    if (_structuralDraftSurface != c.draftSurface) return true;
    if (_structuralDraftObjectMove != c.draftObjectMove) return true;
    if (_structuralDraftSection != c.draftSection) return true;
    if (_structuralDraftCamera != c.draftCamera) return true;
    if (!setEquals(_structuralVisibleKinds, c.visibleKinds)) return true;
    if (!setEquals(_structuralSelectedElementIds, c.selectedElementIds)) return true;
    return false;
  }

  late final AppLifecycleListener _lifecycleListener;

  @override
  void initState() {
    super.initState();
    _rememberStructuralControllerState();
    widget.controller.addListener(_handleControllerChanged);
    _lifecycleListener = AppLifecycleListener(
      onResume: () {
        widget.controller.resyncViewport();
      },
    );
    AnnotationWorkspaceRuntime.document.addListener(_handleAnnotationChanged);
    AnnotationWorkspaceRuntime.selectedAnnotationId
        .addListener(_handleAnnotationChanged);
    AnnotationWorkspaceRuntime.moveSelectedArmed
        .addListener(_handleAnnotationChanged);
    AnnotationWorkspaceRuntime.scale.addListener(_handleAnnotationChanged);
    WorkspaceToolSelection.changes.addListener(_handleWorkspaceToolChanged);
  }

  @override
  void didUpdateWidget(covariant RenderSceneViewport oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_handleControllerChanged);
      _rememberStructuralControllerState();
      widget.controller.addListener(_handleControllerChanged);
    }
    final newScale = widget.activeView?.scaleDenominator;
    if (newScale != null &&
        newScale != oldWidget.activeView?.scaleDenominator &&
        newScale != AnnotationWorkspaceRuntime.annotativeScale.ratio.toInt()) {
      AnnotationWorkspaceRuntime.annotativeScale =
          AnnotativeScale.fromRatio(newScale);
    }
  }

  Widget _buildAnnotationGuidanceBar(BuildContext context) {
    final tool = WorkspaceToolSelection.annotationTool;
    final colors = Theme.of(context).colorScheme;
    final hasDraft = AnnotationWorkspaceRuntime.draftStart != null ||
        _chainPoints.isNotEmpty ||
        _angularPoints.isNotEmpty;

    final String hintText = switch (tool) {
      AnnotationWorkspaceTool.select =>
        AnnotationWorkspaceRuntime.moveSelectedArmed.value
            ? 'Yangi joyni bosing'
            : 'Tanlash uchun annotatsiyani bosing',
      AnnotationWorkspaceTool.dimension =>
        AnnotationWorkspaceRuntime.draftStart?.kind == AnnotationDraftKind.dimension
            ? '2-nuqtani bosing (yoki torting)'
            : 'O‘lcham: 1-nuqtani bosing',
      AnnotationWorkspaceTool.chainDimension => _chainPoints.isEmpty
          ? 'Zanjir o‘lcham: boshlang‘ich nuqtani bosing'
          : 'Zanjir (${_chainPoints.length} nuqta): keyingi nuqta',
      AnnotationWorkspaceTool.angularDimension => switch (_angularPoints.length) {
          0 => 'Burchak: uchini (vertex) bosing',
          1 => 'Burchak: 1-nur nuqtasini bosing',
          _ => 'Burchak: 2-nur nuqtasini bosing',
        },
      AnnotationWorkspaceTool.radialDimension =>
        AnnotationWorkspaceRuntime.draftStart?.kind == AnnotationDraftKind.radialDimension
            ? 'Yoy chetini bosing'
            : 'Radius: markazni bosing',
      AnnotationWorkspaceTool.roomTag => 'Xona yoki pol yuzasini bosing',
      AnnotationWorkspaceTool.hatchRegion =>
        AnnotationWorkspaceRuntime.draftStart?.kind == AnnotationDraftKind.hatchRegion
            ? 'Qarama-qarshi burchakni bosing'
            : 'Shtrix: elementni yoki 1-burchakni bosing',
      AnnotationWorkspaceTool.leaderNote =>
        AnnotationWorkspaceRuntime.draftStart?.kind == AnnotationDraftKind.leaderNote
            ? 'Matn joylashadigan nuqtani bosing'
            : 'Izoh o‘qi: strelka uchini bosing',
      AnnotationWorkspaceTool.spotElevation => 'Balandlik belgisini qo‘yish uchun bosing',
      AnnotationWorkspaceTool.tag => 'Teglash uchun BIM elementni bosing',
      AnnotationWorkspaceTool.revisionCloud =>
        AnnotationWorkspaceRuntime.draftStart?.kind == AnnotationDraftKind.revisionCloud
            ? 'Qarama-qarshi burchakni bosing'
            : 'Bulutcha: 1-burchakni bosing',
      AnnotationWorkspaceTool.text => 'Matn qo‘yish uchun ekranni bosing',
      AnnotationWorkspaceTool.detailLine =>
        AnnotationWorkspaceRuntime.draftStart?.kind == AnnotationDraftKind.detailLine
            ? 'Chiziq tugash nuqtasini bosing'
            : 'Detal chizig‘i: boshlang‘ich nuqta',
      AnnotationWorkspaceTool.symbol => 'Belgi qo‘yish uchun bosing',
    };

    return Align(
      alignment: Alignment.topCenter,
      child: SafeArea(
        minimum: const EdgeInsets.only(top: 10, left: 12, right: 12),
        child: Material(
          elevation: 4,
          color: colors.surface.withValues(alpha: 0.94),
          borderRadius: BorderRadius.circular(14),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              alignment: WrapAlignment.center,
              children: <Widget>[
                Icon(Icons.edit_note, size: 18, color: colors.primary),
                Text(
                  hintText,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                ),
                if (tool == AnnotationWorkspaceTool.hatchRegion)
                  for (final entry in <(String, HatchPattern)>[
                    ('Diagonal', HatchPattern.diagonal),
                    ('G‘isht', HatchPattern.brick),
                    ('Beton', HatchPattern.concrete),
                    ('To‘r', HatchPattern.crossHatch),
                  ])
                    ChoiceChip(
                      label: Text(entry.$1, style: const TextStyle(fontSize: 11.5)),
                      selected: _selectedHatchPattern.kind == entry.$2.kind,
                      visualDensity: VisualDensity.compact,
                      onSelected: (_) => setState(() => _selectedHatchPattern = entry.$2),
                    ),
                if (tool == AnnotationWorkspaceTool.symbol)
                  for (final entry in <(String, String)>[
                    ('Marker', 'builtin:marker'),
                    ('Shimol', 'builtin:north'),
                    ('Kesim', 'builtin:section'),
                    ('Nishab', 'builtin:slope'),
                    ('Markaz', 'builtin:centerline'),
                  ])
                    ChoiceChip(
                      label: Text(entry.$1, style: const TextStyle(fontSize: 11.5)),
                      selected: _selectedSymbolKey == entry.$2,
                      visualDensity: VisualDensity.compact,
                      onSelected: (_) => setState(() => _selectedSymbolKey = entry.$2),
                    ),
                if (tool == AnnotationWorkspaceTool.chainDimension && _chainPoints.length >= 2)
                  FilledButton.tonal(
                    onPressed: _finishChainDimension,
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                    ),
                    child: const Text('Tugatish'),
                  ),
                if (hasDraft)
                  TextButton(
                    onPressed: () {
                      AnnotationWorkspaceRuntime.cancelDraft();
                      _clearAnnotationInteractionPreview();
                      _rebuildViewport();
                    },
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      foregroundColor: colors.error,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    child: const Text('Bekor qilish'),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    final textEditorCompleter = _annotationTextCompleter;
    if (textEditorCompleter != null && !textEditorCompleter.isCompleted) {
      textEditorCompleter.complete(null);
    }
    widget.controller.removeListener(_handleControllerChanged);
    widget.controller.detachNativeBridge();
    AnnotationWorkspaceRuntime.document
        .removeListener(_handleAnnotationChanged);
    AnnotationWorkspaceRuntime.selectedAnnotationId
        .removeListener(_handleAnnotationChanged);
    AnnotationWorkspaceRuntime.moveSelectedArmed
        .removeListener(_handleAnnotationChanged);
    AnnotationWorkspaceRuntime.scale.removeListener(_handleAnnotationChanged);
    WorkspaceToolSelection.changes.removeListener(_handleWorkspaceToolChanged);
    _lifecycleListener.dispose();
    super.dispose();
  }

  void _rebuildViewport([VoidCallback? fn]) {
    if (mounted) {
      _rememberStructuralControllerState();
      setState(fn ?? () {});
    }
  }

  void _handleControllerChanged() {
    if (_hasStructuralControllerChanges()) {
      _rebuildViewport();
    }
  }

  void _handleAnnotationChanged() => _rebuildViewport();

  void _handleWorkspaceToolChanged() {
    _clearAnnotationInteractionPreview();
    _rebuildViewport();
  }

  void _clearAnnotationInteractionPreview() {
    _annotationSnapPreview = null;
    _annotationDraftStartScreen = null;
    _annotationDraftEndScreen = null;
    _annotationDragStartScreen = null;
    _annotationDragEndScreen = null;
    _annotationDragId = null;
    _annotationDragOrigin = null;
    _annotationDragMoved = false;
    _annotationDraftDragging = false;
    _chainPoints.clear();
    _chainRefIds.clear();
    _angularPoints.clear();
  }

  bool get _shouldUseNativeAndroidView {
    return widget.controller.backend == RenderSceneViewportBackend.native &&
        defaultTargetPlatform == TargetPlatform.android;
  }

  bool get _annotationModeActive =>
      WorkspaceToolSelection.tab == WorkspaceToolTab.annotate &&
      AnnotationWorkspaceRuntime.activeViewAcceptsAnnotations &&
      AnnotationWorkspaceRuntime.activeViewId != 0;

  @override
  Widget build(BuildContext context) {
    final viewport = _buildViewport(context);
    final annotationTool = WorkspaceToolSelection.annotationTool;
    final selectedIndex = _selectedAnnotationIndex();
    final selectedKind = selectedIndex == null
        ? null
        : AnnotationWorkspaceRuntime.document.store.kindAt(selectedIndex);
    final canEditSelectedLabel = selectedKind == AnnotationKind.text ||
        selectedKind == AnnotationKind.tag ||
        selectedKind == AnnotationKind.leaderNote ||
        selectedKind == AnnotationKind.spotElevation ||
        selectedKind == AnnotationKind.revisionCloud;
    final moveArmed = AnnotationWorkspaceRuntime.moveSelectedArmed.value;
    return Semantics(
      container: true,
      label: widget.controller.projectionMode.is3D
          ? '3D model viewport'
          : '2D drawing viewport',
      hint: _annotationModeActive
          ? moveArmed
              ? 'Tap the new location for the selected annotation.'
              : annotationTool == AnnotationWorkspaceTool.select
                  ? 'Tap a view annotation to select it.'
                  : 'Tap to place the selected view annotation.'
          : 'One finger selects or draws. Two fingers pan and zoom.',
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          viewport,
          if (widget.showViewCube &&
              widget.activeView?.kind == OpenedViewKind.threeD &&
              (widget.onViewCubeChanged != null ||
                  widget.onViewCubeOrbitChanged != null) &&
              widget.controller.scene != null)
            Positioned(
              top: 12,
              right: 12,
              child: ViewportViewCube(
                camera: widget.controller.camera,
                cameraChanges: widget.controller.cameraChanges,
                cameraProvider: () => widget.controller.camera,
                enabled: widget.controller.scene != null,
                onViewChanged: widget.onViewCubeChanged ?? (_) {},
                onOrbitChanged: widget.onViewCubeOrbitChanged,
              ),
            ),
          // Family representations are resolved independently from 3D family
          // geometry. Plan/elevation/section can therefore stay on a cheap
          // vector/generated path even when a family owns a detailed mesh.
          Family2dViewportOverlay(
            controller: widget.controller,
            activeView: widget.activeView,
          ),
          if (AnnotationWorkspaceRuntime.activeViewId != 0 ||
              (widget.controller.scene?.effectiveGrids.isNotEmpty == true &&
                  kOrthographicProjectionModes
                      .contains(widget.controller.projectionMode)))
            AnnotationViewportOverlay(
              controller: widget.controller,
              store: AnnotationWorkspaceRuntime.document.store,
              viewId: AnnotationWorkspaceRuntime.activeViewId,
              selectedAnnotationId:
                  AnnotationWorkspaceRuntime.selectedAnnotationId.value,
              units: widget.units,
              annotativeScale: widget.activeView?.scaleDenominator != null
                  ? AnnotativeScale.fromRatio(
                      widget.activeView!.scaleDenominator)
                  : AnnotationWorkspaceRuntime.annotativeScale,
            ),
          if (_annotationModeActive)
            AnnotationInteractionOverlay(
              snapPoint: _annotationSnapPreview?.screenPoint,
              draftStart: _annotationDraftStartScreen,
              draftEnd: _annotationDraftEndScreen,
              draftKind: AnnotationWorkspaceRuntime.draftStart?.kind.name,
              dragStart: _annotationDragStartScreen,
              dragEnd: _annotationDragEndScreen,
            ),
          AnnotationHistoryControls(visible: _annotationModeActive),
          if (_annotationModeActive) _buildAnnotationGuidanceBar(context),
          AnnotationSelectionControls(
            visible: _annotationModeActive &&
                annotationTool == AnnotationWorkspaceTool.select &&
                selectedIndex != null,
            kind: selectedKind,
            moveArmed: moveArmed,
            onEditLabel: canEditSelectedLabel
                ? () => unawaited(_editSelectedLabel())
                : null,
            onDuplicate: _duplicateSelectedAnnotation,
            onMove: _toggleSelectedMove,
            onDelete: _deleteSelectedAnnotation,
            onClear: AnnotationWorkspaceRuntime.clearSelection,
          ),
          if (_annotationTextController != null)
            _buildAnnotationTextEditor(context),
        ],
      ),
    );
  }

  Widget _buildViewport(BuildContext context) {
    final scene = widget.controller.scene;
    if (scene == null) {
      return const Center(
        child: Text('Load a RenderScene sample to preview the viewport.'),
      );
    }

    final useNativeAndroidView = _shouldUseNativeAndroidView;
    final useNativeForCurrentProjection = useNativeAndroidView &&
        widget.controller.projectionMode != RenderSceneProjectionMode.topDown;
    final nativeClipOwnsInteraction = widget.controller.nativeOwnsClipGestures;
    final nativeNavigationActive = useNativeForCurrentProjection &&
        !_annotationModeActive &&
        (widget.controller.projectionMode.is3D ||
            widget.interactionMode == RenderSceneInteractionMode.select);
    return FallbackRenderSceneView(
      controller: widget.controller,
      interactionMode: widget.interactionMode,
      annotationGestureMode: _annotationModeActive,
      onSceneTap: _routeSceneTap,
      onSceneDragStart: _routeSceneDragStart,
      onSceneDragUpdate: _routeSceneDragUpdate,
      onSceneDragEnd: _routeSceneDragEnd,
      onSceneHover: _routeSceneHover,
      onSceneMultiTouchStart: widget.onSceneMultiTouchStart,
      onSceneMultiTouchEnd: widget.onSceneMultiTouchEnd,
      onSceneSecondaryTap: widget.onSceneSecondaryTap,
      authoringPickKinds: widget.authoringPickKinds,
      directSurfaceDrag: widget.directSurfaceDrag,
      planPickResolver: widget.planPickResolver,
      onLevelElevationSubmitted: widget.onLevelElevationSubmitted,
      draftSurfaceWallIds: widget.draftSurfaceWallIds,
      draftWallThicknessMeters: widget.draftWallThicknessMeters,
      draftWallHeightMeters: widget.draftWallHeightMeters,
      draftWallEditElementId: widget.draftWallEditElementId,
      showDiagnostics: widget.showDiagnostics,
      units: widget.units,
      scaleDenominator: widget.activeView?.scaleDenominator ??
          AnnotationWorkspaceRuntime.annotativeScale.ratio.toInt(),
      nativeRenderer: useNativeForCurrentProjection,
      rendererChild: useNativeAndroidView
          ? Offstage(
              offstage: !useNativeForCurrentProjection,
              child: IgnorePointer(
                // Native Filament owns gestures for 3D views and planar
                // Section/Elevation select navigation; 2D topDown & authoring/
                // annotation modes keep pointer ownership in Flutter.
                ignoring: !useNativeForCurrentProjection ||
                    _annotationModeActive ||
                    (!nativeClipOwnsInteraction && !nativeNavigationActive),
                child: AndroidRenderSceneView(controller: widget.controller),
              ),
            )
          : null,
    );
  }
}
