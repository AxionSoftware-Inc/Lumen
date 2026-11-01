// ignore_for_file: unused_element, unused_element_parameter

part of 'viewer_app.dart';

class _DiagnosticsCard extends StatelessWidget {
  const _DiagnosticsCard({
    required this.scene,
  });

  final RenderScene scene;

  @override
  Widget build(BuildContext context) {
    final diagnostics = scene.diagnostics;

    return _InfoCard(
      title: 'Diagnostics',
      icon: Icons.bug_report_outlined,
      children: <Widget>[
        _InfoRow(label: 'Source', value: diagnostics.source),
        _InfoRow(
            label: 'Visible', value: diagnostics.visibleObjectCount.toString()),
        _InfoRow(
          label: 'Selectable',
          value: diagnostics.selectableObjectCount.toString(),
        ),
        _InfoRow(
          label: 'Missing geometry',
          value: diagnostics.missingGeometryCount.toString(),
        ),
        _InfoRow(
          label: 'Invalid bounds',
          value: diagnostics.invalidBoundsCount.toString(),
        ),
        _InfoRow(label: 'Levels', value: diagnostics.levelCount.toString()),
        const SizedBox(height: 8),
        Text(
          'Kinds',
          style: Theme.of(context).textTheme.labelLarge,
        ),
        const SizedBox(height: 6),
        for (final entry in diagnostics.kindCounts.entries)
          _InfoRow(
            label: prettySceneKind(entry.key),
            value: entry.value.toString(),
          ),
        if (diagnostics.warnings.isNotEmpty) ...<Widget>[
          const SizedBox(height: 12),
          Text(
            'Warnings',
            style: Theme.of(context).textTheme.labelLarge,
          ),
          const SizedBox(height: 6),
          for (final warning in diagnostics.warnings)
            _BulletText(text: warning),
        ],
        if (diagnostics.errors.isNotEmpty) ...<Widget>[
          const SizedBox(height: 12),
          Text(
            'Errors',
            style: Theme.of(context)
                .textTheme
                .labelLarge
                ?.copyWith(color: const Color(0xFF991B1B)),
          ),
          const SizedBox(height: 6),
          for (final error in diagnostics.errors)
            _BulletText(text: error, color: const Color(0xFF991B1B)),
        ],
      ],
    );
  }
}

class _InfoCard extends StatelessWidget {
  const _InfoCard({
    required this.title,
    required this.icon,
    required this.children,
  });

