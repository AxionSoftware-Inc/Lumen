// ignore_for_file: invalid_use_of_protected_member

part of 'bim_material_manager_dialog.dart';

extension _BimMaterialManagerLibraryPart on _BimMaterialManagerDialogState {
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
}
