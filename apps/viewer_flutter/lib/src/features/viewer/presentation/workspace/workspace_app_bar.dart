import 'package:flutter/material.dart';

import '../../../../core/presentation/design_system/arvela_brand.dart';
import '../../../../plugins/bim_material_manager/bim_material_manager_plugin.dart';
import '../viewport/render_scene_viewport_types.dart';

/// Compact project chrome for the professional Arvela BIM workspace.
class WorkspaceAppBar extends StatelessWidget implements PreferredSizeWidget {
  const WorkspaceAppBar({
    super.key,
    required this.statusMessage,
    required this.busy,
    required this.engineBacked,
    required this.hasScene,
    required this.hasSelection,
    required this.browserVisible,
    required this.inspectorVisible,
    required this.onSave,
    required this.canUndo,
    required this.canRedo,
    required this.onUndo,
    required this.onRedo,
    this.onRotate,
    this.onDeleteSelection,
    this.onDocumentation,
    this.onToggleRender,
    this.isRenderActive = false,
    this.is3D = true,
    this.onImport,
    required this.onImportIfc,
    required this.onLoadFamily,
    required this.onExportIfc,
    this.onProjectUnits,
    required this.onReload,
    required this.onClearSelection,
    required this.onToggleBrowser,
    required this.onToggleInspector,
    this.onOpenMaterials,
    this.activeSectionName,
    this.onExitSection,
    this.onReturnToStart,
    this.onSettings,
  });

  final String? statusMessage;
  final bool busy;
  final bool engineBacked;
  final bool hasScene;
  final bool hasSelection;
  final bool browserVisible;
  final bool inspectorVisible;
  final VoidCallback onSave;
  final bool canUndo;
  final bool canRedo;
  final VoidCallback onUndo;
  final VoidCallback onRedo;
  final VoidCallback? onRotate;
  final VoidCallback? onDeleteSelection;
  final VoidCallback? onDocumentation;
  final VoidCallback? onToggleRender;

  final bool isRenderActive;
  final bool is3D;
  final Future<void> Function()? onImport;
  final Future<void> Function() onImportIfc;
  final Future<void> Function() onLoadFamily;
  final Future<void> Function() onExportIfc;
  final Future<void> Function()? onProjectUnits;
  final VoidCallback onReload;
  final VoidCallback onClearSelection;
  final VoidCallback onToggleBrowser;
  final VoidCallback onToggleInspector;
  final VoidCallback? onOpenMaterials;
  final String? activeSectionName;
  final VoidCallback? onExitSection;
  final Future<void> Function()? onReturnToStart;
  final VoidCallback? onSettings;

  @override
  Size get preferredSize => const Size.fromHeight(64);

