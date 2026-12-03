part of '../../property_editor.dart';

class _ObjectInspectorContext {
  const _ObjectInspectorContext({
    required this.object,
    required this.scene,
    required this.levels,
    required this.units,
    required this.commands,
    required this.familyCommands,
    required this.familyAssets,
    required this.onApplied,
    this.styleRegistry,
    this.onEditBoundary,
    this.onAddWallOpening,
  });
  final RenderSceneObject object;
  final RenderScene scene;
  final List<RenderSceneLevel> levels;
  final ProjectUnitSettings units;
  final AuthoringCommandService commands;
  final FamilyCommandService? familyCommands;
  final FamilyAssetRepository familyAssets;
  final ApplyInspectorResult onApplied;
  final ObjectStyleRegistry? styleRegistry;
  final ValueChanged<RenderSceneObject>? onEditBoundary;
  final ValueChanged<RenderSceneObject>? onAddWallOpening;
}

typedef _ObjectInspectorBuilder = Widget Function(_ObjectInspectorContext);

class _ObjectInspectorRouter extends StatelessWidget {
  const _ObjectInspectorRouter({
    required this.object,
    required this.scene,
    required this.levels,
    required this.units,
    required this.commands,
    required this.familyCommands,
    required this.familyAssets,
    required this.onApplied,
    this.styleRegistry,
    this.onEditBoundary,
    this.onAddWallOpening,
  });

  final RenderSceneObject object;
  final RenderScene scene;
  final List<RenderSceneLevel> levels;
  final ProjectUnitSettings units;
  final AuthoringCommandService commands;
  final FamilyCommandService? familyCommands;
  final FamilyAssetRepository familyAssets;
  final ApplyInspectorResult onApplied;
  final ObjectStyleRegistry? styleRegistry;
  final ValueChanged<RenderSceneObject>? onEditBoundary;
  final ValueChanged<RenderSceneObject>? onAddWallOpening;

  static final BimElementInspectorAdapterRegistry _standaloneAdapters =
      BimElementInspectorAdapterRegistry(
    const <BimElementInspectorAdapter>[
      CeilingElementInspectorAdapter(),
      MepElementInspectorAdapter(),
      GenericElementInspectorAdapter(),
    ],
  );

  // Temporary bridge for Inspector parts that still depend on private
  // property_editor.dart helpers. Each entry disappears as its standalone
  // BimElementInspectorAdapter lands.
  static final Map<String, _ObjectInspectorBuilder> _legacyAdapters =
      <String, _ObjectInspectorBuilder>{
    BimElementInspectorKeys.wall: (context) {
      // Architectural guarantee: Wall properties section only inspects true walls.
      if (context.object.kindKey != 'wall') {
        return _buildFamilyInspector(context);
      }
      return _WallPropertiesSection(
        object: context.object,
        scene: context.scene,
        levels: context.levels,
        units: context.units,
        commands: context.commands,
        styleRegistry: context.styleRegistry,
        onAddWallOpening: context.onAddWallOpening,
        onApplied: context.onApplied,
      );
    },
    BimElementInspectorKeys.opening: (context) => _OpeningPropertiesSection(
          object: context.object,
          scene: context.scene,
          levels: context.levels,
          units: context.units,
          commands: context.commands,
          familyCommands: context.familyCommands,
          familyAssets: context.familyAssets,
          onApplied: context.onApplied,
        ),
    BimElementInspectorKeys.surface: (context) => _FloorPropertiesSection(
          object: context.object,
          scene: context.scene,
          units: context.units,
          commands: context.commands,
          onApplied: context.onApplied,
          onEditBoundary: context.onEditBoundary,
        ),
    BimElementInspectorKeys.roof: (context) => _RoofPropertiesSection(
          object: context.object,
          scene: context.scene,
          units: context.units,
          commands: context.commands,
          onApplied: context.onApplied,
          onEditBoundary: context.onEditBoundary,
        ),
    BimElementInspectorKeys.stair: _buildStairInspector,
    BimElementInspectorKeys.linear: _buildLinearInspector,
    BimElementInspectorKeys.family: _buildFamilyInspector,
    BimElementInspectorKeys.room: _buildRoomInspector,
  };

  @override
  Widget build(BuildContext context) {
    if (ViewerViewportScenePolicy.isMepObject(object)) {
      final mepAdapter = _standaloneAdapters.forKey(BimElementInspectorKeys.mep);
      if (mepAdapter != null) {
        return mepAdapter.build(
          context,
          BimInspectorContext(
            scene: scene,
            object: object,
            units: units,
            commands: commands,
            onApplied: onApplied,
            onEditBoundary: onEditBoundary,
          ),
        );
      }
    }

    // Architectural Guard: Furniture, fixtures, proxies, and family instances
    // MUST strictly route to the dedicated Family Inspector and can never route
    // to wall, floor, or generic sections.
    final bool isFurnitureOrFamily = object.kindKey == 'proxy' ||
        object.kindKey == 'furniture' ||
        object.materialCategory.toLowerCase() == 'furniture' ||
        object.metadata.containsKey('family_asset_id') ||
        object.metadata.containsKey('property.family_asset_id');

    if (isFurnitureOrFamily) {
      return _buildFamilyInspector(
        _ObjectInspectorContext(
          object: object,
          scene: scene,
          levels: levels,
          units: units,
          commands: commands,
          familyCommands: familyCommands,
          familyAssets: familyAssets,
          styleRegistry: styleRegistry,
          onApplied: onApplied,
          onEditBoundary: onEditBoundary,
          onAddWallOpening: onAddWallOpening,
        ),
      );
    }

    if (object.kindKey == 'site' || object.metadata['is_ground_plane'] == true) {
      return _SitePropertiesSection(
        object: object,
        scene: scene,
        levels: levels,
        units: units,
        commands: commands,
        onApplied: onApplied,
      );
    }

    final key = BimElementInspectorRegistry.standard.keyForKind(object.kindKey);
    final standalone = _standaloneAdapters.forKey(key);
    if (standalone != null) {
      return standalone.build(
        context,
        BimInspectorContext(
          object: object,
          scene: scene,
          units: units,
          commands: commands,
          onApplied: onApplied,
          onEditBoundary: onEditBoundary,
        ),
      );
    }

    final legacy = _legacyAdapters[key];
    if (legacy != null) {
      return legacy(
        _ObjectInspectorContext(
          object: object,
          scene: scene,
          levels: levels,
          units: units,
          commands: commands,
          familyCommands: familyCommands,
          familyAssets: familyAssets,
          styleRegistry: styleRegistry,
          onApplied: onApplied,
          onEditBoundary: onEditBoundary,
          onAddWallOpening: onAddWallOpening,
        ),
      );
    }

    // A module can temporarily point at a not-yet-migrated key without making
    // the Inspector blank. Generic is always the final standalone fallback.
    final fallback =
        _standaloneAdapters.forKey(BimElementInspectorKeys.generic)!;
    return fallback.build(
      context,
      BimInspectorContext(
        object: object,
        scene: scene,
        units: units,
        commands: commands,
        onApplied: onApplied,
        onEditBoundary: onEditBoundary,
      ),
    );
  }
}
