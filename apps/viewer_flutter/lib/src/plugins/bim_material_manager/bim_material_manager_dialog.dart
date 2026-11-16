import 'package:flutter/material.dart';

import '../object_pattern_style/object_pattern_inspector_card.dart';
import '../object_pattern_style/pattern_type.dart';
import 'bim_material_models.dart';
import 'bim_material_preview.dart';
import 'bim_material_registry.dart';

/// Full-screen modal overlay dialog for Revit/Archicad-grade BIM Material Management.
class BimMaterialManagerDialog extends StatefulWidget {
  const BimMaterialManagerDialog({
    super.key,
    this.initialMaterialId,
    this.selectedObjectId,
    this.selectedObjectKind,
    this.selectedObjectName,
    this.onApplyToElement,
  });

  final int? initialMaterialId;
  final int? selectedObjectId;
  final String? selectedObjectKind;
  final String? selectedObjectName;
  final Future<void> Function(BimMaterialDefinition material)? onApplyToElement;

  static Future<BimMaterialDefinition?> show(
    BuildContext context, {
    int? initialMaterialId,
    int? selectedObjectId,
    String? selectedObjectKind,
    String? selectedObjectName,
    Future<void> Function(BimMaterialDefinition material)? onApplyToElement,
  }) {
    return showDialog<BimMaterialDefinition>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => BimMaterialManagerDialog(
        initialMaterialId: initialMaterialId,
        selectedObjectId: selectedObjectId,
        selectedObjectKind: selectedObjectKind,
        selectedObjectName: selectedObjectName,
        onApplyToElement: onApplyToElement,
      ),
    );
  }

  @override
  State<BimMaterialManagerDialog> createState() =>
      _BimMaterialManagerDialogState();
}

