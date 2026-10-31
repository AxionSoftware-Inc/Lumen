import 'package:flutter/material.dart';
import 'phasing_models.dart';
import 'phasing_controller.dart';

/// Top or bottom toolbar widget allowing quick switching of active
/// Construction Phase and Phase Filters.
class PhasingToolbar extends StatelessWidget {
  const PhasingToolbar({
    super.key,
    required this.controller,
  });

  final PhasingController controller;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final phases = controller.phases;
        final activePhase = controller.activePhase;
        final activeFilter = controller.activeFilter;

        return Card(
          elevation: 3,
          margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 6,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.history_toggle_off,
                        size: 20,
                        color: Theme.of(context).colorScheme.primary),
                    const SizedBox(width: 6),
                    const Text(
                      'BIM Phasing (4D):',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 12.5,
                      ),
                    ),
                  ],
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: Theme.of(context)
                        .colorScheme
                        .surfaceContainerHighest
                        .withOpacity(0.6),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: Theme.of(context)
                          .colorScheme
                          .outlineVariant
                          .withOpacity(0.5),
                    ),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      value: activePhase?.id,
                      isDense: true,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                      items: phases.map((phase) {
                        return DropdownMenuItem<String>(
                          value: phase.id,
                          child: Text(phase.name),
                        );
                      }).toList(),
                      onChanged: (val) {
                        if (val != null) {
                          controller.selectPhase(val);
                        }
                      },
                    ),
                  ),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: Theme.of(context)
                        .colorScheme
                        .surfaceContainerHighest
                        .withOpacity(0.6),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: Theme.of(context)
                          .colorScheme
                          .outlineVariant
                          .withOpacity(0.5),
                    ),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<PhaseFilterKind>(
                      value: activeFilter,
                      isDense: true,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                      items: PhaseFilterKind.values.map((filter) {
                        return DropdownMenuItem<PhaseFilterKind>(
                          value: filter,
                          child: Text(filter.labelUz),
                        );
                      }).toList(),
                      onChanged: (val) {
                        if (val != null) {
                          controller.setFilter(val);
                        }
                      },
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
