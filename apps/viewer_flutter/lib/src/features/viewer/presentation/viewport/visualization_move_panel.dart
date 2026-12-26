import 'package:flutter/material.dart';

import '../../domain/viewport_models.dart';
import 'visualization_style.dart';

class VisualizationMovePanel extends StatelessWidget {
  const VisualizationMovePanel({
    super.key,
    required this.transform,
    required this.moveDragMode,
    required this.onToggleDragMode,
    required this.onUpdateTransform,
    required this.onSnapToGround,
    required this.onReset,
  });

  final ModelTransformState transform;
  final bool moveDragMode;
  final ValueChanged<bool> onToggleDragMode;
  final void Function({
    double? x,
    double? y,
    double? z,
    double? rotY,
    bool persist,
    bool force,
  }) onUpdateTransform;
  final VoidCallback onSnapToGround;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    String fmt(double v) => '${v >= 0 ? '+' : ''}${v.toStringAsFixed(1)} m';
    final rangeXZ = transform.rangeXZ;
    final rangeY = transform.rangeY;
    return ViewportPanel(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Modelni ko‘chirish', style: ViewportStyle.title),
            const SizedBox(height: 10),
            FilledButton.icon(
              style: moveDragMode
                  ? null
                  : FilledButton.styleFrom(
                      backgroundColor: ViewportStyle.surface,
                      foregroundColor: ViewportStyle.text,
                      side: const BorderSide(color: ViewportStyle.border),
                    ),
              onPressed: () => onToggleDragMode(!moveDragMode),
              icon: Icon(
                moveDragMode
                    ? Icons.pan_tool_rounded
                    : Icons.touch_app_outlined,
                size: 16,
              ),
              label: Text(
                moveDragMode
                    ? 'Surish rejimi faol (yopish)'
                    : 'Barmoq bilan surish',
              ),
            ),
            if (moveDragMode) ...[
              const SizedBox(height: 6),
              const Text(
                '1 barmoq — binoni yerda surish. 2 barmoq — yaqinlashtirish/pan.',
                style: ViewportStyle.detail,
              ),
            ],
            const SizedBox(height: 12),
            ViewportSlider(
              label: 'Chap / O‘ng (X)',
              display: fmt(transform.x),
              min: -rangeXZ,
              max: rangeXZ,
              value: transform.x.clamp(-rangeXZ, rangeXZ),
              onChanged: (v) => onUpdateTransform(x: v),
              onChangeEnd: (v) =>
                  onUpdateTransform(x: v, persist: true, force: true),
            ),
            ViewportSlider(
              label: 'Old / Orqa (Z)',
              display: fmt(transform.z),
              min: -rangeXZ,
              max: rangeXZ,
              value: transform.z.clamp(-rangeXZ, rangeXZ),
              onChanged: (v) => onUpdateTransform(z: v),
              onChangeEnd: (v) =>
                  onUpdateTransform(z: v, persist: true, force: true),
            ),
            ViewportSlider(
              label: 'Balandlik (Y)',
              display: fmt(transform.y),
              min: -rangeY,
              max: rangeY,
              value: transform.y.clamp(-rangeY, rangeY),
              onChanged: (v) => onUpdateTransform(y: v),
              onChangeEnd: (v) =>
                  onUpdateTransform(y: v, persist: true, force: true),
            ),
            ViewportSlider(
              label: 'Burish (Y o‘qi)',
              display: '${transform.rotY.round()}°',
              min: -180,
              max: 180,
              value: transform.rotY.clamp(-180, 180),
              onChanged: (v) => onUpdateTransform(rotY: v),
              onChangeEnd: (v) =>
                  onUpdateTransform(rotY: v, persist: true, force: true),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed:
                        transform.y.abs() > 0.01 ? onSnapToGround : null,
                    icon: const Icon(Icons.vertical_align_bottom_rounded,
                        size: 16),
                    label: const Text('Yerga'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: transform.hasChange ? onReset : null,
                    icon: const Icon(Icons.restart_alt_rounded, size: 16),
                    label: const Text('Qaytarish'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
