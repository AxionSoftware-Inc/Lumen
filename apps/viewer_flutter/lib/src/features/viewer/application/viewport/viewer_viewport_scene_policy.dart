import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../core/domain/disciplines/bim_discipline.dart';
import '../../../elements/application/bim_element_registry.dart';
import '../../domain/view/view_configuration.dart';

/// Defines the presentation boundary between the authoritative BIM snapshot
/// and a viewport.
///
/// A viewport may receive a filtered scene and category defaults, but it must
/// never decide how walls, doors, or other domain objects are regenerated.
/// Keeping this decision in a small value object prevents an authoring change
/// from accidentally changing rendering policy in a widget callback.
final class ViewerViewportScenePolicy {
  const ViewerViewportScenePolicy({
    required this.projectionMode,
    required this.activeLevelId,
    this.planViewRangeMeters = 2.0,
    this.activeDiscipline = BimDiscipline.architecture,
  });

  static const Set<String> structureOnlyKinds = <String>{
    'column',
    'beam',
    'slab',
  };

  static const Set<String> mepKinds = <String>{
    'pipe',
    'duct',
    'cable_tray',
    'mep_equipment',
  };

  static bool isMepObject(RenderSceneObject object) {
    if (mepKinds.contains(object.kindKey)) return true;
    final discipline =
        (object.metadata['discipline'] ?? object.metadata['property.discipline'])
            ?.toString()
            .trim()
            .toLowerCase();
    if (discipline == 'mep') return true;
    if ((object.metadata['mep_system_classification'] ??
                object.metadata['mep_system_name'] ??
                object.metadata['mep_size'])
            ?.toString()
            .trim()
            .isNotEmpty ??
        false) {
      return true;
    }
    final category = (object.metadata['revit_category'] ??
            object.metadata['family_category'] ??
            object.metadata['property.family_category'])
        ?.toString()
        .trim()
        .toLowerCase();
    if (category == null || category.isEmpty) return false;
    return category.contains('pipe') ||
        category.contains('duct') ||
        category.contains('cable tray') ||
        category.contains('cable_tray') ||
        category.contains('conduit') ||
        category.contains('wire') ||
        category.contains('sprinkler') ||
        category.contains('plumbing') ||
        category.contains('mechanical') ||
        category.contains('electrical') ||
        category.contains('lighting') ||
        category.contains('fire alarm') ||
        category.contains('communication') ||
        category.contains('data device') ||
        category.contains('security device') ||
        category.contains('telephone') ||
        category.contains('nurse call');
  }

  static bool isStructuralObject(RenderSceneObject object) {
    if (structureOnlyKinds.contains(object.kindKey)) return true;
    final discipline =
        (object.metadata['discipline'] ?? object.metadata['property.discipline'])
            ?.toString()
            .trim()
            .toLowerCase();
    if (discipline == 'structure') return true;
    if (object.kindKey == 'proxy') {
      final category = (object.metadata['family_category'] ??
              object.metadata['property.family_category'])
          ?.toString()
          .trim()
          .toLowerCase();
      if (category == 'column' ||
          category == 'structural_column' ||
          category == 'beam' ||
          category == 'slab') {
        return true;
      }
    }
    return false;
  }

  static bool isContextUnderlayObject(
    RenderSceneObject object,
    BimDiscipline activeDiscipline,
  ) {
    switch (activeDiscipline) {
      case BimDiscipline.structure:
        return !isStructuralObject(object);
      case BimDiscipline.mep:
        return !isMepObject(object);
      case BimDiscipline.architecture:
      case BimDiscipline.analysis:
        return false;
    }
  }

  final RenderSceneProjectionMode projectionMode;
  final int? activeLevelId;
  final double planViewRangeMeters;
  final BimDiscipline activeDiscipline;

