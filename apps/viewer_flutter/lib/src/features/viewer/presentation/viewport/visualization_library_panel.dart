import 'dart:io';

import 'package:flutter/material.dart';

import 'visualization_style.dart';

class LibraryCatalogItem {
  const LibraryCatalogItem({
    required this.id,
    required this.title,
    required this.category,
    required this.previewPath,
    required this.isUserAsset,
    required this.sourceTris,
    required this.trisLod0,
    required this.sizeKb,
  });

  final String id;
  final String title;
  final String category;
  final String previewPath;
  final bool isUserAsset;
  final int sourceTris;
  final int trisLod0;
  final int sizeKb;

  factory LibraryCatalogItem.fromMap(Map<Object?, Object?> map) =>
      LibraryCatalogItem(
        id: map['id']?.toString() ?? '',
        title: map['title']?.toString() ?? '',
        category: map['category']?.toString() ?? 'decor',
        previewPath: map['previewPath']?.toString() ?? '',
        isUserAsset: map['isUserAsset'] == true,
        sourceTris: (map['sourceTris'] as num?)?.toInt() ?? 0,
        trisLod0: (map['trisLod0'] as num?)?.toInt() ?? 0,
        sizeKb: (map['sizeKb'] as num?)?.toInt() ?? 0,
      );
}

class PlacedLibraryItem {
  const PlacedLibraryItem({
    required this.instanceId,
    required this.assetId,
    required this.title,
    required this.x,
    required this.y,
    required this.z,
    required this.rotY,
    required this.scale,
    required this.dimW,
    required this.dimH,
    required this.dimD,
    required this.activeLod,
  });

  final String instanceId;
  final String assetId;
  final String title;
  final double x;
  final double y;
  final double z;
  final double rotY;
  final double scale;
  final double dimW;
  final double dimH;
  final double dimD;
  final int activeLod;

  factory PlacedLibraryItem.fromMap(Map<Object?, Object?> map) =>
      PlacedLibraryItem(
        instanceId: map['instanceId']?.toString() ?? '',
        assetId: map['assetId']?.toString() ?? '',
        title: map['title']?.toString() ?? '',
        x: (map['x'] as num?)?.toDouble() ?? 0.0,
        y: (map['y'] as num?)?.toDouble() ?? 0.0,
        z: (map['z'] as num?)?.toDouble() ?? 0.0,
        rotY: (map['rotY'] as num?)?.toDouble() ?? 0.0,
        scale: (map['scale'] as num?)?.toDouble() ?? 1.0,
        dimW: (map['dimW'] as num?)?.toDouble() ?? 1.0,
        dimH: (map['dimH'] as num?)?.toDouble() ?? 1.0,
        dimD: (map['dimD'] as num?)?.toDouble() ?? 1.0,
        activeLod: (map['activeLod'] as num?)?.toInt() ?? 0,
      );
}

class LibraryStateSnapshot {
  const LibraryStateSnapshot({
    this.catalog = const [],
    this.placedCount = 0,
    this.visibleCount = 0,
    this.shadowCasters = 0,
    this.prototypeCount = 0,
    this.uniquePrototypeCount = 0,
    this.renderedTris = 0,
    this.standardScale = 1.0,
    this.selected,
  });

  final List<LibraryCatalogItem> catalog;
  final int placedCount;
  final int visibleCount;
  final int shadowCasters;
  final int prototypeCount;
  final int uniquePrototypeCount;
  final int renderedTris;
  final double standardScale;
  final PlacedLibraryItem? selected;

