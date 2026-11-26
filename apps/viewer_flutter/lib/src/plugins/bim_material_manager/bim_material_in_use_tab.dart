// ignore_for_file: invalid_use_of_protected_member

part of 'bim_material_manager_dialog.dart';

extension _BimMaterialManagerInUsePart on _BimMaterialManagerDialogState {
  // =========================================================================
  // TAB 3: Loyihadagi Materiallar (In-Use in Project)
  // =========================================================================
  Widget _buildProjectInUseTab(ThemeData theme) {
    final colors = theme.colorScheme;
    final allMaterials = _registry.getAllMaterials();

    final Set<int> inUseIds = {};
    if (widget.currentScene != null) {
      for (final obj in widget.currentScene!.objects) {
        final matIdStr = obj.metadata['material_id']?.toString();
        final id = matIdStr != null ? int.tryParse(matIdStr) : null;
        if (id != null) inUseIds.add(id);
      }
      for (final mat in widget.currentScene!.materials) {
        inUseIds.add(mat.id);
      }
    }

    final inUseMaterials = inUseIds.isNotEmpty
        ? allMaterials.where((m) => inUseIds.contains(m.id)).toList()
        : allMaterials.take(6).toList();

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: colors.primaryContainer.withValues(alpha: 0.3),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: colors.primary.withValues(alpha: 0.3)),
          ),
          child: Row(
            children: [
              Icon(Icons.info_outline, color: colors.primary, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Ushbu bo‘limda loyiha modelida ishlatilayotgan barcha materiallar ro‘yxati jamlangan (${inUseMaterials.length} ta material).',
                  style: TextStyle(fontSize: 12, color: colors.onSurface),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        ...inUseMaterials.map((mat) {
          final isSelected = mat.id == _selectedMaterial.id;
          return Container(
            margin: const EdgeInsets.only(bottom: 8),
            decoration: BoxDecoration(
              color: isSelected
                  ? colors.primaryContainer.withValues(alpha: 0.3)
                  : colors.surfaceContainerHighest.withValues(alpha: 0.25),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: isSelected ? colors.primary : colors.outlineVariant,
                width: isSelected ? 1.5 : 1.0,
              ),
            ),
            child: ListTile(
              dense: true,
              leading: SizedBox(
                width: 42,
                height: 42,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: BimMaterialPreviewWidget(material: mat, height: 42),
                ),
              ),
              title: Text(
                mat.name,
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5),
              ),
              subtitle: Text(
                '${mat.category} · Soha: ${mat.disciplineLabel} · Zichligi: ${mat.densityKgM3.round()} kg/m³',
                style: TextStyle(fontSize: 10.5, color: colors.onSurfaceVariant),
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  OutlinedButton.icon(
                    icon: const Icon(Icons.edit, size: 13),
                    label: const Text('Tahrirlash', style: TextStyle(fontSize: 11)),
                    style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact),
                    onPressed: () {
                      setState(() {
                        _selectedMaterial = mat;
                        _updateControllersFromSelected();
                        _mainTabController.animateTo(1);
                      });
                    },
                  ),
                  const SizedBox(width: 6),
                  FilledButton.tonal(
                    style: FilledButton.styleFrom(visualDensity: VisualDensity.compact),
                    onPressed: () {
                      setState(() {
                        _selectedMaterial = mat;
                        _updateControllersFromSelected();
                      });
                      _applyAndClose();
                    },
                    child: const Text('Qo‘llash', style: TextStyle(fontSize: 11)),
                  ),
                ],
              ),
            ),
          );
        }),
      ],
    );
  }
}
