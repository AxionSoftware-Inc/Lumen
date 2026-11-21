// ignore_for_file: unused_element, unused_element_parameter
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../authoring/application/authoring_command_service.dart';
import '../../../authoring/application/scene/render_scene_editor.dart';
import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../core/domain/assemblies/wall_type_catalog.dart';
import '../../../../core/domain/units/project_unit_settings.dart';
import '../../../../core/presentation/design_system/arvela_tokens.dart';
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
part 'elements/inspectors/site_inspector.dart';
part 'property_editor_level_section.dart';
part 'property_editor_material_section.dart';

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
    this.onEditBoundary,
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
  final ValueChanged<RenderSceneObject>? onEditBoundary;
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
            // 1. Sleek, professional Object Header Card
            _ObjectHeaderCard(
              object: target.object!,
              scene: scene,
              commands: commands,
              onApplied: onApplied,
              onCopy: onCopy,
              onSelectKind: onSelectKind,
              onOpenSelectCategory: onOpenSelectCategory,
            ),
            // 2. Direct Material inspector tile
            if (styleRegistry != null && target.object?.elementId != null) ...[
              _InspectorMaterialSectionCard(
                object: target.object!,
                scene: scene,
                styleRegistry: styleRegistry!,
                commands: commands,
                onApplied: onApplied,
              ),
            ],
            // 3. Object-specific properties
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
              onEditBoundary: onEditBoundary,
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

class _ObjectHeaderCard extends StatelessWidget {
  const _ObjectHeaderCard({
    required this.object,
    required this.scene,
    required this.commands,
    required this.onApplied,
    this.onCopy,
    this.onSelectKind,
    this.onOpenSelectCategory,
  });

  final RenderSceneObject object;
  final RenderScene scene;
  final AuthoringCommandService commands;
  final ApplyInspectorResult onApplied;
  final VoidCallback? onCopy;
  final ValueChanged<String>? onSelectKind;
  final VoidCallback? onOpenSelectCategory;

  IconData _iconForKind(String kindKey) {
    return switch (kindKey.toLowerCase()) {
      'wall' => Icons.view_quilt_outlined,
      'floor' => Icons.layers_outlined,
      'roof' => Icons.roofing_outlined,
      'door' => Icons.sensor_door_outlined,
      'window' => Icons.window_outlined,
      'stair' => Icons.stairs_outlined,
      'room' => Icons.meeting_room_outlined,
      'level' => Icons.horizontal_rule_rounded,
      _ => Icons.category_outlined,
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final borderColor = isDark ? ArvelaColors.borderDark : ArvelaColors.borderLight;
    final displayName = BimElementRegistry.standard.displayName(object.kindKey);

    return Container(
      margin: const EdgeInsets.only(bottom: ArvelaSpacing.sm),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: isDark ? ArvelaColors.surfaceDarkContainer : ArvelaColors.surfaceLight,
        borderRadius: BorderRadius.circular(ArvelaRadius.sm),
        border: Border.all(color: borderColor),
      ),
      child: Row(
        children: [
          Container(
            width: 26,
            height: 26,
            decoration: BoxDecoration(
              color: isDark ? ArvelaColors.primaryHover : ArvelaColors.primaryContainer,
              borderRadius: BorderRadius.circular(ArvelaRadius.xs),
            ),
            alignment: Alignment.center,
            child: Icon(
              _iconForKind(object.kindKey),
              size: 15,
              color: isDark ? ArvelaColors.accentDark : ArvelaColors.primary,
            ),
          ),
          ArvelaSpacing.hGapSm,
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$displayName #${object.elementId ?? ""}',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 12.5,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  object.kind.isNotEmpty ? object.kind : displayName,
                  style: TextStyle(
                    fontSize: 10,
                    color: isDark ? ArvelaColors.slate400 : ArvelaColors.slate500,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          if (onSelectKind != null && object.kind.isNotEmpty)
            IconButton(
              tooltip: 'Barcha ${object.kind}lar',
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.all(4),
              constraints: const BoxConstraints(),
              icon: const Icon(Icons.checklist, size: 16),
              onPressed: () => onSelectKind!(object.kind),
            ),
          if (onOpenSelectCategory != null) ...[
            const SizedBox(width: 4),
            IconButton(
              tooltip: 'Kategoriya bo‘yicha tanlash',
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.all(4),
              constraints: const BoxConstraints(),
              icon: const Icon(Icons.category_outlined, size: 16),
              onPressed: onOpenSelectCategory,
            ),
          ],
          if (onCopy != null) ...[
            const SizedBox(width: 4),
            IconButton(
              tooltip: 'Nusxalash (Copy)',
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.all(4),
              constraints: const BoxConstraints(),
              icon: const Icon(Icons.copy_outlined, size: 16),
              onPressed: onCopy,
            ),
          ],
          if (object.elementId != null) ...[
            const SizedBox(width: 4),
            IconButton(
              tooltip: 'O‘chirish (Delete)',
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.all(4),
              constraints: const BoxConstraints(),
              icon: const Icon(Icons.delete_outline, size: 16, color: ArvelaColors.danger),
              onPressed: () async {
                final result = await commands.deleteElement(
                  object.elementId!,
                  scene: scene,
                );
                await onApplied(result, '$displayName o‘chirildi');
              },
            ),
          ],
        ],
      ),
    );
  }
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
    final isDark = theme.brightness == Brightness.dark;
    final borderColor = isDark ? ArvelaColors.borderDark : ArvelaColors.borderLight;

    return Container(
      margin: const EdgeInsets.only(bottom: ArvelaSpacing.sm),
      decoration: BoxDecoration(
        color: isDark ? ArvelaColors.surfaceDarkContainer : ArvelaColors.surfaceLight,
        borderRadius: BorderRadius.circular(ArvelaRadius.sm),
        border: Border.all(color: borderColor),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    color: isDark ? ArvelaColors.primaryHover : ArvelaColors.primaryContainer,
                    borderRadius: BorderRadius.circular(ArvelaRadius.xs),
                  ),
                  alignment: Alignment.center,
                  child: Icon(
                    icon,
                    size: 14,
                    color: isDark ? ArvelaColors.accentDark : ArvelaColors.primary,
                  ),
                ),
                ArvelaSpacing.hGapSm,
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                      fontSize: 12,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            ...children,
          ],
        ),
      ),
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
    final isDark = theme.brightness == Brightness.dark;
    final borderColor = isDark ? ArvelaColors.borderDark : ArvelaColors.borderLight;

    return Container(
      margin: const EdgeInsets.only(bottom: ArvelaSpacing.sm),
      decoration: BoxDecoration(
        color: isDark ? ArvelaColors.surfaceDarkContainer : ArvelaColors.surfaceLight,
        borderRadius: BorderRadius.circular(ArvelaRadius.sm),
        border: Border.all(color: borderColor),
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
                    size: 14,
                    color: isDark ? ArvelaColors.accentDark : ArvelaColors.primary,
                  ),
                  ArvelaSpacing.hGapSm,
                  Expanded(
                    child: Text(
                      widget.title.toUpperCase(),
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.5,
                        color: isDark ? ArvelaColors.slate400 : ArvelaColors.slate500,
                        fontSize: 10,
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
                    size: 16,
                    color: isDark ? ArvelaColors.slate400 : ArvelaColors.slate500,
                  ),
                ],
              ),
            ),
          ),
          if (_expanded) ...[
            Divider(
              height: 1,
              color: borderColor,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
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
