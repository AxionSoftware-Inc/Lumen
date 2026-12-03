import 'package:flutter/material.dart';

import '../../elements/domain/bim_element_module.dart';
import '../../elements/presentation/bim_element_inspector_adapter.dart';
import '../../elements/presentation/bim_inspector_primitives.dart';
import '../application/mep_system_registry.dart';
import '../domain/mep_system_domain.dart';

/// Standalone Inspector adapter for MEP elements (Pipes, Ducts, Cable Trays,
/// Mechanical/Electrical Equipment, Plumbing Fixtures, Sprinklers).
///
/// Registered through [BimElementInspectorAdapterRegistry] with zero coupling
/// to Architecture or Structure inspectors.
final class MepElementInspectorAdapter implements BimElementInspectorAdapter {
  const MepElementInspectorAdapter({
    this.systemRegistry = MepSystemRegistry.standard,
  });

  final MepSystemRegistry systemRegistry;

  @override
  String get key => BimElementInspectorKeys.mep;

  @override
  Widget build(BuildContext context, BimInspectorContext inspector) {
    final object = inspector.object;
    final params = MepElementParameters.fromObject(object);
    final matchedSystem = systemRegistry.match(
      params.systemClassification ?? params.systemName,
    );
    final levelName = inspector.scene.levelById(params.levelId)?.name ??
        (params.levelId != null ? 'Qavat ${params.levelId}' : '-');

    final rows = <String, String>{
      'Yo\'nalish (Domain)': params.domain.label,
      if (matchedSystem != null) 'Tizim (System)': matchedSystem.name,
      if (params.systemClassification != null)
        'Tasnif (Classification)': params.systemClassification!,
      if (params.systemName != null) 'Tizim nomi': params.systemName!,
      if (params.sizeLabel != null) "O'lchami (Size)": params.sizeLabel!,
      if (params.familyName != null) 'Oilasi (Family)': params.familyName!,
      if (params.familyTypeName != null) 'Turi (Type)': params.familyTypeName!,
      'Qavat (Level)': levelName,
      if (params.lengthMeters != null)
        'Uzunligi (${inspector.units.lengthSymbol})':
            inspector.units.formatLength(params.lengthMeters!),
      if (params.elevationMeters != null)
        'Balandligi (${inspector.units.lengthSymbol})':
            inspector.units.formatLength(params.elevationMeters!),
      if (params.slopePercent != null)
        'Nishablik (Slope)': '${params.slopePercent!.toStringAsFixed(2)}%',
      if (params.flowLabel != null) 'Sarf (Flow)': params.flowLabel!,
      if (params.insulationThicknessMeters != null)
        'Izolyatsiya (${inspector.units.lengthSymbol})':
            inspector.units.formatLength(params.insulationThicknessMeters!),
      if (params.materialName != null) 'Material': params.materialName!,
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        BimReadOnlyObjectSection(
          object: object,
          title: 'MEP tizim parametrlari',
          rows: rows,
        ),
      ],
    );
  }
}