  RenderScene sceneForViewport(RenderScene scene) {
    var filtered = scene;
    if (projectionMode == RenderSceneProjectionMode.topDown) {
      final activeLevel = scene.levelById(activeLevelId) ??
          (scene.levels.isNotEmpty ? scene.levels.first : null);
      if (activeLevel != null) {
        var topMeters = activeLevel.elevationMeters + planViewRangeMeters;
        if (activeDiscipline == BimDiscipline.mep) {
          double? nextLevelElevation;
          for (final level in scene.levels) {
            if (level.elevationMeters > activeLevel.elevationMeters + 0.5 &&
                (nextLevelElevation == null ||
                    level.elevationMeters < nextLevelElevation)) {
              nextLevelElevation = level.elevationMeters;
            }
          }
          topMeters = nextLevelElevation ??
              (activeLevel.elevationMeters +
                  (planViewRangeMeters > 4.5 ? planViewRangeMeters : 4.5));
        }
        filtered = scene.filteredByVerticalRange(
          activeLevelId: activeLevel.levelId,
          bottomMeters: activeLevel.elevationMeters,
          topMeters: topMeters,
          stripFamilyMeshes: true,
        );
      }
    }

    if (activeDiscipline == BimDiscipline.architecture) {
      final archOnly = filtered.filteredByPredicate(
        (object) => !isStructuralObject(object) && !isMepObject(object),
        sourceLabel: '${filtered.source} @ architecture',
      );
      if (archOnly.objects.isNotEmpty) {
        filtered = archOnly;
      }
    } else if (activeDiscipline == BimDiscipline.structure) {
      final structAndArch = filtered.filteredByPredicate(
        (object) => !isMepObject(object),
        sourceLabel: '${filtered.source} @ structure',
      );
      if (structAndArch.objects.isNotEmpty) {
        filtered = structAndArch;
      }
    }

    return filtered;
  }

  Set<String> defaultVisibleKinds(RenderScene scene) {
    final includeStructural = activeDiscipline == BimDiscipline.structure ||
        activeDiscipline == BimDiscipline.mep;
    final includeMep = activeDiscipline == BimDiscipline.mep;
    final available = scene.kindCounts.keys.toSet();
    final familyKinds = <String>{
      for (final object in scene.objects)
        if ((includeStructural || !isStructuralObject(object)) &&
            (includeMep || !isMepObject(object)) &&
            (object.kindKey == 'column' || object.kindKey == 'proxy') &&
            ((object.metadata['family_asset_id'] ??
                    object.metadata['property.family_asset_id'])
                ?.toString()
                .trim()
                .isNotEmpty ??
                false))
          object.kindKey,
    };
    if (projectionMode == RenderSceneProjectionMode.topDown) {
      final planKinds = <String>{
        ...BimElementRegistry.standard.planCoreKinds,
        ...familyKinds,
      };
      if (includeStructural) {
        planKinds.addAll(structureOnlyKinds);
      } else {
        planKinds.removeAll(structureOnlyKinds);
      }
      if (includeMep) {
        planKinds.addAll(mepKinds);
      } else {
        planKinds.removeAll(mepKinds);
      }
      final visible = <String>{
        ...planKinds.intersection(available),
        if (includeStructural) ...structureOnlyKinds,
        if (includeMep) ...mepKinds.intersection(available),
        if (available.contains('proxy')) 'proxy',
      };
      if (visible.isNotEmpty) {
        return visible;
      }
    }

    final architectural = <String>{
      ...BimElementRegistry.standard.architecturalKinds,
      ...familyKinds,
      if (available.contains('proxy')) 'proxy',
    };
    if (includeStructural) {
      architectural.addAll(structureOnlyKinds);
    } else {
      architectural.removeAll(structureOnlyKinds);
    }
    if (includeMep) {
      architectural.addAll(mepKinds);
    } else {
      architectural.removeAll(mepKinds);
    }
    if (architectural.isNotEmpty) {
      return architectural;
    }
    return <String>{};
  }

  Set<String> ensurePlanCoreVisibility(Set<String> kinds, RenderScene scene) {
    if (projectionMode != RenderSceneProjectionMode.topDown || kinds.isEmpty) {
      return kinds;
    }
    final includeStructural = activeDiscipline == BimDiscipline.structure ||
        activeDiscipline == BimDiscipline.mep;
    final includeMep = activeDiscipline == BimDiscipline.mep;
    final available = scene.kindCounts.keys.toSet();
    final next = <String>{
      for (final kind in kinds)
        if ((includeStructural || !structureOnlyKinds.contains(kind)) &&
            (includeMep || !mepKinds.contains(kind)))
          kind,
      for (final kind in BimElementRegistry.standard.planCoreKinds)
        if (available.contains(kind) &&
            (includeStructural || !structureOnlyKinds.contains(kind)) &&
            (includeMep || !mepKinds.contains(kind)))
          kind,
    };
    if (includeStructural) {
      for (final kind in structureOnlyKinds) {
        if (available.contains(kind)) {
          next.add(kind);
        }
      }
    }
    if (includeMep) {
      for (final kind in mepKinds) {
        if (available.contains(kind)) {
          next.add(kind);
        }
      }
    }
    if (available.contains('proxy')) {
      next.add('proxy');
    }
    return next;
  }

