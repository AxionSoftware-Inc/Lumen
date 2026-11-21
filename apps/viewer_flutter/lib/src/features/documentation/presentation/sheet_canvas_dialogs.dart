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
  final projectController = TextEditingController(text: sheet.projectName);
  final designerController = TextEditingController(text: sheet.designer);
  final checkerController = TextEditingController(text: sheet.checker);
  final revisionController = TextEditingController(text: sheet.revision);
  final notesController = TextEditingController(text: sheet.generalNotes);
  final dateController = TextEditingController(
    text: sheet.date.isEmpty
        ? '${DateTime.now().year}.${DateTime.now().month.toString().padLeft(2, '0')}'
        : sheet.date,
  );
  var selectedPaperSize = sheet.paperSize;
  var selectedOrientation = sheet.orientation;

  final updated = await showDialog<bool>(
    context: context,
    builder: (dialogContext) {
      return StatefulBuilder(
        builder: (context, setDialogState) {
          return AlertDialog(
            title: const Row(
              children: <Widget>[
                Icon(Icons.description_outlined),
                SizedBox(width: 8),
                Text('Varaq va Shtamp ma\'lumotlari'),
              ],
            ),
            content: SizedBox(
              width: 440,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Expanded(
                          flex: 2,
                          child: TextField(
                            controller: numberController,
                            decoration: const InputDecoration(
                              labelText: 'Varaq raqami',
                              hintText: 'A101',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 4,
                          child: TextField(
                            controller: titleController,
                            decoration: const InputDecoration(
                              labelText: 'Varaq nomi (Title)',
                              hintText: '1-Qavat arxitektura rejasi',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                            autofocus: true,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: DropdownButtonFormField<SheetPaperSize>(
                            value: selectedPaperSize,
                            decoration: const InputDecoration(
                              labelText: 'Format (O\'lcham)',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                            items: SheetPaperSize.values.map((size) {
                              return DropdownMenuItem(
                                value: size,
                                child: Text(size.label, style: const TextStyle(fontSize: 12)),
                              );
                            }).toList(),
                            onChanged: (val) {
                              if (val != null) {
                                setDialogState(() => selectedPaperSize = val);
                              }
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: DropdownButtonFormField<SheetOrientation>(
                            value: selectedOrientation,
                            decoration: const InputDecoration(
                              labelText: 'Orientatsiya',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                            items: SheetOrientation.values.map((orient) {
                              return DropdownMenuItem(
                                value: orient,
                                child: Text(orient.label, style: const TextStyle(fontSize: 12)),
                              );
                            }).toList(),
                            onChanged: (val) {
                              if (val != null) {
                                setDialogState(() => selectedOrientation = val);
                              }
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: projectController,
                      decoration: const InputDecoration(
                        labelText: 'Loyiha nomi (Project Name)',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: TextField(
                            controller: designerController,
                            decoration: const InputDecoration(
                              labelText: 'Chizdi (Arxitektor)',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: checkerController,
                            decoration: const InputDecoration(
                              labelText: 'Tekshirdi (Muhandis)',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: TextField(
                            controller: revisionController,
                            decoration: const InputDecoration(
                              labelText: 'Versiya / Bosqich',
                              hintText: '01',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: dateController,
                            decoration: const InputDecoration(
                              labelText: 'Sana',
                              hintText: '2026.04',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: notesController,
                      maxLines: 3,
                      decoration: const InputDecoration(
                        labelText: 'Umumiy qaydlar / Eslatmalar (General Notes)',
                        hintText: 'Chizmaga oid arxitekturaviy eslatmalar, standartlar va talablar...',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ],
                ),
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
    },
  );
  if (updated == true) {
    controller.updateSheetMetadata(
      sheet.id,
      title: titleController.text.trim(),
      number: numberController.text.trim(),
      projectName: projectController.text.trim(),
      designer: designerController.text.trim(),
      checker: checkerController.text.trim(),
      revision: revisionController.text.trim(),
      date: dateController.text.trim(),
      generalNotes: notesController.text.trim(),
    );
    controller.updatePaperFormat(
      sheet.id,
      paperSize: selectedPaperSize,
      orientation: selectedOrientation,
    );
  }
}

Future<void> _showDeleteSheetDialog({
  required BuildContext context,
  required ProjectSheet sheet,
  required SheetWorkspaceController controller,
  required VoidCallback onClose,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) {
      return AlertDialog(
        title: const Row(
          children: <Widget>[
            Icon(Icons.delete_outline, color: Color(0xFFDC2626)),
            SizedBox(width: 8),
            Text('Varaqni o\'chirish'),
          ],
        ),
        content: Text(
          'Haqiqatan ham "${sheet.number} - ${sheet.title}" varag\'ini o\'chirmoqchimisiz? Joylashtirilgan barcha viewlar ushbu varaqdan olib tashlanadi.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Bekor qilish'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFDC2626),
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('O\'chirish'),
          ),
        ],
      );
    },
  );

  if (confirmed == true) {
    controller.deleteSheet(sheet.id);
    if (controller.activeSheetId == null) {
      onClose();
    }
  }
}

Future<void> _showPaperFormatPicker({
  required BuildContext context,
  required ProjectSheet sheet,
  required SheetWorkspaceController controller,
}) async {
  await showModalBottomSheet<void>(
    context: context,
    builder: (modalContext) {
      final theme = Theme.of(modalContext);
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Icon(Icons.aspect_ratio_outlined, color: theme.colorScheme.primary),
                  const SizedBox(width: 8),
                  Text('Varaq formati va orientatsiyasi', style: theme.textTheme.titleMedium),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.of(modalContext).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              const Text('Qog\'oz o\'lchami:', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: SheetPaperSize.values.map((size) {
                  final isSelected = sheet.paperSize == size;
                  return ChoiceChip(
                    label: Text(size.label),
                    selected: isSelected,
                    onSelected: (selected) {
                      if (selected) {
                        controller.updatePaperFormat(sheet.id, paperSize: size);
                        Navigator.of(modalContext).pop();
                      }
                    },
                  );
                }).toList(),
              ),
              const SizedBox(height: 16),
              const Text('Orientatsiya:', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
              const SizedBox(height: 8),
              Row(
                children: SheetOrientation.values.map((orient) {
                  final isSelected = sheet.orientation == orient;
                  return Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          backgroundColor: isSelected
                              ? theme.colorScheme.primaryContainer
                              : null,
                          foregroundColor: isSelected
                              ? theme.colorScheme.onPrimaryContainer
                              : null,
                        ),
                        icon: Icon(
                          orient == SheetOrientation.landscape
                              ? Icons.stay_current_landscape
                              : Icons.stay_current_portrait,
                          size: 18,
                        ),
                        label: Text(orient.label),
                        onPressed: () {
                          controller.updatePaperFormat(sheet.id, orientation: orient);
                          Navigator.of(modalContext).pop();
                        },
                      ),
                    ),
                  );
                }).toList(),
              ),
            ],
          ),
        ),
      );
    },
  );
}

