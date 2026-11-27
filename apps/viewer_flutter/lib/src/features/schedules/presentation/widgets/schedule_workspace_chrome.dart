import 'package:flutter/material.dart';

import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../application/render_scene_estimator.dart';
import '../../domain/project_schedule_kind.dart';

/// Top header bar with schedule title, unit-rate button, CSV export, and kind selector.
class ScheduleTopBar extends StatelessWidget {
  const ScheduleTopBar({
    super.key,
    required this.activeKind,
    required this.onSelectKind,
    required this.onOpenCatalogSettings,
    required this.onExportCsv,
  });

  final ProjectScheduleKind activeKind;
  final ValueChanged<ProjectScheduleKind> onSelectKind;
  final VoidCallback onOpenCatalogSettings;
  final VoidCallback onExportCsv;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final title = switch (activeKind) {
      ProjectScheduleKind.rooms => 'Xonalar eksplikattsiyasi (Room schedule)',
      ProjectScheduleKind.quantities => 'Hajmlar va smeta (Quantity takeoff)',
      ProjectScheduleKind.doors => 'Eshiklar vedomosti (Door schedule)',
      ProjectScheduleKind.windows => 'Oynalar vedomosti (Window schedule)',
      ProjectScheduleKind.walls => 'Devorlar vedomosti (Wall schedule)',
    };
    final icon = switch (activeKind) {
      ProjectScheduleKind.rooms => Icons.meeting_room_outlined,
      ProjectScheduleKind.quantities => Icons.calculate_outlined,
      ProjectScheduleKind.doors => Icons.door_front_door_outlined,
      ProjectScheduleKind.windows => Icons.window_outlined,
      ProjectScheduleKind.walls => Icons.view_column_outlined,
    };

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        border: Border(
          bottom: BorderSide(color: theme.colorScheme.outlineVariant),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(icon, color: theme.colorScheme.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      title,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      'Dinamik hisob-kitob · Elementlarni tanlash va maydonlarni kiritish/chiqarish',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: onOpenCatalogSettings,
                icon: const Icon(Icons.tune_outlined, size: 16),
                label: const Text('Birlik narxlari'),
              ),
              const SizedBox(width: 8),
              FilledButton.tonalIcon(
                onPressed: onExportCsv,
                icon: const Icon(Icons.file_download_outlined, size: 18),
                label: const Text('CSV Eksport'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SegmentedButton<ProjectScheduleKind>(
              segments: const <ButtonSegment<ProjectScheduleKind>>[
                ButtonSegment(
                  value: ProjectScheduleKind.rooms,
                  label: Text('Xonalar'),
                  icon: Icon(Icons.meeting_room_outlined, size: 16),
                ),
                ButtonSegment(
                  value: ProjectScheduleKind.quantities,
                  label: Text('Smeta / Hajmlar'),
                  icon: Icon(Icons.calculate_outlined, size: 16),
                ),
                ButtonSegment(
                  value: ProjectScheduleKind.walls,
                  label: Text('Devorlar'),
                  icon: Icon(Icons.view_column_outlined, size: 16),
                ),
                ButtonSegment(
                  value: ProjectScheduleKind.doors,
                  label: Text('Eshiklar'),
                  icon: Icon(Icons.door_front_door_outlined, size: 16),
                ),
                ButtonSegment(
                  value: ProjectScheduleKind.windows,
                  label: Text('Oynalar'),
                  icon: Icon(Icons.window_outlined, size: 16),
                ),
              ],
              selected: <ProjectScheduleKind>{activeKind},
              onSelectionChanged: (selected) {
                if (selected.isNotEmpty) {
                  onSelectKind(selected.first);
                }
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Filter controls bar: level dropdown, search box, selection chip, exclusion reset.
class ScheduleFilterBar extends StatelessWidget {
  const ScheduleFilterBar({
    super.key,
    required this.levels,
    required this.filterLevelId,
    required this.searchQuery,
    required this.selectedElementCount,
    required this.onlySelected,
    required this.excludedCount,
    required this.onLevelChanged,
    required this.onSearchChanged,
    required this.onOnlySelectedChanged,
    required this.onClearExclusions,
  });

  final List<RenderSceneLevel> levels;
  final int? filterLevelId;
  final String searchQuery;
  final int selectedElementCount;
  final bool onlySelected;
  final int excludedCount;
  final ValueChanged<int?> onLevelChanged;
  final ValueChanged<String> onSearchChanged;
  final ValueChanged<bool> onOnlySelectedChanged;
  final VoidCallback onClearExclusions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
        border: Border(
          bottom: BorderSide(
            color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
          ),
        ),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Icon(Icons.layers_outlined, size: 18),
            const SizedBox(width: 6),
            DropdownButton<int?>(
              value: filterLevelId,
              underline: const SizedBox.shrink(),
              hint: const Text('Barcha qavatlar'),
              items: <DropdownMenuItem<int?>>[
                const DropdownMenuItem<int?>(
                  value: null,
                  child: Text('Barcha qavatlar (Hammasi)'),
                ),
                for (final level in levels)
                  DropdownMenuItem<int?>(
                    value: level.levelId,
                    child: Text(
                      '${level.name} (Z: ${level.elevationMeters.toStringAsFixed(1)}m)',
                    ),
                  ),
              ],
              onChanged: onLevelChanged,
            ),
            const SizedBox(width: 16),
            SizedBox(
              width: 260,
              height: 36,
              child: TextField(
                decoration: InputDecoration(
                  hintText: 'Qidirish (nom, marka, tur)…',
                  prefixIcon: const Icon(Icons.search, size: 18),
                  suffixIcon: searchQuery.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear, size: 16),
                          onPressed: () => onSearchChanged(''),
                        )
                      : null,
                  contentPadding:
                      const EdgeInsets.symmetric(vertical: 0, horizontal: 10),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide:
                        BorderSide(color: theme.colorScheme.outlineVariant),
                  ),
                ),
                onChanged: onSearchChanged,
              ),
            ),
            const SizedBox(width: 12),
            if (selectedElementCount > 0)
              FilterChip(
                avatar: const Icon(Icons.filter_center_focus_outlined, size: 16),
                label: Text('Tanlanganlar ($selectedElementCount)'),
                selected: onlySelected,
                onSelected: onOnlySelectedChanged,
              ),
            const SizedBox(width: 8),
            if (excludedCount > 0)
              ActionChip(
                avatar: const Icon(Icons.refresh, size: 16),
                label: Text('Istisnolarni tozalash ($excludedCount)'),
                onPressed: onClearExclusions,
              ),
          ],
        ),
      ),
    );
  }
}