  final String title;
  final IconData icon;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.52),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(icon, size: 18, color: theme.colorScheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    style: theme.textTheme.titleSmall,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            ...children,
          ],
        ),
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({
    required this.label,
    required this.value,
    this.trailing,
  });

  final String label;
  final String value;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Flexible(
            child: Text(
              value,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.right,
              style: theme.textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

class _BulletText extends StatelessWidget {
  const _BulletText({
    required this.text,
    this.color,
  });

  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text('• ', style: TextStyle(color: color)),
          Expanded(
            child: Text(
              text,
              style: TextStyle(color: color),
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyPanelMessage extends StatelessWidget {
  const _EmptyPanelMessage({
    required this.icon,
    required this.title,
    required this.message,
  });

  final IconData icon;
  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(icon, size: 38, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(height: 12),
            Text(title, style: theme.textTheme.titleMedium),
            const SizedBox(height: 6),
            Text(
              message,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Context-sensitive Inspector section displaying properties of the currently
/// active workspace view when no individual element is selected.
class _ActiveViewPropertiesCard extends StatelessWidget {
  const _ActiveViewPropertiesCard({
    required this.viewTab,
    required this.scene,
    required this.is3D,
    required this.hasSectionBox,
    this.onToggleSectionBox,
    this.onFocusModel,
    this.onToggleRender,
    this.onCreateCamera,
    this.isRenderActive = false,
  });

  final OpenedViewTab? viewTab;
  final RenderScene scene;
  final bool is3D;
  final bool hasSectionBox;
  final VoidCallback? onToggleSectionBox;
  final VoidCallback? onFocusModel;
  final VoidCallback? onToggleRender;
  final VoidCallback? onCreateCamera;
  final bool isRenderActive;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tab = viewTab;
    final isCamera = tab?.isCameraView ?? false;
    final viewLabel = tab?.label ?? (is3D ? '3D View' : 'Ko‘rinish');
    final level = tab?.levelId == null ? null : scene.levelById(tab!.levelId);

    final viewTypeLabel = switch (tab?.kind) {
      OpenedViewKind.threeD => isCamera ? 'Kamera (Perspektiva)' : '3D Izometriya / Aksonometriya',
      OpenedViewKind.floorPlan => 'Reja (Floor Plan)',
      OpenedViewKind.elevation => 'Fasad (Elevation)',
      OpenedViewKind.section => 'Kesim (Section)',
      OpenedViewKind.sheet => 'Chizma varag‘i (Sheet)',
      OpenedViewKind.schedule => 'Jadval / Spetsifikatsiya',
      null => is3D ? '3D View' : 'Standart ko‘rinish',
    };

    final viewIcon = switch (tab?.kind) {
      OpenedViewKind.threeD => isCamera ? Icons.videocam_outlined : Icons.view_in_ar_outlined,
      OpenedViewKind.floorPlan => Icons.grid_4x4_outlined,
      OpenedViewKind.elevation => Icons.straighten,
      OpenedViewKind.section => Icons.content_cut_outlined,
      OpenedViewKind.sheet => Icons.insert_drive_file_outlined,
      OpenedViewKind.schedule => Icons.table_chart_outlined,
      null => Icons.view_in_ar_outlined,
    };

    return _InfoCard(
      title: 'Ko‘rinish parametrlari',
      icon: viewIcon,
      children: <Widget>[
        _InfoRow(label: 'Nomi', value: viewLabel),
        _InfoRow(label: 'Turi', value: viewTypeLabel),
        if (level != null)
          _InfoRow(
            label: 'Bog‘langan qavat',
            value: '${level.name} (${level.elevationMeters.toStringAsFixed(2)} m)',
          ),
        if (is3D) ...<Widget>[
          _InfoRow(
            label: '3D Section Box',
            value: hasSectionBox ? 'Faol (qirqim yoqilgan)' : 'O‘chiq',
          ),
          _InfoRow(
            label: 'Render holati',
            value: isRenderActive ? 'Faol' : 'Standart',
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              if (onCreateCamera != null && !isCamera)
                FilledButton.tonalIcon(
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  ),
                  onPressed: onCreateCamera,
                  icon: const Icon(Icons.add_a_photo_outlined, size: 16),
                  label: const Text('+ Kamera qo‘yish',
                      style: TextStyle(fontSize: 11.5)),
                ),
              if (onToggleSectionBox != null)
                FilledButton.tonalIcon(
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  ),
                  onPressed: onToggleSectionBox,
                  icon: Icon(
                    hasSectionBox ? Icons.crop_free : Icons.crop_free_outlined,
                    size: 16,
                  ),
                  label: Text(
                    hasSectionBox ? 'Section Box: Faol' : 'Section Box qo‘shish',
                    style: const TextStyle(fontSize: 11.5),
                  ),
                ),
              if (onFocusModel != null)
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  ),
                  onPressed: onFocusModel,
                  icon: const Icon(Icons.fit_screen, size: 16),
                  label: const Text('Modelni sig‘dirish (Fit)', style: TextStyle(fontSize: 11.5)),
                ),
              if (onToggleRender != null)
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  ),
                  onPressed: onToggleRender,
                  icon: Icon(
                    isRenderActive ? Icons.auto_awesome : Icons.auto_awesome_outlined,
                    size: 16,
                  ),
                  label: Text(
                    isRenderActive ? 'Render sozlamalari' : 'Render',
                    style: const TextStyle(fontSize: 11.5),
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

IconData _kindIcon(String kind) {
  switch (kind) {
    case 'wall':
      return Icons.linear_scale;
    case 'door':
      return Icons.door_front_door_outlined;
    case 'window':
      return Icons.window_outlined;
    case 'room':
      return Icons.meeting_room_outlined;
    case 'slab':
    case 'floor':
      return Icons.layers_outlined;
    case 'ceiling':
      return Icons.flip_to_front_outlined;
    case 'roof':
      return Icons.roofing_outlined;
    case 'column':
      return Icons.view_column_outlined;
    case 'beam':
      return Icons.horizontal_rule;
    case 'stair':
      return Icons.stairs_outlined;
    default:
      return Icons.category_outlined;
  }
}

Color _kindUiColor(String kind) {
  switch (kind) {
    case 'wall':
      return const Color(0xFF1F5D4E);
    case 'door':
      return const Color(0xFFC2410C);
    case 'window':
      return const Color(0xFF0284C7);
    case 'room':
      return const Color(0xFF7C3AED);
    case 'slab':
    case 'floor':
      return const Color(0xFF475569);
    case 'ceiling':
      return const Color(0xFF64748B);
    case 'roof':
      return const Color(0xFFB91C1C);
    case 'column':
      return const Color(0xFF374151);
    case 'beam':
      return const Color(0xFF92400E);
    case 'stair':
      return const Color(0xFF4338CA);
    default:
      return const Color(0xFF6B7280);
  }
}
