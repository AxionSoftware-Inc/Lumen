import 'package:flutter/material.dart';

import '../../../schedules/application/render_scene_estimator.dart';
import 'inspector_info_widgets.dart';

/// Displays model quantity takeoff and live cost estimate with editable unit prices.
class EstimateSummaryCard extends StatelessWidget {
  const EstimateSummaryCard({
    super.key,
    required this.summary,
    required this.catalog,
    required this.onCatalogChanged,
  });

  final RenderSceneEstimateSummary summary;
  final RenderSceneEstimateCatalog catalog;
  final ValueChanged<RenderSceneEstimateCatalog> onCatalogChanged;

  String _money(double value) => '\$${value.toStringAsFixed(2)}';

  @override
  Widget build(BuildContext context) {
    final rows = <(String, String)>[
      ('Rooms', summary.roomCount.toString()),
      ('Room area', '${summary.totalRoomArea.toStringAsFixed(2)} m²'),
      ('Room perimeter', '${summary.totalRoomPerimeter.toStringAsFixed(2)} m'),
      ('Walls', summary.wallCount.toString()),
      ('Wall gross volume', '${summary.wallGrossVolume.toStringAsFixed(2)} m³'),
      ('Wall net volume', '${summary.wallNetVolume.toStringAsFixed(2)} m³'),
      ('Wall net area', '${summary.wallNetArea.toStringAsFixed(2)} m²'),
      ('Brick count', summary.brickCount.toString()),
      (
        'Floors',
        '${summary.floorCount} · ${summary.floorArea.toStringAsFixed(2)} m²',
      ),
      ('Concrete', '${summary.floorConcreteVolume.toStringAsFixed(2)} m³'),
      ('Floor finish', '${summary.floorArea.toStringAsFixed(2)} m²'),
      (
        'Ceilings',
        '${summary.ceilingCount} · ${summary.ceilingArea.toStringAsFixed(2)} m²',
      ),
      ('Doors / Windows', '${summary.doorCount} / ${summary.windowCount}'),
      ('Opening area', '${summary.openingArea.toStringAsFixed(2)} m²'),
    ];

    return InfoCard(
      title: 'Estimate',
      icon: Icons.request_quote_outlined,
      children: <Widget>[
        for (final row in rows) InfoRow(label: row.$1, value: row.$2),
        const SizedBox(height: 10),
        Text(
          'Cost lines',
          style: Theme.of(context).textTheme.labelLarge,
        ),
        const SizedBox(height: 6),
        for (final item in summary.lineItems)
          InfoRow(
            label:
                '${item.label} (${item.quantity.toStringAsFixed(item.unit == 'pcs' ? 0 : 2)} ${item.unit})',
            value: '${_money(item.unitCost)} → ${_money(item.totalCost)}',
          ),
        const SizedBox(height: 8),
        InfoRow(
          label: 'Estimated total',
          value: _money(summary.totalCost),
        ),
        const SizedBox(height: 12),
        EstimateCatalogEditor(
          catalog: catalog,
          onChanged: onCatalogChanged,
        ),
      ],
    );
  }
}

class _CatalogFieldSpec {
  const _CatalogFieldSpec({
    required this.label,
    required this.read,
    required this.write,
  });

  final String label;
  final double Function(RenderSceneEstimateCatalog c) read;
  final RenderSceneEstimateCatalog Function(RenderSceneEstimateCatalog c, double v) write;
}

/// Inline editor for unit prices used by [EstimateSummaryCard].
class EstimateCatalogEditor extends StatefulWidget {
  const EstimateCatalogEditor({
    super.key,
    required this.catalog,
    required this.onChanged,
  });

  final RenderSceneEstimateCatalog catalog;
  final ValueChanged<RenderSceneEstimateCatalog> onChanged;

  @override
  State<EstimateCatalogEditor> createState() => _EstimateCatalogEditorState();
}

class _EstimateCatalogEditorState extends State<EstimateCatalogEditor> {
  static final List<_CatalogFieldSpec> _specs = <_CatalogFieldSpec>[
    _CatalogFieldSpec(
      label: 'Bricks per m³',
      read: (c) => c.bricksPerCubicMeter,
      write: (c, v) => c.copyWith(bricksPerCubicMeter: v),
    ),
    _CatalogFieldSpec(
      label: 'Brick unit cost',
      read: (c) => c.brickUnitCost,
      write: (c, v) => c.copyWith(brickUnitCost: v),
    ),
    _CatalogFieldSpec(
      label: 'Concrete cost per m³',
      read: (c) => c.concreteCostPerCubicMeter,
      write: (c, v) => c.copyWith(concreteCostPerCubicMeter: v),
    ),
    _CatalogFieldSpec(
      label: 'Floor finish cost per m²',
      read: (c) => c.floorFinishCostPerSquareMeter,
      write: (c, v) => c.copyWith(floorFinishCostPerSquareMeter: v),
    ),
    _CatalogFieldSpec(
      label: 'Ceiling cost per m²',
      read: (c) => c.ceilingCostPerSquareMeter,
      write: (c, v) => c.copyWith(ceilingCostPerSquareMeter: v),
    ),
    _CatalogFieldSpec(
      label: 'Door unit cost',
      read: (c) => c.doorUnitCost,
      write: (c, v) => c.copyWith(doorUnitCost: v),
    ),
    _CatalogFieldSpec(
      label: 'Window unit cost',
      read: (c) => c.windowUnitCost,
      write: (c, v) => c.copyWith(windowUnitCost: v),
    ),
  ];

  late final List<TextEditingController> _controllers;

  @override
  void initState() {
    super.initState();
    _controllers = List<TextEditingController>.generate(
      _specs.length,
      (_) => TextEditingController(),
      growable: false,
    );
    _syncFromCatalog(widget.catalog);
  }

  @override
  void didUpdateWidget(covariant EstimateCatalogEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.catalog != widget.catalog) {
      _syncFromCatalog(widget.catalog);
    }
  }

  @override
  void dispose() {
    for (final controller in _controllers) {
      controller.dispose();
    }
    super.dispose();
  }

  void _syncFromCatalog(RenderSceneEstimateCatalog catalog) {
    for (var i = 0; i < _specs.length; i++) {
      _controllers[i].text = _specs[i].read(catalog).toStringAsFixed(2);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      childrenPadding: EdgeInsets.zero,
      backgroundColor: Colors.transparent,
      collapsedBackgroundColor: Colors.transparent,
      title: Text(
        'Unit prices',
        style: Theme.of(context).textTheme.labelLarge,
      ),
      subtitle: const Text('Live estimate updates from these values'),
      children: <Widget>[
        for (var i = 0; i < _specs.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: TextField(
              controller: _controllers[i],
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: _specs[i].label,
                isDense: true,
                border: const OutlineInputBorder(),
              ),
              onChanged: (value) {
                final parsed = double.tryParse(value.trim());
                if (parsed != null && parsed >= 0) {
                  widget.onChanged(_specs[i].write(widget.catalog, parsed));
                }
              },
            ),
          ),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            onPressed: () {
              const defaults = RenderSceneEstimateCatalog();
              _syncFromCatalog(defaults);
              widget.onChanged(defaults);
            },
            child: const Text('Reset defaults'),
          ),
        ),
      ],
    );
  }
}
