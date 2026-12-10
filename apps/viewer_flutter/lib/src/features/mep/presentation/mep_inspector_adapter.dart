import 'package:flutter/material.dart';

import '../../../core/application/render_scene/render_scene_models.dart';
import '../../elements/domain/bim_element_module.dart';
import '../../elements/presentation/bim_element_inspector_adapter.dart';
import '../../elements/presentation/bim_inspector_primitives.dart';
import '../application/mep_network_geometry.dart';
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

    final canMoveMepCurve = MepNetworkGeometry.isMepCurve(object) &&
        !MepNetworkGeometry.isContextReadOnly(object) &&
        object.elementId != null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (canMoveMepCurve) ...[
          _MepMoveControlCard(inspector: inspector),
          const SizedBox(height: 10),
        ],
        BimReadOnlyObjectSection(
          object: object,
          title: 'MEP tizim parametrlari',
          rows: rows,
        ),
      ],
    );
  }
}

class _MepMoveControlCard extends StatelessWidget {
  const _MepMoveControlCard({required this.inspector});

  final BimInspectorContext inspector;

  Future<void> _nudge(RenderScenePoint delta) async {
    final result = MepNetworkGeometry.applyMepMove(
      scene: inspector.scene,
      target: inspector.object,
      delta: delta,
    );
    await inspector.onApplied(
      RenderSceneLoadResult(
        scene: result.scene,
        warnings: const <String>[],
        errors: const <String>[],
      ),
      'MEP element siljitildi (${result.plan.translatedFittingIds.length} ta tirsak, '
      '${result.plan.stretchedNeighborCount} ta ulangan segment).',
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '3D Siljitish (tirsak & ulanganlar bilan)',
              style: theme.textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                _nudgeBtn('Z +0.3m', const RenderScenePoint(x: 0, y: 0, z: 0.3)),
                _nudgeBtn('Z -0.3m', const RenderScenePoint(x: 0, y: 0, z: -0.3)),
                _nudgeBtn('X +0.5m', const RenderScenePoint(x: 0.5, y: 0, z: 0)),
                _nudgeBtn('X -0.5m', const RenderScenePoint(x: -0.5, y: 0, z: 0)),
                _nudgeBtn('Y +0.5m', const RenderScenePoint(x: 0, y: 0.5, z: 0)),
                _nudgeBtn('Y -0.5m', const RenderScenePoint(x: 0, y: -0.5, z: 0)),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _nudgeBtn(String label, RenderScenePoint delta) {
    return OutlinedButton(
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        minimumSize: Size.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      onPressed: () => _nudge(delta),
      child: Text(label, style: const TextStyle(fontSize: 12)),
    );
  }
}
