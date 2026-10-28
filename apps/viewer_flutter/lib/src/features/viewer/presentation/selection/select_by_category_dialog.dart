import 'package:flutter/material.dart';
import '../../../../core/application/render_scene/render_scene_models.dart';

/// Scope for category selection.
enum CategorySelectionScope {
  activeLevel,
  allLevels,
}

/// Information about a family/type within a category.
class _FamilyTypeInfo {
  _FamilyTypeInfo({required this.name});
  final String name;
  final List<int> elementIds = <int>[];
}

/// Information about an element category in the scene.
class _CategoryGroupInfo {
  _CategoryGroupInfo({
    required this.kind,
    required this.displayNameUz,
    required this.icon,
  });

  final String kind;
  final String displayNameUz;
  final IconData icon;
  final List<int> elementIds = <int>[];
  final Map<String, _FamilyTypeInfo> familyTypes = <String, _FamilyTypeInfo>{};
}

/// Dialog allowing the user to select elements by category or specific family/type.
class SelectByCategoryDialog extends StatefulWidget {
  const SelectByCategoryDialog({
    super.key,
    required this.scene,
    this.activeLevelId,
    required this.currentSelectedIds,
  });

  final RenderScene scene;
  final int? activeLevelId;
  final Set<String> currentSelectedIds;

  static Future<Set<String>?> show({
    required BuildContext context,
    required RenderScene scene,
    int? activeLevelId,
    required Set<String> currentSelectedIds,
  }) {
    return showDialog<Set<String>>(
      context: context,
      builder: (context) => SelectByCategoryDialog(
        scene: scene,
        activeLevelId: activeLevelId,
        currentSelectedIds: currentSelectedIds,
      ),
    );
  }

  @override
  State<SelectByCategoryDialog> createState() => _SelectByCategoryDialogState();
}

class _SelectByCategoryDialogState extends State<SelectByCategoryDialog> {
  CategorySelectionScope _scope = CategorySelectionScope.activeLevel;
  String _filter = '';
  late Set<String> _selectedIds;

  @override
  void initState() {
    super.initState();
    _selectedIds = Set<String>.from(widget.currentSelectedIds);
    if (widget.activeLevelId == null) {
      _scope = CategorySelectionScope.allLevels;
    }
  }

  static IconData _iconForKind(String kind) {
    return switch (kind.toLowerCase()) {
      'wall' => Icons.view_quilt_outlined,
      'door' => Icons.door_front_door_outlined,
      'window' => Icons.window_outlined,
      'floor' || 'slab' => Icons.layers_outlined,
      'ceiling' => Icons.border_top_outlined,
      'roof' => Icons.roofing_outlined,
      'column' => Icons.view_column_outlined,
      'beam' => Icons.horizontal_rule_outlined,
      'stair' => Icons.stairs_outlined,
      'room' => Icons.meeting_room_outlined,
      'familyproxy' => Icons.widgets_outlined,
      _ => Icons.category_outlined,
    };
  }

  static String _displayNameUz(String kind) {
    return switch (kind.toLowerCase()) {
      'wall' => 'Devorlar (Walls)',
      'door' => 'Eshiklar (Doors)',
      'window' => 'Derazalar (Windows)',
      'floor' => 'Pol / Plitalar (Floors)',
      'slab' => 'Plitalar (Slabs)',
      'ceiling' => 'Shiftlar (Ceilings)',
      'roof' => 'Tomlar (Roofs)',
      'column' => 'Ustunlar (Columns)',
      'beam' => 'To\'sinlar (Beams)',
      'stair' => 'Zinalar (Stairs)',
      'room' => 'Xonalar (Rooms)',
      'familyproxy' => 'Family obyektlari (Components)',
      _ => '$kind (Elements)',
    };
  }

  List<_CategoryGroupInfo> _computeCategories() {
    final groups = <String, _CategoryGroupInfo>{};

    for (final obj in widget.scene.objects) {
      if (!obj.selectable || obj.elementId == null) continue;

      if (_scope == CategorySelectionScope.activeLevel &&
          widget.activeLevelId != null &&
          obj.levelId != widget.activeLevelId) {
        continue;
      }

      final kind = obj.kind;
      final group = groups.putIfAbsent(
        kind,
        () => _CategoryGroupInfo(
          kind: kind,
          displayNameUz: _displayNameUz(kind),
          icon: _iconForKind(kind),
        ),
      );

      final eid = obj.elementId!;
      group.elementIds.add(eid);

      // Extract family / type name
      String typeName = 'Standart';
      final meta = obj.metadata;
      if (meta['family'] != null && meta['family'].toString().isNotEmpty) {
        typeName = meta['family'].toString();
      } else if (meta['wall_type'] != null &&
          meta['wall_type'].toString().isNotEmpty) {
        typeName = meta['wall_type'].toString();
      } else if (meta['type'] != null && meta['type'].toString().isNotEmpty) {
        typeName = meta['type'].toString();
      } else if (meta['name'] != null && meta['name'].toString().isNotEmpty) {
        typeName = meta['name'].toString();
      }

      final typeInfo = group.familyTypes.putIfAbsent(
        typeName,
        () => _FamilyTypeInfo(name: typeName),
      );
      typeInfo.elementIds.add(eid);
    }

    final result = groups.values.toList()
      ..sort((a, b) => b.elementIds.length.compareTo(a.elementIds.length));
    return result;
  }

  void _selectIds(Iterable<int> ids, {bool append = false}) {
    setState(() {
      if (!append) _selectedIds.clear();
      for (final id in ids) {
        _selectedIds.add(id.toString());
      }
    });
  }

