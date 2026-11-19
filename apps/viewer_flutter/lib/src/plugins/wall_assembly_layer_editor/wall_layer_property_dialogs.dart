part of 'wall_layer_editor_dialog.dart';

extension _WallLayerPropertyDialogs on _WallLayerEditorDialogState {
  void _showPhysicalPropertiesDialog(
    BuildContext context,
    int index,
    WallLayerItem layer,
  ) {
    final phys = layer.physicalProperties;
    double density = phys.densityKgM3;
    double lambda = phys.thermalConductivityW_mK;
    double capacity = phys.specificHeatCapacityJ_kgK;
    String fireClass = phys.fireResistanceClass;

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDlgState) {
            final rVal = lambda > 0 ? layer.thicknessMeters / lambda : 0.0;
            final weight = density * layer.thicknessMeters;

            return AlertDialog(
              title: Row(
                children: [
                  const Icon(Icons.science, color: Colors.indigo, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Fizik xususiyatlar: ${layer.name}',
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              content: SizedBox(
                width: 440,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Colors.indigo.shade50,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          'Ushbu fizik parametrlar bino energosamaradorligi (U-Value) '
                          'hamda BIM smeta va massa tahlilida hisoblanadi.',
                          style: TextStyle(fontSize: 11, color: Colors.indigo.shade900),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          icon: const Icon(Icons.sync, size: 14),
                          label: const Text('Material kutubxonasidan tiklash (Re-sync)',
                              style: TextStyle(fontSize: 11)),
                          onPressed: () {
                            final mat = BimMaterialRegistry.instance.getMaterial(layer.materialId);
                            if (mat != null) {
                              setDlgState(() {
                                lambda = mat.thermalConductivityW_mK;
                                density = mat.densityKgM3;
                                fireClass = mat.fireResistanceClass;
                              });
                            }
                          },
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextFormField(
                        initialValue: lambda.toString(),
                        decoration: const InputDecoration(
                          labelText: 'Issiqlik o\'tkazuvchanlik koeffitsienti λ (W/m·K)',
                          helperText: 'Masalan: Gazobeton (0.12), Bazalt paxta (0.038), G\'isht (0.81)',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        keyboardType: TextInputType.number,
                        onChanged: (val) {
                          final v = double.tryParse(val);
                          if (v != null && v > 0) setDlgState(() => lambda = v);
                        },
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        initialValue: density.toStringAsFixed(0),
                        decoration: const InputDecoration(
                          labelText: 'Zichlik (kg/m³)',
                          helperText: 'Masalan: Minvata (120), Gazobeton D500 (500), G\'isht (1800)',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        keyboardType: TextInputType.number,
                        onChanged: (val) {
                          final v = double.tryParse(val);
                          if (v != null && v > 0) setDlgState(() => density = v);
                        },
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        initialValue: capacity.toStringAsFixed(0),
                        decoration: const InputDecoration(
                          labelText: 'Solishtirma issiqlik sig\'imi (J/kg·K)',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        keyboardType: TextInputType.number,
                        onChanged: (val) {
                          final v = double.tryParse(val);
                          if (v != null && v > 0) setDlgState(() => capacity = v);
                        },
                      ),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<String>(
                        value: ['EI 30', 'EI 60', 'REI 120', 'REI 180', 'A1 (Yonmaydi)'].contains(fireClass)
                            ? fireClass
                            : 'EI 60',
                        decoration: const InputDecoration(
                          labelText: 'Yong\'inga chidamlilik klassi',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        items: const [
                          DropdownMenuItem(value: 'EI 30', child: Text('EI 30 (30 daqiqa)')),
                          DropdownMenuItem(value: 'EI 60', child: Text('EI 60 (1 soat)')),
                          DropdownMenuItem(value: 'REI 120', child: Text('REI 120 (2 soat konstruktiv)')),
                          DropdownMenuItem(value: 'REI 180', child: Text('REI 180 (3 soat konstruktiv)')),
                          DropdownMenuItem(value: 'A1 (Yonmaydi)', child: Text('A1 (Yonmaydigan material)')),
                        ],
                        onChanged: (val) {
                          if (val != null) setDlgState(() => fireClass = val);
                        },
                      ),
                      const SizedBox(height: 14),
                      Container(
                        padding: const EdgeInsets.all(8),
                        color: Colors.grey.shade100,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Qatlam qarshiligi R: ${rVal.toStringAsFixed(3)} m²·K/W',
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                            ),
                            Text(
                              'Qatlam og\'irligi: ${weight.toStringAsFixed(1)} kg/m²',
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('Bekor qilish'),
                ),
                ElevatedButton(
                  onPressed: () {
                    widget.controller.updateLayer(
                      index,
                      physicalProperties: LayerPhysicalProperties(
                        densityKgM3: density,
                        thermalConductivityW_mK: lambda,
                        specificHeatCapacityJ_kgK: capacity,
                        fireResistanceClass: fireClass,
                      ),
                    );
                    Navigator.of(ctx).pop();
                  },
                  child: const Text('Saqlash'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _pickMaterialForLayer(
    BuildContext context,
    int index,
    WallLayerItem layer,
  ) async {
    final registry = BimMaterialRegistry.instance;
    final allMaterials = registry.getAllMaterials();
    final categories = registry.getAllCategories();

    await showDialog<void>(
      context: context,
      builder: (ctx) {
        String searchQuery = '';
        String selectedCategory = 'Barchasi';

        return StatefulBuilder(
          builder: (dialogCtx, setDlgState) {
            final filtered = allMaterials.where((m) {
              if (selectedCategory != 'Barchasi' && m.category != selectedCategory) {
                return false;
              }
              if (searchQuery.isNotEmpty) {
                final q = searchQuery.toLowerCase();
                final matchName = m.name.toLowerCase().contains(q);
                final matchCat = m.category.toLowerCase().contains(q);
                final matchTags = m.tags.any((t) => t.toLowerCase().contains(q));
                if (!matchName && !matchCat && !matchTags) return false;
              }
              return true;
            }).toList();

            final theme = Theme.of(ctx);
            final colors = theme.colorScheme;

            return Dialog(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: 620,
                  maxHeight: 640,
                ),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Header
                      Row(
                        children: [
                          Container(
                            width: 32,
                            height: 32,
                            decoration: BoxDecoration(
                              color: colors.primary,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            alignment: Alignment.center,
                            child: const Icon(Icons.texture, size: 18, color: Colors.white),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Material tanlash: Qatlam #${index + 1}',
                                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                                ),
                                Text(
                                  'Tanlangan material vizual rang, shtrix va fizik parametrlar (λ, zichlik, olovbardoshlik)ni bir zumda qatlamga o‘rnatadi.',
                                  style: TextStyle(fontSize: 10.5, color: colors.onSurfaceVariant),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.close, size: 20),
                            onPressed: () => Navigator.of(dialogCtx).pop(),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),

                      // Search bar
                      TextField(
                        style: const TextStyle(fontSize: 12),
                        decoration: InputDecoration(
                          hintText: 'Qidirish (g‘isht, minvata, gips, bo‘yoq, beton)...',
                          prefixIcon: const Icon(Icons.search, size: 18),
                          isDense: true,
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                          contentPadding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
                        ),
                        onChanged: (val) => setDlgState(() => searchQuery = val),
                      ),
                      const SizedBox(height: 8),

                      // Categories chip row
                      SizedBox(
                        height: 32,
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          children: categories.map((cat) {
                            final isSel = selectedCategory == cat;
                            return Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: ChoiceChip(
                                label: Text(cat, style: const TextStyle(fontSize: 11)),
                                selected: isSel,
                                visualDensity: VisualDensity.compact,
                                onSelected: (_) => setDlgState(() => selectedCategory = cat),
                              ),
                            );
                          }).toList(),
                        ),
                      ),
                      const SizedBox(height: 8),
                      const Divider(height: 1),

                      // Materials list
                      Expanded(
                        child: filtered.isEmpty
                            ? const Center(
                                child: Text('Mos keluvchi material topilmadi', style: TextStyle(fontSize: 12)),
                              )
                            : ListView.separated(
                                itemCount: filtered.length,
                                separatorBuilder: (_, __) => const Divider(height: 1),
                                itemBuilder: (context, i) {
                                  final mat = filtered[i];
                                  final isCurrent = mat.id == layer.materialId;

                                  return ListTile(
                                    dense: true,
                                    visualDensity: VisualDensity.compact,
                                    leading: Container(
                                      width: 24,
                                      height: 24,
                                      decoration: BoxDecoration(
                                        color: mat.color,
                                        borderRadius: BorderRadius.circular(4),
                                        border: Border.all(color: Colors.black26),
                                      ),
                                    ),
                                    title: Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            mat.name,
                                            style: TextStyle(
                                              fontWeight: isCurrent ? FontWeight.bold : FontWeight.w500,
                                              fontSize: 12.5,
                                            ),
                                          ),
                                        ),
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                          decoration: BoxDecoration(
                                            color: mat.disciplineBadgeColor.withValues(alpha: 0.15),
                                            borderRadius: BorderRadius.circular(4),
                                            border: Border.all(color: mat.disciplineBadgeColor.withValues(alpha: 0.4)),
                                          ),
                                          child: Text(
                                            mat.disciplineBadge,
                                            style: TextStyle(
                                              fontSize: 9.5,
                                              fontWeight: FontWeight.bold,
                                              color: mat.disciplineBadgeColor,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    subtitle: Padding(
                                      padding: const EdgeInsets.only(top: 2),
                                      child: Wrap(
                                        spacing: 8,
                                        children: [
                                          Text('λ: ${mat.thermalConductivityW_mK.toStringAsFixed(3)} W/m·K',
                                              style: TextStyle(fontSize: 10.5, color: colors.onSurfaceVariant)),
                                          Text('ρ: ${mat.densityKgM3.toStringAsFixed(0)} kg/m³',
                                              style: TextStyle(fontSize: 10.5, color: colors.onSurfaceVariant)),
                                          Text('Yong‘in: ${mat.fireResistanceClass}',
                                              style: TextStyle(fontSize: 10.5, color: colors.onSurfaceVariant)),
                                          if (mat.costPerUnit > 0)
                                            Text('${mat.costPerUnit.toStringAsFixed(0)} so‘m/${mat.unitType}',
                                                style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: colors.primary)),
                                        ],
                                      ),
                                    ),
                                    trailing: isCurrent
                                        ? const Icon(Icons.check_circle, color: Colors.green, size: 18)
                                        : const Icon(Icons.arrow_forward_ios, size: 12),
                                    onTap: () {
                                      widget.controller.assignMaterial(index, mat);
                                      Navigator.of(dialogCtx).pop();
                                    },
                                  );
                                },
                              ),
                      ),
                      const Divider(height: 1),
                      const SizedBox(height: 8),

                      // Footer with shortcut to full BimMaterialManagerDialog
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          OutlinedButton.icon(
                            icon: const Icon(Icons.tune, size: 15),
                            label: const Text('BIM Materiallar to‘liq muharriri', style: TextStyle(fontSize: 11.5)),
                            style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact),
                            onPressed: () async {
                              final picked = await BimMaterialManagerDialog.show(
                                context,
                                initialMaterialId: layer.materialId,
                              );
                              if (picked != null && mounted) {
                                widget.controller.assignMaterial(index, picked);
                                if (dialogCtx.mounted) {
                                  Navigator.of(dialogCtx).pop();
                                }
                              }
                            },
                          ),
                          TextButton(
                            onPressed: () => Navigator.of(dialogCtx).pop(),
                            child: const Text('Yopish', style: TextStyle(fontSize: 11.5)),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}
