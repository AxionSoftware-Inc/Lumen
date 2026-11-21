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
        // Compact Search & Action bar (Search + Filter Menu + New Material)
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: colors.surface,
            border: Border(
              bottom: BorderSide(
                color: colors.outlineVariant.withValues(alpha: 0.4),
              ),
            ),
          ),
          child: Row(
            children: [
              // Search field
              Expanded(
                child: SizedBox(
                  height: 34,
                  child: TextField(
                    controller: _searchController,
                    style: const TextStyle(fontSize: 12),
                    decoration: InputDecoration(
                      hintText: 'Qidirish...',
                      prefixIcon: const Icon(Icons.search, size: 16),
                      suffixIcon: _searchQuery.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.clear, size: 14),
                              padding: EdgeInsets.zero,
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
              ),
              const SizedBox(width: 8),

              // Filter Dropdown / Menu Button next to Search and New Material
              _buildCompactFilterButton(colors),

              const SizedBox(width: 8),

              // New Material Button
              SizedBox(
                height: 34,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  icon: const Icon(Icons.add, size: 15),
                  label: const Text('Yangi material', style: TextStyle(fontSize: 11.5)),
                  onPressed: _createNewMaterial,
                ),
              ),
            ],
          ),
        ),

        // Material cards grid (Clean Swatch Tiles)
        Expanded(
          child: filteredMaterials.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.inventory_2_outlined,
                        size: 36,
                        color: colors.onSurfaceVariant.withValues(alpha: 0.5),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Mos keladigan materiallar topilmadi',
                        style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
                      ),
                    ],
                  ),
                )
              : GridView.builder(
                  padding: const EdgeInsets.all(10),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 160,
                    mainAxisExtent: 115,
                    crossAxisSpacing: 8,
                    mainAxisSpacing: 8,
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
                      onLongPress: () => _showMaterialContextMenu(mat),
                      onSecondaryTap: () => _showMaterialContextMenu(mat),
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: isSelected
                                ? colors.primary
                                : colors.outlineVariant.withValues(alpha: 0.55),
                            width: isSelected ? 2.5 : 1.0,
                          ),
                          boxShadow: isSelected
                              ? [
                                  BoxShadow(
                                    color: colors.primary.withValues(alpha: 0.25),
                                    blurRadius: 6,
                                    offset: const Offset(0, 2),
                                  ),
                                ]
                              : null,
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            // Visual Surface Preview with built-in pattern label (g'isht, shtrix...)
                            Positioned.fill(
                              child: BimMaterialPreviewWidget(
                                material: mat,
                                height: double.infinity,
                              ),
                            ),

                            // Discipline Badge (Top-Right)
                            Positioned(
                              top: 4,
                              right: 4,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 4.5, vertical: 1.5),
                                decoration: BoxDecoration(
                                  color: mat.disciplineBadgeColor,
                                  borderRadius: BorderRadius.circular(3),
                                  boxShadow: const [
                                    BoxShadow(color: Colors.black26, blurRadius: 2),
                                  ],
                                ),
                                child: Text(
                                  mat.disciplineBadge,
                                  style: const TextStyle(
                                    fontSize: 8.5,
                                    fontWeight: FontWeight.bold,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ),

                            // Selection Indicator (Top-Left)
                            if (isSelected)
                              Positioned(
                                top: 4,
                                left: 4,
                                child: Container(
                                  padding: const EdgeInsets.all(2.5),
                                  decoration: BoxDecoration(
                                    color: colors.primary,
                                    shape: BoxShape.circle,
                                    boxShadow: const [
                                      BoxShadow(color: Colors.black26, blurRadius: 2),
                                    ],
                                  ),
                                  child: const Icon(
                                    Icons.check,
                                    size: 11,
                                    color: Colors.white,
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

  /// Compact Filter button placed directly between Search and New Material.
  Widget _buildCompactFilterButton(ColorScheme colors) {
    final hasActiveFilter =
        _selectedDisciplineFilter != null || _selectedCategory != 'Barchasi';

    String filterLabel = 'Filtr';
    if (_selectedDisciplineFilter != null && _selectedCategory != 'Barchasi') {
      filterLabel =
          '${_selectedDisciplineFilter!.name.toUpperCase()}, $_selectedCategory';
    } else if (_selectedDisciplineFilter != null) {
      filterLabel = _selectedDisciplineFilter!.name.toUpperCase();
    } else if (_selectedCategory != 'Barchasi') {
      filterLabel = _selectedCategory;
    }

    return SizedBox(
      height: 34,
      child: MenuAnchor(
        builder: (context, controller, child) {
          return OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              backgroundColor: hasActiveFilter
                  ? colors.primaryContainer.withValues(alpha: 0.5)
                  : null,
              side: BorderSide(
                color: hasActiveFilter
                    ? colors.primary
                    : colors.outlineVariant.withValues(alpha: 0.6),
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            icon: Badge(
              isLabelVisible: hasActiveFilter,
              smallSize: 6,
              child: Icon(
                Icons.filter_list_rounded,
                size: 15,
                color: hasActiveFilter ? colors.primary : colors.onSurfaceVariant,
              ),
            ),
            label: Text(
              filterLabel,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: hasActiveFilter ? FontWeight.bold : FontWeight.normal,
                color: hasActiveFilter ? colors.primary : colors.onSurface,
              ),
            ),
            onPressed: () {
              if (controller.isOpen) {
                controller.close();
              } else {
                controller.open();
              }
            },
          );
        },
        menuChildren: [
          SubmenuButton(
            menuChildren: [
              MenuItemButton(
                leadingIcon: _selectedDisciplineFilter == null
                    ? const Icon(Icons.check, size: 16)
                    : const SizedBox(width: 16),
                child: const Text('Barchasi'),
                onPressed: () => setState(() => _selectedDisciplineFilter = null),
              ),
              MenuItemButton(
                leadingIcon: _selectedDisciplineFilter ==
                        BimMaterialDiscipline.architecture
                    ? const Icon(Icons.check, size: 16)
                    : const SizedBox(width: 16),
                child: const Text('Me\'moriy (AR)'),
                onPressed: () => setState(
                    () => _selectedDisciplineFilter = BimMaterialDiscipline.architecture),
              ),
              MenuItemButton(
                leadingIcon:
                    _selectedDisciplineFilter == BimMaterialDiscipline.structure
                        ? const Icon(Icons.check, size: 16)
                        : const SizedBox(width: 16),
                child: const Text('Konstruksiya (STR)'),
                onPressed: () => setState(
                    () => _selectedDisciplineFilter = BimMaterialDiscipline.structure),
              ),
              MenuItemButton(
                leadingIcon: _selectedDisciplineFilter == BimMaterialDiscipline.mep
                    ? const Icon(Icons.check, size: 16)
                    : const SizedBox(width: 16),
                child: const Text('Muhandislik (MEP)'),
                onPressed: () => setState(
                    () => _selectedDisciplineFilter = BimMaterialDiscipline.mep),
              ),
            ],
            child: const Text('Soha bo‘yicha'),
          ),
          SubmenuButton(
            menuChildren: _registry.getAllCategories().map((cat) {
              return MenuItemButton(
                leadingIcon: _selectedCategory == cat
                    ? const Icon(Icons.check, size: 16)
                    : const SizedBox(width: 16),
                child: Text(cat),
                onPressed: () => setState(() => _selectedCategory = cat),
              );
            }).toList(),
            child: const Text('Kategoriya bo‘yicha'),
          ),
          if (hasActiveFilter) ...[
            const Divider(height: 1),
            MenuItemButton(
              leadingIcon:
                  const Icon(Icons.clear_all, size: 16, color: Colors.red),
              child:
                  const Text('Filtrni tozalash', style: TextStyle(color: Colors.red)),
              onPressed: () => setState(() {
                _selectedDisciplineFilter = null;
                _selectedCategory = 'Barchasi';
              }),
            ),
          ],
        ],
      ),
    );
  }

  /// Action menu triggered on long-press or right-click on any material tile.
  void _showMaterialContextMenu(BimMaterialDefinition mat) {
    final colors = Theme.of(context).colorScheme;
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return Container(
          margin: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.2),
                blurRadius: 18,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Material(
            color: colors.surface,
            borderRadius: BorderRadius.circular(16),
            clipBehavior: Clip.antiAlias,
            child: SafeArea(
              child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 34,
                        height: 34,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: BimMaterialPreviewWidget(material: mat, height: 34),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              mat.name,
                              style: const TextStyle(
                                  fontWeight: FontWeight.bold, fontSize: 13.5),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              '${mat.disciplineLabel} · ${mat.category} · ${mat.densityKgM3.round()} kg/m³',
                              style: TextStyle(
                                  fontSize: 10.5, color: colors.onSurfaceVariant),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  dense: true,
                  leading: Icon(Icons.edit_outlined, color: colors.primary, size: 20),
                  title: const Text('Tahrirlash', style: TextStyle(fontSize: 13)),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    setState(() {
                      _selectedMaterial = mat;
                      _updateControllersFromSelected();
                      _mainTabController.animateTo(1);
                    });
                  },
                ),
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.copy_outlined, size: 20),
                  title: const Text('Nusxa olish (Dublikat)',
                      style: TextStyle(fontSize: 13)),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    _duplicateMaterial(mat);
                  },
                ),
                ListTile(
                  dense: true,
                  leading: Icon(Icons.delete_outline, color: colors.error, size: 20),
                  title: Text('O‘chirish',
                      style: TextStyle(color: colors.error, fontSize: 13)),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    _deleteMaterial(mat);
                  },
                ),
                const SizedBox(height: 4),
              ],
            ),
          ),
        ),
      );
    },
  );
}
}
