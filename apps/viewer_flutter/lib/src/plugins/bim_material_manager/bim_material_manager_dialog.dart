import 'package:flutter/material.dart';

import '../object_pattern_style/object_pattern_inspector_card.dart';
import '../object_pattern_style/pattern_type.dart';
import 'bim_material_models.dart';
import 'bim_material_preview.dart';
import 'bim_material_registry.dart';

/// Full-screen modal overlay dialog for Revit/Archicad-grade BIM Material Management.
/// Structured into 3 clear tablet-friendly main tabs:
/// 1. Materiallar Kutubxonasi (Visual Library & Browser)
/// 2. Yangi Yaratish & Tahrirlash (Live Editor with full Pattern Angle/Color controls)
/// 3. Loyihadagi Materiallar (In-Use Project Materials)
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
    with TickerProviderStateMixin {
  late final TabController _mainTabController;
  late final TabController _editorSubTabController;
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

  static const List<Color> _kPatternColors = [
    Color(0xFF000000), // Qora
    Color(0xFF374151), // To'q kulrang
    Color(0xFFFFFFFF), // Oq
    Color(0xFF78350F), // Jigarrang
    Color(0xFF991B1B), // G'isht qizil
    Color(0xFF1E3A8A), // Moviy
    Color(0xFF065F46), // To'q yashil
    Color(0xFFD97706), // Sariq / Ocher
  ];

  @override
  void initState() {
    super.initState();
    _mainTabController = TabController(length: 3, vsync: this);
    _editorSubTabController = TabController(length: 4, vsync: this);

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
    _mainTabController.dispose();
    _editorSubTabController.dispose();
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
      _mainTabController.animateTo(1); // Jump to editor
    });
  }

  void _duplicateMaterial(BimMaterialDefinition mat) {
    final copy = _registry.duplicateMaterial(mat.id);
    setState(() {
      _selectedMaterial = copy;
      _updateControllersFromSelected();
      _mainTabController.animateTo(1);
    });
  }

  void _deleteMaterial(BimMaterialDefinition mat) {
    final all = _registry.getAllMaterials();
    if (all.length <= 1) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Loyiha kamida 1 ta materialga ega bo‘lishi shart!'),
        ),
      );
      return;
    }
    _registry.deleteMaterial(mat.id);
    final remaining = _registry.getAllMaterials();
    setState(() {
      _selectedMaterial = remaining.first;
      _updateControllersFromSelected();
    });
  }

  void _applyAndClose() async {
    _saveCurrentMaterial();
    if (widget.onApplyToElement != null) {
      await widget.onApplyToElement!(_selectedMaterial);
    }
    if (mounted) {
      Navigator.of(context).pop(_selectedMaterial);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: GestureDetector(
        onTap: () => FocusScope.of(context).unfocus(),
        behavior: HitTestBehavior.translucent,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: 1040,
            maxHeight: 680,
            minWidth: 480,
            minHeight: 440,
          ),
          child: Column(
            children: [
              // 1. Top Header Bar
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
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
                            '2D va 3D sirt ranglari, arxitektura naqshlari (Hatch) va fizik parametrlar',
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
                            horizontal: 10, vertical: 4),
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
                    ],
                    IconButton(
                      tooltip: 'Yopish',
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              ),

              // 2. Main TabBar (3 distinct, clear tabs)
              Container(
                decoration: BoxDecoration(
                  color: colors.surface,
                  border: Border(bottom: BorderSide(color: colors.outlineVariant)),
                ),
                child: TabBar(
                  controller: _mainTabController,
                  labelColor: colors.primary,
                  unselectedLabelColor: colors.onSurfaceVariant,
                  indicatorColor: colors.primary,
                  indicatorWeight: 3,
                  labelStyle: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.bold,
                  ),
                  unselectedLabelStyle: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                  ),
                  tabs: const [
                    Tab(
                      icon: Icon(Icons.grid_view_rounded, size: 17),
                      text: 'Materiallar Kutubxonasi',
                    ),
                    Tab(
                      icon: Icon(Icons.edit_note_rounded, size: 19),
                      text: 'Yangi Yaratish & Tahrirlash',
                    ),
                    Tab(
                      icon: Icon(Icons.layers_outlined, size: 18),
                      text: 'Loyihadagi Materiallar',
                    ),
                  ],
                ),
              ),

              // 3. TabBarView Body
              Expanded(
                child: TabBarView(
                  controller: _mainTabController,
                  children: [
                    // TAB 1: Library Browser (Grid Cards)
                    _buildLibraryTab(theme),

                    // TAB 2: Full Editor (Live Preview + SubTabs)
                    _buildEditorTab(theme),

                    // TAB 3: Project In-Use Materials
                    _buildProjectInUseTab(theme),
                  ],
                ),
              ),

              // 4. Bottom Action Bar
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                decoration: BoxDecoration(
                  color: colors.surfaceContainerHighest.withValues(alpha: 0.3),
                  borderRadius:
                      const BorderRadius.vertical(bottom: Radius.circular(16)),
                  border: Border(top: BorderSide(color: colors.outlineVariant)),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Tanlangan: ${_selectedMaterial.name}',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: colors.onSurface,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 8),
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('Bekor qilish'),
                    ),
                    const SizedBox(width: 6),
                    OutlinedButton(
                      onPressed: () {
                        _saveCurrentMaterial();
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                                '"${_selectedMaterial.name}" kutubxonada saqlandi!'),
                            duration: const Duration(seconds: 1),
                          ),
                        );
                      },
                      child: const Text('Saqlash'),
                    ),
                    const SizedBox(width: 6),
                    FilledButton.icon(
                      key: const ValueKey('apply_to_element_btn'),
                      icon: const Icon(Icons.check_circle_outline, size: 16),
                      label: Text(widget.selectedObjectName != null &&
                              widget.selectedObjectName!.isNotEmpty
                          ? '${widget.selectedObjectName}ga qo‘llash'
                          : (widget.selectedObjectId != null
                              ? 'Obyektga qo‘llash'
                              : 'Materialni tanlash')),
                      onPressed: _applyAndClose,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // =========================================================================
  // TAB 1: Materiallar Kutubxonasi (Visual Grid Browser)
  // =========================================================================
  Widget _buildLibraryTab(ThemeData theme) {
    final colors = theme.colorScheme;
    final filteredMaterials = _registry.search(
      _searchQuery,
      category: _selectedCategory,
      discipline: _selectedDisciplineFilter,
    );

    return Column(
      children: [
        // Filter & Search bar
        Container(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
          decoration: BoxDecoration(
            color: colors.surface,
            border: Border(bottom: BorderSide(color: colors.outlineVariant.withValues(alpha: 0.5))),
          ),
          child: Column(
            children: [
              Row(
                children: [
                  // Search field
                  Expanded(
                    child: TextField(
                      controller: _searchController,
                      style: const TextStyle(fontSize: 12.5),
                      decoration: InputDecoration(
                        hintText: 'Material nomi, tegi yoki sohasi bo‘yicha qidirish...',
                        prefixIcon: const Icon(Icons.search, size: 17),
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
                      onChanged: (val) => setState(() => _searchQuery = val),
                    ),
                  ),
                  const SizedBox(width: 10),
                  FilledButton.icon(
                    icon: const Icon(Icons.add, size: 15),
                    label: const Text('Yangi material', style: TextStyle(fontSize: 12)),
                    onPressed: _createNewMaterial,
                  ),
                ],
              ),
              const SizedBox(height: 6),

              // Discipline & Category filters
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _disciplineChip('Barchasi', null, colors),
                    const SizedBox(width: 4),
                    _disciplineChip('Me\'moriy (AR)', BimMaterialDiscipline.architecture, colors),
                    const SizedBox(width: 4),
                    _disciplineChip('Konstruksiya (STR)', BimMaterialDiscipline.structure, colors),
                    const SizedBox(width: 4),
                    _disciplineChip('Muhandislik (MEP)', BimMaterialDiscipline.mep, colors),
                    const SizedBox(width: 12),
                    Text('Kategoriya: ', style: TextStyle(fontSize: 11, color: colors.onSurfaceVariant)),
                    DropdownButton<String>(
                      value: _selectedCategory,
                      underline: const SizedBox(),
                      isDense: true,
                      style: TextStyle(fontSize: 11.5, color: colors.primary, fontWeight: FontWeight.bold),
                      items: _registry.getAllCategories().map((cat) {
                        return DropdownMenuItem(value: cat, child: Text(cat));
                      }).toList(),
                      onChanged: (val) {
                        if (val != null) setState(() => _selectedCategory = val);
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),

        // Material cards grid
        Expanded(
          child: filteredMaterials.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.inventory_2_outlined,
                          size: 36, color: colors.onSurfaceVariant.withValues(alpha: 0.5)),
                      const SizedBox(height: 8),
                      Text(
                        'Mos keladigan materiallar topilmadi',
                        style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
                      ),
                    ],
                  ),
                )
              : GridView.builder(
                  padding: const EdgeInsets.all(12),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 220,
                    mainAxisExtent: 200,
                    crossAxisSpacing: 10,
                    mainAxisSpacing: 10,
                  ),
                  itemCount: filteredMaterials.length,
                  itemBuilder: (context, index) {
                    final mat = filteredMaterials[index];
                    final isSelected = mat.id == _selectedMaterial.id;

                    return InkWell(
                      onTap: () {
                        setState(() {
                          _selectedMaterial = mat;
                          _updateControllersFromSelected();
                        });
                      },
                      onDoubleTap: () {
                        setState(() {
                          _selectedMaterial = mat;
                          _updateControllersFromSelected();
                          _mainTabController.animateTo(1);
                        });
                      },
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        decoration: BoxDecoration(
                          color: isSelected
                              ? colors.primaryContainer.withValues(alpha: 0.35)
                              : colors.surfaceContainerHighest.withValues(alpha: 0.25),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: isSelected ? colors.primary : colors.outlineVariant,
                            width: isSelected ? 2.0 : 1.0,
                          ),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            // Visual Preview Box
                            Expanded(
                              flex: 5,
                              child: Stack(
                                children: [
                                  Positioned.fill(
                                    child: BimMaterialPreviewWidget(
                                      material: mat,
                                      height: double.infinity,
                                    ),
                                  ),
                                  // Discipline Badge
                                  Positioned(
                                    top: 4,
                                    right: 4,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 5, vertical: 1.5),
                                      decoration: BoxDecoration(
                                        color: mat.disciplineBadgeColor,
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: Text(
                                        mat.disciplineBadge,
                                        style: const TextStyle(
                                          fontSize: 9,
                                          fontWeight: FontWeight.bold,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                  ),
                                  if (isSelected)
                                    Positioned(
                                      top: 4,
                                      left: 4,
                                      child: Container(
                                        padding: const EdgeInsets.all(2),
                                        decoration: BoxDecoration(
                                          color: colors.primary,
                                          shape: BoxShape.circle,
                                        ),
                                        child: const Icon(
                                          Icons.check,
                                          size: 12,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),

                            // Material Info & Action Strip
                            Expanded(
                              flex: 5,
                              child: Padding(
                                padding: const EdgeInsets.all(6),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      mat.name,
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: isSelected ? FontWeight.bold : FontWeight.w600,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    const SizedBox(height: 1),
                                    Text(
                                      '${mat.category} · ${mat.densityKgM3.round()} kg/m³',
                                      style: TextStyle(
                                        fontSize: 9.5,
                                        color: colors.onSurfaceVariant,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    const Spacer(),
                                    Row(
                                      mainAxisAlignment: MainAxisAlignment.end,
                                      children: [
                                        IconButton(
                                          icon: Icon(Icons.edit_outlined, size: 14, color: colors.primary),
                                          tooltip: 'Tahrirlash',
                                          visualDensity: VisualDensity.compact,
                                          padding: const EdgeInsets.all(2),
                                          constraints: const BoxConstraints(),
                                          onPressed: () {
                                            setState(() {
                                              _selectedMaterial = mat;
                                              _updateControllersFromSelected();
                                              _mainTabController.animateTo(1);
                                            });
                                          },
                                        ),
                                        const SizedBox(width: 6),
                                        IconButton(
                                          icon: const Icon(Icons.copy_outlined, size: 14),
                                          tooltip: 'Dublikat',
                                          visualDensity: VisualDensity.compact,
                                          padding: const EdgeInsets.all(2),
                                          constraints: const BoxConstraints(),
                                          onPressed: () => _duplicateMaterial(mat),
                                        ),
                                        const SizedBox(width: 6),
                                        IconButton(
                                          icon: const Icon(Icons.delete_outline, size: 14),
                                          tooltip: 'O‘chirish',
                                          color: Colors.red.shade400,
                                          visualDensity: VisualDensity.compact,
                                          padding: const EdgeInsets.all(2),
                                          constraints: const BoxConstraints(),
                                          onPressed: () => _deleteMaterial(mat),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _disciplineChip(
      String label, BimMaterialDiscipline? disc, ColorScheme colors) {
    final isSelected = _selectedDisciplineFilter == disc;
    return FilterChip(
      selected: isSelected,
      label: Text(label),
      labelStyle: TextStyle(
        fontSize: 10.5,
        fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
      ),
      visualDensity: VisualDensity.compact,
      padding: EdgeInsets.zero,
      onSelected: (_) => setState(() => _selectedDisciplineFilter = disc),
    );
  }

  // =========================================================================
  // TAB 2: Yangi Yaratish & Tahrirlash (Live Editor with Sub-Tabs)
  // =========================================================================
  Widget _buildEditorTab(ThemeData theme) {
    final colors = theme.colorScheme;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Left Panel: Realtime Visual Surface Preview & Identity
        SizedBox(
          width: 270,
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: colors.surfaceContainerHighest.withValues(alpha: 0.25),
              border: Border(right: BorderSide(color: colors.outlineVariant)),
            ),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Real-Vaqt Namunasi (Live Preview):',
                    style: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 6),

                  // Large Surface Preview Box
                  SizedBox(
                    height: 140,
                    child: BimMaterialPreviewWidget(
                      material: _selectedMaterial,
                      height: 140,
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Material Name
                  TextField(
                    controller: _nameController,
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5),
                    decoration: const InputDecoration(
                      labelText: 'Material nomi',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    onChanged: (val) {
                      _selectedMaterial = _selectedMaterial.copyWith(name: val);
                      _saveCurrentMaterial();
                    },
                  ),
                  const SizedBox(height: 8),

                  // Discipline Dropdown
                  DropdownButtonFormField<BimMaterialDiscipline>(
                    isExpanded: true,
                    value: _selectedMaterial.discipline,
                    decoration: const InputDecoration(
                      labelText: 'Soha (Discipline)',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: BimMaterialDiscipline.values.map((d) {
                      return DropdownMenuItem(
                        value: d,
                        child: Text(d.name.toUpperCase()),
                      );
                    }).toList(),
                    onChanged: (val) {
                      if (val != null) {
                        setState(() {
                          _selectedMaterial = _selectedMaterial.copyWith(discipline: val);
                          _saveCurrentMaterial();
                        });
                      }
                    },
                  ),
                  const SizedBox(height: 8),

                  // Category Dropdown
                  DropdownButtonFormField<String>(
                    isExpanded: true,
                    value: _registry.getAllCategories().contains(_selectedMaterial.category)
                        ? _selectedMaterial.category
                        : _registry.getAllCategories().first,
                    decoration: const InputDecoration(
                      labelText: 'Kategoriya',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: _registry.getAllCategories().map((cat) {
                      return DropdownMenuItem(value: cat, child: Text(cat));
                    }).toList(),
                    onChanged: (val) {
                      if (val != null) {
                        setState(() {
                          _selectedMaterial = _selectedMaterial.copyWith(category: val);
                          _saveCurrentMaterial();
                        });
                      }
                    },
                  ),
                  const SizedBox(height: 12),

                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          icon: const Icon(Icons.copy, size: 13),
                          label: const Text('Dublikat', style: TextStyle(fontSize: 10.5)),
                          onPressed: () => _duplicateMaterial(_selectedMaterial),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: OutlinedButton.icon(
                          icon: const Icon(Icons.delete_outline, size: 13, color: Colors.red),
                          label: const Text('O‘chirish', style: TextStyle(fontSize: 10.5, color: Colors.red)),
                          onPressed: () => _deleteMaterial(_selectedMaterial),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),

        // Right Panel: 4 Sub-Tabs for complete parameter controls
        Expanded(
          child: Column(
            children: [
              Container(
                decoration: BoxDecoration(
                  color: colors.surface,
                  border: Border(bottom: BorderSide(color: colors.outlineVariant)),
                ),
                child: TabBar(
                  controller: _editorSubTabController,
                  isScrollable: true,
                  labelStyle: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold),
                  unselectedLabelStyle: const TextStyle(fontSize: 11.5),
                  tabs: const [
                    Tab(text: 'Grafika & Naqsh (Hatch)'),
                    Tab(text: 'Fizik & Issiqlik'),
                    Tab(text: 'Identifikatsiya & Smeta'),
                    Tab(text: 'Qo‘llanish (Usage)'),
                  ],
                ),
              ),
              Expanded(
                child: TabBarView(
                  controller: _editorSubTabController,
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
    );
  }

  Widget _buildGraphicsTab(ThemeData theme) {
    final colors = theme.colorScheme;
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
                              ? colors.primary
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
          const SizedBox(height: 12),

          // 2. Opacity Slider
          Row(
            children: [
              Text('Shaffoflik (Opacity):', style: theme.textTheme.bodySmall),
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
              Text(
                '${(_selectedMaterial.opacity * 100).round()}%',
                style: const TextStyle(fontSize: 11, fontFamily: 'monospace'),
              ),
            ],
          ),
          const Divider(height: 20),

          // 3. Pattern / Hatching Type Dropdown
          Text('Arxitektura shtrixi / Naqsh turi (Hatch Pattern):',
              style: theme.textTheme.labelMedium),
          const SizedBox(height: 6),
          DropdownButtonFormField<ArchitecturalPatternType>(
            isExpanded: true,
            value: _selectedMaterial.patternType,
            decoration: const InputDecoration(
              isDense: true,
              border: OutlineInputBorder(),
              contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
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

          if (_selectedMaterial.patternType != ArchitecturalPatternType.none) ...[
            const SizedBox(height: 12),

            // Pattern Color Row
            Row(
              children: [
                const Text('Naqsh rangi:', style: TextStyle(fontSize: 11.5)),
                const SizedBox(width: 8),
                ActionChip(
                  avatar: _selectedMaterial.patternColor == null
                      ? const Icon(Icons.check, size: 13)
                      : null,
                  label: const Text('Avto kontrast', style: TextStyle(fontSize: 10)),
                  onPressed: () {
                    setState(() {
                      _selectedMaterial = _selectedMaterial.copyWith(patternColor: null);
                      _saveCurrentMaterial();
                    });
                  },
                ),
                const SizedBox(width: 6),
                ..._kPatternColors.map((c) {
                  final isSel = _selectedMaterial.patternColor?.toARGB32() == c.toARGB32();
                  return InkWell(
                    onTap: () {
                      setState(() {
                        _selectedMaterial = _selectedMaterial.copyWith(patternColor: c);
                        _saveCurrentMaterial();
                      });
                    },
                    borderRadius: BorderRadius.circular(11),
                    child: Container(
                      width: 22,
                      height: 22,
                      margin: const EdgeInsets.symmetric(horizontal: 2.5),
                      decoration: BoxDecoration(
                        color: c,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: isSel ? colors.primary : Colors.black26,
                          width: isSel ? 2.5 : 1.0,
                        ),
                      ),
                    ),
                  );
                }),
              ],
            ),
            const SizedBox(height: 10),

            // Pattern Angle Rotation Slider & Quick Presets
            Row(
              children: [
                Text('Burchak (${_selectedMaterial.patternAngle.round()}°):',
                    style: const TextStyle(fontSize: 11.5)),
                Expanded(
                  child: Slider(
                    value: _selectedMaterial.patternAngle.clamp(0.0, 180.0),
                    min: 0.0,
                    max: 180.0,
                    divisions: 36,
                    label: '${_selectedMaterial.patternAngle.round()}°',
                    onChanged: (val) {
                      setState(() {
                        _selectedMaterial =
                            _selectedMaterial.copyWith(patternAngle: val);
                        _saveCurrentMaterial();
                      });
                    },
                  ),
                ),
                ...[0, 45, 90, 135].map((angle) {
                  return Padding(
                    padding: const EdgeInsets.only(left: 3),
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 5),
                      ),
                      onPressed: () {
                        setState(() {
                          _selectedMaterial = _selectedMaterial.copyWith(
                              patternAngle: angle.toDouble());
                          _saveCurrentMaterial();
                        });
                      },
                      child: Text('$angle°', style: const TextStyle(fontSize: 10)),
                    ),
                  );
                }),
              ],
            ),

            // Pattern Scale Slider
            Row(
              children: [
                Text('Naqsh zichligi (Scale): ${_selectedMaterial.patternScale.toStringAsFixed(1)}x',
                    style: theme.textTheme.bodySmall),
                Expanded(
                  child: Slider(
                    value: _selectedMaterial.patternScale.clamp(0.4, 2.5),
                    min: 0.4,
                    max: 2.5,
                    divisions: 14,
                    label: '${_selectedMaterial.patternScale.toStringAsFixed(1)}x',
                    onChanged: (val) {
                      setState(() {
                        _selectedMaterial =
                            _selectedMaterial.copyWith(patternScale: val);
                        _saveCurrentMaterial();
                      });
                    },
                  ),
                ),
              ],
            ),
          ],
          const Divider(height: 20),

          // PBR Roughness & Metallic
          Row(
            children: [
              const SizedBox(
                width: 120,
                child: Text('G‘adir-budurlik:', style: TextStyle(fontSize: 11)),
              ),
              Expanded(
                child: Slider(
                  value: _selectedMaterial.roughness.clamp(0.0, 1.0),
                  min: 0.0,
                  max: 1.0,
                  divisions: 10,
                  onChanged: (val) {
                    setState(() {
                      _selectedMaterial =
                          _selectedMaterial.copyWith(roughness: val);
                      _saveCurrentMaterial();
                    });
                  },
                ),
              ),
              Text(_selectedMaterial.roughness.toStringAsFixed(1),
                  style: const TextStyle(fontSize: 10.5, fontFamily: 'monospace')),
            ],
          ),
          Row(
            children: [
              const SizedBox(
                width: 120,
                child: Text('Metallik (Metallic):', style: TextStyle(fontSize: 11)),
              ),
              Expanded(
                child: Slider(
                  value: _selectedMaterial.metallic.clamp(0.0, 1.0),
                  min: 0.0,
                  max: 1.0,
                  divisions: 10,
                  onChanged: (val) {
                    setState(() {
                      _selectedMaterial =
                          _selectedMaterial.copyWith(metallic: val);
                      _saveCurrentMaterial();
                    });
                  },
                ),
              ),
              Text(_selectedMaterial.metallic.toStringAsFixed(1),
                  style: const TextStyle(fontSize: 10.5, fontFamily: 'monospace')),
            ],
          ),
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

          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _compressiveStrengthController,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Siqilish mustahkamligi (f_ck, MPa)',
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

          TextField(
            controller: _fireRatingController,
            decoration: const InputDecoration(
              labelText: 'Yong‘inga chidamlilik klassi (Fire Resistance)',
              border: OutlineInputBorder(),
              isDense: true,
            ),
            onChanged: (val) {
              _selectedMaterial =
                  _selectedMaterial.copyWith(fireResistanceClass: val);
              _saveCurrentMaterial();
            },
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
          Row(
            children: [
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
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: _mepSystemTypeController,
                  decoration: const InputDecoration(
                    labelText: 'MEP Tizim turi (System Type)',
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

          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _costController,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: 'Smeta narxi (so‘m/${_selectedMaterial.unitType})',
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
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: _nominalDiameterController,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Nominal diametr (Ø, mm)',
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
            ],
          ),
          const SizedBox(height: 12),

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

  // =========================================================================
  // TAB 3: Loyihadagi Materiallar (In-Use in Project)
  // =========================================================================
  Widget _buildProjectInUseTab(ThemeData theme) {
    final colors = theme.colorScheme;
    final allMaterials = _registry.getAllMaterials();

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
                  'Ushbu bo‘limda loyiha modelida ishlatilayotgan barcha materiallar ro‘yxati jamlangan.',
                  style: TextStyle(fontSize: 12, color: colors.onSurface),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        ...allMaterials.take(6).map((mat) {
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