  factory LibraryStateSnapshot.fromMap(Map<Object?, Object?> map) {
    final rawCatalog = map['catalog'] as List<Object?>? ?? const [];
    final rawSel = map['selected'] as Map<Object?, Object?>?;
    return LibraryStateSnapshot(
      catalog: rawCatalog
          .whereType<Map<Object?, Object?>>()
          .map(LibraryCatalogItem.fromMap)
          .toList(growable: false),
      placedCount: (map['placedCount'] as num?)?.toInt() ?? 0,
      visibleCount: (map['visibleCount'] as num?)?.toInt() ?? 0,
      shadowCasters: (map['shadowCasters'] as num?)?.toInt() ?? 0,
      prototypeCount: (map['prototypeCount'] as num?)?.toInt() ?? 0,
      uniquePrototypeCount: (map['uniquePrototypeCount'] as num?)?.toInt() ?? 0,
      renderedTris: (map['renderedTris'] as num?)?.toInt() ?? 0,
      standardScale: (map['standardScale'] as num?)?.toDouble() ?? 1.0,
      selected: rawSel == null ? null : PlacedLibraryItem.fromMap(rawSel),
    );
  }
}

class VisualizationLibraryPanel extends StatefulWidget {
  const VisualizationLibraryPanel({
    super.key,
    required this.state,
    required this.placeAssetId,
    required this.multiStamp,
    required this.moveSelected,
    required this.onSelectPlaceAsset,
    required this.onMultiStampChanged,
    required this.onMoveSelectedChanged,
    required this.onQuickDropAtCamera,
    required this.onBulkTest,
    required this.onUniqueStressTest,
    required this.onPlaceShowcase,
    required this.onDragActivity,
    required this.onImportAsset,
    required this.onDeleteUserAsset,
    required this.onUpdateSelectedTransform,
    required this.onDuplicateSelected,
    required this.onDeleteSelected,
    required this.onClearSelection,
    required this.onClearAll,
  });

  final LibraryStateSnapshot state;
  final String? placeAssetId;
  final bool multiStamp;
  final bool moveSelected;
  final ValueChanged<String?> onSelectPlaceAsset;
  final ValueChanged<bool> onMultiStampChanged;
  final ValueChanged<bool> onMoveSelectedChanged;
  final ValueChanged<String> onQuickDropAtCamera;
  final void Function(String assetId, int count) onBulkTest;
  final ValueChanged<int> onUniqueStressTest;
  final VoidCallback onPlaceShowcase;
  final ValueChanged<bool> onDragActivity;
  final VoidCallback onImportAsset;
  final ValueChanged<String> onDeleteUserAsset;
  final void Function({
    double? y,
    double? rotY,
    double? scale,
    bool persist,
  }) onUpdateSelectedTransform;
  final VoidCallback onDuplicateSelected;
  final VoidCallback onDeleteSelected;
  final VoidCallback onClearSelection;
  final VoidCallback onClearAll;

  @override
  State<VisualizationLibraryPanel> createState() =>
      _VisualizationLibraryPanelState();
}

class _VisualizationLibraryPanelState extends State<VisualizationLibraryPanel> {
  String _category = 'all';

  static const _categories = <(String, String)>[
    ('all', 'Barchasi'),
    ('sofas', 'Divan'),
    ('chairs', 'Kreslo'),
    ('tables', 'Stol'),
    ('lighting', 'Chiroq'),
    ('decor', 'Dekor'),
    ('exterior', 'Tashqi'),
  ];

  String _fmtTris(int tris) {
    if (tris >= 1000000) return '${(tris / 1000000).toStringAsFixed(1)}M';
    if (tris >= 1000) return '${(tris / 1000).toStringAsFixed(1)}k';
    return '$tris';
  }

