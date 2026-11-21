import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/presentation/design_system/arvela_tokens.dart';
import '../features/families/domain/document/family_document.dart';
import '../features/families/application/library/family_asset_file.dart';
import '../features/families/application/library/family_library_preferences.dart';
import '../features/families/infrastructure/library/family_file_store.dart';
import '../features/families/domain/geometry/family_geometry.dart';
import 'family_library_details_pane.dart';
import 'family_library_items.dart';

/// Result returned to the project placement flow.
///
/// Library browsing/editing remains inside this dialog; project mutation only
/// starts after the user explicitly chooses a family type and presses Place.
final class FamilyLibraryResult {
  const FamilyLibraryResult._({this.asset, this.browseFile = false});

  const FamilyLibraryResult.asset(FamilyAssetFile value) : this._(asset: value);

  const FamilyLibraryResult.browseFile() : this._(browseFile: true);

  final FamilyAssetFile? asset;
  final bool browseFile;
}

class FamilyLibraryDialog extends StatefulWidget {
  const FamilyLibraryDialog({
    super.key,
    required this.assets,
  });

  final List<FamilyAssetFile> assets;

  static Future<FamilyLibraryResult?> show(
    BuildContext context, {
    required List<FamilyAssetFile> assets,
  }) {
    return showDialog<FamilyLibraryResult>(
      context: context,
      builder: (_) => FamilyLibraryDialog(assets: assets),
    );
  }

  @override
  State<FamilyLibraryDialog> createState() => _FamilyLibraryDialogState();
}

enum _LibraryScope { all, favorites, recent }

enum _FamilyViewMode { grid, list }

class _FamilyLibraryDialogState extends State<FamilyLibraryDialog> {
  final TextEditingController _searchController = TextEditingController();
  final Map<String, FamilyEvaluatedMesh> _previewCache =
      <String, FamilyEvaluatedMesh>{};

  late List<FamilyAssetFile> _assets;
  FamilyCategory? _category;
  FamilyAssetFile? _selected;
  String? _selectedTypeId;
  _LibraryScope _scope = _LibraryScope.all;
  _FamilyViewMode _viewMode = _FamilyViewMode.grid;
  FamilyLibraryPreferences _preferences = const FamilyLibraryPreferences();
  bool _preferencesLoaded = false;
  final bool _refreshing = false;

