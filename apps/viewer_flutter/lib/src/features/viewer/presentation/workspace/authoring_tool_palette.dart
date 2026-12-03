import 'package:flutter/material.dart';

import '../../../annotations/application/annotation_workspace_runtime.dart';
import '../../../../core/domain/disciplines/bim_discipline.dart';
import '../../../../core/presentation/design_system/arvela_brand.dart';
import '../viewport/render_scene_viewport_types.dart';
import '../viewport/viewport_tool_selection.dart';
import 'workspace_bim_glyphs.dart';

export '../viewport/viewport_tool_selection.dart';

class AuthoringToolPalette extends StatefulWidget {
  const AuthoringToolPalette({
    super.key,
    required this.mode,
    required this.enabled,
    required this.onModeChanged,
    required this.dockSide,
    this.activeDiscipline = BimDiscipline.architecture,
  });

  final RenderSceneInteractionMode mode;
  final bool enabled;
  final ValueChanged<RenderSceneInteractionMode> onModeChanged;
  final AuthoringToolDockSide dockSide;
  final BimDiscipline activeDiscipline;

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
    final tools = widget.activeDiscipline == BimDiscipline.structure
        ? _structureTools
        : _architectureTools;
    return Column(
      key: ValueKey<String>('model-tools-${widget.activeDiscipline.id}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        for (final tool in tools)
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
                  WorkspaceBimGlyph(tool.glyph, size: 20),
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
                  WorkspaceBimGlyph(tool.glyph, size: 20),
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
  final WorkspaceBimGlyphKind glyph;
  final String label;
}

class _AnnotationTool {
  const _AnnotationTool(this.tool, this.glyph, this.label, this.description);

  final AnnotationWorkspaceTool tool;
  final WorkspaceBimGlyphKind glyph;
  final String label;
  final String description;
}

const List<_AuthoringTool> _architectureTools = <_AuthoringTool>[
  _AuthoringTool(
    RenderSceneInteractionMode.select,
    WorkspaceBimGlyphKind.selectCursor,
    'Select',
  ),
  _AuthoringTool(
    RenderSceneInteractionMode.addWall,
    WorkspaceBimGlyphKind.wall,
    'Wall',
  ),
  _AuthoringTool(
    RenderSceneInteractionMode.addDoor,
    WorkspaceBimGlyphKind.door,
    'Door',
  ),
  _AuthoringTool(
    RenderSceneInteractionMode.addWindow,
    WorkspaceBimGlyphKind.window,
    'Window',
  ),
  _AuthoringTool(
    RenderSceneInteractionMode.addRoom,
    WorkspaceBimGlyphKind.room,
    'Room',
  ),
  _AuthoringTool(
    RenderSceneInteractionMode.addFloor,
    WorkspaceBimGlyphKind.floor,
    'Floor',
  ),
  _AuthoringTool(
    RenderSceneInteractionMode.addCeiling,
    WorkspaceBimGlyphKind.ceiling,
    'Ceiling',
  ),
  _AuthoringTool(
    RenderSceneInteractionMode.addRoof,
    WorkspaceBimGlyphKind.roof,
    'Roof',
  ),
  _AuthoringTool(
    RenderSceneInteractionMode.addStair,
    WorkspaceBimGlyphKind.stair,
    'Stair',
  ),
  _AuthoringTool(
    RenderSceneInteractionMode.addLevel,
    WorkspaceBimGlyphKind.level,
    'Level',
  ),
  _AuthoringTool(
    RenderSceneInteractionMode.addSection,
    WorkspaceBimGlyphKind.section,
    'Section',
  ),
];

const List<_AuthoringTool> _structureTools = <_AuthoringTool>[
  _AuthoringTool(
    RenderSceneInteractionMode.select,
    WorkspaceBimGlyphKind.selectCursor,
    'Select',
  ),
  _AuthoringTool(
    RenderSceneInteractionMode.addColumn,
    WorkspaceBimGlyphKind.column,
    'Ustun',
  ),
  _AuthoringTool(
    RenderSceneInteractionMode.addBeam,
    WorkspaceBimGlyphKind.beam,
    'Balka',
  ),
  _AuthoringTool(
    RenderSceneInteractionMode.addSlab,
    WorkspaceBimGlyphKind.slab,
    'Plita',
  ),
  _AuthoringTool(
    RenderSceneInteractionMode.addWall,
    WorkspaceBimGlyphKind.wall,
    'Devor',
  ),
  _AuthoringTool(
    RenderSceneInteractionMode.addLevel,
    WorkspaceBimGlyphKind.level,
    'Level',
  ),
  _AuthoringTool(
    RenderSceneInteractionMode.addSection,
    WorkspaceBimGlyphKind.section,
    'Section',
  ),
];

const List<_AnnotationTool> _annotationTools = <_AnnotationTool>[
  _AnnotationTool(
    AnnotationWorkspaceTool.select,
    WorkspaceBimGlyphKind.selectCursor,
    'Tanlash',
    'Annotatsiyani tanlash, ko‘chirish va tahrirlash',
  ),
  _AnnotationTool(
    AnnotationWorkspaceTool.dimension,
    WorkspaceBimGlyphKind.dimension,
    'O‘lcham',
    'Ikki nuqta orasidagi chiziqli o‘lcham',
  ),
  _AnnotationTool(
    AnnotationWorkspaceTool.chainDimension,
    WorkspaceBimGlyphKind.chainDimension,
    'Zanjir',
    'Ketma-ket zanjir o‘lcham (o‘qlar va devorlar bo‘ylab)',
  ),
  _AnnotationTool(
    AnnotationWorkspaceTool.angularDimension,
    WorkspaceBimGlyphKind.angularDimension,
    'Burchak',
    'Ikki chiziq orasidagi burchak o‘lchami',
  ),
  _AnnotationTool(
    AnnotationWorkspaceTool.radialDimension,
    WorkspaceBimGlyphKind.radialDimension,
    'Radius',
    'Yoy yoki aylana radiusini o‘lchash',
  ),
  _AnnotationTool(
    AnnotationWorkspaceTool.roomTag,
    WorkspaceBimGlyphKind.roomTag,
    'Xona tegi',
    'Xona nomi va kvadrat metr maydonini qo‘yish',
  ),
  _AnnotationTool(
    AnnotationWorkspaceTool.hatchRegion,
    WorkspaceBimGlyphKind.hatchRegion,
    'Shtrix',
    'Element yoki to‘rtburchak hududni shtrixlash',
  ),
  _AnnotationTool(
    AnnotationWorkspaceTool.leaderNote,
    WorkspaceBimGlyphKind.leaderNote,
    'Izoh o‘qi',
    'Strelkali yo‘naltiruvchi matnli izoh',
  ),
  _AnnotationTool(
    AnnotationWorkspaceTool.spotElevation,
    WorkspaceBimGlyphKind.spotElevation,
    'Balandlik',
    'Sath/balandlik belgisini qo‘yish (EL.)',
  ),
  _AnnotationTool(
    AnnotationWorkspaceTool.tag,
    WorkspaceBimGlyphKind.tag,
    'Element tegi',
    'Devor, eshik yoki ustun ma’lumotini teglash',
  ),
  _AnnotationTool(
    AnnotationWorkspaceTool.revisionCloud,
    WorkspaceBimGlyphKind.revisionCloud,
    'Bulutcha',
    'O‘zgartirish / tekshiruv bulutcha belgisi',
  ),
  _AnnotationTool(
    AnnotationWorkspaceTool.text,
    WorkspaceBimGlyphKind.textNote,
    'Matn',
    'Ko‘rinishga matnli yozuv qo‘yish',
  ),
  _AnnotationTool(
    AnnotationWorkspaceTool.detailLine,
    WorkspaceBimGlyphKind.detailLine,
    'Chiziq',
    '2D detal chizig‘ini chizish',
  ),
  _AnnotationTool(
    AnnotationWorkspaceTool.symbol,
    WorkspaceBimGlyphKind.symbol,
    'Belgi',
    'Shimol ko‘rsatkichi, kesim va texnik belgilar',
  ),
];

