import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../authoring/application/authoring_command_service.dart';
import '../../../authoring/application/scene/render_scene_editor.dart';
import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../core/domain/assemblies/wall_type_catalog.dart';
import '../../../../core/domain/units/project_unit_settings.dart';
import '../../../../plugins/wall_assembly_layer_editor/wall_assembly_layer_plugin.dart';
import '../../../../plugins/bim_material_manager/bim_material_manager_plugin.dart';
import '../../../../plugins/object_pattern_style/object_pattern_style.dart';
import '../../../../plugins/object_pattern_style/object_style_registry.dart';
import '../../../../plugins/object_pattern_style/pattern_type.dart';
import '../../application/bim_element_registry.dart';
import '../../domain/bim_element_module.dart';
import '../../application/element_parameter_values.dart';
import '../bim_element_inspector_registry.dart';
import '../../application/parameters/linear_element_parameters.dart';
import '../../domain/types/opening_type_catalog.dart';
import '../../application/opening_element_parameters.dart';
import '../../application/parameters/roof_element_parameters.dart';
import '../../application/parameters/room_element_parameters.dart';
import '../../application/parameters/stair_element_parameters.dart';
import '../../application/parameters/surface_element_parameters.dart';
import '../../application/wall_element_parameters.dart';
import '../../../families/application/library/family_asset_repository.dart';
import '../../../families/domain/document/family_document.dart';
import '../../../authoring/presentation/levels/level_management.dart';
import '../../../families/application/representation/family_plan_symbol.dart';
import '../../../families/application/family_instance_adapter.dart';
import '../../../families/application/family_command_service.dart';
import '../inspector_controller.dart';

part 'elements/inspectors/object_inspector_router.dart';
part 'elements/inspectors/floor_inspector.dart';
part 'elements/inspectors/wall_inspector.dart';
part 'elements/inspectors/opening_inspector.dart';
part 'elements/inspectors/roof_inspector.dart';
part 'elements/inspectors/stair_inspector.dart';
part 'elements/inspectors/linear_inspector.dart';
part 'elements/inspectors/family_inspector.dart';
part 'elements/inspectors/room_inspector.dart';

typedef ApplyInspectorResult = Future<void> Function(
  RenderSceneLoadResult result,
  String message,
);

/// Context-sensitive Revit-style Properties surface. Only properties backed by
/// an engine command are editable; derived data is visibly read-only.
class PropertyEditor extends StatelessWidget {
  const PropertyEditor({
    super.key,
    required this.scene,
    required this.target,
    this.styleRegistry,
    required this.commands,
    this.familyCommands,
    required this.familyAssets,
    required this.onApplied,
    required this.onClearSelection,
    required this.units,
    required this.viewRangeMeters,
    required this.onViewRangeChanged,
    required this.showPlanViewRange,
    required this.activePlanLevel,
    this.onCopy,
    this.onSelectKind,
    this.onOpenSelectCategory,
  });

  final RenderScene scene;
  final InspectorTarget target;
  final ObjectStyleRegistry? styleRegistry;
  final AuthoringCommandService commands;
  final FamilyCommandService? familyCommands;
  final FamilyAssetRepository familyAssets;
  final ApplyInspectorResult onApplied;
  final VoidCallback onClearSelection;
  final VoidCallback? onCopy;
  final ValueChanged<String>? onSelectKind;
  final VoidCallback? onOpenSelectCategory;
  final ProjectUnitSettings units;
  final double viewRangeMeters;
  final Future<void> Function(double value) onViewRangeChanged;
  final bool showPlanViewRange;
  final RenderSceneLevel? activePlanLevel;