  @override
  void initState() {
    super.initState();
    _assets = List<FamilyAssetFile>.of(widget.assets);
    if (_assets.isNotEmpty) _selectAsset(_assets.first, rebuild: false);
    unawaited(_loadPreferences());
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadPreferences() async {
    final preferences = await FamilyFileStore.loadLibraryPreferences();
    if (!mounted) return;
    setState(() {
      _preferences = preferences;
      _preferencesLoaded = true;
    });
  }

  List<FamilyAssetFile> get _visibleAssets {
    final query = _searchController.text.trim().toLowerCase();
    final recentRank = <String, int>{
      for (var index = 0; index < _preferences.recentFamilyIds.length; index++)
        _preferences.recentFamilyIds[index]: index,
    };
    final result = _assets.where((asset) {
      final document = asset.document;
      if (_category != null && document.category != _category) return false;
      switch (_scope) {
        case _LibraryScope.all:
          break;
        case _LibraryScope.favorites:
          if (!_preferences.isFavorite(document.id)) return false;
        case _LibraryScope.recent:
          if (!recentRank.containsKey(document.id)) return false;
      }
      if (query.isEmpty) return true;
      final haystack = <String>[
        document.name,
        document.description,
        document.category.name,
        _categoryLabel(document.category),
        for (final type in document.types) type.name,
        for (final parameter in document.parameters) parameter.label,
      ].join(' ').toLowerCase();
      return haystack.contains(query);
    }).toList(growable: false);

    result.sort((left, right) {
      if (_scope == _LibraryScope.recent) {
        final leftRank = recentRank[left.document.id] ?? 1 << 20;
        final rightRank = recentRank[right.document.id] ?? 1 << 20;
        if (leftRank != rightRank) return leftRank.compareTo(rightRank);
      }
      final leftFavorite = _preferences.isFavorite(left.document.id);
      final rightFavorite = _preferences.isFavorite(right.document.id);
      if (leftFavorite != rightFavorite) return leftFavorite ? -1 : 1;
      return left.document.name
          .toLowerCase()
          .compareTo(right.document.name.toLowerCase());
    });
    return result;
  }

  FamilyTypeDefinition? get _selectedType {
    final asset = _selected;
    if (asset == null || asset.document.types.isEmpty) return null;
    final id = _selectedTypeId;
    if (id != null) {
      for (final type in asset.document.types) {
        if (type.id == id) return type;
      }
    }
    return asset.document.types.first;
  }

  void _selectAsset(FamilyAssetFile asset, {bool rebuild = true}) {
    void apply() {
      _selected = asset;
      final preferred = asset.preferredTypeId;
      _selectedTypeId = asset.document.types.any((type) => type.id == preferred)
          ? preferred
          : asset.document.types.first.id;
    }

    if (rebuild) {
      setState(apply);
    } else {
      apply();
    }
  }

  void _setType(String? typeId) {
    if (typeId == null) return;
    setState(() => _selectedTypeId = typeId);
  }

  Future<void> _toggleFavorite(FamilyAssetFile asset) async {
    final next = _preferences.toggleFavorite(asset.document.id);
    if (mounted) setState(() => _preferences = next);
    await FamilyFileStore.saveLibraryPreferences(next);
  }

  Future<void> _placeSelected() async {
    final asset = _selected;
    final type = _selectedType;
    if (asset == null || type == null) return;

    final next = _preferences.recordRecent(asset.document.id);
    if (mounted) setState(() => _preferences = next);
    await FamilyFileStore.saveLibraryPreferences(next);
    if (!mounted) return;

    Navigator.of(context).pop(
      FamilyLibraryResult.asset(asset.withPreferredType(type)),
    );
  }

  FamilyEvaluatedMesh _meshFor(
    FamilyDocument document,
    FamilyTypeDefinition type,
  ) {
    final key = '${document.id}\u001f${type.id}\u001f${document.schemaVersion}';
    return _previewCache.putIfAbsent(
      key,
      () => FamilyGeometryEvaluator.evaluateMesh(document, type),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final assets = _visibleAssets;

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
      backgroundColor: isDark ? ArvelaColors.surfaceDark : ArvelaColors.surfaceLight,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(ArvelaRadius.md),
        side: BorderSide(
          color: isDark ? ArvelaColors.borderDark : ArvelaColors.borderLight,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1040, maxHeight: 720),
        child: Column(
          children: <Widget>[
            _buildHeader(context),
            Divider(
              height: 1,
              color: isDark ? ArvelaColors.borderDark : ArvelaColors.borderLight,
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final compact = constraints.maxWidth < 740;
                  if (compact) {
                    return Column(
                      children: <Widget>[
                        Expanded(child: _buildLibraryPane(context, assets)),
                        if (_selected != null) ...<Widget>[
                          Divider(
                            height: 1,
                            color: isDark
                                ? ArvelaColors.borderDark
                                : ArvelaColors.borderLight,
                          ),
                          SizedBox(
                            height: 290,
                            child: _buildDetails(context),
                          ),
                        ],
                      ],
                    );
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      // Left library pane gets main emphasis
                      Expanded(
                        child: _buildLibraryPane(context, assets),
                      ),
                      VerticalDivider(
                        width: 1,
                        color: isDark
                            ? ArvelaColors.borderDark
                            : ArvelaColors.borderLight,
                      ),
                      // Right details pane is slim and compact (~2x narrower)
                      SizedBox(
                        width: 320,
                        child: _buildDetails(context),
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 12, 14),
      child: Row(
        children: <Widget>[
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: isDark
                  ? ArvelaColors.surfaceDarkContainer
                  : ArvelaColors.primaryContainer,
              borderRadius: BorderRadius.circular(ArvelaRadius.sm),
            ),
            child: const Icon(
              Icons.inventory_2_outlined,
              color: ArvelaColors.primary,
              size: 20,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Text(
                  'Family Library',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.3,
                  ),
                ),
                Text(
                  '${_assets.length} reusable families · choose a family and type',
                  style: TextStyle(
                    fontSize: 12,
                    color: isDark ? ArvelaColors.slate400 : ArvelaColors.slate500,
                  ),
                ),
              ],
            ),
          ),
          if (_refreshing)
            const Padding(
              padding: EdgeInsets.only(right: 12),
              child: SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          OutlinedButton.icon(
            onPressed: _refreshing
                ? null
                : () => Navigator.of(context).pop(
                      const FamilyLibraryResult.browseFile(),
                    ),
            style: OutlinedButton.styleFrom(
              foregroundColor: isDark ? ArvelaColors.slate200 : ArvelaColors.slate800,
              side: BorderSide(
                color: isDark ? ArvelaColors.borderDark : ArvelaColors.borderLight,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(ArvelaRadius.sm),
              ),
            ),
            icon: const Icon(Icons.file_open_outlined, size: 18),
            label: const Text('Import family', style: TextStyle(fontSize: 13)),
          ),
          const SizedBox(width: 8),
          IconButton(
            tooltip: 'Close',
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.close, size: 20),
          ),
        ],
      ),
    );
  }

  Widget _buildLibraryPane(
    BuildContext context,
    List<FamilyAssetFile> assets,
  ) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final hasActiveFilter = _category != null || _scope != _LibraryScope.all;

    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
          child: Row(
            children: <Widget>[
              Expanded(
                child: TextField(
                  controller: _searchController,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: 'Search families, types or parameters',
                    prefixIcon: const Icon(Icons.search, size: 20),
                    suffixIcon: _searchController.text.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Clear search',
                            icon: const Icon(Icons.close, size: 18),
                            onPressed: () {
                              _searchController.clear();
                              setState(() {});
                            },
                          ),
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(ArvelaRadius.sm),
                      borderSide: BorderSide(
                        color:
                            isDark ? ArvelaColors.borderDark : ArvelaColors.borderLight,
                      ),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(ArvelaRadius.sm),
                      borderSide: BorderSide(
                        color:
                            isDark ? ArvelaColors.borderDark : ArvelaColors.borderLight,
                      ),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(ArvelaRadius.sm),
                      borderSide:
                          const BorderSide(color: ArvelaColors.primary, width: 1.5),
                    ),
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              _buildFilterMenuButton(context, isDark, hasActiveFilter),
              const SizedBox(width: 6),
              _buildViewModeToggle(context, isDark),
            ],
          ),
        ),
        if (hasActiveFilter) ...<Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 6),
            child: Row(
              children: <Widget>[
                if (_scope != _LibraryScope.all) ...<Widget>[
                  Chip(
                    avatar: Icon(
                      _scope == _LibraryScope.favorites ? Icons.star : Icons.history,
                      size: 14,
                      color: ArvelaColors.primary,
                    ),
                    label: Text(
                      _scope == _LibraryScope.favorites ? 'Favorites' : 'Recent',
                      style: const TextStyle(fontSize: 12),
                    ),
                    onDeleted: () => setState(() => _scope = _LibraryScope.all),
                    deleteIconColor:
                        isDark ? ArvelaColors.slate400 : ArvelaColors.slate500,
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  const SizedBox(width: 6),
                ],
                if (_category != null) ...<Widget>[
                  Chip(
                    avatar: Icon(
                      _categoryIcon(_category!),
                      size: 14,
                      color: ArvelaColors.primary,
                    ),
                    label: Text(
                      _categoryLabel(_category!),
                      style: const TextStyle(fontSize: 12),
                    ),
                    onDeleted: () => setState(() => _category = null),
                    deleteIconColor:
                        isDark ? ArvelaColors.slate400 : ArvelaColors.slate500,
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  const SizedBox(width: 6),
                ],
                TextButton(
                  onPressed: () => setState(() {
                    _scope = _LibraryScope.all;
                    _category = null;
                  }),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  child: const Text('Reset', style: TextStyle(fontSize: 11)),
                ),
              ],
            ),
          ),
        ],
        Expanded(
          child: assets.isEmpty
              ? EmptyLibraryState(
                  preferencesLoaded: _preferencesLoaded,
                  onClear: () {
                    _searchController.clear();
                    setState(() {
                      _category = null;
                      _scope = _LibraryScope.all;
                    });
                  },
                )
              : _viewMode == _FamilyViewMode.list
                  ? ListView.builder(
                      padding: const EdgeInsets.fromLTRB(14, 4, 14, 14),
                      itemCount: assets.length,
                      itemBuilder: (context, index) {
                        final asset = assets[index];
                        return FamilyListTile(
                          asset: asset,
                          selected: _selected?.document.id == asset.document.id,
                          favorite: _preferences.isFavorite(asset.document.id),
                          onTap: () => _selectAsset(asset),
                          onFavorite: () => unawaited(_toggleFavorite(asset)),
                        );
                      },
                    )
                  : LayoutBuilder(
                      builder: (context, constraints) {
                        final cols = constraints.maxWidth < 460 ? 2 : 3;
                        return GridView.builder(
                          padding: const EdgeInsets.fromLTRB(14, 4, 14, 14),
                          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: cols,
                            mainAxisExtent: 172,
                            crossAxisSpacing: 10,
                            mainAxisSpacing: 10,
                          ),
                          itemCount: assets.length,
                          itemBuilder: (context, index) {
                            final asset = assets[index];
                            final type = asset.document.types.first;
                            return FamilyCard(
                              asset: asset,
                              mesh: _meshFor(asset.document, type),
                              selected:
                                  _selected?.document.id == asset.document.id,
                              favorite:
                                  _preferences.isFavorite(asset.document.id),
                              onTap: () => _selectAsset(asset),
                              onFavorite: () => unawaited(_toggleFavorite(asset)),
                            );
                          },
                        );
                      },
                    ),
        ),
      ],
    );
  }

  Widget _buildViewModeToggle(BuildContext context, bool isDark) {
    final isGrid = _viewMode == _FamilyViewMode.grid;
    return Tooltip(
      message: isGrid ? 'Ro‘yxat ko‘rinishi (List)' : 'Kataklar ko‘rinishi (Grid)',
      child: InkWell(
        onTap: () => setState(() {
          _viewMode = isGrid ? _FamilyViewMode.list : _FamilyViewMode.grid;
        }),
        borderRadius: BorderRadius.circular(ArvelaRadius.sm),
        child: Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            color: isDark
                ? ArvelaColors.surfaceDarkContainer
                : ArvelaColors.slate100,
            borderRadius: BorderRadius.circular(ArvelaRadius.sm),
            border: Border.all(
              color: isDark ? ArvelaColors.borderDark : ArvelaColors.borderLight,
            ),
          ),
          child: Icon(
            isGrid ? Icons.view_list_outlined : Icons.grid_view_outlined,
            size: 20,
            color: isDark ? ArvelaColors.slate300 : ArvelaColors.slate700,
          ),
        ),
      ),
    );
  }

  PopupMenuItem<String> _compactFilterItem({
    required String value,
    required String label,
    required bool isChecked,
    IconData? icon,
  }) {
    return PopupMenuItem<String>(
      value: value,
      height: 28,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Row(
        children: <Widget>[
          SizedBox(
            width: 16,
            child: isChecked
                ? const Icon(Icons.check, size: 14, color: ArvelaColors.primary)
                : null,
          ),
          const SizedBox(width: 6),
          if (icon != null) ...<Widget>[
            Icon(icon, size: 15, color: ArvelaColors.slate500),
            const SizedBox(width: 6),
          ],
          Expanded(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: isChecked ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterMenuButton(
    BuildContext context,
    bool isDark,
    bool hasActiveFilter,
  ) {
    return PopupMenuButton<String>(
      tooltip: 'Filter families',
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(ArvelaRadius.sm),
        side: BorderSide(
          color: isDark ? ArvelaColors.borderDark : ArvelaColors.borderLight,
        ),
      ),
      icon: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: hasActiveFilter
              ? ArvelaColors.primary.withValues(alpha: 0.12)
              : (isDark
                  ? ArvelaColors.surfaceDarkContainer
                  : ArvelaColors.slate100),
          borderRadius: BorderRadius.circular(ArvelaRadius.sm),
          border: Border.all(
            color: hasActiveFilter
                ? ArvelaColors.primary
                : (isDark ? ArvelaColors.borderDark : ArvelaColors.borderLight),
          ),
        ),
        child: Stack(
          alignment: Alignment.center,
          children: <Widget>[
            Icon(
              Icons.tune,
              size: 19,
              color: hasActiveFilter
                  ? ArvelaColors.primary
                  : (isDark ? ArvelaColors.slate300 : ArvelaColors.slate700),
            ),
            if (hasActiveFilter)
              Positioned(
                top: 7,
                right: 7,
                child: Container(
                  width: 6,
                  height: 6,
                  decoration: const BoxDecoration(
                    color: ArvelaColors.primary,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
          ],
        ),
      ),
      itemBuilder: (context) => <PopupMenuEntry<String>>[
        const PopupMenuItem<String>(
          enabled: false,
          height: 20,
          padding: EdgeInsets.symmetric(horizontal: 10),
          child: Text(
            'SCOPE',
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.8,
              color: ArvelaColors.slate500,
            ),
          ),
        ),
        _compactFilterItem(
          value: 'scope:all',
          label: 'All families',
          isChecked: _scope == _LibraryScope.all,
        ),
        _compactFilterItem(
          value: 'scope:favorites',
          label: 'Favorites',
          isChecked: _scope == _LibraryScope.favorites,
        ),
        _compactFilterItem(
          value: 'scope:recent',
          label: 'Recent',
          isChecked: _scope == _LibraryScope.recent,
        ),
        const PopupMenuDivider(height: 6),
        const PopupMenuItem<String>(
          enabled: false,
          height: 20,
          padding: EdgeInsets.symmetric(horizontal: 10),
          child: Text(
            'CATEGORY',
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.8,
              color: ArvelaColors.slate500,
            ),
          ),
        ),
        _compactFilterItem(
          value: 'cat:all',
          label: 'All categories',
          isChecked: _category == null,
        ),
        for (final cat in FamilyCategory.values)
          _compactFilterItem(
            value: 'cat:${cat.name}',
            label: _categoryLabel(cat),
            isChecked: _category == cat,
            icon: _categoryIcon(cat),
          ),
      ],
      onSelected: (value) {
        setState(() {
          if (value.startsWith('scope:')) {
            final scopeName = value.substring(6);
            _scope = switch (scopeName) {
              'favorites' => _LibraryScope.favorites,
              'recent' => _LibraryScope.recent,
              _ => _LibraryScope.all,
            };
          } else if (value.startsWith('cat:')) {
            final catName = value.substring(4);
            if (catName == 'all') {
              _category = null;
            } else {
              _category = FamilyCategory.values.firstWhere(
                (c) => c.name == catName,
                orElse: () => _category ?? FamilyCategory.genericModel,
              );
            }
          }
        });
      },
    );
  }

  Widget _buildDetails(BuildContext context) {
    final asset = _selected;
    final type = _selectedType;
    if (asset == null || type == null) return const NoSelectionState();
    final document = asset.document;
    final mesh = _meshFor(document, type);

    return FamilyLibraryDetailsPane(
      asset: asset,
      type: type,
      mesh: mesh,
      isFavorite: _preferences.isFavorite(document.id),
      onToggleFavorite: () => unawaited(_toggleFavorite(asset)),
      onTypeChanged: _setType,
      onPlace: _placeSelected,
      refreshing: _refreshing,
    );
  }
}


String _categoryLabel(FamilyCategory category) => familyCategoryLabel(category);

IconData _categoryIcon(FamilyCategory category) => familyCategoryIcon(category);

