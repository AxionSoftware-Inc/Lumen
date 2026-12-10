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
    final importedSheets = <RenderSceneImportedSheet>[];
    final importedCameras = <RenderSceneImportedCamera>[];
    final importedSchedules = <RenderSceneImportedSchedule>[];
    final importedFloorPlans = <RenderSceneImportedFloorPlan>[];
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
      if (arvelaType == 'view_3d') {
        final ex = double.tryParse(obj.metadata['eye_x']?.toString() ?? '');
        final ey = double.tryParse(obj.metadata['eye_y']?.toString() ?? '');
        final ez = double.tryParse(obj.metadata['eye_z']?.toString() ?? '');
        final fx = double.tryParse(obj.metadata['forward_x']?.toString() ?? '');
        final fy = double.tryParse(obj.metadata['forward_y']?.toString() ?? '');
        final fz = double.tryParse(obj.metadata['forward_z']?.toString() ?? '');
        if (ex != null &&
            ey != null &&
            ez != null &&
            fx != null &&
            fy != null &&
            fz != null) {
          final ux = double.tryParse(obj.metadata['up_x']?.toString() ?? '') ?? 0.0;
          final uy = double.tryParse(obj.metadata['up_y']?.toString() ?? '') ?? 0.0;
          final uz = double.tryParse(obj.metadata['up_z']?.toString() ?? '') ?? 1.0;
          final name = obj.metadata['element_name']?.toString() ??
              obj.metadata['name']?.toString() ??
              '3D View';
          final revitId = obj.metadata['revit_id']?.toString() ??
              '${obj.elementId ?? importedCameras.length}';
          final isPerspective =
              obj.metadata['is_perspective']?.toString().toLowerCase() == 'true';
          RenderSceneBounds? sectionBox;
          if (obj.metadata['section_box_active']?.toString().toLowerCase() ==
              'true') {
            final sbMinX =
                double.tryParse(obj.metadata['sb_min_x']?.toString() ?? '');
            final sbMinY =
                double.tryParse(obj.metadata['sb_min_y']?.toString() ?? '');
            final sbMinZ =
                double.tryParse(obj.metadata['sb_min_z']?.toString() ?? '');
            final sbMaxX =
                double.tryParse(obj.metadata['sb_max_x']?.toString() ?? '');
            final sbMaxY =
                double.tryParse(obj.metadata['sb_max_y']?.toString() ?? '');
            final sbMaxZ =
                double.tryParse(obj.metadata['sb_max_z']?.toString() ?? '');
            if (sbMinX != null &&
                sbMinY != null &&
                sbMinZ != null &&
                sbMaxX != null &&
                sbMaxY != null &&
                sbMaxZ != null) {
              sectionBox = RenderSceneBounds(
                min: RenderScenePoint(x: sbMinX, y: sbMinY, z: sbMinZ),
                max: RenderScenePoint(x: sbMaxX, y: sbMaxY, z: sbMaxZ),
              );
            }
          }
          importedCameras.add(
            RenderSceneImportedCamera(
              id: 'camera-revit-$revitId',
              revitId: revitId,
              name: name,
              isPerspective: isPerspective,
              eye: RenderScenePoint(x: ex, y: ey, z: ez),
              forward: RenderScenePoint(x: fx, y: fy, z: fz),
              up: RenderScenePoint(x: ux, y: uy, z: uz),
              sectionBox: sectionBox,
            ),
          );
        }
        continue;
      }
      if (arvelaType == 'sheet') {
        final number = obj.metadata['sheet_number']?.toString().trim() ?? '';
        final title = obj.metadata['sheet_name']?.toString().trim() ?? '';
        final fallbackName = obj.metadata['element_name']?.toString() ??
            obj.metadata['name']?.toString() ??
            'Sheet';
        final widthMm =
            double.tryParse(obj.metadata['width_mm']?.toString() ?? '') ?? 841.0;
        final heightMm =
            double.tryParse(obj.metadata['height_mm']?.toString() ?? '') ?? 594.0;
        final revitId = obj.metadata['revit_id']?.toString() ??
            '${obj.elementId ?? importedSheets.length}';
        final rawViewports = obj.metadata['viewports']?.toString() ?? '';
        final parsedViewports = <RenderSceneImportedSheetViewport>[];
        if (rawViewports.isNotEmpty) {
          for (final entry in rawViewports.split(';')) {
            if (entry.trim().isEmpty) continue;
            final parts = entry.split('|');
            if (parts.length < 8) continue;
            final cxMm = double.tryParse(parts[3]);
            final cyMm = double.tryParse(parts[4]);
            final wMm = double.tryParse(parts[5]);
            final hMm = double.tryParse(parts[6]);
            if (cxMm == null || cyMm == null || wMm == null || hMm == null) {
              continue;
            }
            parsedViewports.add(
              RenderSceneImportedSheetViewport(
                viewId: parts[0],
                viewName: parts[1],
                viewType: parts[2],
                centerXMm: cxMm,
                centerYMm: cyMm,
                widthMm: wMm,
                heightMm: hMm,
                scaleDenominator: (int.tryParse(parts[7]) ?? 100).clamp(1, 5000),
                detailNumber: parts.length >= 9 && parts[8].trim().isNotEmpty
                    ? parts[8].trim()
                    : null,
              ),
            );
          }
        }
        importedSheets.add(
          RenderSceneImportedSheet(
            id: 'sheet-revit-$revitId',
            number: number.isNotEmpty ? number : 'R${importedSheets.length + 1}',
            name: title.isNotEmpty ? title : fallbackName,
            widthMm: widthMm > 10.0 ? widthMm : 841.0,
            heightMm: heightMm > 10.0 ? heightMm : 594.0,
            drawnBy: obj.metadata['drawn_by']?.toString().trim() ?? '',
            checkedBy: obj.metadata['checked_by']?.toString().trim() ?? '',
            approvedBy: obj.metadata['approved_by']?.toString().trim() ?? '',
            issueDate: obj.metadata['issue_date']?.toString().trim() ?? '',
            viewports: List<RenderSceneImportedSheetViewport>.unmodifiable(
              parsedViewports,
            ),
          ),
        );
        continue;
      }
      if (arvelaType == 'schedule') {
        final name = obj.metadata['schedule_name']?.toString() ??
            obj.metadata['element_name']?.toString() ??
            'Schedule';
        final cat =
            obj.metadata['schedule_category']?.toString() ?? 'Multi-Category';
        final revitId = obj.metadata['revit_id']?.toString() ??
            '${obj.elementId ?? importedSchedules.length}';
        var headers = const <String>[];
        var rows = const <List<String>>[];
        try {
          final rawH = obj.metadata['headers_json']?.toString() ?? '';
          if (rawH.isNotEmpty) {
            final decoded = jsonDecode(rawH);
            if (decoded is List) {
              headers = List<String>.unmodifiable(
                decoded.map((e) => e?.toString() ?? ''),
              );
            }
          }
          final rawR = obj.metadata['rows_json']?.toString() ?? '';
          if (rawR.isNotEmpty) {
            final decoded = jsonDecode(rawR);
            if (decoded is List) {
              rows = List<List<String>>.unmodifiable(
                decoded.whereType<List>().map(
                      (r) => List<String>.unmodifiable(
                        r.map((c) => c?.toString() ?? ''),
                      ),
                    ),
              );
            }
          }
        } catch (_) {}
        if (headers.isNotEmpty || rows.isNotEmpty) {
          importedSchedules.add(
            RenderSceneImportedSchedule(
              id: 'schedule-revit-$revitId',
              name: name,
              category: cat,
              headers: headers,
              rows: rows,
            ),
          );
        }
        continue;
      }
      if (arvelaType == 'floor_plan' || arvelaType == 'elevation') {
        final revitId = obj.metadata['revit_id']?.toString() ?? '';
        final name = obj.metadata['element_name']?.toString() ??
            obj.metadata['name']?.toString() ??
            'Floor Plan';
        final viewType = obj.metadata['view_type']?.toString() ?? 'FloorPlan';
        final scale = int.tryParse(obj.metadata['scale']?.toString() ?? '') ?? 100;
        final cMinX =
            double.tryParse(obj.metadata['crop_min_x']?.toString() ?? '');
        final cMinY =
            double.tryParse(obj.metadata['crop_min_y']?.toString() ?? '');
        final cMaxX =
            double.tryParse(obj.metadata['crop_max_x']?.toString() ?? '');
        final cMaxY =
            double.tryParse(obj.metadata['crop_max_y']?.toString() ?? '');
        RenderSceneBounds? cropBounds;
        if (cMinX != null &&
            cMinY != null &&
            cMaxX != null &&
            cMaxY != null &&
            (cMaxX - cMinX).abs() > 0.1 &&
            (cMaxY - cMinY).abs() > 0.1) {
          cropBounds = RenderSceneBounds(
            min: RenderScenePoint(x: cMinX, y: cMinY, z: -10.0),
            max: RenderScenePoint(x: cMaxX, y: cMaxY, z: 50.0),
          );
        }
        importedFloorPlans.add(
          RenderSceneImportedFloorPlan(
            revitId: revitId,
            name: name,
            viewType: viewType,
            levelId: obj.levelId,
            scaleDenominator: scale.clamp(1, 5000),
            cropBounds: cropBounds,
          ),
        );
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

    final hydratedWallTypes = wallTypes.isNotEmpty
        ? wallTypes
        : _hydrateWallTypesFromObjects(objects);
    final hydratedFloorTypes = floorTypes.isNotEmpty
        ? floorTypes
        : _hydrateSurfaceTypesFromObjects(objects, kindKey: 'floor');
    final hydratedRoofTypes = roofTypes.isNotEmpty
        ? roofTypes
        : _hydrateSurfaceTypesFromObjects(objects, kindKey: 'roof');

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
        wallTypes: hydratedWallTypes,
        floorTypes: hydratedFloorTypes,
        roofTypes: hydratedRoofTypes,
        stairTypes: stairTypes,
        grids: List<RenderSceneGridAxis>.unmodifiable(extractedGrids),
        sections: sections,
        importedSheets:
            List<RenderSceneImportedSheet>.unmodifiable(importedSheets),
        importedCameras:
            List<RenderSceneImportedCamera>.unmodifiable(importedCameras),
        importedSchedules:
            List<RenderSceneImportedSchedule>.unmodifiable(importedSchedules),
        importedFloorPlans:
            List<RenderSceneImportedFloorPlan>.unmodifiable(importedFloorPlans),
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

List<AssemblyLayerDefinition> _parseCompoundLayersMeta(String raw) {
  final layers = <AssemblyLayerDefinition>[];
  for (final entry in raw.split(';')) {
    if (entry.trim().isEmpty) continue;
    final parts = entry.split('|');
    if (parts.length < 3) continue;
    final thickMm = double.tryParse(parts[2].trim()) ?? 0.0;
    if (thickMm <= 0.0) continue;
    final fnLower = parts[0].trim().toLowerCase();
    final fn = switch (fnLower) {
      var s when s.contains('structure') || s.contains('core') =>
        AssemblyLayerFunction.core,
      var s when s.contains('insulation') || s.contains('thermal') =>
        AssemblyLayerFunction.insulation,
      var s when s.contains('air') => AssemblyLayerFunction.airGap,
      var s when s.contains('finish1') || s.contains('exterior') =>
        AssemblyLayerFunction.exteriorFinish,
      var s when s.contains('finish2') || s.contains('interior') =>
        AssemblyLayerFunction.interiorFinish,
      _ => AssemblyLayerFunction.generic,
    };
    layers.add(
      AssemblyLayerDefinition(
        materialId: 0,
        thicknessMeters: thickMm / 1000.0,
        function: fn,
        priority: fn == AssemblyLayerFunction.core ? 1 : 3,
        structural: fn == AssemblyLayerFunction.core,
        side: AssemblyLayerSide.unspecified,
        wrapsOpenings: false,
        wrapsEnds: false,
      ),
    );
  }
  return List<AssemblyLayerDefinition>.unmodifiable(layers);
}

List<WallTypeDefinition> _hydrateWallTypesFromObjects(
  List<RenderSceneObject> objects,
) {
  final byName = <String, WallTypeDefinition>{};
  var nextId = 10000;
  for (final obj in objects) {
    if (obj.kindKey != 'wall') continue;
    final rawLayers = obj.metadata['compound_layers']?.toString() ?? '';
    final typeName = obj.metadata['type_name']?.toString().trim() ?? '';
    if (rawLayers.isEmpty || typeName.isEmpty || byName.containsKey(typeName)) {
      continue;
    }
    final layers = _parseCompoundLayersMeta(rawLayers);
    if (layers.isEmpty) continue;
    final totalThick = layers.fold<double>(0.0, (s, l) => s + l.thicknessMeters);
    final coreStart =
        int.tryParse(obj.metadata['core_start_layer']?.toString() ?? '') ?? 0;
    final coreEnd =
        int.tryParse(obj.metadata['core_end_layer']?.toString() ?? '') ??
            (layers.length - 1);
    byName[typeName] = WallTypeDefinition(
      id: nextId++,
      name: typeName,
      category: typeName.toLowerCase().contains('ext')
          ? WallTypeCategory.exterior
          : WallTypeCategory.interior,
      totalThicknessMeters: totalThick,
      layers: layers,
      coreStartLayer: coreStart.clamp(0, layers.length - 1),
      coreEndLayer: coreEnd.clamp(0, layers.length - 1),
    );
  }
  return List<WallTypeDefinition>.unmodifiable(byName.values);
}

List<FloorTypeDefinition> _hydrateSurfaceTypesFromObjects(
  List<RenderSceneObject> objects, {
  required String kindKey,
}) {
  final byName = <String, FloorTypeDefinition>{};
  var nextId = 20000;
  for (final obj in objects) {
    if (obj.kindKey != kindKey) continue;
    final rawLayers = obj.metadata['compound_layers']?.toString() ?? '';
    final typeName = obj.metadata['type_name']?.toString().trim() ?? '';
    if (rawLayers.isEmpty || typeName.isEmpty || byName.containsKey(typeName)) {
      continue;
    }
    final layers = _parseCompoundLayersMeta(rawLayers);
    if (layers.isEmpty) continue;
    final totalThick = layers.fold<double>(0.0, (s, l) => s + l.thicknessMeters);
    final coreStart =
        int.tryParse(obj.metadata['core_start_layer']?.toString() ?? '') ?? 0;
    final coreEnd =
        int.tryParse(obj.metadata['core_end_layer']?.toString() ?? '') ??
            (layers.length - 1);
    byName[typeName] = FloorTypeDefinition(
      id: nextId++,
      name: typeName,
      surfaceKind: FloorSurfaceKind.concrete,
      totalThicknessMeters: totalThick,
      layers: layers,
      coreStartLayer: coreStart.clamp(0, layers.length - 1),
      coreEndLayer: coreEnd.clamp(0, layers.length - 1),
    );
  }
  return List<FloorTypeDefinition>.unmodifiable(byName.values);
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