  @override
  Widget build(BuildContext context) {
    final items = _category == 'all'
        ? widget.state.catalog
        : widget.state.catalog
            .where((e) => e.category == _category)
            .toList(growable: false);
    final selected = widget.state.selected;
    final activeAssetForBulk =
        widget.placeAssetId ?? selected?.assetId ?? items.firstOrNull?.id;

    return LayoutBuilder(
      builder: (context, constraints) => ViewportPanel(
        width: 292,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: constraints.maxHeight),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Expanded(
                          child: Text('Kutubxona (3D)',
                              style: ViewportStyle.title),
                        ),
                        InkWell(
                          onTap: widget.onImportAsset,
                          borderRadius: BorderRadius.circular(8),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                              color: ViewportStyle.surface,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: ViewportStyle.border),
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.add_rounded,
                                    size: 14, color: ViewportStyle.accentGlow),
                                SizedBox(width: 3),
                                Text(
                                  '.lumenasset',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w600,
                                    color: ViewportStyle.text,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    ViewportOptions(
                      items: _categories,
                      selected: _category,
                      onSelected: (cat) => setState(() => _category = cat),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (widget.placeAssetId != null) ...[
                        _PlacementBanner(
                          assetTitle: widget.state.catalog
                                  .where((e) => e.id == widget.placeAssetId)
                                  .firstOrNull
                                  ?.title ??
                              widget.placeAssetId!,
                          multiStamp: widget.multiStamp,
                          onMultiStampChanged: widget.onMultiStampChanged,
                          onDropHere: () =>
                              widget.onQuickDropAtCamera(widget.placeAssetId!),
                          onCancel: () => widget.onSelectPlaceAsset(null),
                        ),
                        const SizedBox(height: 10),
                      ],
                      if (selected != null) ...[
                        _SelectedAssetCard(
                          item: selected,
                          standardScale: widget.state.standardScale,
                          moveSelected: widget.moveSelected,
                          onMoveSelectedChanged: widget.onMoveSelectedChanged,
                          onUpdate: widget.onUpdateSelectedTransform,
                          onDuplicate: widget.onDuplicateSelected,
                          onDelete: widget.onDeleteSelected,
                          onDone: widget.onClearSelection,
                        ),
                        const SizedBox(height: 10),
                      ],
                      if (items.isEmpty)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 18),
                          child: Text(
                            'Bu toifada hozircha model yo‘q.\n3ds Max’dan .lumenasset qo‘shing.',
                            textAlign: TextAlign.center,
                            style: ViewportStyle.detail,
                          ),
                        )
                      else
                        GridView.builder(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          itemCount: items.length,
                          gridDelegate:
                              const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 2,
                            crossAxisSpacing: 8,
                            mainAxisSpacing: 8,
                            childAspectRatio: 0.84,
                          ),
                          itemBuilder: (context, index) {
                            final item = items[index];
                            final active = widget.placeAssetId == item.id;
                            final tile = _AssetTile(
                              item: item,
                              active: active,
                              trisLabel: _fmtTris(item.trisLod0),
                              onTap: () => widget.onSelectPlaceAsset(
                                  active ? null : item.id),
                              onDeleteUser: item.isUserAsset
                                  ? () => widget.onDeleteUserAsset(item.id)
                                  : null,
                            );
                            return LongPressDraggable<LibraryCatalogItem>(
                              key: ValueKey('lib_${item.id}'),
                              data: item,
                              delay: const Duration(milliseconds: 140),
                              hapticFeedbackOnStart: true,
                              dragAnchorStrategy: pointerDragAnchorStrategy,
                              onDragStarted: () => widget.onDragActivity(true),
                              onDragEnd: (_) => widget.onDragActivity(false),
                              onDraggableCanceled: (_, __) =>
                                  widget.onDragActivity(false),
                              feedback: Material(
                                type: MaterialType.transparency,
                                child: Transform.translate(
                                  offset: const Offset(-42, -96),
                                  child: SizedBox(
                                    width: 96,
                                    height: 112,
                                    child: _AssetTile(
                                      item: item,
                                      active: true,
                                      trisLabel: _fmtTris(item.trisLod0),
                                      onTap: () {},
                                    ),
                                  ),
                                ),
                              ),
                              childWhenDragging: Opacity(opacity: .35, child: tile),
                              child: tile,
                            );
                          },
                        ),
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.all(9),
                        decoration: BoxDecoration(
                          color: ViewportStyle.surfaceSubtle,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: ViewportStyle.border),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Jami: ${widget.state.placedCount} • Ko‘rinayotgan: ${widget.state.visibleCount}',
                              style: ViewportStyle.value,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Soya: ${widget.state.shadowCasters} • Noyob: ${widget.state.uniquePrototypeCount} • ${_fmtTris(widget.state.renderedTris)} tris',
                              style: ViewportStyle.detail,
                            ),
                            const SizedBox(height: 7),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                if (activeAssetForBulk != null)
                                  OutlinedButton(
                                    style: OutlinedButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(
                                          vertical: 6, horizontal: 8),
                                      side: const BorderSide(
                                          color: ViewportStyle.border),
                                      foregroundColor: ViewportStyle.text,
                                      textStyle: const TextStyle(
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w600),
                                    ),
                                    onPressed: () => widget.onBulkTest(
                                        activeAssetForBulk, 100),
                                    child: const Text('+100× nusxa'),
                                  ),
                                OutlinedButton(
                                  style: OutlinedButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(
                                        vertical: 6, horizontal: 8),
                                    side: const BorderSide(
                                        color: ViewportStyle.accentGlow),
                                    foregroundColor: ViewportStyle.accentGlow,
                                    textStyle: const TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w700),
                                  ),
                                  onPressed: widget.onPlaceShowcase,
                                  child: const Text('Sahnani bezash'),
                                ),
                                OutlinedButton(
                                  style: OutlinedButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(
                                        vertical: 6, horizontal: 8),
                                    side: const BorderSide(
                                        color: ViewportStyle.border),
                                    foregroundColor: ViewportStyle.accentGlow,
                                    textStyle: const TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w600),
                                  ),
                                  onPressed: () =>
                                      widget.onUniqueStressTest(1000),
                                  child: const Text('+1000 noyob'),
                                ),
                                if (widget.state.placedCount > 0)
                                  OutlinedButton(
                                    style: OutlinedButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(
                                          vertical: 6, horizontal: 8),
                                      side: const BorderSide(
                                          color: ViewportStyle.border),
                                      foregroundColor: ViewportStyle.warning,
                                      textStyle: const TextStyle(
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w600),
                                    ),
                                    onPressed: widget.onClearAll,
                                    child: const Text('Tozalash'),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AssetTile extends StatelessWidget {
  const _AssetTile({
    required this.item,
    required this.active,
    required this.trisLabel,
    required this.onTap,
    this.onDeleteUser,
  });

  final LibraryCatalogItem item;
  final bool active;
  final String trisLabel;
  final VoidCallback onTap;
  final VoidCallback? onDeleteUser;

  @override
  Widget build(BuildContext context) {
    Widget preview;
    if (item.previewPath.isNotEmpty) {
      preview = item.isUserAsset
          ? Image.file(File(item.previewPath), fit: BoxFit.cover)
          : Image.asset(item.previewPath, fit: BoxFit.cover);
    } else {
      preview = const Center(
        child: Icon(Icons.view_in_ar_rounded,
            size: 28, color: ViewportStyle.muted),
      );
    }
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          color: active ? const Color(0x287DD3FC) : ViewportStyle.surfaceSubtle,
          border: Border.all(
            color: active ? ViewportStyle.accentGlow : ViewportStyle.border,
            width: active ? 1.4 : 0.8,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  preview,
                  Positioned(
                    top: 5,
                    right: 5,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 5, vertical: 2),
                      decoration: BoxDecoration(
                        color: const Color(0xB40A0F1A),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        trisLabel,
                        style: const TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w700,
                          color: ViewportStyle.text,
                        ),
                      ),
                    ),
                  ),
                  if (onDeleteUser != null)
                    Positioned(
                      top: 4,
                      left: 4,
                      child: InkWell(
                        onTap: onDeleteUser,
                        child: Container(
                          padding: const EdgeInsets.all(3),
                          decoration: BoxDecoration(
                            color: const Color(0xB40A0F1A),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: const Icon(Icons.close_rounded,
                              size: 12, color: ViewportStyle.warning),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(7, 5, 7, 6),
              child: Text(
                item.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: ViewportStyle.text,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PlacementBanner extends StatelessWidget {
  const _PlacementBanner({
    required this.assetTitle,
    required this.multiStamp,
    required this.onMultiStampChanged,
    required this.onDropHere,
    required this.onCancel,
  });

  final String assetTitle;
  final bool multiStamp;
  final ValueChanged<bool> onMultiStampChanged;
  final VoidCallback onDropHere;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: const Color(0x267DD3FC),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: ViewportStyle.accentGlow),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.touch_app_rounded,
                    size: 15, color: ViewportStyle.accentGlow),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '$assetTitle: pol/yerga bosing',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: ViewportStyle.label,
                  ),
                ),
                InkWell(
                  onTap: onCancel,
                  child: const Padding(
                    padding: EdgeInsets.all(2),
                    child: Icon(Icons.close_rounded,
                        size: 16, color: ViewportStyle.muted),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: ViewportStyle.accent,
                      foregroundColor: ViewportStyle.ink,
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      textStyle: const TextStyle(
                          fontSize: 11, fontWeight: FontWeight.w700),
                    ),
                    onPressed: onDropHere,
                    child: const Text('Oldimga qo‘yish'),
                  ),
                ),
                const SizedBox(width: 8),
                InkWell(
                  onTap: () => onMultiStampChanged(!multiStamp),
                  borderRadius: BorderRadius.circular(8),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        multiStamp
                            ? Icons.check_box_rounded
                            : Icons.check_box_outline_blank_rounded,
                        size: 16,
                        color: ViewportStyle.accentGlow,
                      ),
                      const SizedBox(width: 4),
                      const Text('Ketma-ket',
                          style: TextStyle(
                              fontSize: 10.5, color: ViewportStyle.text)),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      );
}

