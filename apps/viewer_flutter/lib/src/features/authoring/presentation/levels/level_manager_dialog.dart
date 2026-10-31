import 'package:flutter/material.dart';

import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../core/domain/units/project_unit_settings.dart';
import '../../application/authoring_command_service.dart';
import 'level_quick_actions.dart';

/// Modal dialog for comprehensive Level and Storey management in Arvela BIM.
class LevelManagerDialog extends StatefulWidget {
  const LevelManagerDialog({
    super.key,
    required this.scene,
    required this.activeLevelId,
    required this.commands,
    required this.units,
    required this.onSceneUpdated,
    required this.onSelectActiveLevel,
  });

  final RenderScene scene;
  final int? activeLevelId;
  final AuthoringCommandService commands;
  final ProjectUnitSettings units;
  final Future<void> Function(RenderSceneLoadResult result, String message) onSceneUpdated;
  final ValueChanged<int> onSelectActiveLevel;

  static Future<void> show({
    required BuildContext context,
    required RenderScene scene,
    required int? activeLevelId,
    required AuthoringCommandService commands,
    required ProjectUnitSettings units,
    required Future<void> Function(RenderSceneLoadResult result, String message) onSceneUpdated,
    required ValueChanged<int> onSelectActiveLevel,
  }) {
    return showDialog<void>(
      context: context,
      builder: (context) => LevelManagerDialog(
        scene: scene,
        activeLevelId: activeLevelId,
        commands: commands,
        units: units,
        onSceneUpdated: onSceneUpdated,
        onSelectActiveLevel: onSelectActiveLevel,
      ),
    );
  }

  @override
  State<LevelManagerDialog> createState() => _LevelManagerDialogState();
}

class _LevelManagerDialogState extends State<LevelManagerDialog> {
  late RenderScene _currentScene;
  late int? _currentActiveLevelId;
  bool _busy = false;
  bool _cascadeShift = true;

  @override
  void initState() {
    super.initState();
    _currentScene = widget.scene;
    _currentActiveLevelId = widget.activeLevelId;
  }

