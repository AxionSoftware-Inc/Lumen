// ignore_for_file: unused_element

part of 'tbe_ffi.dart';

extension _TbeViewerApiMethods on TbeViewerApi {
  ffi.Pointer<ffi.Void> createSession() {
    final handle = _engineCreate();
    if (handle == ffi.nullptr) {
      throw TbeApiException('Failed to create engine session');
    }
    return handle;
  }

  void destroySession(ffi.Pointer<ffi.Void> handle) => _engineDestroy(handle);

  String _readOwnedString(
    ffi.Pointer<ffi.Void> handle,
    int Function(ffi.Pointer<ffi.Void>, ffi.Pointer<ffi.Pointer<Utf8>>) fn,
  ) {
    final out = calloc<ffi.Pointer<Utf8>>();
    try {
      _check(handle, fn(handle, out));
      final value = out.value.toDartString();
      _freeString(out.value);
      return value;
    } finally {
      calloc.free(out);
    }
  }

  Uint8List _readOwnedBytes(
    ffi.Pointer<ffi.Void> handle,
    int Function(
      ffi.Pointer<ffi.Void>,
      ffi.Pointer<ffi.Pointer<ffi.Uint8>>,
      ffi.Pointer<ffi.Uint64>,
    ) fn,
  ) {
    final outBytes = calloc<ffi.Pointer<ffi.Uint8>>();
    final outSize = calloc<ffi.Uint64>();
    try {
      _check(handle, fn(handle, outBytes, outSize));
      final ptr = outBytes.value;
      final size = outSize.value;
      if (ptr == ffi.nullptr || size <= 0) {
        if (ptr != ffi.nullptr) _freeMemory(ptr.cast());
        return Uint8List(0);
      }
      final copy = Uint8List.fromList(ptr.asTypedList(size));
      _freeMemory(ptr.cast());
      return copy;
    } finally {
      calloc.free(outBytes);
      calloc.free(outSize);
    }
  }

  bool get supportsRenderSceneBinary => _getRenderSceneBinary != null;

  Uint8List getRenderSceneBinary(ffi.Pointer<ffi.Void> handle) =>
      _readOwnedBytes(handle, _getRenderSceneBinary!);

  Uint8List getRenderSceneBinaryFullPrimary(ffi.Pointer<ffi.Void> handle) {
    final fn = _getRenderSceneBinaryFullPrimary;
    if (fn == null) return getRenderSceneBinary(handle);
    return _readOwnedBytes(handle, fn);
  }

  Uint8List getRenderSceneBinaryNearLevel(
    ffi.Pointer<ffi.Void> handle,
    int activeLevelId, {
    int adjacentLevelCount = 1,
  }) {
    final fn = _getRenderSceneBinaryNearLevel;
    if (fn == null) return getRenderSceneBinary(handle);
    return _readOwnedBytes(
      handle,
      (h, outBytes, outSize) =>
          fn(h, activeLevelId, adjacentLevelCount, outBytes, outSize),
    );
  }

  Uint8List getRenderSceneBinaryPrimary(
    ffi.Pointer<ffi.Void> handle,
    int activeLevelId,
  ) {
    final fn = _getRenderSceneBinaryPrimary;
    if (fn == null) return getRenderSceneBinary(handle);
    return _readOwnedBytes(
      handle,
      (h, outBytes, outSize) => fn(h, activeLevelId, outBytes, outSize),
    );
  }

  Uint8List getRenderSceneBinaryOpenings(
    ffi.Pointer<ffi.Void> handle,
    int activeLevelId,
  ) {
    final fn = _getRenderSceneBinaryOpenings;
    if (fn == null) return getRenderSceneBinary(handle);
    return _readOwnedBytes(
      handle,
      (h, outBytes, outSize) => fn(h, activeLevelId, outBytes, outSize),
    );
  }

  String getEngineVersion(ffi.Pointer<ffi.Void> handle) =>
      _readOwnedString(handle, _getEngineVersion);
  String getApiVersion(ffi.Pointer<ffi.Void> handle) =>
      _readOwnedString(handle, _getApiVersion);
  String getRenderSceneJson(ffi.Pointer<ffi.Void> handle) =>
      _readOwnedString(handle, _getRenderSceneJson);
  String getRenderSceneJsonFullPrimary(ffi.Pointer<ffi.Void> handle) {
    final fn = _getRenderSceneJsonFullPrimary;
    if (fn == null) {
      return getRenderSceneJson(handle);
    }
    return _readOwnedString(handle, fn);
  }
  String getRenderSceneJsonNearLevel(
    ffi.Pointer<ffi.Void> handle,
    int activeLevelId, {
    int adjacentLevelCount = 1,
  }) {
    final out = calloc<ffi.Pointer<Utf8>>();
    try {
      _check(
        handle,
        _getRenderSceneJsonNearLevel(
          handle,
          activeLevelId,
          adjacentLevelCount,
          out,
        ),
      );
      final value = out.value.toDartString();
      _freeString(out.value);
      return value;
    } finally {
      calloc.free(out);
    }
  }

