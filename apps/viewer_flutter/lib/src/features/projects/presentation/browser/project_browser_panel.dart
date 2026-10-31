import 'package:flutter/material.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_models.dart';
import 'package:viewer_flutter/src/features/documentation/application/document_models.dart';
import 'package:viewer_flutter/src/features/schedules/presentation/quantity_schedule_dialog.dart';
import 'package:viewer_flutter/src/features/viewer/application/workspace/opened_view_tab.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_types.dart';

import 'project_browser_views.dart';

/// Complete Project Browser presentation feature.
///
/// The shell owns navigation and selection use-cases through callbacks. This
/// module owns no FFI handles, viewport controllers, or mutable project state.
class ProjectBrowserPanel extends StatelessWidget {
  const ProjectBrowserPanel({
    super.key,
    required this.scene,
    required this.availableKinds,
    required this.visibleKinds,
    required this.activeViewTabId,
    required this.onClose,
    required this.onVisibleKindsChanged,
    required this.onOpen3d,
    required this.onOpenFloorPlan,
    required this.onOpenElevation,
    required this.onOpenSection,
    this.onCreateSection,
    this.onDeleteSection,
    required this.viewPresentationById,
    required this.sheets,
    this.activeSheetId,
    this.onPlaceViewOnActiveSheet,
    required this.onCreateSheet,
    required this.onOpenSheet,
    required this.onOpenSchedule,
    this.showDeferredInteriorAction = false,
    this.onLoadInterior,
    this.cameraViews = const <OpenedViewTab>[],
    this.onCreateCamera,
    this.onOpenCamera,
    this.onRenderCamera,
    this.onDeleteCamera,
  });

  final RenderScene? scene;
  final List<String> availableKinds;
  final Set<String> visibleKinds;
  final String? activeViewTabId;
  final VoidCallback onClose;
  final ValueChanged<Set<String>> onVisibleKindsChanged;
  final Future<void> Function() onOpen3d;
  final Future<void> Function(int levelId) onOpenFloorPlan;
  final Future<void> Function(RenderSceneProjectionMode mode) onOpenElevation;
  final Future<void> Function(RenderSceneSection section) onOpenSection;
  final VoidCallback? onCreateSection;
  final ValueChanged<RenderSceneSection>? onDeleteSection;
  final Map<String, OpenedViewTab> viewPresentationById;
  final List<ProjectSheet> sheets;
  final String? activeSheetId;
  final ValueChanged<SheetViewReference>? onPlaceViewOnActiveSheet;
  final VoidCallback onCreateSheet;
  final ValueChanged<String> onOpenSheet;
  final ValueChanged<ProjectScheduleKind> onOpenSchedule;
  final bool showDeferredInteriorAction;
  final VoidCallback? onLoadInterior;
  final List<OpenedViewTab> cameraViews;
  final VoidCallback? onCreateCamera;
  final ValueChanged<OpenedViewTab>? onOpenCamera;
  final ValueChanged<OpenedViewTab>? onRenderCamera;
  final ValueChanged<OpenedViewTab>? onDeleteCamera;

