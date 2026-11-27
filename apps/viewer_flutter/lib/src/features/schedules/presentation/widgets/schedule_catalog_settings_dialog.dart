import 'package:flutter/material.dart';

import '../../application/render_scene_estimator.dart';

/// Dialog for customizing unit rates and takeoff constants.
class ScheduleCatalogSettingsDialog extends StatefulWidget {
  const ScheduleCatalogSettingsDialog({super.key, required this.current});

  final RenderSceneEstimateCatalog current;

  @override
  State<ScheduleCatalogSettingsDialog> createState() =>
      _ScheduleCatalogSettingsDialogState();
}

class _ScheduleCatalogSettingsDialogState
    extends State<ScheduleCatalogSettingsDialog> {
  late final TextEditingController _brickUnitCostCtrl;
  late final TextEditingController _bricksPerM3Ctrl;
  late final TextEditingController _concreteCostCtrl;
  late final TextEditingController _floorFinishCostCtrl;
  late final TextEditingController _ceilingCostCtrl;
  late final TextEditingController _doorCostCtrl;
  late final TextEditingController _windowCostCtrl;

  @override
  void initState() {
    super.initState();
    _brickUnitCostCtrl =
        TextEditingController(text: widget.current.brickUnitCost.toString());
    _bricksPerM3Ctrl = TextEditingController(
      text: widget.current.bricksPerCubicMeter.toStringAsFixed(0),
    );
    _concreteCostCtrl = TextEditingController(
      text: widget.current.concreteCostPerCubicMeter.toString(),
    );
    _floorFinishCostCtrl = TextEditingController(
      text: widget.current.floorFinishCostPerSquareMeter.toString(),
    );
    _ceilingCostCtrl = TextEditingController(
      text: widget.current.ceilingCostPerSquareMeter.toString(),
    );
    _doorCostCtrl =
        TextEditingController(text: widget.current.doorUnitCost.toString());
    _windowCostCtrl =
        TextEditingController(text: widget.current.windowUnitCost.toString());
  }

  @override
  void dispose() {
    _brickUnitCostCtrl.dispose();
    _bricksPerM3Ctrl.dispose();
    _concreteCostCtrl.dispose();
    _floorFinishCostCtrl.dispose();
    _ceilingCostCtrl.dispose();
    _doorCostCtrl.dispose();
    _windowCostCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Row(
        children: <Widget>[
          Icon(Icons.tune_outlined),
          SizedBox(width: 8),
          Text('Birlik narxlari va sarf me\'yorlari'),
        ],
      ),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              _buildNumberField(
                _brickUnitCostCtrl,
                'G\'isht donasi narxi (\$ / dona)',
              ),
              const SizedBox(height: 10),
              _buildNumberField(
                _bricksPerM3Ctrl,
                '1 m³ devordagi g\'isht me\'yori (dona)',
              ),
              const SizedBox(height: 10),
              _buildNumberField(_concreteCostCtrl, 'Beton narxi (\$ / m³)'),
              const SizedBox(height: 10),
              _buildNumberField(
                _floorFinishCostCtrl,
                'Pol qoplamasi (\$ / m²)',
              ),
              const SizedBox(height: 10),
              _buildNumberField(_ceilingCostCtrl, 'Shift pardozlash (\$ / m²)'),
              const SizedBox(height: 10),
              _buildNumberField(
                _doorCostCtrl,
                'Eshik o\'rtacha narxi (\$ / dona)',
              ),
              const SizedBox(height: 10),
              _buildNumberField(
                _windowCostCtrl,
                'Oyna o\'rtacha narxi (\$ / dona)',
              ),
            ],
          ),
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Bekor qilish'),
        ),
        FilledButton(
          onPressed: () {
            final updated = RenderSceneEstimateCatalog(
              brickUnitCost: double.tryParse(_brickUnitCostCtrl.text) ??
                  widget.current.brickUnitCost,
              bricksPerCubicMeter: double.tryParse(_bricksPerM3Ctrl.text) ??
                  widget.current.bricksPerCubicMeter,
              concreteCostPerCubicMeter:
                  double.tryParse(_concreteCostCtrl.text) ??
                      widget.current.concreteCostPerCubicMeter,
              floorFinishCostPerSquareMeter:
                  double.tryParse(_floorFinishCostCtrl.text) ??
                      widget.current.floorFinishCostPerSquareMeter,
              ceilingCostPerSquareMeter:
                  double.tryParse(_ceilingCostCtrl.text) ??
                      widget.current.ceilingCostPerSquareMeter,
              doorUnitCost: double.tryParse(_doorCostCtrl.text) ??
                  widget.current.doorUnitCost,
              windowUnitCost: double.tryParse(_windowCostCtrl.text) ??
                  widget.current.windowUnitCost,
            );
            Navigator.of(context).pop(updated);
          },
          child: const Text('Saqlash va hisoblash'),
        ),
      ],
    );
  }

  Widget _buildNumberField(TextEditingController ctrl, String label) {
    return TextField(
      controller: ctrl,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      ),
    );
  }
}
