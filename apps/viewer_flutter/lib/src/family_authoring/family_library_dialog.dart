import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/presentation/design_system/arvela_tokens.dart';
import '../features/families/domain/document/family_document.dart';
import '../features/families/application/library/family_asset_file.dart';
import '../features/families/application/library/family_library_preferences.dart';
import '../features/families/infrastructure/library/family_file_store.dart';
import '../features/families/domain/geometry/family_geometry.dart';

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
              ? _EmptyLibraryState(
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
                        return _FamilyListTile(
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
                            return _FamilyCard(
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
    if (asset == null || type == null) return const _NoSelectionState();
    final document = asset.document;
    final mesh = _meshFor(document, type);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          // Family title and favorite button
          Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      document.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.2,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _categoryLabel(document.category),
                      style: TextStyle(
                        fontSize: 12,
                        color:
                            isDark ? ArvelaColors.slate400 : ArvelaColors.slate500,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: _preferences.isFavorite(document.id)
                    ? 'Remove favorite'
                    : 'Add favorite',
                visualDensity: VisualDensity.compact,
                onPressed: () => unawaited(_toggleFavorite(asset)),
                icon: Icon(
                  _preferences.isFavorite(document.id)
                      ? Icons.star
                      : Icons.star_outline,
                  size: 20,
                  color: _preferences.isFavorite(document.id)
                      ? const Color(0xFFEAB308)
                      : null,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          // Adaptive 3D solid preview viewport
          Expanded(
            child: Container(
              constraints: const BoxConstraints(minHeight: 80),
              decoration: BoxDecoration(
                color: isDark
                    ? ArvelaColors.surfaceDarkContainer
                    : ArvelaColors.canvasLight,
                borderRadius: BorderRadius.circular(ArvelaRadius.sm),
                border: Border.all(
                  color: isDark ? ArvelaColors.borderDark : ArvelaColors.borderLight,
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: CustomPaint(
                painter: _FamilyLibraryPreviewPainter(
                  mesh: mesh,
                  isDark: isDark,
                ),
                child: const SizedBox.expand(),
              ),
            ),
          ),
          const SizedBox(height: 12),
          // Family type dropdown
          DropdownButtonFormField<String>(
            key: ValueKey<String>('${document.id}:${type.id}'),
            initialValue: type.id,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: 'Family Type',
              prefixIcon: const Icon(Icons.tune_outlined, size: 20),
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
            items: document.types
                .map(
                  (candidate) => DropdownMenuItem<String>(
                    value: candidate.id,
                    child: Text(
                      candidate.name,
                      overflow: TextOverflow.ellipsis,
                      maxLines: 1,
                      style: const TextStyle(fontSize: 13),
                    ),
                  ),
                )
                .toList(growable: false),
            onChanged: _setType,
          ),
          const SizedBox(height: 12),
          // Prominent Place button
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: ArvelaColors.primary,
              foregroundColor: ArvelaColors.onPrimary,
              minimumSize: const Size.fromHeight(42),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(ArvelaRadius.sm),
              ),
            ),
            onPressed: _refreshing ? null : _placeSelected,
            icon: const Icon(Icons.add_location_alt_outlined, size: 18),
            label: Text('Place ${type.name}'),
          ),
        ],
      ),
    );
  }
}

class _FamilyListTile extends StatelessWidget {
  const _FamilyListTile({
    required this.asset,
    required this.selected,
    required this.favorite,
    required this.onTap,
    required this.onFavorite,
  });

