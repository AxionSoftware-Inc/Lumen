import 'package:flutter/material.dart';

import '../../application/render_scene_estimator.dart';

/// Quantity takeoff and cost breakdown table.
class QuantityScheduleTable extends StatelessWidget {
  const QuantityScheduleTable({
    super.key,
    required this.summary,
    required this.catalog,
    required this.onOpenCatalogSettings,
  });

  final RenderSceneEstimateSummary summary;
  final RenderSceneEstimateCatalog catalog;
  final VoidCallback onOpenCatalogSettings;

  @override
  Widget build(BuildContext context) {
    final rows = <({
      String label,
      String quantity,
      String unit,
      String unitCost,
      String totalCost,
    })>[
      (
        label: 'Xonalar (Rooms count)',
        quantity: summary.roomCount.toString(),
        unit: 'ta',
        unitCost: '—',
        totalCost: '—',
      ),
      (
        label: 'Xonalar umumiy maydoni (Room area)',
        quantity: summary.totalRoomArea.toStringAsFixed(2),
        unit: 'm²',
        unitCost: '—',
        totalCost: '—',
      ),
      (
        label: 'Devorlar soni (Walls count)',
        quantity: summary.wallCount.toString(),
        unit: 'ta',
        unitCost: '—',
        totalCost: '—',
      ),
      (
        label: 'Devorlar toza hajmi (Net wall volume)',
        quantity: summary.wallNetVolume.toStringAsFixed(2),
        unit: 'm³',
        unitCost: '—',
        totalCost: '—',
      ),
      (
        label: 'G\'isht terish (Brick masonry)',
        quantity: summary.brickCount.toString(),
        unit: 'dona',
        unitCost: '\$${catalog.brickUnitCost.toStringAsFixed(2)}',
        totalCost:
            '\$${(summary.brickCount * catalog.brickUnitCost).toStringAsFixed(2)}',
      ),
      (
        label: 'Beton poydevor / orayopma (Concrete)',
        quantity: summary.floorConcreteVolume.toStringAsFixed(2),
        unit: 'm³',
        unitCost: '\$${catalog.concreteCostPerCubicMeter.toStringAsFixed(2)}',
        totalCost:
            '\$${(summary.floorConcreteVolume * catalog.concreteCostPerCubicMeter).toStringAsFixed(2)}',
      ),
      (
        label: 'Pol qoplamasi (Floor finish)',
        quantity: summary.floorArea.toStringAsFixed(2),
        unit: 'm²',
        unitCost:
            '\$${catalog.floorFinishCostPerSquareMeter.toStringAsFixed(2)}',
        totalCost:
            '\$${(summary.floorArea * catalog.floorFinishCostPerSquareMeter).toStringAsFixed(2)}',
      ),
      (
        label: 'Shift pardozlash (Ceiling finish)',
        quantity: summary.ceilingArea.toStringAsFixed(2),
        unit: 'm²',
        unitCost: '\$${catalog.ceilingCostPerSquareMeter.toStringAsFixed(2)}',
        totalCost:
            '\$${(summary.ceilingArea * catalog.ceilingCostPerSquareMeter).toStringAsFixed(2)}',
      ),
      (
        label: 'Eshiklar (Doors)',
        quantity: summary.doorCount.toString(),
        unit: 'dona',
        unitCost: '\$${catalog.doorUnitCost.toStringAsFixed(2)}',
        totalCost:
            '\$${(summary.doorCount * catalog.doorUnitCost).toStringAsFixed(2)}',
      ),
      (
        label: 'Oynalar (Windows)',
        quantity: summary.windowCount.toString(),
        unit: 'dona',
        unitCost: '\$${catalog.windowUnitCost.toStringAsFixed(2)}',
        totalCost:
            '\$${(summary.windowCount * catalog.windowUnitCost).toStringAsFixed(2)}',
      ),
      (
        label: 'O\'yiqlar maydoni (Opening area)',
        quantity: summary.openingArea.toStringAsFixed(2),
        unit: 'm²',
        unitCost: '—',
        totalCost: '—',
      ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  'Jonli smeta va materiallar hajmi · Istisno qilingan maydonlar hisobga kirmaydi',
                  style: Theme.of(context).textTheme.bodySmall,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              TextButton.icon(
                icon: const Icon(Icons.settings_outlined, size: 16),
                label: const Text('Birlik narxlarini sozlash'),
                onPressed: onOpenCatalogSettings,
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
                columns: const <DataColumn>[
                  DataColumn(label: Text('Kategoriya (Material/Element)')),
                  DataColumn(label: Text('Hisoblangan miqdor')),
                  DataColumn(label: Text('Birlik')),
                  DataColumn(label: Text('Birlik narxi')),
                  DataColumn(label: Text('Jami narxi')),
                ],
                rows: <DataRow>[
                  for (final r in rows)
                    DataRow(cells: <DataCell>[
                      DataCell(
                        Text(
                          r.label,
                          style: const TextStyle(fontWeight: FontWeight.w500),
                        ),
                      ),
                      DataCell(Text(r.quantity)),
                      DataCell(Text(r.unit)),
                      DataCell(Text(r.unitCost)),
                      DataCell(
                        Text(
                          r.totalCost,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                    ]),
                ],
              ),
            ),
          ),
        ),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.primaryContainer,
            border: Border(
              top: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              Text(
                'UMUMIY TAXMINIY SMETA BAHOSI:',
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: Theme.of(context).colorScheme.onPrimaryContainer,
                    ),
              ),
              Text(
                '\$${summary.totalCost.toStringAsFixed(2)}',
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: Theme.of(context).colorScheme.onPrimaryContainer,
                    ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
