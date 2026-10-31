import 'package:flutter/material.dart';

import 'architectural_render_mode.dart';
import 'architectural_style_controller.dart';

/// Comprehensive inspector card for configuring camera perspectives,
/// architectural render styles, edge outlining, and ambient shadows.
///
/// Designed to sit seamlessly inside the BIM Inspector side-panel.
class ArchitecturalRenderInspectorCard extends StatelessWidget {
  const ArchitecturalRenderInspectorCard({
    super.key,
    required this.controller,
    this.onApplyHumanEyeHeight,
    this.onFocusModel,
    this.onCaptureSnapshot,
    this.onCreateCameraView,
    this.onReturnToStandard3D,
    this.activeViewLabel,
    this.isCameraView = false,
    this.is3D = true,
  });

  final ArchitecturalStyleController controller;

  /// Callback to align the 3D camera to natural human eye level (~1.65m).
  final VoidCallback? onApplyHumanEyeHeight;

  /// Callback to center/focus the camera onto the model.
  final VoidCallback? onFocusModel;

  /// Callback to save or export the current rendered viewport snapshot.
  final VoidCallback? onCaptureSnapshot;

  /// Callback to create a new Camera 3D View from current location.
  final VoidCallback? onCreateCameraView;

  /// Callback to return to default/standard 3D view.
  final VoidCallback? onReturnToStandard3D;

  /// Label of the current view (e.g. "{3D}" or "Kamera 1").
  final String? activeViewLabel;

  /// Whether current active view is a user-created camera view.
  final bool isCameraView;

  /// Whether the current active view is in 3D projection.
  final bool is3D;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final options = controller.options;
        final isEnabled = controller.isEnabled;

