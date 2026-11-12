import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../annotations/application/annotation_workspace_runtime.dart';
import '../../../../core/presentation/design_system/arvela_brand.dart';
import '../viewport/render_scene_viewport_planar.dart';
import '../viewport/render_scene_viewport_types.dart';

export '../../../annotations/domain/annotation_view_key.dart';
export '../../../annotations/presentation/annotation_viewport_overlay.dart';
export '../../../annotations/application/annotation_workspace_runtime.dart';

/// Compact project chrome for the professional Arvela BIM workspace.
class WorkspaceAppBar extends StatelessWidget implements PreferredSizeWidget {
  const WorkspaceAppBar({
    super.key,
    required this.statusMessage,
    required this.busy,
    required this.engineBacked,
    required this.hasScene,
    required this.hasSelection,
    required this.browserVisible,
    required this.inspectorVisible,
    required this.onSave,
    required this.canUndo,
    required this.canRedo,
    required this.onUndo,
    required this.onRedo,
    this.onDocumentation,
    this.onToggleRender,
    this.isRenderActive = false,
    this.is3D = true,
    this.onImport,
    required this.onImportIfc,
    required this.onLoadFamily,
    required this.onExportIfc,
    required this.onProjectUnits,
    required this.onCreateSection,
    required this.onReload,
    required this.onClearSelection,
    required this.onToggleBrowser,
    required this.onToggleInspector,
    this.activeSectionName,
    this.onExitSection,
    this.onReturnToStart,
  });

  final String? statusMessage;
  final bool busy;
  final bool engineBacked;
  final bool hasScene;
  final bool hasSelection;
  final bool browserVisible;
  final bool inspectorVisible;
  final VoidCallback onSave;
  final bool canUndo;
  final bool canRedo;
  final VoidCallback onUndo;
  final VoidCallback onRedo;
  final VoidCallback? onDocumentation;
  final VoidCallback? onToggleRender;
  final bool isRenderActive;
  final bool is3D;
  final Future<void> Function()? onImport;
  final Future<void> Function() onImportIfc;
  final Future<void> Function() onLoadFamily;
  final Future<void> Function() onExportIfc;
  final Future<void> Function() onProjectUnits;
  final VoidCallback onCreateSection;
  final VoidCallback onReload;
  final VoidCallback onClearSelection;
  final VoidCallback onToggleBrowser;
  final VoidCallback onToggleInspector;
  final String? activeSectionName;
  final VoidCallback? onExitSection;
  final Future<void> Function()? onReturnToStart;

  @override
  Size get preferredSize => const Size.fromHeight(64);

