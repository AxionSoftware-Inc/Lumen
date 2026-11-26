import 'package:flutter/material.dart';

import '../../../../core/application/render_scene/render_scene_models.dart';
import '../inspector/inspector_info_widgets.dart';
import 'workspace_chrome.dart';

/// Right-hand workspace side panel hosting the Project Browser and Inspector
/// tabs with swipe-to-switch support.
class WorkspaceSidePanelHost extends StatelessWidget {
  const WorkspaceSidePanelHost({
    super.key,
    required this.activeTab,
    required this.onTabChanged,
    required this.projectBrowserBuilder,
    required this.inspectorBuilder,
  });

  final WorkspaceSidePanelTab activeTab;
  final ValueChanged<WorkspaceSidePanelTab> onTabChanged;
  final WidgetBuilder projectBrowserBuilder;
  final WidgetBuilder inspectorBuilder;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      width: 340,
      child: Container(
        decoration: BoxDecoration(
          color: theme.colorScheme.surface,
          border: Border(
            left: BorderSide(color: theme.colorScheme.outlineVariant),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            WorkspaceSidePanelTabs(
              activeTab: activeTab,
              onChanged: onTabChanged,
            ),
            const Divider(height: 1),
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onHorizontalDragEnd: (details) {
                  final velocity = details.primaryVelocity ?? 0.0;
                  if (velocity.abs() < 180) return;
                  final next = velocity < 0
                      ? WorkspaceSidePanelTab.inspector
                      : WorkspaceSidePanelTab.projectBrowser;
                  if (next != activeTab) onTabChanged(next);
                },
                child: switch (activeTab) {
                  WorkspaceSidePanelTab.projectBrowser =>
                    projectBrowserBuilder(context),
                  WorkspaceSidePanelTab.inspector =>
                    inspectorBuilder(context),
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Inspector list host displaying either the active authoring draft card or
/// the context-sensitive property editor / viewport settings card.
class WorkspaceInspectorScrollHost extends StatelessWidget {
  const WorkspaceInspectorScrollHost({
    super.key,
    required this.scene,
    required this.children,
  });

  final RenderScene? scene;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    if (scene == null) {
      return const EmptyPanelMessage(
        icon: Icons.info_outline,
        title: 'No scene',
        message: 'Load a scene to inspect diagnostics.',
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 12),
      children: children,
    );
  }
}
