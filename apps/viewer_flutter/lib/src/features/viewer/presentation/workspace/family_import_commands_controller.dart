import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../../../../core/application/engine/viewer_engine_contracts.dart';
import '../../../../core/application/engine/viewer_project_session.dart';
import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../family_authoring/family_authoring_module.dart';
import '../../../authoring/application/scene/render_scene_editor.dart';
import '../../../families/application/family_authoring_gateway.dart';
import '../../../families/application/family_instance_adapter.dart';
import '../../../projects/infrastructure/import/adapters/image_model_import_adapter.dart';
import '../../../projects/infrastructure/import/cad/cad_drawing_parser.dart';
import '../../../projects/presentation/import/import_action_modal.dart';
import '../inspector/numeric_field.dart';
import '../viewport/underlay_image_cache.dart';
import 'viewer_workspace_ui_controller.dart';
import 'workspace_coordinator_bundle.dart';
import 'workspace_runtime_context.dart';
import 'workspace_session_state.dart';

/// Coordinates family library placement, CAD DWG/DXF import, and image
/// underlay placement in the active workspace.
class FamilyImportCommandsController {
  const FamilyImportCommandsController({
    required this.runtime,
    required this.bundle,
  });

  final WorkspaceRuntimeContext runtime;
  final WorkspaceCoordinatorBundle bundle;

  ViewerWorkspaceUiController get uiController => runtime.uiController;
  WorkspaceSessionState get sessionState => runtime.sessionState;
  ViewerEngineSession? getEngineRepository() => runtime.engineRepository;
  bool isEngineBacked() => runtime.engineBackedMode;
  RenderSceneObject? selectedObject(RenderScene scene) =>
      bundle.authoringStateCoordinator.selectedObject(scene);
  Future<void> importIfc() => bundle.modelImportCoordinator.importModelFile();
  Future<void> loadIfcPath(String path, {required String projectName}) =>
      bundle.modelImportCoordinator.loadModelPath(
        path,
        projectName: projectName,
      );
  Future<void> applyEngineSceneResult(
    RenderSceneLoadResult result, {
    required String message,
    int? revealElementId,
    int? selectElementId,
  }) =>
      bundle.authoringStateCoordinator.applyEngineSceneResult(
        result,
        message: message,
        revealElementId: revealElementId,
        selectElementId: selectElementId,
      );
  void Function(VoidCallback fn) get notifyState => runtime.notifyState;

  static const XTypeGroup _cadTypeGroup = XTypeGroup(
    label: 'AutoCAD DWG / DXF chizma',
    extensions: <String>['dwg', 'dxf'],
    mimeTypes: <String>['*/*'],
  );

  static const XTypeGroup _imageTypeGroup = XTypeGroup(
    label: 'Taglik rasm (PNG, JPG, BMP)',
    extensions: <String>['png', 'jpg', 'jpeg', 'webp', 'bmp'],
    mimeTypes: <String>['image/*', '*/*'],
  );

  Future<void> loadFamilyIntoProject(BuildContext context) async {
    final session = getEngineRepository();
    final scene = sessionState.scene;
    if (!isEngineBacked() ||
        session == null ||
        scene == null ||
        uiController.workspaceBusy) {
      return;
    }

    try {
      await FamilyFileStore.ensureBuiltInFamilies();
      final storedFamilies = await FamilyFileStore.listStored();
      if (!context.mounted) return;
      final asset = await _chooseFamilyAsset(context, storedFamilies);
      if (!context.mounted || asset == null) return;
      final selected = selectedObject(scene);
      final hostWall = selected?.kindKey == 'wall' ? selected : null;
      final placement = await _chooseFamilyPlacement(
        context,
        asset.document,
        scene,
        hostWall: hostWall,
      );
      if (!context.mounted || placement == null) return;
      if (session is! FamilyAuthoringGateway) {
        throw StateError(
          'Current project session does not expose Family edits.',
        );
      }
      final familyGateway = session as FamilyAuthoringGateway;
      notifyState(() {
        uiController.isBusy = true;
        uiController.loadError = null;
        uiController.statusMessage = 'Placing ${asset.document.name}...';
      });
      final result = await FamilyInstanceAdapter.place(
        family: asset.document,
        type: placement.type,
        familyAssetPath: asset.path,
        levelId: placement.levelId,
        position: RenderScenePoint(x: placement.x, y: placement.y, z: 0.0),
        offsetMeters: placement.offsetMeters,
        creationGateway: session,
        authoringGateway: familyGateway,
        availableDocuments: storedFamilies.map((family) => family.document),
        hostWallId: hostWall?.elementId,
        hostWall: hostWall,
      );
      await applyEngineSceneResult(
        result.scene,
        message: '${asset.document.name} · ${result.type.name} placed.',
        revealElementId: result.elementId,
        selectElementId: result.elementId,
      );
    } catch (error) {
      if (!context.mounted) return;
      notifyState(() {
        uiController.loadError = error.toString();
        uiController.statusMessage = 'Family placement failed.';
      });
    } finally {
      if (context.mounted) notifyState(() => uiController.isBusy = false);
    }
  }

