// ignore_for_file: unused_element

part of 'tbe_ffi.dart';

extension _TbeViewerApiElementMethods on TbeViewerApi {
  int createWall(
    ffi.Pointer<ffi.Void> handle,
    String name,
    int levelId,
    double startX,
    double startY,
    double endX,
    double endY,
    double thicknessMeters,
    double heightMeters,
  ) {
    final namePtr = name.toNativeUtf8();
    final out = calloc<ffi.Uint64>();
    final start = calloc<TbeVec2>();
    final end = calloc<TbeVec2>();
    start.ref
      ..x = startX
      ..y = startY;
    end.ref
      ..x = endX
      ..y = endY;
    try {
      _check(
        handle,
        _createWall(
          handle,
          namePtr,
          levelId,
          start.ref,
          end.ref,
          thicknessMeters,
          heightMeters,
          out,
        ),
      );
      return out.value;
    } finally {
      calloc.free(namePtr);
      calloc.free(start);
      calloc.free(end);
      calloc.free(out);
    }
  }

  int createCurvedWall(
    ffi.Pointer<ffi.Void> handle, {
    required String name,
    required int levelId,
    required double startX,
    required double startY,
    required double endX,
    required double endY,
    required double centerX,
    required double centerY,
    required double radiusMeters,
    required double startAngleRadians,
    required double sweepRadians,
    required double thicknessMeters,
    required double heightMeters,
  }) {
    final namePtr = name.toNativeUtf8();
    final out = calloc<ffi.Uint64>();
    final start = calloc<TbeVec2>();
    final end = calloc<TbeVec2>();
    final center = calloc<TbeVec2>();
    start.ref
      ..x = startX
      ..y = startY;
    end.ref
      ..x = endX
      ..y = endY;
    center.ref
      ..x = centerX
      ..y = centerY;
    try {
      _check(
        handle,
        _createCurvedWall(
          handle,
          namePtr,
          levelId,
          start.ref,
          end.ref,
          center.ref,
          radiusMeters,
          startAngleRadians,
          sweepRadians,
          thicknessMeters,
          heightMeters,
          out,
        ),
      );
      return out.value;
    } finally {
      calloc.free(namePtr);
      calloc.free(start);
      calloc.free(end);
      calloc.free(center);
      calloc.free(out);
    }
  }

  int createStair(
    ffi.Pointer<ffi.Void> handle, {
    required int baseLevelId,
    required int topLevelId,
    required double startX,
    required double startY,
    required double directionX,
    required double directionY,
    required double widthMeters,
    required double totalRiseMeters,
    required double totalRunMeters,
    required int riserCount,
    required int treadCount,
  }) {
    final out = calloc<ffi.Uint64>();
    final start = calloc<TbeVec2>();
    final direction = calloc<TbeVec2>();
    start.ref
      ..x = startX
      ..y = startY;
    direction.ref
      ..x = directionX
      ..y = directionY;
    try {
      _check(
          handle,
          _createStair(
              handle,
              baseLevelId,
              topLevelId,
              start.ref,
              direction.ref,
              widthMeters,
              totalRiseMeters,
              totalRunMeters,
              riserCount,
              treadCount,
              out));
      return out.value;
    } finally {
      calloc.free(start);
      calloc.free(direction);
      calloc.free(out);
    }
  }

  int createStairLayout(
    ffi.Pointer<ffi.Void> handle, {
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
  }) {
    final out = calloc<ffi.Uint64>();
    final path = calloc<TbeVec2>(pathPoints.length);
    for (var index = 0; index < pathPoints.length; index += 1) {
      path[index]
        ..x = pathPoints[index].x
        ..y = pathPoints[index].y;
    }
    try {
      _check(
        handle,
        _createStairLayout(
          handle,
          baseLevelId,
          topLevelId,
          path,
          pathPoints.length,
          widthMeters,
          totalRiseMeters,
          riserCount,
          treadCount,
          landingDepthMeters,
          layoutKind,
          railingEnabled ? 1 : 0,
          out,
        ),
      );
      return out.value;
    } finally {
      calloc.free(path);
      calloc.free(out);
    }
  }

  void updateStairLayout(
    ffi.Pointer<ffi.Void> handle, {
    required int stairId,
    required List<RenderScenePoint> pathPoints,
    required double widthMeters,
    required double landingDepthMeters,
    required int layoutKind,
    required bool railingEnabled,
  }) {
    final path = calloc<TbeVec2>(pathPoints.length);
    for (var index = 0; index < pathPoints.length; index += 1) {
      path[index]
        ..x = pathPoints[index].x
        ..y = pathPoints[index].y;
    }
    try {
      _check(
        handle,
        _updateStairLayout(
          handle,
          stairId,
          path,
          pathPoints.length,
          widthMeters,
          landingDepthMeters,
          layoutKind,
          railingEnabled ? 1 : 0,
        ),
      );
    } finally {
      calloc.free(path);
    }
  }

