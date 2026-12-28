import 'package:flutter/services.dart';

import '../application/viewer_ports.dart';

/// Flutter MethodChannel adapter bridging the four native viewport channels:
/// - `lumen/visualization_lighting`
/// - `lumen/visualization_materials/$viewId`
/// - `lumen/visualization_navigation/$viewId`
/// - `lumen/visualization_library/$viewId`
final class MethodChannelViewportGateway implements ViewportChannelGateway {
  MethodChannelViewportGateway();

  static const MethodChannel _lightingChannel =
      MethodChannel('lumen/visualization_lighting');

  MethodChannel? _materialChannel;
  MethodChannel? _navChannel;
  MethodChannel? _libraryChannel;
  void Function(Map<Object?, Object?> payload)? _onInteriorLightsState;

  @override
  void attachView(
    int viewId, {
    required void Function(Map<Object?, Object?>? payload) onMaterialSelection,
    required void Function(Map<Object?, Object?> payload) onLibraryState,
    void Function(Map<Object?, Object?> payload)? onInteriorLightsState,
  }) {
    detachView();
    _onInteriorLightsState = onInteriorLightsState;
    _lightingChannel.setMethodCallHandler((call) async {
      if (call.method != 'interiorLightsState') return;
      final payload = call.arguments as Map<Object?, Object?>?;
      if (payload != null) _onInteriorLightsState?.call(payload);
    });
    final materialChannel =
        MethodChannel('lumen/visualization_materials/$viewId');
    final navChannel = MethodChannel('lumen/visualization_navigation/$viewId');
    final libraryChannel = MethodChannel('lumen/visualization_library/$viewId');

    _materialChannel = materialChannel;
    _navChannel = navChannel;
    _libraryChannel = libraryChannel;

    materialChannel.setMethodCallHandler((call) async {
      if (_materialChannel != materialChannel || call.method != 'selection') {
        return;
      }
      final payload = call.arguments as Map<Object?, Object?>?;
      onMaterialSelection(payload);
    });

    libraryChannel.setMethodCallHandler((call) async {
      if (_libraryChannel != libraryChannel || call.method != 'libraryState') {
        return;
      }
      final payload = call.arguments as Map<Object?, Object?>?;
      if (payload != null) onLibraryState(payload);
    });
  }

  @override
  void detachView() {
    _lightingChannel.setMethodCallHandler(null);
    _onInteriorLightsState = null;
    _materialChannel?.setMethodCallHandler(null);
    _libraryChannel?.setMethodCallHandler(null);
    _materialChannel = null;
    _navChannel = null;
    _libraryChannel = null;
  }

