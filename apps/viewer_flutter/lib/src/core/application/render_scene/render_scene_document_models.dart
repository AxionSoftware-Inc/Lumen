part of 'render_scene_models.dart';

@immutable
class RenderSceneImportedSheetViewport {
  const RenderSceneImportedSheetViewport({
    required this.viewId,
    required this.viewName,
    required this.viewType,
    required this.centerXMm,
    required this.centerYMm,
    required this.widthMm,
    required this.heightMm,
    this.scaleDenominator = 100,
    this.detailNumber,
  });

  final String viewId;
  final String viewName;
  final String viewType;
  final double centerXMm;
  final double centerYMm;
  final double widthMm;
  final double heightMm;
  final int scaleDenominator;
  final String? detailNumber;
}

@immutable
class RenderSceneImportedSheet {
  const RenderSceneImportedSheet({
    required this.id,
    required this.number,
    required this.name,
    required this.widthMm,
    required this.heightMm,
    this.drawnBy = '',
    this.checkedBy = '',
    this.approvedBy = '',
    this.issueDate = '',
    this.viewports = const <RenderSceneImportedSheetViewport>[],
  });

  final String id;
  final String number;
  final String name;
  final double widthMm;
  final double heightMm;
  final String drawnBy;
  final String checkedBy;
  final String approvedBy;
  final String issueDate;
  final List<RenderSceneImportedSheetViewport> viewports;
}

@immutable
class RenderSceneImportedFloorPlan {
  const RenderSceneImportedFloorPlan({
    required this.revitId,
    required this.name,
    required this.viewType,
    this.levelId,
    this.scaleDenominator = 100,
    this.cropBounds,
  });

  final String revitId;
  final String name;
  final String viewType;
  final int? levelId;
  final int scaleDenominator;
  final RenderSceneBounds? cropBounds;
}

@immutable
class RenderSceneImportedCamera {
  const RenderSceneImportedCamera({
    required this.id,
    this.revitId = '',
    required this.name,
    required this.isPerspective,
    required this.eye,
    required this.forward,
    required this.up,
    this.sectionBox,
  });

  final String id;
  final String revitId;
  final String name;
  final bool isPerspective;
  final RenderScenePoint eye;
  final RenderScenePoint forward;
  final RenderScenePoint up;
  final RenderSceneBounds? sectionBox;
}

@immutable
class RenderSceneImportedSchedule {
  const RenderSceneImportedSchedule({
    required this.id,
    required this.name,
    this.category = 'Multi-Category',
    this.headers = const <String>[],
    this.rows = const <List<String>>[],
  });

  final String id;
  final String name;
  final String category;
  final List<String> headers;
  final List<List<String>> rows;
}

@immutable
class RenderScene {
  const RenderScene({
    required this.sceneVersion,
    required this.units,
    required this.coordinateSystem,
    required this.objectCount,
    required this.vertexCount,
    required this.indexCount,
    required this.bounds,
    required this.objects,
    required this.levels,
    required this.materials,
    this.wallTypes = const <WallTypeDefinition>[],
    this.floorTypes = const <FloorTypeDefinition>[],
    this.roofTypes = const <FloorTypeDefinition>[],
    this.stairTypes = const <FloorTypeDefinition>[],
    this.grids = const <RenderSceneGridAxis>[],
    required this.sections,
    this.importedSheets = const <RenderSceneImportedSheet>[],
    this.importedCameras = const <RenderSceneImportedCamera>[],
    this.importedSchedules = const <RenderSceneImportedSchedule>[],
    this.importedFloorPlans = const <RenderSceneImportedFloorPlan>[],
    required this.source,
    required this.diagnostics,
  });

  final int sceneVersion;
  final String units;
  final String coordinateSystem;
  final int objectCount;
  final int vertexCount;
  final int indexCount;
  final RenderSceneBounds bounds;
  final List<RenderSceneObject> objects;
  final List<RenderSceneLevel> levels;
  final List<RenderSceneMaterial> materials;
  final List<WallTypeDefinition> wallTypes;
  final List<FloorTypeDefinition> floorTypes;
  final List<FloorTypeDefinition> roofTypes;
  final List<FloorTypeDefinition> stairTypes;
  final List<RenderSceneGridAxis> grids;
  final List<RenderSceneSection> sections;
  final List<RenderSceneImportedSheet> importedSheets;
  final List<RenderSceneImportedCamera> importedCameras;
  final List<RenderSceneImportedSchedule> importedSchedules;
  final List<RenderSceneImportedFloorPlan> importedFloorPlans;
  final String source;
  final RenderSceneDiagnostics diagnostics;

  static final Expando<List<RenderSceneGridAxis>> _derivedGridsCache =
      Expando<List<RenderSceneGridAxis>>('derivedGridsCache');