  int createDoor(
    ffi.Pointer<ffi.Void> handle,
    String name,
    int hostWallId,
    double offsetMeters,
    double widthMeters,
    double heightMeters,
  ) {
    final namePtr = name.toNativeUtf8();
    final out = calloc<ffi.Uint64>();
    try {
      _check(
        handle,
        _createDoor(
          handle,
          namePtr,
          hostWallId,
          offsetMeters,
          widthMeters,
          heightMeters,
          out,
        ),
      );
      return out.value;
    } finally {
      calloc.free(namePtr);
      calloc.free(out);
    }
  }

  int createWindow(
    ffi.Pointer<ffi.Void> handle,
    String name,
    int hostWallId,
    double offsetMeters,
    double widthMeters,
    double heightMeters,
    double sillHeightMeters,
  ) {
    final namePtr = name.toNativeUtf8();
    final out = calloc<ffi.Uint64>();
    try {
      _check(
        handle,
        _createWindow(
          handle,
          namePtr,
          hostWallId,
          offsetMeters,
          widthMeters,
          heightMeters,
          sillHeightMeters,
          out,
        ),
      );
      return out.value;
    } finally {
      calloc.free(namePtr);
      calloc.free(out);
    }
  }

  int createColumn(
    ffi.Pointer<ffi.Void> handle, {
    required int levelId,
    required double x,
    required double y,
    required double widthMeters,
    required double depthMeters,
    required double heightMeters,
    int materialId = 0,
  }) {
    final position = calloc<TbeVec2>();
    final out = calloc<ffi.Uint64>();
    try {
      position.ref
        ..x = x
        ..y = y;
      _check(
        handle,
        _createColumn(
          handle,
          levelId,
          position.ref,
          widthMeters,
          depthMeters,
          heightMeters,
          materialId,
          out,
        ),
      );
      return out.value;
    } finally {
      calloc.free(position);
      calloc.free(out);
    }
  }

  int createBeam(
    ffi.Pointer<ffi.Void> handle, {
    required int levelId,
    required double startX,
    required double startY,
    required double endX,
    required double endY,
    required double widthMeters,
    required double heightMeters,
    double elevationOffsetMeters = 0.0,
    int verticalJustification = 0,
    int materialId = 0,
  }) {
    final start = calloc<TbeVec2>();
    final end = calloc<TbeVec2>();
    final out = calloc<ffi.Uint64>();
    try {
      start.ref
        ..x = startX
        ..y = startY;
      end.ref
        ..x = endX
        ..y = endY;
      _check(
        handle,
        _createBeam(
          handle,
          levelId,
          start.ref,
          end.ref,
          widthMeters,
          heightMeters,
          materialId,
          elevationOffsetMeters,
          verticalJustification,
          out,
        ),
      );
      return out.value;
    } finally {
      calloc.free(start);
      calloc.free(end);
      calloc.free(out);
    }
  }

  void updateColumn(
    ffi.Pointer<ffi.Void> handle, {
    required int columnId,
    required double widthMeters,
    required double depthMeters,
    required double heightMeters,
    int materialId = 0,
  }) {
    _check(
      handle,
      _updateColumn(
        handle,
        columnId,
        widthMeters,
        depthMeters,
        heightMeters,
        materialId,
      ),
    );
  }

  void updateBeam(
    ffi.Pointer<ffi.Void> handle, {
    required int beamId,
    required double startX,
    required double startY,
    required double endX,
    required double endY,
    required double widthMeters,
    required double heightMeters,
    double elevationOffsetMeters = 0.0,
    int verticalJustification = 0,
    int materialId = 0,
  }) {
    final start = calloc<TbeVec2>();
    final end = calloc<TbeVec2>();
    try {
      start.ref
        ..x = startX
        ..y = startY;
      end.ref
        ..x = endX
        ..y = endY;
      _check(
        handle,
        _updateBeam(
          handle,
          beamId,
          start.ref,
          end.ref,
          widthMeters,
          heightMeters,
          elevationOffsetMeters,
          verticalJustification,
          materialId,
        ),
      );
    } finally {
      calloc.free(start);
      calloc.free(end);
    }
  }

  void setBeamElevationOffset(
    ffi.Pointer<ffi.Void> handle, {
    required int beamId,
    required double offsetMeters,
  }) {
    _check(handle, _setBeamElevationOffset(handle, beamId, offsetMeters));
  }

  void setBeamCutbacks(
    ffi.Pointer<ffi.Void> handle, {
    required int beamId,
    required double startCutbackMeters,
    required double endCutbackMeters,
  }) {
    _check(
      handle,
      _setBeamCutbacks(handle, beamId, startCutbackMeters, endCutbackMeters),
    );
  }

