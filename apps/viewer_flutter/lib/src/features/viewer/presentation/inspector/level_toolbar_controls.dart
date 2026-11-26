import 'package:flutter/material.dart';

import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../core/domain/units/project_unit_settings.dart';
import '../../../elements/application/wall_element_parameters.dart';

/// Toolbar selector and quick actions for the active building level.
class LevelToolbarControl extends StatelessWidget {
  const LevelToolbarControl({
    super.key,
    required this.levels,
    required this.activeLevelId,
    required this.onChanged,
    required this.onAddLevel,
    this.onCopyLevel,
    this.onDuplicateLevel,
    this.onManageLevels,
    required this.units,
  });

  final List<RenderSceneLevel> levels;
  final int? activeLevelId;
  final ValueChanged<int?> onChanged;
  final VoidCallback onAddLevel;
  final VoidCallback? onCopyLevel;
  final VoidCallback? onDuplicateLevel;
  final VoidCallback? onManageLevels;
  final ProjectUnitSettings units;

  @override
  Widget build(BuildContext context) {
    if (levels.isEmpty) {
      return FilledButton.tonalIcon(
        onPressed: onAddLevel,
        icon: const Icon(Icons.add, size: 18),
        label: const Text('Level'),
      );
    }

    final selectedLevelId =
        levels.any((level) => level.levelId == activeLevelId)
            ? activeLevelId
            : levels.first.levelId;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          const Icon(Icons.layers_outlined, size: 18),
          const SizedBox(width: 8),
          DropdownButtonHideUnderline(
            child: DropdownButton<int>(
              value: selectedLevelId,
              isDense: true,
              items: <DropdownMenuItem<int>>[
                for (final level in levels)
                  DropdownMenuItem<int>(
                    value: level.levelId,
                    child: Text(
                      '${level.name} (${units.formatLength(level.elevationMeters)})',
                    ),
                  ),
              ],
              onChanged: onChanged,
            ),
          ),
          const SizedBox(width: 6),
          IconButton(
            tooltip: 'Add level',
            onPressed: onAddLevel,
            icon: const Icon(Icons.add_rounded, size: 20),
            visualDensity: VisualDensity.compact,
          ),
          if (onDuplicateLevel != null) ...<Widget>[
            const SizedBox(width: 2),
            IconButton(
              tooltip:
                  'Qavatni nusxalab yangi qavat ochish (1-bosishda dublikat)',
              onPressed: onDuplicateLevel,
              icon: const Icon(Icons.copy_all_rounded, size: 19),
              visualDensity: VisualDensity.compact,
            ),
          ] else if (onCopyLevel != null) ...<Widget>[
            const SizedBox(width: 2),
            IconButton(
              tooltip: 'Qavatni nusxalash (Copy level)',
              onPressed: onCopyLevel,
              icon: const Icon(Icons.copy_all_outlined, size: 18),
              visualDensity: VisualDensity.compact,
            ),
          ],
          if (onManageLevels != null) ...<Widget>[
            const SizedBox(width: 2),
            IconButton(
              tooltip: 'Qavatlar boshqaruvi (Level Manager)',
              onPressed: onManageLevels,
              icon: const Icon(Icons.apartment_rounded, size: 19),
              visualDensity: VisualDensity.compact,
            ),
          ],
        ],
      ),
    );
  }
}

/// Quick level-constraint and join actions shown when a wall is selected.
class SelectedWallLevelToolbarControl extends StatelessWidget {
  const SelectedWallLevelToolbarControl({
    super.key,
    required this.wall,
    required this.scene,
    required this.activeLevelId,
    required this.onAttachBaseToActive,
    required this.onAttachTopToNext,
    required this.onAdvanced,
    this.onFlipWall,
    this.onToggleJoin,
  });

  final RenderSceneObject wall;
  final RenderScene scene;
  final int? activeLevelId;
  final VoidCallback onAttachBaseToActive;
  final VoidCallback onAttachTopToNext;
  final VoidCallback onAdvanced;
  final VoidCallback? onFlipWall;
  final VoidCallback? onToggleJoin;

  @override
  Widget build(BuildContext context) {
    final wallParameters = WallElementParameters.fromObject(wall);
    final baseLevelId = wallParameters.baseLevelId ?? wall.levelId;
    final topLevelId = wallParameters.topLevelId;
    final baseLabel = scene.levelById(baseLevelId)?.name ?? 'None';
    final topLabel = (topLevelId == null || topLevelId == 0)
        ? 'Unconnected'
        : (scene.levelById(topLevelId)?.name ?? 'Level $topLevelId');
    final activeLabel = activeLevelId == null
        ? 'No active'
        : (scene.levelById(activeLevelId)?.name ?? 'Level $activeLevelId');

    final isUnjoined = wall.metadata['disallow_join_start'] == 'true' ||
        wall.metadata['disallow_join_start'] == true ||
        wall.metadata['disallow_join_end'] == 'true' ||
        wall.metadata['disallow_join_end'] == true;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.primaryContainer,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 6,
        children: <Widget>[
          Text(
            'Wall',
            style: Theme.of(context).textTheme.labelLarge,
          ),
          Text('Base: $baseLabel'),
          Text('Top: $topLabel'),
          Text('Active: $activeLabel'),
          ActionChip(
            label: const Text('Base -> active'),
            onPressed: onAttachBaseToActive,
          ),
          ActionChip(
            label: const Text('Top -> next'),
            onPressed: onAttachTopToNext,
          ),
          if (onFlipWall != null)
            ActionChip(
              avatar: const Icon(Icons.swap_horiz, size: 16),
              label: const Text('Flip'),
              onPressed: onFlipWall,
            ),
          if (onToggleJoin != null)
            ActionChip(
              avatar: Icon(
                isUnjoined ? Icons.link : Icons.link_off,
                size: 16,
              ),
              label: Text(isUnjoined ? 'Rejoin' : 'Unjoin'),
              onPressed: onToggleJoin,
            ),
          ActionChip(
            label: const Text('Advanced'),
            onPressed: onAdvanced,
          ),
        ],
      ),
    );
  }
}