  List<RenderSceneGridAxis> get effectiveGrids {
    if (grids.isNotEmpty) return grids;
    return _derivedGridsCache[this] ??= deriveBuildingGrids(this);
  }

  RenderScene copyWith({
    int? sceneVersion,
    String? units,
    String? coordinateSystem,
    int? objectCount,
    int? vertexCount,
    int? indexCount,
    RenderSceneBounds? bounds,
    List<RenderSceneObject>? objects,
    List<RenderSceneLevel>? levels,
    List<RenderSceneMaterial>? materials,
    List<WallTypeDefinition>? wallTypes,
    List<FloorTypeDefinition>? floorTypes,
    List<FloorTypeDefinition>? roofTypes,
    List<FloorTypeDefinition>? stairTypes,
    List<RenderSceneGridAxis>? grids,
    List<RenderSceneSection>? sections,
    List<RenderSceneImportedSheet>? importedSheets,
    List<RenderSceneImportedCamera>? importedCameras,
    List<RenderSceneImportedSchedule>? importedSchedules,
    List<RenderSceneImportedFloorPlan>? importedFloorPlans,
    String? source,
    RenderSceneDiagnostics? diagnostics,
  }) {
    return RenderScene(
      sceneVersion: sceneVersion ?? this.sceneVersion,
      units: units ?? this.units,
      coordinateSystem: coordinateSystem ?? this.coordinateSystem,
      objectCount: objectCount ?? this.objectCount,
      vertexCount: vertexCount ?? this.vertexCount,
      indexCount: indexCount ?? this.indexCount,
      bounds: bounds ?? this.bounds,
      objects: objects ?? this.objects,
      levels: levels ?? this.levels,
      materials: materials ?? this.materials,
      wallTypes: wallTypes ?? this.wallTypes,
      floorTypes: floorTypes ?? this.floorTypes,
      roofTypes: roofTypes ?? this.roofTypes,
      stairTypes: stairTypes ?? this.stairTypes,
      grids: grids ?? this.grids,
      sections: sections ?? this.sections,
      importedSheets: importedSheets ?? this.importedSheets,
      importedCameras: importedCameras ?? this.importedCameras,
      importedSchedules: importedSchedules ?? this.importedSchedules,
      importedFloorPlans: importedFloorPlans ?? this.importedFloorPlans,
      source: source ?? this.source,
      diagnostics: diagnostics ?? this.diagnostics,
    );
  }

  // Selection/inspector lookups used to linearly scan every BIM object. Keep
  // the immutable scene API, but attach a lazy weak index only after the first
  // lookup. Expando does not keep a dead scene alive and scenes that never use
  // element lookup pay zero Map memory.
  static final Expando<Map<int, RenderSceneObject>> _objectIndexes =
      Expando<Map<int, RenderSceneObject>>('RenderScene.objectIndex');

  int get triangleCount => indexCount ~/ 3;

  Map<String, int> get kindCounts => diagnostics.kindCounts;

  List<RenderSceneObject> objectsForKinds(Set<String> visibleKinds) {
    if (visibleKinds.isEmpty) {
      return objects;
    }
    return objects
        .where((object) => visibleKinds.contains(object.kindKey))
        .toList(growable: false);
  }

  RenderSceneObject? objectById(int? elementId) {
    if (elementId == null) return null;
    var index = _objectIndexes[this];
    if (index == null) {
      index = <int, RenderSceneObject>{};
      for (final object in objects) {
        final id = object.elementId;
        if (id != null) index[id] = object;
      }
      _objectIndexes[this] = index;
    }
    return index[elementId];
  }

  RenderSceneObject? objectByStableId(String? elementId) {
    if (elementId == null || elementId.isEmpty) return null;
    return objectById(int.tryParse(elementId));
  }

  RenderSceneMaterial? materialById(int? materialId) {
    if (materialId == null) return null;
    for (final material in materials) {
      if (material.id == materialId) return material;
    }
    return null;
  }

  RenderSceneLevel? levelById(int? levelId) {
    if (levelId == null) return null;
    for (final level in levels) {
      if (level.levelId == levelId) return level;
    }
    return null;
  }

  RenderScene filteredByLevel(
    int? levelId, {
    bool includeUnassigned = false,
  }) {
    if (levelId == null) return this;
    final filteredObjects = objects
        .where(
          (object) =>
              object.levelId == levelId ||
              (includeUnassigned && object.levelId == null),
        )
        .toList(growable: false);

    // MEMORY CONTRACT: never serialize an in-memory scene to JSON merely to
    // create a viewport filter. The old encode -> giant String -> decode path
    // temporarily duplicated meshes, metadata maps and every numeric value.
    return _copyWithObjects(
      filteredObjects,
      sourceLabel: '$source @ level $levelId',
    );
  }

