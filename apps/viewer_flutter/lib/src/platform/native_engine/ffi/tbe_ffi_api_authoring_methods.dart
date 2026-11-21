// ignore_for_file: unused_element

part of 'tbe_ffi.dart';

extension _TbeViewerApiAuthoringMethods on TbeViewerApi {
  int createLevel(
    ffi.Pointer<ffi.Void> handle,
    String name,
    double elevationMeters,
    double defaultWallHeightMeters,
  ) {
    final namePtr = name.toNativeUtf8();
    final out = calloc<ffi.Uint64>();
    try {
      _check(
        handle,
        _createLevel(
          handle,
          namePtr,
          elevationMeters,
          defaultWallHeightMeters,
          out,
        ),
      );
      return out.value;
    } finally {
      calloc.free(namePtr);
      calloc.free(out);
    }
  }

  void updateLevel(
    ffi.Pointer<ffi.Void> handle,
    int levelId, {
    String? name,
    double? elevationMeters,
    double? defaultWallHeightMeters,
  }) {
    final namePtr = (name ?? '').toNativeUtf8();
    try {
      _check(
        handle,
        _updateLevel(
          handle,
          levelId,
          namePtr,
          elevationMeters ?? 0.0,
          defaultWallHeightMeters ?? 0.0,
          elevationMeters == null ? 0 : 1,
          defaultWallHeightMeters == null ? 0 : 1,
        ),
      );
    } finally {
      calloc.free(namePtr);
    }
  }

  void moveLevelElevation(
    ffi.Pointer<ffi.Void> handle,
    int levelId,
    double elevationMeters,
  ) {
    _check(handle, _moveLevelElevation(handle, levelId, elevationMeters));
  }

  List<int> copyElementsToLevels(
    ffi.Pointer<ffi.Void> handle, {
    required List<int> elementIds,
    required List<int> targetLevelIds,
  }) {
    if (elementIds.isEmpty || targetLevelIds.isEmpty) return <int>[];
    final elemBuf = calloc<ffi.Uint64>(elementIds.length);
    for (var i = 0; i < elementIds.length; i++) {
      elemBuf[i] = elementIds[i];
    }
    final targetBuf = calloc<ffi.Uint64>(targetLevelIds.length);
    for (var i = 0; i < targetLevelIds.length; i++) {
      targetBuf[i] = targetLevelIds[i];
    }
    final result = calloc<TbeElementIdListResult>();
    try {
      _check(
        handle,
        _copyElementsToLevels(
          handle,
          elemBuf,
          elementIds.length,
          targetBuf,
          targetLevelIds.length,
          result,
        ),
      );
      return <int>[
        for (var i = 0; i < result.ref.count; i++) result.ref.elementIds[i],
      ];
    } finally {
      if (result.ref.elementIds != ffi.nullptr) {
        _freeMemory(result.ref.elementIds.cast());
      }
      calloc.free(elemBuf);
      calloc.free(targetBuf);
      calloc.free(result);
    }
  }

  List<int> copyLevelElements(
    ffi.Pointer<ffi.Void> handle, {
    required int sourceLevelId,
    required List<int> targetLevelIds,
  }) {
    if (sourceLevelId == 0 || targetLevelIds.isEmpty) return <int>[];
    final targetBuf = calloc<ffi.Uint64>(targetLevelIds.length);
    for (var i = 0; i < targetLevelIds.length; i++) {
      targetBuf[i] = targetLevelIds[i];
    }
    final result = calloc<TbeElementIdListResult>();
    try {
      _check(
        handle,
        _copyLevelElements(
          handle,
          sourceLevelId,
          targetBuf,
          targetLevelIds.length,
          result,
        ),
      );
      return <int>[
        for (var i = 0; i < result.ref.count; i++) result.ref.elementIds[i],
      ];
    } finally {
      if (result.ref.elementIds != ffi.nullptr) {
        _freeMemory(result.ref.elementIds.cast());
      }
      calloc.free(targetBuf);
      calloc.free(result);
    }
  }

  void setWallType(
    ffi.Pointer<ffi.Void> handle, {
    required int wallId,
    required int wallTypeId,
  }) {
    _check(handle, _setWallType(handle, wallId, wallTypeId));
  }

