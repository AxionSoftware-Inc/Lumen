import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/features/viewer/application/viewer_ports.dart';
import 'package:viewer_flutter/src/features/viewer/application/viewer_project_controller.dart';
import 'package:viewer_flutter/src/features/viewer/application/viewport_session_controller.dart';
import 'package:viewer_flutter/src/features/viewer/domain/lumen_project.dart';
import 'package:viewer_flutter/src/features/viewer/domain/viewer_project_item.dart';
import 'package:viewer_flutter/src/features/viewer/domain/viewport_models.dart';

void main() {
  group('ViewerProjectController', () {
    test('loads saved and external projects, creates, and deletes', () async {
      final repo = _FakeProjectRepository();
      final messages = <String>[];
      final controller = ViewerProjectController(
        repository: repo,
        onMessage: messages.add,
      );

      await controller.loadExternalModels();
      expect(controller.savedProjects, hasLength(1));
      expect(controller.externalProjects, hasLength(1));
      expect(controller.loadingExternal, isFalse);

      await controller.createProject(
        name: 'New Villa',
        templateId: 'modern_house',
        isExterior: true,
      );
      expect(controller.activeProject?.title, 'New Villa');
      expect(controller.savedProjects, hasLength(2));

      final created = controller.activeProject!.project!;
      controller.closeProject();
      expect(controller.activeProject, isNull);

      await controller.deleteProject(created);
      expect(controller.savedProjects, hasLength(1));
      expect(messages, contains('Loyiha o‘chirildi.'));
    });

    test('surfaces FormatException message when import fails', () async {
      final repo = _FakeProjectRepository()
        ..importError = const FormatException('Yaroqsiz model');
      final messages = <String>[];
      final controller = ViewerProjectController(
        repository: repo,
        onMessage: messages.add,
      );

      await controller.pickModel();
      expect(controller.projectBusy, isFalse);
      expect(messages, ['Yaroqsiz model']);
    });
  });

  group('ViewportSessionController', () {
    test('attaches view, syncs interior sun, opens materials & library',
        () async {
      final gateway = _FakeViewportGateway();
      final messages = <String>[];
      final controller = ViewportSessionController(
        gateway: gateway,
        libraryAssetPicker: _FakeLibraryPicker(),
        onMessage: messages.add,
      );
      const project = ViewerProjectItem(
        id: 'interyer1',
        title: 'Interyer 1',
        subtitle: 'Test',
        category: 'Interyer',
        sizeLabel: '1 MB',
        isExterior: false,
      );

      controller.resetForProject(project);
      controller.attachPlatformView(project, 7);
      await Future<void>.delayed(Duration.zero);

      expect(controller.viewId, 7);
      expect(controller.lighting.azimuth, 140);
      expect(controller.lighting.altitude, 32);

      controller.toggleInspector(ViewportInspector.materials);
      await Future<void>.delayed(Duration.zero);
      expect(controller.materialsOpen, isTrue);
      expect(controller.materialPresets, hasLength(1));
      expect(gateway.materialMode, isTrue);

      gateway.emitMaterialSelection(<Object?, Object?>{
        'id': 3,
        'name': 'Wall',
        'count': 2,
        'preset': 'plaster',
      });
      expect(controller.materialSelection?.name, 'Wall');

      controller.toggleInspector(ViewportInspector.library);
      await Future<void>.delayed(Duration.zero);
      expect(controller.libraryOpen, isTrue);
      expect(gateway.materialMode, isFalse);
      expect(controller.libraryState.placedCount, 2);

      gateway.emitLibraryState(<Object?, Object?>{
        'placedCount': 5,
        'visibleCount': 4,
      });
      expect(controller.libraryState.placedCount, 5);
      expect(controller.libraryState.visibleCount, 4);

      controller.dispose();
      expect(gateway.disposed, isTrue);
    });

    test('handles clay render and presentation toggles', () async {
      final gateway = _FakeViewportGateway();
      final controller = ViewportSessionController(
        gateway: gateway,
        libraryAssetPicker: _FakeLibraryPicker(),
      );
      const project = ViewerProjectItem(
        id: 'modern_house',
        title: 'House',
        subtitle: 'Test',
        category: 'Eksteryer',
        sizeLabel: '1 MB',
        isExterior: true,
      );

      controller.resetForProject(project);
      controller.attachPlatformView(project, 1);

      await controller.setClayRender(true);
      expect(controller.lighting.clayRender, isTrue);
      expect(gateway.clayEnabled, isTrue);

      await controller.togglePresentation();
      expect(controller.presentationMode, isTrue);
      expect(controller.inspector, isNull);

      controller.dispose();
    });
  });
}

final class _FakeProjectRepository implements ViewerProjectRepository {
  final List<LumenProject> saved = <LumenProject>[
    const LumenProject(
      id: 'project-1',
      name: 'Existing',
      isExterior: true,
      templateId: 'city',
    ),
  ];
  Object? importError;

  @override
  Future<List<LumenProject>> listSaved() async => List.of(saved);

  @override
  Future<List<ViewerProjectItem>> listExternalModels() async =>
      const <ViewerProjectItem>[
        ViewerProjectItem(
          id: 'ext-1',
          title: 'External',
          subtitle: 'GLB',
          category: 'Eksteryer',
          sizeLabel: '5.0 MB',
          isExterior: true,
        ),
      ];

  @override
  Future<LumenProject> createProject({
    required String name,
    required bool isExterior,
    String? templateId,
  }) async {
    final created = LumenProject(
      id: 'project-${saved.length + 1}',
      name: name,
      isExterior: isExterior,
      templateId: templateId,
    );
    saved.add(created);
    return created;
  }