  Set<String> sanitizeVisibleKinds({
    required Set<String> visibleKinds,
    required RenderScene scene,
  }) {
    if (visibleKinds.isEmpty) {
      return <String>{};
    }
    final includeStructural = activeDiscipline == BimDiscipline.structure ||
        activeDiscipline == BimDiscipline.mep;
    final includeMep = activeDiscipline == BimDiscipline.mep;
    // Never strip standard architectural BIM categories (e.g. 'roof') from
    // visibleKinds just because the active floor snapshot doesn't happen
    // to have instances on this particular level.
    final standardArchitectural = BimElementRegistry.standard.architecturalKinds;
    final available = scene.kindCounts.keys.toSet();
    return visibleKinds.where((kind) {
      if (!includeStructural && structureOnlyKinds.contains(kind)) {
        return false;
      }
      if (!includeMep && mepKinds.contains(kind)) {
        return false;
      }
      return standardArchitectural.contains(kind) ||
          (includeStructural && structureOnlyKinds.contains(kind)) ||
          (includeMep && mepKinds.contains(kind)) ||
          available.contains(kind);
    }).toSet();
  }

  int? resolveInitialLevelId(RenderScene scene, {int? preferred}) {
    final levels = scene.levels;
    if (levels.isEmpty) return preferred;
    if (preferred != null && scene.levelById(preferred) != null) {
      return preferred;
    }
    // Prefer the lowest above-grade level (elevation ≥ 0) so that basement
    // or pit storeys do not become the default view when a multi-storey IFC
    // is first opened.  Fall back to levels.first only when every level is
    // below grade (all-underground structures).
    final aboveGrade = levels.where((l) => l.elevationMeters >= -0.01);
    return (aboveGrade.isNotEmpty ? aboveGrade.first : levels.first).levelId;
  }

  RenderSceneLevel? activeLevel(RenderScene? scene) {
    if (scene == null) return null;
    return scene.levelById(activeLevelId) ??
        (scene.levels.isNotEmpty ? scene.levels.first : null);
  }

  double activeLevelElevation(RenderScene? scene) =>
      activeLevel(scene)?.elevationMeters ?? 0.0;

  double activeLevelDefaultWallHeight(
    RenderScene? scene, {
    required double fallbackMeters,
  }) =>
      activeLevel(scene)?.defaultWallHeightMeters ?? fallbackMeters;

  RenderSceneLevel? pickLevelAtElevation(
    RenderScene scene,
    RenderScenePoint? modelPoint, {
    double toleranceMeters = 1.4,
  }) {
    if (modelPoint == null ||
        !(projectionMode.isElevationProjection ||
            projectionMode.supportsPlanFootprintEditing)) {
      return null;
    }
    RenderSceneLevel? bestLevel;
    var bestDistance = toleranceMeters;
    for (final level in scene.levels) {
      final distance = (modelPoint.z - level.elevationMeters).abs();
      if (distance <= bestDistance) {
        bestDistance = distance;
        bestLevel = level;
      }
    }
    return bestLevel;
  }

  RenderSceneLevel? nextHigherLevel(RenderScene scene, int baseLevelId) {
    final base = scene.levelById(baseLevelId);
    if (base == null) return null;
    final sorted = [...scene.levels]
      ..sort((a, b) => a.elevationMeters.compareTo(b.elevationMeters));
    for (final level in sorted) {
      if (level.elevationMeters > base.elevationMeters + 1e-6) {
        return level;
      }
    }
    return null;
  }

  RenderSceneDisplayStyle get defaultDisplayStyle =>
      projectionMode.isThreeDimensional
          ? RenderSceneDisplayStyle.shaded
          : RenderSceneDisplayStyle.solid;
}
