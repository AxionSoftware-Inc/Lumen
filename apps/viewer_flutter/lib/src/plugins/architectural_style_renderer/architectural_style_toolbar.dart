import 'package:flutter/material.dart';

import 'architectural_render_mode.dart';
import 'architectural_style_controller.dart';

/// Floating, tablet-friendly control toolbar for switching architectural styles.
///
/// Designed to sit comfortably on top of the viewport canvas.
class ArchitecturalStyleToolbar extends StatelessWidget {
  const ArchitecturalStyleToolbar({
    super.key,
    required this.controller,
    this.alignment = Alignment.topRight,
    this.padding = const EdgeInsets.all(16.0),
  });

  final ArchitecturalStyleController controller;
  final Alignment alignment;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final options = controller.options;
        final isEnabled = controller.isEnabled;

        return Align(
          alignment: alignment,
          child: Padding(
            padding: padding,
            child: Material(
              color: Colors.transparent,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                decoration: BoxDecoration(
                  color: Theme.of(context)
                      .colorScheme
                      .surface
                      .withValues(alpha: 0.90),
                  borderRadius: BorderRadius.circular(28),
                  border: Border.all(
                    color: Theme.of(context)
                        .colorScheme
                        .outlineVariant
                        .withValues(alpha: 0.5),
                  ),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x1A000000),
                      blurRadius: 12,
                      offset: Offset(0, 4),
                    ),
                  ],
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Power / bypass toggle
                    IconButton(
                      icon: Icon(
                        isEnabled
                            ? Icons.auto_awesome
                            : Icons.auto_awesome_outlined,
                        color: isEnabled
                            ? Theme.of(context).colorScheme.primary
                            : Theme.of(context).colorScheme.onSurfaceVariant,
                        size: 20,
                      ),
                      tooltip: isEnabled
                          ? 'Arxitektura stilini o‘chirish'
                          : 'Arxitektura stilini yoqish',
                      onPressed: () => controller.setEnabled(!isEnabled),
                    ),
                    const SizedBox(
                      height: 20,
                      child: VerticalDivider(width: 12, thickness: 1),
                    ),
                    if (isEnabled) ...[
                      // Mode buttons
                      _ModeSegmentButton(
                        label: 'Clay',
                        icon: Icons.architecture_outlined,
                        isSelected:
                            options.mode == ArchitecturalRenderMode.clay,
                        onTap: () =>
                            controller.setMode(ArchitecturalRenderMode.clay),
                      ),
                      const SizedBox(width: 4),
                      _ModeSegmentButton(
                        label: 'Chizma',
                        icon: Icons.draw_outlined,
                        isSelected:
                            options.mode == ArchitecturalRenderMode.hiddenLine,
                        onTap: () => controller
                            .setMode(ArchitecturalRenderMode.hiddenLine),
                      ),
                      const SizedBox(width: 4),
                      _ModeSegmentButton(
                        label: 'Shaded',
                        icon: Icons.palette_outlined,
                        isSelected: options.mode ==
                            ArchitecturalRenderMode.shadedWithEdges,
                        onTap: () => controller
                            .setMode(ArchitecturalRenderMode.shadedWithEdges),
                      ),
                      const SizedBox(
                        height: 20,
                        child: VerticalDivider(width: 12, thickness: 1),
                      ),
                      // Settings popover menu
                      IconButton(
                        icon: const Icon(Icons.tune_outlined, size: 20),
                        tooltip: 'Stil sozlamalari',
                        onPressed: () => _showSettingsSheet(context),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  void _showSettingsSheet(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _StyleSettingsModal(controller: controller),
    );
  }
}

class _ModeSegmentButton extends StatelessWidget {
  const _ModeSegmentButton({
    required this.label,
    required this.icon,
    required this.isSelected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final activeBg = theme.colorScheme.primaryContainer;
    final activeFg = theme.colorScheme.onPrimaryContainer;
    final inactiveFg = theme.colorScheme.onSurface;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: isSelected ? activeBg : Colors.transparent,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 16,
              color: isSelected ? activeFg : inactiveFg,
            ),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                color: isSelected ? activeFg : inactiveFg,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StyleSettingsModal extends StatelessWidget {
  const _StyleSettingsModal({required this.controller});

  final ArchitecturalStyleController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final options = controller.options;

        return Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: theme.colorScheme.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: theme.colorScheme.outlineVariant,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Icon(options.mode.icon, color: theme.colorScheme.primary),
                    const SizedBox(width: 8),
                    Text(
                      options.mode.label,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                // Clay Tone selector (when Clay mode is active)
                if (options.mode == ArchitecturalRenderMode.clay) ...[
                  const Text(
                    'Gips / Loy toni (Clay Tone):',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: ClayTone.values.map((tone) {
                      final isSel = options.clayTone == tone;
                      return ChoiceChip(
                        label: Text(tone.label),
                        selected: isSel,
                        onSelected: (_) => controller.setClayTone(tone),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 16),
                ],

                // Edge toggle & width
                SwitchListTile(
                  title: const Text('Qirra chiziqlari (Feature Edges)'),
                  subtitle: const Text('Arxitektura detallari va konturlari'),
                  value: options.showEdges,
                  contentPadding: EdgeInsets.zero,
                  onChanged: (val) => controller.setShowEdges(val),
                ),

                if (options.showEdges) ...[
                  Row(
                    children: [
                      const Text('Chiziq qalinligi:'),
                      Expanded(
                        child: Slider(
                          value: options.edgeWidth,
                          min: 0.5,
                          max: 3.0,
                          divisions: 10,
                          label: '${options.edgeWidth.toStringAsFixed(1)} px',
                          onChanged: (val) => controller.setEdgeWidth(val),
                        ),
                      ),
                    ],
                  ),
                ],

                // Ambient occlusion / contact shadows
                Row(
                  children: [
                    const Text('Burchak soyalari (Ambient Depth):'),
                    Expanded(
                      child: Slider(
                        value: options.ambientOcclusionIntensity,
                        min: 0.0,
                        max: 0.8,
                        divisions: 8,
                        label:
                            '${(options.ambientOcclusionIntensity * 100).round()}%',
                        onChanged: (val) =>
                            controller.setAmbientOcclusionIntensity(val),
                      ),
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