  // Lighting & environment
  @override
  Future<Map<String, double>?> getSunAngles() async {
    try {
      return await _lightingChannel
          .invokeMapMethod<String, double>('getSunAngles');
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<void> setLighting(Map<String, Object> payload) =>
      _safeVoid(_lightingChannel, 'setLighting', payload);

  @override
  Future<void> setOrbitPreferences(Map<String, Object> payload) =>
      _safeVoid(_lightingChannel, 'setOrbitPreferences', payload);

  @override
  Future<void> setGround(String surface) =>
      _safeVoid(_lightingChannel, 'setGround', surface);

  @override
  Future<void> setBackgroundCity(bool enabled) =>
      _safeVoid(_lightingChannel, 'setBackgroundCity', enabled);

  @override
  Future<void> setCityConfig(Map<String, Object> config) =>
      _safeVoid(_lightingChannel, 'setCityConfig', config);

  @override
  Future<void> setClayRender(bool enabled) =>
      _safeVoid(_lightingChannel, 'setClayRender', enabled);

  @override
  Future<void> setInteriorBackdrop(String mode) =>
      _safeVoid(_lightingChannel, 'setInteriorBackdrop', mode);

  @override
  Future<void> setWind(Map<String, Object> config) =>
      _safeVoid(_lightingChannel, 'setWind', config);

  @override
  Future<void> setGrass(Map<String, Object> config) =>
      _safeVoid(_lightingChannel, 'setGrass', config);

  @override
  Future<void> setTreeDensity(double density) =>
      _safeVoid(_lightingChannel, 'setTreeDensity', density);

  @override
  Future<void> setTreeHeight(double height) =>
      _safeVoid(_lightingChannel, 'setTreeHeight', height);

  @override
  Future<void> setTreeFamily(String family) =>
      _safeVoid(_lightingChannel, 'setTreeFamily', family);

  @override
  Future<void> setLandscapeZoneMode(Map<String, Object?> config) =>
      _safeVoid(_lightingChannel, 'setLandscapeZoneMode', config);

  @override
  Future<void> clearLandscapeZone() =>
      _safeVoid(_lightingChannel, 'clearLandscapeZone');

  @override
  Future<Map<Object?, Object?>?> getInteriorLights() =>
      _safeMap(_lightingChannel, 'getInteriorLights');

  @override
  Future<Map<Object?, Object?>?> setInteriorLightsMode(String mode) =>
      _safeMap(_lightingChannel, 'setInteriorLightsMode', mode);

  @override
  Future<Map<Object?, Object?>?> setInteriorLightPlaceMode(
    String? category, {
    bool browseMode = false,
  }) =>
      _safeMap(_lightingChannel, 'setInteriorLightPlaceMode', <String, Object?>{
        'category': category,
        'browseMode': browseMode,
      });

  @override
  Future<Map<Object?, Object?>?> addInteriorLightAtCamera(String category) =>
      _safeMap(_lightingChannel, 'addInteriorLightAtCamera', <String, Object?>{
        'category': category,
      });

  @override
  Future<Map<Object?, Object?>?> selectInteriorLight(String? id) =>
      _safeMap(_lightingChannel, 'selectInteriorLight', id);

  @override
  Future<Map<Object?, Object?>?> updateInteriorLight(
    Map<String, Object?> payload,
  ) =>
      _safeMap(_lightingChannel, 'updateInteriorLight', payload);

  @override
  Future<Map<Object?, Object?>?> updateInteriorLightCategory(
    Map<String, Object?> payload,
  ) =>
      _safeMap(_lightingChannel, 'updateInteriorLightCategory', payload);

  @override
  Future<Map<Object?, Object?>?> duplicateInteriorLight(String id) =>
      _safeMap(_lightingChannel, 'duplicateInteriorLight', id);

  @override
  Future<Map<Object?, Object?>?> deleteInteriorLight(String id) =>
      _safeMap(_lightingChannel, 'deleteInteriorLight', id);

  @override
  Future<Map<Object?, Object?>?> clearUserInteriorLights() =>
      _safeMap(_lightingChannel, 'clearUserInteriorLights');

  // Materials
  @override
  Future<List<Map<Object?, Object?>>?> getMaterialCatalog() async {
    final channel = _materialChannel;
    if (channel == null) return null;
    try {
      return await channel.invokeListMethod<Map<Object?, Object?>>('catalog');
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<void> setMaterialMode(bool enabled) =>
      _safeVoid(_materialChannel, 'setMode', enabled);

  @override
  Future<Map<Object?, Object?>?> invokeMaterial(
    String method,
    Map<String, Object?> arguments,
  ) =>
      _safeMap(_materialChannel, method, arguments);

  // Navigation / floors / transform / export
  @override
  Future<Map<String, dynamic>?> getFloors() async {
    final channel = _navChannel;
    if (channel == null) return null;
    try {
      return await channel.invokeMapMethod<String, dynamic>('getFloors');
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> setFloorExplode(double amount) =>
      _safeVoid(_navChannel, 'setExplode', amount);

  @override
  Future<void> selectFloor(int? index) =>
      _safeVoid(_navChannel, 'selectFloor', index);

  @override
  Future<void> enterFloor(int index) =>
      _safeVoid(_navChannel, 'enterFloor', index);

  @override
  Future<Map<Object?, Object?>?> getModelTransform() =>
      _safeMap(_navChannel, 'getModelTransform');

  @override
  Future<void> setMoveMode(bool enabled) =>
      _safeVoid(_navChannel, 'setMoveMode', enabled);

  @override
  Future<void> setModelTransform(Map<String, Object> payload) =>
      _safeVoid(_navChannel, 'setModelTransform', payload);

  @override
  Future<Map<Object?, Object?>?> snapModelToGround() =>
      _safeMap(_navChannel, 'snapModelToGround');

  @override
  Future<Map<Object?, Object?>?> resetModelTransform() =>
      _safeMap(_navChannel, 'resetModelTransform');

  @override
  Future<Map<String, dynamic>?> capturePhoto() async {
    final channel = _navChannel;
    if (channel == null) return null;
    try {
      return await channel.invokeMapMethod<String, dynamic>('capturePhoto');
    } on PlatformException catch (e) {
      throw ViewerOperationException(e.message ?? e.code);
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<Map<String, dynamic>?> exportVideo({
    required String resolution,
    required int durationSeconds,
  }) async {
    final channel = _navChannel;
    if (channel == null) return null;
    try {
      return await channel.invokeMapMethod<String, dynamic>(
        'exportVideo',
        <String, dynamic>{
          'resolution': resolution,
          'duration': durationSeconds,
        },
      );
    } on PlatformException catch (e) {
      throw ViewerOperationException(e.message ?? e.code);
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<void> cancelExport() => _safeVoid(_navChannel, 'cancelExport');

  @override
  Future<bool?> setPresentation(bool enabled) async {
    final channel = _navChannel;
    if (channel == null) return null;
    try {
      return await channel.invokeMethod<bool>('setPresentation', enabled);
    } catch (_) {
      return null;
    }
  }

  // Library channel
  @override
  Future<Map<Object?, Object?>?> libraryGetState() =>
      _safeMap(_libraryChannel, 'libraryGetState');

  @override
  Future<void> librarySetMode(Map<String, Object?> payload) =>
      _safeVoid(_libraryChannel, 'librarySetMode', payload);

  @override
  Future<void> libraryDropAt({
    required String assetId,
    required double x,
    required double y,
  }) =>
      _safeVoid(_libraryChannel, 'libraryDropAt', <String, Object>{
        'assetId': assetId,
        'x': x,
        'y': y,
      });

  @override
  Future<Map<Object?, Object?>?> libraryPlaceAtCamera(String assetId) =>
      _safeMap(_libraryChannel, 'libraryPlaceAtCamera', assetId);

  @override
  Future<Map<Object?, Object?>?> libraryPlaceBulkTest({
    required String assetId,
    required int count,
  }) =>
      _safeMap(_libraryChannel, 'libraryPlaceBulkTest', <String, Object>{
        'assetId': assetId,
        'count': count,
      });

  @override
  Future<Map<Object?, Object?>?> libraryPlaceUniqueTest(int count) =>
      _safeMap(_libraryChannel, 'libraryPlaceUniqueTest', count);

  @override
  Future<Map<Object?, Object?>?> libraryPlaceShowcase() =>
      _safeMap(_libraryChannel, 'libraryPlaceShowcase');

  @override
  Future<Map<Object?, Object?>?> librarySelect(String? instanceId) =>
      _safeMap(_libraryChannel, 'librarySelect', instanceId);

  @override
  Future<Map<Object?, Object?>?> libraryUpdateTransform(
    Map<String, Object?> payload,
  ) =>
      _safeMap(_libraryChannel, 'libraryUpdateTransform', payload);

  @override
  Future<Map<Object?, Object?>?> libraryDuplicateSelected() =>
      _safeMap(_libraryChannel, 'libraryDuplicateSelected');

  @override
  Future<Map<Object?, Object?>?> libraryDeleteSelected() =>
      _safeMap(_libraryChannel, 'libraryDeleteSelected');

  @override
  Future<Map<Object?, Object?>?> libraryClearAll() =>
      _safeMap(_libraryChannel, 'libraryClearAll');

  @override
  Future<Map<Object?, Object?>?> libraryImportFile(String path) =>
      _safeMap(_libraryChannel, 'libraryImportFile', <String, Object?>{
        'path': path,
      });

  @override
  Future<Map<Object?, Object?>?> libraryDeleteUserAsset(String assetId) =>
      _safeMap(_libraryChannel, 'libraryDeleteUserAsset', assetId);

  Future<void> _safeVoid(
    MethodChannel? channel,
    String method, [
    Object? arguments,
  ]) async {
    if (channel == null) return;
    try {
      await channel.invokeMethod<void>(method, arguments);
    } on PlatformException {
      // View may be closing or busy.
    } on MissingPluginException {
      // View may not be mounted.
    }
  }

  Future<Map<Object?, Object?>?> _safeMap(
    MethodChannel? channel,
    String method, [
    Object? arguments,
  ]) async {
    if (channel == null) return null;
    try {
      return await channel.invokeMapMethod<Object?, Object?>(method, arguments);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  @override
  void dispose() {
    detachView();
  }
}
