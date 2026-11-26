import 'package:flutter/material.dart';

import '../../core/application/render_scene/render_scene_models.dart';
import '../object_pattern_style/object_pattern_inspector_card.dart';
import '../object_pattern_style/pattern_type.dart';
import 'bim_material_models.dart';
import 'bim_material_preview.dart';
import 'bim_material_registry.dart';

part 'bim_material_library_tab.dart';
part 'bim_material_editor_tab.dart';
part 'bim_material_in_use_tab.dart';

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
    this.currentScene,
    this.onApplyToElement,
  });

  final int? initialMaterialId;
  final int? selectedObjectId;
  final String? selectedObjectKind;
  final String? selectedObjectName;
  final RenderScene? currentScene;
  final Future<void> Function(BimMaterialDefinition material)? onApplyToElement;

  static Future<BimMaterialDefinition?> show(
    BuildContext context, {
    int? initialMaterialId,
    int? selectedObjectId,
    String? selectedObjectKind,
    String? selectedObjectName,
    RenderScene? currentScene,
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
        currentScene: currentScene,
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

    if (widget.currentScene != null) {
      _registry.syncWithSceneMaterials(widget.currentScene!.materials);
    }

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
              // 1. Compact Unified Header & Segmented TabBar
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                decoration: BoxDecoration(
                  color: colors.surfaceContainerHighest.withValues(alpha: 0.35),
                  borderRadius:
                      const BorderRadius.vertical(top: Radius.circular(16)),
                  border: Border(
                    bottom: BorderSide(
                      color: colors.outlineVariant.withValues(alpha: 0.5),
                    ),
                  ),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        color: colors.primary,
                        borderRadius: BorderRadius.circular(7),
                      ),
                      alignment: Alignment.center,
                      child: const Icon(
                        Icons.texture,
                        size: 16,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'Materiallar',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                        fontSize: 13.5,
                      ),
                    ),
                    if (widget.selectedObjectId != null) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: colors.primaryContainer.withValues(alpha: 0.8),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: colors.primary.withValues(alpha: 0.3),
                          ),
                        ),
                        child: Text(
                          'Obyekt: ${widget.selectedObjectKind ?? "Tanlangan"} #${widget.selectedObjectId}',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.bold,
                            color: colors.onPrimaryContainer,
                          ),
                        ),
                      ),
                    ],
                    const Spacer(),

                    // Compact Pill-style Tabs
                    Container(
                      height: 32,
                      padding: const EdgeInsets.all(2),
                      decoration: BoxDecoration(
                        color: colors.surface,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: colors.outlineVariant.withValues(alpha: 0.45),
                        ),
                      ),
                      child: TabBar(
                        controller: _mainTabController,
                        isScrollable: true,
                        tabAlignment: TabAlignment.center,
                        indicatorSize: TabBarIndicatorSize.tab,
                        dividerColor: Colors.transparent,
                        indicator: BoxDecoration(
                          color: colors.primary,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        labelColor: Colors.white,
                        unselectedLabelColor: colors.onSurfaceVariant,
                        labelPadding:
                            const EdgeInsets.symmetric(horizontal: 10),
                        labelStyle: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.bold,
                        ),
                        unselectedLabelStyle: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w500,
                        ),
                        tabs: const [
                          Tab(
                            height: 28,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.grid_view_rounded, size: 14),
                                SizedBox(width: 5),
                                Text('Kutubxona'),
                              ],
                            ),
                          ),
                          Tab(
                            height: 28,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.edit_note_rounded, size: 16),
                                SizedBox(width: 5),
                                Text('Tahrirlash'),
                              ],
                            ),
                          ),
                          Tab(
                            height: 28,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.layers_outlined, size: 14),
                                SizedBox(width: 5),
                                Text('Loyihada'),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(width: 8),
                    IconButton(
                      tooltip: 'Yopish',
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.all(4),
                      constraints: const BoxConstraints(),
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: () => Navigator.of(context).pop(),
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
}
