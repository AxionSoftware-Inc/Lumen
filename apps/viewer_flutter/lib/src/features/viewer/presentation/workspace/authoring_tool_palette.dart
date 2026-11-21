part of 'workspace_chrome.dart';

enum WorkspaceToolTab { model, annotate }

enum AuthoringToolDockSide { left, right }

enum AnnotationWorkspaceTool {
  select,
  dimension,
  chainDimension,
  angularDimension,
  radialDimension,
  roomTag,
  hatchRegion,
  leaderNote,
  spotElevation,
  tag,
  revisionCloud,
  text,
  detailLine,
  symbol,
}

abstract final class WorkspaceToolSelection {
  static WorkspaceToolTab _tab = WorkspaceToolTab.model;
  static AnnotationWorkspaceTool _annotationTool =
      AnnotationWorkspaceTool.select;
  static final ValueNotifier<int> changes = ValueNotifier<int>(0);

  static WorkspaceToolTab get tab => _tab;
  static set tab(WorkspaceToolTab value) {
    if (_tab == value) return;
    _tab = value;
    changes.value++;
  }

  static AnnotationWorkspaceTool get annotationTool => _annotationTool;
  static set annotationTool(AnnotationWorkspaceTool value) {
    if (_annotationTool == value) return;
    _annotationTool = value;
    changes.value++;
  }
}

class AuthoringToolPalette extends StatefulWidget {
  const AuthoringToolPalette({
    super.key,
    required this.mode,
    required this.enabled,
    required this.onModeChanged,
    required this.dockSide,
  });

  final RenderSceneInteractionMode mode;
  final bool enabled;
  final ValueChanged<RenderSceneInteractionMode> onModeChanged;
  final AuthoringToolDockSide dockSide;

  @override
  State<AuthoringToolPalette> createState() => _AuthoringToolPaletteState();
}

class _AuthoringToolPaletteState extends State<AuthoringToolPalette> {
  WorkspaceToolTab _tab = WorkspaceToolSelection.tab;
  AnnotationWorkspaceTool _annotationTool =
      WorkspaceToolSelection.annotationTool;
  Offset? _toolbarSwipeStart;

  void _setTab(WorkspaceToolTab value) {
    if (_tab == value) return;
    WorkspaceToolSelection.tab = value;
    setState(() => _tab = value);
    AnnotationWorkspaceRuntime.cancelDraft();
    if (value != WorkspaceToolTab.annotate) {
      AnnotationWorkspaceRuntime.clearSelection();
    }
    if (value == WorkspaceToolTab.annotate) {
      widget.onModeChanged(RenderSceneInteractionMode.select);
    }
  }

  void _setAnnotationTool(AnnotationWorkspaceTool value) {
    if (_annotationTool == value) return;
    AnnotationWorkspaceRuntime.cancelDraft();
    if (value != AnnotationWorkspaceTool.select) {
      AnnotationWorkspaceRuntime.clearSelection();
    }
    WorkspaceToolSelection.annotationTool = value;
    setState(() => _annotationTool = value);
  }

  void _handleToolbarPointerDown(PointerDownEvent event) {
    _toolbarSwipeStart = event.position;
  }