  @override
  Widget build(BuildContext context) {
    final activeScene = scene;
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 8, 8),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  'Project Browser',
                  style: theme.textTheme.titleMedium,
                ),
              ),
              IconButton(
                tooltip: 'Collapse project browser',
                onPressed: onClose,
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
        ),
        Expanded(
          child: CustomScrollView(
            slivers: <Widget>[
              if (activeScene != null)
                SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      ProjectBrowserViews(
                        scene: activeScene,
                        activeViewTabId: activeViewTabId,
                        onOpen3d: onOpen3d,
                        onOpenFloorPlan: onOpenFloorPlan,
                        onOpenElevation: onOpenElevation,
                        onOpenSection: onOpenSection,
                        onCreateSection: onCreateSection,
                        onDeleteSection: onDeleteSection,
                        viewPresentationById: viewPresentationById,
                        sheets: sheets,
                        activeSheetId: activeSheetId,
                        onPlaceViewOnActiveSheet: onPlaceViewOnActiveSheet,
                        onCreateSheet: onCreateSheet,
                        onOpenSheet: onOpenSheet,
                        cameraViews: cameraViews,
                        onCreateCamera: onCreateCamera,
                        onOpenCamera: onOpenCamera,
                        onRenderCamera: onRenderCamera,
                        onDeleteCamera: onDeleteCamera,
                      ),
                      const Divider(height: 20),
                      Material(
                        color: Colors.transparent,
                        child: ExpansionTile(
                          key: const PageStorageKey<String>(
                              'project-browser-schedules'),
                          dense: true,
                          visualDensity: VisualDensity.compact,
                          initiallyExpanded: true,
                          backgroundColor: Colors.transparent,
                          collapsedBackgroundColor: Colors.transparent,
                          leading:
                              const Icon(Icons.table_chart_outlined, size: 18),
                          title: const Text('Schedules'),
                          children: <Widget>[
                            ListTile(
                              dense: true,
                              visualDensity: VisualDensity.compact,
                              minLeadingWidth: 24,
                              contentPadding:
                                  const EdgeInsets.symmetric(horizontal: 12),
                              leading: const Icon(Icons.meeting_room_outlined,
                                  size: 18),
                              title: const Text('Room schedule'),
                              subtitle: const Text(
                                  'Area, perimeter and boundary walls'),
                              onTap: () =>
                                  onOpenSchedule(ProjectScheduleKind.rooms),
                            ),
                            ListTile(
                              dense: true,
                              visualDensity: VisualDensity.compact,
                              minLeadingWidth: 24,
                              contentPadding:
                                  const EdgeInsets.symmetric(horizontal: 12),
                              leading: const Icon(Icons.door_front_door_outlined,
                                  size: 18),
                              title: const Text('Door schedule'),
                              subtitle: const Text(
                                  'Marks, dimensions, fire rating'),
                              onTap: () =>
                                  onOpenSchedule(ProjectScheduleKind.doors),
                            ),
                            ListTile(
                              dense: true,
                              visualDensity: VisualDensity.compact,
                              minLeadingWidth: 24,
                              contentPadding:
                                  const EdgeInsets.symmetric(horizontal: 12),
                              leading: const Icon(Icons.window_outlined,
                                  size: 18),
                              title: const Text('Window schedule'),
                              subtitle: const Text(
                                  'Marks, dimensions, sill heights'),
                              onTap: () =>
                                  onOpenSchedule(ProjectScheduleKind.windows),
                            ),
                            ListTile(
                              dense: true,
                              visualDensity: VisualDensity.compact,
                              minLeadingWidth: 24,
                              contentPadding:
                                  const EdgeInsets.symmetric(horizontal: 12),
                              leading: const Icon(Icons.view_column_outlined,
                                  size: 18),
                              title: const Text('Wall schedule'),
                              subtitle: const Text(
                                  'Types, net areas and volumes'),
                              onTap: () =>
                                  onOpenSchedule(ProjectScheduleKind.walls),
                            ),
                            ListTile(
                              dense: true,
                              visualDensity: VisualDensity.compact,
                              minLeadingWidth: 24,
                              contentPadding:
                                  const EdgeInsets.symmetric(horizontal: 12),
                              leading: const Icon(Icons.calculate_outlined,
                                  size: 18),
                              title: const Text('Quantity takeoff'),
                              subtitle: const Text(
                                  'Walls, floors, openings and cost lines'),
                              onTap: () => onOpenSchedule(
                                  ProjectScheduleKind.quantities),
                            ),
                          ],
                        ),
                      ),
                      const Divider(height: 20),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text('Categories',
                                style: theme.textTheme.labelLarge),
                            const SizedBox(height: 6),
                            if (showDeferredInteriorAction &&
                                onLoadInterior != null) ...<Widget>[
                              OutlinedButton.icon(
                                onPressed: onLoadInterior,
                                icon: const Icon(Icons.layers_outlined,
                                    size: 18),
                                label: const Text('Load interior elements'),
                              ),
                              const SizedBox(height: 8),
                            ],
                            _KindFilterWrap(
                              availableKinds: availableKinds,
                              selectedKinds: visibleKinds,
                              kindCounts: activeScene.kindCounts,
                              onChanged: onVisibleKindsChanged,
                            ),
                          ],
                        ),
                      ),
                      const Divider(height: 20),
                    ],
                  ),
                ),
              if (activeScene == null)
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: _BrowserEmptyMessage(
                    icon: Icons.data_object,
                    title: 'No scene loaded',
                    message: 'Load a RenderScene sample to inspect objects.',
                  ),
                )
            ],
          ),
        ),
      ],
    );
  }
}

class _KindFilterWrap extends StatelessWidget {
  const _KindFilterWrap({
    required this.availableKinds,
    required this.selectedKinds,
    required this.kindCounts,
    required this.onChanged,
  });

  final List<String> availableKinds;
  final Set<String> selectedKinds;
  final Map<String, int> kindCounts;
  final ValueChanged<Set<String>> onChanged;

  @override
  Widget build(BuildContext context) {
    if (availableKinds.isEmpty) return const SizedBox.shrink();
    final allSelected = selectedKinds.isEmpty;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: <Widget>[
        FilterChip(
          label: const Text('All'),
          selected: allSelected,
          onSelected: (_) => onChanged(<String>{}),
        ),
        for (final kind in availableKinds)
          FilterChip(
            label: Text('${prettySceneKind(kind)} ${kindCounts[kind] ?? 0}'),
            selected: allSelected || selectedKinds.contains(kind),
            onSelected: (selected) {
              final next =
                  allSelected ? availableKinds.toSet() : selectedKinds.toSet();
              if (selected) {
                next.add(kind);
              } else {
                next.remove(kind);
              }
              onChanged(
                  next.length == availableKinds.length ? <String>{} : next);
            },
          ),
      ],
    );
  }
}

class _BrowserEmptyMessage extends StatelessWidget {
  const _BrowserEmptyMessage({
    required this.icon,
    required this.title,
    required this.message,
  });

  final IconData icon;
  final String title;
  final String message;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(icon,
                  size: 32, color: Theme.of(context).colorScheme.outline),
              const SizedBox(height: 8),
              Text(title, style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 4),
              Text(message, textAlign: TextAlign.center),
            ],
          ),
        ),
      );
}