  @override
  @override
  Widget build(BuildContext context) {
    final subtitle = statusMessage?.trim();
    return LayoutBuilder(
      builder: (context, constraints) {
        final isCompact = constraints.maxWidth < 840;

        return AppBar(
          toolbarHeight: preferredSize.height,
          titleSpacing: 16,
          title: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              if (onReturnToStart == null)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [Color(0xFF2563EB), Color(0xFF1E3A8A)],
                        ),
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: const Center(
                        child: Icon(
                          Icons.view_in_ar_rounded,
                          color: Colors.white,
                          size: 14,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    const Text(ArvelaBrand.name),
                  ],
                )
              else
                InkWell(
                  onTap: busy ? null : () => onReturnToStart?.call(),
                  borderRadius: BorderRadius.circular(8),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 22,
                          height: 22,
                          decoration: BoxDecoration(
                            gradient: const LinearGradient(
                              colors: [Color(0xFF2563EB), Color(0xFF1E3A8A)],
                            ),
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: const Center(
                            child: Icon(
                              Icons.view_in_ar_rounded,
                              color: Colors.white,
                              size: 14,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        const Text(ArvelaBrand.name),
                      ],
                    ),
                  ),
                ),
              if (subtitle != null && subtitle.isNotEmpty)
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall,
                ),
            ],
          ),
          actions: <Widget>[
            if (activeSectionName != null && onExitSection != null)
              IconButton(
                tooltip: 'Return to model from $activeSectionName',
                onPressed: busy ? null : onExitSection,
                icon: const Icon(Icons.close_fullscreen_outlined),
              ),
            IconButton(
              tooltip: 'Undo',
              onPressed: !busy && engineBacked && canUndo ? onUndo : null,
              icon: const Icon(Icons.undo),
            ),
            IconButton(
              tooltip: 'Redo',
              onPressed: !busy && engineBacked && canRedo ? onRedo : null,
              icon: const Icon(Icons.redo),
            ),
            if (hasSelection && onRotate != null)
              IconButton(
                tooltip: 'Aylantirish 90° (Space / R)',
                onPressed: busy || !engineBacked ? null : onRotate,
                icon: const Icon(Icons.rotate_90_degrees_cw_outlined),
              ),
            if (hasSelection && onDeleteSelection != null)
              IconButton(
                tooltip: 'O‘chirish (Delete)',
                onPressed: busy || !engineBacked ? null : onDeleteSelection,
                icon: const Icon(Icons.delete_outline),
              ),

            // Desktop / Wide layout items
            if (!isCompact) ...<Widget>[
              if (onToggleRender != null)
                IconButton(
                  tooltip: isRenderActive ? 'Render (Faol)' : 'Render',
                  onPressed: busy || !hasScene ? null : onToggleRender,
                  icon: Icon(
                    isRenderActive
                        ? Icons.auto_awesome
                        : Icons.auto_awesome_outlined,
                    color: isRenderActive
                        ? Theme.of(context).colorScheme.primary
                        : null,
                  ),
                ),
              IconButton(
                tooltip: 'Family library',
                onPressed:
                    busy || !engineBacked || !hasScene ? null : onLoadFamily,
                icon: const Icon(Icons.widgets_outlined),
              ),
              IconButton(
                tooltip: 'Materiallar tizimi va kutubxonasi',
                onPressed: busy || !engineBacked || !hasScene
                    ? null
                    : (onOpenMaterials ??
                        () => BimMaterialManagerDialog.show(context)),
                icon: const Icon(Icons.texture_outlined),
              ),
              IconButton(
                tooltip: 'Import (3D, DWG, Image)',
                onPressed: busy || !engineBacked
                    ? null
                    : () => (onImport ?? onImportIfc)(),
                icon: const Icon(Icons.file_download_outlined),
              ),
            ],

            // Export and Save are ALWAYS directly visible and persistent on any screen size
            IconButton(
              tooltip: 'Loyiha eksporti (IFC, OBJ, DXF, PDF, JSON)',
              onPressed:
                  busy || !engineBacked || !hasScene ? null : onExportIfc,
              icon: const Icon(Icons.ios_share_outlined),
            ),
            IconButton(
              tooltip: 'Save project (Ctrl+S)',
              onPressed: busy || !engineBacked ? null : onSave,
              icon: const Icon(Icons.save_outlined),
            ),

            // Compact overflow popup menu for remaining tools
            if (isCompact)
              PopupMenuButton<String>(
                tooltip: 'Qo‘shimcha vositalar',
                icon: const Icon(Icons.more_vert),
                onSelected: (value) {
                  switch (value) {
                    case 'render':
                      onToggleRender?.call();
                    case 'family':
                      onLoadFamily();
                    case 'materials':
                      if (onOpenMaterials != null) {
                        onOpenMaterials!();
                      } else {
                        BimMaterialManagerDialog.show(context);
                      }
                    case 'import':
                      (onImport ?? onImportIfc)();
                    case 'settings':
                      onSettings?.call();
                  }
                },
                itemBuilder: (context) => <PopupMenuEntry<String>>[
                  if (onToggleRender != null)
                    PopupMenuItem(
                      value: 'render',
                      child: ListTile(
                        leading: Icon(
                          isRenderActive
                              ? Icons.auto_awesome
                              : Icons.auto_awesome_outlined,
                        ),
                        title: Text(isRenderActive ? 'Render (Faol)' : 'Render'),
                        contentPadding: EdgeInsets.zero,
                      ),
                    ),
                  const PopupMenuItem(
                    value: 'family',
                    child: ListTile(
                      leading: Icon(Icons.widgets_outlined),
                      title: Text('Family library'),
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                  const PopupMenuItem(
                    value: 'materials',
                    child: ListTile(
                      leading: Icon(Icons.texture_outlined),
                      title: Text('Materiallar tizimi'),
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                  const PopupMenuItem(
                    value: 'import',
                    child: ListTile(
                      leading: Icon(Icons.file_download_outlined),
                      title: Text('Import (3D, DWG, Image)'),
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                  if (onSettings != null) ...<PopupMenuEntry<String>>[
                    const PopupMenuDivider(),
                    const PopupMenuItem(
                      value: 'settings',
                      child: ListTile(
                        leading: Icon(Icons.settings_outlined),
                        title: Text('Sozlamalar'),
                        contentPadding: EdgeInsets.zero,
                      ),
                    ),
                  ],
                ],
              )
            else if (onSettings != null)
              IconButton(
                tooltip: 'Settings (Sozlamalar)',
                onPressed: busy ? null : onSettings,
                icon: const Icon(Icons.settings_outlined),
              ),

            const SizedBox(width: 8),
          ],
        );
      },
    );
  }

}

enum WorkspaceTemplate {
  default3,
  tower9,
  campus6x9,
  town9,
  megatown100x9,
  megacity100x90,
  modern3,
  glassTower9,
  glassCampus6x9,
  professionalHouse,
  structuralFrame,
  structuralPlusWalls,
}

