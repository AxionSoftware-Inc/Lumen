import 'package:flutter/material.dart';

import '../../../../core/presentation/design_system/arvela_tokens.dart';
import '../viewport/render_scene_viewport_types.dart';

/// Context-sensitive Inspector panel card shown when no BIM element is selected.
///
/// Refactored to Arvela Design System tokens:
/// - Crisp hairline borders and 4px/8px modular grid
/// - Compact camera projection, navigation actions, section box, and render launch
/// - Zero unnecessary marketing copy or visual clutter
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
    final isDark = theme.brightness == Brightness.dark;
    final borderColor = isDark ? ArvelaColors.borderDark : ArvelaColors.borderLight;

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
      decoration: BoxDecoration(
        color: isDark ? ArvelaColors.surfaceDarkContainer : ArvelaColors.surfaceLight,
        borderRadius: BorderRadius.circular(ArvelaRadius.sm),
        border: Border.all(color: borderColor),
      ),
      child: Padding(
        padding: const EdgeInsets.all(ArvelaSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            // Header Bar
            Row(
              children: [
                Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    color: isDark ? ArvelaColors.primaryHover : ArvelaColors.primaryContainer,
                    borderRadius: BorderRadius.circular(ArvelaRadius.xs),
                  ),
                  alignment: Alignment.center,
                  child: Icon(
                    Icons.videocam_outlined,
                    size: 15,
                    color: isDark ? ArvelaColors.accentDark : ArvelaColors.primary,
                  ),
                ),
                ArvelaSpacing.hGapSm,
                Text(
                  'Kamera & Viewport',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                  ),
                ),
                const Spacer(),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: (isDark ? ArvelaColors.slate800 : ArvelaColors.slate100),
                    borderRadius: BorderRadius.circular(ArvelaRadius.xs),
                  ),
                  child: Text(
                    orbitProjectionStyle == RenderSceneOrbitProjectionStyle.perspective
                        ? '3D Perspektiv'
                        : '3D Ortografik',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      color: isDark ? ArvelaColors.slate300 : ArvelaColors.slate600,
                    ),
                  ),
                ),
              ],
            ),
            ArvelaSpacing.vGapMd,

            // 1. Camera Projection Selector
            Text(
              'PROYEKSIYA',
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.5,
                color: isDark ? ArvelaColors.slate400 : ArvelaColors.slate500,
              ),
            ),
            ArvelaSpacing.vGapXs,
            SizedBox(
              height: 32,
              child: SegmentedButton<RenderSceneOrbitProjectionStyle>(
                style: SegmentedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  textStyle: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w500),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(ArvelaRadius.xs),
                  ),
                ),
                segments: const [
                  ButtonSegment(
                    value: RenderSceneOrbitProjectionStyle.perspective,
                    label: Text('Perspektiv'),
                    icon: Icon(Icons.camera_alt_outlined, size: 14),
                  ),
                  ButtonSegment(
                    value: RenderSceneOrbitProjectionStyle.orthographic,
                    label: Text('Ortografik'),
                    icon: Icon(Icons.view_in_ar_outlined, size: 14),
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
            ArvelaSpacing.vGapSm,

            // 2. Navigation Actions: Fit Camera & Eye-Level Height
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 32,
                    child: OutlinedButton.icon(
                      onPressed: onFitCamera,
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        side: BorderSide(color: borderColor),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(ArvelaRadius.xs),
                        ),
                      ),
                      icon: const Icon(Icons.center_focus_strong_outlined, size: 15),
                      label: const Text('Markazlash', style: TextStyle(fontSize: 11.5)),
                    ),
                  ),
                ),
                if (onHumanEyeHeight != null) ...[
                  ArvelaSpacing.hGapSm,
                  Expanded(
                    child: SizedBox(
                      height: 32,
                      child: OutlinedButton.icon(
                        onPressed: onHumanEyeHeight,
                        style: OutlinedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          side: BorderSide(color: borderColor),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(ArvelaRadius.xs),
                          ),
                        ),
                        icon: const Icon(Icons.person_pin_circle_outlined, size: 15),
                        label: const Text('Ko‘z (1.65m)', style: TextStyle(fontSize: 11.5)),
                      ),
                    ),
                  ),
                ],
              ],
            ),
            ArvelaSpacing.vGapMd,

            // 3. Section Box (3D Kesim)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: hasSectionBox
                    ? (isDark ? ArvelaColors.primaryHover.withValues(alpha: 0.3) : ArvelaColors.primaryContainer.withValues(alpha: 0.4))
                    : (isDark ? ArvelaColors.slate900 : ArvelaColors.slate50),
                borderRadius: BorderRadius.circular(ArvelaRadius.xs),
                border: Border.all(
                  color: hasSectionBox ? ArvelaColors.primary : borderColor,
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.crop_free,
                    size: 16,
                    color: hasSectionBox ? ArvelaColors.primary : (isDark ? ArvelaColors.slate400 : ArvelaColors.slate600),
                  ),
                  ArvelaSpacing.hGapSm,
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Section Box (3D Kesim)',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: hasSectionBox ? ArvelaColors.primary : null,
                          ),
                        ),
                        Text(
                          hasSectionBox ? 'Faol kesim' : 'O‘chirilgan',
                          style: TextStyle(
                            fontSize: 10,
                            color: isDark ? ArvelaColors.slate400 : ArvelaColors.slate500,
                          ),
                        ),
                      ],
                    ),
                  ),
                  SizedBox(
                    height: 28,
                    child: TextButton(
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      onPressed: onSectionBox,
                      child: Text(
                        hasSectionBox ? 'Sozlash' : 'Yoqish',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.bold,
                          color: hasSectionBox ? ArvelaColors.primary : null,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            ArvelaSpacing.vGapMd,

            // 4. Architectural Render Launch Button
            SizedBox(
              height: 34,
              child: FilledButton.icon(
                onPressed: onOpenRender,
                style: FilledButton.styleFrom(
                  backgroundColor: ArvelaColors.primary,
                  foregroundColor: ArvelaColors.white,
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(ArvelaRadius.xs),
                  ),
                ),
                icon: const Icon(Icons.auto_awesome, size: 15),
                label: const Text(
                  'Render oynasi (Chizma / Gips)',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
