import 'package:flutter/material.dart';

import '../../../../core/presentation/design_system/arvela_brand.dart';
import '../viewport/render_scene_viewport_planar.dart';
import '../viewport/render_scene_viewport_types.dart';
import 'workspace_bim_glyphs.dart';

class ViewportControlDeck extends StatelessWidget {
  const ViewportControlDeck({
    super.key,
    required this.hasScene,
    required this.projectionMode,
    required this.displayStyle,
    this.orbitStyle = RenderSceneOrbitProjectionStyle.perspective,
    required this.onProjectionChanged,
    required this.onDisplayStyleChanged,
    this.onOrbitStyleChanged,
    this.onFit,
    this.hasSectionBox = false,
    this.onSectionBox,
    this.onCamera,
    this.onRender,
    this.isRenderActive = false,
    this.shadowsEnabled = false,
    this.onToggleShadows,
    this.scaleDenominator = 100,
    this.onScaleChanged,
  });

  final bool hasScene;
  final RenderSceneProjectionMode projectionMode;
  final RenderSceneDisplayStyle displayStyle;
  final RenderSceneOrbitProjectionStyle orbitStyle;
  final ValueChanged<RenderSceneProjectionMode> onProjectionChanged;
  final ValueChanged<RenderSceneDisplayStyle> onDisplayStyleChanged;
  final ValueChanged<RenderSceneOrbitProjectionStyle>? onOrbitStyleChanged;
  final VoidCallback? onFit;
  final bool hasSectionBox;
  final VoidCallback? onSectionBox;
  final VoidCallback? onCamera;
  final VoidCallback? onRender;
  final bool isRenderActive;
  final bool shadowsEnabled;
  final VoidCallback? onToggleShadows;
  final int scaleDenominator;
  final ValueChanged<int>? onScaleChanged;

  @override
  Widget build(BuildContext context) {
    final is3D = projectionMode.is3D;
    return Material(
      elevation: 3,
      color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.96),
      borderRadius: ArvelaRadius.borderLg,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            _DeckViewToggleButton(
              tooltip: is3D ? 'Open floor plan view' : 'Open 3D view',
              label: is3D ? '2D' : '3D',
              enabled: hasScene,
              glyph: is3D ? WorkspaceBimGlyphKind.view2d : WorkspaceBimGlyphKind.view3d,
              onPressed: () => onProjectionChanged(
                is3D
                    ? RenderSceneProjectionMode.topDown
                    : RenderSceneProjectionMode.isometric,
              ),
            ),
            if (!is3D && onScaleChanged != null) ...[
              const SizedBox(width: 4),
              PopupMenuButton<int>(
                tooltip: 'Masshtab (Chizmadagi)',
                enabled: hasScene,
                initialValue: scaleDenominator,
                onSelected: onScaleChanged,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                  decoration: BoxDecoration(
                    color: Theme.of(context)
                        .colorScheme
                        .surfaceContainerHighest
                        .withValues(alpha: 0.6),
                    borderRadius: ArvelaRadius.borderSm,
                    border: Border.all(
                      color: Theme.of(context)
                          .colorScheme
                          .outlineVariant
                          .withValues(alpha: 0.4),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      const Icon(Icons.straighten, size: 16),
                      const SizedBox(width: 4),
                      Text(
                        '1:$scaleDenominator',
                        style:
                            Theme.of(context).textTheme.labelMedium?.copyWith(
                                  fontWeight: FontWeight.bold,
                                ),
                      ),
                      const SizedBox(width: 2),
                      const Icon(Icons.arrow_drop_down, size: 16),
                    ],
                  ),
                ),
                itemBuilder: (context) => <PopupMenuEntry<int>>[
                  for (final s in const [10, 20, 25, 50, 100, 200, 500])
                    CheckedPopupMenuItem<int>(
                      value: s,
                      checked: s == scaleDenominator,
                      child: Text('1:$s'),
                    ),
                ],
              ),
            ],
            PopupMenuButton<RenderSceneDisplayStyle>(
              tooltip: 'Display style',
              enabled: hasScene,
              icon: WorkspaceBimGlyph(workspaceDisplayGlyph(displayStyle), size: 20),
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
                        WorkspaceBimGlyph(workspaceDisplayGlyph(style), size: 18),
                        const SizedBox(width: 10),
                        Text(workspaceDisplayLabel(style)),
                      ],
                    ),
                  ),
              ],
            ),
            if (is3D && onToggleShadows != null) ...[
              const SizedBox(width: 4),
              IconButton.filledTonal(
                tooltip: shadowsEnabled ? 'Soyani o‘chirish' : 'Soyani yoqish',
                isSelected: shadowsEnabled,
                style: IconButton.styleFrom(
                  splashFactory: InkRipple.splashFactory,
                ),
                onPressed: hasScene ? onToggleShadows : null,
                icon: Icon(
                  shadowsEnabled ? Icons.wb_sunny : Icons.wb_sunny_outlined,
                  size: 20,
                ),
              ),
            ],
            if (onCamera != null) ...[
              const SizedBox(width: 4),
              _DeckIconButton(
                tooltip: 'Camera',
                enabled: hasScene,
                glyph: WorkspaceBimGlyphKind.cameraView,
                onPressed: onCamera!,
              ),
            ],
          ],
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
  final WorkspaceBimGlyphKind glyph;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: tooltip,
        child: FilledButton.tonalIcon(
          onPressed: enabled ? onPressed : null,
          icon: WorkspaceBimGlyph(glyph, size: 19),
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
  final WorkspaceBimGlyphKind glyph;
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
        icon: WorkspaceBimGlyph(glyph, size: 20),
      );
}

