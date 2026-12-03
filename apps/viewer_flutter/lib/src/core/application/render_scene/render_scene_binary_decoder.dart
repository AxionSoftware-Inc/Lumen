part of 'render_scene_models.dart';

Future<RenderSceneLoadResult> parseRenderSceneBinaryAsync(
  Uint8List bytes, {
  String source = 'render_scene.bin',
  bool? forceSync,
}) async {
  if (bytes.length > kMaxRenderScenePayloadBytes) {
    return RenderSceneLoadResult(
      scene: null,
      warnings: const <String>[],
      errors: <String>[
        'RenderScene binary payload from $source exceeds the ${kMaxRenderScenePayloadBytes ~/ (1024 * 1024)} MiB memory guard. Use nearby-level streaming.',
      ],
    );
  }
  if (forceSync == true ||
      renderSceneForceSyncParsing ||
      bytes.length < 128 * 1024) {
    return parseRenderSceneBinary(bytes, source: source);
  }
  return Isolate.run<RenderSceneLoadResult>(
    () => parseRenderSceneBinary(bytes, source: source),
  );
}

RenderSceneLoadResult parseRenderSceneBinary(
  Uint8List bytes, {
  String source = 'render_scene.bin',
}) {
  if (bytes.length > kMaxRenderScenePayloadBytes) {
    return RenderSceneLoadResult(
      scene: null,
      warnings: const <String>[],
      errors: <String>[
        'RenderScene binary payload from $source exceeds the ${kMaxRenderScenePayloadBytes ~/ (1024 * 1024)} MiB memory guard. Use nearby-level streaming.',
      ],
    );
  }
  try {
    final reader = _BinaryReader(bytes);
    if (bytes.length < 8 ||
        reader.readUint8() != 0x54 || // 'T'
        reader.readUint8() != 0x42 || // 'B'
        reader.readUint8() != 0x45 || // 'E'
        reader.readUint8() != 0x42) {
      // 'B'
      return RenderSceneLoadResult(
        scene: null,
        warnings: const <String>[],
        errors: <String>['Invalid RenderScene binary magic header in $source.'],
      );
    }
    final formatVersion = reader.readUint32();
    if (formatVersion != 1) {
      return RenderSceneLoadResult(
        scene: null,
        warnings: const <String>[],
        errors: <String>[
          'Unsupported RenderScene binary format version $formatVersion in $source.',
        ],
      );
    }

    final warnings = <String>[];
    final errors = <String>[];

    final sceneVersion = reader.readUint32();
    final units = reader.readString();
    final coordinateSystem = reader.readString();
    final declaredObjectCount = reader.readUint64();
    reader.readUint64(); // declared vertex_count
    final declaredIndexCount = reader.readUint64();

    if (declaredObjectCount > kMaxRenderSceneObjects) {
      return RenderSceneLoadResult(
        scene: null,
        warnings: const <String>[],
        errors: <String>[
          'RenderScene payload from $source declares $declaredObjectCount objects, above the $kMaxRenderSceneObjects object memory guard.',
        ],
      );
    }
    if (declaredIndexCount > kMaxRenderSceneIndices) {
      return RenderSceneLoadResult(
        scene: null,
        warnings: const <String>[],
        errors: <String>[
          'RenderScene payload from $source declares ${declaredIndexCount ~/ 3} triangles, above the ${kMaxRenderSceneIndices ~/ 3} triangle memory guard.',
        ],
      );
    }

    // Levels
    final levelCount = reader.readUint32();
    final levels = <RenderSceneLevel>[];
    for (var i = 0; i < levelCount; i++) {
      final levelId = reader.readUint64();
      final name = reader.readString();
      final elevationMeters = reader.readFloat64();
      final defaultWallHeightMeters = reader.readFloat64();
      levels.add(
        RenderSceneLevel(
          levelId: levelId,
          name: name.isNotEmpty ? name : 'Level $levelId',
          elevationMeters: elevationMeters.isFinite ? elevationMeters : 0.0,
          defaultWallHeightMeters: defaultWallHeightMeters.isFinite
              ? defaultWallHeightMeters
              : 3.0,
        ),
      );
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

    // Materials
    final materialCount = reader.readUint32();
    final materials = <RenderSceneMaterial>[];
    for (var i = 0; i < materialCount; i++) {
      final id = reader.readUint64();
      final name = reader.readString();
      final category = reader.readInt32().toString();
      final displayColor = reader.readString();
      if (id != 0) {
        materials.add(
          RenderSceneMaterial(
            id: id,
            name: name.isNotEmpty ? name : 'Material $id',
            category: category.isNotEmpty ? category : 'generic',
            displayColor: displayColor.isNotEmpty ? displayColor : '#B0B7C3',
          ),
        );
      }
    }

    // Wall types
    final wallTypeCount = reader.readUint32();
    final wallTypes = <WallTypeDefinition>[];
    for (var i = 0; i < wallTypeCount; i++) {
      final id = reader.readUint64();
      final name = reader.readString();
      final categoryStr = reader.readString().toLowerCase();
      final totalThickness = reader.readFloat64();
      final coreStartLayer = reader.readInt32();
      final coreEndLayer = reader.readInt32();
      final layers = _readBinaryLayers(reader);
      if (id != 0) {
        wallTypes.add(
          WallTypeDefinition(
            id: id,
            name: name.trim().isNotEmpty ? name : 'Wall type $id',
            category: switch (categoryStr) {
              'interior' => WallTypeCategory.interior,
              'exterior' => WallTypeCategory.exterior,
              _ => WallTypeCategory.generic,
            },
            totalThicknessMeters: totalThickness,
            layers: layers,
            coreStartLayer: coreStartLayer,
            coreEndLayer: coreEndLayer,
          ),
        );
      }
    }

    // Floor, roof, stair types
    final floorTypes = _readBinarySurfaceTypes(reader, fallbackPrefix: 'Floor type');
    final roofTypes = _readBinarySurfaceTypes(reader, fallbackPrefix: 'Roof type');
    final stairTypes = _readBinarySurfaceTypes(reader, fallbackPrefix: 'Stair type');

    // Sections
    final sectionCount = reader.readUint32();
    final sections = <RenderSceneSection>[];
    for (var i = 0; i < sectionCount; i++) {
      final name = reader.readString();
      final startX = reader.readFloat64();
      final startY = reader.readFloat64();
      final endX = reader.readFloat64();
      final endY = reader.readFloat64();
      sections.add(
        RenderSceneSection(
          name: name.isNotEmpty ? name : 'Section',
          start: RenderScenePoint(x: startX, y: startY, z: 0.0),
          end: RenderScenePoint(x: endX, y: endY, z: 0.0),
        ),
      );
    }

    // Objects
    final objectCount = reader.readUint32();
    if (objectCount > kMaxRenderSceneObjects) {
      return RenderSceneLoadResult(
        scene: null,
        warnings: const <String>[],
        errors: <String>[
          'RenderScene payload from $source contains $objectCount objects, above the $kMaxRenderSceneObjects object memory guard.',
        ],
      );
    }
    final rawObjects = List<RenderSceneObject>.generate(objectCount, (_) {
      final elementId = reader.readUint64();
      final kind = reader.readString();
      final levelId = reader.readUint64();
      final selectable = reader.readUint8() != 0;
      final visibleByDefault = reader.readUint8() != 0;
      final revision = reader.readUint64();
      final materialCategory = reader.readString();

      final minX = reader.readFloat64();
      final minY = reader.readFloat64();
      final minZ = reader.readFloat64();
      final maxX = reader.readFloat64();
      final maxY = reader.readFloat64();
      final maxZ = reader.readFloat64();
      final bounds = RenderSceneBounds(
        min: RenderScenePoint(x: minX, y: minY, z: minZ),
        max: RenderScenePoint(x: maxX, y: maxY, z: maxZ),
      );

      final featureEdgeCount = reader.readUint32();
      final featureEdges = featureEdgeCount == 0
          ? const <RenderSceneFeatureEdge>[]
          : List<RenderSceneFeatureEdge>.generate(featureEdgeCount, (_) {
              final roleCode = reader.readUint8();
              final sx = reader.readFloat64();
              final sy = reader.readFloat64();
              final sz = reader.readFloat64();
              final ex = reader.readFloat64();
              final ey = reader.readFloat64();
              final ez = reader.readFloat64();
              return RenderSceneFeatureEdge(
                role: roleCode == 1 ? 'opening_contour' : 'silhouette',
                start: RenderScenePoint(x: sx, y: sy, z: sz),
                end: RenderScenePoint(x: ex, y: ey, z: ez),
              );
            }, growable: false);

      final metadataCount = reader.readUint32();
      final metadata = <String, Object?>{};
      for (var m = 0; m < metadataCount; m++) {
        final key = reader.readString();
        final value = reader.readString();
        metadata[key] = value;
      }

      // Mesh
      final posCount = reader.readUint32();
      final flatPositions = Float32List(posCount * 3);
      final positions = List<RenderScenePoint>.generate(posCount, (p) {
        final x = reader.readFloat64();
        final y = reader.readFloat64();
        final z = reader.readFloat64();
        flatPositions[p * 3] = x;
        flatPositions[p * 3 + 1] = y;
        flatPositions[p * 3 + 2] = z;
        return RenderScenePoint(x: x, y: y, z: z);
      }, growable: false);

      final idxCount = reader.readUint32();
      final indices = Int32List(idxCount);
      var invalidIndices = 0;
      for (var idx = 0; idx < idxCount; idx++) {
        final val = reader.readUint32();
        if (val >= posCount) invalidIndices++;
        indices[idx] = val;
      }

      final triMatCount = reader.readUint32();
      final triMaterialIds = triMatCount == 0
          ? const <int>[]
          : List<int>.generate(
              triMatCount,
              (_) => reader.readUint32(),
              growable: false,
            );

      final hasNormals = reader.readUint8() != 0;
      List<RenderScenePoint>? normals;
      if (hasNormals) {
        final normalCount = reader.readUint32();
        normals = List<RenderScenePoint>.generate(normalCount, (_) {
          final nx = reader.readFloat64();
          final ny = reader.readFloat64();
          final nz = reader.readFloat64();
          return RenderScenePoint(x: nx, y: ny, z: nz);
        }, growable: false);
      }

      final phaseDemolished = metadata['Phase Demolished'] ??
          metadata['property.Phase Demolished'] ??
          metadata['phase_demolished'];
      final isDemolished = phaseDemolished != null &&
          phaseDemolished.toString().trim().isNotEmpty &&
          phaseDemolished.toString().trim().toLowerCase() != 'none';

      final arvelaType =
          metadata['arvela_type']?.toString().toLowerCase() ?? '';
      final resolvedKind = arvelaType == 'room'
          ? 'Room'
          : (kind.isNotEmpty ? kind : 'Unknown');

      return RenderSceneObject(
        elementId: elementId == 0 ? null : elementId,
        kind: resolvedKind,
        levelId: levelId == 0 ? null : levelId,
        selectable: selectable,
        visibleByDefault: isDemolished ? false : visibleByDefault,
        revision: revision,
        bounds: bounds.isFinite ? bounds : RenderSceneBounds.zero(),
        mesh: RenderSceneMesh(
          positions: positions,
          indices: indices,
          normals: normals,
          triangleMaterialIds: triMaterialIds,
          invalidIndexCount: invalidIndices,
          flatPositionsCached: flatPositions,
        ),
        materialCategory:
            materialCategory.isNotEmpty ? materialCategory : 'generic',
        metadata: metadata,
        featureEdges: featureEdges,
      );
    }, growable: false);

    final extractedGrids = <RenderSceneGridAxis>[];
    final filteredObjects = <RenderSceneObject>[];
    for (final obj in rawObjects) {
      final arvelaType =
          obj.metadata['arvela_type']?.toString().toLowerCase() ?? '';
      if (arvelaType == 'grid') {
        final sx = double.tryParse(obj.metadata['start_x']?.toString() ?? '');
        final sy = double.tryParse(obj.metadata['start_y']?.toString() ?? '');
        final ex = double.tryParse(obj.metadata['end_x']?.toString() ?? '');
        final ey = double.tryParse(obj.metadata['end_y']?.toString() ?? '');
        final tag = obj.metadata['tag']?.toString() ??
            obj.metadata['element_name']?.toString() ??
            '';
        if (sx != null && sy != null && ex != null && ey != null && tag.isNotEmpty) {
          extractedGrids.add(
            RenderSceneGridAxis(
              id: 'revit_grid_${obj.elementId ?? extractedGrids.length}',
              tag: tag,
              start: RenderScenePoint(x: sx, y: sy, z: 0.0),
              end: RenderScenePoint(x: ex, y: ey, z: 0.0),
            ),
          );
        }
        continue;
      }
      if (arvelaType == 'section') {
        final sx = double.tryParse(obj.metadata['start_x']?.toString() ?? '');
        final sy = double.tryParse(obj.metadata['start_y']?.toString() ?? '');
        final ex = double.tryParse(obj.metadata['end_x']?.toString() ?? '');
        final ey = double.tryParse(obj.metadata['end_y']?.toString() ?? '');
        final sName = obj.metadata['element_name']?.toString() ??
            obj.metadata['name']?.toString() ??
            'Section';
        if (sx != null && sy != null && ex != null && ey != null) {
          sections.add(
            RenderSceneSection(
              name: sName,
              start: RenderScenePoint(x: sx, y: sy, z: 0.0),
              end: RenderScenePoint(x: ex, y: ey, z: 0.0),
            ),
          );
        }
        continue;
      }
      if (arvelaType == 'floor_plan' ||
          arvelaType == 'elevation' ||
          arvelaType == 'view_3d' ||
          arvelaType == 'sheet') {
        continue;
      }
      filteredObjects.add(obj);
    }
    final objects = List<RenderSceneObject>.unmodifiable(filteredObjects);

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
      if (object.selectable) selectableObjectCount += 1;
      if (object.visibleByDefault) visibleObjectCount += 1;
      if (!object.mesh.hasGeometry) missingGeometryCount += 1;
      if (!object.bounds.isFinite) invalidBoundsCount += 1;
      invalidIndexCount += object.mesh.invalidIndexCount;
      if (object.levelId != null) levelIds.add(object.levelId!);
      vertexCount += object.mesh.positions.length;
      indexCount += object.mesh.indices.length;
    }

    final resolvedUnits =
        units.isNotEmpty ? units : RenderSceneCoordinateContract.units;
    final resolvedCoordinateSystem = coordinateSystem.isNotEmpty
        ? coordinateSystem
        : RenderSceneCoordinateContract.coordinateSystem;

    errors.addAll(
      RenderSceneCoordinateContract.issuesFor(
        sceneVersion: sceneVersion,
        sceneUnits: resolvedUnits,
        sceneCoordinateSystem: resolvedCoordinateSystem,
      ),
    );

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
        units: resolvedUnits,
        coordinateSystem: resolvedCoordinateSystem,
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
        grids: List<RenderSceneGridAxis>.unmodifiable(extractedGrids),
        sections: sections,
        source: source,
        diagnostics: diagnostics,
      ),
      warnings: warnings,
      errors: errors,
    );
  } catch (error) {
    return RenderSceneLoadResult(
      scene: null,
      warnings: const <String>[],
      errors: <String>['Unable to parse RenderScene binary from $source: $error'],
    );
  }
}

