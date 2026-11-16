import 'package:flutter/material.dart';
import '../../core/domain/assemblies/wall_type_catalog.dart';
import 'wall_layer_models.dart';
import 'wall_layer_controller.dart';
import 'wall_layer_cross_section_painter.dart';
import '../bim_material_manager/bim_material_manager_plugin.dart';

/// Professional BIM dialog for configuring compound wall layers, materials,
/// and core assembly structures without monolithic coupling.
class WallLayerEditorDialog extends StatefulWidget {
  const WallLayerEditorDialog({
    super.key,
    required this.controller,
    required this.onApply,
    this.availableMaterials = const [],
  });

  final WallLayerController controller;
  final ValueChanged<WallTypeDefinition> onApply;
  final List<dynamic> availableMaterials;

  static Future<WallTypeDefinition?> show({
    required BuildContext context,
    required WallLayerController controller,
    List<dynamic> availableMaterials = const [],
  }) {
    return showDialog<WallTypeDefinition>(
      context: context,
      builder: (ctx) {
        return WallLayerEditorDialog(
          controller: controller,
          availableMaterials: availableMaterials,
          onApply: (definition) {
            Navigator.of(ctx).pop(definition);
          },
        );
      },
    );
  }

  @override
  State<WallLayerEditorDialog> createState() => _WallLayerEditorDialogState();
}