  @override
  Widget build(BuildContext context) {
    final properties = switch (target.kind) {
      InspectorTargetKind.empty => const _InspectorCard(
          title: 'Select an element',
          icon: Icons.ads_click_outlined,
          children: <Widget>[
            Text('Tap an element to inspect its properties.'),
          ],
        ),
      InspectorTargetKind.multiple => _InspectorCard(
          title: 'Multiple selection',
          icon: Icons.select_all,
          children: <Widget>[
            Text('${target.objects.length} object(s) selected.'),
            const SizedBox(height: 6),
            Row(
              children: <Widget>[
                if (onCopy != null)
                  FilledButton.tonalIcon(
                    onPressed: onCopy,
                    icon: const Icon(Icons.copy_outlined, size: 16),
                    label: const Text('Nusxalash (Copy)'),
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                    ),
                  ),
                const SizedBox(width: 8),
                TextButton.icon(
                  onPressed: onClearSelection,
                  icon: const Icon(Icons.clear, size: 18),
                  label: const Text('Clear'),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                ),
              ],
            ),
          ],
        ),
      InspectorTargetKind.level => _LevelPropertiesSection(
          key: ValueKey<String>('level-${target.level!.levelId}'),
          level: target.level!,
          scene: scene,
          units: units,
          commands: commands,
          onApplied: onApplied,
        ),
      InspectorTargetKind.object => Column(
          key: ValueKey<String>('object-${target.object!.elementId}'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
              child: Row(
                children: <Widget>[
                  if (onCopy != null)
                    ActionChip(
                      avatar: const Icon(Icons.copy_outlined, size: 14),
                      label: const Text('Nusxalash', style: TextStyle(fontSize: 11)),
                      visualDensity: VisualDensity.compact,
                      onPressed: onCopy,
                    ),
                  if (onSelectKind != null && target.object!.kind.isNotEmpty) ...[
                    const SizedBox(width: 4),
                    ActionChip(
                      avatar: const Icon(Icons.checklist, size: 14),
                      label: Text(
                        'Barcha ${target.object!.kind}lar',
                        style: const TextStyle(fontSize: 11),
                      ),
                      visualDensity: VisualDensity.compact,
                      onPressed: () => onSelectKind!(target.object!.kind),
                    ),
                  ],
                  if (onOpenSelectCategory != null) ...[
                    const SizedBox(width: 4),
                    ActionChip(
                      avatar: const Icon(Icons.category_outlined, size: 14),
                      label: const Text('Kategoriya...', style: TextStyle(fontSize: 11)),
                      visualDensity: VisualDensity.compact,
                      onPressed: onOpenSelectCategory,
                    ),
                  ],
                  if (target.object?.elementId != null) ...[
                    const SizedBox(width: 4),
                    ActionChip(
                      avatar: const Icon(Icons.palette_outlined, size: 14),
                      label: const Text('Material...', style: TextStyle(fontSize: 11)),
                      visualDensity: VisualDensity.compact,
                      onPressed: () {
                        final obj = target.object!;
                        final elementId = obj.elementId;
                        if (elementId == null) return;
                        int? initialMatId = int.tryParse(
                          obj.metadata['material_id']?.toString() ?? '',
                        );
                        if (initialMatId == null && obj.materialCategory.isNotEmpty) {
                          final all = BimMaterialRegistry.instance.getAllMaterials();
                          final currentCat = obj.materialCategory.toLowerCase();
                          final match = all.where((m) =>
                              m.name.toLowerCase() == currentCat ||
                              m.category.toLowerCase() == currentCat).firstOrNull;
                          if (match != null) {
                            initialMatId = match.id;
                          }
                        }
                        BimMaterialManagerDialog.show(
                          context,
                          initialMaterialId: initialMatId,
                          selectedObjectId: elementId,
                          selectedObjectKind: obj.kind,
                          selectedObjectName:
                              '${BimElementRegistry.standard.displayName(obj.kindKey)} #$elementId',
                          onApplyToElement: (material) async {
                            final service = BimMaterialService(
                              commands: commands,
                              registry: BimMaterialRegistry.instance,
                              styleRegistry: styleRegistry,
                            );
                            final result = await service.applyMaterialToElement(
                              elementId: elementId,
                              material: material,
                              currentScene: scene,
                            );
                            await onApplied(
                              result,
                              'Material "${material.name}" obyektga qo‘llandi',
                            );
                          },
                        );
                      },
                    ),
                  ],
                ],
              ),
            ),
            if (styleRegistry != null && target.object?.elementId != null) ...[
              const SizedBox(height: 6),
              _InspectorMaterialSectionCard(
                object: target.object!,
                scene: scene,
                styleRegistry: styleRegistry!,
                commands: commands,
                onApplied: onApplied,
              ),
            ],
            const SizedBox(height: 6),
            _ObjectInspectorRouter(
              object: target.object!,
              scene: scene,
              levels: scene.levels,
              units: units,
              commands: commands,
              familyCommands: familyCommands,
              familyAssets: familyAssets,
              styleRegistry: styleRegistry,
              onApplied: onApplied,
            ),
          ],
        ),
    };
    final sections = <Widget>[properties];
    if (showPlanViewRange &&
        target.kind != InspectorTargetKind.object &&
        target.kind != InspectorTargetKind.multiple) {
      sections
        ..add(const SizedBox(height: 6))
        ..add(
          _PlanViewRangeSection(
            level: activePlanLevel,
            units: units,
            value: viewRangeMeters,
            onChanged: onViewRangeChanged,
          ),
        );
    }
    if (target.kind == InspectorTargetKind.object) {
      sections
        ..add(const SizedBox(height: 6))
        ..add(
          _DeleteElementButton(
            object: target.object!,
            scene: scene,
            commands: commands,
            onApplied: onApplied,
          ),
        );
    }
    if (sections.length == 1) return properties;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: sections,
    );
  }
}