List<AssemblyLayerDefinition> _readBinaryLayers(_BinaryReader reader) {
  final count = reader.readUint32();
  final layers = <AssemblyLayerDefinition>[];
  for (var i = 0; i < count; i++) {
    final materialId = reader.readUint64();
    final thickness = reader.readFloat64();
    final fnIndex = reader.readInt32();
    final priority = reader.readInt32();
    final structural = reader.readUint8() != 0;
    final sideIndex = reader.readInt32();
    final wrapsOpenings = reader.readUint8() != 0;
    final wrapsEnds = reader.readUint8() != 0;
    layers.add(
      AssemblyLayerDefinition(
        materialId: materialId,
        thicknessMeters: thickness,
        function: fnIndex >= 0 && fnIndex < AssemblyLayerFunction.values.length
            ? AssemblyLayerFunction.values[fnIndex]
            : AssemblyLayerFunction.generic,
        priority: priority,
        structural: structural,
        side: sideIndex >= 0 && sideIndex < AssemblyLayerSide.values.length
            ? AssemblyLayerSide.values[sideIndex]
            : AssemblyLayerSide.unspecified,
        wrapsOpenings: wrapsOpenings,
        wrapsEnds: wrapsEnds,
      ),
    );
  }
  return List<AssemblyLayerDefinition>.unmodifiable(layers);
}

