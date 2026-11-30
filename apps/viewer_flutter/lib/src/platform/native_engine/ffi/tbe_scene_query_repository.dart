part of 'tbe_ffi.dart';

/// Read-only native scene boundary used by the Flutter gateways.
///
/// It owns JSON-to-RenderScene conversion, nearby/full scene policy and
/// spatial hit-test calls. Authoring and project persistence stay outside this
/// module so a query cannot accidentally mutate the native document.
final class TbeSceneQueryRepository {
  TbeSceneQueryRepository({
    required TbeViewerApi api,
    required ffi.Pointer<ffi.Void>? Function() handle,
    required int Function() activeLevelId,
    required bool Function() fullSceneRenderScope,
    void Function(int objectCount)? onObjectCountObserved,
  })  : _api = api,
        _handle = handle,
        _activeLevelId = activeLevelId,
        _fullSceneRenderScope = fullSceneRenderScope,
        _onObjectCountObserved = onObjectCountObserved;

  final TbeViewerApi _api;
  final ffi.Pointer<ffi.Void>? Function() _handle;
  final int Function() _activeLevelId;
  final bool Function() _fullSceneRenderScope;
  final void Function(int objectCount)? _onObjectCountObserved;

  Future<RenderSceneLoadResult> _loadScene({
    required String label,
    required Uint8List Function(ffi.Pointer<ffi.Void> handle) binaryCall,
    required String Function(ffi.Pointer<ffi.Void> handle) jsonCall,
  }) async {
    final handle = _requireHandle();
    final timer = Stopwatch()..start();
    if (_api.supportsRenderSceneBinary) {
      final bytes = binaryCall(handle);
      timer.stop();
      final source = 'engine:$label (bin) · '
          '${timer.elapsedMilliseconds} ms · ${bytes.length ~/ 1024} KiB';
      final result = await parseRenderSceneBinaryAsync(bytes, source: source);
      final count = result.scene?.objects.length;
      if (count != null) {
        _onObjectCountObserved?.call(count);
      }
      return result;
    }
    final json = jsonCall(handle);
    timer.stop();
    final source = 'engine:$label · '
        '${timer.elapsedMilliseconds} ms · ${json.length ~/ 1024} KiB';
    final result = await parseRenderSceneJsonAsync(json, source: source);
    final count = result.scene?.objects.length;
    if (count != null) {
      _onObjectCountObserved?.call(count);
    }
    return result;
  }

  Future<RenderSceneLoadResult> currentRenderScene() async {
    final levelId = _activeLevelId();
    final nearby = !_fullSceneRenderScope() && levelId > 0;
    return _loadScene(
      label: nearby ? 'nearby levels active=$levelId' : 'full 3D snapshot',
      binaryCall: (handle) {
        if (nearby) {
          try {
            return _api.getRenderSceneBinaryNearLevel(handle, levelId);
          } catch (_) {}
        }
        return _api.getRenderSceneBinary(handle);
      },
      jsonCall: (handle) {
        if (nearby) {
          try {
            return _api.getRenderSceneJsonNearLevel(handle, levelId);
          } catch (_) {}
        }
        return _api.getRenderSceneJson(handle);
      },
    );
  }

  Future<RenderSceneLoadResult> currentPrimaryRenderScene() async {
    final levelId = _activeLevelId();
    final nearby = !_fullSceneRenderScope() && levelId > 0;
    return _loadScene(
      label: nearby ? 'primary active=$levelId' : 'primary full fallback',
      binaryCall: (handle) {
        if (nearby) {
          try {
            return _api.getRenderSceneBinaryPrimary(handle, levelId);
          } catch (_) {}
        }
        return _api.getRenderSceneBinary(handle);
      },
      jsonCall: (handle) {
        if (nearby) {
          try {
            return _api.getRenderSceneJsonPrimary(handle, levelId);
          } catch (_) {}
        }
        return _api.getRenderSceneJson(handle);
      },
    );
  }

  Future<RenderSceneLoadResult> currentFullPrimaryRenderScene() async {
    return _loadScene(
      label: 'full primary all-levels',
      binaryCall: (handle) => _api.getRenderSceneBinaryFullPrimary(handle),
      jsonCall: (handle) => _api.getRenderSceneJsonFullPrimary(handle),
    );
  }

  Future<RenderSceneLoadResult> currentOpeningsRenderScene() async {
    final levelId = _activeLevelId();
    final nearby = !_fullSceneRenderScope() && levelId > 0;
    return _loadScene(
      label: nearby ? 'openings active=$levelId' : 'openings full fallback',
      binaryCall: (handle) {
        if (nearby) {
          try {
            return _api.getRenderSceneBinaryOpenings(handle, levelId);
          } catch (_) {}
        }
        return _api.getRenderSceneBinary(handle);
      },
      jsonCall: (handle) {
        if (nearby) {
          try {
            return _api.getRenderSceneJsonOpenings(handle, levelId);
          } catch (_) {}
        }
        return _api.getRenderSceneJson(handle);
      },
    );
  }

  Future<RenderSceneLoadResult> sectionScene(
    RenderScenePoint start,
    RenderScenePoint end,
  ) async {
    final json = _api.getSectionSceneJson(_requireHandle(), start, end);
    return parseRenderSceneJsonAsync(json, source: 'engine:section');
  }

  List<HitCandidateView> hitTest(
    double modelX,
    double modelY, {
    double toleranceMeters = 0.25,
  }) {
    return _api.hitTestCandidates(
      _requireHandle(),
      _activeLevelId(),
      modelX,
      modelY,
      toleranceMeters: toleranceMeters,
    );
  }

  ffi.Pointer<ffi.Void> _requireHandle() {
    final handle = _handle();
    if (handle == null) {
      throw TbeApiException('No loaded project');
    }
    return handle;
  }
}