  RenderScene filteredByPredicate(
    bool Function(RenderSceneObject object) predicate, {
    String? sourceLabel,
  }) {
    final filteredObjects = objects.where(predicate).toList(growable: false);
    if (filteredObjects.length == objects.length) {
      return this;
    }
    return _copyWithObjects(
      List<RenderSceneObject>.unmodifiable(filteredObjects),
      sourceLabel: sourceLabel ?? '$source @ filtered',
    );
  }

  /// Non-destructive plan view range. The semantic project remains complete;
  /// this only restricts the viewport to objects crossing the active level's
  /// cut band, so upper-storey content cannot leak into a floor plan.
  RenderScene filteredByVerticalRange({
    required int activeLevelId,
    required double bottomMeters,
    required double topMeters,
    bool stripFamilyMeshes = false,
  }) {
    const tolerance = 1e-6;
    final activeWallIds = <int>{};
    for (final object in objects) {
      if (object.kindKey == 'wall' && object.elementId != null) {
        final inLevel = object.levelId == activeLevelId;
        final crosses = object.bounds.max.z > bottomMeters + tolerance &&
            object.bounds.min.z < topMeters - tolerance;
        if (inLevel || crosses) {
          activeWallIds.add(object.elementId!);
        }
      }
    }

    final filteredObjects = <RenderSceneObject>[];
    for (final object in objects) {
      // A roof is a separate top-level object, not part of a storey floor plan.
      if (object.kindKey == 'roof') continue;
      final crossesCutBand = object.bounds.max.z > bottomMeters + tolerance &&
          object.bounds.min.z < topMeters - tolerance;
      final isActiveLevelBaseObject = object.levelId == activeLevelId &&
          object.bounds.min.z <= bottomMeters + tolerance &&
          object.bounds.max.z >= bottomMeters - tolerance;
      final isActiveLevelBeam =
          object.kindKey == 'beam' && object.levelId == activeLevelId;
      final isDoorOrWindow = object.kindKey == 'door' || object.kindKey == 'window';
      final hostId = int.tryParse(
          '${object.metadata['host_wall_id'] ?? object.metadata['hostWallId'] ?? ''}');
      final isHostedOnActiveWall = hostId != null && activeWallIds.contains(hostId);
      final isOpeningInActiveLevel =
          isDoorOrWindow && (object.levelId == activeLevelId || isHostedOnActiveWall);
      if (!crossesCutBand &&
          !isActiveLevelBaseObject &&
          !isActiveLevelBeam &&
          !isOpeningInActiveLevel) {
        continue;
      }

      if (stripFamilyMeshes && _isFamilyPlanObject(object)) {
        // Keep semantic identity/metadata for plan symbols and picking, but do
        // not duplicate a family mesh that the plan renderer intentionally
        // does not draw. This shallow object reuses bounds/metadata strings.
        filteredObjects.add(
          RenderSceneObject(
            elementId: object.elementId,
            kind: object.kind,
            levelId: object.levelId,
            selectable: object.selectable,
            visibleByDefault: object.visibleByDefault,
            revision: object.revision,
            bounds: object.bounds,
            mesh: RenderSceneMesh.empty(),
            materialCategory: object.materialCategory,
            metadata: object.metadata,
            featureEdges: const <RenderSceneFeatureEdge>[],
          ),
        );
      } else {
        filteredObjects.add(object);
      }
    }
    return _copyWithObjects(
      List<RenderSceneObject>.unmodifiable(filteredObjects),
      sourceLabel: '$source @ view range',
    );
  }