  String getRenderSceneJsonPrimary(
    ffi.Pointer<ffi.Void> handle,
    int activeLevelId,
  ) {
    final fn = _getRenderSceneJsonPrimary;
    if (fn == null) {
      return getRenderSceneJson(handle);
    }
    final out = calloc<ffi.Pointer<Utf8>>();
    try {
      _check(
        handle,
        fn(handle, activeLevelId, out),
      );
      final value = out.value.toDartString();
      _freeString(out.value);
      return value;
    } finally {
      calloc.free(out);
    }
  }

  String getRenderSceneJsonOpenings(
    ffi.Pointer<ffi.Void> handle,
    int activeLevelId,
  ) {
    final fn = _getRenderSceneJsonOpenings;
    if (fn == null) {
      return '';
    }
    final out = calloc<ffi.Pointer<Utf8>>();
    try {
      _check(
        handle,
        fn(handle, activeLevelId, out),
      );
      final value = out.value.toDartString();
      _freeString(out.value);
      return value;
    } finally {
      calloc.free(out);
    }
  }

  String getSectionSceneJson(
    ffi.Pointer<ffi.Void> handle,
    RenderScenePoint start,
    RenderScenePoint end,
  ) {
    final out = calloc<ffi.Pointer<Utf8>>();
    final startValue = calloc<TbeVec2>();
    final endValue = calloc<TbeVec2>();
    try {
      startValue.ref
        ..x = start.x
        ..y = start.y;
      endValue.ref
        ..x = end.x
        ..y = end.y;
      _check(
        handle,
        _getSectionSceneJson(
          handle,
          startValue.ref,
          endValue.ref,
          out,
        ),
      );
      final value = out.value.toDartString();
      _freeString(out.value);
      return value;
    } finally {
      calloc.free(out);
      calloc.free(startValue);
      calloc.free(endValue);
    }
  }

  String saveProjectJson(ffi.Pointer<ffi.Void> handle) =>
      _readOwnedString(handle, _projectSaveJson);

  int primaryLevelId(ffi.Pointer<ffi.Void> handle) {
    final out = calloc<ffi.Uint64>();
    try {
      _check(handle, _primaryLevelId(handle, out));
      return out.value;
    } finally {
      calloc.free(out);
    }
  }

  void configureInteractiveSession(ffi.Pointer<ffi.Void> handle) {
    // C++ enum order: BatterySaver=0, InteractivePreview=0.
    _check(handle, _setPerformanceProfile(handle, 0));
    _check(handle, _setComputeMode(handle, 0));
  }

  int createResidentialTemplate(
    ffi.Pointer<ffi.Void> handle, {
    required int buildingCount,
    required int storyCount,
  }) {
    final out = calloc<ffi.Uint64>();
    try {
      _check(
        handle,
        _createResidentialTemplate(handle, buildingCount, storyCount, out),
      );
      return out.value;
    } finally {
      calloc.free(out);
    }
  }

  int createShowcaseTemplate(
    ffi.Pointer<ffi.Void> handle, {
    required int templateKind,
  }) {
    final out = calloc<ffi.Uint64>();
    try {
      _check(
        handle,
        _createShowcaseTemplate(handle, templateKind, out),
      );
      return out.value;
    } finally {
      calloc.free(out);
    }
  }

  int getSchemaVersion(ffi.Pointer<ffi.Void> handle) {
    final out = calloc<ffi.Int32>();
    try {
      _check(handle, _getSchemaVersion(handle, out));
      return out.value;
    } finally {
      calloc.free(out);
    }
  }

  void loadProjectJson(ffi.Pointer<ffi.Void> handle, String json) {
    final jsonPtr = json.toNativeUtf8();
    try {
      _check(handle, _projectLoadJson(handle, jsonPtr));
    } finally {
      calloc.free(jsonPtr);
    }
  }

  void loadProjectBinary(ffi.Pointer<ffi.Void> handle, Uint8List bytes) {
    final ptr = calloc<ffi.Uint8>(bytes.length);
    final byteList = ptr.asTypedList(bytes.length);
    byteList.setAll(0, bytes);
    try {
      _check(handle, _projectLoadBinary(handle, ptr, bytes.length));
    } finally {
      calloc.free(ptr);
    }
  }

