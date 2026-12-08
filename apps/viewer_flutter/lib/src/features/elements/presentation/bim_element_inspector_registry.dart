export 'bim_element_inspector_adapter.dart';
export 'bim_inspector_primitives.dart';
export 'ceiling_element_inspector_adapter.dart';
export 'generic_element_inspector_adapter.dart';

import '../application/bim_element_registry.dart';
import '../domain/bim_element_module.dart';

/// Stable presentation route from an element module to its Inspector adapter.
///
/// Element modules own the route key. This registry owns only resolution; it
/// contains no widget, metadata key, or authoring command knowledge.
final class BimElementInspectorRegistry {
  const BimElementInspectorRegistry(this.elements);

  static const BimElementInspectorRegistry standard =
      BimElementInspectorRegistry(BimElementRegistry.standard);

  final BimElementRegistry elements;

  String keyForKind(String kind) {
    final canonical =
        kind.trim().toLowerCase().replaceAll('_', '').replaceAll('-', '');
    if (canonical == 'opening' || canonical == 'wallopening') {
      return BimElementInspectorKeys.opening;
    }
    if (canonical == 'furniture' ||
        canonical == 'sofa' ||
        canonical == 'divan' ||
        canonical == 'couch' ||
        canonical == 'table' ||
        canonical == 'chair' ||
        canonical == 'bed' ||
        canonical == 'desk' ||
        canonical == 'fixture' ||
        canonical == 'casework' ||
        canonical == 'equipment' ||
        canonical == 'family') {
      return BimElementInspectorKeys.family;
    }
    return elements.forKind(kind)?.inspectorKey ??
        BimElementInspectorKeys.generic;
  }
}