  RenderScene _copyWithObjects(
    List<RenderSceneObject> filteredObjects, {
    required String sourceLabel,
  }) {
    var filteredVertexCount = 0;
    var filteredIndexCount = 0;
    var selectableObjectCount = 0;
    var visibleObjectCount = 0;
    var missingGeometryCount = 0;
    var invalidBoundsCount = 0;
    var invalidIndexCount = 0;
    final kindCounts = <String, int>{};
    final levelIds = <int>{};

    for (final object in filteredObjects) {
      filteredVertexCount += object.mesh.positions.length;
      filteredIndexCount += object.mesh.indices.length;
      if (object.selectable) selectableObjectCount += 1;
      if (object.visibleByDefault) visibleObjectCount += 1;
      if (!object.mesh.hasGeometry) missingGeometryCount += 1;
      if (!object.bounds.isFinite) invalidBoundsCount += 1;
      invalidIndexCount += object.mesh.invalidIndexCount;
      final levelId = object.levelId;
      if (levelId != null) levelIds.add(levelId);
      kindCounts[object.kindKey] = (kindCounts[object.kindKey] ?? 0) + 1;
    }

    final filteredBounds = RenderSceneBounds.union(
      filteredObjects.map((object) => object.bounds),
      fallback: RenderSceneBounds.zero(),
    );
    final filteredDiagnostics = RenderSceneDiagnostics(
      source: sourceLabel,
      objectCount: filteredObjects.length,
      selectableObjectCount: selectableObjectCount,
      visibleObjectCount: visibleObjectCount,
      vertexCount: filteredVertexCount,
      indexCount: filteredIndexCount,
      triangleCount: filteredIndexCount ~/ 3,
      levelCount: levelIds.length,
      missingGeometryCount: missingGeometryCount,
      invalidBoundsCount: invalidBoundsCount,
      invalidIndexCount: invalidIndexCount,
      kindCounts: kindCounts,
      // Filtering is a view operation, not a new parse. Reuse diagnostics
      // rather than copying potentially large warning/error lists.
      warnings: diagnostics.warnings,
      errors: diagnostics.errors,
    );

    return RenderScene(
      sceneVersion: sceneVersion,
      units: units,
      coordinateSystem: coordinateSystem,
      objectCount: filteredObjects.length,
      vertexCount: filteredVertexCount,
      indexCount: filteredIndexCount,
      bounds: filteredBounds,
      objects: filteredObjects,
      levels: levels,
      materials: materials,
      wallTypes: wallTypes,
      floorTypes: floorTypes,
      roofTypes: roofTypes,
      stairTypes: stairTypes,
      grids: grids,
      sections: sections,
      importedSheets: importedSheets,
      importedCameras: importedCameras,
      importedSchedules: importedSchedules,
      source: sourceLabel,
      diagnostics: filteredDiagnostics,
    );
  }

  static bool _isFamilyPlanObject(RenderSceneObject object) {
    if (object.kindKey != 'column' && object.kindKey != 'proxy') return false;
    final discipline = (object.metadata['discipline'] ??
            object.metadata['property.discipline'])
        ?.toString()
        .trim()
        .toLowerCase();
    if (discipline == 'mep') return false;
    if ((object.metadata['mep_system_classification'] ??
                object.metadata['mep_system_name'] ??
                object.metadata['mep_size'])
            ?.toString()
            .trim()
            .isNotEmpty ??
        false) {
      return false;
    }
    final assetId = object.metadata['family_asset_id'] ??
        object.metadata['property.family_asset_id'];
    return assetId != null && assetId.toString().trim().isNotEmpty;
  }

  Map<String, Object?> toJson() => <String, Object?>{
        'scene_version': sceneVersion,
        'units': units,
        'coordinate_system': coordinateSystem,
        'object_count': objectCount,
        'vertex_count': vertexCount,
        'index_count': indexCount,
        'bounds': bounds.toJson(),
        'levels': levels.map((level) => level.toJson()).toList(),
        'materials': materials.map((material) => material.toJson()).toList(),
        'wall_types': wallTypes.map((wallType) => wallType.toJson()).toList(),
        'floor_types':
            floorTypes.map((floorType) => floorType.toJson()).toList(),
        'roof_types': roofTypes.map((roofType) => roofType.toJson()).toList(),
        'sections': sections.map((section) => section.toJson()).toList(),
        'objects': objects.map((object) => object.toJson()).toList(),
      };
}

@immutable
class RenderSceneLoadResult {
  const RenderSceneLoadResult({
    required this.scene,
    required this.warnings,
    required this.errors,
  });

  final RenderScene? scene;
  final List<String> warnings;
  final List<String> errors;

  bool get hasErrors => errors.isNotEmpty || scene == null;
}

/// Defensive limits for untrusted or accidentally unscoped native payloads.
/// Nearby-level streaming should be used before a scene approaches these
/// limits; rejecting a pathological payload is safer than allocating until
/// Android kills the process.
const int kMaxRenderScenePayloadBytes = 256 * 1024 * 1024;
const int kMaxRenderSceneObjects = 500000;
const int kMaxRenderSceneIndices = 50 * 1000 * 1000;

/// When true, [parseRenderSceneJsonAsync] parses synchronously. Useful in test suites.
bool renderSceneForceSyncParsing = false;

Future<RenderSceneLoadResult> parseRenderSceneJsonAsync(
  String text, {
  String source = 'render_scene.json',
  bool? forceSync,
}) async {
  if (text.length > kMaxRenderScenePayloadBytes) {
    return RenderSceneLoadResult(
      scene: null,
      warnings: const <String>[],
      errors: <String>[
        'RenderScene payload from $source exceeds the ${kMaxRenderScenePayloadBytes ~/ (1024 * 1024)} MiB memory guard. Use nearby-level streaming.',
      ],
    );
  }
  // For small payloads (< 128 KiB) or when forced, parse synchronously
  // to avoid blocking Flutter fakeAsync test event loops.
  if (forceSync == true ||
      renderSceneForceSyncParsing ||
      text.length < 128 * 1024) {
    return parseRenderSceneJson(text, source: source);
  }
  return Isolate.run<RenderSceneLoadResult>(
    () => parseRenderSceneJson(text, source: source),
  );
}