  void _clearSelection() {
    setState(() {
      _selectedIds.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final categories = _computeCategories();
    final activeLevel = widget.scene.levels
        .where((l) => l.levelId == widget.activeLevelId)
        .firstOrNull;

    final filtered = categories.where((cat) {
      if (_filter.isEmpty) return true;
      final q = _filter.toLowerCase();
      if (cat.displayNameUz.toLowerCase().contains(q)) return true;
      if (cat.kind.toLowerCase().contains(q)) return true;
      return cat.familyTypes.keys.any((k) => k.toLowerCase().contains(q));
    }).toList();

    return AlertDialog(
      title: Row(
        children: <Widget>[
          Icon(Icons.category_outlined, color: theme.colorScheme.primary),
          const SizedBox(width: 10),
          const Expanded(
            child: Text(
              'Kategoriya bo\'yicha tanlash',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            // Scope switcher: Active level vs All levels
            SegmentedButton<CategorySelectionScope>(
              segments: <ButtonSegment<CategorySelectionScope>>[
                ButtonSegment<CategorySelectionScope>(
                  value: CategorySelectionScope.activeLevel,
                  enabled: widget.activeLevelId != null,
                  label: Text(
                    activeLevel != null
                        ? 'Faol qavat (${activeLevel.name})'
                        : 'Faol qavat',
                  ),
                  icon: const Icon(Icons.layers_outlined, size: 16),
                ),
                const ButtonSegment<CategorySelectionScope>(
                  value: CategorySelectionScope.allLevels,
                  label: Text('Barcha qavatlar'),
                  icon: Icon(Icons.apartment, size: 16),
                ),
              ],
              selected: <CategorySelectionScope>{_scope},
              onSelectionChanged: (Set<CategorySelectionScope> newSelection) {
                setState(() {
                  _scope = newSelection.first;
                });
              },
            ),
            const SizedBox(height: 10),

            // Search filter
            TextField(
              decoration: const InputDecoration(
                hintText: 'Kategoriya yoki Family qidirish...',
                prefixIcon: Icon(Icons.search, size: 18),
                isDense: true,
                contentPadding:
                    EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                border: OutlineInputBorder(),
              ),
              onChanged: (val) => setState(() => _filter = val),
            ),
            const SizedBox(height: 10),

            // Selection status
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: <Widget>[
                Text(
                  'Belgilangan: ${_selectedIds.length} ta element',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: _selectedIds.isNotEmpty
                        ? theme.colorScheme.primary
                        : theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                if (_selectedIds.isNotEmpty)
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: _clearSelection,
                    icon: const Icon(Icons.clear, size: 16),
                    label: const Text('Tozalash'),
                  ),
              ],
            ),
            const SizedBox(height: 6),

            // Category list
            Flexible(
              child: Container(
                constraints: const BoxConstraints(maxHeight: 340),
                decoration: BoxDecoration(
                  border: Border.all(color: theme.colorScheme.outlineVariant),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: filtered.isEmpty
                    ? const Center(
                        child: Padding(
                          padding: EdgeInsets.all(24.0),
                          child: Text('Hech qanday element topilmadi'),
                        ),
                      )
                    : ListView.separated(
                        shrinkWrap: true,
                        itemCount: filtered.length,
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (context, index) {
                          final cat = filtered[index];
                          final isAllSelected = cat.elementIds.isNotEmpty &&
                              cat.elementIds.every(
                                (id) => _selectedIds.contains(id.toString()),
                              );

                          return ExpansionTile(
                            leading: Icon(cat.icon,
                                color: theme.colorScheme.primary),
                            title: Row(
                              children: <Widget>[
                                Expanded(
                                  child: Text(
                                    cat.displayNameUz,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                      fontSize: 14,
                                    ),
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: isAllSelected
                                        ? theme.colorScheme.primaryContainer
                                        : theme.colorScheme
                                            .surfaceContainerHighest,
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Text(
                                    '${cat.elementIds.length} ta',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                      color: isAllSelected
                                          ? theme
                                              .colorScheme.onPrimaryContainer
                                          : theme.colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            trailing: OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 2),
                              ),
                              onPressed: () => _selectIds(cat.elementIds),
                              child: Text(
                                isAllSelected
                                    ? 'Tanlangan'
                                    : 'Barchasini tanlash',
                                style: const TextStyle(fontSize: 12),
                              ),
                            ),
                            children: <Widget>[
                              for (final entry in cat.familyTypes.entries)
                                ListTile(
                                  dense: true,
                                  contentPadding: const EdgeInsets.only(
                                      left: 48, right: 16),
                                  title: Text(
                                    entry.key,
                                    style: const TextStyle(fontSize: 13),
                                  ),
                                  subtitle: Text(
                                    '${entry.value.elementIds.length} ta obyekt',
                                    style: const TextStyle(fontSize: 11),
                                  ),
                                  trailing: TextButton(
                                    style: TextButton.styleFrom(
                                      visualDensity: VisualDensity.compact,
                                    ),
                                    onPressed: () => _selectIds(
                                        entry.value.elementIds,
                                        append: false),
                                    child: const Text('Faqat shuni tanlash'),
                                  ),
                                ),
                            ],
                          );
                        },
                      ),
              ),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Bekor qilish'),
        ),
        FilledButton.icon(
          icon: const Icon(Icons.check, size: 18),
          label: Text('Tanlash (${_selectedIds.length})'),
          onPressed: () => Navigator.of(context).pop(_selectedIds),
        ),
      ],
    );
  }
}
