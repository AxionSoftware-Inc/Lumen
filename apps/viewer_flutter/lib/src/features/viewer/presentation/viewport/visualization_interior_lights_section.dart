import 'package:flutter/material.dart';

import '../../domain/viewport_models.dart';
import 'visualization_style.dart';

const List<(String id, String label, IconData icon)> interiorLightCategories = [
  ('downlight', 'Spot', Icons.highlight_outlined),
  ('chandelier', 'Lyustra', Icons.flare_rounded),
  ('pendant', 'Osma', Icons.light_outlined),
  ('sconce', 'Bra', Icons.tungsten_outlined),
  ('floor_lamp', 'Torsher', Icons.wb_incandescent_outlined),
  ('table_lamp', 'Stol', Icons.lightbulb_outline),
  ('linear', 'LED', Icons.linear_scale_rounded),
];

String interiorLightCategoryLabel(String category) {
  for (final (id, label, _) in interiorLightCategories) {
    if (id == category) return label;
  }
  if (category == 'spotlight') return 'Yo‘nalgan';
  return 'Chiroq';
}

String _sourceBadge(String source) => switch (source) {
      'imported' => 'Model',
      'library' => 'Kutubxona',
      'detected' => 'Avto',
      _ => 'Foydalanuvchi',
    };

class VisualizationInteriorLightsSection extends StatelessWidget {
  const VisualizationInteriorLightsSection({
    super.key,
    required this.snapshot,
    required this.browseMode,
    required this.onModeChanged,
    required this.onTogglePlaceCategory,
    required this.onBrowseModeChanged,
    required this.onAddAtCamera,
    required this.onSelectLight,
    required this.onUpdateLight,
    required this.onUpdateCategory,
    required this.onDuplicateLight,
    required this.onDeleteLight,
    required this.onClearUserLights,
  });

  final InteriorLightsSnapshot snapshot;
  final bool browseMode;
  final ValueChanged<String> onModeChanged;
  final ValueChanged<String> onTogglePlaceCategory;
  final ValueChanged<bool> onBrowseModeChanged;
  final ValueChanged<String> onAddAtCamera;
  final ValueChanged<String?> onSelectLight;
  final void Function({
    required String id,
    bool? enabled,
    bool? castShadows,
    double? intensity,
    int? kelvin,
    double? outerConeDeg,
    double? py,
  }) onUpdateLight;
  final void Function({
    required String category,
    bool? enabled,
    double? intensity,
    int? kelvin,
  }) onUpdateCategory;
  final ValueChanged<String> onDuplicateLight;
  final ValueChanged<String> onDeleteLight;
  final VoidCallback onClearUserLights;