RenderSceneLoadResult parseRenderSceneJson(
  String text, {
  String source = 'render_scene.json',
}) {
  if (text.length > kMaxRenderScenePayloadBytes) {
    return RenderSceneLoadResult(
      scene: null,
      warnings: const <String>[],
      errors: <String>[
        'RenderScene payload from $source exceeds the ${kMaxRenderScenePayloadBytes ~/ (1024 * 1024)} MiB memory guard. Use nearby-level streaming.',
      ],
    );
  }
  dynamic decoded;
  try {
    decoded = jsonDecode(text);
  } catch (error) {
    return RenderSceneLoadResult(
      scene: null,
      warnings: const <String>[],
      errors: <String>['Unable to parse RenderScene JSON from $source: $error'],
    );
  }
  return parseRenderSceneMap(decoded, source: source);
}

RenderSceneLoadResult parseRenderSceneMap(
  dynamic decoded, {
  String source = 'render_scene.json',
}) {
  final warnings = <String>[];
  final errors = <String>[];
  if (decoded is! Map) {
    return RenderSceneLoadResult(
      scene: null,
      warnings: warnings,
      errors: <String>[
        'RenderScene payload from $source must be a JSON object.'
      ],
    );
  }

  final rawObjects = decoded['objects'];
  if (rawObjects is List && rawObjects.length > kMaxRenderSceneObjects) {
    return RenderSceneLoadResult(
      scene: null,
      warnings: const <String>[],
      errors: <String>[
        'RenderScene payload from $source contains ${rawObjects.length} objects, above the $kMaxRenderSceneObjects object memory guard. Use a narrower render scope.',
      ],
    );
  }
  final declaredIndexCount = _toNullableInt(
    decoded['index_count'] ?? decoded['indexCount'],
  );
  if (declaredIndexCount != null &&
      declaredIndexCount > kMaxRenderSceneIndices) {
    return RenderSceneLoadResult(
      scene: null,
      warnings: const <String>[],
      errors: <String>[
        'RenderScene payload from $source declares ${declaredIndexCount ~/ 3} triangles, above the ${kMaxRenderSceneIndices ~/ 3} triangle memory guard.',
      ],
    );
  }
  final objects = <RenderSceneObject>[];
  if (rawObjects is List) {
    for (final entry in rawObjects) {
      objects.add(RenderSceneObject.fromJson(entry, warnings, errors));
    }
  } else {
    warnings.add('RenderScene payload from $source had no object list.');
  }

  final levels = <RenderSceneLevel>[];
  final rawLevels = decoded['levels'];
  if (rawLevels is List) {
    for (final entry in rawLevels) {
      final level = RenderSceneLevel.fromJson(entry);
      if (level != null) {
        levels.add(level);
      } else {
        warnings.add('Skipped a malformed level record in $source.');
      }
    }
  }
  levels.sort((a, b) => a.elevationMeters.compareTo(b.elevationMeters));
  final normalizedLevels = <RenderSceneLevel>[];
  var previousLevelElevation = double.negativeInfinity;
  for (final level in levels) {
    var elevation = level.elevationMeters;
    if (!elevation.isFinite) continue;
    if (elevation <= previousLevelElevation + 1e-6) {
      warnings.add(
          'Adjusted duplicate or descending level elevation for ${level.name} in $source.');
      elevation =
          previousLevelElevation.isFinite ? previousLevelElevation + 3.0 : 0.0;
    }
    normalizedLevels.add(
      RenderSceneLevel(
        levelId: level.levelId,
        name: level.name,
        elevationMeters: elevation,
        defaultWallHeightMeters: level.defaultWallHeightMeters,
      ),
    );
    previousLevelElevation = elevation;
  }

  final materials = <RenderSceneMaterial>[];
  final rawMaterials = decoded['materials'];
  if (rawMaterials is List) {
    for (final entry in rawMaterials) {
      final material = RenderSceneMaterial.fromJson(entry);
      if (material != null) materials.add(material);
    }
  }

  final sections = <RenderSceneSection>[];
  final rawSections = decoded['sections'];
  if (rawSections is List) {
    for (final entry in rawSections) {
      final section = RenderSceneSection.fromJson(entry);
      if (section != null) sections.add(section);
    }
  }

  final wallTypes = <WallTypeDefinition>[];
  final rawWallTypes = decoded['wall_types'] ?? decoded['wallTypes'];
  if (rawWallTypes is List) {
    for (final entry in rawWallTypes) {
      final wallType = WallTypeDefinition.fromJson(entry);
      if (wallType != null) wallTypes.add(wallType);
    }
  }

  final floorTypes = <FloorTypeDefinition>[];
  final rawFloorTypes = decoded['floor_types'] ?? decoded['floorTypes'];
  if (rawFloorTypes is List) {
    for (final entry in rawFloorTypes) {
      final floorType = FloorTypeDefinition.fromJson(entry);
      if (floorType != null) floorTypes.add(floorType);
    }
  }

  final roofTypes = <FloorTypeDefinition>[];
  final rawRoofTypes = decoded['roof_types'] ?? decoded['roofTypes'];
  if (rawRoofTypes is List) {
    for (final entry in rawRoofTypes) {
      final roofType = FloorTypeDefinition.fromJson(entry);
      if (roofType != null) roofTypes.add(roofType);
    }
  }

  final stairTypes = <FloorTypeDefinition>[];
  final rawStairTypes = decoded['stair_types'] ?? decoded['stairTypes'];
  if (rawStairTypes is List) {
    for (final entry in rawStairTypes) {
      final stairType = FloorTypeDefinition.fromJson(entry);
      if (stairType != null) stairTypes.add(stairType);
    }
  }

  final grids = <RenderSceneGridAxis>[];
  final rawGrids = decoded['grids'];
  if (rawGrids is List) {
    for (final entry in rawGrids) {
      final grid = RenderSceneGridAxis.fromJson(entry);
      if (grid != null) grids.add(grid);
    }
  }

  final derivedBounds = RenderSceneBounds.union(
    objects.map((object) => object.bounds),
    fallback: RenderSceneBounds.zero(),
  );
  final kindCounts = <String, int>{};
  var selectableObjectCount = 0;
  var visibleObjectCount = 0;
  var missingGeometryCount = 0;
  var invalidBoundsCount = 0;
  var invalidIndexCount = 0;
  final levelIds = <int>{};
  var vertexCount = 0;
  var indexCount = 0;
  for (final object in objects) {
    kindCounts[object.kindKey] = (kindCounts[object.kindKey] ?? 0) + 1;
    if (object.selectable) {
      selectableObjectCount += 1;
    }
    if (object.visibleByDefault) {
      visibleObjectCount += 1;
    }
    if (!object.mesh.hasGeometry) {
      missingGeometryCount += 1;
    }
    if (!object.bounds.isFinite) {
      invalidBoundsCount += 1;
    }
    invalidIndexCount += object.mesh.invalidIndexCount;
    if (object.levelId != null) {
      levelIds.add(object.levelId!);
    }
    vertexCount += object.mesh.positions.length;
    indexCount += object.mesh.indices.length;
  }

  final sceneVersion = _toNullableInt(decoded['scene_version']) ??
      _toNullableInt(decoded['sceneVersion']) ??
      1;
  final objectCount = _toNullableInt(decoded['object_count']) ??
      _toNullableInt(decoded['objectCount']) ??
      objects.length;
  final rawVertexCount = _toNullableInt(decoded['vertex_count']) ??
      _toNullableInt(decoded['vertexCount']) ??
      vertexCount;
  final rawIndexCount = _toNullableInt(decoded['index_count']) ??
      _toNullableInt(decoded['indexCount']) ??
      indexCount;
  final units = toSceneString(
    decoded['units'],
    fallback: RenderSceneCoordinateContract.units,
  );
  final coordinateSystem = toSceneString(
    decoded['coordinate_system'] ?? decoded['coordinateSystem'],
    fallback: RenderSceneCoordinateContract.coordinateSystem,
  );

  errors.addAll(
    RenderSceneCoordinateContract.issuesFor(
      sceneVersion: sceneVersion,
      sceneUnits: units,
      sceneCoordinateSystem: coordinateSystem,
    ),
  );

  if (objectCount != objects.length) {
    warnings.add(
      'Scene object_count header ($objectCount) differs from parsed object count (${objects.length}) in $source.',
    );
  }
  if (rawVertexCount != vertexCount) {
    warnings.add(
      'Scene vertex_count header ($rawVertexCount) differs from derived vertex count ($vertexCount) in $source.',
    );
  }
  if (rawIndexCount != indexCount) {
    warnings.add(
      'Scene index_count header ($rawIndexCount) differs from derived index count ($indexCount) in $source.',
    );
  }

  final diagnostics = RenderSceneDiagnostics(
    source: source,
    objectCount: objects.length,
    selectableObjectCount: selectableObjectCount,
    visibleObjectCount: visibleObjectCount,
    vertexCount: vertexCount,
    indexCount: indexCount,
    triangleCount: indexCount ~/ 3,
    levelCount: levelIds.length,
    missingGeometryCount: missingGeometryCount,
    invalidBoundsCount: invalidBoundsCount,
    invalidIndexCount: invalidIndexCount,
    kindCounts: kindCounts,
    warnings: warnings,
    errors: errors,
  );

  return RenderSceneLoadResult(
    scene: RenderScene(
      sceneVersion: sceneVersion,
      units: units,
      coordinateSystem: coordinateSystem,
      objectCount: objects.length,
      vertexCount: vertexCount,
      indexCount: indexCount,
      bounds: derivedBounds,
      objects: objects,
      levels: normalizedLevels.isNotEmpty
          ? normalizedLevels
          : _inferLevelsFromObjects(objects),
      materials: materials,
      wallTypes: wallTypes,
      floorTypes: floorTypes,
      roofTypes: roofTypes,
      stairTypes: stairTypes,
      grids: grids,
      sections: sections,
      source: source,
      diagnostics: diagnostics,
    ),
    warnings: warnings,
    errors: errors,
  );
}

