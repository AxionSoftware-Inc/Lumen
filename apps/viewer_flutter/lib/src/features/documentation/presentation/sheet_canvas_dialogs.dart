part of 'sheet_canvas.dart';

Future<void> _showAddViewModal({
  required BuildContext context,
  required ProjectSheet sheet,
  required RenderScene scene,
  required SheetWorkspaceController controller,
  required SheetViewDropCallback onPlaceView,
}) async {
  final available = _buildAvailableViews(scene);
  final placedIds = sheet.placements.map((p) => p.view.id).toSet();
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (sheetContext) {
      final theme = Theme.of(sheetContext);
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Icon(Icons.add_to_photos_outlined, color: theme.colorScheme.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Varaqqa View joylashtirish',
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.of(sheetContext).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              const Text(
                'Quyidagi ko\'rinishlardan birini tanlang. U avtomatik varaqdagi bo\'sh o\'ringa joylashtiriladi.',
                style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
              ),
              const SizedBox(height: 12),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: available.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final view = available[index];
                    final isPlaced = placedIds.contains(view.id);
                    final icon = switch (view.kind) {
                      SheetViewKind.threeD => Icons.view_in_ar_outlined,
                      SheetViewKind.floorPlan => Icons.grid_4x4_outlined,
                      SheetViewKind.elevation => Icons.stacked_line_chart_outlined,
                      SheetViewKind.section => Icons.view_column_outlined,
                      SheetViewKind.schedule => Icons.table_chart_outlined,
                    };
                    return ListTile(
                      leading: Icon(icon, color: isPlaced ? Colors.grey : theme.colorScheme.primary),
                      title: Text(view.label, style: TextStyle(fontWeight: isPlaced ? FontWeight.normal : FontWeight.w600)),
                      subtitle: Text(
                        switch (view.kind) {
                          SheetViewKind.threeD => '3D Aksonometriya / Izometriya',
                          SheetViewKind.floorPlan => 'Qavat rejasi (Top-down plan)',
                          SheetViewKind.elevation => 'Fasad ko\'rinishi',
                          SheetViewKind.section => 'Arxitekturaviy qirqim',
                          SheetViewKind.schedule => 'BIM Vedomost va spetsifikatsiya jadvali',
                        },
                        style: const TextStyle(fontSize: 11),
                      ),
                      trailing: isPlaced
                          ? const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Icon(Icons.check_circle, size: 16, color: Color(0xFF10B981)),
                                SizedBox(width: 4),
                                Text('Joylashtirilgan', style: TextStyle(fontSize: 11, color: Color(0xFF10B981))),
                              ],
                            )
                          : FilledButton.tonal(
                              onPressed: () {
                                Navigator.of(sheetContext).pop();
                                final slot = controller.calculateOptimalPlacementSlot();
                                unawaited(onPlaceView(view, slot.$1, slot.$2));
                              },
                              child: const Text('Qo\'shish'),
                            ),
                      onTap: isPlaced
                          ? null
                          : () {
                              Navigator.of(sheetContext).pop();
                              final slot = controller.calculateOptimalPlacementSlot();
                              unawaited(onPlaceView(view, slot.$1, slot.$2));
                            },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

Future<void> _showEditSheetDialog({
  required BuildContext context,
  required ProjectSheet sheet,
  required SheetWorkspaceController controller,
}) async {
  final titleController = TextEditingController(text: sheet.title);
  final numberController = TextEditingController(text: sheet.number);
  final updated = await showDialog<bool>(
    context: context,
    builder: (dialogContext) {
      return AlertDialog(
        title: const Row(
          children: <Widget>[
            Icon(Icons.description_outlined),
            SizedBox(width: 8),
            Text('Varaq ma\'lumotlari'),
          ],
        ),
        content: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              TextField(
                controller: titleController,
                decoration: const InputDecoration(
                  labelText: 'Varaq nomi (Title)',
                  border: OutlineInputBorder(),
                ),
                autofocus: true,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: numberController,
                decoration: const InputDecoration(
                  labelText: 'Varaq raqami (Number)',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Bekor qilish'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Saqlash'),
          ),
        ],
      );
    },
  );
  if (updated == true) {
    controller.updateSheetMetadata(
      sheet.id,
      title: titleController.text.trim(),
      number: numberController.text.trim(),
    );
  }
}