class _PlanViewRangeSection extends StatefulWidget {
  const _PlanViewRangeSection({
    required this.level,
    required this.units,
    required this.value,
    required this.onChanged,
  });

  final RenderSceneLevel? level;
  final ProjectUnitSettings units;
  final double value;
  final Future<void> Function(double value) onChanged;

  @override
  State<_PlanViewRangeSection> createState() => _PlanViewRangeSectionState();
}

class _PlanViewRangeSectionState extends State<_PlanViewRangeSection> {
  late final TextEditingController _controller;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(
      text: _number(widget.value, units: widget.units, withUnit: false),
    );
  }

  @override
  void didUpdateWidget(covariant _PlanViewRangeSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_busy &&
        (oldWidget.value != widget.value || oldWidget.units != widget.units)) {
      _controller.text =
          _number(widget.value, units: widget.units, withUnit: false);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final displayValue = double.tryParse(_controller.text.trim());
    final value =
        displayValue == null ? null : widget.units.toMeters(displayValue);
    if (value == null || !value.isFinite || value <= 0.05 || value > 20.0) {
      _controller.text =
          _number(widget.value, units: widget.units, withUnit: false);
      return;
    }
    setState(() => _busy = true);
    try {
      await widget.onChanged(value);
    } catch (_) {
      if (mounted) {
        _controller.text =
            _number(widget.value, units: widget.units, withUnit: false);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => _InspectorCard(
        title: 'View range · ${widget.level?.name ?? 'Active level'}',
        icon: Icons.height_outlined,
        children: <Widget>[
          _field('Cut height (${widget.units.lengthSymbol})', _controller,
              numeric: true, onEditingComplete: _save),
        ],
      );
}

class _LevelPropertiesSection extends StatefulWidget {
  const _LevelPropertiesSection({
    super.key,
    required this.level,
    required this.scene,
    required this.units,
    required this.commands,
    required this.onApplied,
  });
  final RenderSceneLevel level;
  final RenderScene scene;
  final ProjectUnitSettings units;
  final AuthoringCommandService commands;
  final ApplyInspectorResult onApplied;

  @override
  State<_LevelPropertiesSection> createState() =>
      _LevelPropertiesSectionState();
}

class _LevelPropertiesSectionState extends State<_LevelPropertiesSection> {
  late final TextEditingController _name;
  late final TextEditingController _elevation;
  late final TextEditingController _height;
  bool _busy = false;
  bool _cascade = true;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.level.name);
    _elevation = TextEditingController(
        text: _number(widget.level.elevationMeters,
            units: widget.units, withUnit: false));
    _height = TextEditingController(
        text: _number(widget.level.defaultWallHeightMeters,
            units: widget.units, withUnit: false));
  }

  @override
  void didUpdateWidget(covariant _LevelPropertiesSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldElevation = _number(
      oldWidget.level.elevationMeters,
      units: oldWidget.units,
      withUnit: false,
    );
    final oldHeight = _number(
      oldWidget.level.defaultWallHeightMeters,
      units: oldWidget.units,
      withUnit: false,
    );
    if (oldWidget.units != widget.units || _elevation.text == oldElevation) {
      _elevation.text = _number(widget.level.elevationMeters,
          units: widget.units, withUnit: false);
    }
    if (oldWidget.units != widget.units || _height.text == oldHeight) {
      _height.text = _number(widget.level.defaultWallHeightMeters,
          units: widget.units, withUnit: false);
    }
    if (_name.text == oldWidget.level.name) _name.text = widget.level.name;
  }

  @override
  void dispose() {
    _name.dispose();
    _elevation.dispose();
    _height.dispose();
    super.dispose();
  }

  void _restoreFromLevel() {
    _name.text = widget.level.name;
    _elevation.text = _number(widget.level.elevationMeters,
        units: widget.units, withUnit: false);
    _height.text = _number(widget.level.defaultWallHeightMeters,
        units: widget.units, withUnit: false);
  }

  Future<void> _save() async {
    if (_busy) return;
    final displayElevation = double.tryParse(_elevation.text.trim());
    final displayHeight = double.tryParse(_height.text.trim());
    final elevation = displayElevation == null
        ? null
        : widget.units.toMeters(displayElevation);
    final height =
        displayHeight == null ? null : widget.units.toMeters(displayHeight);
    if (elevation == null ||
        height == null ||
        !elevation.isFinite ||
        !height.isFinite ||
        height <= 0 ||
        _name.text.trim().isEmpty) {
      _restoreFromLevel();
      return;
    }
    setState(() => _busy = true);
    try {
      final result = await LevelQuickActions.updateLevelWithCascade(
        scene: widget.scene,
        levelId: widget.level.levelId,
        newElevation: elevation,
        cascade: _cascade,
        authoringCommands: widget.commands,
        newName: _name.text.trim(),
        newDefaultWallHeight: height,
      );
      if (result == null || result.scene == null) {
        if (mounted) _restoreFromLevel();
        return;
      }
      await widget.onApplied(result, '${_name.text.trim()} updated.');
    } catch (_) {
      if (mounted) _restoreFromLevel();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _duplicateLevel() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final result = await LevelQuickActions.duplicateLevelWithContents(
        scene: widget.scene,
        sourceLevelId: widget.level.levelId,
        authoringCommands: widget.commands,
      );
      if (result != null && result.scene != null) {
        final newLevel = result.scene!.levels.last;
        await widget.onApplied(
          result,
          '${widget.level.name} nusxalandi va ${newLevel.name} yaratildi.',
        );
      }
    } catch (_) {
      // handled
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addLevelAbove() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final result = await LevelQuickActions.createLevelAbove(
        scene: widget.scene,
        referenceLevelId: widget.level.levelId,
        authoringCommands: widget.commands,
      );
      if (result != null && result.scene != null) {
        final newLevel = result.scene!.levels.last;
        await widget.onApplied(result, '${newLevel.name} qavati yaratildi.');
      }
    } catch (_) {
      // handled
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final storeyHeight = LevelQuickActions.getStoreyHeight(
      widget.level,
      widget.scene.levels,
    );
    return _InspectorCard(
      title: widget.level.name,
      icon: Icons.height_outlined,
      children: <Widget>[
        _field('Name', _name, onEditingComplete: _save),
        _fieldPair(
          'Elevation (${widget.units.lengthSymbol})',
          _elevation,
          'Default wall height (${widget.units.lengthSymbol})',
          _height,
          numeric: true,
          onEditingComplete: _save,
        ),
        _row('Qavat oralig\'i (Storey height)', widget.units.formatLength(storeyHeight)),
        const SizedBox(height: 6),
        _compactSwitch(
          label: 'Kaskadli siljitish (Cascade)',
          value: _cascade,
          onChanged: (val) => setState(() => _cascade = val),
        ),
        const SizedBox(height: 8),
        Row(
          children: <Widget>[
            Expanded(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                ),
                onPressed: _busy ? null : _duplicateLevel,
                icon: const Icon(Icons.copy_all_rounded, size: 16),
                label: const Text('Dublikat', style: TextStyle(fontSize: 12)),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                ),
                onPressed: _busy ? null : _addLevelAbove,
                icon: const Icon(Icons.add_rounded, size: 16),
                label: const Text('+ Qavat', style: TextStyle(fontSize: 12)),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _ReadOnlyObjectSection extends StatelessWidget {
  const _ReadOnlyObjectSection(
      {required this.object, required this.title, required this.rows});
  final RenderSceneObject object;
  final String title;
  final Map<String, String> rows;
  @override
  Widget build(BuildContext context) => _InspectorCard(
          title: title,
          icon: _icon(object.kindKey),
          children: <Widget>[
            for (final entry in rows.entries) _row(entry.key, entry.value),
          ]);
}

class _DeleteElementButton extends StatefulWidget {
  const _DeleteElementButton({
    required this.object,
    required this.scene,
    required this.commands,
    required this.onApplied,
  });

  final RenderSceneObject object;
  final RenderScene scene;
  final AuthoringCommandService commands;
  final ApplyInspectorResult onApplied;

  @override
  State<_DeleteElementButton> createState() => _DeleteElementButtonState();
}

class _DeleteElementButtonState extends State<_DeleteElementButton> {
  bool _busy = false;

  Future<void> _delete() async {
    final id = widget.object.elementId;
    if (id == null) return;
    setState(() => _busy = true);
    try {
      final result = await widget.commands.deleteElement(
        id,
        scene: widget.scene,
      );
      await widget.onApplied(result, '${_label(widget.object)} deleted.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
        style: OutlinedButton.styleFrom(
          foregroundColor: Theme.of(context).colorScheme.error,
          minimumSize: const Size.fromHeight(34),
          visualDensity: VisualDensity.compact,
        ),
        onPressed: _busy ? null : _delete,
        icon: _busy
            ? const SizedBox.square(
                dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
            : const Icon(Icons.delete_outline, size: 17),
        label: const Text('Delete element'),
      );
}

class _InspectorCard extends StatelessWidget {
  const _InspectorCard(
      {required this.title, required this.icon, required this.children});
  final String title;
  final IconData icon;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(
          color: colors.outlineVariant.withValues(alpha: 0.7),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 9),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Container(
                  width: 26,
                  height: 26,
                  decoration: BoxDecoration(
                    color: colors.primaryContainer,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  alignment: Alignment.center,
                  child: Icon(
                    icon,
                    size: 16,
                    color: colors.onPrimaryContainer,
                  ),
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 7),
            ...children,
          ],
        ),
      ),
    );
  }
}

class _InspectorMaterialSectionCard extends StatelessWidget {
  const _InspectorMaterialSectionCard({
    required this.object,
    required this.scene,
    required this.styleRegistry,
    required this.commands,
    required this.onApplied,
  });

  final RenderSceneObject object;
  final RenderScene scene;
  final ObjectStyleRegistry styleRegistry;
  final AuthoringCommandService commands;
  final ApplyInspectorResult onApplied;

  void _openMaterialEditor(BuildContext context) {
    final elementId = object.elementId;
    if (elementId == null) return;

    int? initialMatId = int.tryParse(
      object.metadata['material_id']?.toString() ?? '',
    );

    if (initialMatId == null && object.materialCategory.isNotEmpty) {
      final all = BimMaterialRegistry.instance.getAllMaterials();
      final currentCategory = object.materialCategory.toLowerCase();
      final match = all.where((m) =>
          m.name.toLowerCase() == currentCategory ||
          m.category.toLowerCase() == currentCategory).firstOrNull;
      if (match != null) {
        initialMatId = match.id;
      }
    }

    BimMaterialManagerDialog.show(
      context,
      initialMaterialId: initialMatId,
      selectedObjectId: elementId,
      selectedObjectKind: object.kind,
      selectedObjectName:
          '${BimElementRegistry.standard.displayName(object.kindKey)} #$elementId',
      onApplyToElement: (material) async {
        final service = BimMaterialService(
          commands: commands,
          registry: BimMaterialRegistry.instance,
          styleRegistry: styleRegistry,
        );
        final result = await service.applyMaterialToElement(
          elementId: elementId,
          material: material,
          currentScene: scene,
        );
        await onApplied(
          result,
          'Material "${material.name}" obyektga qo‘llandi',
        );
      },
    );
  }

  Color? _resolveCurrentColor(ObjectPatternStyle? style) {
    if (style?.fillColor != null) return style!.fillColor;
    final metaColor = object.metadata['material_color']?.toString();
    if (metaColor != null && metaColor.startsWith('#')) {
      final hex = metaColor.replaceAll('#', '');
      final val = int.tryParse(hex, radix: 16);
      if (val != null) {
        return Color(hex.length <= 6 ? (0xFF000000 | val) : val);
      }
    }
    final matIdStr = object.metadata['material_id']?.toString();
    final matId = matIdStr != null ? int.tryParse(matIdStr) : null;
    if (matId != null) {
      final bimMat = BimMaterialRegistry.instance.getMaterial(matId);
      if (bimMat != null) return bimMat.color;
      final sceneMat = scene.materials.where((m) => m.id == matId).firstOrNull;
      if (sceneMat != null) {
        final hex = sceneMat.displayColor.replaceAll('#', '');
        final val = int.tryParse(hex, radix: 16);
        if (val != null) {
          return Color(hex.length <= 6 ? (0xFF000000 | val) : val);
        }
      }
    }
    return null;
  }

  String _resolveMaterialName(ObjectPatternStyle? customStyle) {
    final metaName = object.metadata['material_name']?.toString();
    if (metaName != null && metaName.trim().isNotEmpty) {
      return metaName.trim();
    }
    final matIdStr = object.metadata['material_id']?.toString();
    final matId = matIdStr != null ? int.tryParse(matIdStr) : null;
    if (matId != null) {
      final bimMat = BimMaterialRegistry.instance.getMaterial(matId);
      if (bimMat != null) return bimMat.name;
    }
    if (object.materialCategory.isNotEmpty &&
        object.materialCategory != 'generic' &&
        object.materialCategory != 'basic') {
      return object.materialCategory;
    }
    if (customStyle != null && customStyle.hasPattern) {
      return customStyle.patternType.label;
    }
    return 'Standart material';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final elementIdStr = object.elementId?.toString() ?? '';

    return ListenableBuilder(
      listenable: styleRegistry,
      builder: (context, _) {
        final customStyle = styleRegistry.getStyle(elementIdStr);
        final effectiveStyle = styleRegistry.getEffectiveStyle(
          elementId: elementIdStr,
          kindKey: object.kindKey,
        );
        final hasCustom = styleRegistry.hasCustomStyle(elementIdStr);
        final activeStyle = customStyle ?? effectiveStyle;
        final currentColor = _resolveCurrentColor(activeStyle) ?? colors.surfaceContainerHighest;
        final currentName = _resolveMaterialName(customStyle);
        final pattern = activeStyle?.patternType ?? ArchitecturalPatternType.none;

        final subtitleText = pattern != ArchitecturalPatternType.none
            ? '${pattern.label} (${(activeStyle?.scale ?? 1.0).toStringAsFixed(1)}x)'
            : (activeStyle?.fillColor != null ? 'Tekis rang' : 'Tahrirlash uchun bosing');

        return Container(
          margin: const EdgeInsets.only(bottom: 7),
          decoration: BoxDecoration(
            color: colors.surfaceContainerLowest,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: hasCustom
                  ? colors.primary.withValues(alpha: 0.6)
                  : colors.outlineVariant.withValues(alpha: 0.5),
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: () => _openMaterialEditor(context),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.palette_outlined,
                          size: 15,
                          color: colors.primary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'MATERIAL VA VIZUAL KO‘RINISH',
                            style: theme.textTheme.labelMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.5,
                              color: colors.onSurface,
                              fontSize: 10.5,
                            ),
                          ),
                        ),
                        if (hasCustom)
                          Container(
                            margin: const EdgeInsets.only(right: 6),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 1.5,
                            ),
                            decoration: BoxDecoration(
                              color: colors.primaryContainer,
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              'Moslangan',
                              style: TextStyle(
                                fontSize: 9.5,
                                fontWeight: FontWeight.bold,
                                color: colors.onPrimaryContainer,
                              ),
                            ),
                          ),
                        Icon(
                          Icons.open_in_new,
                          size: 14,
                          color: colors.primary.withValues(alpha: 0.8),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: currentColor,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                              color: colors.outlineVariant,
                              width: 1,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.08),
                                blurRadius: 2,
                                offset: const Offset(0, 1),
                              ),
                            ],
                          ),
                          child: pattern != ArchitecturalPatternType.none
                              ? Icon(
                                  pattern.icon,
                                  size: 18,
                                  color: currentColor.computeLuminance() > 0.5
                                      ? Colors.black87
                                      : Colors.white,
                                )
                              : null,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                currentName,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 1),
                              Text(
                                subtitleText,
                                style: TextStyle(
                                  fontSize: 10.5,
                                  color: colors.onSurfaceVariant,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                        if (hasCustom)
                          IconButton(
                            icon: const Icon(Icons.restart_alt, size: 16),
                            tooltip: 'Standartga qaytarish',
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.all(4),
                            constraints: const BoxConstraints(),
                            onPressed: () {
                              styleRegistry.clearStyle(elementIdStr);
                            },
                          ),
                        const SizedBox(width: 4),
                        FilledButton.tonalIcon(
                          key: const ValueKey('open_material_editor_dialog_btn'),
                          icon: const Icon(Icons.tune, size: 13),
                          label: const Text(
                            'Tahrirlash',
                            style: TextStyle(fontSize: 11),
                          ),
                          style: FilledButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                          ),
                          onPressed: () => _openMaterialEditor(context),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _InspectorCollapsibleSection extends StatefulWidget {
  const _InspectorCollapsibleSection({
    super.key,
    required this.title,
    required this.icon,
    required this.children,
    this.initiallyExpanded = true,
    this.badge,
    this.trailing,
  });

  final String title;
  final IconData icon;
  final List<Widget> children;
  final bool initiallyExpanded;
  final Widget? badge;
  final Widget? trailing;

  @override
  State<_InspectorCollapsibleSection> createState() =>
      _InspectorCollapsibleSectionState();
}

class _InspectorCollapsibleSectionState
    extends State<_InspectorCollapsibleSection> {
  late bool _expanded;

  @override
  void initState() {
    super.initState();
    _expanded = widget.initiallyExpanded;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 7),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: colors.outlineVariant.withValues(alpha: 0.5),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              child: Row(
                children: <Widget>[
                  Icon(
                    widget.icon,
                    size: 15,
                    color: colors.primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      widget.title.toUpperCase(),
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.5,
                        color: colors.onSurface,
                        fontSize: 10.5,
                      ),
                    ),
                  ),
                  if (widget.badge != null) widget.badge!,
                  if (widget.trailing != null) ...[
                    const SizedBox(width: 4),
                    widget.trailing!,
                  ],
                  const SizedBox(width: 4),
                  Icon(
                    _expanded
                        ? Icons.keyboard_arrow_up
                        : Icons.keyboard_arrow_down,
                    size: 18,
                    color: colors.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
          if (_expanded) ...[
            Divider(
              height: 1,
              color: colors.outlineVariant.withValues(alpha: 0.35),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 9),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: widget.children,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

Widget _propertyRow(String label, String value, {Widget? trailing}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 2.5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          Expanded(
            flex: 5,
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 11.5,
                color: Color(0xFF64748B),
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          Expanded(
            flex: 6,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                Flexible(
                  child: Text(
                    value,
                    textAlign: TextAlign.right,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (trailing != null) ...[
                  const SizedBox(width: 4),
                  trailing,
                ],
              ],
            ),
          ),
        ],
      ),
    );

Widget _field(
  String label,
  TextEditingController controller, {
  bool numeric = false,
  ValueChanged<String>? onChanged,
  VoidCallback? onEditingComplete,
}) =>
    Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: TextField(
        controller: controller,
        maxLines: 1,
        textInputAction: TextInputAction.done,
        style: const TextStyle(fontSize: 13),
        onChanged: onChanged,
        onEditingComplete: onEditingComplete,
        onTapOutside:
            onEditingComplete == null ? null : (_) => onEditingComplete(),
        keyboardType: numeric
            ? const TextInputType.numberWithOptions(decimal: true, signed: true)
            : TextInputType.text,
        decoration: InputDecoration(
          labelText: label,
          labelStyle: const TextStyle(fontSize: 12),
          isDense: true,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(6),
          ),
        ),
      ),
    );

Widget _fieldPair(
  String firstLabel,
  TextEditingController firstController,
  String secondLabel,
  TextEditingController secondController, {
  bool numeric = false,
  VoidCallback? onEditingComplete,
}) =>
    Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Expanded(
            child: _field(firstLabel, firstController,
                numeric: numeric, onEditingComplete: onEditingComplete)),
        const SizedBox(width: 6),
        Expanded(
            child: _field(secondLabel, secondController,
                numeric: numeric, onEditingComplete: onEditingComplete)),
      ],
    );

Widget _sectionLabel(String label) => Padding(
      padding: const EdgeInsets.only(top: 2, bottom: 4),
      child: Text(
        label.toUpperCase(),
        style: const TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.5,
          textBaseline: TextBaseline.alphabetic,
        ),
      ),
    );

Widget _compactSwitch({
  required String label,
  required bool value,
  required ValueChanged<bool>? onChanged,
}) =>
    SizedBox(
      height: 34,
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(label, style: const TextStyle(fontSize: 12)),
          ),
          Transform.scale(
            scale: 0.82,
            child: Switch.adaptive(
              value: value,
              onChanged: onChanged,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          ),
        ],
      ),
    );

