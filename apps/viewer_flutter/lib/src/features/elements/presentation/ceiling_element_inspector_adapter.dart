import 'package:flutter/material.dart';

import '../application/parameters/surface_element_parameters.dart';
import '../domain/bim_element_module.dart';
import 'bim_element_inspector_adapter.dart';
import 'bim_inspector_primitives.dart';

final class CeilingElementInspectorAdapter
    implements BimElementInspectorAdapter {
  const CeilingElementInspectorAdapter();

  @override
  String get key => BimElementInspectorKeys.ceiling;

  @override
  Widget build(BuildContext context, BimInspectorContext inspector) {
    final object = inspector.object;
    final parameters = SurfaceElementParameters.fromObject(object);
    final level = inspector.scene.levelById(parameters.levelId)?.name ??
        (parameters.levelId != null ? 'Qavat ${parameters.levelId}' : '-');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        BimReadOnlyObjectSection(
          object: object,
          title: 'Shift sozlamalari',
          rows: <String, String>{
            'Qavat': level,
            if (parameters.verticalOffsetMeters != null)
              'Qavatdan balandlik': inspector.units.formatLength(
                parameters.verticalOffsetMeters!, withUnit: true),
            if (parameters.thicknessMeters != null)
              'Qalinlik': inspector.units.formatLength(
                parameters.thicknessMeters!, withUnit: true),
            if (parameters.areaSquareMeters != null)
              'Maydoni (${inspector.units.areaSymbol})':
                  inspector.units.formatArea(parameters.areaSquareMeters!),
          },
        ),
        if (inspector.onEditBoundary != null) ...[
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () => inspector.onEditBoundary!(object),
              icon: const Icon(Icons.polyline_outlined, size: 18),
              label: const Text('Chegarani tahrirlash'),
            ),
          ),
        ],
      ],
    );
  }
}
