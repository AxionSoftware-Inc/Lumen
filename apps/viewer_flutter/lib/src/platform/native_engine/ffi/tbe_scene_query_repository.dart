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
  })  : _api = api,
        _handle = handle,
        _activeLevelId = activeLevelId,
        _fullSceneRenderScope = fullSceneRenderScope;

  final TbeViewerApi _api;
  final ffi.Pointer<ffi.Void>? Function() _handle;
  final int Function() _activeLevelId;
  final bool Function() _fullSceneRenderScope;

  Future<RenderSceneLoadResult> currentRenderScene() async {
    final handle = _requireHandle();
    final levelId = _activeLevelId();
    final timer = Stopwatch()..start();
    final nearby = !_fullSceneRenderScope() && levelId > 0;
    String json;
    var usedNearby = false;
    if (nearby) {
      try {
        json = _api.getRenderSceneJsonNearLevel(handle, levelId);
        usedNearby = true;
      } catch (_) {
        json = _api.getRenderSceneJson(handle);
      }
    } else {
      json = _api.getRenderSceneJson(handle);
    }
    timer.stop();
    final source = usedNearby
        ? 'engine:nearby levels active=$levelId · '
            '${timer.elapsedMilliseconds} ms · ${json.length ~/ 1024} KiB'
        : 'engine:full 3D snapshot · ${timer.elapsedMilliseconds} ms · '
            '${json.length ~/ 1024} KiB';
    return parseRenderSceneJsonAsync(json, source: source);
  }

  Future<RenderSceneLoadResult> currentPrimaryRenderScene() async {
    final handle = _requireHandle();
    final levelId = _activeLevelId();
    final timer = Stopwatch()..start();
    final nearby = !_fullSceneRenderScope() && levelId > 0;
    String json;
    var usedNearby = false;
    if (nearby) {
      try {
        json = _api.getRenderSceneJsonPrimary(handle, levelId);
        usedNearby = true;
      } catch (_) {
        json = _api.getRenderSceneJson(handle);
      }
    } else {
      json = _api.getRenderSceneJson(handle);
    }
    timer.stop();
    final source = usedNearby
        ? 'engine:primary active=$levelId · '
            '${timer.elapsedMilliseconds} ms · ${json.length ~/ 1024} KiB'
        : 'engine:primary full fallback · '
            '${timer.elapsedMilliseconds} ms · ${json.length ~/ 1024} KiB';
    return parseRenderSceneJsonAsync(json, source: source);
  }

  Future<RenderSceneLoadResult> currentFullPrimaryRenderScene() async {
    final handle = _requireHandle();
    final timer = Stopwatch()..start();
    final json = _api.getRenderSceneJsonFullPrimary(handle);
    timer.stop();
    final source = 'engine:full primary all-levels · '
        '${timer.elapsedMilliseconds} ms · ${json.length ~/ 1024} KiB';
    return parseRenderSceneJsonAsync(json, source: source);
  }

  Future<RenderSceneLoadResult> currentOpeningsRenderScene() async {
    final handle = _requireHandle();
    final levelId = _activeLevelId();
    final timer = Stopwatch()..start();
    final nearby = !_fullSceneRenderScope() && levelId > 0;
    String json;
    var usedNearby = false;
    if (nearby) {
      try {
        json = _api.getRenderSceneJsonOpenings(handle, levelId);
        usedNearby = true;
      } catch (_) {
        json = _api.getRenderSceneJson(handle);
      }
    } else {
      json = _api.getRenderSceneJson(handle);
    }
    timer.stop();
    final source = usedNearby
        ? 'engine:openings active=$levelId · '
            '${timer.elapsedMilliseconds} ms · ${json.length ~/ 1024} KiB'
        : 'engine:openings full fallback · '
            '${timer.elapsedMilliseconds} ms · ${json.length ~/ 1024} KiB';
    return parseRenderSceneJsonAsync(json, source: source);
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
