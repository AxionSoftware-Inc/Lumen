import '../../core/application/render_scene/render_scene_models.dart';
import '../../features/authoring/application/authoring_command_service.dart';
import 'bim_material_models.dart';
import 'bim_material_registry.dart';

/// Standalone BIM Material application service.
/// Connects the Material Manager library module to authoring element mutations.
class BimMaterialService {
  const BimMaterialService({
    required this.commands,
    required this.registry,
  });

  final AuthoringCommandService commands;
  final BimMaterialRegistry registry;

  /// Applies a material to any selected element (wall, floor, roof, stair, column, beam, opening, family).
  Future<RenderSceneLoadResult> applyMaterialToElement({
    required int elementId,
    required BimMaterialDefinition material,
  }) async {
    // 1. Ensure latest material parameters are in the registry
    registry.updateMaterial(material);

    // 2. Mutate element in native engine session
    return commands.applyMaterialToElement(
      elementId: elementId,
      materialId: material.id,
    );
  }
}