  Future<
      ({
        FamilyTypeDefinition type,
        int levelId,
        double x,
        double y,
        double offsetMeters,
      })?> _chooseFamilyPlacement(
    BuildContext context,
    FamilyDocument family,
    RenderScene scene, {
    RenderSceneObject? hostWall,
  }) async {
    final levels = scene.levels;
    if (levels.isEmpty || family.types.isEmpty) return null;
    final isHostedOpening = family.category == FamilyCategory.door ||
        family.category == FamilyCategory.window;
    final isHostedFamily =
        isHostedOpening || family.category == FamilyCategory.wallSweep;
    var selectedType = family.types.first;
    var selectedLevelId = hostWall?.levelId ??
        scene.levelById(sessionState.activeLevelId)?.levelId ??
        levels.first.levelId;
    final bounds =
        scene.bounds.isFinite ? scene.bounds : RenderSceneBounds.zero();
    final hostWallCenter =
        hostWall == null ? null : RenderSceneQueries.wallCenterPoint(hostWall);
    final hostWallLength =
        hostWall == null ? null : RenderSceneQueries.wallLength(hostWall);
    final initialPoint = hostWall == null || hostWallLength == null
        ? bounds.center
        : RenderSceneQueries.wallPointAtOffset(
              hostWall,
              hostWallLength * 0.5,
            ) ??
            hostWallCenter ??
            bounds.center;
    final initialOffset = hostWallLength != null && hostWallLength.isFinite
        ? hostWallLength * 0.5
        : 0.0;
    final hostedPlacementAvailable = !isHostedFamily ||
        (hostWall != null &&
            hostWallLength != null &&
            hostWallLength.isFinite &&
            hostWallLength > 0.0);
    final xController = TextEditingController(
      text: initialPoint.x.toStringAsFixed(2),
    );
    final yController = TextEditingController(
      text: initialPoint.y.toStringAsFixed(2),
    );
    final offsetController = TextEditingController(
      text: initialOffset.toStringAsFixed(2),
    );

    return showDialog<
        ({
          FamilyTypeDefinition type,
          int levelId,
          double x,
          double y,
          double offsetMeters,
        })>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setLocalState) => AlertDialog(
          title: Text('Place ${family.name}'),
          content: SizedBox(
            width: 360,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '${family.category.name} family',
                      style: Theme.of(context).textTheme.labelMedium,
                    ),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<FamilyTypeDefinition>(
                    initialValue: selectedType,
                    decoration: const InputDecoration(
                      labelText: 'Family type',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: family.types
                        .map(
                          (item) => DropdownMenuItem<FamilyTypeDefinition>(
                            value: item,
                            child: Text(item.name),
                          ),
                        )
                        .toList(growable: false),
                    onChanged: (value) {
                      if (value != null) {
                        setLocalState(() => selectedType = value);
                      }
                    },
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<int>(
                    initialValue: selectedLevelId,
                    decoration: const InputDecoration(
                      labelText: 'Level',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: levels
                        .map(
                          (level) => DropdownMenuItem<int>(
                            value: level.levelId,
                            child: Text(level.name),
                          ),
                        )
                        .toList(growable: false),
                    onChanged: (value) {
                      if (value != null) {
                        setLocalState(() => selectedLevelId = value);
                      }
                    },
                  ),
                  const SizedBox(height: 8),
                  if (isHostedFamily)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          hostWall == null
                              ? 'Select a host wall in the viewport before placing this family.'
                              : 'Host wall #${hostWall.elementId ?? '-'} · direction-aware placement',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                    ),
                  if (family.category == FamilyCategory.wallSweep &&
                      hostWall != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: NumericField(
                        label: 'Along wall (m)',
                        controller: offsetController,
                        onChanged: (_) {},
                      ),
                    ),
                  if (!isHostedFamily)
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: NumericField(
                            label: 'X (m)',
                            controller: xController,
                            onChanged: (_) {},
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: NumericField(
                            label: 'Y (m)',
                            controller: yController,
                            onChanged: (_) {},
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: hostedPlacementAvailable
                  ? () {
                      final x = double.tryParse(xController.text.trim());
                      final y = double.tryParse(yController.text.trim());
                      final offset = family.category == FamilyCategory.wallSweep
                          ? double.tryParse(offsetController.text.trim())
                          : initialOffset;
                      if (!isHostedFamily &&
                          (x == null ||
                              y == null ||
                              !x.isFinite ||
                              !y.isFinite)) {
                        return;
                      }
                      if (isHostedFamily &&
                          (offset == null ||
                              !offset.isFinite ||
                              offset < 0.0 ||
                              (hostWallLength != null &&
                                  offset > hostWallLength))) {
                        return;
                      }
                      Navigator.of(dialogContext).pop((
                        type: selectedType,
                        levelId: selectedLevelId,
                        x: x ?? initialPoint.x,
                        y: y ?? initialPoint.y,
                        offsetMeters: isHostedFamily ? offset! : 0.0,
                      ));
                    }
                  : null,
              child: const Text('Place'),
            ),
          ],
        ),
      ),
    );
  }

  Future<FamilyAssetFile?> _chooseFamilyAsset(
    BuildContext context,
    List<FamilyAssetFile> storedFamilies,
  ) async {
    if (storedFamilies.isEmpty) return FamilyFileStore.open();
    final choice = await FamilyLibraryDialog.show(
      context,
      assets: storedFamilies,
    );
    if (choice == null) return null;
    if (choice.browseFile) return FamilyFileStore.open();
    return choice.asset;
  }

  Future<void> showImportModal(BuildContext context) async {
    final choice = await ImportActionModal.show(
      context,
      hasActiveProject: sessionState.scene != null,
    );
    if (!context.mounted || choice == null) return;

    switch (choice) {
      case ImportActionChoice.model3D:
        await importIfc();
      case ImportActionChoice.cadAddToProject:
        await _addCadDrawingToProject(context);
      case ImportActionChoice.cadOpenProject:
        await _openImportAsProject(
          context,
          typeGroup: _cadTypeGroup,
          errorMessage: 'CAD faylini ochishda xatolik.',
        );
      case ImportActionChoice.imageAddToProject:
        await _addImageUnderlayToProject(context);
      case ImportActionChoice.imageOpenProject:
        await _openImportAsProject(
          context,
          typeGroup: _imageTypeGroup,
          errorMessage: 'Rasmni ochishda xatolik.',
        );
    }
  }

  Future<void> _openImportAsProject(
    BuildContext context, {
    required XTypeGroup typeGroup,
    required String errorMessage,
  }) async {
    if (uiController.workspaceBusy) return;
    try {
      final file = await openFile(acceptedTypeGroups: <XTypeGroup>[typeGroup]);
      if (file == null || !context.mounted) return;
      await loadIfcPath(file.path, projectName: file.name);
    } catch (error) {
      if (!context.mounted) return;
      notifyState(() {
        uiController.loadError = error.toString();
        uiController.statusMessage = errorMessage;
      });
    }
  }

  Future<void> _addUnderlayProxy({
    required BuildContext context,
    required XTypeGroup typeGroup,
    required String errorMessage,
    required Future<
            ({
              String proxyName,
              RenderScenePoint position,
              double width,
              double depth,
              double height,
              List<RenderScenePoint> vertices,
              List<int> indices,
              String successMessage,
            })>
        Function(XFile file, List<int> bytes) buildProxy,
  }) async {
    final session = getEngineRepository();
    final scene = sessionState.scene;
    if (!isEngineBacked() ||
        session == null ||
        scene == null ||
        uiController.workspaceBusy) {
      return;
    }

    try {
      final file = await openFile(acceptedTypeGroups: <XTypeGroup>[typeGroup]);
      if (file == null || !context.mounted) return;

      notifyState(() {
        uiController.isBusy = true;
        uiController.loadError = null;
        uiController.statusMessage = 'Reading ${file.name}...';
      });

      final bytes = await File(file.path).readAsBytes();
      final spec = await buildProxy(file, bytes);
      final activeLevelId = sessionState.activeLevelId ??
          (scene.levels.isNotEmpty ? scene.levels.first.levelId : 1);

      final result = await session.createFamilyProxy(
        name: spec.proxyName,
        levelId: activeLevelId,
        position: spec.position,
        widthMeters: spec.width,
        depthMeters: spec.depth,
        heightMeters: spec.height,
        vertices: spec.vertices,
        indices: spec.indices,
      );
      final createdId = session.lastCreatedElementId;
      await applyEngineSceneResult(
        result,
        message: spec.successMessage,
        revealElementId: createdId,
        selectElementId: createdId,
      );
    } catch (error) {
      if (!context.mounted) return;
      notifyState(() {
        uiController.loadError = error.toString();
        uiController.statusMessage = errorMessage;
      });
    } finally {
      if (context.mounted) notifyState(() => uiController.isBusy = false);
    }
  }

  Future<void> _addCadDrawingToProject(BuildContext context) {
    return _addUnderlayProxy(
      context: context,
      typeGroup: _cadTypeGroup,
      errorMessage: 'CAD chizmasini qo\'shishda xatolik.',
      buildProxy: (file, bytes) async {
        final drawing = CadDrawingParser.parseBytes(
          Uint8List.fromList(bytes),
          name: file.name,
        );
        final meshData = drawing.toTriangulatedMesh();
        final rawVerts = meshData['vertices'] as List<List<double>>;
        final vertices = rawVerts
            .map((v) => RenderScenePoint(x: v[0], y: v[1], z: v[2]))
            .toList(growable: false);
        final indices = meshData['indices'] as List<int>;
        return (
          proxyName: 'CAD: ${file.name}',
          position: RenderScenePoint(
            x: drawing.center.x,
            y: drawing.center.y,
            z: 0.0,
          ),
          width: drawing.width,
          depth: drawing.depth,
          height: drawing.height,
          vertices: vertices,
          indices: indices,
          successMessage:
              'CAD chizmasi (${file.name}) joriy qavatga qo\'shildi.',
        );
      },
    );
  }

  Future<void> _addImageUnderlayToProject(BuildContext context) {
    return _addUnderlayProxy(
      context: context,
      typeGroup: _imageTypeGroup,
      errorMessage: 'Rasmni taglik sifatida qo\'shishda xatolik.',
      buildProxy: (file, bytes) async {
        final dimensions = ImageModelImportAdapter.extractDimensions(bytes);
        final pWidth = dimensions.$1;
        final pHeight = dimensions.$2;
        const targetWidth = 10.0;
        final targetDepth = (pWidth > 0 && pHeight > 0)
            ? targetWidth * (pHeight / pWidth)
            : 7.5;
        const halfW = targetWidth * 0.5;
        final halfD = targetDepth * 0.5;
        await UnderlayImageCache.registerBytes(
          file.path,
          Uint8List.fromList(bytes),
        );
        return (
          proxyName: 'Image: ${file.name}',
          position: const RenderScenePoint(x: 0.0, y: 0.0, z: 0.0),
          width: targetWidth,
          depth: targetDepth,
          height: 0.01,
          vertices: <RenderScenePoint>[
            RenderScenePoint(x: -halfW, y: -halfD, z: 0.0),
            RenderScenePoint(x: halfW, y: -halfD, z: 0.0),
            RenderScenePoint(x: halfW, y: halfD, z: 0.0),
            RenderScenePoint(x: -halfW, y: halfD, z: 0.0),
          ],
          indices: <int>[0, 1, 2, 0, 2, 3],
          successMessage:
              'Taglik rasm (${file.name}) joriy qavatga joylashtirildi (${targetWidth.toStringAsFixed(1)}m x ${targetDepth.toStringAsFixed(1)}m).',
        );
      },
    );
  }
}
