import 'package:flutter/material.dart';

import '../../../../core/application/render_scene/render_scene_models.dart';

/// Displays an imported Revit [RenderSceneImportedSchedule] table with search.
class RevitScheduleTable extends StatefulWidget {
  const RevitScheduleTable({
    super.key,
    required this.schedule,
  });

  final RenderSceneImportedSchedule schedule;

  @override
  State<RevitScheduleTable> createState() => _RevitScheduleTableState();
}

class _RevitScheduleTableState extends State<RevitScheduleTable> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final headers = widget.schedule.headers;
    final queryLower = _query.trim().toLowerCase();
    final filteredRows = queryLower.isEmpty
        ? widget.schedule.rows
        : widget.schedule.rows
            .where(
              (row) => row.any((cell) => cell.toLowerCase().contains(queryLower)),
            )
            .toList(growable: false);

    final colCount = headers.isNotEmpty
        ? headers.length
        : (filteredRows.isNotEmpty ? filteredRows.first.length : 0);

    if (colCount == 0) {
      return Center(
        child: Text(
          '${widget.schedule.name} jadvalida ma\'lumot yo\'q.',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      widget.schedule.name,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      '${widget.schedule.category} • ${filteredRows.length} qator',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              SizedBox(
                width: 240,
                child: TextField(
                  decoration: const InputDecoration(
                    isDense: true,
                    prefixIcon: Icon(Icons.search, size: 18),
                    hintText: 'Qidirish...',
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (v) => setState(() => _query = v),
                ),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: Scrollbar(
            thumbVisibility: true,
            child: SingleChildScrollView(
              scrollDirection: Axis.vertical,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: DataTable(
                  headingRowHeight: 40,
                  dataRowMinHeight: 34,
                  dataRowMaxHeight: 48,
                  columns: <DataColumn>[
                    for (var c = 0; c < colCount; c++)
                      DataColumn(
                        label: Text(
                          c < headers.length && headers[c].isNotEmpty
                              ? headers[c]
                              : 'Col ${c + 1}',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                  ],
                  rows: <DataRow>[
                    for (final row in filteredRows)
                      DataRow(
                        cells: <DataCell>[
                          for (var c = 0; c < colCount; c++)
                            DataCell(
                              Text(c < row.length ? row[c] : ''),
                            ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