  int createWallType(
    ffi.Pointer<ffi.Void> handle, {
    required WallTypeCategory category,
    required String name,
    required List<WallTypeLayerDefinition> layers,
    int coreStartLayer = -1,
    int coreEndLayer = -1,
  }) {
    if (layers.isEmpty) {
      throw TbeApiException('Wall type must contain at least one layer');
    }
    final namePtr = name.toNativeUtf8();
    final materialIds = calloc<ffi.Uint64>(layers.length);
    final thicknesses = calloc<ffi.Double>(layers.length);
    final functions = calloc<ffi.Int32>(layers.length);
    final priorities = calloc<ffi.Int32>(layers.length);
    final structural = calloc<ffi.Int32>(layers.length);
    final sides = calloc<ffi.Int32>(layers.length);
    final wrapsOpenings = calloc<ffi.Int32>(layers.length);
    final wrapsEnds = calloc<ffi.Int32>(layers.length);
    final out = calloc<ffi.Uint64>();
    for (var index = 0; index < layers.length; index += 1) {
      final layer = layers[index];
      materialIds[index] = layer.materialId;
      thicknesses[index] = layer.thicknessMeters;
      functions[index] = layer.function.index;
      priorities[index] = layer.priority;
      structural[index] = layer.structural ? 1 : 0;
      sides[index] = layer.side.index;
      wrapsOpenings[index] = layer.wrapsOpenings ? 1 : 0;
      wrapsEnds[index] = layer.wrapsEnds ? 1 : 0;
    }
    try {
      _check(
        handle,
        _createWallType(
          handle,
          category.index,
          namePtr,
          materialIds,
          thicknesses,
          functions,
          priorities,
          structural,
          sides,
          wrapsOpenings,
          wrapsEnds,
          layers.length,
          coreStartLayer,
          coreEndLayer,
          out,
        ),
      );
      return out.value;
    } finally {
      calloc.free(namePtr);
      calloc.free(materialIds);
      calloc.free(thicknesses);
      calloc.free(functions);
      calloc.free(priorities);
      calloc.free(structural);
      calloc.free(sides);
      calloc.free(wrapsOpenings);
      calloc.free(wrapsEnds);
      calloc.free(out);
    }
  }

  int upsertWallTypeForWall(
    ffi.Pointer<ffi.Void> handle, {
    required int wallId,
    required WallTypeCategory category,
    required String name,
    required List<WallTypeLayerDefinition> layers,
    int coreStartLayer = -1,
    int coreEndLayer = -1,
  }) {
    if (layers.isEmpty) {
      throw TbeApiException('Wall type must contain at least one layer');
    }
    final namePtr = name.toNativeUtf8();
    final materialIds = calloc<ffi.Uint64>(layers.length);
    final thicknesses = calloc<ffi.Double>(layers.length);
    final functions = calloc<ffi.Int32>(layers.length);
    final priorities = calloc<ffi.Int32>(layers.length);
    final structural = calloc<ffi.Int32>(layers.length);
    final sides = calloc<ffi.Int32>(layers.length);
    final wrapsOpenings = calloc<ffi.Int32>(layers.length);
    final wrapsEnds = calloc<ffi.Int32>(layers.length);
    final out = calloc<ffi.Uint64>();
    for (var index = 0; index < layers.length; index += 1) {
      final layer = layers[index];
      materialIds[index] = layer.materialId;
      thicknesses[index] = layer.thicknessMeters;
      functions[index] = layer.function.index;
      priorities[index] = layer.priority;
      structural[index] = layer.structural ? 1 : 0;
      sides[index] = layer.side.index;
      wrapsOpenings[index] = layer.wrapsOpenings ? 1 : 0;
      wrapsEnds[index] = layer.wrapsEnds ? 1 : 0;
    }
    try {
      _check(
        handle,
        _upsertWallTypeForWall(
          handle,
          wallId,
          category.index,
          namePtr,
          materialIds,
          thicknesses,
          functions,
          priorities,
          structural,
          sides,
          wrapsOpenings,
          wrapsEnds,
          layers.length,
          coreStartLayer,
          coreEndLayer,
          out,
        ),
      );
      return out.value;
    } finally {
      calloc.free(namePtr);
      calloc.free(materialIds);
      calloc.free(thicknesses);
      calloc.free(functions);
      calloc.free(priorities);
      calloc.free(structural);
      calloc.free(sides);
      calloc.free(wrapsOpenings);
      calloc.free(wrapsEnds);
      calloc.free(out);
    }
  }

  void setWallLevelConstraints(
    ffi.Pointer<ffi.Void> handle, {
    required int wallId,
    required int baseLevelId,
    required int topLevelId,
    required double baseOffsetMeters,
    required double topOffsetMeters,
    required int heightMode,
  }) {
    _check(
      handle,
      _setWallLevelConstraints(
        handle,
        wallId,
        baseLevelId,
        topLevelId,
        baseOffsetMeters,
        topOffsetMeters,
        heightMode,
      ),
    );
  }