List<RenderSceneLevel> _inferLevelsFromObjects(
    List<RenderSceneObject> objects) {
  final levelIds = <int>{};
  final elevationCandidates = <int, List<double>>{};
  for (final object in objects) {
    if (object.levelId != null) {
      levelIds.add(object.levelId!);
      final metadataElevation = object.metadata['level_elevation_meters'] ??
          object.metadata['levelElevationMeters'];
      final explicitElevation = metadataElevation is num
          ? metadataElevation.toDouble()
          : double.tryParse(metadataElevation?.toString() ?? '');
      final candidate = explicitElevation != null && explicitElevation.isFinite
          ? explicitElevation
          : object.bounds.min.z;
      if (candidate.isFinite) {
        elevationCandidates.putIfAbsent(object.levelId!, () => <double>[]).add(
              candidate,
            );
      }
    }
  }
  final sorted = levelIds.toList()..sort();
  if (sorted.isEmpty) {
    return const <RenderSceneLevel>[
      RenderSceneLevel(
        levelId: 1,
        name: 'Level 1',
        elevationMeters: 0.0,
        defaultWallHeightMeters: 3.0,
      ),
    ];
  }
  var previousElevation = double.negativeInfinity;
  final inferred = <RenderSceneLevel>[];
  for (var index = 0; index < sorted.length; index += 1) {
    final levelId = sorted[index];
    final candidates = elevationCandidates[levelId] ?? const <double>[];
    var elevation = candidates.isEmpty
        ? index * 3.0
        : candidates.reduce((left, right) => left < right ? left : right);
    if (!elevation.isFinite || elevation <= previousElevation + 1e-6) {
      elevation =
          previousElevation.isFinite ? previousElevation + 3.0 : index * 3.0;
    }
    previousElevation = elevation;
    inferred.add(
      RenderSceneLevel(
        levelId: levelId,
        name: 'Level $levelId',
        elevationMeters: elevation,
        defaultWallHeightMeters: 3.0,
      ),
    );
  }
  return inferred;
}