  void setBeamVerticalJustification(
    ffi.Pointer<ffi.Void> handle, {
    required int beamId,
    required int verticalJustification,
  }) {
    _check(
      handle,
      _setBeamVerticalJustification(handle, beamId, verticalJustification),
    );
  }

  int createProxy(
    ffi.Pointer<ffi.Void> handle, {
    required String name,
    required int levelId,
    required double x,
    required double y,
    required double widthMeters,
    required double depthMeters,
    required double heightMeters,
    required List<RenderScenePoint> vertices,
    required List<int> indices,
  }) {
    if (vertices.isEmpty || indices.isEmpty || indices.length % 3 != 0) {
      throw ArgumentError('Proxy mesh must contain triangles.');
    }
    for (final index in indices) {
      if (index < 0 || index >= vertices.length) {
        throw RangeError.index(index, indices, 'indices');
      }
    }
    final namePtr = name.toNativeUtf8();
    final position = calloc<TbeVec2>();
    final vertexBuffer = calloc<TbeVec3>(vertices.length);
    final indexBuffer = calloc<ffi.Uint32>(indices.length);
    final out = calloc<ffi.Uint64>();
    try {
      for (var index = 0; index < vertices.length; index++) {
        final vertex = vertices[index];
        vertexBuffer[index]
          ..x = vertex.x
          ..y = vertex.y
          ..z = vertex.z;
      }
      for (var index = 0; index < indices.length; index++) {
        indexBuffer[index] = indices[index];
      }
      position.ref
        ..x = x
        ..y = y;
      _check(
        handle,
        _createProxy(
          handle,
          namePtr,
          levelId,
          position.ref,
          widthMeters,
          depthMeters,
          heightMeters,
          vertexBuffer,
          vertices.length,
          indexBuffer,
          indices.length,
          out,
        ),
      );
      return out.value;
    } finally {
      calloc.free(namePtr);
      calloc.free(vertexBuffer);
      calloc.free(indexBuffer);
      calloc.free(out);
      calloc.free(position);
    }
  }

  void setElementFamilyReference(
    ffi.Pointer<ffi.Void> handle, {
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
  }) {
    final assetId = familyAssetId.toNativeUtf8();
    final name = familyName.toNativeUtf8();
    final typeId = familyTypeId.toNativeUtf8();
    final typeName = familyTypeName.toNativeUtf8();
    final category = familyCategory.toNativeUtf8();
    final assetPath = familyAssetPath.toNativeUtf8();
    final parameterDefinitions = familyParameterDefinitionsJson.toNativeUtf8();
    final parameterValues = familyParameterValuesJson.toNativeUtf8();
    final planSvg = familyPlanSvg.toNativeUtf8();
    try {
      _check(
        handle,
        _setElementFamilyReference(
          handle,
          elementId,
          assetId,
          name,
          typeId,
          typeName,
          category,
          assetPath,
          parameterDefinitions,
          parameterValues,
          planSvg,
        ),
      );
    } finally {
      calloc.free(assetId);
      calloc.free(name);
      calloc.free(typeId);
      calloc.free(typeName);
      calloc.free(category);
      calloc.free(assetPath);
      calloc.free(parameterDefinitions);
      calloc.free(parameterValues);
      calloc.free(planSvg);
    }
  }

  void moveElement(
    ffi.Pointer<ffi.Void> handle, {
    required int elementId,
    required double deltaXMeters,
    required double deltaYMeters,
  }) {
    _check(handle, _moveElement(handle, elementId, deltaXMeters, deltaYMeters));
  }

  void rotateElement(
    ffi.Pointer<ffi.Void> handle, {
    required int elementId,
    required double angleRadians,
    required double centerX,
    required double centerY,
  }) {
    _check(handle, _rotateElement(handle, elementId, angleRadians, centerX, centerY));
  }

  void updateFamilyInstance(
    ffi.Pointer<ffi.Void> handle, {
    required int elementId,
    required double x,
    required double y,
    required double widthMeters,
    required double depthMeters,
    required double heightMeters,
    required List<RenderScenePoint> vertices,
    required List<int> indices,
  }) {
    final position = calloc<TbeVec2>();
    final vertexBuffer = calloc<TbeVec3>(vertices.length);
    final indexBuffer = calloc<ffi.Uint32>(indices.length);
    try {
      position.ref
        ..x = x
        ..y = y;
      for (var i = 0; i < vertices.length; i += 1) {
        vertexBuffer[i]
          ..x = vertices[i].x
          ..y = vertices[i].y
          ..z = vertices[i].z;
      }
      for (var i = 0; i < indices.length; i += 1) {
        indexBuffer[i] = indices[i];
      }
      _check(
        handle,
        _updateFamilyInstance(
          handle,
          elementId,
          position.ref,
          widthMeters,
          depthMeters,
          heightMeters,
          vertexBuffer,
          vertices.length,
          indexBuffer,
          indices.length,
        ),
      );
    } finally {
      calloc.free(position);
      calloc.free(vertexBuffer);
      calloc.free(indexBuffer);
    }
  }

