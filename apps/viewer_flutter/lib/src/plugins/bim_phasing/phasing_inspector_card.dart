import 'package:flutter/material.dart';
import 'phasing_models.dart';
import 'phasing_graphic_overrides.dart';
import 'phasing_controller.dart';

/// Inspector properties card allowing user to inspect and change
/// the construction phase and demolition status of a selected BIM element.
class PhasingInspectorCard extends StatelessWidget {
  const PhasingInspectorCard({
    super.key,
    required this.controller,
    required this.selectedElementId,
  });

  final PhasingController controller;
  final String selectedElementId;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final record = controller.registry.getRecord(selectedElementId);
        final phases = controller.phases;
        final appearance = controller.evaluateElement(selectedElementId);

        final createdPhaseId =
            record?.createdPhaseId ?? 'phase_new_construction';
        final demolishedPhaseId = record?.demolishedPhaseId;

        return Card(
          elevation: 1,
          margin: const EdgeInsets.symmetric(vertical: 6),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(
              color: Theme.of(context).colorScheme.outlineVariant.withOpacity(0.5),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.history_toggle_off,
                      size: 18,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'Qurilish Bosqichi (Phasing)',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                        ),
                      ),
                    ),
                    _buildStatusBadge(appearance),
                  ],
                ),
                const SizedBox(height: 12),
                _buildPhaseDropdown(
                  context: context,
                  label: 'Yaratilgan faza (Created):',
                  value: createdPhaseId,
                  phases: phases,
                  onChanged: (newPhaseId) {
                    if (newPhaseId != null) {
                      controller.assignElementPhase(
                        elementId: selectedElementId,
                        createdPhaseId: newPhaseId,
                        demolishedPhaseId: demolishedPhaseId,
                      );
                    }
                  },
                ),
                const SizedBox(height: 10),
                _buildDemolishedDropdown(
                  context: context,
                  label: 'Buziladigan faza (Demolished):',
                  value: demolishedPhaseId,
                  phases: phases,
                  onChanged: (newDemolishedPhaseId) {
                    controller.assignElementPhase(
                      elementId: selectedElementId,
                      createdPhaseId: createdPhaseId,
                      demolishedPhaseId: newDemolishedPhaseId,
                    );
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildStatusBadge(PhasingAppearance appearance) {
    Color bg;
    Color fg;
    switch (appearance.status) {
      case ElementPhaseStatus.existing:
        bg = Colors.grey.shade200;
        fg = Colors.grey.shade800;
        break;
      case ElementPhaseStatus.demolished:
        bg = Colors.red.shade100;
        fg = Colors.red.shade900;
        break;
      case ElementPhaseStatus.newConstruction:
        bg = Colors.blue.shade100;
        fg = Colors.blue.shade900;
        break;
      case ElementPhaseStatus.temporary:
        bg = Colors.amber.shade100;
        fg = Colors.amber.shade900;
        break;
      case ElementPhaseStatus.future:
        bg = Colors.purple.shade100;
        fg = Colors.purple.shade900;
        break;
      case ElementPhaseStatus.historical:
        bg = Colors.blueGrey.shade100;
        fg = Colors.blueGrey.shade900;
        break;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        appearance.statusLabel,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.bold,
          color: fg,
        ),
      ),
    );
  }

  Widget _buildPhaseDropdown({
    required BuildContext context,
    required String label,
    required String value,
    required List<ConstructionPhase> phases,
    required ValueChanged<String?> onChanged,
  }) {
    final validValue = phases.any((p) => p.id == value)
        ? value
        : (phases.isNotEmpty ? phases.first.id : null);

    return Row(
      children: [
        SizedBox(
          width: 130,
          child: Text(
            label,
            style: const TextStyle(fontSize: 11.5, color: Colors.grey),
          ),
        ),
        Expanded(
          child: DropdownButtonFormField<String>(
            value: validValue,
            isDense: true,
            isExpanded: true,
            decoration: const InputDecoration(
              contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              border: OutlineInputBorder(),
            ),
            items: phases.map((p) {
              return DropdownMenuItem<String>(
                value: p.id,
                child: Text(
                  p.name,
                  style: const TextStyle(fontSize: 12),
                  overflow: TextOverflow.ellipsis,
                ),
              );
            }).toList(),
            onChanged: onChanged,
          ),
        ),
      ],
    );
  }

  Widget _buildDemolishedDropdown({
    required BuildContext context,
    required String label,
    required String? value,
    required List<ConstructionPhase> phases,
    required ValueChanged<String?> onChanged,
  }) {
    return Row(
      children: [
        SizedBox(
          width: 130,
          child: Text(
            label,
            style: const TextStyle(fontSize: 11.5, color: Colors.grey),
          ),
        ),
        Expanded(
          child: DropdownButtonFormField<String?>(
            value: phases.any((p) => p.id == value) ? value : null,
            isDense: true,
            isExpanded: true,
            decoration: const InputDecoration(
              contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              border: OutlineInputBorder(),
            ),
            items: [
              const DropdownMenuItem<String?>(
                value: null,
                child: Text(
                  'Buzilmaydi (None)',
                  style: TextStyle(fontSize: 12, color: Colors.grey),
                ),
              ),
              ...phases.map((p) {
                return DropdownMenuItem<String?>(
                  value: p.id,
                  child: Text(
                    p.name,
                    style: const TextStyle(fontSize: 12),
                    overflow: TextOverflow.ellipsis,
                  ),
                );
              }),
            ],
            onChanged: onChanged,
          ),
        ),
      ],
    );
  }
}
