import 'package:flutter/material.dart';

/// Clean, minimalistic dual-axis scrollable DataTable shell for BIM schedules.
class ScheduleDataTableShell extends StatelessWidget {
  const ScheduleDataTableShell({
    super.key,
    required this.columns,
    required this.rows,
    this.sortColumnIndex,
    this.sortAscending = true,
  });

  final List<DataColumn> columns;
  final List<DataRow> rows;
  final int? sortColumnIndex;
  final bool sortAscending;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          scrollDirection: Axis.vertical,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: ConstrainedBox(
              constraints: BoxConstraints(minWidth: constraints.maxWidth),
              child: DataTable(
                headingRowColor: WidgetStatePropertyAll(
                  theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.6),
                ),
                headingTextStyle: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: theme.colorScheme.onSurface,
                ),
                dataRowMinHeight: 40,
                dataRowMaxHeight: 48,
                horizontalMargin: 16,
                columnSpacing: 24,
                sortColumnIndex: sortColumnIndex,
                sortAscending: sortAscending,
                columns: columns,
                rows: rows,
              ),
            ),
          ),
        );
      },
    );
  }
}