List<FloorTypeDefinition> _readBinarySurfaceTypes(
  _BinaryReader reader, {
  required String fallbackPrefix,
}) {
  final count = reader.readUint32();
  final list = <FloorTypeDefinition>[];
  for (var i = 0; i < count; i++) {
    final id = reader.readUint64();
    final name = reader.readString();
    final surfaceKey = reader.readString();
    final totalThickness = reader.readFloat64();
    final coreStartLayer = reader.readInt32();
    final coreEndLayer = reader.readInt32();
    final layers = _readBinaryLayers(reader);
    if (id != 0) {
      final resolvedName = name.trim().isNotEmpty ? name : '$fallbackPrefix $id';
      final keySource =
          (surfaceKey.isNotEmpty ? surfaceKey : resolvedName).toLowerCase();
      final surfaceKind = keySource.contains('asphalt') || keySource.contains('bitumen')
          ? FloorSurfaceKind.asphalt
          : (keySource.contains('wood') ||
                  keySource.contains('timber') ||
                  keySource.contains('parquet') ||
                  keySource.contains('oak'))
              ? FloorSurfaceKind.wood
              : (keySource.contains('grass') ||
                      keySource.contains('lawn') ||
                      keySource.contains('turf'))
                  ? FloorSurfaceKind.grass
                  : (keySource.contains('paving') ||
                          keySource.contains('paver') ||
                          keySource.contains('tile') ||
                          keySource.contains('brick') ||
                          keySource.contains('stone') ||
                          keySource.contains('cobble'))
                      ? FloorSurfaceKind.paving
                      : keySource.contains('concrete') || keySource.contains('slab')
                          ? FloorSurfaceKind.concrete
                          : FloorSurfaceKind.generic;
      list.add(
        FloorTypeDefinition(
          id: id,
          name: resolvedName,
          surfaceKind: surfaceKind,
          totalThicknessMeters: totalThickness,
          layers: layers,
          coreStartLayer: coreStartLayer,
          coreEndLayer: coreEndLayer,
        ),
      );
    }
  }
  return list;
}

final class _BinaryReader {
  _BinaryReader(this.bytes)
      : data = ByteData.sublistView(bytes);

  final Uint8List bytes;
  final ByteData data;
  int offset = 0;

  int readUint8() {
    final v = data.getUint8(offset);
    offset += 1;
    return v;
  }

  int readInt32() {
    final v = data.getInt32(offset, Endian.little);
    offset += 4;
    return v;
  }

  int readUint32() {
    final v = data.getUint32(offset, Endian.little);
    offset += 4;
    return v;
  }

  int readUint64() {
    final v = data.getUint64(offset, Endian.little);
    offset += 8;
    return v;
  }

  double readFloat64() {
    final v = data.getFloat64(offset, Endian.little);
    offset += 8;
    return v;
  }

  String readString() {
    final length = readUint32();
    if (length == 0) return '';
    final slice = Uint8List.sublistView(bytes, offset, offset + length);
    offset += length;
    return utf8.decode(slice, allowMalformed: true);
  }
}
