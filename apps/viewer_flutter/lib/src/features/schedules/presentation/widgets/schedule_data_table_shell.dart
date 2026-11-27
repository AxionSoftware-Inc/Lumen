import 'package:flutter/material.dart';

/// Shared shell for filterable schedule tables with include/exclude actions,
/// dual-axis scrollable [DataTable], and a live bottom subtotal bar.
class ScheduleDataTableShell extends StatelessWidget {
  const ScheduleDataTableShell({
    super.key,
    required this.headerText,
    required this.columns,
    required this.rows,
    required this.footer,
    required this.onIncludeAll,
    required this.onExcludeAll,
  });

  final String headerText;
  final List<DataColumn> columns;
  final List<DataRow> rows;
  final Widget footer;
  final VoidCallback onIncludeAll;
  final VoidCallback onExcludeAll;

  static TextStyle? excludedTextStyle(BuildContext context, bool isExcluded) {
    if (!isExcluded) return null;
    return TextStyle(
      color: Theme.of(context).colorScheme.outline,
      decoration: TextDecoration.lineThrough,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  headerText,
                  style: Theme.of(context).textTheme.bodySmall,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              TextButton.icon(
                icon: const Icon(Icons.check_box_outlined, size: 16),
                label: const Text('Barchasini kiritish'),
                onPressed: onIncludeAll,
              ),
              TextButton.icon(
                icon: const Icon(Icons.check_box_outline_blank, size: 16),
                label: const Text('Barchasini chiqarish'),
                onPressed: onExcludeAll,
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.vertical,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                columns: columns,
                rows: rows,
              ),
            ),
          ),
        ),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            border: Border(
              top: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
            ),
          ),
          child: footer,
        ),
      ],
    );
  }
}
