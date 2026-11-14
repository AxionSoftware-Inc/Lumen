import '../../../../core/application/render_scene/render_scene_models.dart';

/// Presentation-only category stages for large model startup.
///
/// The native document and runtime cache remain complete. These sets only
/// decide which semantic/render categories are requested for the first frame,
/// so authoring, save/export and selection data keep their existing authority.
abstract final class LargeProjectLoadPolicy {
  static const int minimumSourceBytes = 8 * 1024 * 1024;
  // Multi-storey towers (9+ storeys) and campuses exercise staged loading
  // so the structural shell is immediately interactive without waiting for
  // interior fittings or opening boolean cuts.
  static const int minimumSceneObjects = 120;

  static const Set<String> structuralKinds = <String>{
    'wall',
    'floor',
    'ceiling',
    'slab',
    'roof',
    'column',
    'beam',
  };

  static const Set<String> openingKinds = <String>{'door', 'window'};

  static bool shouldStage({int? sourceBytes, RenderScene? scene}) {
    return (sourceBytes ?? 0) >= minimumSourceBytes ||
        (scene?.objectCount ?? 0) >= minimumSceneObjects;
  }

  static Set<String> initialKinds(
    RenderScene scene,
    Set<String> projectionDefaults,
  ) {
    final available = scene.kindCounts.keys.toSet();
    final structural = structuralKinds.intersection(available);
    if (structural.isNotEmpty) return structural;
    final fallback = projectionDefaults.intersection(available);
    return fallback.isNotEmpty ? fallback : <String>{};
  }

  static Set<String> openingKindsFor(
    RenderScene scene,
    Set<String> currentKinds,
  ) {
    final available = scene.kindCounts.keys.toSet();
    final structural = structuralKinds.intersection(available);
    final openings = openingKinds.intersection(available);
    return <String>{...currentKinds, ...structural, ...openings};
  }

  static Set<String> detailKinds(
    RenderScene scene,
    Set<String> projectionDefaults,
  ) {
    final available = scene.kindCounts.keys.toSet();
    final defaults = projectionDefaults.intersection(available);
    return defaults.isNotEmpty ? defaults : available;
  }

  static bool containsDeferredKind(RenderScene scene, Set<String> visibleKinds) {
    if (visibleKinds.isEmpty) return true;
    return scene.kindCounts.keys.any(
      (kind) => !visibleKinds.contains(kind),
    );
  }
}