  Future<void> _handleDuplicateWithContents(RenderSceneLevel level) async {
    setState(() => _busy = true);
    try {
      final result = await LevelQuickActions.duplicateLevelWithContents(
        scene: _currentScene,
        sourceLevelId: level.levelId,
        authoringCommands: widget.commands,
      );
      if (result != null && result.scene != null) {
        _currentScene = result.scene!;
        final newLevel = _currentScene.levels.last;
        _currentActiveLevelId = newLevel.levelId;
        widget.onSelectActiveLevel(newLevel.levelId);
        await widget.onSceneUpdated(
          result,
          '${level.name} nusxalandi va yangi qavat (${newLevel.name}) yaratildi.',
        );
      }
    } catch (e) {
      _showError('Qavatni nusxalashda xatolik: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _handleAddLevelAbove(RenderSceneLevel level) async {
    final height = LevelQuickActions.getStoreyHeight(level, _currentScene.levels);
    final controller = TextEditingController(
      text: widget.units.formatLength(height, withUnit: false),
    );
    final nameController = TextEditingController(
      text: 'Level ${_currentScene.levels.length + 1}',
    );

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Tepasiga yangi qavat qo\'shish'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            TextField(
              controller: nameController,
              decoration: const InputDecoration(
                labelText: 'Qavat nomi',
                isDense: true,
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: 'Oraliq balandlik (${widget.units.lengthSymbol})',
                isDense: true,
                border: const OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Bekor qilish'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Qo\'shish'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    final inputHeight = double.tryParse(controller.text.trim());
    final heightMeters = inputHeight == null ? height : widget.units.toMeters(inputHeight);
    final name = nameController.text.trim().isEmpty ? 'Level ${_currentScene.levels.length + 1}' : nameController.text.trim();

    setState(() => _busy = true);
    try {
      final result = await LevelQuickActions.createLevelAbove(
        scene: _currentScene,
        referenceLevelId: level.levelId,
        authoringCommands: widget.commands,
        name: name,
        offsetMeters: heightMeters,
      );
      if (result != null && result.scene != null) {
        _currentScene = result.scene!;
        final newLevel = _currentScene.levels.last;
        _currentActiveLevelId = newLevel.levelId;
        widget.onSelectActiveLevel(newLevel.levelId);
        await widget.onSceneUpdated(result, '$name qavati yaratildi.');
      }
    } catch (e) {
      _showError('Qavat qo\'shishda xatolik: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _handleEditLevel(RenderSceneLevel level) async {
    final nameCtrl = TextEditingController(text: level.name);
    final elevationCtrl = TextEditingController(
      text: widget.units.formatLength(level.elevationMeters, withUnit: false),
    );
    final wallHeightCtrl = TextEditingController(
      text: widget.units.formatLength(level.defaultWallHeightMeters, withUnit: false),
    );
    bool localCascade = _cascadeShift;

    final updated = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text('${level.name} sozlamalari'),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Nomi',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: elevationCtrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                  decoration: InputDecoration(
                    labelText: 'Mutlaq sath (${widget.units.lengthSymbol})',
                    helperText: 'Nol sathga nisbatan balandlik',
                    isDense: true,
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: wallHeightCtrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    labelText: 'Standart devor balandligi (${widget.units.lengthSymbol})',
                    isDense: true,
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                SwitchListTile.adaptive(
                  value: localCascade,
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Kaskadli siljitish (Cascade)'),
                  subtitle: const Text('Yuqoridagi barcha qavatlarni proporsional surish'),
                  onChanged: (val) => setDialogState(() => localCascade = val),
                ),
              ],
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Bekor qilish'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Saqlash'),
            ),
          ],
        ),
      ),
    );

    if (updated != true) return;

    final rawElev = double.tryParse(elevationCtrl.text.trim());
    final rawHeight = double.tryParse(wallHeightCtrl.text.trim());
    if (rawElev == null || rawHeight == null || rawHeight <= 0) {
      _showError('Noto\'g\'ri balandlik kiritildi.');
      return;
    }

    final newElev = widget.units.toMeters(rawElev);
    final newHeight = widget.units.toMeters(rawHeight);
    final newName = nameCtrl.text.trim().isEmpty ? level.name : nameCtrl.text.trim();

    setState(() => _busy = true);
    try {
      final result = await LevelQuickActions.updateLevelWithCascade(
        scene: _currentScene,
        levelId: level.levelId,
        newElevation: newElev,
        cascade: localCascade,
        authoringCommands: widget.commands,
        newName: newName,
        newDefaultWallHeight: newHeight,
      );
      if (result != null && result.scene != null) {
        _currentScene = result.scene!;
        await widget.onSceneUpdated(result, '$newName qavati yangilandi.');
      }
    } catch (e) {
      _showError('O\'zgartirishda xatolik: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: Theme.of(context).colorScheme.error,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final levelsDescending = LevelQuickActions.sortDescending(_currentScene.levels);

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720, maxHeight: 680),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              // Header
              Row(
                children: <Widget>[
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: colors.primaryContainer,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    alignment: Alignment.center,
                    child: Icon(Icons.apartment_rounded, color: colors.onPrimaryContainer, size: 24),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          'Qavatlar va Sathlar Boshqaruvi',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          'Loyiha qavatlari soni: ${_currentScene.levels.length} ta',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.outline,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_busy)
                    const SizedBox.square(
                      dimension: 24,
                      child: CircularProgressIndicator(strokeWidth: 2.5),
                    )
                  else
                    FilledButton.icon(
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: const Text('Qavat qo\'shish'),
                      onPressed: () {
                        if (levelsDescending.isNotEmpty) {
                          _handleAddLevelAbove(levelsDescending.first);
                        }
                      },
                    ),
                ],
              ),
              const Divider(height: 24),

