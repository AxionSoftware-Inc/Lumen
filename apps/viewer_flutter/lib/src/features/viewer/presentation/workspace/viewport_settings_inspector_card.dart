import 'package:flutter/material.dart';

import '../../../../core/application/render_scene/render_scene_models.dart';
import '../viewport/render_scene_viewport_types.dart';

/// Context-sensitive Inspector panel card shown when no BIM element is selected.
///
/// Houses viewport controls previously placed in the bottom deck:
/// - Camera Projection (Perspective vs. Orthographic)
/// - Fit Scene (Sahnani markazlash)
/// - 3D Section Box (Kesim qutisi)
/// - Architectural Render (CAD chizma, gips, blueprint)
/// - Eye-level camera reset (1.65m)
class ViewportSettingsInspectorCard extends StatelessWidget {
  const ViewportSettingsInspectorCard({
    super.key,
    required this.orbitProjectionStyle,
    required this.onOrbitProjectionStyleChanged,
    required this.onFitCamera,
    required this.hasSectionBox,
    required this.onSectionBox,
    required this.onOpenRender,
    this.onHumanEyeHeight,
    this.displayStyle = RenderSceneDisplayStyle.solid,
    this.onDisplayStyleChanged,
  });

  final RenderSceneOrbitProjectionStyle orbitProjectionStyle;
  final ValueChanged<RenderSceneOrbitProjectionStyle> onOrbitProjectionStyleChanged;
  final VoidCallback onFitCamera;
  final bool hasSectionBox;
  final VoidCallback onSectionBox;
  final VoidCallback onOpenRender;
  final VoidCallback? onHumanEyeHeight;
  final RenderSceneDisplayStyle displayStyle;
  final ValueChanged<RenderSceneDisplayStyle>? onDisplayStyleChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isOrthographic =
        orbitProjectionStyle == RenderSceneOrbitProjectionStyle.orthographic;

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
      elevation: 0,
      color: colorScheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: colorScheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            // Card Header
            Row(
              children: [
                Icon(
                  Icons.videocam_outlined,
                  size: 20,
                  color: colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Viewport sozlamalari',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        'Kamera, proyeksiya va render',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            const Divider(height: 1),
            const SizedBox(height: 10),

            // 1. Camera Projection (Perspective vs. Orthographic)
            Text(
              'Kamera proyeksiyasi',
              style: theme.textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.w600,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 6),
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<RenderSceneOrbitProjectionStyle>(
                segments: const [
                  ButtonSegment(
                    value: RenderSceneOrbitProjectionStyle.perspective,
                    label: Text('Perspektiv', style: TextStyle(fontSize: 12)),
                    icon: Icon(Icons.camera_alt_outlined, size: 16),
                  ),
                  ButtonSegment(
                    value: RenderSceneOrbitProjectionStyle.orthographic,
                    label: Text('Ortografik', style: TextStyle(fontSize: 12)),
                    icon: Icon(Icons.view_in_ar_outlined, size: 16),
                  ),
                ],
                selected: {orbitProjectionStyle},
                onSelectionChanged: (set) {
                  if (set.isNotEmpty) {
                    onOrbitProjectionStyleChanged(set.first);
                  }
                },
              ),
            ),
            const SizedBox(height: 12),

            // 2. Navigation Actions: Fit Scene & Human Eye Height
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: onFitCamera,
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    icon: const Icon(Icons.center_focus_strong_outlined, size: 16),
                    label: const Text('Markazlash', style: TextStyle(fontSize: 12)),
                  ),
                ),
                if (onHumanEyeHeight != null) ...[
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: onHumanEyeHeight,
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      icon: const Icon(Icons.person_pin_circle_outlined, size: 16),
                      label: const Text('Inson ko‘zi (1.65m)', style: TextStyle(fontSize: 11)),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 10),

            // 3. Section Box (3D Kesim)
            Container(
              decoration: BoxDecoration(
                color: hasSectionBox
                    ? colorScheme.primaryContainer.withValues(alpha: 0.3)
                    : colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: hasSectionBox
                      ? colorScheme.primary
                      : colorScheme.outlineVariant,
                ),
              ),
              child: Material(
                color: Colors.transparent,
                child: ListTile(
                  dense: true,
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 0),
                  leading: Icon(
                    Icons.crop_free,
                    color: hasSectionBox
                        ? colorScheme.primary
                        : colorScheme.onSurfaceVariant,
                    size: 20,
                  ),
                  title: const Text(
                    'Section Box (3D Kesim)',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    hasSectionBox
                        ? 'Faol — kesish chegaralari yoqilgan'
                        : 'O‘chirilgan — barcha model ko‘rinadi',
                    style: const TextStyle(fontSize: 11),
                  ),
                  trailing: TextButton(
                    onPressed: onSectionBox,
                    child: Text(
                      hasSectionBox ? 'Sozlash' : 'Yoqish',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: hasSectionBox ? colorScheme.primary : null,
                      ),
                    ),
                  ),
                  onTap: onSectionBox,
                ),
              ),
            ),
            const SizedBox(height: 12),

            // 4. Architectural Render Dialog Action
            SizedBox(
              width: double.infinity,
              height: 42,
              child: FilledButton.icon(
                onPressed: onOpenRender,
                style: FilledButton.styleFrom(
                  backgroundColor: colorScheme.primary,
                  foregroundColor: colorScheme.onPrimary,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                icon: const Icon(Icons.auto_awesome, size: 18),
                label: const Text(
                  'Render oynasi (Chizma / Gips)',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 4),
            Center(
              child: Text(
                'CAD chizma, gips va rangli uslublarda 2K/4K/8K rasm yaratish',
                style: theme.textTheme.bodySmall?.copyWith(
                  fontSize: 10.5,
                  color: colorScheme.onSurfaceVariant,
                ),
                textAlign: TextAlign.center,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