  void _handleToolbarPointerUp(PointerUpEvent event) {
    final start = _toolbarSwipeStart;
    _toolbarSwipeStart = null;
    if (start == null) return;
    final delta = event.position - start;
    if (delta.dx.abs() < 24 || delta.dx.abs() < delta.dy.abs() * 1.2) return;
    _setTab(
      _tab == WorkspaceToolTab.model
          ? WorkspaceToolTab.annotate
          : WorkspaceToolTab.model,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Align(
      alignment: widget.dockSide == AuthoringToolDockSide.left
          ? Alignment.topLeft
          : Alignment.topRight,
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: widget.enabled ? _handleToolbarPointerDown : null,
          onPointerUp: widget.enabled ? _handleToolbarPointerUp : null,
          onPointerCancel:
              widget.enabled ? (_) => _toolbarSwipeStart = null : null,
          child: SizedBox(
            width: 58,
            child: Material(
              elevation: 2,
              color: theme.colorScheme.surface.withValues(alpha: 0.97),
              shape: RoundedRectangleBorder(
                borderRadius: ArvelaRadius.borderLg,
                side: BorderSide(
                  color:
                      theme.colorScheme.outlineVariant.withValues(alpha: 0.7),
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 4),
                child: SingleChildScrollView(
                  physics: const ClampingScrollPhysics(),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      AnimatedSwitcher(
                        duration: const Duration(milliseconds: 220),
                        switchInCurve: Curves.easeOutCubic,
                        switchOutCurve: Curves.easeInCubic,
                        layoutBuilder: (currentChild, previousChildren) {
                          // Keep both tool sets pinned to the same top edge
                          // while the outgoing set fades. The default
                          // AnimatedSwitcher centers them, so Annotate's
                          // shorter column briefly appeared too low and then
                          // jumped upward during the swipe.
                          return Stack(
                            alignment: Alignment.topCenter,
                            children: <Widget>[
                              ...previousChildren,
                              if (currentChild != null) currentChild,
                            ],
                          );
                        },
                        transitionBuilder: (child, animation) {
                          final begin = _tab == WorkspaceToolTab.annotate
                              ? const Offset(0.22, 0)
                              : const Offset(-0.22, 0);
                          return ClipRect(
                            child: SlideTransition(
                              position: Tween<Offset>(
                                begin: begin,
                                end: Offset.zero,
                              ).animate(animation),
                              child: FadeTransition(
                                opacity: animation,
                                child: child,
                              ),
                            ),
                          );
                        },
                        child: _tab == WorkspaceToolTab.model
                            ? KeyedSubtree(
                                key: const ValueKey<WorkspaceToolTab>(
                                  WorkspaceToolTab.model,
                                ),
                                child: _buildModelTools(),
                              )
                            : KeyedSubtree(
                                key: const ValueKey<WorkspaceToolTab>(
                                  WorkspaceToolTab.annotate,
                                ),
                                child: _buildAnnotationTools(),
                              ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildModelTools() {
    return Column(
      key: const ValueKey<String>('model-tools'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        for (final tool in _primaryTools)
          _PaletteToolButton(
            tool: tool,
            selected: widget.mode == tool.mode,
            enabled: widget.enabled,
            onPressed: () => widget.onModeChanged(tool.mode),
          ),
      ],
    );
  }

  Widget _buildAnnotationTools() {
    return Column(
      key: const ValueKey<String>('annotation-tools'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        for (final tool in _annotationTools)
          _AnnotationPaletteToolButton(
            tool: tool,
            selected: _annotationTool == tool.tool,
            enabled: widget.enabled,
            onPressed: () => _setAnnotationTool(tool.tool),
          ),
      ],
    );
  }
}


class _PaletteToolButton extends StatelessWidget {
  const _PaletteToolButton({
    required this.tool,
    required this.selected,
    required this.enabled,
    required this.onPressed,
  });

  final _AuthoringTool tool;
  final bool selected;
  final bool enabled;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final foreground = !enabled
        ? colors.onSurface.withValues(alpha: 0.38)
        : selected
            ? colors.onSecondaryContainer
            : colors.onSurface;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: Tooltip(
        message: tool.label,
        child: InkWell(
          onTap: enabled ? onPressed : null,
          borderRadius: ArvelaRadius.borderSm,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 5),
            decoration: BoxDecoration(
              color: selected ? colors.secondaryContainer : Colors.transparent,
              borderRadius: ArvelaRadius.borderSm,
            ),
            child: IconTheme(
              data: IconThemeData(color: foreground, size: 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  _BimGlyph(tool.glyph, size: 20),
                  const SizedBox(height: 2),
                  Text(
                    tool.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: foreground,
                          fontSize: 10.5,
                          height: 1.1,
                        ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AnnotationPaletteToolButton extends StatelessWidget {
  const _AnnotationPaletteToolButton({
    required this.tool,
    required this.selected,
    required this.enabled,
    required this.onPressed,
  });

  final _AnnotationTool tool;
  final bool selected;
  final bool enabled;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final foreground = !enabled
        ? colors.onSurface.withValues(alpha: 0.38)
        : selected
            ? colors.onTertiaryContainer
            : colors.onSurface;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: Tooltip(
        message: tool.description,
        child: InkWell(
          onTap: enabled ? onPressed : null,
          borderRadius: ArvelaRadius.borderSm,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 5),
            decoration: BoxDecoration(
              color: selected ? colors.tertiaryContainer : Colors.transparent,
              borderRadius: ArvelaRadius.borderSm,
            ),
            child: IconTheme(
              data: IconThemeData(color: foreground, size: 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  _BimGlyph(tool.glyph, size: 20),
                  const SizedBox(height: 2),
                  Text(
                    tool.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: foreground,
                          fontSize: 10.5,
                          height: 1.1,
                        ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}


class _AuthoringTool {
  const _AuthoringTool(this.mode, this.glyph, this.label);

  final RenderSceneInteractionMode mode;
  final _BimGlyphKind glyph;
  final String label;
}

class _AnnotationTool {
  const _AnnotationTool(this.tool, this.glyph, this.label, this.description);

  final AnnotationWorkspaceTool tool;
  final _BimGlyphKind glyph;
  final String label;
  final String description;
}

const List<_AuthoringTool> _primaryTools = <_AuthoringTool>[
  _AuthoringTool(
    RenderSceneInteractionMode.select,
    _BimGlyphKind.selectCursor,
    'Select',
  ),
  _AuthoringTool(
    RenderSceneInteractionMode.addWall,
    _BimGlyphKind.wall,
    'Wall',
  ),
  _AuthoringTool(
    RenderSceneInteractionMode.addDoor,
    _BimGlyphKind.door,
    'Door',
  ),
  _AuthoringTool(
    RenderSceneInteractionMode.addWindow,
    _BimGlyphKind.window,
    'Window',
  ),
  _AuthoringTool(
    RenderSceneInteractionMode.addRoom,
    _BimGlyphKind.room,
    'Room',
  ),
  _AuthoringTool(
    RenderSceneInteractionMode.addFloor,
    _BimGlyphKind.floor,
    'Floor',
  ),
  _AuthoringTool(
    RenderSceneInteractionMode.addCeiling,
    _BimGlyphKind.ceiling,
    'Ceiling',
  ),
  _AuthoringTool(
    RenderSceneInteractionMode.addRoof,
    _BimGlyphKind.roof,
    'Roof',
  ),
  _AuthoringTool(
    RenderSceneInteractionMode.addStair,
    _BimGlyphKind.stair,
    'Stair',
  ),
  _AuthoringTool(
    RenderSceneInteractionMode.addSection,
    _BimGlyphKind.section,
    'Section',
  ),
];

const List<_AnnotationTool> _annotationTools = <_AnnotationTool>[
  _AnnotationTool(
    AnnotationWorkspaceTool.select,
    _BimGlyphKind.selectCursor,
    'Select',
    'Select and edit a persistent annotation in this view',
  ),
  _AnnotationTool(
    AnnotationWorkspaceTool.dimension,
    _BimGlyphKind.dimension,
    'Dim',
    'Create a persistent linear/aligned dimension',
  ),
  _AnnotationTool(
    AnnotationWorkspaceTool.chainDimension,
    _BimGlyphKind.chainDimension,
    'Chain',
    'Continuous chain dimensioning across grid axes / walls',
  ),
  _AnnotationTool(
    AnnotationWorkspaceTool.angularDimension,
    _BimGlyphKind.angularDimension,
    'Angle',
    'Measure and annotate angles between non-parallel edges',
  ),
  _AnnotationTool(
    AnnotationWorkspaceTool.radialDimension,
    _BimGlyphKind.radialDimension,
    'Radius',
    'Measure and annotate arc radius or circle diameter',
  ),
  _AnnotationTool(
    AnnotationWorkspaceTool.roomTag,
    _BimGlyphKind.roomTag,
    'Room Tag',
    'Automatic room name and square-meter area calculation',
  ),
  _AnnotationTool(
    AnnotationWorkspaceTool.hatchRegion,
    _BimGlyphKind.hatchRegion,
    'Hatch',
    '2D construction layer hatch / filled pattern region',
  ),
  _AnnotationTool(
    AnnotationWorkspaceTool.leaderNote,
    _BimGlyphKind.leaderNote,
    'Leader',
    'Place a callout text note with pointer arrow',
  ),
  _AnnotationTool(
    AnnotationWorkspaceTool.spotElevation,
    _BimGlyphKind.spotElevation,
    'Elevation',
    'Place an architectural spot elevation benchmark',
  ),
  _AnnotationTool(
    AnnotationWorkspaceTool.tag,
    _BimGlyphKind.tag,
    'Tag',
    'Tag a BIM element without copying its data',
  ),
  _AnnotationTool(
    AnnotationWorkspaceTool.revisionCloud,
    _BimGlyphKind.revisionCloud,
    'Cloud',
    'Draw a scalloped revision cloud markup',
  ),
  _AnnotationTool(
    AnnotationWorkspaceTool.text,
    _BimGlyphKind.textNote,
    'Text',
    'Place a view-scoped text note',
  ),
  _AnnotationTool(
    AnnotationWorkspaceTool.detailLine,
    _BimGlyphKind.detailLine,
    'Detail',
    'Draw view-only detail linework',
  ),
  _AnnotationTool(
    AnnotationWorkspaceTool.symbol,
    _BimGlyphKind.symbol,
    'Symbol',
    'Place North arrow, datum or callout symbols',
  ),
];