String normalizeSceneKind(String value) {
  return BimElementKindCatalog.normalizeKind(value);
}

String prettySceneKind(String value) {
  return BimElementKindCatalog.displayName(value);
}

String toSceneString(Object? value, {required String fallback}) {
  if (value is String && value.isNotEmpty) {
    return value;
  }
  return fallback;
}

int? _toNullableInt(Object? value) {
  if (value is int) {
    return value;
  }
  if (value is num && value.isFinite) {
    return value.toInt();
  }
  if (value is String) {
    return int.tryParse(value);
  }
  return null;
}

RenderSceneBounds _boundsFromPositions(List<RenderScenePoint> points) {
  if (points.isEmpty) {
    return RenderSceneBounds.zero();
  }
  var minX = points.first.x;
  var minY = points.first.y;
  var minZ = points.first.z;
  var maxX = points.first.x;
  var maxY = points.first.y;
  var maxZ = points.first.z;
  for (final point in points.skip(1)) {
    if (point.x < minX) minX = point.x;
    if (point.y < minY) minY = point.y;
    if (point.z < minZ) minZ = point.z;
    if (point.x > maxX) maxX = point.x;
    if (point.y > maxY) maxY = point.y;
    if (point.z > maxZ) maxZ = point.z;
  }
  return RenderSceneBounds(
    min: RenderScenePoint(x: minX, y: minY, z: minZ),
    max: RenderScenePoint(x: maxX, y: maxY, z: maxZ),
  );
}

@immutable
class RenderSceneGridAxis {
  const RenderSceneGridAxis({
    required this.id,
    required this.tag,
    required this.start,
    required this.end,
    this.isSecondary = false,
  });

  final String id;
  final String tag;
  final RenderScenePoint start;
  final RenderScenePoint end;
  final bool isSecondary;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'tag': tag,
        'start': start.toJson(),
        'end': end.toJson(),
        'is_secondary': isSecondary,
      };

  static RenderSceneGridAxis? fromJson(dynamic json) {
    if (json is! Map) return null;
    final id = json['id']?.toString();
    final tag = json['tag']?.toString();
    final start = RenderScenePoint.fromJson(json['start']);
    final end = RenderScenePoint.fromJson(json['end']);
    if (id == null || tag == null || start == null || end == null) return null;
    return RenderSceneGridAxis(
      id: id,
      tag: tag,
      start: start,
      end: end,
      isSecondary: json['is_secondary'] == true || json['isSecondary'] == true,
    );
  }
}