  @override
  Widget build(BuildContext context) {
    final subtitle = statusMessage?.trim();
    return AppBar(
      toolbarHeight: preferredSize.height,
      titleSpacing: 18,
      title: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (onReturnToStart == null)
            const Text(ArvelaBrand.name)
          else
            InkWell(
              onTap: busy ? null : () => onReturnToStart?.call(),
              borderRadius: BorderRadius.circular(8),
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                child: Text(ArvelaBrand.name),
              ),
            ),
          if (subtitle != null && subtitle.isNotEmpty)
            Text(
              subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelSmall,
            ),
        ],
      ),
      actions: <Widget>[
        if (activeSectionName != null && onExitSection != null)
          IconButton(
            tooltip: 'Return to model from $activeSectionName',
            onPressed: busy ? null : onExitSection,
            icon: const Icon(Icons.close_fullscreen_outlined),
          ),
        if (onToggleRender != null)
          IconButton(
            tooltip: isRenderActive ? 'Render (Faol)' : 'Render',
            onPressed: busy || !hasScene ? null : onToggleRender,
            icon: Icon(
              isRenderActive ? Icons.auto_awesome : Icons.auto_awesome_outlined,
              color: isRenderActive ? Theme.of(context).colorScheme.primary : null,
            ),
          ),
        if (onDocumentation != null)
          IconButton(
            tooltip: 'Documentation and PDF',
            onPressed: busy || !hasScene ? null : onDocumentation,
            icon: const Icon(Icons.description_outlined),
          ),
        IconButton(
          tooltip: 'Family library',
          onPressed: busy || !engineBacked || !hasScene ? null : onLoadFamily,
          icon: const Icon(Icons.widgets_outlined),
        ),
        IconButton(
          tooltip: 'Import (3D, DWG, Image)',
          onPressed: busy || !engineBacked ? null : () => (onImport ?? onImportIfc)(),
          icon: const Icon(Icons.file_download_outlined),
        ),
        IconButton(
          tooltip: 'Save project',
          onPressed: busy || !engineBacked ? null : onSave,
          icon: const Icon(Icons.save_outlined),
        ),
        PopupMenuButton<_WorkspaceMoreAction>(
          tooltip: 'Workspace actions',
          icon: const Icon(Icons.more_vert),
          onSelected: (value) {
            switch (value) {
              case _WorkspaceMoreAction.undo:
                onUndo();
              case _WorkspaceMoreAction.redo:
                onRedo();
              case _WorkspaceMoreAction.documentation:
                onDocumentation?.call();
              case _WorkspaceMoreAction.importIfc:
                (onImport ?? onImportIfc)();
              case _WorkspaceMoreAction.loadFamily:
                onLoadFamily();
              case _WorkspaceMoreAction.exportIfc:
                onExportIfc();
              case _WorkspaceMoreAction.projectUnits:
                onProjectUnits();
              case _WorkspaceMoreAction.createSection:
                onCreateSection();
              case _WorkspaceMoreAction.toggleInspector:
                onToggleInspector();
              case _WorkspaceMoreAction.reload:
                onReload();
              case _WorkspaceMoreAction.clearSelection:
                onClearSelection();
              case _WorkspaceMoreAction.toggleBrowser:
                onToggleBrowser();
            }
          },
          itemBuilder: (context) => <PopupMenuEntry<_WorkspaceMoreAction>>[
            PopupMenuItem(
              value: _WorkspaceMoreAction.undo,
              enabled: !busy && engineBacked && canUndo,
              child: const ListTile(
                leading: Icon(Icons.undo),
                title: Text('Undo'),
              ),
            ),
            PopupMenuItem(
              value: _WorkspaceMoreAction.redo,
              enabled: !busy && engineBacked && canRedo,
              child: const ListTile(
                leading: Icon(Icons.redo),
                title: Text('Redo'),
              ),
            ),
            const PopupMenuDivider(),
            PopupMenuItem(
              value: _WorkspaceMoreAction.documentation,
              enabled: !busy && hasScene,
              child: const ListTile(
                leading: Icon(Icons.description_outlined),
                title: Text('Documentation and PDF'),
              ),
            ),
            PopupMenuItem(
              value: _WorkspaceMoreAction.importIfc,
              enabled: !busy && engineBacked,
              child: const ListTile(
                leading: Icon(Icons.file_download_outlined),
                title: Text('Import (3D, DWG, Image)...'),
              ),
            ),
            PopupMenuItem(
              value: _WorkspaceMoreAction.loadFamily,
              enabled: !busy && engineBacked && hasScene,
              child: const ListTile(
                leading: Icon(Icons.widgets_outlined),
                title: Text('Family library'),
              ),
            ),
            PopupMenuItem(
              value: _WorkspaceMoreAction.exportIfc,
              enabled: !busy && engineBacked && hasScene,
              child: const ListTile(
                leading: Icon(Icons.ios_share_outlined),
                title: Text('Export IFC'),
              ),
            ),
            PopupMenuItem(
              value: _WorkspaceMoreAction.projectUnits,
              enabled: !busy && engineBacked && hasScene,
              child: const ListTile(
                leading: Icon(Icons.straighten_outlined),
                title: Text('Project units'),
              ),
            ),
            PopupMenuItem(
              value: _WorkspaceMoreAction.createSection,
              enabled: !busy && engineBacked && hasScene,
              child: const ListTile(
                leading: Icon(Icons.content_cut_outlined),
                title: Text('Create section'),
              ),
            ),
            PopupMenuItem(
              value: _WorkspaceMoreAction.toggleInspector,
              enabled: !busy,
              child: ListTile(
                leading: Icon(
                  inspectorVisible ? Icons.tune : Icons.tune_outlined,
                ),
                title: Text(
                  inspectorVisible ? 'Hide Inspector' : 'Show Inspector',
                ),
              ),
            ),
            const PopupMenuDivider(),
            const PopupMenuItem(
              value: _WorkspaceMoreAction.reload,
              child: ListTile(
                leading: Icon(Icons.refresh),
                title: Text('Reload scene'),
              ),
            ),
            PopupMenuItem(
              value: _WorkspaceMoreAction.clearSelection,
              enabled: hasSelection,
              child: const ListTile(
                leading: Icon(Icons.deselect),
                title: Text('Clear selection'),
              ),
            ),
            PopupMenuItem(
              value: _WorkspaceMoreAction.toggleBrowser,
              child: ListTile(
                leading: Icon(browserVisible
                    ? Icons.vertical_split_outlined
                    : Icons.account_tree_outlined),
                title: Text(browserVisible
                    ? 'Hide project browser'
                    : 'Show project browser'),
              ),
            ),
          ],
        ),
        const SizedBox(width: 8),
      ],
    );
  }
}

enum WorkspaceTemplate {
  default3,
  tower9,
  campus6x9,
  town9,
  modern3,
  glassTower9,
  glassCampus6x9,
  professionalHouse,
  structuralFrame,
  structuralPlusWalls,
}

enum WorkspaceSidePanelTab { projectBrowser, inspector }

class WorkspaceSidePanelTabs extends StatelessWidget {
  const WorkspaceSidePanelTabs({
    super.key,
    required this.activeTab,
    required this.onChanged,
  });