  Uint8List saveProjectBinary(ffi.Pointer<ffi.Void> handle) {
    final outPtr = calloc<ffi.Pointer<ffi.Uint8>>();
    final outSize = calloc<ffi.Size>();
    try {
      _check(handle, _projectSaveBinary(handle, outPtr, outSize));
      final size = outSize.value;
      final ptr = outPtr.value;
      if (size == 0 || ptr.address == 0) {
        return Uint8List(0);
      }
      final copied = Uint8List.fromList(ptr.asTypedList(size));
      _freeBinaryBuffer(ptr);
      return copied;
    } finally {
      calloc.free(outPtr);
      calloc.free(outSize);
    }
  }

  void newProject(ffi.Pointer<ffi.Void> handle, String projectName) {
    final namePtr = projectName.toNativeUtf8();
    try {
      _check(handle, _projectNew(handle, namePtr));
    } finally {
      calloc.free(namePtr);
    }
  }


  void undo(ffi.Pointer<ffi.Void> handle) {
    _check(handle, _undo(handle));
  }

  void redo(ffi.Pointer<ffi.Void> handle) {
    _check(handle, _redo(handle));
  }

  ({int undoCount, int redoCount}) historyCounts(
    ffi.Pointer<ffi.Void> handle,
  ) {
    final undoCount = calloc<ffi.Uint64>();
    final redoCount = calloc<ffi.Uint64>();
    try {
      _check(handle, _getHistoryCounts(handle, undoCount, redoCount));
      return (undoCount: undoCount.value, redoCount: redoCount.value);
    } finally {
      calloc.free(undoCount);
      calloc.free(redoCount);
    }
  }

  void importProjectPackage(ffi.Pointer<ffi.Void> handle, String path) {
    final pathPtr = path.toNativeUtf8();
    try {
      _check(handle, _importProjectPackage(handle, pathPtr, 2));
    } finally {
      calloc.free(pathPtr);
    }
  }

  void importIfc(ffi.Pointer<ffi.Void> handle, String path) {
    final pathPtr = path.toNativeUtf8();
    try {
      _check(handle, _importIfc(handle, pathPtr, 2));
    } finally {
      calloc.free(pathPtr);
    }
  }

  BimRuntimeCacheStats compileBimCache(
    ffi.Pointer<ffi.Void> handle, {
    required String sourceIfcPath,
    required String cachePath,
  }) =>
      _runBimCacheOperation(
        handle,
        sourceIfcPath: sourceIfcPath,
        cachePath: cachePath,
        operation: _compileBimCache,
      );

  BimRuntimeCacheStats inspectBimCache(
    ffi.Pointer<ffi.Void> handle, {
    required String sourceIfcPath,
    required String cachePath,
  }) =>
      _runBimCacheOperation(
        handle,
        sourceIfcPath: sourceIfcPath,
        cachePath: cachePath,
        operation: _inspectBimCache,
      );

  BimRuntimeCacheStats _runBimCacheOperation(
    ffi.Pointer<ffi.Void> handle, {
    required String sourceIfcPath,
    required String cachePath,
    required _BimCacheDart operation,
  }) {
    final sourcePtr = sourceIfcPath.toNativeUtf8();
    final cachePtr = cachePath.toNativeUtf8();
    final stats = calloc<TbeBimCacheStats>();
    try {
      _check(handle, operation(handle, sourcePtr, cachePtr, stats));
      return BimRuntimeCacheStats(
        formatVersion: stats.ref.formatVersion,
        sourceValid: stats.ref.sourceValid != 0,
        sourceObjectCount: stats.ref.sourceObjectCount,
        sourceTriangleCount: stats.ref.sourceTriangleCount,
        chunkCount: stats.ref.chunkCount,
        primitiveCount: stats.ref.primitiveCount,
        bvhNodeCount: stats.ref.bvhNodeCount,
        byteSize: stats.ref.byteSize,
      );
    } finally {
      calloc.free(sourcePtr);
      calloc.free(cachePtr);
      calloc.free(stats);
    }
  }

  void exportIfc(ffi.Pointer<ffi.Void> handle, String path) {
    final pathPtr = path.toNativeUtf8();
    try {
      _check(handle, _exportIfc(handle, pathPtr));
    } finally {
      calloc.free(pathPtr);
    }
  }

  Map<String, dynamic> getUnitSettings(ffi.Pointer<ffi.Void> handle) {
    final json = _readOwnedString(handle, _getUnitSettings);
    final decoded = jsonDecode(json);
    if (decoded is! Map) {
      throw TbeApiException('Invalid unit settings response');
    }
    return decoded.cast<String, dynamic>();
  }

