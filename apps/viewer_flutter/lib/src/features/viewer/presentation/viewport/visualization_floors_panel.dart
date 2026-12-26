import 'package:flutter/material.dart';

import '../../domain/viewport_models.dart';
import 'visualization_style.dart';

class VisualizationFloorsPanel extends StatelessWidget {
  const VisualizationFloorsPanel({
    super.key,
    required this.floors,
    required this.onSelectFloor,
    required this.onExplodeChanged,
    required this.onExplodeChangeEnd,
    required this.onEnterFloor,
  });

  final FloorExplorerState floors;
  final ValueChanged<int?> onSelectFloor;
  final ValueChanged<double> onExplodeChanged;
  final ValueChanged<double> onExplodeChangeEnd;
  final VoidCallback onEnterFloor;

  @override
  Widget build(BuildContext context) {
    return ViewportPanel(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Qavatlar', style: ViewportStyle.title),
            const SizedBox(height: 10),
            if (floors.labels.isEmpty)
              const Text(
                'Bu modelda ajratilgan qavatlar yo‘q.',
                style: ViewportStyle.detail,
              )
            else ...[
              ViewportOptions(
                items: [
                  ('all', 'Hammasi'),
                  for (var i = 0; i < floors.labels.length; i++)
                    ('$i', floors.labels[i]),
                ],
                selected: floors.selectedFloor?.toString() ?? 'all',
                onSelected: (id) => onSelectFloor(int.tryParse(id)),
              ),
              const SizedBox(height: 10),
              ViewportSlider(
                label: 'Qavatlarni ajratish',
                display: '${(floors.explode * 100).round()}%',
                value: floors.explode,
                onChanged: onExplodeChanged,
                onChangeEnd: onExplodeChangeEnd,
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () =>
                    onExplodeChangeEnd(floors.explode >= 0.5 ? 0.0 : 1.0),
                icon: Icon(
                  floors.explode >= 0.5
                      ? Icons.layers_clear_outlined
                      : Icons.layers_outlined,
                  size: 16,
                ),
                label: Text(floors.explode >= 0.5
                    ? 'Qavatlarni yig‘ish'
                    : 'Exploded view (yoyish)'),
              ),
              if (floors.selectedFloor != null) ...[
                const SizedBox(height: 6),
                FilledButton.icon(
                  onPressed: onEnterFloor,
                  icon: const Icon(Icons.meeting_room_outlined, size: 16),
                  label: const Text('Ichkariga kirish (yurish)'),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}