class _WallLayerEditorDialogState extends State<WallLayerEditorDialog> {
  late final TextEditingController _nameCtrl;
  int? _selectedLayerIndex;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.controller.name);
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.controller,
      builder: (context, _) {
        final layers = widget.controller.layers;

        return Dialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: 780,
              maxHeight: 680,
            ),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildHeader(context),
                  const SizedBox(height: 10),
                  _buildNameAndCategoryRow(),
                  const SizedBox(height: 10),
                  _buildCrossSectionPreview(),
                  const SizedBox(height: 8),
                  _buildBimEngineeringMetricsRow(),
                  const SizedBox(height: 8),
                  _buildLayersTableHeader(),
                  const Divider(height: 1),
                  Flexible(
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: layers.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (context, index) {
                        return _buildLayerRow(index, layers[index]);
                      },
                    ),
                  ),
                  const Divider(height: 1),
                  const SizedBox(height: 12),
                  _buildFooter(context),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildHeader(BuildContext context) {
    return Row(
      children: [
        Icon(Icons.layers_outlined,
            color: Theme.of(context).colorScheme.primary, size: 24),
        const SizedBox(width: 8),
        const Expanded(
          child: Text(
            'Devor Qatlamlari Muharriri (Compound Wall Assembly)',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
          ),
        ),
        ActionChip(
          avatar: const Icon(Icons.palette_outlined, size: 16),
          label: const Text('Materiallar'),
          onPressed: () => BimMaterialManagerDialog.show(context),
        ),
        const SizedBox(width: 6),
        PopupMenuButton<String>(
          tooltip: 'Standart shablonlar',
          child: const Chip(
            avatar: Icon(Icons.auto_awesome, size: 16),
            label: Text('Shablonlar'),
          ),
          onSelected: (val) {
            if (val == '5layer') {
              widget.controller.loadTemplate(
                StandardWallAssemblyTemplates.fiveLayerCompositeWall(),
                templateName: '5 qatlamli kompozit devor (385 mm)',
              );
              _nameCtrl.text = widget.controller.name;
            } else if (val == 'brick') {
              widget.controller.loadTemplate(
                StandardWallAssemblyTemplates.brickInsulated(),
                templateName: 'G\'ishtli izolyatsiyalangan devor (390 mm)',
              );
              _nameCtrl.text = widget.controller.name;
            } else if (val == 'aerated') {
              widget.controller.loadTemplate(
                StandardWallAssemblyTemplates.aeratedConcrete(),
                templateName: 'Gazobetonli energiya tejamkor devor (385 mm)',
              );
              _nameCtrl.text = widget.controller.name;
            } else if (val == 'drywall') {
              widget.controller.loadTemplate(
                StandardWallAssemblyTemplates.drywallPartition(),
                templateName: 'Gipsokartonli ichki to\'siq (100 mm)',
              );
              _nameCtrl.text = widget.controller.name;
            }
          },
          itemBuilder: (ctx) => [
            const PopupMenuItem(
              value: '5layer',
              child: Text('5 qatlam: G‘isht + Minvata + Gips + Bo‘yoq (385 mm)'),
            ),
            const PopupMenuItem(
              value: 'brick',
              child: Text('Pishiq g\'isht + Izolyatsiya (390 mm)'),
            ),
            const PopupMenuItem(
              value: 'aerated',
              child: Text('Gazobeton D500 + Izolyatsiya (385 mm)'),
            ),
            const PopupMenuItem(
              value: 'drywall',
              child: Text('Gipsokarton to\'siq devor (100 mm)'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildNameAndCategoryRow() {
    return Row(
      children: [
        Expanded(
          flex: 3,
          child: TextField(
            controller: _nameCtrl,
            decoration: const InputDecoration(
              labelText: 'Devor turi nomi',
              isDense: true,
              border: OutlineInputBorder(),
            ),
            onChanged: (val) => widget.controller.name = val,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          flex: 2,
          child: DropdownButtonFormField<WallTypeCategory>(
            value: widget.controller.category,
            isDense: true,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Kategoriya',
              border: OutlineInputBorder(),
            ),
            items: const [
              DropdownMenuItem(
                value: WallTypeCategory.exterior,
                child: Text('Tashqi devor (Exterior)'),
              ),
              DropdownMenuItem(
                value: WallTypeCategory.interior,
                child: Text('Ichki devor (Interior)'),
              ),
              DropdownMenuItem(
                value: WallTypeCategory.generic,
                child: Text('Umumiy (Generic)'),
              ),
            ],
            onChanged: (cat) {
              if (cat != null) widget.controller.category = cat;
            },
          ),
        ),
      ],
    );
  }

  Widget _buildCrossSectionPreview() {
    return Container(
      height: 120,
      decoration: BoxDecoration(
        color: Colors.grey.shade50,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.grey.shade300),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: CustomPaint(
          size: const Size(double.infinity, 120),
          painter: WallLayerCrossSectionPainter(
            controller: widget.controller,
            selectedLayerIndex: _selectedLayerIndex,
          ),
        ),
      ),
    );
  }

  Widget _buildBimEngineeringMetricsRow() {
    final rVal = widget.controller.totalRValue;
    final uVal = widget.controller.uValue;
    final mass = widget.controller.totalMassPerM2;
    final fire = widget.controller.fireResistanceSummary;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.blueGrey.shade50,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: Colors.blueGrey.shade100),
      ),
      child: Wrap(
        alignment: WrapAlignment.spaceAround,
        runSpacing: 4,
        spacing: 8,
        children: [
          _metricBadge(
            'Qarshilik (R)',
            '${rVal.toStringAsFixed(2)} m²·K/W',
            Icons.thermostat_outlined,
          ),
          _metricBadge(
            'O\'tkazuvchanlik (U)',
            '${uVal.toStringAsFixed(2)} W/m²·K',
            Icons.speed_outlined,
          ),
          _metricBadge(
            'Og\'irlik',
            '${mass.toStringAsFixed(1)} kg/m²',
            Icons.fitness_center_outlined,
          ),
          _metricBadge(
            'Olovbardoshlik',
            fire,
            Icons.local_fire_department_outlined,
          ),
        ],
      ),
    );
  }

  Widget _metricBadge(String label, String value, IconData icon) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: Colors.blueGrey.shade700),
        const SizedBox(width: 4),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(label, style: TextStyle(fontSize: 9, color: Colors.blueGrey.shade600)),
            Text(value, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
          ],
        ),
      ],
    );
  }

  Widget _buildLayersTableHeader() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      color: Colors.grey.shade100,
      child: const Row(
        children: [
          SizedBox(width: 32, child: Text('No.', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11))),
          Expanded(flex: 3, child: Text('Material va qatlam', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11))),
          Expanded(flex: 2, child: Text('Vazifasi', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11))),
          SizedBox(width: 80, child: Text('Qalinlik (mm)', textAlign: TextAlign.right, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11))),
          SizedBox(width: 44, child: Text('Core', textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11))),
          SizedBox(width: 32, child: Text('Fizika', textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11))),
          SizedBox(width: 140, child: Text('Tartib', textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11))),
        ],
      ),
    );
  }

  Widget _buildLayerRow(int index, WallLayerItem layer) {
    final isSelected = (_selectedLayerIndex == index);

    return InkWell(
      onTap: () => setState(() => _selectedLayerIndex = index),
      child: Container(
        color: isSelected ? Colors.blue.shade50 : null,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Row(
          children: [
            SizedBox(
              width: 32,
              child: Text('${index + 1}',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
            ),
            Expanded(
              flex: 3,
              child: Tooltip(
                message: 'Materialni kutubxonadan tanlash: ${layer.materialName}',
                child: InkWell(
                  borderRadius: BorderRadius.circular(6),
                  onTap: () => _pickMaterialForLayer(context, index, layer),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: isSelected ? Colors.blue.shade400 : Colors.grey.shade300,
                      ),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 14,
                          height: 14,
                          margin: const EdgeInsets.only(right: 6),
                          decoration: BoxDecoration(
                            color: layer.color,
                            border: Border.all(color: Colors.black26),
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                        Expanded(
                          child: Text(
                            layer.materialName.isNotEmpty ? layer.materialName : layer.name,
                            style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 2),
                        const Icon(Icons.arrow_drop_down, size: 16, color: Colors.blueGrey),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
              flex: 2,
              child: DropdownButtonHideUnderline(
                child: DropdownButton<AssemblyLayerFunction>(
                  value: layer.function,
                  isDense: true,
                  isExpanded: true,
                  style: const TextStyle(fontSize: 11.5, color: Colors.black87),
                  items: AssemblyLayerFunction.values.map((f) {
                    return DropdownMenuItem(value: f, child: Text(f.label));
                  }).toList(),
                  onChanged: (newFunc) {
                    if (newFunc != null) {
                      widget.controller.updateLayer(
                        index,
                        function: newFunc,
                        structural: newFunc == AssemblyLayerFunction.core,
                      );
                    }
                  },
                ),
              ),
            ),
            SizedBox(
              width: 80,
              child: TextFormField(
                initialValue: layer.thicknessMm.toStringAsFixed(0),
                textAlign: TextAlign.right,
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                decoration: const InputDecoration(
                  isDense: true,
                  contentPadding: EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                  border: OutlineInputBorder(),
                ),
                keyboardType: TextInputType.number,
                onChanged: (val) {
                  final parsedMm = double.tryParse(val);
                  if (parsedMm != null && parsedMm > 0) {
                    widget.controller.updateLayer(index, thicknessMeters: parsedMm / 1000.0);
                  }
                },
              ),
            ),
            SizedBox(
              width: 44,
              child: Center(
                child: Checkbox(
                  value: layer.structural,
                  visualDensity: VisualDensity.compact,
                  onChanged: (val) {
                    widget.controller.updateLayer(index, structural: val ?? false);
                  },
                ),
              ),
            ),
            SizedBox(
              width: 32,
              child: IconButton(
                icon: const Icon(Icons.science_outlined, size: 16),
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(),
                tooltip: 'Fizik va issiqlik parametrlarini sozlash (λ, zichlik, olovbardoshlik)',
                onPressed: () => _showPhysicalPropertiesDialog(context, index, layer),
              ),
            ),
            SizedBox(
              width: 140,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  IconButton(
                    icon: const Icon(Icons.arrow_upward, size: 16),
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.all(4),
                    constraints: const BoxConstraints(),
                    tooltip: 'Tashqariga siljitish',
                    onPressed: index > 0
                        ? () {
                            widget.controller.moveLayerUp(index);
                            setState(() => _selectedLayerIndex = index - 1);
                          }
                        : null,
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    icon: const Icon(Icons.arrow_downward, size: 16),
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.all(4),
                    constraints: const BoxConstraints(),
                    tooltip: 'Ichkariga siljitish',
                    onPressed: index < widget.controller.layers.length - 1
                        ? () {
                            widget.controller.moveLayerDown(index);
                            setState(() => _selectedLayerIndex = index + 1);
                          }
                        : null,
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    icon: const Icon(Icons.delete_outline, size: 16, color: Colors.red),
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.all(4),
                    constraints: const BoxConstraints(),
                    tooltip: 'O\'chirish',
                    onPressed: widget.controller.layers.length > 1
                        ? () {
                            widget.controller.removeLayer(index);
                            setState(() => _selectedLayerIndex = null);
                          }
                        : null,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFooter(BuildContext context) {
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      runSpacing: 8,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            OutlinedButton.icon(
              icon: const Icon(Icons.add, size: 16),
              label: const Text('Qatlam qo\'shish'),
              onPressed: () {
                widget.controller.addLayer();
                setState(() => _selectedLayerIndex = widget.controller.layers.length - 1);
              },
            ),
            const SizedBox(width: 12),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Jami: ${widget.controller.totalThicknessMm.toStringAsFixed(0)} mm',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                ),
                Text(
                  'Asosiy (Core): ${widget.controller.coreThicknessMeters * 1000} mm',
                  style: TextStyle(fontSize: 11, color: Colors.grey.shade700),
                ),
              ],
            ),
          ],
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextButton(
              key: const ValueKey('cancel_layer_editor_btn'),
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Bekor qilish'),
            ),
            const SizedBox(width: 8),
            ElevatedButton(
              key: const ValueKey('apply_layer_editor_btn'),
              onPressed: () {
                final def = widget.controller.toWallTypeDefinition(
                  DateTime.now().millisecondsSinceEpoch % 100000 + 1,
                );
                widget.onApply(def);
              },
              child: const Text('Qo\'llash'),
            ),
          ],
        ),
      ],
    );
  }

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