  @override
  Widget build(BuildContext context) {
    final selected = snapshot.selectedLight;
    final placeCat = snapshot.placingCategory;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 12),
        const Divider(height: 1),
        const SizedBox(height: 10),
        Row(
          children: [
            const Expanded(
              child: Text('Xona chiroqlari', style: ViewportStyle.sectionLabel),
            ),
            Text(
              'Faol: ${snapshot.activeCount} · Soya: ${snapshot.shadowCasters}',
              style: ViewportStyle.detail.copyWith(fontSize: 10.5),
            ),
          ],
        ),
        const SizedBox(height: 6),
        ViewportSegmentedControl(
          items: const [
            ('auto', 'Avto'),
            ('on', 'Yoniq'),
            ('off', 'O‘chiq'),
          ],
          selected: snapshot.mode,
          onSelected: onModeChanged,
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            const Expanded(
              child: Text('Chiroq qo‘shish', style: ViewportStyle.sectionLabel),
            ),
            GestureDetector(
              onTap: () => onBrowseModeChanged(!browseMode),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: browseMode
                      ? ViewportStyle.accentDeep.withValues(alpha: 0.25)
                      : ViewportStyle.surface,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: browseMode
                        ? ViewportStyle.accentGlow
                        : ViewportStyle.border,
                  ),
                ),
                child: Text(
                  browseMode ? '3D tanlash ON' : '3Ddan tanlash',
                  style: ViewportStyle.detail.copyWith(
                    fontSize: 10,
                    color: browseMode
                        ? ViewportStyle.accentGlow
                        : ViewportStyle.text,
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final (catId, label, icon) in interiorLightCategories)
              _CategoryChip(
                label: label,
                icon: icon,
                selected: placeCat == catId,
                onTap: () => onTogglePlaceCategory(catId),
              ),
          ],
        ),
        if (placeCat != null) ...[
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: ViewportStyle.accentDeep.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: ViewportStyle.accentGlow.withValues(alpha: 0.55),
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Shift/devor/polga bosing (${interiorLightCategoryLabel(placeCat)})',
                    style: ViewportStyle.detail.copyWith(
                      fontSize: 10.5,
                      color: ViewportStyle.text,
                    ),
                  ),
                ),
                TextButton(
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: () => onAddAtCamera(placeCat),
                  child: const Text(
                    'Oldimga',
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ),
        ],
        if (snapshot.categoriesPresent.isNotEmpty) ...[
          const SizedBox(height: 10),
          const Text('Kategoriyalar bo‘yicha', style: ViewportStyle.sectionLabel),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final cat in snapshot.categoriesPresent)
                _CategoryTogglePill(
                  label: interiorLightCategoryLabel(cat),
                  allEnabled: snapshot.lights
                      .where((l) => l.category == cat)
                      .any((l) => l.enabled),
                  count:
                      snapshot.lights.where((l) => l.category == cat).length,
                  onToggle: (enable) => onUpdateCategory(
                    category: cat,
                    enabled: enable,
                  ),
                ),
            ],
          ),
        ],
        if (snapshot.lights.isNotEmpty) ...[
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Ro‘yxat (${snapshot.lights.length})',
                  style: ViewportStyle.sectionLabel,
                ),
              ),
              if (snapshot.userCount > 0)
                GestureDetector(
                  onTap: onClearUserLights,
                  child: Text(
                    'Qo‘shilganlarni tozalash',
                    style: ViewportStyle.detail.copyWith(
                      fontSize: 10,
                      color: ViewportStyle.warning,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 165),
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: snapshot.lights.length,
              separatorBuilder: (_, __) => const SizedBox(height: 4),
              itemBuilder: (context, index) {
                final item = snapshot.lights[index];
                final isSelected = item.id == snapshot.selectedId;
                return _LightListTile(
                  item: item,
                  selected: isSelected,
                  onSelect: () => onSelectLight(isSelected ? null : item.id),
                  onToggleEnabled: (v) =>
                      onUpdateLight(id: item.id, enabled: v),
                );
              },
            ),
          ),
        ],
        if (selected != null) ...[
          const SizedBox(height: 10),
          _SelectedLightCard(
            item: selected,
            onUpdate: onUpdateLight,
            onDuplicate: () => onDuplicateLight(selected.id),
            onDelete: () => onDeleteLight(selected.id),
            onDeselect: () => onSelectLight(null),
          ),
        ],
      ],
    );
  }
}

class _CategoryChip extends StatelessWidget {
  const _CategoryChip({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          decoration: BoxDecoration(
            color: selected
                ? ViewportStyle.accentDeep.withValues(alpha: 0.30)
                : ViewportStyle.surface,
            borderRadius: BorderRadius.circular(9),
            border: Border.all(
              color:
                  selected ? ViewportStyle.accentGlow : ViewportStyle.border,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 13,
                color:
                    selected ? ViewportStyle.accentGlow : ViewportStyle.text,
              ),
              const SizedBox(width: 4),
              Text(
                label,
                style: ViewportStyle.detail.copyWith(
                  fontSize: 10.5,
                  color: selected
                      ? ViewportStyle.accentGlow
                      : ViewportStyle.text,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      );
}

class _CategoryTogglePill extends StatelessWidget {
  const _CategoryTogglePill({
    required this.label,
    required this.allEnabled,
    required this.count,
    required this.onToggle,
  });

  final String label;
  final bool allEnabled;
  final int count;
  final ValueChanged<bool> onToggle;

  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: () => onToggle(!allEnabled),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: allEnabled
                ? ViewportStyle.sun.withValues(alpha: 0.16)
                : ViewportStyle.surfaceSubtle,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: allEnabled
                  ? ViewportStyle.sun.withValues(alpha: 0.55)
                  : ViewportStyle.border,
            ),
          ),
          child: Text(
            '$label ($count)',
            style: ViewportStyle.detail.copyWith(
              fontSize: 10,
              color: allEnabled ? ViewportStyle.sun : ViewportStyle.muted,
            ),
          ),
        ),
      );
}

class _LightListTile extends StatelessWidget {
  const _LightListTile({
    required this.item,
    required this.selected,
    required this.onSelect,
    required this.onToggleEnabled,
  });

  final InteriorLightItem item;
  final bool selected;
  final VoidCallback onSelect;
  final ValueChanged<bool> onToggleEnabled;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onSelect,
        borderRadius: BorderRadius.circular(9),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          decoration: BoxDecoration(
            color: selected
                ? ViewportStyle.surfaceHover
                : ViewportStyle.surfaceSubtle,
            borderRadius: BorderRadius.circular(9),
            border: Border.all(
              color: selected
                  ? ViewportStyle.accentGlow
                  : ViewportStyle.border,
            ),
          ),
          child: Row(
            children: [
              Icon(
                item.castShadows ? Icons.wb_incandescent : Icons.lightbulb_outline,
                size: 14,
                color: item.enabled ? ViewportStyle.sun : ViewportStyle.muted,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: ViewportStyle.label.copyWith(fontSize: 11),
                    ),
                    Text(
                      '${_sourceBadge(item.source)} · ${interiorLightCategoryLabel(item.category)} · ${item.kelvin}K',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: ViewportStyle.detail.copyWith(fontSize: 9.5),
                    ),
                  ],
                ),
              ),
              Transform.scale(
                scale: 0.72,
                child: Switch(
                  value: item.enabled,
                  onChanged: onToggleEnabled,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
            ],
          ),
        ),
      );
}

