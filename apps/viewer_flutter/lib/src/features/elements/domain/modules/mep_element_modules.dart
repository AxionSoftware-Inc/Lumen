import '../bim_element_module.dart';

/// Element module descriptors for MEP discipline kinds.
///
/// Each kind routes to [BimElementInspectorKeys.mep] so the independent
/// `features/mep` module owns all MEP inspection and future authoring UI.
final class PipeElementModule extends BimElementModule {
  const PipeElementModule()
      : super.withIdentity(
          identity: BimElementKindCatalog.pipe,
          typeFamily: BimElementTypeFamily.none,
          inspectorAdapterKey: BimElementInspectorKeys.mep,
        );
}

final class DuctElementModule extends BimElementModule {
  const DuctElementModule()
      : super.withIdentity(
          identity: BimElementKindCatalog.duct,
          typeFamily: BimElementTypeFamily.none,
          inspectorAdapterKey: BimElementInspectorKeys.mep,
        );
}

final class CableTrayElementModule extends BimElementModule {
  const CableTrayElementModule()
      : super.withIdentity(
          identity: BimElementKindCatalog.cableTray,
          typeFamily: BimElementTypeFamily.none,
          inspectorAdapterKey: BimElementInspectorKeys.mep,
        );
}

final class MepEquipmentElementModule extends BimElementModule {
  const MepEquipmentElementModule()
      : super.withIdentity(
          identity: BimElementKindCatalog.mepEquipment,
          typeFamily: BimElementTypeFamily.none,
          inspectorAdapterKey: BimElementInspectorKeys.mep,
        );
}