/// Live summary KPI badges strip.
class ScheduleMetricsBar extends StatelessWidget {
  const ScheduleMetricsBar({
    super.key,
    required this.summary,
  });

  final RenderSceneEstimateSummary summary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      color: theme.colorScheme.surfaceContainerLow,
      child: Wrap(
        spacing: 12,
        runSpacing: 6,
        children: <Widget>[
          ScheduleMetricBadge(
            icon: Icons.square_foot_outlined,
            label: 'Hisoblangan maydon',
            value: '${summary.totalRoomArea.toStringAsFixed(2)} m²',
            subtext: summary.excludedRoomCount > 0
                ? 'Istisno: ${summary.excludedRoomArea.toStringAsFixed(2)} m² (${summary.excludedRoomCount} xona)'
                : '${summary.roomCount} ta xona hisobda',
            highlight: summary.excludedRoomCount > 0,
          ),
          ScheduleMetricBadge(
            icon: Icons.view_column_outlined,
            label: 'Devorlar hajmi',
            value: '${summary.wallNetVolume.toStringAsFixed(2)} m³',
            subtext: summary.excludedWallCount > 0
                ? 'Istisno: ${summary.excludedWallCount} ta devor'
                : '${summary.wallCount} ta devor (${summary.wallNetArea.toStringAsFixed(1)} m²)',
            highlight: summary.excludedWallCount > 0,
          ),
          ScheduleMetricBadge(
            icon: Icons.window_outlined,
            label: 'Teshiklar (Eshik/Oyna)',
            value: '${summary.doorCount} eshik, ${summary.windowCount} oyna',
            subtext:
                'Umumiy o\'yiq maydoni: ${summary.openingArea.toStringAsFixed(2)} m²',
          ),
          ScheduleMetricBadge(
            icon: Icons.attach_money_outlined,
            label: 'Taxminiy jami qiymat',
            value: '\$${summary.totalCost.toStringAsFixed(2)}',
            subtext: 'Barcha hisoblangan materiallar va pardozlash',
            isPrimary: true,
          ),
        ],
      ),
    );
  }
}

class ScheduleMetricBadge extends StatelessWidget {
  const ScheduleMetricBadge({
    super.key,
    required this.icon,
    required this.label,
    required this.value,
    required this.subtext,
    this.highlight = false,
    this.isPrimary = false,
  });

  final IconData icon;
  final String label;
  final String value;
  final String subtext;
  final bool highlight;
  final bool isPrimary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bgColor = isPrimary
        ? theme.colorScheme.primaryContainer
        : highlight
            ? theme.colorScheme.tertiaryContainer
            : theme.colorScheme.surfaceContainerHighest;
    final fgColor = isPrimary
        ? theme.colorScheme.onPrimaryContainer
        : highlight
            ? theme.colorScheme.onTertiaryContainer
            : theme.colorScheme.onSurface;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(icon, size: 20, color: fgColor),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                label,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: fgColor.withValues(alpha: 0.8),
                ),
              ),
              Text(
                value,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: fgColor,
                ),
              ),
              Text(
                subtext,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontSize: 10,
                  color: fgColor.withValues(alpha: 0.7),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