  void setOpeningLevelLock(
    ffi.Pointer<ffi.Void> handle,
    int openingId,
    bool locked,
  ) {
    _check(handle, _setOpeningLevelLock(handle, openingId, locked ? 1 : 0));
  }

  void setOpeningLevel(
    ffi.Pointer<ffi.Void> handle,
    int openingId,
    int levelId,
  ) {
    _check(handle, _setOpeningLevel(handle, openingId, levelId));
  }

  void setOpeningLevelConstraint(
    ffi.Pointer<ffi.Void> handle,
    int openingId,
    int levelId,
    double levelOffsetMeters,
  ) {
    _check(
      handle,
      _setOpeningLevelConstraint(handle, openingId, levelId, levelOffsetMeters),
    );
  }

  void moveHostedOpening(
    ffi.Pointer<ffi.Void> handle,
    int openingId,
    double offsetMeters,
  ) {
    _check(handle, _moveHostedOpening(handle, openingId, offsetMeters));
  }

  /// Applies the complete opening edit in one native session transaction.
  void updateHostedOpening(
    ffi.Pointer<ffi.Void> handle, {
    required int openingId,
    required double offsetMeters,
    required double widthMeters,
    required double heightMeters,
    required double sillHeightMeters,
  }) {
    _check(
      handle,
      _updateHostedOpening(
        handle,
        openingId,
        offsetMeters,
        widthMeters,
        heightMeters,
        sillHeightMeters,
      ),
    );
  }

  List<int> createProfile(
    ffi.Pointer<ffi.Void> handle, {
    required int targetKind,
    required int draftMode,
    required int levelId,
    required List<RenderScenePoint> points,
    required List<int> wallIds,
    required bool closed,
    required double thicknessMeters,
    required double heightMeters,
    required double verticalOffsetMeters,
    required int materialId,
    required int assemblyId,
    required int roofType,
  }) {
    final pointBuffer = calloc<TbeVec2>(points.length);
    for (var i = 0; i < points.length; i += 1) {
      pointBuffer[i]
        ..x = points[i].x
        ..y = points[i].y;
    }
    final wallBuffer = calloc<ffi.Uint64>(wallIds.length);
    for (var i = 0; i < wallIds.length; i += 1) {
      wallBuffer[i] = wallIds[i];
    }
    final firstId = calloc<ffi.Uint64>();
    final count = calloc<ffi.Uint64>();
    try {
      _check(
        handle,
        _createProfile(
          handle,
          targetKind,
          draftMode,
          levelId,
          pointBuffer,
          points.length,
          wallBuffer,
          wallIds.length,
          closed ? 1 : 0,
          thicknessMeters,
          heightMeters,
          verticalOffsetMeters,
          materialId,
          assemblyId,
          roofType,
          firstId,
          count,
        ),
      );
      if (count.value == 0) {
        return const <int>[];
      }
      return <int>[firstId.value];
    } finally {
      calloc.free(pointBuffer);
      calloc.free(wallBuffer);
      calloc.free(firstId);
      calloc.free(count);
    }
  }

  int createFloorSystemForRoom(
    ffi.Pointer<ffi.Void> handle,
    int roomId,
    int assemblyId,
  ) {
    final out = calloc<ffi.Uint64>();
    try {
      _check(
          handle, _createFloorSystemForRoom(handle, roomId, assemblyId, out));
      return out.value;
    } finally {
      calloc.free(out);
    }
  }

  int createCeilingSystemForRoom(
    ffi.Pointer<ffi.Void> handle,
    int roomId,
    int assemblyId,
    double heightOffsetMeters,
  ) {
    final out = calloc<ffi.Uint64>();
    try {
      _check(
        handle,
        _createCeilingSystemForRoom(
          handle,
          roomId,
          assemblyId,
          heightOffsetMeters,
          out,
        ),
      );
      return out.value;
    } finally {
      calloc.free(out);
    }
  }

  int detectRooms(ffi.Pointer<ffi.Void> handle) {
    final count = calloc<ffi.Uint64>();
    try {
      _check(handle, _detectRooms(handle, count));
      return count.value;
    } finally {
      calloc.free(count);
    }
  }

  void deleteElement(ffi.Pointer<ffi.Void> handle, int elementId) {
    _check(handle, _deleteElement(handle, elementId));
  }

}