  @override
  Future<LumenProject?> importProjectFromPicker({LumenProject? into}) async {
    if (importError != null) throw importError!;
    return null;
  }

  @override
  Future<void> deleteProject(LumenProject project) async {
    saved.removeWhere((p) => p.id == project.id);
  }
}

final class _FakeLibraryPicker implements LibraryAssetFilePicker {
  @override
  Future<PickedLibraryAsset?> pickLibraryAsset() async => null;
}

final class _FakeViewportGateway implements ViewportChannelGateway {
  void Function(Map<Object?, Object?>? payload)? _onMaterialSelection;
  void Function(Map<Object?, Object?> payload)? _onLibraryState;
  bool materialMode = false;
  bool clayEnabled = false;
  bool disposed = false;

  void emitMaterialSelection(Map<Object?, Object?>? payload) =>
      _onMaterialSelection?.call(payload);

  void emitLibraryState(Map<Object?, Object?> payload) =>
      _onLibraryState?.call(payload);

  @override
  void attachView(
    int viewId, {
    required void Function(Map<Object?, Object?>? payload) onMaterialSelection,
    required void Function(Map<Object?, Object?> payload) onLibraryState,
  }) {
    _onMaterialSelection = onMaterialSelection;
    _onLibraryState = onLibraryState;
  }

  @override
  void detachView() {
    _onMaterialSelection = null;
    _onLibraryState = null;
  }

  @override
  Future<Map<String, double>?> getSunAngles() async =>
      const <String, double>{'azimuth': 140, 'altitude': 32};

  @override
  Future<List<Map<Object?, Object?>>?> getMaterialCatalog() async =>
      const <Map<Object?, Object?>>[
        <Object?, Object?>{
          'id': 'plaster',
          'title': 'Plaster',
          'swatch': 0xCCCCCC,
        },
      ];

  @override
  Future<void> setMaterialMode(bool enabled) async {
    materialMode = enabled;
  }

  @override
  Future<void> setClayRender(bool enabled) async {
    clayEnabled = enabled;
  }

  @override
  Future<bool?> setPresentation(bool enabled) async => enabled;

  @override
  Future<Map<Object?, Object?>?> libraryGetState() async =>
      const <Object?, Object?>{'placedCount': 2, 'visibleCount': 2};

  @override
  Future<void> librarySetMode(Map<String, Object?> payload) async {}

  @override
  Future<void> setLighting(Map<String, Object> payload) async {}
  @override
  Future<void> setOrbitPreferences(Map<String, Object> payload) async {}
  @override
  Future<void> setGround(String surface) async {}
  @override
  Future<void> setBackgroundCity(bool enabled) async {}
  @override
  Future<void> setCityConfig(Map<String, Object> config) async {}
  @override
  Future<void> setInteriorBackdrop(String mode) async {}
  @override
  Future<void> setWind(Map<String, Object> config) async {}
  @override
  Future<void> setGrass(Map<String, Object> config) async {}
  @override
  Future<void> setTreeDensity(double density) async {}
  @override
  Future<void> setTreeHeight(double height) async {}
  @override
  Future<void> setTreeFamily(String family) async {}
  @override
  Future<Map<Object?, Object?>?> invokeMaterial(
          String method, Map<String, Object?> arguments) async =>
      null;
  @override
  Future<Map<String, dynamic>?> getFloors() async => null;
  @override
  Future<void> setFloorExplode(double amount) async {}
  @override
  Future<void> selectFloor(int? index) async {}
  @override
  Future<void> enterFloor(int index) async {}
  @override
  Future<Map<Object?, Object?>?> getModelTransform() async => null;
  @override
  Future<void> setMoveMode(bool enabled) async {}
  @override
  Future<void> setModelTransform(Map<String, Object> payload) async {}
  @override
  Future<Map<Object?, Object?>?> snapModelToGround() async => null;
  @override
  Future<Map<Object?, Object?>?> resetModelTransform() async => null;
  @override
  Future<Map<String, dynamic>?> capturePhoto() async => null;
  @override
  Future<Map<String, dynamic>?> exportVideo(
          {required String resolution, required int durationSeconds}) async =>
      null;
  @override
  Future<void> cancelExport() async {}
  @override
  Future<void> libraryDropAt(
      {required String assetId, required double x, required double y}) async {}
  @override
  Future<Map<Object?, Object?>?> libraryPlaceAtCamera(String assetId) async =>
      null;
  @override
  Future<Map<Object?, Object?>?> libraryPlaceBulkTest(
          {required String assetId, required int count}) async =>
      null;
  @override
  Future<Map<Object?, Object?>?> libraryPlaceUniqueTest(int count) async =>
      null;
  @override
  Future<Map<Object?, Object?>?> libraryPlaceShowcase() async => null;
  @override
  Future<Map<Object?, Object?>?> librarySelect(String? instanceId) async =>
      null;
  @override
  Future<Map<Object?, Object?>?> libraryUpdateTransform(
          Map<String, Object?> payload) async =>
      null;
  @override
  Future<Map<Object?, Object?>?> libraryDuplicateSelected() async => null;
  @override
  Future<Map<Object?, Object?>?> libraryDeleteSelected() async => null;
  @override
  Future<Map<Object?, Object?>?> libraryClearAll() async => null;
  @override
  Future<Map<Object?, Object?>?> libraryImportFile(String path) async => null;
  @override
  Future<Map<Object?, Object?>?> libraryDeleteUserAsset(String assetId) async =>
      null;

  @override
  void dispose() {
    disposed = true;
    detachView();
  }
}