  final FamilyAssetFile asset;
  final bool selected;
  final bool favorite;
  final VoidCallback onTap;
  final VoidCallback onFavorite;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final document = asset.document;

    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      decoration: BoxDecoration(
        color: selected
            ? (isDark
                ? ArvelaColors.surfaceDarkContainer
                : ArvelaColors.primaryContainer.withValues(alpha: 0.35))
            : (isDark ? ArvelaColors.surfaceDark : ArvelaColors.surfaceLight),
        borderRadius: BorderRadius.circular(ArvelaRadius.sm),
        border: Border.all(
          color: selected
              ? ArvelaColors.primary
              : (isDark ? ArvelaColors.borderDark : ArvelaColors.borderLight),
          width: selected ? 1.4 : 1,
        ),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(ArvelaRadius.sm),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: <Widget>[
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: selected
                      ? ArvelaColors.primary.withValues(alpha: 0.12)
                      : (isDark ? ArvelaColors.slate800 : ArvelaColors.slate100),
                  borderRadius: BorderRadius.circular(ArvelaRadius.xs),
                ),
                child: Icon(
                  _categoryIcon(document.category),
                  size: 17,
                  color: selected
                      ? ArvelaColors.primary
                      : (isDark ? ArvelaColors.slate400 : ArvelaColors.slate600),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      document.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                        color: selected
                            ? (isDark ? ArvelaColors.white : ArvelaColors.slate900)
                            : null,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${_categoryLabel(document.category)} · ${document.types.length} type${document.types.length == 1 ? '' : 's'}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: isDark ? ArvelaColors.slate400 : ArvelaColors.slate500,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                tooltip: favorite ? 'Remove favorite' : 'Add favorite',
                onPressed: onFavorite,
                icon: Icon(
                  favorite ? Icons.star : Icons.star_outline,
                  size: 19,
                  color: favorite
                      ? const Color(0xFFEAB308)
                      : (isDark ? ArvelaColors.slate500 : ArvelaColors.slate400),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FamilyCard extends StatelessWidget {
  const _FamilyCard({
    required this.asset,
    required this.mesh,
    required this.selected,
    required this.favorite,
    required this.onTap,
    required this.onFavorite,
  });

  final FamilyAssetFile asset;
  final FamilyEvaluatedMesh mesh;
  final bool selected;
  final bool favorite;
  final VoidCallback onTap;
  final VoidCallback onFavorite;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final document = asset.document;

    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: selected
          ? (isDark
              ? ArvelaColors.surfaceDarkContainer
              : ArvelaColors.primaryContainer.withValues(alpha: 0.35))
          : (isDark ? ArvelaColors.surfaceDark : ArvelaColors.surfaceLight),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(ArvelaRadius.sm),
        side: BorderSide(
          color: selected
              ? ArvelaColors.primary
              : (isDark ? ArvelaColors.borderDark : ArvelaColors.borderLight),
          width: selected ? 1.5 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Expanded(
              child: Stack(
                children: <Widget>[
                  Positioned.fill(
                    child: Container(
                      color: isDark
                          ? ArvelaColors.surfaceDarkContainer.withValues(alpha: 0.5)
                          : ArvelaColors.canvasLight,
                      child: CustomPaint(
                        painter: _FamilyLibraryPreviewPainter(
                          mesh: mesh,
                          isDark: isDark,
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    top: 2,
                    right: 2,
                    child: IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: favorite ? 'Remove favorite' : 'Add favorite',
                      onPressed: onFavorite,
                      icon: Icon(
                        favorite ? Icons.star : Icons.star_outline,
                        size: 19,
                        color: favorite ? const Color(0xFFEAB308) : null,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 7, 10, 7),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    document.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${_categoryLabel(document.category)} · ${document.types.length} type${document.types.length == 1 ? '' : 's'}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      color: isDark ? ArvelaColors.slate400 : ArvelaColors.slate500,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyLibraryState extends StatelessWidget {
  const _EmptyLibraryState({
    required this.preferencesLoaded,
    required this.onClear,
  });

  final bool preferencesLoaded;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              preferencesLoaded ? Icons.search_off : Icons.hourglass_empty,
              size: 40,
              color: isDark ? ArvelaColors.slate500 : ArvelaColors.slate400,
            ),
            const SizedBox(height: 10),
            Text(
              preferencesLoaded ? 'No matching families' : 'Loading library...',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: isDark ? ArvelaColors.slate300 : ArvelaColors.slate700,
              ),
            ),
            if (preferencesLoaded) ...<Widget>[
              const SizedBox(height: 10),
              OutlinedButton(
                onPressed: onClear,
                style: OutlinedButton.styleFrom(
                  side: BorderSide(
                    color:
                        isDark ? ArvelaColors.borderDark : ArvelaColors.borderLight,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(ArvelaRadius.sm),
                  ),
                ),
                child: const Text('Clear filters', style: TextStyle(fontSize: 13)),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _NoSelectionState extends StatelessWidget {
  const _NoSelectionState();

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: Text(
        'Choose a family to inspect and place.',
        style: TextStyle(color: ArvelaColors.slate500),
      ),
    );
  }
}

final class _PreviewFaceData {
  const _PreviewFaceData({
    required this.indices,
    required this.depth,
    required this.illumination,
  });

  final List<int> indices;
  final double depth;
  final double illumination;
}

/// Clean CAD solid geometry painter with subtle architectural edges and directional lighting.
class _FamilyLibraryPreviewPainter extends CustomPainter {
  const _FamilyLibraryPreviewPainter({
    required this.mesh,
    this.isDark = false,
  });

  final FamilyEvaluatedMesh mesh;
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    if (mesh.vertices.isEmpty ||
        mesh.faces.isEmpty ||
        size.width <= 2 ||
        size.height <= 2) {
      return;
    }

    // 1. Project 3D vertices to axonometric 2D screen coordinates
    final projected = <Offset>[
      for (final vertex in mesh.vertices)
        Offset(
          vertex.x - vertex.z * 0.50,
          -vertex.y + (vertex.x * 0.22 + vertex.z * 0.25),
        ),
    ];

    final minX = projected.map((point) => point.dx).reduce(math.min);
    final maxX = projected.map((point) => point.dx).reduce(math.max);
    final minY = projected.map((point) => point.dy).reduce(math.min);
    final maxY = projected.map((point) => point.dy).reduce(math.max);

    final spanX = math.max(maxX - minX, 0.05);
    final spanY = math.max(maxY - minY, 0.05);
    const padding = 16.0;
    final scale = math.max(
      0.01,
      math.min(
            (size.width - padding * 2) / spanX,
            (size.height - padding * 2) / spanY,
          ) *
          0.82,
    );

    final center = Offset(size.width * 0.5, size.height * 0.52);
    final modelCenter = Offset((minX + maxX) * 0.5, (minY + maxY) * 0.5);

    Offset screen(int index) {
      final point = projected[index];
      return Offset(
        center.dx + (point.dx - modelCenter.dx) * scale,
        center.dy + (point.dy - modelCenter.dy) * scale,
      );
    }

    // 2. Pre-calculate face depths and normals for Painter's algorithm
    const lightDir = [0.38, 0.76, 0.52]; // Normalized directional light from top-front-right

    final faceDataList = <_PreviewFaceData>[];
    for (var f = 0; f < mesh.faces.length; f++) {
      final face = mesh.faces[f];
      if (face.indices.length < 3 ||
          !face.indices.every((idx) => idx >= 0 && idx < mesh.vertices.length)) {
        continue;
      }

      final v0 = mesh.vertices[face.indices[0]];
      final v1 = mesh.vertices[face.indices[1]];
      final v2 = mesh.vertices[face.indices[2]];

      final ux = v1.x - v0.x;
      final uy = v1.y - v0.y;
      final uz = v1.z - v0.z;

      final vx = v2.x - v0.x;
      final vy = v2.y - v0.y;
      final vz = v2.z - v0.z;

      var nx = uy * vz - uz * vy;
      var ny = uz * vx - ux * vz;
      var nz = ux * vy - uy * vx;

      final len = math.sqrt(nx * nx + ny * ny + nz * nz);
      if (len > 1e-6) {
        nx /= len;
        ny /= len;
        nz /= len;
      } else {
        nx = 0.0;
        ny = 1.0;
        nz = 0.0;
      }

      final dot = (nx * lightDir[0] + ny * lightDir[1] + nz * lightDir[2]).abs();
      final illumination = (0.48 + 0.52 * dot).clamp(0.0, 1.0);

      var avgDepth = 0.0;
      for (final idx in face.indices) {
        final v = mesh.vertices[idx];
        avgDepth += (v.z * 0.70 - v.x * 0.35 + v.y * 0.40);
      }
      avgDepth /= face.indices.length;

      faceDataList.add(_PreviewFaceData(
        indices: face.indices,
        depth: avgDepth,
        illumination: illumination,
      ));
    }

    // Sort back-to-front (smaller depth first, larger depth last)
    faceDataList.sort((a, b) => a.depth.compareTo(b.depth));

    // Shading tones
    final baseShade = isDark ? const Color(0xFF1E293B) : const Color(0xFFCBD5E1);
    final litShade = isDark ? const Color(0xFF475569) : const Color(0xFFF8FAFC);
    final edgeColor = isDark
        ? const Color(0xFF94A3B8).withValues(alpha: 0.45)
        : const Color(0xFF64748B).withValues(alpha: 0.45);

    final edgePaint = Paint()
      ..color = edgeColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8
      ..isAntiAlias = true;

    final fillPaint = Paint()
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    // Subtle contact ground shadow
    final groundPaint = Paint()
      ..color = (isDark ? Colors.black : const Color(0xFF0F172A))
          .withValues(alpha: 0.08)
      ..style = PaintingStyle.fill;
    final shadowY = center.dy + (maxY - modelCenter.dy) * scale + 4;
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(center.dx, shadowY),
        width: math.max(36, spanX * scale * 0.85),
        height: math.max(7, spanX * scale * 0.20),
      ),
      groundPaint,
    );

    // 3. Draw sorted solid faces with fine architectural edges
    for (final faceData in faceDataList) {
      final path = Path();
      final first = screen(faceData.indices.first);
      path.moveTo(first.dx, first.dy);
      for (var i = 1; i < faceData.indices.length; i++) {
        final pt = screen(faceData.indices[i]);
        path.lineTo(pt.dx, pt.dy);
      }
      path.close();

      fillPaint.color = Color.lerp(baseShade, litShade, faceData.illumination)!;
      canvas.drawPath(path, fillPaint);
      canvas.drawPath(path, edgePaint);
    }
  }

  @override
  bool shouldRepaint(covariant _FamilyLibraryPreviewPainter oldDelegate) =>
      oldDelegate.mesh != mesh || oldDelegate.isDark != isDark;
}

String _categoryLabel(FamilyCategory category) => switch (category) {
      FamilyCategory.genericModel => 'Generic model',
      FamilyCategory.column => 'Column',
      FamilyCategory.door => 'Door',
      FamilyCategory.window => 'Window',
      FamilyCategory.wallSweep => 'Wall sweep',
      FamilyCategory.furniture => 'Furniture',
      FamilyCategory.casework => 'Casework',
      FamilyCategory.stair => 'Stair',
      FamilyCategory.structural => 'Structural',
    };

IconData _categoryIcon(FamilyCategory category) => switch (category) {
      FamilyCategory.genericModel => Icons.category_outlined,
      FamilyCategory.column => Icons.view_column_outlined,
      FamilyCategory.door => Icons.door_front_door_outlined,
      FamilyCategory.window => Icons.window_outlined,
      FamilyCategory.wallSweep => Icons.linear_scale_outlined,
      FamilyCategory.furniture => Icons.chair_outlined,
      FamilyCategory.casework => Icons.kitchen_outlined,
      FamilyCategory.stair => Icons.stairs_outlined,
      FamilyCategory.structural => Icons.foundation_outlined,
    };