  void setWallAxis(
    ffi.Pointer<ffi.Void> handle, {
    required int wallId,
    required double startX,
    required double startY,
    required double endX,
    required double endY,
  }) {
    final start = calloc<TbeVec2>();
    final end = calloc<TbeVec2>();
    start.ref
      ..x = startX
      ..y = startY;
    end.ref
      ..x = endX
      ..y = endY;
    try {
      _check(handle, _setWallAxis(handle, wallId, start.ref, end.ref));
    } finally {
      calloc.free(start);
      calloc.free(end);
    }
  }

  void setWallJoinAllowed(
    ffi.Pointer<ffi.Void> handle, {
    required int wallId,
    required bool startAllowed,
    required bool endAllowed,
  }) {
    _check(
      handle,
      _setWallJoinAllowed(
        handle,
        wallId,
        startAllowed ? 1 : 0,
        endAllowed ? 1 : 0,
      ),
    );
  }

  void flipWall(
    ffi.Pointer<ffi.Void> handle, {
    required int wallId,
  }) {
    _check(handle, _flipWall(handle, wallId));
  }

  void setCurvedWallGeometry(
    ffi.Pointer<ffi.Void> handle, {
    required int wallId,
    required double startX,
    required double startY,
    required double endX,
    required double endY,
    required double centerX,
    required double centerY,
    required double radiusMeters,
    required double startAngleRadians,
    required double sweepRadians,
  }) {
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
        _setCurvedWallGeometry(
          handle,
          wallId,
          start.ref,
          end.ref,
          center.ref,
          radiusMeters,
          startAngleRadians,
          sweepRadians,
        ),
      );
    } finally {
      calloc.free(start);
      calloc.free(end);
      calloc.free(center);
    }
  }

  void autoJoinWalls(ffi.Pointer<ffi.Void> handle) {
    _check(handle, _autoJoinWalls(handle));
  }

  void trimExtendWalls(
    ffi.Pointer<ffi.Void> handle, {
    required int firstWallId,
    required bool firstUsesStart,
    required int secondWallId,
    required bool secondUsesStart,
  }) {
    _check(
      handle,
      _trimExtendWalls(
        handle,
        firstWallId,
        firstUsesStart ? 1 : 0,
        secondWallId,
        secondUsesStart ? 1 : 0,
      ),
    );
  }

  void setElementAssembly(
      ffi.Pointer<ffi.Void> handle, int elementId, int assemblyId) {
    _check(handle, _setElementAssembly(handle, elementId, assemblyId));
  }

  void applyMaterialToElement(
      ffi.Pointer<ffi.Void> handle, int elementId, int materialId) {
    _check(handle, _applyMaterialToElement(handle, elementId, materialId));
  }

  void updateRoofProperties(
    ffi.Pointer<ffi.Void> handle, {
    required int roofId,
    required int roofType,
    double? slopeDegrees,
    double? overhangMeters,
  }) {
    _check(
        handle,
        _updateRoofProperties(
            handle,
            roofId,
            roofType,
            slopeDegrees == null ? 0 : 1,
            slopeDegrees ?? 0.0,
            overhangMeters == null ? 0 : 1,
            overhangMeters ?? 0.0));
  }

  bool get hasSetRoofLevel => true;

  void setRoofLevel(ffi.Pointer<ffi.Void> handle, int roofId, int levelId) {
    _check(handle, _setRoofLevel(handle, roofId, levelId));
  }

  void setStructuralWallCut(
    ffi.Pointer<ffi.Void> handle, {
    required int wallId,
    required int cutterId,
    required bool enabled,
    double clearanceMeters = 0.0,
  }) =>
      _check(
          handle,
          _setStructuralWallCut(
              handle, wallId, cutterId, enabled ? 1 : 0, clearanceMeters));

  void setBeamColumnJoin(
    ffi.Pointer<ffi.Void> handle, {
    required int beamId,
    required int columnId,
    required bool enabled,
  }) =>
      _check(handle,
          _setBeamColumnJoin(handle, beamId, columnId, enabled ? 1 : 0));

  void resizeDoor(ffi.Pointer<ffi.Void> handle,
      {required int doorId,
      required double widthMeters,
      required double heightMeters}) {
    _check(handle, _resizeDoor(handle, doorId, widthMeters, heightMeters));
  }

  void resizeWindow(ffi.Pointer<ffi.Void> handle,
      {required int windowId,
      required double widthMeters,
      required double heightMeters,
      required double sillHeightMeters}) {
    _check(
        handle,
        _resizeWindow(
            handle, windowId, widthMeters, heightMeters, sillHeightMeters));
  }

}
