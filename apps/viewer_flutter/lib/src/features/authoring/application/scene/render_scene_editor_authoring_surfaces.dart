part of 'render_scene_editor.dart';

RenderScene _addFloorForRoom({
    required RenderScene scene,
    required RenderSceneObject room,
    double thicknessMeters = 0.18,
    double topElevationMeters = 0.0,
    int? levelId,
  }) {
    return _addHorizontalSystemForRoom(
      scene: scene,
      room: room,
      kind: 'Floor',
      materialCategory: 'floor',
      thicknessMeters: thicknessMeters,
      baseZ: topElevationMeters - thicknessMeters,
      levelId: levelId,
    );
  }

RenderScene _addCeilingForRoom({
    required RenderScene scene,
    required RenderSceneObject room,
    double thicknessMeters = 0.05,
    double heightMeters = 3.0,
    int? levelId,
  }) {
    return _addHorizontalSystemForRoom(
      scene: scene,
      room: room,
      kind: 'Ceiling',
      materialCategory: 'ceiling',
      thicknessMeters: thicknessMeters,
      baseZ: _levelElevation(scene, levelId ?? room.levelId) +
          math.max(heightMeters - thicknessMeters, 0.02),
      levelId: levelId,
    );
  }

RenderScene _addFloorFromBounds({
    required RenderScene scene,
    required RenderSceneBounds bounds,
    double thicknessMeters = 0.18,
    double topElevationMeters = 0.0,
    int? levelId,
  }) {
    return _addHorizontalSystemForBounds(
      scene: scene,
      bounds: bounds,
      kind: 'Floor',
      materialCategory: 'floor',
      thicknessMeters: thicknessMeters,
      baseZ: topElevationMeters - thicknessMeters,
      levelId: levelId,
    );
  }

RenderScene _addCeilingFromBounds({
    required RenderScene scene,
    required RenderSceneBounds bounds,
    double thicknessMeters = 0.05,
    double heightMeters = 3.0,
    int? levelId,
  }) {
    return _addHorizontalSystemForBounds(
      scene: scene,
      bounds: bounds,
      kind: 'Ceiling',
      materialCategory: 'ceiling',
      thicknessMeters: thicknessMeters,
      baseZ: _levelElevation(scene, levelId) +
          math.max(heightMeters - thicknessMeters, 0.02),
      levelId: levelId,
    );
  }

RenderScene _addFloorFromWalls({
    required RenderScene scene,
    required List<RenderSceneObject> walls,
    double thicknessMeters = 0.18,
    double topElevationMeters = 0.0,
    int? levelId,
  }) {
    final polygon = RenderSceneQueries.surfacePolygonForWalls(walls);
    if (polygon == null) {
      return scene;
    }
    return _addFloorFromPolygon(
      scene: scene,
      polygon: polygon,
      thicknessMeters: thicknessMeters,
      topElevationMeters: topElevationMeters,
      levelId: levelId,
    );
  }

RenderScene _addCeilingFromWalls({
    required RenderScene scene,
    required List<RenderSceneObject> walls,
    double thicknessMeters = 0.05,
    double heightMeters = 3.0,
    int? levelId,
  }) {
    final polygon = RenderSceneQueries.surfacePolygonForWalls(walls);
    if (polygon == null) {
      return scene;
    }
    return _addCeilingFromPolygon(
      scene: scene,
      polygon: polygon,
      thicknessMeters: thicknessMeters,
      heightMeters: heightMeters,
      levelId: levelId,
    );
  }

RenderScene _addFloorFromPolygon({
    required RenderScene scene,
    required List<RenderScenePoint> polygon,
    double thicknessMeters = 0.18,
    double topElevationMeters = 0.0,
    int? levelId,
  }) {
    return _addHorizontalSystemForPolygon(
      scene: scene,
      polygon: polygon,
      kind: 'Floor',
      materialCategory: 'floor',
      thicknessMeters: thicknessMeters,
      baseZ: topElevationMeters - thicknessMeters,
      levelId: levelId,
    );
  }

RenderScene _addCeilingFromPolygon({
    required RenderScene scene,
    required List<RenderScenePoint> polygon,
    double thicknessMeters = 0.05,
    double heightMeters = 3.0,
    int? levelId,
  }) {
    return _addHorizontalSystemForPolygon(
      scene: scene,
      polygon: polygon,
      kind: 'Ceiling',
      materialCategory: 'ceiling',
      thicknessMeters: thicknessMeters,
      baseZ: _levelElevation(scene, levelId) +
          math.max(heightMeters - thicknessMeters, 0.02),
      levelId: levelId,
    );
  }

RenderScene _addRoofFromPolygon({
    required RenderScene scene,
    required List<RenderScenePoint> polygon,
    double thicknessMeters = 0.18,
    double baseElevationMeters = 0.0,
    int? levelId,
    int roofType = 0,
    double? slopeDegrees,
    double overhangMeters = 0.0,
  }) {
    return _addHorizontalSystemForPolygon(
      scene: scene,
      polygon: polygon,
      kind: 'Roof',
      materialCategory: 'roof',
      thicknessMeters: thicknessMeters,
      baseZ: baseElevationMeters,
      levelId: levelId,
      roofType: roofType,
      roofSlopeDegrees: slopeDegrees,
      roofOverhangMeters: overhangMeters,
    );
  }

RenderScene _addRoofFromBounds({
    required RenderScene scene,
    required RenderSceneBounds bounds,
    double thicknessMeters = 0.18,
    double baseElevationMeters = 0.0,
    int? levelId,
    int roofType = 0,
    double? slopeDegrees,
    double overhangMeters = 0.0,
  }) {
    if (!bounds.isFinite || bounds.width <= 1e-6 || bounds.depth <= 1e-6) {
      return scene;
    }
    return _addRoofFromPolygon(
      scene: scene,
      polygon: <RenderScenePoint>[
        RenderScenePoint(x: bounds.min.x, y: bounds.min.y, z: 0.0),
        RenderScenePoint(x: bounds.max.x, y: bounds.min.y, z: 0.0),
        RenderScenePoint(x: bounds.max.x, y: bounds.max.y, z: 0.0),
        RenderScenePoint(x: bounds.min.x, y: bounds.max.y, z: 0.0),
      ],
      thicknessMeters: thicknessMeters,
      baseElevationMeters: baseElevationMeters,
      levelId: levelId,
      roofType: roofType,
      slopeDegrees: slopeDegrees,
      overhangMeters: overhangMeters,
    );
  }

