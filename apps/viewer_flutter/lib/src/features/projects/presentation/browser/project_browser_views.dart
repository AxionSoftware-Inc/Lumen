import 'package:flutter/material.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_models.dart';
import 'package:viewer_flutter/src/features/documentation/application/document_models.dart';
import 'package:viewer_flutter/src/features/schedules/presentation/widgets/revit_schedule_table.dart';
import 'package:viewer_flutter/src/features/viewer/application/workspace/opened_view_tab.dart';
import 'package:viewer_flutter/src/features/viewer/application/workspace/view_workspace_store.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_planar.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_types.dart';

/// Presentation-only view tree for the Project Browser.
///
/// Navigation policy, engine calls, and scene mutation deliberately remain in
/// the host feature. This widget receives only immutable scene data and
/// callbacks, so adding a browser view cannot couple it to FFI or viewport
/// internals.
class ProjectBrowserViews extends StatelessWidget {
  const ProjectBrowserViews({
    super.key,
    required this.scene,
    required this.activeViewTabId,
    required this.onOpen3d,
    required this.onOpenFloorPlan,
    required this.onOpenElevation,
    required this.onOpenSection,
    required this.viewPresentationById,
    required this.sheets,
    this.activeSheetId,
    this.onPlaceViewOnActiveSheet,
    required this.onCreateSheet,
    required this.onOpenSheet,
    this.onDeleteSheet,
    this.onDuplicateSheet,
    this.onCreateSection,
    this.onDeleteSection,
    this.cameraViews = const <OpenedViewTab>[],
    this.onCreateCamera,
    this.onOpenCamera,
    this.onRenderCamera,
    this.onDeleteCamera,
    this.onClose,
  });

  final RenderScene scene;
  final String? activeViewTabId;
  final Future<void> Function() onOpen3d;
  final Future<void> Function(int levelId) onOpenFloorPlan;
  final Future<void> Function(RenderSceneProjectionMode mode) onOpenElevation;
  final Future<void> Function(RenderSceneSection section) onOpenSection;
  final Map<String, OpenedViewTab> viewPresentationById;
  final List<ProjectSheet> sheets;
  final String? activeSheetId;
  final ValueChanged<SheetViewReference>? onPlaceViewOnActiveSheet;
  final VoidCallback onCreateSheet;
  final ValueChanged<String> onOpenSheet;
  final ValueChanged<String>? onDeleteSheet;
  final ValueChanged<String>? onDuplicateSheet;
  final VoidCallback? onCreateSection;
  final ValueChanged<RenderSceneSection>? onDeleteSection;
  final List<OpenedViewTab> cameraViews;
  final VoidCallback? onCreateCamera;
  final ValueChanged<OpenedViewTab>? onOpenCamera;
  final ValueChanged<OpenedViewTab>? onRenderCamera;
  final ValueChanged<OpenedViewTab>? onDeleteCamera;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sections = projectBrowserSections(scene);

    SheetViewReference viewReference({
      required String id,
      required String label,
      required SheetViewKind kind,
      required RenderSceneProjectionMode projectionMode,
      int? levelId,
      RenderSceneSection? section,
    }) {
      final presentation = viewPresentationById[id];
      return SheetViewReference(
        id: id,
        label: label,
        kind: kind,
        projectionMode: projectionMode,
        levelId: levelId,
        section: section,
        displayStyle:
            presentation?.displayStyle ?? RenderSceneDisplayStyle.solid,
        orbitProjectionStyle: presentation?.orbitProjectionStyle ??
            RenderSceneOrbitProjectionStyle.perspective,
      );
    }

