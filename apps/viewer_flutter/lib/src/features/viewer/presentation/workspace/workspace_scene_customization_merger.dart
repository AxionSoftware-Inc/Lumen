import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../plugins/object_pattern_style/object_pattern_style_plugin.dart';
import '../../../authoring/application/scene/render_scene_ground_helper.dart';
import 'workspace_session_state.dart';

/// Merges client-side authoring customizations (custom materials, pattern
/// styles, and ground-plane state) into an incoming authoritative scene
/// snapshot so staged background loads or level/view queries do not revert
/// user modifications.
class WorkspaceSceneCustomizationMerger {
  const WorkspaceSceneCustomizationMerger._();

  static RenderScene merge({
    required RenderScene baseScene,
    required WorkspaceSessionState sessionState,
    required ObjectStyleRegistry objectStyleRegistry,
  }) {
    var nextScene = baseScene;
    final previousScene = sessionState.scene;

    // 0. Preserve client-authored Sections, Grids, and Level horizontal extents
    // across engine level-switches and staged reloads.
    if (previousScene != null) {
      final prevLevelsById = <int, RenderSceneLevel>{
        for (final lvl in previousScene.levels) lvl.levelId: lvl,
      };
      final mergedLevels = nextScene.levels.map((lvl) {
        final prev = prevLevelsById[lvl.levelId];
        if (prev == null) return lvl;
        if (lvl.extentStart == null &&
            lvl.extentEnd == null &&
            (prev.extentStart != null || prev.extentEnd != null)) {
          return lvl.copyWith(
            extentStart: prev.extentStart,
            extentEnd: prev.extentEnd,
          );
        }
        return lvl;
      }).toList(growable: false);
      nextScene = nextScene.copyWith(
        sections: nextScene.sections.isNotEmpty
            ? nextScene.sections
            : previousScene.sections,
        grids: nextScene.grids.isNotEmpty
            ? nextScene.grids
            : previousScene.grids,
        levels: mergedLevels,
      );
    }

    // 1. Restore/merge custom object materials and pattern styles.
    final currentObjectsById = <int, RenderSceneObject>{
      if (previousScene != null)
        for (final obj in previousScene.objects)
          if (obj.elementId != null) obj.elementId!: obj,
    };

    if (currentObjectsById.isNotEmpty ||
        objectStyleRegistry.overrides.isNotEmpty) {
      final updatedObjects = nextScene.objects.map((newObj) {
        final id = newObj.elementId;
        if (id == null) return newObj;

        final oldObj = currentObjectsById[id];
        final customStyle = objectStyleRegistry.getStyle(id.toString());

        final oldMatColor = oldObj?.metadata['material_color'];
        final oldMatName = oldObj?.metadata['material_name'];
        final oldMatId = oldObj?.metadata['material_id'];
        final oldPattern = oldObj?.metadata['pattern_type'];

        final hasOldMaterial = oldMatColor != null ||
            oldMatName != null ||
            oldMatId != null ||
            oldPattern != null;

        if (!hasOldMaterial && customStyle == null) {
          return newObj;
        }

        final mergedMeta = Map<String, Object?>.from(newObj.metadata);
        if (oldMatColor != null) mergedMeta['material_color'] = oldMatColor;
        if (oldMatName != null) mergedMeta['material_name'] = oldMatName;
        if (oldMatId != null) mergedMeta['material_id'] = oldMatId;
        if (oldPattern != null) mergedMeta['pattern_type'] = oldPattern;

        if (customStyle != null && customStyle.fillColor != null) {
          final hex =
              '#${(customStyle.fillColor!.toARGB32() & 0x00FFFFFF).toRadixString(16).padLeft(6, '0')}';
          mergedMeta['material_color'] = hex;
        }

        final effectiveCategory = (oldObj?.materialCategory != null &&
                oldObj!.materialCategory.isNotEmpty)
            ? oldObj.materialCategory
            : (oldMatName?.toString() ?? newObj.materialCategory);

        return newObj.copyWith(
          materialCategory: effectiveCategory,
          metadata: mergedMeta,
        );
      }).toList(growable: false);

      final combinedMaterials = <int, RenderSceneMaterial>{
        for (final m in nextScene.materials) m.id: m,
        if (previousScene != null)
          for (final m in previousScene.materials) m.id: m,
      }.values.toList(growable: false);

      nextScene = nextScene.copyWith(
        objects: updatedObjects,
        materials: combinedMaterials,
      );
    }

    // 2. Preserve Ground Plane across reloads/staged loads.
    if (sessionState.groundPlaneDeleted) {
      sessionState.customGroundPlane = null;
      sessionState.customGroundElevation = null;
      sessionState.customGroundColor = null;
      if (RenderSceneGroundHelper.hasGround(nextScene)) {
        nextScene = nextScene.copyWith(
          objects: nextScene.objects
              .where((o) =>
                  o.kindKey != RenderSceneGroundHelper.groundKind &&
                  o.elementId !=
                      RenderSceneGroundHelper.defaultGroundElementId &&
                  o.metadata['is_ground_plane'] != true)
              .toList(growable: false),
        );
      }
      return nextScene;
    }

    final existingGroundInNext = RenderSceneGroundHelper.findGround(nextScene);
    if (existingGroundInNext != null) {
      if (sessionState.customGroundElevation != null) {
        nextScene = RenderSceneGroundHelper.updateGroundElevation(
          nextScene,
          sessionState.customGroundElevation!,
        );
      }
      sessionState.customGroundPlane =
          RenderSceneGroundHelper.findGround(nextScene);
      return nextScene;
    }

    final groundToRestore = sessionState.customGroundPlane ??
        (previousScene != null
            ? RenderSceneGroundHelper.findGround(previousScene)
            : null);
    if (groundToRestore != null) {
      nextScene = nextScene.copyWith(
        objects: <RenderSceneObject>[groundToRestore, ...nextScene.objects],
      );
      if (sessionState.customGroundElevation != null) {
        nextScene = RenderSceneGroundHelper.updateGroundElevation(
          nextScene,
          sessionState.customGroundElevation!,
        );
      }
      sessionState.customGroundPlane =
          RenderSceneGroundHelper.findGround(nextScene);
      return nextScene;
    }

    final newGround = RenderSceneGroundHelper.createDefaultGroundObject(
      nextScene,
      elevation: sessionState.customGroundElevation,
      materialColor: sessionState.customGroundColor,
    );
    sessionState.customGroundPlane = newGround;
    return nextScene.copyWith(
      objects: <RenderSceneObject>[newGround, ...nextScene.objects],
    );
  }
}
