import '../../../app/settings/app_settings_model.dart';
import '../domain/lumen_project.dart';
import '../domain/viewer_project_item.dart';

class PickedLibraryAsset {
  const PickedLibraryAsset({
    required this.path,
    required this.cleanup,
  });

  final String path;
  final Future<void> Function() cleanup;
}

class ViewerOperationException implements Exception {
  const ViewerOperationException(this.message);

  final String message;

  @override
  String toString() => message;
}

abstract interface class ViewerProjectRepository {
  Future<List<LumenProject>> listSaved();

  Future<List<ViewerProjectItem>> listExternalModels();

  Future<LumenProject> createProject({
    required String name,
    required bool isExterior,
    String? templateId,
  });

  Future<LumenProject?> importProjectFromPicker({LumenProject? into});

  Future<void> deleteProject(LumenProject project);
}

abstract interface class LibraryAssetFilePicker {
  Future<PickedLibraryAsset?> pickLibraryAsset();
}

abstract interface class SettingsRepository {
  Future<ViewerAppSettings> load();

  Future<void> save(ViewerAppSettings settings);
}

abstract interface class ViewportChannelGateway {
  void attachView(
    int viewId, {
    required void Function(Map<Object?, Object?>? payload) onMaterialSelection,
    required void Function(Map<Object?, Object?> payload) onLibraryState,
    void Function(Map<Object?, Object?> payload)? onInteriorLightsState,
  });

  void detachView();

  // Lighting & environment channel
  Future<Map<String, double>?> getSunAngles();
  Future<void> setLighting(Map<String, Object> payload);
  Future<void> setOrbitPreferences(Map<String, Object> payload);
  Future<void> setGround(String surface);
  Future<void> setBackgroundCity(bool enabled);
  Future<void> setCityConfig(Map<String, Object> config);
  Future<void> setClayRender(bool enabled);
  Future<void> setInteriorBackdrop(String mode);
  Future<void> setWind(Map<String, Object> config);
  Future<void> setGrass(Map<String, Object> config);
  Future<void> setTreeDensity(double density);
  Future<void> setTreeHeight(double height);
  Future<void> setTreeFamily(String family);
  Future<void> setLandscapeZoneMode(Map<String, Object?> config);
  Future<void> clearLandscapeZone();
  Future<Map<Object?, Object?>?> getInteriorLights();
  Future<Map<Object?, Object?>?> setInteriorLightsMode(String mode);
  Future<Map<Object?, Object?>?> setInteriorLightPlaceMode(
    String? category, {
    bool browseMode = false,
  });
  Future<Map<Object?, Object?>?> addInteriorLightAtCamera(String category);
  Future<Map<Object?, Object?>?> selectInteriorLight(String? id);
  Future<Map<Object?, Object?>?> updateInteriorLight(
    Map<String, Object?> payload,
  );
  Future<Map<Object?, Object?>?> updateInteriorLightCategory(
    Map<String, Object?> payload,
  );
  Future<Map<Object?, Object?>?> duplicateInteriorLight(String id);
  Future<Map<Object?, Object?>?> deleteInteriorLight(String id);
  Future<Map<Object?, Object?>?> clearUserInteriorLights();

  // Material channel
  Future<List<Map<Object?, Object?>>?> getMaterialCatalog();
  Future<void> setMaterialMode(bool enabled);
  Future<Map<Object?, Object?>?> invokeMaterial(
    String method,
    Map<String, Object?> arguments,
  );

  // Navigation / floors / transform / export channel
  Future<Map<String, dynamic>?> getFloors();
  Future<void> setFloorExplode(double amount);
  Future<void> selectFloor(int? index);
  Future<void> enterFloor(int index);
  Future<Map<Object?, Object?>?> getModelTransform();
  Future<void> setMoveMode(bool enabled);
  Future<void> setModelTransform(Map<String, Object> payload);
  Future<Map<Object?, Object?>?> snapModelToGround();
  Future<Map<Object?, Object?>?> resetModelTransform();
  Future<Map<String, dynamic>?> capturePhoto();
  Future<Map<String, dynamic>?> exportVideo({
    required String resolution,
    required int durationSeconds,
  });
  Future<void> cancelExport();
  Future<bool?> setPresentation(bool enabled);

  // Library channel (dedicated `lumen/visualization_library/$viewId`)
  Future<Map<Object?, Object?>?> libraryGetState();
  Future<void> librarySetMode(Map<String, Object?> payload);
  Future<void> libraryDropAt({
    required String assetId,
    required double x,
    required double y,
  });
  Future<Map<Object?, Object?>?> libraryPlaceAtCamera(String assetId);
  Future<Map<Object?, Object?>?> libraryPlaceBulkTest({
    required String assetId,
    required int count,
  });
  Future<Map<Object?, Object?>?> libraryPlaceUniqueTest(int count);
  Future<Map<Object?, Object?>?> libraryPlaceShowcase();
  Future<Map<Object?, Object?>?> librarySelect(String? instanceId);
  Future<Map<Object?, Object?>?> libraryUpdateTransform(
      Map<String, Object?> payload);
  Future<Map<Object?, Object?>?> libraryDuplicateSelected();
  Future<Map<Object?, Object?>?> libraryDeleteSelected();
  Future<Map<Object?, Object?>?> libraryClearAll();
  Future<Map<Object?, Object?>?> libraryImportFile(String path);
  Future<Map<Object?, Object?>?> libraryDeleteUserAsset(String assetId);

  void dispose();
}
