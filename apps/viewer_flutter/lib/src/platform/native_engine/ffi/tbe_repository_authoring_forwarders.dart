part of 'tbe_ffi.dart';

mixin _ViewerRepositoryAuthoringMixin
    implements FamilyAuthoringGateway, ViewerEngineSession {
  AsyncSerialQueue get _authoringQueue;
  TbeAuthoringMutationRepository get _mutations;

  @override
  Future<RenderSceneLoadResult> createLevel({
    required String name,
    required double elevationMeters,
    required double defaultWallHeightMeters,
  }) =>
      _authoringQueue.run(
        () => _mutations.createLevel(
          name: name,
          elevationMeters: elevationMeters,
          defaultWallHeightMeters: defaultWallHeightMeters,
        ),
      );

  @override
  Future<RenderSceneLoadResult> moveLevelElevation({
    required int levelId,
    required double elevationMeters,
  }) =>
      _authoringQueue.run(
        () => _mutations.moveLevelElevation(
          levelId: levelId,
          elevationMeters: elevationMeters,
        ),
      );

  @override
  Future<RenderSceneLoadResult> copyElementsToLevels({
    required List<int> elementIds,
    required List<int> targetLevelIds,
  }) =>
      _authoringQueue.run(
        () => _mutations.copyElementsToLevels(
          elementIds: elementIds,
          targetLevelIds: targetLevelIds,
        ),
      );

  @override
  Future<RenderSceneLoadResult> copyLevelElements({
    required int sourceLevelId,
    required List<int> targetLevelIds,
  }) =>
      _authoringQueue.run(
        () => _mutations.copyLevelElements(
          sourceLevelId: sourceLevelId,
          targetLevelIds: targetLevelIds,
        ),
      );

  @override
  Future<RenderSceneLoadResult> moveElement({
    required int elementId,
    required double deltaX,
    required double deltaY,
  }) =>
      _authoringQueue.run(
        () => _mutations.moveElement(
          elementId: elementId,
          deltaX: deltaX,
          deltaY: deltaY,
        ),
      );

  @override
  Future<RenderSceneLoadResult> rotateElement({
    required int elementId,
    required double angleRadians,
    required double centerX,
    required double centerY,
  }) =>
      _authoringQueue.run(
        () => _mutations.rotateElement(
          elementId: elementId,
          angleRadians: angleRadians,
          centerX: centerX,
          centerY: centerY,
        ),
      );

  @override
  Future<RenderSceneLoadResult> updateLevel({
    required int levelId,
    String? name,
    double? elevationMeters,
    double? defaultWallHeightMeters,
  }) =>
      _authoringQueue.run(
        () => _mutations.updateLevel(
          levelId: levelId,
          name: name,
          elevationMeters: elevationMeters,
          defaultWallHeightMeters: defaultWallHeightMeters,
        ),
      );

  @override
  Future<RenderSceneLoadResult> createWall({
    required String name,
    required int levelId,
    required RenderScenePoint start,
    required RenderScenePoint end,
    required double thicknessMeters,
    required double heightMeters,
  }) =>
      _authoringQueue.run(
        () => _mutations.createWall(
          name: name,
          levelId: levelId,
          start: start,
          end: end,
          thicknessMeters: thicknessMeters,
          heightMeters: heightMeters,
        ),
      );

  @override
  Future<RenderSceneLoadResult> createCurvedWall({
    required String name,
    required int levelId,
    required WallArcGeometry geometry,
    required double thicknessMeters,
    required double heightMeters,
  }) =>
      _authoringQueue.run(
        () => _mutations.createCurvedWall(
          name: name,
          levelId: levelId,
          geometry: geometry,
          thicknessMeters: thicknessMeters,
          heightMeters: heightMeters,
        ),
      );

  @override
  Future<RenderSceneLoadResult> setWallType({
    required int wallId,
    required int wallTypeId,
  }) =>
      _authoringQueue.run(
        () => _mutations.setWallType(
          wallId: wallId,
          wallTypeId: wallTypeId,
        ),
      );

  @override
  Future<RenderSceneLoadResult> createWallTypeForWall({
    required int wallId,
    required WallTypeCategory category,
    required String name,
    required List<WallTypeLayerDefinition> layers,
  }) =>
      _authoringQueue.run(
        () => _mutations.createWallTypeForWall(
          wallId: wallId,
          category: category,
          name: name,
          layers: layers,
        ),
      );

  @override
  Future<RenderSceneLoadResult> createWallTransaction({
    required String name,
    required int levelId,
    required RenderScenePoint start,
    required RenderScenePoint end,
    required double thicknessMeters,
    required double heightMeters,
    int topLevelId = 0,
    bool autoJoin = false,
  }) =>
      _authoringQueue.run(
        () => _mutations.createWallTransaction(
          name: name,
          levelId: levelId,
          start: start,
          end: end,
          thicknessMeters: thicknessMeters,
          heightMeters: heightMeters,
          topLevelId: topLevelId,
          autoJoin: autoJoin,
        ),
      );

  @override
  Future<RenderSceneLoadResult> createStair({
    required int baseLevelId,
    required int topLevelId,
    required RenderScenePoint start,
    required RenderScenePoint direction,
    required double widthMeters,
    required double totalRiseMeters,
    required double totalRunMeters,
    required int riserCount,
    required int treadCount,
  }) =>
      _authoringQueue.run(
        () => _mutations.createStair(
          baseLevelId: baseLevelId,
          topLevelId: topLevelId,
          start: start,
          direction: direction,
          widthMeters: widthMeters,
          totalRiseMeters: totalRiseMeters,
          totalRunMeters: totalRunMeters,
          riserCount: riserCount,
          treadCount: treadCount,
        ),
      );

  @override
  Future<RenderSceneLoadResult> createStairLayout({
    required int baseLevelId,
    required int topLevelId,
    required List<RenderScenePoint> pathPoints,
    required double widthMeters,
    required double totalRiseMeters,
    required int riserCount,
    required int treadCount,
    required double landingDepthMeters,
    required int layoutKind,
    required bool railingEnabled,
  }) =>
      _authoringQueue.run(
        () => _mutations.createStairLayout(
          baseLevelId: baseLevelId,
          topLevelId: topLevelId,
          pathPoints: pathPoints,
          widthMeters: widthMeters,
          totalRiseMeters: totalRiseMeters,
          riserCount: riserCount,
          treadCount: treadCount,
          landingDepthMeters: landingDepthMeters,
          layoutKind: layoutKind,
          railingEnabled: railingEnabled,
        ),
      );

  @override
  Future<RenderSceneLoadResult> setWallLevelConstraints({
    required int wallId,
    required int baseLevelId,
    int topLevelId = 0,
    double baseOffsetMeters = 0.0,
    double topOffsetMeters = 0.0,
    int heightMode = 0,
  }) =>
      _authoringQueue.run(
        () => _mutations.setWallLevelConstraints(
          wallId: wallId,
          baseLevelId: baseLevelId,
          topLevelId: topLevelId,
          baseOffsetMeters: baseOffsetMeters,
          topOffsetMeters: topOffsetMeters,
          heightMode: heightMode,
        ),
      );

  @override
  Future<RenderSceneLoadResult> setWallAxis({
    required int wallId,
    required RenderScenePoint start,
    required RenderScenePoint end,
  }) =>
      _authoringQueue.run(
        () => _mutations.setWallAxis(wallId: wallId, start: start, end: end),
      );

  @override
  Future<RenderSceneLoadResult> setWallJoinAllowed({
    required int wallId,
    required bool startAllowed,
    required bool endAllowed,
  }) =>
      _authoringQueue.run(
        () => _mutations.setWallJoinAllowed(
          wallId: wallId,
          startAllowed: startAllowed,
          endAllowed: endAllowed,
        ),
      );

  @override
  Future<RenderSceneLoadResult> flipWall({
    required int wallId,
  }) =>
      _authoringQueue.run(
        () => _mutations.flipWall(wallId: wallId),
      );

  @override
  Future<RenderSceneLoadResult> setCurvedWallGeometry({
    required int wallId,
    required WallArcGeometry geometry,
  }) =>
      _authoringQueue.run(
        () => _mutations.setCurvedWallGeometry(
          wallId: wallId,
          geometry: geometry,
        ),
      );

  @override
  Future<RenderSceneLoadResult> autoJoinWalls() =>
      _authoringQueue.run(_mutations.autoJoinWalls);

  @override
  Future<RenderSceneLoadResult> trimExtendWalls({
    required int firstWallId,
    required bool firstUsesStart,
    required int secondWallId,
    required bool secondUsesStart,
  }) =>
      _authoringQueue.run(
        () => _mutations.trimExtendWalls(
          firstWallId: firstWallId,
          firstUsesStart: firstUsesStart,
          secondWallId: secondWallId,
          secondUsesStart: secondUsesStart,
        ),
      );

  @override
  Future<RenderSceneLoadResult> updateStairLayout({
    required int stairId,
    required List<RenderScenePoint> pathPoints,
    required double widthMeters,
    required double landingDepthMeters,
    required int layoutKind,
    required bool railingEnabled,
  }) =>
      _authoringQueue.run(
        () => _mutations.updateStairLayout(
          stairId: stairId,
          pathPoints: pathPoints,
          widthMeters: widthMeters,
          landingDepthMeters: landingDepthMeters,
          layoutKind: layoutKind,
          railingEnabled: railingEnabled,
        ),
      );

  @override
  Future<RenderSceneLoadResult> createDoor({
    required String name,
    required int hostWallId,
    required double offsetMeters,
    required double widthMeters,
    required double heightMeters,
  }) =>
      _authoringQueue.run(
        () => _mutations.createDoor(
          name: name,
          hostWallId: hostWallId,
          offsetMeters: offsetMeters,
          widthMeters: widthMeters,
          heightMeters: heightMeters,
        ),
      );

  @override
  Future<RenderSceneLoadResult> createWindow({
    required String name,
    required int hostWallId,
    required double offsetMeters,
    required double widthMeters,
    required double heightMeters,
    required double sillHeightMeters,
  }) =>
      _authoringQueue.run(
        () => _mutations.createWindow(
          name: name,
          hostWallId: hostWallId,
          offsetMeters: offsetMeters,
          widthMeters: widthMeters,
          heightMeters: heightMeters,
          sillHeightMeters: sillHeightMeters,
        ),
      );

  @override
  Future<RenderSceneLoadResult> createColumn({
    required int levelId,
    required RenderScenePoint position,
    required double widthMeters,
    required double depthMeters,
    required double heightMeters,
    int materialId = 0,
  }) =>
      _authoringQueue.run(
        () => _mutations.createColumn(
          levelId: levelId,
          position: position,
          widthMeters: widthMeters,
          depthMeters: depthMeters,
          heightMeters: heightMeters,
          materialId: materialId,
        ),
      );

  @override
  Future<RenderSceneLoadResult> createBeam({
    required int levelId,
    required RenderScenePoint start,
    required RenderScenePoint end,
    required double widthMeters,
    required double heightMeters,
    double elevationOffsetMeters = 0.0,
    int verticalJustification = 0,
    int materialId = 0,
  }) =>
      _authoringQueue.run(
        () => _mutations.createBeam(
          levelId: levelId,
          start: start,
          end: end,
          widthMeters: widthMeters,
          heightMeters: heightMeters,
          elevationOffsetMeters: elevationOffsetMeters,
          verticalJustification: verticalJustification,
          materialId: materialId,
        ),
      );

  @override
  Future<RenderSceneLoadResult> updateColumn({
    required int columnId,
    required double widthMeters,
    required double depthMeters,
    required double heightMeters,
    int materialId = 0,
  }) =>
      _authoringQueue.run(
        () => _mutations.updateColumn(
          columnId: columnId,
          widthMeters: widthMeters,
          depthMeters: depthMeters,
          heightMeters: heightMeters,
          materialId: materialId,
        ),
      );

  @override
  Future<RenderSceneLoadResult> updateBeam({
    required int beamId,
    required RenderScenePoint start,
    required RenderScenePoint end,
    required double widthMeters,
    required double heightMeters,
    double elevationOffsetMeters = 0.0,
    int verticalJustification = 0,
    int materialId = 0,
  }) =>
      _authoringQueue.run(
        () => _mutations.updateBeam(
          beamId: beamId,
          start: start,
          end: end,
          widthMeters: widthMeters,
          heightMeters: heightMeters,
          elevationOffsetMeters: elevationOffsetMeters,
          verticalJustification: verticalJustification,
          materialId: materialId,
        ),
      );

  @override
  Future<RenderSceneLoadResult> setBeamElevationOffset({
    required int beamId,
    required double offsetMeters,
  }) =>
      _authoringQueue.run(
        () => _mutations.setBeamElevationOffset(
          beamId: beamId,
          offsetMeters: offsetMeters,
        ),
      );

  @override
  Future<RenderSceneLoadResult> setBeamCutbacks({
    required int beamId,
    required double startCutbackMeters,
    required double endCutbackMeters,
  }) =>
      _authoringQueue.run(
        () => _mutations.setBeamCutbacks(
          beamId: beamId,
          startCutbackMeters: startCutbackMeters,
          endCutbackMeters: endCutbackMeters,
        ),
      );

  @override
  Future<RenderSceneLoadResult> setBeamVerticalJustification({
    required int beamId,
    required int verticalJustification,
  }) =>
      _authoringQueue.run(
        () => _mutations.setBeamVerticalJustification(
          beamId: beamId,
          verticalJustification: verticalJustification,
        ),
      );

  @override
  Future<RenderSceneLoadResult> createFamilyProxy({
    required String name,
    required int levelId,
    required RenderScenePoint position,
    required double widthMeters,
    required double depthMeters,
    required double heightMeters,
    required List<RenderScenePoint> vertices,
    required List<int> indices,
  }) =>
      _authoringQueue.run(
        () => _mutations.createFamilyProxy(
          name: name,
          levelId: levelId,
          position: position,
          widthMeters: widthMeters,
          depthMeters: depthMeters,
          heightMeters: heightMeters,
          vertices: vertices,
          indices: indices,
        ),
      );

  @override
  Future<RenderSceneLoadResult> updateFamilyInstance({
    required int elementId,
    required RenderScenePoint position,
    required double widthMeters,
    required double depthMeters,
    required double heightMeters,
    required List<RenderScenePoint> vertices,
    required List<int> indices,
  }) =>
      _authoringQueue.run(
        () => _mutations.updateFamilyInstance(
          elementId: elementId,
          position: position,
          widthMeters: widthMeters,
          depthMeters: depthMeters,
          heightMeters: heightMeters,
          vertices: vertices,
          indices: indices,
        ),
      );

  @override
  Future<RenderSceneLoadResult> setOpeningLevelLock({
    required int openingId,
    required bool locked,
  }) =>
      _authoringQueue.run(
        () => _mutations.setOpeningLevelLock(
          openingId: openingId,
          locked: locked,
        ),
      );

  Future<RenderSceneLoadResult> setOpeningLevel({
    required int openingId,
    required int levelId,
  }) =>
      _authoringQueue.run(
        () => _mutations.setOpeningLevel(
          openingId: openingId,
          levelId: levelId,
        ),
      );

  @override
  Future<RenderSceneLoadResult> setOpeningLevelConstraint({
    required int openingId,
    required int levelId,
    required double levelOffsetMeters,
  }) =>
      _authoringQueue.run(
        () => _mutations.setOpeningLevelConstraint(
          openingId: openingId,
          levelId: levelId,
          levelOffsetMeters: levelOffsetMeters,
        ),
      );

  @override
  Future<RenderSceneLoadResult> moveHostedOpening({
    required int openingId,
    required double offsetMeters,
  }) =>
      _authoringQueue.run(
        () => _mutations.moveHostedOpening(
          openingId: openingId,
          offsetMeters: offsetMeters,
        ),
      );

  @override
  Future<RenderSceneLoadResult> resizeOpening({
    required int openingId,
    required String kind,
    required double widthMeters,
    required double heightMeters,
    double sillHeightMeters = 0.0,
  }) =>
      _authoringQueue.run(
        () => _mutations.resizeOpening(
          openingId: openingId,
          kind: kind,
          widthMeters: widthMeters,
          heightMeters: heightMeters,
          sillHeightMeters: sillHeightMeters,
        ),
      );

  @override
  Future<RenderSceneLoadResult> updateHostedOpening({
    required int openingId,
    required String kind,
    required double offsetMeters,
    required double widthMeters,
    required double heightMeters,
    double sillHeightMeters = 0.0,
  }) =>
      _authoringQueue.run(
        () => _mutations.updateHostedOpening(
          openingId: openingId,
          kind: kind,
          offsetMeters: offsetMeters,
          widthMeters: widthMeters,
          heightMeters: heightMeters,
          sillHeightMeters: sillHeightMeters,
        ),
      );

  @override
  Future<RenderSceneLoadResult> createProfile({
    required int targetKind,
    required int draftMode,
    required int levelId,
    required List<RenderScenePoint> points,
    List<int> wallIds = const <int>[],
    required bool closed,
    required double thicknessMeters,
    required double heightMeters,
    required double verticalOffsetMeters,
    int materialId = 0,
    int assemblyId = 0,
    int roofType = 0,
  }) =>
      _authoringQueue.run(
        () => _mutations.createProfile(
          targetKind: targetKind,
          draftMode: draftMode,
          levelId: levelId,
          points: points,
          wallIds: wallIds,
          closed: closed,
          thicknessMeters: thicknessMeters,
          heightMeters: heightMeters,
          verticalOffsetMeters: verticalOffsetMeters,
          materialId: materialId,
          assemblyId: assemblyId,
          roofType: roofType,
        ),
      );

  @override
  Future<RenderSceneLoadResult> detectRooms() =>
      _authoringQueue.run(_mutations.detectRooms);

  @override
  Future<RenderSceneLoadResult> createFloorSystemForRoom({
    required int roomId,
    required int assemblyId,
  }) =>
      _authoringQueue.run(
        () => _mutations.createFloorSystemForRoom(
          roomId: roomId,
          assemblyId: assemblyId,
        ),
      );

  @override
  Future<RenderSceneLoadResult> createCeilingSystemForRoom({
    required int roomId,
    required int assemblyId,
    required double heightOffsetMeters,
  }) =>
      _authoringQueue.run(
        () => _mutations.createCeilingSystemForRoom(
          roomId: roomId,
          assemblyId: assemblyId,
          heightOffsetMeters: heightOffsetMeters,
        ),
      );

  @override
  Future<RenderSceneLoadResult> setElementAssembly({
    required int elementId,
    required int assemblyId,
  }) =>
      _authoringQueue.run(
        () => _mutations.setElementAssembly(
          elementId: elementId,
          assemblyId: assemblyId,
        ),
      );

  @override
  Future<RenderSceneLoadResult> applyMaterialToElement({
    required int elementId,
    required int materialId,
  }) =>
      _authoringQueue.run(
        () => _mutations.applyMaterialToElement(
          elementId: elementId,
          materialId: materialId,
        ),
      );

  @override
  Future<RenderSceneLoadResult> setElementFamilyReference({
    required int elementId,
    required String familyAssetId,
    required String familyName,
    required String familyTypeId,
    required String familyTypeName,
    required String familyCategory,
    String familyAssetPath = '',
    String familyParameterDefinitionsJson = '',
    String familyParameterValuesJson = '',
    String familyPlanSvg = '',
  }) =>
      _authoringQueue.run(
        () => _mutations.setElementFamilyReference(
          elementId: elementId,
          familyAssetId: familyAssetId,
          familyName: familyName,
          familyTypeId: familyTypeId,
          familyTypeName: familyTypeName,
          familyCategory: familyCategory,
          familyAssetPath: familyAssetPath,
          familyParameterDefinitionsJson: familyParameterDefinitionsJson,
          familyParameterValuesJson: familyParameterValuesJson,
          familyPlanSvg: familyPlanSvg,
        ),
      );

  @override
  Future<RenderSceneLoadResult> updateRoofProperties({
    required int roofId,
    required int roofType,
    double? slopeDegrees,
    double? overhangMeters,
  }) =>
      _authoringQueue.run(
        () => _mutations.updateRoofProperties(
          roofId: roofId,
          roofType: roofType,
          slopeDegrees: slopeDegrees,
          overhangMeters: overhangMeters,
        ),
      );

  @override
  Future<RenderSceneLoadResult> setRoofLevel({
    required int roofId,
    required int levelId,
  }) =>
      _authoringQueue.run(
        () => _mutations.setRoofLevel(
          roofId: roofId,
          levelId: levelId,
        ),
      );

  @override
  Future<RenderSceneLoadResult> setStructuralWallCut({
    required int wallId,
    required int cutterId,
    required bool enabled,
    double clearanceMeters = 0.0,
  }) =>
      _authoringQueue.run(
        () => _mutations.setStructuralWallCut(
          wallId: wallId,
          cutterId: cutterId,
          enabled: enabled,
          clearanceMeters: clearanceMeters,
        ),
      );

  @override
  Future<RenderSceneLoadResult> setBeamColumnJoin({
    required int beamId,
    required int columnId,
    required bool enabled,
  }) =>
      _authoringQueue.run(
        () => _mutations.setBeamColumnJoin(
          beamId: beamId,
          columnId: columnId,
          enabled: enabled,
        ),
      );

  @override
  Future<RenderSceneLoadResult> deleteElement({required int elementId}) =>
      _authoringQueue.run(
        () => _mutations.deleteElement(elementId: elementId),
      );

  @override
  Future<int> deleteElementsWithoutRefresh({required List<int> elementIds}) =>
      _authoringQueue.run(
        () => _mutations.deleteElementsWithoutRefresh(elementIds: elementIds),
      );


}
