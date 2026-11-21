import '../bim_element_module.dart';

final class SiteElementModule extends BimElementModule {
  const SiteElementModule()
      : super.withIdentity(
          identity: BimElementKindCatalog.site,
          typeFamily: BimElementTypeFamily.none,
          inspectorAdapterKey: BimElementInspectorKeys.generic,
        );
}