class _BimMaterialManagerDialogState extends State<BimMaterialManagerDialog>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final TextEditingController _searchController = TextEditingController();
  final BimMaterialRegistry _registry = BimMaterialRegistry.instance;

  String _searchQuery = '';
  String _selectedCategory = 'Barchasi';
  BimMaterialDiscipline? _selectedDisciplineFilter;
  late BimMaterialDefinition _selectedMaterial;

  late TextEditingController _nameController;
  late TextEditingController _densityController;
  late TextEditingController _thermalController;
  late TextEditingController _fireRatingController;
  late TextEditingController _manufacturerController;
  late TextEditingController _costController;
  late TextEditingController _descriptionController;
  late TextEditingController _compressiveStrengthController;
  late TextEditingController _elasticModulusController;
  late TextEditingController _mepSystemTypeController;
  late TextEditingController _nominalDiameterController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 4, vsync: this);

    final all = _registry.getAllMaterials();
    _selectedMaterial = all.firstWhere(
      (m) => m.id == widget.initialMaterialId,
      orElse: () => all.first,
    );

    _initControllers();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      FocusManager.instance.primaryFocus?.unfocus();
    });
  }

  void _initControllers() {
    _nameController = TextEditingController(text: _selectedMaterial.name);
    _densityController = TextEditingController(
      text: _selectedMaterial.densityKgM3.toStringAsFixed(0),
    );
    _thermalController = TextEditingController(
      text: _selectedMaterial.thermalConductivityW_mK.toStringAsFixed(3),
    );
    _fireRatingController =
        TextEditingController(text: _selectedMaterial.fireResistanceClass);
    _manufacturerController =
        TextEditingController(text: _selectedMaterial.manufacturer);
    _costController = TextEditingController(
      text: _selectedMaterial.costPerUnit > 0
          ? _selectedMaterial.costPerUnit.toStringAsFixed(0)
          : '',
    );
    _descriptionController =
        TextEditingController(text: _selectedMaterial.description);

    _compressiveStrengthController = TextEditingController(
      text: _selectedMaterial.compressiveStrengthMpa != null
          ? _selectedMaterial.compressiveStrengthMpa!.toStringAsFixed(1)
          : '',
    );
    _elasticModulusController = TextEditingController(
      text: _selectedMaterial.elasticModulusGpa != null
          ? _selectedMaterial.elasticModulusGpa!.toStringAsFixed(1)
          : '',
    );
    _mepSystemTypeController =
        TextEditingController(text: _selectedMaterial.mepSystemType);
    _nominalDiameterController = TextEditingController(
      text: _selectedMaterial.nominalDiameterMm != null
          ? _selectedMaterial.nominalDiameterMm!.toStringAsFixed(1)
          : '',
    );
  }

  void _updateControllersFromSelected() {
    _nameController.text = _selectedMaterial.name;
    _densityController.text =
        _selectedMaterial.densityKgM3.toStringAsFixed(0);
    _thermalController.text =
        _selectedMaterial.thermalConductivityW_mK.toStringAsFixed(3);
    _fireRatingController.text = _selectedMaterial.fireResistanceClass;
    _manufacturerController.text = _selectedMaterial.manufacturer;
    _costController.text = _selectedMaterial.costPerUnit > 0
        ? _selectedMaterial.costPerUnit.toStringAsFixed(0)
        : '';
    _descriptionController.text = _selectedMaterial.description;

    _compressiveStrengthController.text =
        _selectedMaterial.compressiveStrengthMpa != null
            ? _selectedMaterial.compressiveStrengthMpa!.toStringAsFixed(1)
            : '';
    _elasticModulusController.text =
        _selectedMaterial.elasticModulusGpa != null
            ? _selectedMaterial.elasticModulusGpa!.toStringAsFixed(1)
            : '';
    _mepSystemTypeController.text = _selectedMaterial.mepSystemType;
    _nominalDiameterController.text =
        _selectedMaterial.nominalDiameterMm != null
            ? _selectedMaterial.nominalDiameterMm!.toStringAsFixed(1)
            : '';
  }

  @override
  void dispose() {
    _tabController.dispose();
    _searchController.dispose();
    _nameController.dispose();
    _densityController.dispose();
    _thermalController.dispose();
    _fireRatingController.dispose();
    _manufacturerController.dispose();
    _costController.dispose();
    _descriptionController.dispose();
    _compressiveStrengthController.dispose();
    _elasticModulusController.dispose();
    _mepSystemTypeController.dispose();
    _nominalDiameterController.dispose();
    super.dispose();
  }

  void _saveCurrentMaterial() {
    _registry.updateMaterial(_selectedMaterial);
  }

  void _createNewMaterial() {
    final all = _registry.getAllMaterials();
    final nextId = (all.fold(0, (max, m) => m.id > max ? m.id : max)) + 1;
    final newMat = BimMaterialDefinition(
      id: nextId,
      name: 'Yangi material $nextId',
      category: 'General',
      discipline: _selectedDisciplineFilter ?? BimMaterialDiscipline.architecture,
      color: const Color(0xFFCFD8DC),
      patternType: ArchitecturalPatternType.none,
      densityKgM3: 1800,
      thermalConductivityW_mK: 0.70,
    );
    _registry.addMaterial(newMat);
    setState(() {
      _selectedMaterial = newMat;
      _updateControllersFromSelected();
    });
  }

  void _duplicateMaterial() {
    final copy = _registry.duplicateMaterial(_selectedMaterial.id);
    setState(() {
      _selectedMaterial = copy;
      _updateControllersFromSelected();
    });
  }

  void _deleteMaterial() {
    final all = _registry.getAllMaterials();
    if (all.length <= 1) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Loyiha kamida 1 ta materialga ega bo‘lishi shart!'),
        ),
      );
      return;
    }
    _registry.deleteMaterial(_selectedMaterial.id);
    final remaining = _registry.getAllMaterials();
    setState(() {
      _selectedMaterial = remaining.first;
      _updateControllersFromSelected();
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final filteredMaterials = _registry.search(
      _searchQuery,
      category: _selectedCategory,
      discipline: _selectedDisciplineFilter,
    );

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: GestureDetector(
        onTap: () => FocusScope.of(context).unfocus(),
        behavior: HitTestBehavior.translucent,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: 960,
            maxHeight: 660,
            minWidth: 480,
            minHeight: 440,
          ),
          child: Column(
          children: [
            // Top Modal Header Bar
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
              decoration: BoxDecoration(
                color: colors.surfaceContainerHighest.withValues(alpha: 0.45),
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(16)),
                border: Border(bottom: BorderSide(color: colors.outlineVariant)),
              ),
              child: Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: colors.primary,
                      borderRadius: BorderRadius.circular(9),
                    ),
                    alignment: Alignment.center,
                    child: const Icon(
                      Icons.texture,
                      size: 20,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'BIM Materiallar Boshqaruvi va Kutubxonasi',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          'Sirt ranglari, arxitektura shtrixlari, fizik xususiyatlar va smeta',
                          style: TextStyle(
                            fontSize: 11,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (widget.selectedObjectId != null) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 5),
                      margin: const EdgeInsets.only(right: 8),
                      decoration: BoxDecoration(
                        color: colors.primaryContainer.withValues(alpha: 0.8),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                            color: colors.primary.withValues(alpha: 0.3)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.touch_app,
                              size: 14, color: colors.onPrimaryContainer),
                          const SizedBox(width: 5),
                          Text(
                            'Obyekt: ${widget.selectedObjectKind ?? "Tanlangan"} #${widget.selectedObjectId}',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: colors.onPrimaryContainer,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ] else ...[
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 5),
                      margin: const EdgeInsets.only(right: 8),
                      decoration: BoxDecoration(
                        color: colors.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                            color: colors.outlineVariant.withValues(alpha: 0.5)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.library_books_outlined,
                              size: 14, color: colors.onSurfaceVariant),
                          const SizedBox(width: 5),
                          Text(
                            'Kutubxona rejimi',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w500,
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  IconButton(
                    tooltip: 'Yopish',
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),

            // Two-column Main Body
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Left Column: Material List & Filter (Width: ~270)
                  SizedBox(
                    width: 270,
                    child: Container(
                      decoration: BoxDecoration(
                        border: Border(
                          right: BorderSide(color: colors.outlineVariant),
                        ),
                      ),
                      child: Column(
                        children: [
                          // Discipline Segment Filter Bar
                          Container(
                            padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
                            child: SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                children: [
                                  _disciplineChoiceChip(
                                    label: 'Barcha sohalar',
                                    selected: _selectedDisciplineFilter == null,
                                    onTap: () => setState(() =>
                                        _selectedDisciplineFilter = null),
                                    colors: colors,
                                  ),
                                  const SizedBox(width: 4),
                                  _disciplineChoiceChip(
                                    label: 'AR Me\'moriy',
                                    badge: 'AR',
                                    badgeColor: const Color(0xFF0288D1),
                                    selected: _selectedDisciplineFilter ==
                                        BimMaterialDiscipline.architecture,
                                    onTap: () => setState(() =>
                                        _selectedDisciplineFilter =
                                            BimMaterialDiscipline.architecture),
                                    colors: colors,
                                  ),
                                  const SizedBox(width: 4),
                                  _disciplineChoiceChip(
                                    label: 'STR Konstruktiv',
                                    badge: 'STR',
                                    badgeColor: const Color(0xFFE65100),
                                    selected: _selectedDisciplineFilter ==
                                        BimMaterialDiscipline.structure,
                                    onTap: () => setState(() =>
                                        _selectedDisciplineFilter =
                                            BimMaterialDiscipline.structure),
                                    colors: colors,
                                  ),
                                  const SizedBox(width: 4),
                                  _disciplineChoiceChip(
                                    label: 'MEP Muhandislik',
                                    badge: 'MEP',
                                    badgeColor: const Color(0xFF2E7D32),
                                    selected: _selectedDisciplineFilter ==
                                        BimMaterialDiscipline.mep,
                                    onTap: () => setState(() =>
                                        _selectedDisciplineFilter =
                                            BimMaterialDiscipline.mep),
                                    colors: colors,
                                  ),
                                ],
                              ),
                            ),
                          ),

                          // Search bar
                          Padding(
                            padding: const EdgeInsets.fromLTRB(10, 4, 10, 4),
                            child: TextField(
                              controller: _searchController,
                              style: const TextStyle(fontSize: 12),
                              decoration: InputDecoration(
                                hintText: 'Qidirish (nom, teglash, tur)...',
                                prefixIcon:
                                    const Icon(Icons.search, size: 17),
                                suffixIcon: _searchQuery.isNotEmpty
                                    ? IconButton(
                                        icon: const Icon(Icons.clear, size: 15),
                                        onPressed: () {
                                          _searchController.clear();
                                          setState(() => _searchQuery = '');
                                        },
                                      )
                                    : null,
                                isDense: true,
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                contentPadding: const EdgeInsets.symmetric(
                                  vertical: 6,
                                  horizontal: 8,
                                ),
                              ),
                              onChanged: (val) =>
                                  setState(() => _searchQuery = val),
                            ),
                          ),

                          // Category chips bar
                          SizedBox(
                            height: 32,
                            child: ListView(
                              scrollDirection: Axis.horizontal,
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 10),
                              children: _registry.getAllCategories().map((cat) {
                                final isSelected = _selectedCategory == cat;
                                return Padding(
                                  padding: const EdgeInsets.only(right: 4),
                                  child: FilterChip(
                                    selected: isSelected,
                                    label: Text(
                                      cat,
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: isSelected
                                            ? FontWeight.bold
                                            : FontWeight.normal,
                                      ),
                                    ),
                                    visualDensity: VisualDensity.compact,
                                    padding: EdgeInsets.zero,
                                    onSelected: (_) =>
                                        setState(() => _selectedCategory = cat),
                                  ),
                                );
                              }).toList(),
                            ),
                          ),
                          const Divider(height: 8),

                          // Material items list
                          Expanded(
                            child: filteredMaterials.isEmpty
                                ? Center(
                                    child: Padding(
                                      padding: const EdgeInsets.all(16),
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(Icons.inventory_2_outlined,
                                              size: 32,
                                              color: colors.onSurfaceVariant
                                                  .withValues(alpha: 0.5)),
                                          const SizedBox(height: 8),
                                          Text(
                                            'Mos materiallar topilmadi',
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: colors.onSurfaceVariant,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  )
                                : ListView.separated(
                                    itemCount: filteredMaterials.length,
                                    separatorBuilder: (_, __) =>
                                        const Divider(height: 1, indent: 46),
                                    itemBuilder: (context, index) {
                                      final mat = filteredMaterials[index];
                                      final isSelected =
                                          mat.id == _selectedMaterial.id;

                                      return ListTile(
                                        dense: true,
                                        selected: isSelected,
                                        selectedTileColor: colors.primaryContainer
                                            .withValues(alpha: 0.35),
                                        leading: Stack(
                                          children: [
                                            Container(
                                              width: 32,
                                              height: 32,
                                              decoration: BoxDecoration(
                                                color: mat.color,
                                                borderRadius:
                                                    BorderRadius.circular(7),
                                                border: Border.all(
                                                  color: isSelected
                                                      ? colors.primary
                                                      : Colors.black26,
                                                  width: isSelected ? 2 : 1,
                                                ),
                                              ),
                                              child: mat.patternType !=
                                                      ArchitecturalPatternType.none
                                                  ? Icon(
                                                      mat.patternType.icon,
                                                      size: 15,
                                                      color: Colors.black45,
                                                    )
                                                  : null,
                                            ),
                                          ],
                                        ),
                                        title: Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                mat.name,
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  fontWeight: isSelected
                                                      ? FontWeight.bold
                                                      : FontWeight.w600,
                                                ),
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 4,
                                                      vertical: 1),
                                              decoration: BoxDecoration(
                                                color: mat.disciplineBadgeColor
                                                    .withValues(alpha: 0.15),
                                                borderRadius:
                                                    BorderRadius.circular(4),
                                                border: Border.all(
                                                  color: mat
                                                      .disciplineBadgeColor
                                                      .withValues(alpha: 0.5),
                                                  width: 0.7,
                                                ),
                                              ),
                                              child: Text(
                                                mat.disciplineBadge,
                                                style: TextStyle(
                                                  fontSize: 9,
                                                  fontWeight: FontWeight.bold,
                                                  color:
                                                      mat.disciplineBadgeColor,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                        subtitle: Text(
                                          _buildMaterialSubtitle(mat),
                                          style: TextStyle(
                                            fontSize: 10,
                                            color: colors.onSurfaceVariant,
                                          ),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                        onTap: () {
                                          setState(() {
                                            _selectedMaterial = mat;
                                            _updateControllersFromSelected();
                                          });
                                        },
                                      );
                                    },
                                  ),
                          ),

                          // Bottom Left Actions
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 8),
                            decoration: BoxDecoration(
                              color: colors.surfaceContainerHighest
                                  .withValues(alpha: 0.25),
                              border: Border(
                                  top: BorderSide(color: colors.outlineVariant)),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: OutlinedButton.icon(
                                    icon: const Icon(Icons.add, size: 15),
                                    label: const Text('Yangi',
                                        style: TextStyle(fontSize: 11)),
                                    style: OutlinedButton.styleFrom(
                                      visualDensity: VisualDensity.compact,
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 6),
                                    ),
                                    onPressed: _createNewMaterial,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: OutlinedButton.icon(
                                    icon: const Icon(Icons.copy, size: 14),
                                    label: const Text('Dublikat',
                                        style: TextStyle(fontSize: 11)),
                                    style: OutlinedButton.styleFrom(
                                      visualDensity: VisualDensity.compact,
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 6),
                                    ),
                                    onPressed: _duplicateMaterial,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                  // Right Column: Detailed Properties & Live Preview (Width: flex)
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Top Material Info & Surface Preview Card
                        Container(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
                          decoration: BoxDecoration(
                            border: Border(
                              bottom: BorderSide(color: colors.outlineVariant),
                            ),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              // Live Surface Preview Box
                              SizedBox(
                                width: 150,
                                height: 115,
                                child: BimMaterialPreviewWidget(
                                  material: _selectedMaterial,
                                  height: 115,
                                ),
                              ),
                              const SizedBox(width: 14),

                              // Header identity and actions
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(
                                          child: TextField(
                                            controller: _nameController,
                                            style: const TextStyle(
                                              fontWeight: FontWeight.bold,
                                              fontSize: 15,
                                            ),
                                            decoration: const InputDecoration(
                                              labelText: 'Material nomi',
                                              isDense: true,
                                              contentPadding:
                                                  EdgeInsets.symmetric(
                                                vertical: 4,
                                                horizontal: 6,
                                              ),
                                            ),
                                            onChanged: (val) {
                                              _selectedMaterial =
                                                  _selectedMaterial.copyWith(
                                                      name: val);
                                              _saveCurrentMaterial();
                                            },
                                          ),
                                        ),
                                        IconButton(
                                          tooltip: 'O‘chirish',
                                          icon: const Icon(Icons.delete_outline,
                                              color: Colors.red),
                                          onPressed: _deleteMaterial,
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 6),
                                    Wrap(
                                      spacing: 6,
                                      runSpacing: 4,
                                      children: [
                                        // Discipline tag
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 8, vertical: 3),
                                          decoration: BoxDecoration(
                                            color: _selectedMaterial
                                                .disciplineBadgeColor
                                                .withValues(alpha: 0.15),
                                            borderRadius:
                                                BorderRadius.circular(6),
                                            border: Border.all(
                                              color: _selectedMaterial
                                                  .disciplineBadgeColor,
                                              width: 0.8,
                                            ),
                                          ),
                                          child: Text(
                                            _selectedMaterial.disciplineLabel,
                                            style: TextStyle(
                                              fontSize: 10.5,
                                              fontWeight: FontWeight.bold,
                                              color: _selectedMaterial
                                                  .disciplineBadgeColor,
                                            ),
                                          ),
                                        ),
                                        Chip(
                                          label: Text(_selectedMaterial.category),
                                          visualDensity: VisualDensity.compact,
                                          padding: EdgeInsets.zero,
                                          labelStyle:
                                              const TextStyle(fontSize: 10.5),
                                        ),
                                        Chip(
                                          label: Text(
                                              'ID: ${_selectedMaterial.id}'),
                                          visualDensity: VisualDensity.compact,
                                          padding: EdgeInsets.zero,
                                          labelStyle:
                                              const TextStyle(fontSize: 10.5),
                                        ),
                                        Chip(
                                          label: Text(
                                              'λ = ${_selectedMaterial.thermalConductivityW_mK.toStringAsFixed(3)} W/m·K'),
                                          visualDensity: VisualDensity.compact,
                                          padding: EdgeInsets.zero,
                                          labelStyle:
                                              const TextStyle(fontSize: 10.5),
                                        ),
                                        if (_selectedMaterial
                                                .compressiveStrengthMpa !=
                                            null)
                                          Chip(
                                            label: Text(
                                                'f_ck = ${_selectedMaterial.compressiveStrengthMpa!.toStringAsFixed(0)} MPa'),
                                            visualDensity:
                                                VisualDensity.compact,
                                            padding: EdgeInsets.zero,
                                            labelStyle: const TextStyle(
                                                fontSize: 10.5),
                                          ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),

                        // TabBar for Detailed Settings
                        TabBar(
                          controller: _tabController,
                          isScrollable: true,
                          labelStyle: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                          ),
                          unselectedLabelStyle:
                              const TextStyle(fontSize: 12),
                          tabs: const [
                            Tab(text: 'Grafika & Naqsh (Hatch)'),
                            Tab(text: 'Fizik & Issiqlik'),
                            Tab(text: 'Identifikatsiya & Smeta'),
                            Tab(text: 'Qo‘llanish (Usage)'),
                          ],
                        ),

                        // Tab Views
                        Expanded(
                          child: TabBarView(
                            controller: _tabController,
                            children: [
                              _buildGraphicsTab(theme),
                              _buildThermalTab(theme),
                              _buildIdentityTab(theme),
                              _buildUsageTab(theme),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            // Bottom Dialog Buttons
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: BoxDecoration(
                color: colors.surfaceContainerHighest.withValues(alpha: 0.3),
                borderRadius:
                    const BorderRadius.vertical(bottom: Radius.circular(16)),
                border: Border(top: BorderSide(color: colors.outlineVariant)),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Bekor qilish'),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: () {
                      _saveCurrentMaterial();
                      Navigator.of(context).pop(_selectedMaterial);
                    },
                    child: const Text('Kutubxonada saqlash'),
                  ),
                  if (widget.onApplyToElement != null) ...[
                    const SizedBox(width: 8),
                    FilledButton.icon(
                      key: const ValueKey('apply_to_element_btn'),
                      icon: const Icon(Icons.check_circle_outline, size: 16),
                      label: Text(widget.selectedObjectName != null &&
                              widget.selectedObjectName!.isNotEmpty
                          ? '${widget.selectedObjectName}ga qo‘llash'
                          : 'Obyektga qo‘llash'),
                      onPressed: () async {
                        _saveCurrentMaterial();
                        if (widget.onApplyToElement != null) {
                          await widget.onApplyToElement!(_selectedMaterial);
                        }
                        if (context.mounted) {
                          Navigator.of(context).pop(_selectedMaterial);
                        }
                      },
                    ),
                  ] else ...[
                    const SizedBox(width: 8),
                    FilledButton.icon(
                      key: const ValueKey('select_material_btn'),
                      icon: const Icon(Icons.check, size: 16),
                      label: const Text('Materialni tanlash'),
                      onPressed: () {
                        _saveCurrentMaterial();
                        Navigator.of(context).pop(_selectedMaterial);
                      },
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

  Widget _disciplineChoiceChip({
    required String label,
    required bool selected,
    required VoidCallback onTap,
    required ColorScheme colors,
    String? badge,
    Color? badgeColor,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: selected
              ? (badgeColor != null
                  ? badgeColor.withValues(alpha: 0.2)
                  : colors.primaryContainer)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected
                ? (badgeColor ?? colors.primary)
                : colors.outlineVariant,
            width: selected ? 1.2 : 0.8,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (badge != null && badgeColor != null) ...[
              Container(
                width: 6,
                height: 6,
                margin: const EdgeInsets.only(right: 4),
                decoration: BoxDecoration(
                  color: badgeColor,
                  shape: BoxShape.circle,
                ),
              ),
            ],
            Text(
              label,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: selected ? FontWeight.bold : FontWeight.normal,
                color: selected
                    ? (badgeColor ?? colors.primary)
                    : colors.onSurface,
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _buildMaterialSubtitle(BimMaterialDefinition mat) {
    if (mat.discipline == BimMaterialDiscipline.mep) {
      final sys = mat.mepSystemType.isNotEmpty
          ? mat.mepSystemType.split(' ').first
          : 'MEP';
      final dia = mat.nominalDiameterMm != null
          ? ' · Ø${mat.nominalDiameterMm!.round()}mm'
          : '';
      return '$sys$dia · ${mat.densityKgM3.round()} kg/m³';
    }
    if (mat.discipline == BimMaterialDiscipline.structure) {
      final str = mat.compressiveStrengthMpa != null
          ? ' · ${mat.compressiveStrengthMpa!.round()} MPa'
          : '';
      return 'STR · ${mat.densityKgM3.round()} kg/m³$str';
    }
    return '${mat.category} · ${mat.densityKgM3.round()} kg/m³';
  }

  Widget _buildGraphicsTab(ThemeData theme) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 1. Surface Color Palette
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('Asosiy sirt rangi (Surface Color):',
                  style: theme.textTheme.labelMedium),
              Text(
                '#${_selectedMaterial.color.toARGB32().toRadixString(16).toUpperCase().padLeft(8, '0').substring(2)}',
                style: const TextStyle(
                  fontSize: 11,
                  fontFamily: 'monospace',
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: kArchitecturalColorPalette.map((item) {
                final isSelected =
                    _selectedMaterial.color.toARGB32() == item.color.toARGB32();
                return Tooltip(
                  message: item.name,
                  child: InkWell(
                    onTap: () {
                      setState(() {
                        _selectedMaterial =
                            _selectedMaterial.copyWith(color: item.color);
                        _saveCurrentMaterial();
                      });
                    },
                    borderRadius: BorderRadius.circular(14),
                    child: Container(
                      width: 28,
                      height: 28,
                      margin: const EdgeInsets.symmetric(horizontal: 3),
                      decoration: BoxDecoration(
                        color: item.color,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: isSelected
                              ? Colors.blue
                              : const Color(0x44888888),
                          width: isSelected ? 2.5 : 1.0,
                        ),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 14),

          // 2. Opacity Slider
          Row(
            children: [
              Text('Shaffoflik (Opacity):',
                  style: theme.textTheme.bodySmall),
              Expanded(
                child: Slider(
                  value: _selectedMaterial.opacity.clamp(0.05, 1.0),
                  min: 0.05,
                  max: 1.0,
                  divisions: 19,
                  label: '${(_selectedMaterial.opacity * 100).round()}%',
                  onChanged: (val) {
                    setState(() {
                      _selectedMaterial =
                          _selectedMaterial.copyWith(opacity: val);
                      _saveCurrentMaterial();
                    });
                  },
                ),
              ),
              Container(
                width: 80,
                alignment: Alignment.centerRight,
                child: Text(
                  _selectedMaterial.opacity < 0.95
                      ? '${(_selectedMaterial.opacity * 100).round()}% (Shaffof)'
                      : '100% (Qattiq)',
                  style: const TextStyle(
                      fontSize: 10.5, fontFamily: 'monospace'),
                ),
              ),
            ],
          ),

          // 3. PBR Roughness & Metallic Sliders
          Row(
            children: [
              const SizedBox(
                width: 130,
                child: Text('G‘adir-budurlik (Roughness):',
                    style: TextStyle(fontSize: 11)),
              ),
              Expanded(
                child: Slider(
                  value: _selectedMaterial.roughness.clamp(0.0, 1.0),
                  min: 0.0,
                  max: 1.0,
                  divisions: 10,
                  label: _selectedMaterial.roughness.toStringAsFixed(1),
                  onChanged: (val) {
                    setState(() {
                      _selectedMaterial =
                          _selectedMaterial.copyWith(roughness: val);
                      _saveCurrentMaterial();
                    });
                  },
                ),
              ),
              Container(
                width: 30,
                alignment: Alignment.centerRight,
                child: Text(
                  _selectedMaterial.roughness.toStringAsFixed(1),
                  style: const TextStyle(
                      fontSize: 10.5, fontFamily: 'monospace'),
                ),
              ),
            ],
          ),
          Row(
            children: [
              const SizedBox(
                width: 130,
                child: Text('Metallik (Metallic):',
                    style: TextStyle(fontSize: 11)),
              ),
              Expanded(
                child: Slider(
                  value: _selectedMaterial.metallic.clamp(0.0, 1.0),
                  min: 0.0,
                  max: 1.0,
                  divisions: 10,
                  label: _selectedMaterial.metallic.toStringAsFixed(1),
                  onChanged: (val) {
                    setState(() {
                      _selectedMaterial =
                          _selectedMaterial.copyWith(metallic: val);
                      _saveCurrentMaterial();
                    });
                  },
                ),
              ),
              Container(
                width: 30,
                alignment: Alignment.centerRight,
                child: Text(
                  _selectedMaterial.metallic.toStringAsFixed(1),
                  style: const TextStyle(
                      fontSize: 10.5, fontFamily: 'monospace'),
                ),
              ),
            ],
          ),
          const Divider(height: 16),

          // 4. Pattern / Hatching Type Dropdown
          Text('Arxitektura shtrixi / Naqsh turi (Hatch Pattern):',
              style: theme.textTheme.labelMedium),
          const SizedBox(height: 6),
          DropdownButtonFormField<ArchitecturalPatternType>(
            isExpanded: true,
            initialValue: _selectedMaterial.patternType,
            decoration: const InputDecoration(
              isDense: true,
              border: OutlineInputBorder(),
              contentPadding:
                  EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            ),
            items: ArchitecturalPatternType.values.map((pt) {
              return DropdownMenuItem(
                value: pt,
                child: Row(
                  children: [
                    Icon(pt.icon, size: 16),
                    const SizedBox(width: 8),
                    Text(pt.label, style: const TextStyle(fontSize: 12)),
                  ],
                ),
              );
            }).toList(),
            onChanged: (val) {
              if (val != null) {
                setState(() {
                  _selectedMaterial =
                      _selectedMaterial.copyWith(patternType: val);
                  _saveCurrentMaterial();
                });
              }
            },
          ),
          const SizedBox(height: 10),

          // 5. Pattern Scale Slider
          if (_selectedMaterial.patternType !=
              ArchitecturalPatternType.none) ...[
            Row(
              children: [
                Text('Naqsh zichligi (Scale):',
                    style: theme.textTheme.bodySmall),
                Expanded(
                  child: Slider(
                    value: _selectedMaterial.patternScale.clamp(0.4, 2.5),
                    min: 0.4,
                    max: 2.5,
                    divisions: 10,
                    label:
                        '${_selectedMaterial.patternScale.toStringAsFixed(1)}x',
                    onChanged: (val) {
                      setState(() {
                        _selectedMaterial =
                            _selectedMaterial.copyWith(patternScale: val);
                        _saveCurrentMaterial();
                      });
                    },
                  ),
                ),
                Text(
                  '${_selectedMaterial.patternScale.toStringAsFixed(1)}x',
                  style:
                      const TextStyle(fontSize: 11, fontFamily: 'monospace'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildThermalTab(ThemeData theme) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Row 1: Density & Thermal Conductivity
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _densityController,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Zichligi (Density, kg/m³)',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  onChanged: (val) {
                    final d = double.tryParse(val);
                    if (d != null && d > 0) {
                      _selectedMaterial =
                          _selectedMaterial.copyWith(densityKgM3: d);
                      _saveCurrentMaterial();
                    }
                  },
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: _thermalController,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Issiqlik o‘tkazuvchanligi (λ, W/m·K)',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  onChanged: (val) {
                    final t = double.tryParse(val);
                    if (t != null && t > 0) {
                      _selectedMaterial = _selectedMaterial.copyWith(
                          thermalConductivityW_mK: t);
                      _saveCurrentMaterial();
                    }
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Row 2: Structural Compressive Strength & Young's Modulus
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _compressiveStrengthController,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Siqilish mustahkamligi (f_ck, MPa)',
                    hintText: 'B25=25, B30=30, A500C=500',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  onChanged: (val) {
                    final s = double.tryParse(val);
                    _selectedMaterial =
                        _selectedMaterial.copyWith(compressiveStrengthMpa: s);
                    _saveCurrentMaterial();
                  },
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: _elasticModulusController,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Elastiklik moduli (E, GPa)',
                    hintText: 'Beton=30-33, Po‘lat=200',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  onChanged: (val) {
                    final e = double.tryParse(val);
                    _selectedMaterial =
                        _selectedMaterial.copyWith(elasticModulusGpa: e);
                    _saveCurrentMaterial();
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Row 3: Fire Resistance
          TextField(
            controller: _fireRatingController,
            decoration: const InputDecoration(
              labelText: 'Yong‘inga chidamlilik klassi (Fire Resistance)',
              hintText: 'REI 120, REI 240, A1, B1, EI 30',
              border: OutlineInputBorder(),
              isDense: true,
            ),
            onChanged: (val) {
              _selectedMaterial =
                  _selectedMaterial.copyWith(fireResistanceClass: val);
              _saveCurrentMaterial();
            },
          ),
          const SizedBox(height: 14),

          // Info banner
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.blue.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: Colors.blue.withValues(alpha: 0.2)),
            ),
            child: const Row(
              children: [
                Icon(Icons.info_outline, size: 18, color: Colors.blue),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Ushbu parametrlar bino energo-auditi, issiqlik yo‘qotishlari (U-value), konstruktiv hisob-kitoblar (FEM) va qatlamlar og‘irligini hisoblashda qo‘llaniladi.',
                    style: TextStyle(fontSize: 11, color: Colors.blueGrey),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildIdentityTab(ThemeData theme) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          // Row 1: Discipline & MEP System
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<BimMaterialDiscipline>(
                  value: _selectedMaterial.discipline,
                  decoration: const InputDecoration(
                    labelText: 'Muhandislik sohasi (Discipline)',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  items: BimMaterialDiscipline.values.map((d) {
                    return DropdownMenuItem(
                      value: d,
                      child: Text(
                        switch (d) {
                          BimMaterialDiscipline.architecture =>
                            "Me'moriy (AR)",
                          BimMaterialDiscipline.structure =>
                            "Konstruksiya (STR)",
                          BimMaterialDiscipline.mep => "Muhandislik (MEP)",
                          BimMaterialDiscipline.generic => "Umumiy (GEN)",
                        },
                        style: const TextStyle(fontSize: 12),
                      ),
                    );
                  }).toList(),
                  onChanged: (val) {
                    if (val != null) {
                      setState(() {
                        _selectedMaterial =
                            _selectedMaterial.copyWith(discipline: val);
                        _saveCurrentMaterial();
                      });
                    }
                  },
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: _mepSystemTypeController,
                  decoration: const InputDecoration(
                    labelText: 'MEP Tizim turi (System Type)',
                    hintText: 'Sovuq suv, Kanalizatsiya, HVAC havovod',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  onChanged: (val) {
                    _selectedMaterial =
                        _selectedMaterial.copyWith(mepSystemType: val);
                    _saveCurrentMaterial();
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Row 2: Nominal Diameter & Manufacturer
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _nominalDiameterController,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Nominal diametr (Ø, mm)',
                    hintText: 'Ø20, Ø25, Ø110',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  onChanged: (val) {
                    final dia = double.tryParse(val);
                    _selectedMaterial =
                        _selectedMaterial.copyWith(nominalDiameterMm: dia);
                    _saveCurrentMaterial();
                  },
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: _manufacturerController,
                  decoration: const InputDecoration(
                    labelText: 'Ishlab chiqaruvchi (Brand / Manufacturer)',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  onChanged: (val) {
                    _selectedMaterial =
                        _selectedMaterial.copyWith(manufacturer: val);
                    _saveCurrentMaterial();
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Row 3: Cost
          TextField(
            controller: _costController,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText:
                  'Smeta narxi (so‘m/${_selectedMaterial.unitType})',
              border: const OutlineInputBorder(),
              isDense: true,
            ),
            onChanged: (val) {
              final c = double.tryParse(val);
              if (c != null) {
                _selectedMaterial =
                    _selectedMaterial.copyWith(costPerUnit: c);
                _saveCurrentMaterial();
              }
            },
          ),
          const SizedBox(height: 12),

          // Row 4: Description
          TextField(
            controller: _descriptionController,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'Tavsif va spetsifikatsiya izohlari',
              border: OutlineInputBorder(),
              isDense: true,
            ),
            onChanged: (val) {
              _selectedMaterial =
                  _selectedMaterial.copyWith(description: val);
              _saveCurrentMaterial();
            },
          ),
        ],
      ),
    );
  }

  Widget _buildUsageTab(ThemeData theme) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Materialdan foydalanuvchi konstruksiyalar:',
            style:
                theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest
                  .withValues(alpha: 0.3),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: theme.colorScheme.outlineVariant),
            ),
            child: Column(
              children: [
                _usageRow('Devor konstruksiyalari (Wall assemblies):',
                    '3 ta devor turida'),
                const Divider(height: 12),
                _usageRow('Pol va plitalar (Floor & slabs):',
                    '1 ta pol turida'),
                const Divider(height: 12),
                _usageRow('MEP Quvurlar va havovodlar:',
                    'Trassa elementlarida integratsiyalashgan'),
                const Divider(height: 12),
                _usageRow('Parametrik Family instancelar:',
                    '2 ta instanceda bog‘langan'),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _usageRow(String title, String count) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Text(title, style: const TextStyle(fontSize: 12)),
        ),
        const SizedBox(width: 8),
        Text(count,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
      ],
    );
  }
}