              // Cascade switch banner
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: colors.surfaceContainerHighest.withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: <Widget>[
                    Icon(Icons.unfold_more_double_rounded, size: 20, color: colors.primary),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          const Text(
                            'Kaskadli siljitish (Auto Cascade)',
                            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                          ),
                          Text(
                            'Qavat balandligi o\'zgarganda uning ustidagi qavatlar avtomatik suriladi',
                            style: TextStyle(fontSize: 11, color: colors.outline),
                          ),
                        ],
                      ),
                    ),
                    Switch.adaptive(
                      value: _cascadeShift,
                      onChanged: (val) => setState(() => _cascadeShift = val),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // Storey stack table
              Expanded(
                child: ListView.separated(
                  itemCount: levelsDescending.length,
                  separatorBuilder: (context, index) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final level = levelsDescending[index];
                    final isActive = level.levelId == _currentActiveLevelId;
                    final storeyHeight = LevelQuickActions.getStoreyHeight(level, _currentScene.levels);

                    return Card(
                      elevation: isActive ? 1 : 0,
                      color: isActive
                          ? colors.primaryContainer.withValues(alpha: 0.35)
                          : colors.surfaceContainerLow,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                        side: BorderSide(
                          color: isActive
                              ? colors.primary
                              : colors.outlineVariant.withValues(alpha: 0.6),
                          width: isActive ? 1.8 : 1.0,
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        child: Row(
                          children: <Widget>[
                            // Floor Icon / Index
                            Container(
                              width: 34,
                              height: 34,
                              decoration: BoxDecoration(
                                color: isActive ? colors.primary : colors.surfaceContainerHighest,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              alignment: Alignment.center,
                              child: Text(
                                '${levelsDescending.length - index}',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  color: isActive ? colors.onPrimary : colors.onSurface,
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),

                            // Name & Elevation Details
                            Expanded(
                              flex: 3,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Row(
                                    children: <Widget>[
                                      Text(
                                        level.name,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 14,
                                        ),
                                      ),
                                      if (isActive) ...<Widget>[
                                        const SizedBox(width: 8),
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: colors.primary,
                                            borderRadius: BorderRadius.circular(4),
                                          ),
                                          child: Text(
                                            'Aktiv plan',
                                            style: TextStyle(
                                              fontSize: 9.5,
                                              color: colors.onPrimary,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    'Sath: ${widget.units.formatLength(level.elevationMeters)}   ·   Oraliq: ${widget.units.formatLength(storeyHeight)}',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: colors.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),

                            // Action buttons
                            IconButton(
                              tooltip: 'Ushbu qavat planiga o\'tish',
                              icon: const Icon(Icons.touch_app_outlined, size: 20),
                              onPressed: _busy || isActive
                                  ? null
                                  : () {
                                      setState(() => _currentActiveLevelId = level.levelId);
                                      widget.onSelectActiveLevel(level.levelId);
                                    },
                            ),
                            IconButton(
                              tooltip: 'Qavatni barcha elementlari bilan nusxalash (Dublikat)',
                              icon: const Icon(Icons.copy_all_rounded, size: 20),
                              color: colors.primary,
                              onPressed: _busy ? null : () => _handleDuplicateWithContents(level),
                            ),
                            IconButton(
                              tooltip: 'Tepasiga yangi qavat qo\'shish',
                              icon: const Icon(Icons.vertical_align_top_rounded, size: 20),
                              onPressed: _busy ? null : () => _handleAddLevelAbove(level),
                            ),
                            IconButton(
                              tooltip: 'Tahrirlash',
                              icon: const Icon(Icons.edit_outlined, size: 20),
                              onPressed: _busy ? null : () => _handleEditLevel(level),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 12),

              // Footer
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: <Widget>[
                  FilledButton.tonal(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Yopish'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