class _SelectedAssetCard extends StatelessWidget {
  const _SelectedAssetCard({
    required this.item,
    required this.standardScale,
    required this.moveSelected,
    required this.onMoveSelectedChanged,
    required this.onUpdate,
    required this.onDuplicate,
    required this.onDelete,
    required this.onDone,
  });

  final PlacedLibraryItem item;
  final double standardScale;
  final bool moveSelected;
  final ValueChanged<bool> onMoveSelectedChanged;
  final void Function({double? y, double? rotY, double? scale, bool persist})
      onUpdate;
  final VoidCallback onDuplicate;
  final VoidCallback onDelete;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final std = standardScale.clamp(0.15, 20.0);
    final minScale = (std * 0.35).clamp(0.15, 10.0);
    final maxScale = (std * 2.8).clamp(1.5, 20.0);
    final normRatio = item.scale / std;
    final realW = (item.dimW * item.scale / std).toStringAsFixed(2);
    final realH = (item.dimH * item.scale / std).toStringAsFixed(2);
    final realD = (item.dimD * item.scale / std).toStringAsFixed(2);
    final isStandard = (normRatio - 1.0).abs() < 0.02;

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: ViewportStyle.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: ViewportStyle.borderStrong),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${item.title} (LOD${item.activeLod})',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: ViewportStyle.label,
                    ),
                    Text(
                      '$realW × $realH × $realD m',
                      style: ViewportStyle.detail,
                    ),
                  ],
                ),
              ),
              InkWell(
                onTap: onDone,
                child: const Icon(Icons.close_rounded,
                    size: 16, color: ViewportStyle.muted),
              ),
            ],
          ),
          const SizedBox(height: 7),
          FilledButton.icon(
            style: moveSelected
                ? FilledButton.styleFrom(
                    backgroundColor: ViewportStyle.accentGlow,
                    foregroundColor: ViewportStyle.ink,
                    padding: const EdgeInsets.symmetric(vertical: 6),
                  )
                : FilledButton.styleFrom(
                    backgroundColor: ViewportStyle.surfaceSubtle,
                    foregroundColor: ViewportStyle.text,
                    side: const BorderSide(color: ViewportStyle.border),
                    padding: const EdgeInsets.symmetric(vertical: 6),
                  ),
            icon: Icon(
              moveSelected
                  ? Icons.pan_tool_alt_rounded
                  : Icons.open_with_rounded,
              size: 15,
            ),
            label: Text(
              moveSelected ? 'Barmoq bilan suring' : 'Sahnada surish',
              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
            ),
            onPressed: () => onMoveSelectedChanged(!moveSelected),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    side: const BorderSide(color: ViewportStyle.border),
                    foregroundColor: ViewportStyle.text,
                    textStyle: const TextStyle(
                        fontSize: 10.5, fontWeight: FontWeight.w600),
                  ),
                  onPressed: () =>
                      onUpdate(rotY: item.rotY - 15.0, persist: true),
                  icon: const Icon(Icons.rotate_left_rounded, size: 14),
                  label: const Text('−15°'),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    side: const BorderSide(color: ViewportStyle.border),
                    foregroundColor: ViewportStyle.accentGlow,
                    textStyle: const TextStyle(
                        fontSize: 10.5, fontWeight: FontWeight.w600),
                  ),
                  onPressed: () =>
                      onUpdate(rotY: item.rotY + 15.0, persist: true),
                  icon: const Icon(Icons.rotate_right_rounded, size: 14),
                  label: const Text('+15°'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          const Text(
            'Sahnada surish rejimida ikki barmoq bilan burang',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 9.5, color: ViewportStyle.muted),
          ),
          const SizedBox(height: 8),
          ViewportSlider(
            label: 'Balandlik (Y)',
            value: item.y.clamp(-5.0, 25.0),
            min: -5.0,
            max: 25.0,
            display: '${item.y.toStringAsFixed(2)} m',
            onChanged: (v) => onUpdate(y: v, persist: false),
            onChangeEnd: (v) => onUpdate(y: v, persist: true),
          ),
          ViewportSlider(
            label: 'Burish',
            value: item.rotY.clamp(-180.0, 180.0),
            min: -180.0,
            max: 180.0,
            display: '${item.rotY.round()}°',
            onChanged: (v) => onUpdate(rotY: v, persist: false),
            onChangeEnd: (v) => onUpdate(rotY: v, persist: true),
          ),
          ViewportSlider(
            label: 'O‘lcham',
            value: item.scale.clamp(minScale, maxScale),
            min: minScale,
            max: maxScale,
            display: '${normRatio.toStringAsFixed(2)}×',
            onChanged: (v) => onUpdate(scale: v, persist: false),
            onChangeEnd: (v) => onUpdate(scale: v, persist: true),
          ),
          if (!isStandard)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  side: const BorderSide(color: ViewportStyle.accentGlow),
                  foregroundColor: ViewportStyle.accentGlow,
                  textStyle: const TextStyle(
                      fontSize: 10.5, fontWeight: FontWeight.w700),
                ),
                onPressed: () => onUpdate(scale: std, persist: true),
                icon: const Icon(Icons.straighten_rounded, size: 13),
                label: const Text('Standart o‘lcham (1.0×)'),
              ),
            ),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    side: const BorderSide(color: ViewportStyle.border),
                    foregroundColor: ViewportStyle.text,
                    textStyle: const TextStyle(
                        fontSize: 11, fontWeight: FontWeight.w600),
                  ),
                  onPressed: onDuplicate,
                  icon: const Icon(Icons.copy_rounded, size: 13),
                  label: const Text('Nusxa'),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    side: const BorderSide(color: ViewportStyle.border),
                    foregroundColor: ViewportStyle.warning,
                    textStyle: const TextStyle(
                        fontSize: 11, fontWeight: FontWeight.w600),
                  ),
                  onPressed: onDelete,
                  icon: const Icon(Icons.delete_outline_rounded, size: 13),
                  label: const Text('O‘chirish'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