InputDecoration _dropdownDecoration(String label) => InputDecoration(
      labelText: label,
      labelStyle: const TextStyle(fontSize: 12),
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(6)),
    );

Widget _row(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 1),
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
      Expanded(
        child: Text(
          label,
          style: const TextStyle(fontSize: 11.5),
        ),
      ),
      Flexible(
        child: Text(
          value,
          textAlign: TextAlign.right,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
        ),
      )
    ]));
String _number(
  double value, {
  ProjectUnitSettings? units,
  bool withUnit = false,
}) =>
    units == null
        ? value.toStringAsFixed(2)
        : units.formatLength(value, withUnit: withUnit);
String _label(RenderSceneObject object) =>
    BimElementRegistry.standard.displayName(object.kind);
IconData _icon(String kind) => switch (kind) {
      'wall' => Icons.architecture_outlined,
      'door' => Icons.door_front_door_outlined,
      'window' => Icons.window_outlined,
      'stair' => Icons.stairs_outlined,
      'roof' => Icons.roofing_outlined,
      'floor' || 'slab' => Icons.layers_outlined,
      'ceiling' => Icons.space_dashboard_outlined,
      'column' => Icons.view_column_outlined,
      'beam' => Icons.horizontal_rule,
      'furniture' || 'proxy' || 'casework' || 'fixture' =>
        Icons.weekend_outlined,
      _ => Icons.category_outlined
    };
