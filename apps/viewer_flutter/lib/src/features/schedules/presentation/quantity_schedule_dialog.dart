import 'package:flutter/material.dart';

import '../../../core/application/render_scene/render_scene_models.dart';
import '../application/schedule_csv_export_service.dart';
import '../application/schedule_table_data.dart';
import '../domain/project_schedule_kind.dart';
import 'widgets/schedule_data_table_shell.dart';

export '../domain/project_schedule_kind.dart';
export 'widgets/opening_schedule_tables.dart';
export 'widgets/quantity_schedule_modal.dart';
export 'widgets/quantity_schedule_table.dart';
export 'widgets/room_schedule_table.dart';
export 'widgets/wall_schedule_table.dart';

/// Clean interactive workspace for BIM Schedules and Quantity Takeoff.
/// The active table and its CSV export share the same filtered rows.
class QuantityScheduleWorkspace extends StatefulWidget {
  const QuantityScheduleWorkspace({
    super.key,
    required this.scene,
    required this.kind,
    this.csvExportService,
    this.selectedElementIds = const <int>{},
  });

  final RenderScene scene;
  final ProjectScheduleKind kind;
  final ScheduleCsvExportService? csvExportService;
  final Set<int> selectedElementIds;

  @override
  State<QuantityScheduleWorkspace> createState() =>
      _QuantityScheduleWorkspaceState();
}

class _QuantityScheduleWorkspaceState extends State<QuantityScheduleWorkspace> {
  late ProjectScheduleKind _kind = widget.kind;
  int? _levelId;
  bool _selectedOnly = false;
  Set<int>? _columns;
  int? _sortColumn;
  bool _ascending = true;

  @override
  void didUpdateWidget(covariant QuantityScheduleWorkspace oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.kind != widget.kind) {
      _kind = widget.kind;
      _columns = null;
      _sortColumn = null;
    }
    if (widget.scene.levelById(_levelId) == null) _levelId = null;
    if (widget.selectedElementIds.isEmpty) _selectedOnly = false;
  }

  Future<void> _chooseColumns(List<String> headers) async {
    final selected = {...?_columns};
    if (_columns == null) {
      selected.addAll(List.generate(headers.length, (i) => i));
    }
    final result = await showDialog<Set<int>>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Ustunlar'),
          content: SizedBox(
            width: 360,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var i = 0; i < headers.length; i++)
                    CheckboxListTile(
                      title: Text(headers[i]),
                      value: selected.contains(i),
                      onChanged: (checked) => setDialogState(() {
                        if (checked == true) {
                          selected.add(i);
                        } else {
                          selected.remove(i);
                        }
                      }),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Bekor qilish')),
            FilledButton(
              onPressed: selected.isEmpty
                  ? null
                  : () => Navigator.pop(context, selected),
              child: const Text('Qo‘llash'),
            ),
          ],
        ),
      ),
    );
    if (mounted && result != null) setState(() => _columns = result);
  }

  Future<void> _export(ScheduleTableData table) async {
    try {
      final path =
          await widget.csvExportService!.exportTable(table, kind: _kind);
      if (mounted && path != null) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('CSV saqlandi')));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('CSV saqlanmadi')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = resolveScheduleTableData(
      widget.scene,
      _kind,
      filterLevelId: _levelId,
      includedElementIds: _selectedOnly ? widget.selectedElementIds : null,
    );
    final indices = [
      for (var i = 0; i < data.headers.length; i++)
        if (_columns?.contains(i) ?? true) i,
    ];
    final rows = [...data.rows];
    final sortColumn = _sortColumn;
    if (sortColumn != null) {
      final details = rows.where((row) => row.first != '∑').toList();
      details.sort((a, b) {
        final left = double.tryParse(a[sortColumn].split(' ').first);
        final right = double.tryParse(b[sortColumn].split(' ').first);
        final result = left != null && right != null
            ? left.compareTo(right)
            : a[sortColumn].compareTo(b[sortColumn]);
        return _ascending ? result : -result;
      });
      final totals = rows.where((row) => row.first == '∑').toList();
      rows
        ..clear()
        ..addAll(details)
        ..addAll(totals);
    }
    final table = ScheduleTableData(
      title: data.title,
      headers: [for (final i in indices) data.headers[i]],
      rows: [
        for (final row in rows) [for (final i in indices) row[i]]
      ],
    );

    return Material(
      color: Theme.of(context).colorScheme.surface,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                DropdownButton<ProjectScheduleKind>(
                  value: _kind,
                  items: [
                    for (final kind in ProjectScheduleKind.values)
                      DropdownMenuItem(value: kind, child: Text(kind.label)),
                  ],
                  onChanged: (kind) {
                    if (kind == null) return;
                    setState(() {
                      _kind = kind;
                      _columns = null;
                      _sortColumn = null;
                    });
                  },
                ),
                DropdownButton<int?>(
                  value: _levelId,
                  items: [
                    const DropdownMenuItem(
                        value: null, child: Text('Barcha qavatlar')),
                    for (final level in widget.scene.levels)
                      DropdownMenuItem(
                          value: level.levelId, child: Text(level.name)),
                  ],
                  onChanged: (id) => setState(() => _levelId = id),
                ),
                if (widget.selectedElementIds.isNotEmpty)
                  FilterChip(
                    label: const Text('Tanlanganlar'),
                    selected: _selectedOnly,
                    onSelected: (value) =>
                        setState(() => _selectedOnly = value),
                  ),
                OutlinedButton(
                  onPressed: () => _chooseColumns(data.headers),
                  child: const Text('Ustunlar'),
                ),
                if (widget.csvExportService != null)
                  OutlinedButton.icon(
                    onPressed: table.rows.isEmpty ? null : () => _export(table),
                    icon: const Icon(Icons.download_outlined),
                    label: const Text('CSV'),
                  ),
              ],
            ),
          ),
          Expanded(
            child: table.rows.isEmpty
                ? const Center(child: Text('Elementlar topilmadi'))
                : ScheduleDataTableShell(
                    columns: [
                      for (final i in indices)
                        DataColumn(
                          label: Text(data.headers[i]),
                          onSort: (_, __) => setState(() {
                            _ascending = _sortColumn != i || !_ascending;
                            _sortColumn = i;
                          }),
                        ),
                    ],
                    sortColumnIndex: indices.contains(_sortColumn)
                        ? indices.indexOf(_sortColumn!)
                        : null,
                    sortAscending: _ascending,
                    rows: [
                      for (final row in table.rows)
                        DataRow(cells: [
                          for (final value in row) DataCell(Text(value))
                        ]),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}