class _SelectedLightCard extends StatelessWidget {
  const _SelectedLightCard({
    required this.item,
    required this.onUpdate,
    required this.onDuplicate,
    required this.onDelete,
    required this.onDeselect,
  });

  final InteriorLightItem item;
  final void Function({
    required String id,
    bool? enabled,
    bool? castShadows,
    double? intensity,
    int? kelvin,
    double? outerConeDeg,
    double? py,
  }) onUpdate;
  final VoidCallback onDuplicate;
  final VoidCallback onDelete;
  final VoidCallback onDeselect;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(9),
        decoration: BoxDecoration(
          color: ViewportStyle.surface,
          borderRadius: BorderRadius.circular(11),
          border: Border.all(color: ViewportStyle.borderStrong),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    item.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: ViewportStyle.value,
                  ),
                ),
                GestureDetector(
                  onTap: onDeselect,
                  child: const Icon(
                    Icons.close_rounded,
                    size: 16,
                    color: ViewportStyle.muted,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Haqiqiy soya tashlash',
                    style: ViewportStyle.detail.copyWith(fontSize: 11),
                  ),
                ),
                Transform.scale(
                  scale: 0.76,
                  child: Switch(
                    value: item.castShadows,
                    onChanged: (v) =>
                        onUpdate(id: item.id, castShadows: v),
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ),
              ],
            ),
            ViewportSlider(
              label: 'Kuchi',
              value: item.intensity.clamp(0.0, 4.0),
              min: 0.0,
              max: 4.0,
              display: '${(item.intensity * 100).round()}%',
              onChanged: (v) => onUpdate(id: item.id, intensity: v),
            ),
            ViewportSlider(
              label: 'Rang harorati',
              value: item.kelvin.toDouble().clamp(2000.0, 7000.0),
              min: 2000.0,
              max: 7000.0,
              display: '${item.kelvin}K',
              onChanged: (v) => onUpdate(id: item.id, kelvin: v.round()),
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 5,
              children: [
                for (final k in const [2700, 3200, 4000, 5500])
                  GestureDetector(
                    onTap: () => onUpdate(id: item.id, kelvin: k),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: (item.kelvin - k).abs() <= 150
                            ? ViewportStyle.sun.withValues(alpha: 0.25)
                            : ViewportStyle.surfaceSubtle,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: ViewportStyle.border),
                      ),
                      child: Text(
                        '${k}K',
                        style: ViewportStyle.detail.copyWith(fontSize: 9.5),
                      ),
                    ),
                  ),
              ],
            ),
            if (item.isDirectionalSpot) ...[
              const SizedBox(height: 4),
              ViewportSlider(
                label: 'Nur burchagi',
                value: item.outerConeDeg.clamp(15.0, 85.0),
                min: 15.0,
                max: 85.0,
                display: '${item.outerConeDeg.round()}°',
                onChanged: (v) => onUpdate(id: item.id, outerConeDeg: v),
              ),
            ],
            const SizedBox(height: 4),
            Row(
              children: [
                Text(
                  'Balandlik: ${item.y.toStringAsFixed(2)} m',
                  style: ViewportStyle.detail.copyWith(fontSize: 10.5),
                ),
                const Spacer(),
                IconButton(
                  icon: const Icon(Icons.arrow_downward_rounded, size: 15),
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints:
                      const BoxConstraints(minWidth: 28, minHeight: 24),
                  onPressed: () =>
                      onUpdate(id: item.id, py: item.y - 0.12),
                ),
                IconButton(
                  icon: const Icon(Icons.arrow_upward_rounded, size: 15),
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints:
                      const BoxConstraints(minWidth: 28, minHeight: 24),
                  onPressed: () =>
                      onUpdate(id: item.id, py: item.y + 0.12),
                ),
              ],
            ),
            if (item.source == 'user') ...[
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        side: const BorderSide(color: ViewportStyle.border),
                        foregroundColor: ViewportStyle.text,
                        textStyle: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      onPressed: onDuplicate,
                      child: const Text('Nusxa'),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        side: BorderSide(
                          color: ViewportStyle.warning.withValues(alpha: 0.6),
                        ),
                        foregroundColor: ViewportStyle.warning,
                        textStyle: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      onPressed: onDelete,
                      child: const Text('O‘chirish'),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      );
}