  final WorkspaceSidePanelTab activeTab;
  final ValueChanged<WorkspaceSidePanelTab> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      child: Row(
        children: <Widget>[
          Expanded(
            child: _buildTab(
              context,
              tab: WorkspaceSidePanelTab.projectBrowser,
              icon: Icons.account_tree_outlined,
              label: 'Project Browser',
              colors: colors,
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: _buildTab(
              context,
              tab: WorkspaceSidePanelTab.inspector,
              icon: Icons.tune_outlined,
              label: 'Inspector',
              colors: colors,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTab(
    BuildContext context, {
    required WorkspaceSidePanelTab tab,
    required IconData icon,
    required String label,
    required ColorScheme colors,
  }) {
    final selected = activeTab == tab;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: Material(
        color: selected ? colors.secondaryContainer : colors.surfaceContainer,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          onTap: selected ? null : () => onChanged(tab),
          borderRadius: BorderRadius.circular(10),
          child: SizedBox(
            height: 42,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Icon(icon, size: 18),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

enum _WorkspaceMoreAction {
  undo,
  redo,
  documentation,
  importIfc,
  loadFamily,
  exportIfc,
  projectUnits,
  createSection,
  toggleInspector,
  reload,
  clearSelection,
  toggleBrowser,
}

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
                borderRadius: BorderRadius.circular(14),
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

class ViewportControlDeck extends StatelessWidget {
  const ViewportControlDeck({
    super.key,
    required this.hasScene,
    required this.projectionMode,
    required this.displayStyle,
    required this.orbitStyle,
    required this.onProjectionChanged,
    required this.onDisplayStyleChanged,
    required this.onOrbitStyleChanged,
    required this.onFit,
    required this.hasSectionBox,
    required this.onSectionBox,
    this.onCamera,
    this.onRender,
    this.isRenderActive = false,
  });

  final bool hasScene;
  final RenderSceneProjectionMode projectionMode;
  final RenderSceneDisplayStyle displayStyle;
  final RenderSceneOrbitProjectionStyle orbitStyle;
  final ValueChanged<RenderSceneProjectionMode> onProjectionChanged;
  final ValueChanged<RenderSceneDisplayStyle> onDisplayStyleChanged;
  final ValueChanged<RenderSceneOrbitProjectionStyle> onOrbitStyleChanged;
  final VoidCallback onFit;
  final bool hasSectionBox;
  final VoidCallback onSectionBox;
  final VoidCallback? onCamera;
  final VoidCallback? onRender;
  final bool isRenderActive;

  @override
  Widget build(BuildContext context) {
    final is3D = projectionMode.is3D;
    return Material(
      elevation: 3,
      color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.96),
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            _DeckViewToggleButton(
              tooltip: is3D ? 'Open floor plan view' : 'Open 3D view',
              label: is3D ? '2D' : '3D',
              enabled: hasScene,
              glyph: is3D ? _BimGlyphKind.view2d : _BimGlyphKind.view3d,
              onPressed: () => onProjectionChanged(
                is3D
                    ? RenderSceneProjectionMode.topDown
                    : RenderSceneProjectionMode.isometric,
              ),
            ),
            PopupMenuButton<RenderSceneDisplayStyle>(
              tooltip: 'Display style',
              enabled: hasScene,
              icon: _BimGlyph(_displayGlyph(displayStyle), size: 20),
              onSelected: onDisplayStyleChanged,
              itemBuilder: (context) =>
                  <PopupMenuEntry<RenderSceneDisplayStyle>>[
                for (final style in RenderSceneDisplayStyle.values)
                  CheckedPopupMenuItem<RenderSceneDisplayStyle>(
                    value: style,
                    checked: style == displayStyle,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        _BimGlyph(_displayGlyph(style), size: 18),
                        const SizedBox(width: 10),
                        Text(_displayLabel(style)),
                      ],
                    ),
                  ),
              ],
            ),
            if (is3D)
              _DeckIconButton(
                tooltip:
                    orbitStyle == RenderSceneOrbitProjectionStyle.perspective
                        ? 'Perspective projection'
                        : 'Orthographic projection',
                selected:
                    orbitStyle == RenderSceneOrbitProjectionStyle.orthographic,
                enabled: hasScene,
                glyph: orbitStyle == RenderSceneOrbitProjectionStyle.perspective
                    ? _BimGlyphKind.projectionPerspective
                    : _BimGlyphKind.projectionOrthographic,
                onPressed: () => onOrbitStyleChanged(
                  orbitStyle == RenderSceneOrbitProjectionStyle.perspective
                      ? RenderSceneOrbitProjectionStyle.orthographic
                      : RenderSceneOrbitProjectionStyle.perspective,
                ),
              ),
            if (is3D)
              _DeckIconButton(
                tooltip:
                    hasSectionBox ? '3D Section Box active' : '3D Section Box',
                selected: hasSectionBox,
                enabled: hasScene,
                glyph: _BimGlyphKind.sectionBox,
                onPressed: onSectionBox,
              ),
            const VerticalDivider(width: 14),
            _DeckIconButton(
              tooltip: 'Fit view',
              enabled: hasScene,
              glyph: _BimGlyphKind.fitView,
              onPressed: onFit,
            ),
            if (onCamera != null) ...[
              const SizedBox(width: 4),
              _DeckIconButton(
                tooltip: 'Camera',
                enabled: hasScene,
                glyph: _BimGlyphKind.cameraView,
                onPressed: onCamera!,
              ),
            ],
            if (onRender != null) ...[
              const SizedBox(width: 4),
              _DeckIconButton(
                tooltip: isRenderActive ? 'Render (Faol)' : 'Render',
                selected: isRenderActive,
                enabled: hasScene,
                glyph: _BimGlyphKind.renderView,
                onPressed: onRender!,
              ),
            ],
          ],
        ),
      ),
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
          borderRadius: BorderRadius.circular(10),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 5),
            decoration: BoxDecoration(
              color: selected ? colors.secondaryContainer : Colors.transparent,
              borderRadius: BorderRadius.circular(10),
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
          borderRadius: BorderRadius.circular(10),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 5),
            decoration: BoxDecoration(
              color: selected ? colors.tertiaryContainer : Colors.transparent,
              borderRadius: BorderRadius.circular(10),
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

class _DeckViewToggleButton extends StatelessWidget {
  const _DeckViewToggleButton({
    required this.tooltip,
    required this.label,
    required this.enabled,
    required this.glyph,
    required this.onPressed,
  });

  final String tooltip;
  final String label;
  final bool enabled;
  final _BimGlyphKind glyph;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: tooltip,
        child: FilledButton.tonalIcon(
          onPressed: enabled ? onPressed : null,
          icon: _BimGlyph(glyph, size: 19),
          label: Text(label),
          style: FilledButton.styleFrom(
            splashFactory: InkRipple.splashFactory,
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
            minimumSize: const Size(68, 40),
          ),
        ),
      );
}

class _DeckIconButton extends StatelessWidget {
  const _DeckIconButton({
    required this.tooltip,
    required this.enabled,
    required this.glyph,
    required this.onPressed,
    this.selected = false,
  });

  final String tooltip;
  final bool enabled;
  final _BimGlyphKind glyph;
  final VoidCallback onPressed;
  final bool selected;

  @override
  Widget build(BuildContext context) => IconButton.filledTonal(
        tooltip: tooltip,
        isSelected: selected,
        style: IconButton.styleFrom(
          splashFactory: InkRipple.splashFactory,
        ),
        onPressed: enabled ? onPressed : null,
        icon: _BimGlyph(glyph, size: 20),
      );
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

_BimGlyphKind _displayGlyph(RenderSceneDisplayStyle style) => switch (style) {
      RenderSceneDisplayStyle.shaded => _BimGlyphKind.displayShaded,
      RenderSceneDisplayStyle.solid => _BimGlyphKind.displaySolid,
      RenderSceneDisplayStyle.wireframe => _BimGlyphKind.displayWireframe,
    };

String _displayLabel(RenderSceneDisplayStyle style) => switch (style) {
      RenderSceneDisplayStyle.shaded => 'Shaded',
      RenderSceneDisplayStyle.solid => 'Solid',
      RenderSceneDisplayStyle.wireframe => 'Wireframe',
    };

enum _BimGlyphKind {
  selectCursor,
  wall,
  door,
  window,
  room,
  floor,
  ceiling,
  roof,
  stair,
  textNote,
  dimension,
  chainDimension,
  angularDimension,
  radialDimension,
  roomTag,
  hatchRegion,
  tag,
  detailLine,
  symbol,
  leaderNote,
  spotElevation,
  revisionCloud,
  view2d,
  view3d,
  displayShaded,
  displaySolid,
  displayWireframe,
  projectionPerspective,
  projectionOrthographic,
  sectionBox,
  fitView,
  cameraView,
  renderView,
}

class _BimGlyph extends StatelessWidget {
  const _BimGlyph(this.kind, {this.size = 20});

  final _BimGlyphKind kind;
  final double size;

  @override
  Widget build(BuildContext context) {
    final iconTheme = IconTheme.of(context);
    final color =
        iconTheme.color ?? Theme.of(context).colorScheme.onSurfaceVariant;
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(
        painter: _BimGlyphPainter(kind: kind, color: color),
      ),
    );
  }
}

class _BimGlyphPainter extends CustomPainter {
  const _BimGlyphPainter({
    required this.kind,
    required this.color,
  });

  final _BimGlyphKind kind;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    Offset pt(double nx, double ny) => Offset(nx * w, ny * h);

    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = (w * 0.082).clamp(1.35, 1.85)
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final thinStroke = Paint()
      ..color = color.withValues(alpha: (color.a * 0.72).clamp(0.0, 1.0))
      ..style = PaintingStyle.stroke
      ..strokeWidth = (w * 0.062).clamp(1.0, 1.4)
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final fill = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    final softFill = Paint()
      ..color = color.withValues(alpha: (color.a * 0.22).clamp(0.0, 1.0))
      ..style = PaintingStyle.fill;

    final mediumFill = Paint()
      ..color = color.withValues(alpha: (color.a * 0.42).clamp(0.0, 1.0))
      ..style = PaintingStyle.fill;

    switch (kind) {
      case _BimGlyphKind.selectCursor:
        final cursor = Path()
          ..moveTo(w * 0.24, h * 0.14)
          ..lineTo(w * 0.24, h * 0.78)
          ..lineTo(w * 0.43, h * 0.62)
          ..lineTo(w * 0.56, h * 0.86)
          ..lineTo(w * 0.67, h * 0.80)
          ..lineTo(w * 0.54, h * 0.56)
          ..lineTo(w * 0.78, h * 0.56)
          ..close();
        canvas.drawPath(cursor, softFill);
        canvas.drawPath(cursor, stroke);

      case _BimGlyphKind.wall:
        // Isometric 3D architectural wall segment with brick/course joints.
        final topFace = Path()
          ..moveTo(w * 0.14, h * 0.34)
          ..lineTo(w * 0.30, h * 0.20)
          ..lineTo(w * 0.86, h * 0.20)
          ..lineTo(w * 0.70, h * 0.34)
          ..close();
        final frontFace = Path()
          ..moveTo(w * 0.14, h * 0.34)
          ..lineTo(w * 0.70, h * 0.34)
          ..lineTo(w * 0.70, h * 0.80)
          ..lineTo(w * 0.14, h * 0.80)
          ..close();
        final sideFace = Path()
          ..moveTo(w * 0.70, h * 0.34)
          ..lineTo(w * 0.86, h * 0.20)
          ..lineTo(w * 0.86, h * 0.66)
          ..lineTo(w * 0.70, h * 0.80)
          ..close();
        canvas.drawPath(topFace, softFill);
        canvas.drawPath(sideFace, mediumFill);
        canvas.drawPath(topFace, stroke);
        canvas.drawPath(frontFace, stroke);
        canvas.drawPath(sideFace, stroke);
        canvas.drawLine(pt(0.14, 0.57), pt(0.70, 0.57), thinStroke);
        canvas.drawLine(pt(0.42, 0.34), pt(0.42, 0.57), thinStroke);
        canvas.drawLine(pt(0.30, 0.57), pt(0.30, 0.80), thinStroke);
        canvas.drawLine(pt(0.54, 0.57), pt(0.54, 0.80), thinStroke);

      case _BimGlyphKind.door:
        // CAD/BIM door frame with open leaf and swing arc.
        canvas.drawLine(pt(0.14, 0.82), pt(0.26, 0.82), stroke);
        canvas.drawLine(pt(0.74, 0.82), pt(0.86, 0.82), stroke);
        final panel = Rect.fromLTRB(w * 0.26, h * 0.18, w * 0.70, h * 0.82);
        canvas.drawRect(panel, softFill);
        canvas.drawRect(panel, stroke);
        canvas.drawCircle(pt(0.61, 0.52), w * 0.035, fill);

      case _BimGlyphKind.window:
        // Architectural 4-pane window with sill.
        final frame = RRect.fromRectAndRadius(
          Rect.fromLTRB(w * 0.18, h * 0.18, w * 0.82, h * 0.76),
          Radius.circular(w * 0.04),
        );
        canvas.drawRRect(frame, softFill);
        canvas.drawRRect(frame, stroke);
        canvas.drawLine(pt(0.50, 0.18), pt(0.50, 0.76), stroke);
        canvas.drawLine(pt(0.18, 0.47), pt(0.82, 0.47), stroke);
        canvas.drawLine(pt(0.12, 0.82), pt(0.88, 0.82), stroke);

      case _BimGlyphKind.room:
        // Room enclosure boundary with corner ticks and center room tag diamond.
        final roomRect = Rect.fromLTRB(w * 0.16, h * 0.18, w * 0.84, h * 0.82);
        canvas.drawRect(roomRect, stroke);
        final diamond = Path()
          ..moveTo(w * 0.50, h * 0.34)
          ..lineTo(w * 0.66, h * 0.50)
          ..lineTo(w * 0.50, h * 0.66)
          ..lineTo(w * 0.34, h * 0.50)
          ..close();
        canvas.drawPath(diamond, softFill);
        canvas.drawPath(diamond, stroke);
        canvas.drawLine(pt(0.16, 0.32), pt(0.28, 0.32), thinStroke);
        canvas.drawLine(pt(0.72, 0.68), pt(0.84, 0.68), thinStroke);

      case _BimGlyphKind.floor:
        // Isometric horizontal floor slab with slab thickness edge.
        final slabTop = Path()
          ..moveTo(w * 0.12, h * 0.52)
          ..lineTo(w * 0.50, h * 0.30)
          ..lineTo(w * 0.88, h * 0.52)
          ..lineTo(w * 0.50, h * 0.74)
          ..close();
        final slabLeft = Path()
          ..moveTo(w * 0.12, h * 0.52)
          ..lineTo(w * 0.50, h * 0.74)
          ..lineTo(w * 0.50, h * 0.84)
          ..lineTo(w * 0.12, h * 0.62)
          ..close();
        final slabRight = Path()
          ..moveTo(w * 0.50, h * 0.74)
          ..lineTo(w * 0.88, h * 0.52)
          ..lineTo(w * 0.88, h * 0.62)
          ..lineTo(w * 0.50, h * 0.84)
          ..close();
        canvas.drawPath(slabTop, softFill);
        canvas.drawPath(slabLeft, mediumFill);
        canvas.drawPath(slabRight, mediumFill);
        canvas.drawPath(slabTop, stroke);
        canvas.drawPath(slabLeft, stroke);
        canvas.drawPath(slabRight, stroke);
        canvas.drawLine(pt(0.31, 0.41), pt(0.69, 0.63), thinStroke);
        canvas.drawLine(pt(0.69, 0.41), pt(0.31, 0.63), thinStroke);

      case _BimGlyphKind.ceiling:
        // Overhead suspended ceiling grid plane with hanger lines above.
        canvas.drawLine(pt(0.30, 0.14), pt(0.30, 0.32), thinStroke);
        canvas.drawLine(pt(0.70, 0.14), pt(0.70, 0.32), thinStroke);
        final ceilingPlane = Path()
          ..moveTo(w * 0.12, h * 0.50)
          ..lineTo(w * 0.30, h * 0.32)
          ..lineTo(w * 0.88, h * 0.32)
          ..lineTo(w * 0.70, h * 0.50)
          ..close();
        canvas.drawPath(ceilingPlane, softFill);
        canvas.drawPath(ceilingPlane, stroke);
        canvas.drawLine(pt(0.41, 0.50), pt(0.59, 0.32), thinStroke);
        canvas.drawLine(pt(0.21, 0.41), pt(0.79, 0.41), thinStroke);
        // Subtle room walls below to indicate overhead placement.
        canvas.drawLine(pt(0.18, 0.58), pt(0.18, 0.82), thinStroke);
        canvas.drawLine(pt(0.82, 0.58), pt(0.82, 0.82), thinStroke);

      case _BimGlyphKind.roof:
        // Pitched gable roof with ridge depth.
        final frontSlope = Path()
          ..moveTo(w * 0.12, h * 0.62)
          ..lineTo(w * 0.44, h * 0.26)
          ..lineTo(w * 0.88, h * 0.44)
          ..lineTo(w * 0.56, h * 0.80)
          ..close();
        final gableEnd = Path()
          ..moveTo(w * 0.12, h * 0.62)
          ..lineTo(w * 0.44, h * 0.26)
          ..lineTo(w * 0.56, h * 0.80)
          ..close();
        canvas.drawPath(frontSlope, softFill);
        canvas.drawPath(gableEnd, mediumFill);
        canvas.drawPath(frontSlope, stroke);
        canvas.drawLine(pt(0.44, 0.26), pt(0.56, 0.80), stroke);
        canvas.drawLine(pt(0.64, 0.34), pt(0.74, 0.60), thinStroke);

      case _BimGlyphKind.stair:
        // Architectural stepped stair profile with stringer and direction arrow.
        final steps = Path()
          ..moveTo(w * 0.16, h * 0.80)
          ..lineTo(w * 0.16, h * 0.64)
          ..lineTo(w * 0.38, h * 0.64)
          ..lineTo(w * 0.38, h * 0.48)
          ..lineTo(w * 0.60, h * 0.48)
          ..lineTo(w * 0.60, h * 0.32)
          ..lineTo(w * 0.84, h * 0.32)
          ..lineTo(w * 0.84, h * 0.46)
          ..lineTo(w * 0.32, h * 0.80)
          ..close();
        canvas.drawPath(steps, softFill);
        canvas.drawPath(steps, stroke);
        // Upward travel arrow above steps.
        canvas.drawLine(pt(0.22, 0.44), pt(0.56, 0.18), thinStroke);
        canvas.drawLine(pt(0.43, 0.18), pt(0.56, 0.18), thinStroke);
        canvas.drawLine(pt(0.56, 0.18), pt(0.54, 0.31), thinStroke);

      case _BimGlyphKind.textNote:
        // Architectural 'A' / 'T' text note frame.
        final box = RRect.fromRectAndRadius(
          Rect.fromLTRB(w * 0.16, h * 0.16, w * 0.84, h * 0.84),
          Radius.circular(w * 0.08),
        );
        canvas.drawRRect(box, softFill);
        canvas.drawRRect(box, thinStroke);
        canvas.drawLine(pt(0.30, 0.32), pt(0.70, 0.32), stroke);
        canvas.drawLine(pt(0.50, 0.32), pt(0.50, 0.70), stroke);
        canvas.drawLine(pt(0.40, 0.70), pt(0.60, 0.70), stroke);

      case _BimGlyphKind.dimension:
        // CAD linear dimension with extension lines and 45-degree architectural ticks.
        canvas.drawLine(pt(0.18, 0.24), pt(0.18, 0.78), thinStroke);
        canvas.drawLine(pt(0.82, 0.24), pt(0.82, 0.78), thinStroke);
        canvas.drawLine(pt(0.14, 0.46), pt(0.86, 0.46), stroke);
        canvas.drawLine(pt(0.12, 0.54), pt(0.24, 0.38), stroke);
        canvas.drawLine(pt(0.76, 0.54), pt(0.88, 0.38), stroke);

      case _BimGlyphKind.chainDimension:
        // Continuous chain dimension: two linked segments in a row.
        canvas.drawLine(pt(0.14, 0.28), pt(0.14, 0.72), thinStroke);
        canvas.drawLine(pt(0.50, 0.28), pt(0.50, 0.72), thinStroke);
        canvas.drawLine(pt(0.86, 0.28), pt(0.86, 0.72), thinStroke);
        canvas.drawLine(pt(0.10, 0.50), pt(0.90, 0.50), stroke);
        canvas.drawLine(pt(0.10, 0.56), pt(0.18, 0.44), stroke);
        canvas.drawLine(pt(0.46, 0.56), pt(0.54, 0.44), stroke);
        canvas.drawLine(pt(0.82, 0.56), pt(0.90, 0.44), stroke);

      case _BimGlyphKind.angularDimension:
        // Angular dimension: vertex, two rays, and dimension arc.
        canvas.drawLine(pt(0.20, 0.80), pt(0.80, 0.80), stroke);
        canvas.drawLine(pt(0.20, 0.80), pt(0.68, 0.24), stroke);
        final arcRect = Rect.fromCircle(center: pt(0.20, 0.80), radius: w * 0.45);
        canvas.drawArc(arcRect, -0.9, 0.9, false, stroke);
        canvas.drawCircle(pt(0.20, 0.80), w * 0.04, fill);

      case _BimGlyphKind.radialDimension:
        // Radial dimension: circle arc with radius leader from center.
        final rimArc = Rect.fromCircle(center: pt(0.30, 0.70), radius: w * 0.48);
        canvas.drawArc(rimArc, -1.2, 1.2, false, stroke);
        canvas.drawCircle(pt(0.30, 0.70), w * 0.04, fill);
        canvas.drawLine(pt(0.30, 0.70), pt(0.70, 0.30), stroke);
        canvas.drawLine(pt(0.70, 0.30), pt(0.88, 0.30), stroke);

      case _BimGlyphKind.roomTag:
        // Room Tag: room box with division line and area notation.
        final roomBox = Rect.fromLTRB(w * 0.16, h * 0.22, w * 0.84, h * 0.78);
        canvas.drawRect(roomBox, softFill);
        canvas.drawRect(roomBox, stroke);
        canvas.drawLine(pt(0.16, 0.50), pt(0.84, 0.50), thinStroke);
        canvas.drawCircle(pt(0.50, 0.36), w * 0.05, fill);
        canvas.drawLine(pt(0.34, 0.64), pt(0.66, 0.64), stroke);

      case _BimGlyphKind.hatchRegion:
        // Hatching: boundary box with diagonal construction stripes.
        final hatchBox = Rect.fromLTRB(w * 0.16, h * 0.20, w * 0.84, h * 0.80);
        canvas.drawRect(hatchBox, softFill);
        canvas.drawRect(hatchBox, stroke);
        canvas.save();
        canvas.clipRect(hatchBox);
        for (var x = -0.2; x <= 1.2; x += 0.20) {
          canvas.drawLine(pt(x, 0.20), pt(x + 0.6, 0.80), thinStroke);
        }
        canvas.restore();

      case _BimGlyphKind.tag:
        // BIM element tag with leader line and hexagonal callout badge.
        canvas.drawLine(pt(0.14, 0.78), pt(0.34, 0.54), stroke);
        canvas.drawCircle(pt(0.14, 0.78), w * 0.045, fill);
        final badge = Path()
          ..moveTo(w * 0.34, h * 0.54)
          ..lineTo(w * 0.44, h * 0.34)
          ..lineTo(w * 0.80, h * 0.34)
          ..lineTo(w * 0.88, h * 0.54)
          ..lineTo(w * 0.80, h * 0.74)
          ..lineTo(w * 0.44, h * 0.74)
          ..close();
        canvas.drawPath(badge, softFill);
        canvas.drawPath(badge, stroke);
        canvas.drawLine(pt(0.52, 0.54), pt(0.74, 0.54), thinStroke);

      case _BimGlyphKind.detailLine:
        // CAD polyline with vertex grip points.
        canvas.drawLine(pt(0.18, 0.74), pt(0.46, 0.30), stroke);
        canvas.drawLine(pt(0.46, 0.30), pt(0.82, 0.54), stroke);
        for (final vertex in <Offset>[
          pt(0.18, 0.74),
          pt(0.46, 0.30),
          pt(0.82, 0.54),
        ]) {
          canvas.drawCircle(vertex, w * 0.065, fill);
        }

      case _BimGlyphKind.symbol:
        // BIM datum / elevation target symbol (circle + crosshair + filled quadrant).
        final center = pt(0.50, 0.50);
        final radius = w * 0.28;
        canvas.drawArc(
          Rect.fromCircle(center: center, radius: radius),
          -math.pi / 2,
          math.pi / 2,
          true,
          mediumFill,
        );
        canvas.drawArc(
          Rect.fromCircle(center: center, radius: radius),
          math.pi / 2,
          math.pi / 2,
          true,
          mediumFill,
        );
        canvas.drawCircle(center, radius, stroke);
        canvas.drawLine(pt(0.12, 0.50), pt(0.88, 0.50), stroke);
        canvas.drawLine(pt(0.50, 0.12), pt(0.50, 0.88), stroke);

      case _BimGlyphKind.leaderNote:
        // Leader line with pointer arrow and text shoulder
        canvas.drawLine(pt(0.16, 0.80), pt(0.48, 0.44), stroke);
        canvas.drawLine(pt(0.48, 0.44), pt(0.86, 0.44), stroke);
        final leaderArrow = Path()
          ..moveTo(w * 0.16, h * 0.80)
          ..lineTo(w * 0.28, h * 0.74)
          ..lineTo(w * 0.22, h * 0.68)
          ..close();
        canvas.drawPath(leaderArrow, fill);
        canvas.drawLine(pt(0.52, 0.28), pt(0.82, 0.28), thinStroke);
        canvas.drawLine(pt(0.52, 0.36), pt(0.74, 0.36), thinStroke);

      case _BimGlyphKind.spotElevation:
        // Spot elevation benchmark marker
        final tri = Path()
          ..moveTo(w * 0.38, h * 0.72)
          ..lineTo(w * 0.22, h * 0.42)
          ..lineTo(w * 0.54, h * 0.42)
          ..close();
        canvas.drawPath(tri, stroke);
        final triRight = Path()
          ..moveTo(w * 0.38, h * 0.72)
          ..lineTo(w * 0.38, h * 0.42)
          ..lineTo(w * 0.54, h * 0.42)
          ..close();
        canvas.drawPath(triRight, fill);
        canvas.drawLine(pt(0.14, 0.72), pt(0.62, 0.72), stroke);
        canvas.drawLine(pt(0.38, 0.42), pt(0.86, 0.42), stroke);
        canvas.drawLine(pt(0.66, 0.26), pt(0.78, 0.26), thinStroke);
        canvas.drawLine(pt(0.72, 0.20), pt(0.72, 0.32), thinStroke);

      case _BimGlyphKind.revisionCloud:
        // Scalloped revision cloud loop
        final cloud = Path();
        cloud.moveTo(w * 0.22, h * 0.45);
        cloud.arcToPoint(pt(0.38, 0.24), radius: Radius.circular(w * 0.16));
        cloud.arcToPoint(pt(0.64, 0.24), radius: Radius.circular(w * 0.16));
        cloud.arcToPoint(pt(0.82, 0.44), radius: Radius.circular(w * 0.18));
        cloud.arcToPoint(pt(0.76, 0.72), radius: Radius.circular(w * 0.18));
        cloud.arcToPoint(pt(0.48, 0.78), radius: Radius.circular(w * 0.18));
        cloud.arcToPoint(pt(0.24, 0.72), radius: Radius.circular(w * 0.18));
        cloud.arcToPoint(pt(0.22, 0.45), radius: Radius.circular(w * 0.16));
        cloud.close();
        canvas.drawPath(cloud, softFill);
        canvas.drawPath(cloud, stroke);

      case _BimGlyphKind.view2d:
        // 2D floor plan blueprint layout.
        final outer = Rect.fromLTRB(w * 0.16, h * 0.18, w * 0.84, h * 0.82);
        canvas.drawRect(outer, softFill);
        canvas.drawRect(outer, stroke);
        canvas.drawLine(pt(0.52, 0.18), pt(0.52, 0.56), stroke);
        canvas.drawLine(pt(0.16, 0.56), pt(0.38, 0.56), stroke);
        canvas.drawLine(pt(0.52, 0.56), pt(0.84, 0.56), stroke);

      case _BimGlyphKind.view3d:
        // Isometric 3D cube.
        _paintIsometricCube(
          canvas,
          size,
          stroke: stroke,
          topPaint: softFill,
          leftPaint: null,
          rightPaint: mediumFill,
          wireframeBackEdges: null,
        );

      case _BimGlyphKind.displayShaded:
        _paintIsometricCube(
          canvas,
          size,
          stroke: stroke,
          topPaint: softFill,
          leftPaint: mediumFill,
          rightPaint: Paint()
            ..color = color.withValues(alpha: (color.a * 0.65).clamp(0.0, 1.0))
            ..style = PaintingStyle.fill,
          wireframeBackEdges: null,
        );

      case _BimGlyphKind.displaySolid:
        _paintIsometricCube(
          canvas,
          size,
          stroke: stroke,
          topPaint: mediumFill,
          leftPaint: mediumFill,
          rightPaint: mediumFill,
          wireframeBackEdges: null,
        );

      case _BimGlyphKind.displayWireframe:
        _paintIsometricCube(
          canvas,
          size,
          stroke: stroke,
          topPaint: null,
          leftPaint: null,
          rightPaint: null,
          wireframeBackEdges: thinStroke,
        );

      case _BimGlyphKind.projectionPerspective:
        // Converging perspective frustum cube.
        final front = Rect.fromLTRB(w * 0.16, h * 0.34, w * 0.64, h * 0.82);
        final back = Rect.fromLTRB(w * 0.44, h * 0.16, w * 0.82, h * 0.54);
        canvas.drawRect(back, thinStroke);
        canvas.drawLine(front.topLeft, back.topLeft, thinStroke);
        canvas.drawLine(front.topRight, back.topRight, stroke);
        canvas.drawLine(front.bottomRight, back.bottomRight, stroke);
        canvas.drawLine(front.bottomLeft, back.bottomLeft, thinStroke);
        canvas.drawRect(front, softFill);
        canvas.drawRect(front, stroke);

      case _BimGlyphKind.projectionOrthographic:
        // Parallel axonometric projection cube.
        _paintIsometricCube(
          canvas,
          size,
          stroke: stroke,
          topPaint: softFill,
          leftPaint: null,
          rightPaint: null,
          wireframeBackEdges: thinStroke,
        );

      case _BimGlyphKind.sectionBox:
        // 3D section box with cut plane and grip arrows.
        _paintIsometricCube(
          canvas,
          size,
          stroke: stroke,
          topPaint: softFill,
          leftPaint: null,
          rightPaint: mediumFill,
          wireframeBackEdges: null,
        );
        // Corner crop brackets around the cube to signify active section clipping.
        canvas.drawLine(pt(0.10, 0.26), pt(0.10, 0.12), thinStroke);
        canvas.drawLine(pt(0.10, 0.12), pt(0.24, 0.12), thinStroke);
        canvas.drawLine(pt(0.90, 0.74), pt(0.90, 0.88), thinStroke);
        canvas.drawLine(pt(0.90, 0.88), pt(0.76, 0.88), thinStroke);

      case _BimGlyphKind.fitView:
        // View extents brackets with centered diamond.
        canvas.drawLine(pt(0.16, 0.34), pt(0.16, 0.16), stroke);
        canvas.drawLine(pt(0.16, 0.16), pt(0.34, 0.16), stroke);

        canvas.drawLine(pt(0.84, 0.34), pt(0.84, 0.16), stroke);
        canvas.drawLine(pt(0.84, 0.16), pt(0.66, 0.16), stroke);

        canvas.drawLine(pt(0.16, 0.66), pt(0.16, 0.84), stroke);
        canvas.drawLine(pt(0.16, 0.84), pt(0.34, 0.84), stroke);

        canvas.drawLine(pt(0.84, 0.66), pt(0.84, 0.84), stroke);
        canvas.drawLine(pt(0.84, 0.84), pt(0.66, 0.84), stroke);

        final target = Path()
          ..moveTo(w * 0.50, h * 0.34)
          ..lineTo(w * 0.66, h * 0.50)
          ..lineTo(w * 0.50, h * 0.66)
          ..lineTo(w * 0.34, h * 0.50)
          ..close();
        canvas.drawPath(target, softFill);
        canvas.drawPath(target, stroke);

      case _BimGlyphKind.cameraView:
        // Clean CAD perspective camera: camera body, lens ring, and top viewfinder
        final bodyRect = RRect.fromRectAndRadius(
          Rect.fromLTRB(w * 0.16, h * 0.32, w * 0.84, h * 0.82),
          Radius.circular(w * 0.08),
        );
        canvas.drawRRect(bodyRect, softFill);
        canvas.drawRRect(bodyRect, stroke);
        canvas.drawCircle(Offset(w * 0.50, h * 0.57), w * 0.18, stroke);
        canvas.drawCircle(Offset(w * 0.50, h * 0.57), w * 0.09, mediumFill);
        final topNotch = Path()
          ..moveTo(w * 0.32, h * 0.32)
          ..lineTo(w * 0.38, h * 0.20)
          ..lineTo(w * 0.62, h * 0.20)
          ..lineTo(w * 0.68, h * 0.32)
          ..close();
        canvas.drawPath(topNotch, softFill);
        canvas.drawPath(topNotch, stroke);

      case _BimGlyphKind.renderView:
        // Stylized render sparkle
        final center = Offset(w * 0.50, h * 0.50);
        final r = w * 0.38;
        final star = Path();
        for (var i = 0; i < 8; i++) {
          final rad = i.isEven ? r : r * 0.44;
          final angle = i * math.pi / 4;
          final x = center.dx + math.cos(angle) * rad;
          final y = center.dy + math.sin(angle) * rad;
          if (i == 0) {
            star.moveTo(x, y);
          } else {
            star.lineTo(x, y);
          }
        }
        star.close();
        canvas.drawPath(star, softFill);
        canvas.drawPath(star, stroke);
    }
  }

  void _paintIsometricCube(
    Canvas canvas,
    Size size, {
    required Paint stroke,
    required Paint? topPaint,
    required Paint? leftPaint,
    required Paint? rightPaint,
    required Paint? wireframeBackEdges,
  }) {
    final w = size.width;
    final h = size.height;
    final top = Offset(w * 0.50, h * 0.14);
    final upperLeft = Offset(w * 0.16, h * 0.32);
    final upperRight = Offset(w * 0.84, h * 0.32);
    final center = Offset(w * 0.50, h * 0.50);
    final lowerLeft = Offset(w * 0.16, h * 0.68);
    final lowerRight = Offset(w * 0.84, h * 0.68);
    final bottom = Offset(w * 0.50, h * 0.86);

    final topFace = Path()
      ..moveTo(top.dx, top.dy)
      ..lineTo(upperRight.dx, upperRight.dy)
      ..lineTo(center.dx, center.dy)
      ..lineTo(upperLeft.dx, upperLeft.dy)
      ..close();
    final leftFace = Path()
      ..moveTo(upperLeft.dx, upperLeft.dy)
      ..lineTo(center.dx, center.dy)
      ..lineTo(bottom.dx, bottom.dy)
      ..lineTo(lowerLeft.dx, lowerLeft.dy)
      ..close();
    final rightFace = Path()
      ..moveTo(center.dx, center.dy)
      ..lineTo(upperRight.dx, upperRight.dy)
      ..lineTo(lowerRight.dx, lowerRight.dy)
      ..lineTo(bottom.dx, bottom.dy)
      ..close();

    if (topPaint != null) canvas.drawPath(topFace, topPaint);
    if (leftPaint != null) canvas.drawPath(leftFace, leftPaint);
    if (rightPaint != null) canvas.drawPath(rightFace, rightPaint);

    if (wireframeBackEdges != null) {
      final backCenter = Offset(w * 0.50, h * 0.50);
      canvas.drawLine(top, backCenter, wireframeBackEdges);
      canvas.drawLine(lowerLeft, backCenter, wireframeBackEdges);
      canvas.drawLine(lowerRight, backCenter, wireframeBackEdges);
    }

    canvas.drawPath(topFace, stroke);
    canvas.drawPath(leftFace, stroke);
    canvas.drawPath(rightFace, stroke);
  }

  @override
  bool shouldRepaint(covariant _BimGlyphPainter oldDelegate) {
    return oldDelegate.kind != kind || oldDelegate.color != color;
  }
}