        return Card(
          margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(
              color: isEnabled
                  ? colorScheme.primary.withValues(alpha: 0.35)
                  : colorScheme.outlineVariant,
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                // Header with master switch
                Row(
                  children: [
                    Icon(
                      Icons.auto_awesome,
                      size: 20,
                      color: isEnabled
                          ? colorScheme.primary
                          : colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Arxitektura Renderi',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            isEnabled
                                ? options.mode.label
                                : 'Stil o‘chiq (Standart ko‘rinish)',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Switch(
                      value: isEnabled,
                      onChanged: (val) => controller.setEnabled(val),
                    ),
                  ],
                ),

                if (isEnabled) ...[
                  const Divider(height: 20),

                  // Mode Selector Segmented Buttons
                  Text(
                    'Render uslubi:',
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<ArchitecturalRenderMode>(
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment(
                          value: ArchitecturalRenderMode.clay,
                          icon: Icon(Icons.architecture_outlined, size: 15),
                          label: Text('Clay', style: TextStyle(fontSize: 11.5)),
                        ),
                        ButtonSegment(
                          value: ArchitecturalRenderMode.hiddenLine,
                          icon: Icon(Icons.draw_outlined, size: 15),
                          label: Text('Chizma', style: TextStyle(fontSize: 11.5)),
                        ),
                        ButtonSegment(
                          value: ArchitecturalRenderMode.shadedWithEdges,
                          icon: Icon(Icons.palette_outlined, size: 15),
                          label: Text('Shaded', style: TextStyle(fontSize: 11.5)),
                        ),
                      ],
                      selected: {options.mode},
                      onSelectionChanged: (newSelection) {
                        controller.setMode(newSelection.first);
                      },
                      style: const ButtonStyle(
                        visualDensity: VisualDensity.compact,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        padding: WidgetStatePropertyAll(
                          EdgeInsets.symmetric(horizontal: 4),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Clay Tone Palette (if Clay mode)
                  if (options.mode == ArchitecturalRenderMode.clay) ...[
                    Text(
                      'Gips / Loy toni:',
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: ClayTone.values.map((tone) {
                          final isSel = options.clayTone == tone;
                          return Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: ChoiceChip(
                              label: Text(
                                tone.label.split(' (').first,
                                style: const TextStyle(fontSize: 11),
                              ),
                              selected: isSel,
                              visualDensity: VisualDensity.compact,
                              onSelected: (_) => controller.setClayTone(tone),
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],

                  // Edges & Outlines
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Qirralar (Feature Edges)',
                        style: theme.textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Transform.scale(
                        scale: 0.8,
                        child: Switch(
                          value: options.showEdges,
                          onChanged: (v) => controller.setShowEdges(v),
                        ),
                      ),
                    ],
                  ),
                  if (options.showEdges) ...[
                    Row(
                      children: [
                        Text('Qalinlik:', style: theme.textTheme.bodySmall),
                        Expanded(
                          child: Slider(
                            value: options.edgeWidth,
                            min: 0.5,
                            max: 3.0,
                            divisions: 10,
                            label: '${options.edgeWidth.toStringAsFixed(1)}px',
                            onChanged: (val) => controller.setEdgeWidth(val),
                          ),
                        ),
                        Text(
                          '${options.edgeWidth.toStringAsFixed(1)}px',
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontFamily: 'monospace',
                          ),
                        ),
                      ],
                    ),
                  ],

                  // Ambient Occlusion / Corner Depth
                  Row(
                    children: [
                      Text('Burchak soyasi:', style: theme.textTheme.bodySmall),
                      Expanded(
                        child: Slider(
                          value: options.ambientOcclusionIntensity,
                          min: 0.0,
                          max: 0.8,
                          divisions: 8,
                          label:
                              '${(options.ambientOcclusionIntensity * 100).round()}%',
                          onChanged: (v) =>
                              controller.setAmbientOcclusionIntensity(v),
                        ),
                      ),
                      Text(
                        '${(options.ambientOcclusionIntensity * 100).round()}%',
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontFamily: 'monospace',
                        ),
                      ),
                    ],
                  ),
                ],

                // Camera & Snapshot section
                const Divider(height: 20),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Kamera va Kadr',
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    if (isCameraView)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: colorScheme.primaryContainer,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          activeViewLabel ?? 'Kamera View',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.bold,
                            color: colorScheme.onPrimaryContainer,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 8),

                // Camera status notice
                if (isCameraView) ...[
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: colorScheme.surfaceContainerHighest
                          .withValues(alpha: 0.5),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: colorScheme.outlineVariant.withValues(alpha: 0.6),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.photo_camera,
                            size: 16, color: colorScheme.primary),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Siz ushbu kamera ichidasiz. Orbit yoki zoom qilsangiz kamera o‘rni avtomatik yangilanadi.',
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontSize: 11,
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                ],

                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    if (onCreateCameraView != null && is3D)
                      FilledButton.tonalIcon(
                        onPressed: onCreateCameraView,
                        icon: const Icon(Icons.add_a_photo_outlined, size: 16),
                        label: const Text('+ Kamera 3D View',
                            style: TextStyle(fontSize: 11.5)),
                        style: FilledButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 6),
                        ),
                      ),
                    if (isCameraView && onReturnToStandard3D != null)
                      ActionChip(
                        avatar: const Icon(Icons.view_in_ar, size: 16),
                        label: const Text('Asosiy 3D ga qaytish',
                            style: TextStyle(fontSize: 11.5)),
                        tooltip: 'Standart erkin 3D ko‘rinishiga o‘tish',
                        onPressed: onReturnToStandard3D,
                      ),
                    if (onApplyHumanEyeHeight != null && is3D)
                      ActionChip(
                        avatar: const Icon(Icons.accessibility_new, size: 16),
                        label: const Text('Inson ko‘zi (1.65m)',
                            style: TextStyle(fontSize: 11.5)),
                        tooltip:
                            'Kamerani inson balandligiga to‘g‘rilash (Perspektiva)',
                        onPressed: onApplyHumanEyeHeight,
                      ),
                    if (onFocusModel != null)
                      ActionChip(
                        avatar: const Icon(Icons.center_focus_strong_outlined,
                            size: 16),
                        label: const Text('Markazga qaratish',
                            style: TextStyle(fontSize: 11.5)),
                        tooltip: 'Modelni kadr markaziga joylashtirish',
                        onPressed: onFocusModel,
                      ),
                    if (onCaptureSnapshot != null)
                      ActionChip(
                        avatar: const Icon(Icons.save_alt_outlined, size: 16),
                        label: const Text('Snapshot saqlash',
                            style: TextStyle(fontSize: 11.5)),
                        tooltip: 'Joriy kadrni rasm qilib saqlash',
                        onPressed: onCaptureSnapshot,
                      ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