List<RenderSceneGridAxis> deriveBuildingGrids(RenderScene scene) {
  final walls = scene.objects.where((o) => o.kindKey == 'wall').toList();
  if (walls.isEmpty) {
    if (!scene.bounds.isFinite ||
        (scene.bounds.width <= 0 && scene.bounds.depth <= 0)) {
      return const <RenderSceneGridAxis>[];
    }
    final minX = scene.bounds.min.x;
    final maxX = scene.bounds.max.x;
    final minY = scene.bounds.min.y;
    final maxY = scene.bounds.max.y;
    const pad = 1.6;
    return <RenderSceneGridAxis>[
      RenderSceneGridAxis(
        id: 'grid-u-1',
        tag: '1',
        start: RenderScenePoint(x: minX, y: minY - pad, z: 0),
        end: RenderScenePoint(x: minX, y: maxY + pad, z: 0),
      ),
      RenderSceneGridAxis(
        id: 'grid-u-2',
        tag: '2',
        start: RenderScenePoint(x: maxX, y: minY - pad, z: 0),
        end: RenderScenePoint(x: maxX, y: maxY + pad, z: 0),
      ),
      RenderSceneGridAxis(
        id: 'grid-v-A',
        tag: 'A',
        start: RenderScenePoint(x: minX - pad, y: minY, z: 0),
        end: RenderScenePoint(x: maxX + pad, y: minY, z: 0),
      ),
      RenderSceneGridAxis(
        id: 'grid-v-B',
        tag: 'B',
        start: RenderScenePoint(x: minX - pad, y: maxY, z: 0),
        end: RenderScenePoint(x: maxX + pad, y: maxY, z: 0),
      ),
    ];
  }

  final rawX = <double>[];
  final rawY = <double>[];

  var bMinX = double.infinity;
  var bMaxX = double.negativeInfinity;
  var bMinY = double.infinity;
  var bMaxY = double.negativeInfinity;

  for (final wall in walls) {
    bMinX = math.min(bMinX, wall.bounds.min.x);
    bMaxX = math.max(bMaxX, wall.bounds.max.x);
    bMinY = math.min(bMinY, wall.bounds.min.y);
    bMaxY = math.max(bMaxY, wall.bounds.max.y);

    final w = wall.bounds.width;
    final d = wall.bounds.depth;
    final maxDim = math.max(w, d);
    // Ignore short decorative slats, fence pickets, or small curbstones (< 1.6m)
    // when determining primary building grid axes.
    if (maxDim < 1.6) continue;

    if (d >= w) {
      rawX.add(wall.bounds.center.x);
    } else {
      rawY.add(wall.bounds.center.y);
    }
  }

  if (rawX.isEmpty) {
    rawX.add(bMinX);
    rawX.add(bMaxX);
  }
  if (rawY.isEmpty) {
    rawY.add(bMinY);
    rawY.add(bMaxY);
  }

  List<double> clusterCoordinates(List<double> values) {
    values.sort();
    final clusters = <double>[];
    for (final v in values) {
      if (clusters.isEmpty || (v - clusters.last).abs() > 0.45) {
        clusters.add(v);
      }
    }
    return clusters;
  }

  final clusterX = clusterCoordinates(rawX);
  final clusterY = clusterCoordinates(rawY);

  const pad = 1.8;
  final extMinX = bMinX - pad;
  final extMaxX = bMaxX + pad;
  final extMinY = bMinY - pad;
  final extMaxY = bMaxY + pad;

  final result = <RenderSceneGridAxis>[];

  for (var i = 0; i < clusterX.length; i++) {
    final x = clusterX[i];
    result.add(
      RenderSceneGridAxis(
        id: 'grid-u-${i + 1}',
        tag: '${i + 1}',
        start: RenderScenePoint(x: x, y: extMinY, z: 0),
        end: RenderScenePoint(x: x, y: extMaxY, z: 0),
      ),
    );
  }

  for (var i = 0; i < clusterY.length; i++) {
    final y = clusterY[i];
    final letterCode = 'A'.codeUnitAt(0) + i;
    final tag = String.fromCharCode(
        letterCode <= 'Z'.codeUnitAt(0) ? letterCode : 'Z'.codeUnitAt(0));
    result.add(
      RenderSceneGridAxis(
        id: 'grid-v-$tag',
        tag: tag,
        start: RenderScenePoint(x: extMinX, y: y, z: 0),
        end: RenderScenePoint(x: extMaxX, y: y, z: 0),
      ),
    );
  }

  return result;
}