    Widget viewRow({
      required String label,
      required bool selected,
      required IconData icon,
      required Future<void> Function() onTap,
      String? subtitle,
      SheetViewReference? dragView,
      VoidCallback? onDelete,
      VoidCallback? onRender,
      VoidCallback? onDuplicate,
      String? deleteTooltip,
      String? duplicateTooltip,
    }) {
      final actions = <Widget>[
        if (onRender != null)
          IconButton(
            icon: const Icon(Icons.auto_awesome_rounded, size: 16),
            tooltip: 'Render',
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
            onPressed: onRender,
          ),
        if (onDuplicate != null)
          IconButton(
            icon: const Icon(Icons.copy_outlined, size: 16),
            tooltip: duplicateTooltip ?? 'Nusxa olish',
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
            onPressed: onDuplicate,
          ),
        if (onDelete != null)
          IconButton(
            icon: const Icon(Icons.delete_outline, size: 16),
            tooltip: deleteTooltip ?? 'O\'chirish',
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
            onPressed: onDelete,
          ),
        if (onPlaceViewOnActiveSheet != null && dragView != null)
          IconButton(
            icon: const Icon(Icons.add_to_photos_outlined, size: 18),
            tooltip: 'Varaqqa joylashtirish',
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
            onPressed: () => onPlaceViewOnActiveSheet!(dragView),
          ),
      ];

      final tile = Material(
        color: Colors.transparent,
        child: ListTile(
          dense: true,
          visualDensity: VisualDensity.compact,
          minLeadingWidth: 24,
          contentPadding: const EdgeInsets.symmetric(horizontal: 12),
          leading: Icon(icon, size: 18),
          selected: selected,
          title: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: subtitle != null
              ? Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                )
              : null,
          trailing: actions.isNotEmpty
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: actions,
                )
              : null,
          onTap: onTap,
        ),
      );
      if (dragView == null) return tile;
      return LongPressDraggable<SheetViewReference>(
        data: dragView,
        delay: const Duration(milliseconds: 280),
        hapticFeedbackOnStart: true,
        feedback: Material(
          elevation: 8,
          borderRadius: BorderRadius.circular(8),
          child: SizedBox(
            width: 220,
            child: ListTile(
              dense: true,
              leading: Icon(icon, size: 18),
              title: Text(dragView.label),
              subtitle: const Text('Drag to place on a sheet'),
            ),
          ),
        ),
        childWhenDragging: Opacity(opacity: 0.35, child: tile),
        child: tile,
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 2, 4, 2),
            child: Row(
              children: <Widget>[
                Text(
                  'Views',
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const Spacer(),
                if (onClose != null)
                  IconButton(
                    iconSize: 20,
                    visualDensity: VisualDensity.compact,
                    tooltip: 'Collapse project browser',
                    onPressed: onClose,
                    icon: const Icon(Icons.chevron_right_rounded),
                  ),
              ],
            ),
          ),
          viewRow(
            label: '3D View',
            icon: Icons.view_in_ar_outlined,
            selected: activeViewTabId == ViewWorkspaceStore.threeDViewId,
            onTap: onOpen3d,
            dragView: viewReference(
              id: ViewWorkspaceStore.threeDViewId,
              label: '3D View',
              kind: SheetViewKind.threeD,
              projectionMode: RenderSceneProjectionMode.isometric,
            ),
          ),
          _ProjectBrowserGroup(
            storageKey: 'project-browser-floor-plans',
            icon: Icons.map_outlined,
            title: const Text('Floor Plans'),
            children: <Widget>[
              for (final level in scene.levels)
                viewRow(
                  label: '${level.name} plan',
                  icon: Icons.grid_4x4_outlined,
                  selected: activeViewTabId ==
                      ViewWorkspaceStore.floorPlanId(level.levelId),
                  onTap: () => onOpenFloorPlan(level.levelId),
                  dragView: viewReference(
                    id: ViewWorkspaceStore.floorPlanId(level.levelId),
                    label: '${level.name} plan',
                    kind: SheetViewKind.floorPlan,
                    projectionMode: RenderSceneProjectionMode.topDown,
                    levelId: level.levelId,
                  ),
                ),
            ],
          ),
          _ProjectBrowserGroup(
            storageKey: 'project-browser-elevations',
            icon: Icons.stacked_line_chart_outlined,
            title: const Text('Elevations'),
            children: <Widget>[
              for (final mode in <RenderSceneProjectionMode>[
                RenderSceneProjectionMode.northElevation,
                RenderSceneProjectionMode.southElevation,
                RenderSceneProjectionMode.eastElevation,
                RenderSceneProjectionMode.westElevation,
              ])
                viewRow(
                  label: mode.shortLabel,
                  icon: Icons.straighten,
                  selected: activeViewTabId == 'elevation-${mode.name}',
                  onTap: () => onOpenElevation(mode),
                  dragView: viewReference(
                    id: 'elevation-${mode.name}',
                    label: '${mode.shortLabel} Elevation',
                    kind: SheetViewKind.elevation,
                    projectionMode: mode,
                  ),
                ),
            ],
          ),
          _ProjectBrowserGroup(
            storageKey: 'project-browser-sections',
            icon: Icons.content_cut_outlined,
            title: Text('Sections (${sections.length})'),
            trailing: onCreateSection != null
                ? IconButton(
                    icon: const Icon(Icons.add_circle_outline, size: 20),
                    tooltip: 'Yangi qirqim (Section)',
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints:
                        const BoxConstraints(minWidth: 32, minHeight: 32),
                    onPressed: onCreateSection,
                  )
                : null,
            children: <Widget>[
              for (final section in sections)
                viewRow(
                  label: section.name,
                  icon: Icons.straighten,
                  selected: activeViewTabId == 'section-${section.name}',
                  onTap: () => onOpenSection(section),
                  onDelete: onDeleteSection != null
                      ? () => onDeleteSection!(section)
                      : null,
                  dragView: viewReference(
                    id: 'section-${section.name}',
                    label: section.name,
                    kind: SheetViewKind.section,
                    projectionMode: projectionModeForSection(section),
                    section: section,
                  ),
                ),
              if (onCreateSection != null)
                ListTile(
                  dense: true,
                  visualDensity: VisualDensity.compact,
                  minLeadingWidth: 24,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                  leading: const Icon(Icons.add, size: 18),
                  title: const Text("Yangi qirqim qo'shish"),
                  onTap: onCreateSection,
                ),
            ],
          ),
          _ProjectBrowserGroup(
            storageKey: 'project-browser-cameras',
            icon: Icons.videocam_outlined,
            title: Text('Kameralar (${cameraViews.length})'),
            initiallyExpanded: cameraViews.isNotEmpty,
            trailing: onCreateCamera != null
                ? IconButton(
                    icon: const Icon(Icons.add_circle_outline, size: 20),
                    tooltip: "Yangi kamera qo'yish",
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints:
                        const BoxConstraints(minWidth: 32, minHeight: 32),
                    onPressed: onCreateCamera,
                  )
                : null,
            children: <Widget>[
              for (final cam in cameraViews)
                viewRow(
                  label: cam.label,
                  icon: Icons.videocam_outlined,
                  selected: activeViewTabId == cam.id,
                  onTap: () async => onOpenCamera?.call(cam),
                  onRender: onRenderCamera != null
                      ? () => onRenderCamera!(cam)
                      : null,
                  onDelete: onDeleteCamera != null
                      ? () => onDeleteCamera!(cam)
                      : null,
                  deleteTooltip: 'Kamerani o\'chirish',
                  dragView: viewReference(
                    id: cam.id,
                    label: cam.label,
                    kind: SheetViewKind.threeD,
                    projectionMode: cam.projectionMode ??
                        RenderSceneProjectionMode.isometric,
                  ),
                ),
              if (onCreateCamera != null)
                ListTile(
                  dense: true,
                  visualDensity: VisualDensity.compact,
                  minLeadingWidth: 24,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                  leading: const Icon(Icons.add, size: 18),
                  title: const Text("Yangi kamera qo'yish"),
                  onTap: onCreateCamera,
                ),
            ],
          ),
          _ProjectBrowserGroup(
            storageKey: 'project-browser-sheets',
            icon: Icons.description_outlined,
            title: Text('Sheets (${sheets.length})'),
            trailing: IconButton(
              icon: const Icon(Icons.add_circle_outline, size: 20),
              tooltip: 'Yangi varaq qo\'shish',
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              onPressed: onCreateSheet,
            ),
            children: <Widget>[
              ListTile(
                dense: true,
                visualDensity: VisualDensity.compact,
                minLeadingWidth: 24,
                contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                leading: const Icon(Icons.add_box_outlined, size: 18),
                title: const Text('New Sheet'),
                subtitle: const Text('A4 / A3 / A2 / A1 / A0 formatlar'),
                onTap: onCreateSheet,
              ),
              for (final sheet in sheets)
                viewRow(
                  label: '${sheet.number} · ${sheet.title}',
                  subtitle: '${sheet.formatLabel} · ${sheet.placements.length} view',
                  icon: Icons.insert_drive_file_outlined,
                  selected: activeViewTabId == 'sheet-${sheet.id}',
                  onTap: () async => onOpenSheet(sheet.id),
                  onDuplicate: onDuplicateSheet != null
                      ? () => onDuplicateSheet!(sheet.id)
                      : null,
                  duplicateTooltip: 'Varaqdan nusxa olish',
                  onDelete: onDeleteSheet != null
                      ? () => onDeleteSheet!(sheet.id)
                      : null,
                  deleteTooltip: 'Varaqni o\'chirish',
                ),
            ],
          ),
          if (scene.importedSchedules.isNotEmpty)
            _ProjectBrowserGroup(
              storageKey: 'project-browser-revit-schedules',
              icon: Icons.table_chart_outlined,
              title: Text('Jadvallar (${scene.importedSchedules.length})'),
              children: <Widget>[
                for (final sched in scene.importedSchedules)
                  viewRow(
                    label: sched.name,
                    subtitle: '${sched.category} • ${sched.rows.length} qator',
                    selected: false,
                    icon: Icons.table_rows_outlined,
                    onTap: () async {
                      await showDialog<void>(
                        context: context,
                        builder: (ctx) => Dialog(
                          insetPadding: const EdgeInsets.all(24),
                          child: SizedBox(
                            width: 920,
                            height: 600,
                            child: Column(
                              children: <Widget>[
                                Expanded(
                                  child: RevitScheduleTable(schedule: sched),
                                ),
                                Padding(
                                  padding: const EdgeInsets.all(8),
                                  child: Align(
                                    alignment: Alignment.centerRight,
                                    child: FilledButton(
                                      onPressed: () => Navigator.of(ctx).pop(),
                                      child: const Text('Yopish'),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

class _ProjectBrowserGroup extends StatelessWidget {
  const _ProjectBrowserGroup({
    required this.storageKey,
    required this.icon,
    required this.title,
    required this.children,
    this.trailing,
    this.initiallyExpanded = false,
  });

  final String storageKey;
  final IconData icon;
  final Widget title;
  final List<Widget> children;
  final Widget? trailing;
  final bool initiallyExpanded;

  @override
  Widget build(BuildContext context) => Material(
        color: Colors.transparent,
        child: ExpansionTile(
          key: PageStorageKey<String>(storageKey),
          dense: true,
          visualDensity: VisualDensity.compact,
          initiallyExpanded: initiallyExpanded,
          backgroundColor: Colors.transparent,
          collapsedBackgroundColor: Colors.transparent,
          leading: Icon(icon, size: 18),
          title: title,
          trailing: trailing,
          children: children,
        ),
      );
}

List<RenderSceneSection> projectBrowserSections(RenderScene scene) {
  return scene.sections;
}