  void setUnitSettings(
    ffi.Pointer<ffi.Void> handle, {
    required String system,
    required String length,
    required String angle,
  }) {
    final systemPtr = system.toNativeUtf8();
    final lengthPtr = length.toNativeUtf8();
    final anglePtr = angle.toNativeUtf8();
    try {
      _check(handle, _setUnitSettings(handle, systemPtr, lengthPtr, anglePtr));
    } finally {
      calloc.free(systemPtr);
      calloc.free(lengthPtr);
      calloc.free(anglePtr);
    }
  }

  ValidationSummary validate(ffi.Pointer<ffi.Void> handle) {
    final summary = calloc<TbeValidationSummary>();
    try {
      _check(handle, _validate(handle, summary));
      return ValidationSummary(
        issueCount: summary.ref.issueCount,
        warningCount: summary.ref.warningCount,
        errorCount: summary.ref.errorCount,
      );
    } finally {
      calloc.free(summary);
    }
  }

  ScheduleSummary schedules(ffi.Pointer<ffi.Void> handle) {
    final summary = calloc<TbeScheduleSummary>();
    try {
      _check(handle, _generateSchedules(handle, summary));
      return ScheduleSummary(
        wallRows: summary.ref.wallRows,
        openingRows: summary.ref.openingRows,
        roomRows: summary.ref.roomRows,
        slabRows: summary.ref.slabRows,
        roofRows: summary.ref.roofRows,
        columnRows: summary.ref.columnRows,
        beamRows: summary.ref.beamRows,
        stairRows: summary.ref.stairRows,
        floorRows: summary.ref.floorRows,
        ceilingRows: summary.ref.ceilingRows,
        materialTakeoffRows: summary.ref.materialTakeoffRows,
      );
    } finally {
      calloc.free(summary);
    }
  }

  void exportSvg(ffi.Pointer<ffi.Void> handle, String path) {
    final pathPtr = path.toNativeUtf8();
    try {
      _check(handle, _exportSvg(handle, pathPtr));
    } finally {
      calloc.free(pathPtr);
    }
  }

  void exportPackage(ffi.Pointer<ffi.Void> handle, String path) {
    final pathPtr = path.toNativeUtf8();
    try {
      _check(handle, _exportPackage(handle, pathPtr));
    } finally {
      calloc.free(pathPtr);
    }
  }

  List<HitCandidateView> hitTestCandidates(
    ffi.Pointer<ffi.Void> handle,
    int levelId,
    double x,
    double y, {
    double toleranceMeters = 0.25,
  }) {
    final result = calloc<TbeHitTestCandidatesResult>();
    final point = calloc<TbeVec2>();
    point.ref
      ..x = x
      ..y = y;
    try {
      _check(
          handle,
          _hitTestCandidates(
              handle, levelId, point.ref, toleranceMeters, result));
      final count = result.ref.candidateCount;
      final views = <HitCandidateView>[];
      for (var index = 0; index < count; index += 1) {
        final candidate = result.ref.candidates[index];
        views.add(
          HitCandidateView(
            elementId: candidate.elementId,
            elementKind: candidate.elementKind,
            hitKind: candidate.hitKind,
            distanceMeters: candidate.distanceMeters,
            priority: candidate.priority,
          ),
        );
      }
      return views;
    } finally {
      if (result.ref.candidates != ffi.nullptr) {
        _freeMemory(result.ref.candidates.cast());
      }
      calloc.free(result);
      calloc.free(point);
    }
  }

  List<int> queryRect(
    ffi.Pointer<ffi.Void> handle,
    int levelId, {
    required double minX,
    required double minY,
    required double maxX,
    required double maxY,
  }) {
    final result = calloc<TbeElementIdListResult>();
    final bounds = calloc<TbeRect2>();
    bounds.ref
      ..minX = minX
      ..minY = minY
      ..maxX = maxX
      ..maxY = maxY;
    try {
      _check(handle, _queryRect(handle, levelId, bounds.ref, result));
      return <int>[
        for (var index = 0; index < result.ref.count; index += 1)
          result.ref.elementIds[index],
      ];
    } finally {
      if (result.ref.elementIds != ffi.nullptr) {
        _freeMemory(result.ref.elementIds.cast());
      }
      calloc.free(result);
      calloc.free(bounds);
    }
  }

  String lastError(ffi.Pointer<ffi.Void> handle) =>
      _lastError(handle).toDartString();

  void _check(ffi.Pointer<ffi.Void> handle, int status) {
    if (status != 0) {
      throw TbeApiException(lastError(handle));
    }
  }
}
