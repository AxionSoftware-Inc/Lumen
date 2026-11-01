import 'package:flutter/material.dart';

import 'architectural_render_mode.dart';
import 'architectural_style_controller.dart';

/// Clean, focused inspector card for configuring camera perspectives,
/// architectural render styles, edge outlining, and triggering high-quality renders.
class ArchitecturalRenderInspectorCard extends StatelessWidget {
  const ArchitecturalRenderInspectorCard({
    super.key,
    required this.controller,
    this.onOpenRenderDialog,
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

  /// Callback to open the full-screen architectural render modal dialog.
  final VoidCallback? onOpenRenderDialog;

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

        return Card(
          margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(
              color: colorScheme.primary.withValues(alpha: 0.35),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                // Header with View Title & Status
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: colorScheme.primaryContainer,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(
                        Icons.photo_camera_back_outlined,
                        size: 20,
                        color: colorScheme.onPrimaryContainer,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isCameraView
                                ? (activeViewLabel ?? 'Kamera')
                                : 'Arxitektura Renderi',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          Text(
                            isCameraView
                                ? 'Perspektiva ko‘rinishi'
                                : 'Arxitektura chizma sozlamalari',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (isCameraView && onReturnToStandard3D != null)
                      IconButton(
                        icon: const Icon(Icons.close, size: 18),
                        tooltip: 'Oddiy 3D ga qaytish',
                        onPressed: onReturnToStandard3D,
                      ),
                  ],
                ),

                const Divider(height: 20),

                // Primary RENDER NOW button
                SizedBox(
                  width: double.infinity,
                  height: 44,
                  child: FilledButton.icon(
                    onPressed: onOpenRenderDialog ?? onCaptureSnapshot,
                    style: FilledButton.styleFrom(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    icon: const Icon(Icons.auto_awesome, size: 20),
                    label: const Text(
                      'RENDER QILISH',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        letterSpacing: 0.8,
                        fontSize: 13,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),

                // Style Selector Chips
                Text(
                  'Chizma uslubi:',
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    _styleChip(
                      label: 'Chizma',
                      icon: Icons.draw_outlined,
                      selected: options.mode ==
                              ArchitecturalRenderMode.hiddenLine &&
                          options.clayTone != ClayTone.blueprintCyan,
                      onSelected: () {
                        controller.setMode(ArchitecturalRenderMode.hiddenLine);
                      },
                      colorScheme: colorScheme,
                    ),
                    _styleChip(
                      label: 'Clay',
                      icon: Icons.view_in_ar_outlined,
                      selected: options.mode == ArchitecturalRenderMode.clay &&
                          options.clayTone != ClayTone.blueprintCyan,
                      onSelected: () {
                        controller.setMode(ArchitecturalRenderMode.clay);
                      },
                      colorScheme: colorScheme,
                    ),
                    _styleChip(
                      label: 'Shaded',
                      icon: Icons.palette_outlined,
                      selected: options.mode ==
                          ArchitecturalRenderMode.shadedWithEdges,
                      onSelected: () {
                        controller.setMode(
                            ArchitecturalRenderMode.shadedWithEdges);
                      },
                      colorScheme: colorScheme,
                    ),
                    _styleChip(
                      label: 'Blueprint',
                      icon: Icons.architecture_outlined,
                      selected: options.clayTone == ClayTone.blueprintCyan,
                      onSelected: () {
                        controller.updateOptions(
                          options.copyWith(
                            mode: ArchitecturalRenderMode.hiddenLine,
                            clayTone: ClayTone.blueprintCyan,
                            paperColor: const Color(0xFF0C2146),
                            inkEdgeColor: const Color(0xFFE0F2FE),
                            showEdges: true,
                          ),
                        );
                      },
                      colorScheme: colorScheme,
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                // Edge Width slider
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('Chiziq qalinligi:',
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        )),
                    Text(
                      '${options.edgeWidth.toStringAsFixed(1)}px',
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontWeight: FontWeight.bold,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
                Slider(
                  value: options.edgeWidth,
                  min: 0.6,
                  max: 3.0,
                  divisions: 12,
                  onChanged: (val) => controller.setEdgeWidth(val),
                ),

                // Corner Shadow slider
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('Burchak soyasi:',
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        )),
                    Text(
                      '${(options.ambientOcclusionIntensity * 100).round()}%',
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontWeight: FontWeight.bold,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
                Slider(
                  value: options.ambientOcclusionIntensity,
                  min: 0.0,
                  max: 0.7,
                  divisions: 7,
                  onChanged: (val) =>
                      controller.setAmbientOcclusionIntensity(val),
                ),

                const Divider(height: 16),

                // Camera Position adjustments
                Text(
                  'Kamera holati:',
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    if (onApplyHumanEyeHeight != null && is3D)
                      ActionChip(
                        avatar: const Icon(Icons.accessibility_new, size: 16),
                        label: const Text('Inson ko‘zi (1.65m)',
                            style: TextStyle(fontSize: 11.5)),
                        tooltip: 'Kamerani 1.65m inson balandligiga tekislash',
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
                        avatar: const Icon(Icons.photo_camera_outlined, size: 16),
                        label: const Text('Snapshot saqlash',
                            style: TextStyle(fontSize: 11.5)),
                        tooltip: 'Kadrni rasm qilib saqlash',
                        onPressed: onCaptureSnapshot,
                      ),
                    if (isCameraView && onReturnToStandard3D != null)
                      ActionChip(
                        avatar: const Icon(Icons.view_in_ar, size: 16),
                        label: const Text('Asosiy 3D',
                            style: TextStyle(fontSize: 11.5)),
                        tooltip: 'Oddiy 3D ko‘rinishga qaytish',
                        onPressed: onReturnToStandard3D,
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

  Widget _styleChip({
    required String label,
    required IconData icon,
    required bool selected,
    required VoidCallback onSelected,
    required ColorScheme colorScheme,
  }) {
    return ChoiceChip(
      avatar: Icon(
        icon,
        size: 15,
        color: selected ? colorScheme.onPrimary : null,
      ),
      label: Text(label, style: const TextStyle(fontSize: 11.5)),
      selected: selected,
      selectedColor: colorScheme.primary,
      labelStyle: TextStyle(
        color: selected ? colorScheme.onPrimary : null,
        fontWeight: selected ? FontWeight.bold : FontWeight.normal,
      ),
      visualDensity: VisualDensity.compact,
      onSelected: (_) => onSelected(),
    );
  }
}
