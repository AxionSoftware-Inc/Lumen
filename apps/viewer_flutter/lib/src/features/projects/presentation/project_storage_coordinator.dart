import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:printing/printing.dart';

import '../../../core/application/engine/viewer_engine_contracts.dart';
import '../../../core/application/engine/viewer_project_session.dart';
import '../../../core/application/render_scene/render_scene_models.dart';
import '../../../core/domain/units/project_unit_settings.dart';
import '../../../core/infrastructure/storage/app_project_storage.dart';
import '../../../core/presentation/design_system/arvela_brand.dart';
import '../../../plugins/bim_material_manager/bim_material_manager_plugin.dart';
import '../../../plugins/object_pattern_style/object_pattern_style_plugin.dart';
import '../../authoring/application/authoring_command_service.dart';
import '../../authoring/application/scene/render_scene_editor.dart';
import '../../documentation/application/document_models.dart';
import '../../documentation/presentation/export/document_pdf_service.dart';
import '../../documentation/presentation/sheet_workspace_controller.dart';
import '../../viewer/application/scene_view_service.dart';
import '../../viewer/application/viewport/viewer_viewport_scene_policy.dart';
import '../../viewer/application/workspace/view_workspace_store.dart';
import '../../../viewer_app.dart';
import '../../elements/application/bim_element_registry.dart';
import '../../viewer/presentation/viewport/render_scene_viewport_controller.dart';
import '../../viewer/presentation/viewport/render_scene_viewport_painter.dart';
import '../../viewer/presentation/viewport/render_scene_viewport_planar.dart';
import '../../viewer/presentation/viewport/render_scene_viewport_projection.dart';
import '../../viewer/presentation/viewport/render_scene_viewport_types.dart';
import '../../viewer/presentation/workspace/viewer_workspace_ui_controller.dart';
import '../../viewer/presentation/workspace/workspace_session_state.dart';
import '../application/project_persistence_service.dart';
import '../application/start_screen/start_screen_project_preview_repository.dart';
import '../infrastructure/project_recovery_store.dart';
import 'export/bim_export_dialog.dart';
import 'project_workspace_bridge.dart';

/// Coordinates project saving, IFC export, units/materials dialogs, recovery
/// autosave, undo/redo history, start-screen previews, and sheet PDF export.
class ProjectStorageCoordinator {
  ProjectStorageCoordinator({
    required this.bridge,
    required this.hub,
  });

  final ProjectWorkspaceBridge bridge;
  final ProjectCoordinatorHub hub;

  ViewerWorkspaceUiController get uiController => bridge.uiController;
  WorkspaceSessionState get sessionState => bridge.sessionState;
  RenderSceneViewportController get viewportController =>
      bridge.viewportController;
  AuthoringCommandService get authoringCommands => bridge.authoringCommands;
  ProjectPersistenceService get projectPersistence => bridge.projectPersistence;
  SceneViewService get sceneViews => bridge.sceneViews;
  ViewWorkspaceStore get viewWorkspace => bridge.viewWorkspace;
  SheetWorkspaceController get sheetWorkspace => bridge.sheetWorkspace;
  ObjectStyleRegistry get objectStyleRegistry => bridge.objectStyleRegistry;
  ProjectRecoveryStore get recoveryStore => bridge.recoveryStore;
  GlobalKey get projectPreviewBoundaryKey => bridge.projectPreviewBoundaryKey;
  BuildContext Function() get getContext => bridge.getContext;
  ViewerHomePage Function() get getWidget => bridge.getWidget;
  bool Function() get isMounted => bridge.isMounted;
  bool isEngineBacked() => bridge.isEngineBacked;
  ViewerEngineSession? getEngineRepository() => bridge.engineRepository;
  RenderScene? getSheetSourceScene() => bridge.viewWorkspace.sheetSourceScene;
  Map<String, RenderScene> getSheetViewScenes() =>
      bridge.viewWorkspace.sheetScenes;
  RenderScene sceneForViewport(RenderScene scene) =>
      bridge.sceneForViewport(scene);
  Future<void> applyLoadResult(
    RenderSceneLoadResult result, {
    required String sourceLabel,
    bool resetProjectChanges = false,
    bool preserveViewport = false,
    bool nativeGeometryAlreadyLoaded = false,
    int? expectedSceneDataRevision,
  }) =>
      hub.lifecycle.applyLoadResult(
        result,
        sourceLabel: sourceLabel,
        resetProjectChanges: resetProjectChanges,
        preserveViewport: preserveViewport,
        nativeGeometryAlreadyLoaded: nativeGeometryAlreadyLoaded,
        expectedSceneDataRevision: expectedSceneDataRevision,
      );
  Future<void> applyEngineSceneResult(
    RenderSceneLoadResult result, {
    required String message,
    int? revealElementId,
    int? selectElementId,
  }) =>
      bridge.applyEngineSceneResult(
        result,
        message: message,
        revealElementId: revealElementId,
        selectElementId: selectElementId,
      );
  void Function(VoidCallback fn) get notifyState => bridge.notifyState;

  Future<void> saveCurrentProject() async {
    var projectName = sessionState.currentProjectName;
    final needsPrompt = !sessionState.hasUserNamedProject &&
        (projectName.isEmpty ||
            projectName == 'New Project' ||
            projectName == 'tablet_bim_project' ||
            projectName == ArvelaBrand.projectName ||
            getWidget().initialTemplate != null);

    if (needsPrompt && isMounted()) {
      final confirmedName = await showDialog<String>(
        context: getContext(),
        builder: (ctx) => _SaveProjectNameDialog(initialName: projectName),
      );
      if (confirmedName == null || confirmedName.trim().isEmpty) return;
      sessionState.currentProjectName = confirmedName.trim();
      sessionState.hasUserNamedProject = true;
    }

    final saved = await saveProjectForExit(
      customProjectName: sessionState.hasUserNamedProject ? sessionState.currentProjectName : null,
    );
    if (saved) {
      await saveStartScreenProjectPreview();
    }
  }

  Future<void> exportIfc() async {
    if (uiController.isBusy) return;

    final selectedIds = <int>{};
    final singleSelected = viewportController.selectedElementId;
    if (singleSelected != null) {
      final parsed = int.tryParse(singleSelected);
      if (parsed != null) selectedIds.add(parsed);
    }
    for (final idStr in viewportController.selectedElementIds) {
      final parsed = int.tryParse(idStr);
      if (parsed != null) selectedIds.add(parsed);
    }

    final levelName = sessionState.activeLevelId != null
        ? sessionState.scene?.levels
            .where((lvl) => lvl.levelId == sessionState.activeLevelId)
            .firstOrNull
            ?.name
        : null;

    final result = await BimExportDialog.show(
      context: getContext(),
      projectName: sessionState.currentProjectName,
      scene: sessionState.scene,
      projectPersistence: projectPersistence,
      selectedElementIds: selectedIds,
      activeLevelId: sessionState.activeLevelId,
      activeLevelName: levelName,
      onCaptureViewportImage: () async {
        try {
          final renderObject =
              projectPreviewBoundaryKey.currentContext?.findRenderObject();
          if (renderObject is RenderRepaintBoundary && renderObject.hasSize) {
            final image = await renderObject.toImage(pixelRatio: 2.0);
            final byteData =
                await image.toByteData(format: ui.ImageByteFormat.png);
            image.dispose();
            if (byteData != null) return byteData.buffer.asUint8List();
          }
        } catch (_) {}
        if (sessionState.scene != null) {
          final bytes = await renderSemanticStartScreenPreview(sessionState.scene!);
          if (bytes != null) return Uint8List.fromList(bytes);
        }
        return null;
      },
      onGeneratePdfBytes: () async {
        final scene = getSheetSourceScene() ?? sessionState.scene;
        final sheet = sheetWorkspace.activeSheet;
        if (scene == null || sheet == null) return null;
        const service = DocumentPdfService();
        final settings = SheetDocumentSettings(
          projectName: sessionState.currentProjectName.isNotEmpty
              ? sessionState.currentProjectName
              : ArvelaBrand.projectName,
          author: 'Project Team',
          sheetPrefix: sheet.number,
          scaleDenominator: 50,
          scope: DocumentationScope.currentFloorPlan,
          generatedAt: DateTime.now(),
        );
        return service.buildComposedSheetPdf(
          scene: scene,
          sheet: sheet,
          resolvedScenes:
              Map<String, RenderScene>.unmodifiable(getSheetViewScenes()),
          settings: settings,
        );
      },
    );

    if (!isMounted() || result == null) return;

    if (result.success) {
      notifyState(() {
        uiController.statusMessage =
            'Eksport muvaffaqiyatli saqlandi: ${result.savedPath ?? ''}';
      });
    } else if (!result.cancelled && result.errorMessage != null) {
      notifyState(() {
        uiController.loadError = result.errorMessage;
        uiController.statusMessage = 'Eksport amalga oshmadi: ${result.errorMessage}';
      });
    }
  }


  Future<void> openMaterialManager() async {
    final selectedId = viewportController.selectedElementId ??
        viewportController.selectedElementIds.firstOrNull;
    final parsedId = selectedId != null ? int.tryParse(selectedId) : null;
    final selectedObj = parsedId != null ? sessionState.scene?.objectById(parsedId) : null;
    final pickedMaterial = await BimMaterialManagerDialog.show(
      getContext(),
      selectedObjectId: selectedObj?.elementId,
      selectedObjectKind: selectedObj?.kind,
      selectedObjectName: selectedObj != null
          ? '${BimElementRegistry.standard.displayName(selectedObj.kindKey)} #${selectedObj.elementId}'
          : null,
      onApplyToElement: selectedObj?.elementId == null
          ? null
          : (material) async {
              final service = BimMaterialService(
                commands: authoringCommands,
                registry: BimMaterialRegistry.instance,
                styleRegistry: objectStyleRegistry,
              );
              final result = await service.applyMaterialToElement(
                elementId: selectedObj!.elementId!,
                material: material,
                currentScene: sessionState.scene,
              );
              await applyEngineSceneResult(
                result,
                message: 'Material "${material.name}" obyektga qo‘llandi',
              );
            },
    );
    if (pickedMaterial != null && selectedObj == null && isMounted()) {
      notifyState(() {
        uiController.statusMessage =
            'Material "${pickedMaterial.name}" tanlandi. Obyektga qo‘llash uchun avval obyektni tanlang.';
      });
    }
  }

  Future<void> showProjectUnitsDialog() async {
    if (uiController.isBusy || !isEngineBacked() || getEngineRepository() == null) return;
    try {
      final current = await projectPersistence.getUnitSettings();
      if (!isMounted()) return;
      var system = (current['system'] as String?) ?? 'metric';
      var length = (current['length'] as String?) ?? 'meter';
      final saved = await showDialog<bool>(
        context: getContext(),
        builder: (context) => StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: const Text('Project units'),
            content: SizedBox(
              width: 360,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  DropdownButtonFormField<String>(
                    initialValue: system,
                    decoration: const InputDecoration(labelText: 'System'),
                    items: const <DropdownMenuItem<String>>[
                      DropdownMenuItem(value: 'metric', child: Text('Metric')),
                      DropdownMenuItem(
                          value: 'imperial', child: Text('Imperial')),
                    ],
                    onChanged: (value) {
                      if (value != null) setDialogState(() => system = value);
                    },
                  ),
                  const SizedBox(height: 16),
                  DropdownButtonFormField<String>(
                    initialValue: length,
                    decoration: const InputDecoration(labelText: 'Length'),
                    items: const <DropdownMenuItem<String>>[
                      DropdownMenuItem(
                          value: 'millimeter', child: Text('Millimeter')),
                      DropdownMenuItem(
                          value: 'centimeter', child: Text('Centimeter')),
                      DropdownMenuItem(value: 'meter', child: Text('Meter')),
                      DropdownMenuItem(value: 'inch', child: Text('Inch')),
                      DropdownMenuItem(value: 'foot', child: Text('Foot')),
                    ],
                    onChanged: (value) {
                      if (value != null) setDialogState(() => length = value);
                    },
                  ),
                ],
              ),
            ),
            actions: <Widget>[
              TextButton(
                onPressed: () => Navigator.of(getContext()).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(getContext()).pop(true),
                child: const Text('Apply'),
              ),
            ],
          ),
        ),
      );
      if (saved != true || !isMounted()) return;
      await projectPersistence.setUnitSettings(
        system: system,
        length: length,
        angle: 'degrees',
      );
      final result = await sceneViews.refresh();
      await applyLoadResult(
        result,
        sourceLabel: 'Project units',
        preserveViewport: true,
      );
      notifyState(() {
        sessionState.projectHasChanges = true;
        uiController.statusMessage = 'Project units: ${sessionState.units.lengthSymbol}';
      });
    } catch (error) {
      if (!isMounted()) return;
      notifyState(() {
        uiController.loadError = error.toString();
        uiController.statusMessage = 'Project units could not be updated.';
      });
    }
  }

  Future<bool> saveProjectForExit({String? customProjectName}) async {
    final repository = getEngineRepository();
    if (!isEngineBacked() || repository == null || uiController.isBusy) {
      notifyState(() {
        uiController.statusMessage = 'Saving requires a native engine session.';
      });
      return false;
    }
    notifyState(() {
      uiController.isBusy = true;
      uiController.loadError = null;
      uiController.statusMessage = 'Saving project...';
    });
    try {
      final resolvedName = customProjectName ??
          (sessionState.hasUserNamedProject ? sessionState.currentProjectName : null);
      final file = await projectPersistence.saveToDefaultLocation(
        customProjectName: resolvedName,
      );
      if (resolvedName != null && resolvedName.isNotEmpty) {
        sessionState.hasUserNamedProject = true;
      }
      try {
        await recoveryStore.deleteForProject(sessionState.currentProjectName);
      } catch (_) {
        // Explicit save is already durable; recovery cleanup is best-effort.
      }
      if (!isMounted()) return false;
      notifyState(() {
        uiController.isBusy = false;
        sessionState.projectHasChanges = false;
        uiController.statusMessage =
            'Saved: ${sessionState.currentProjectName.isNotEmpty ? sessionState.currentProjectName : file.path}';
      });
      await saveStartScreenProjectPreview(targetFile: file.path);
      return true;
    } catch (error) {

      if (!isMounted()) return false;
      notifyState(() {
        uiController.isBusy = false;
        uiController.loadError = error.toString();
        uiController.statusMessage = 'Project save failed.';
      });
      return false;
    }
  }

  Future<void> requestReturnToStart() async {
    final returnToStart = getWidget().onReturnToStart;
    if (returnToStart == null || !isMounted() || uiController.isBusy) {
      return;
    }
    if (sessionState.scene == null) {
      await returnToStart();
      return;
    }

    if (!sessionState.projectHasChanges) {
      unawaited(saveStartScreenProjectPreview());
      try {
        await recoveryStore.deleteForProject(sessionState.currentProjectName);
      } catch (_) {}
      await returnToStart();
      return;
    }

    final choice = await showDialog<_WorkspaceExitChoice>(
      context: getContext(),
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: const Text('Close project?'),
        content: const Text(
          'Save the open project before leaving ${ArvelaBrand.name}?',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(getContext()).pop(),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(getContext()).pop(
              _WorkspaceExitChoice.discard,
            ),
            child: const Text("Don't save"),
          ),
          FilledButton(
            onPressed: isEngineBacked()
                ? () => Navigator.of(getContext()).pop(
                      _WorkspaceExitChoice.save,
                    )
                : null,
            child: const Text('Save'),
          ),
        ],
      ),
    );

    if (!isMounted() || choice == null) return;
    if (choice == _WorkspaceExitChoice.save) {
      var projectName = sessionState.currentProjectName;
      final needsPrompt = !sessionState.hasUserNamedProject &&
          (projectName.isEmpty ||
              projectName == 'New Project' ||
              projectName == 'tablet_bim_project' ||
              projectName == ArvelaBrand.projectName ||
              getWidget().initialTemplate != null);

      if (needsPrompt && isMounted()) {
        final confirmedName = await showDialog<String>(
          context: getContext(),
          builder: (ctx) => _SaveProjectNameDialog(initialName: projectName),
        );
        if (confirmedName == null || confirmedName.trim().isEmpty) return;
        sessionState.currentProjectName = confirmedName.trim();
        sessionState.hasUserNamedProject = true;
      }

      final saved = await saveProjectForExit(
        customProjectName: sessionState.hasUserNamedProject ? sessionState.currentProjectName : null,
      );
      if (!saved || !isMounted()) return;
    }
    if (choice == _WorkspaceExitChoice.discard) {
      try {
        await recoveryStore.deleteForProject(sessionState.currentProjectName);
      } catch (_) {}
    }
    await saveStartScreenProjectPreview();
    await returnToStart();
  }

  /// Captures the last visible workspace view for the matching template card.
  ///
  /// The live Android renderer remains untouched. The boundary is captured at
  /// a small target size and persisted as an optional image cache, so the next
  /// start-screen build only decodes one small bitmap per card instead of
  /// reopening a project or rendering a full model.
  Future<void> saveStartScreenProjectPreview({String? targetFile}) async {
    final repository = getWidget().projectPreviewRepository;
    final projectKey = getWidget().projectPreviewKey?.trim();
    final scene = sessionState.scene;
    if (repository == null || scene == null) {
      return;
    }

    notifyState(() => sessionState.isCapturingProjectPreview = true);
    try {
      await WidgetsBinding.instance.endOfFrame;
      List<int>? imageBytes;
      final renderObject =
          projectPreviewBoundaryKey.currentContext?.findRenderObject();
      if (renderObject is RenderRepaintBoundary && renderObject.hasSize) {
        final viewportWidth = renderObject.size.width;
        if (viewportWidth > 1.0) {
          final pixelRatio =
              (640.0 / viewportWidth).clamp(0.25, 1.0).toDouble();
          try {
            final image = await renderObject.toImage(pixelRatio: pixelRatio);
            try {
              if (await previewImageHasContent(image)) {
                final byteData = await image.toByteData(
                  format: ui.ImageByteFormat.png,
                );
                imageBytes = byteData?.buffer.asUint8List();
              }
            } finally {
              image.dispose();
            }
          } catch (_) {
            // PlatformView capture is not available on every Android
            // composition mode. The semantic renderer below is the safe
            // fallback and still uses the last tab's camera/view state.
          }
        }
      }

      if (scene.objects.length <= 400) {
        imageBytes ??= await renderSemanticStartScreenPreview(scene);
      }
      final bytes = imageBytes;
      if (bytes == null || bytes.isEmpty) return;

      final tab = viewWorkspace.activeTab;
      final tabLabel = tab?.label.trim();
      final label = tabLabel == null || tabLabel.isEmpty
          ? sessionState.projectionMode.modeLabel
          : tabLabel;
      final preview = StartScreenProjectPreview(
        imageBytes: bytes,
        viewLabel: label,
        capturedAt: DateTime.now().toUtc(),
        viewId: tab?.id,
        viewKind: tab?.kind.name,
        viewLevelId: tab?.levelId,
        viewProjectionMode: tab?.projectionMode?.name,
      );

      if (projectKey != null && projectKey.isNotEmpty) {
        await repository.save(projectKey, preview);
      }
      if (targetFile != null && targetFile.isNotEmpty) {
        await repository.save('project-path:$targetFile', preview);
      }
      if (sessionState.currentProjectName.isNotEmpty) {
        await repository.save('project-name:$sessionState.currentProjectName', preview);
      }
    } catch (_) {
      // Preview capture is an optional UX cache. Closing a project must never
      // fail because PlatformView or bitmap capture is unavailable.
    } finally {
      notifyState(() => sessionState.isCapturingProjectPreview = false);
    }
  }


  Future<bool> previewImageHasContent(ui.Image image) async {
    final rgba = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (rgba == null || image.width <= 0 || image.height <= 0) return false;
    final pixelCount = image.width * image.height;
    final stride = math.max(1, pixelCount ~/ 1024);
    final firstRed = rgba.getUint8(0);
    final firstGreen = rgba.getUint8(1);
    final firstBlue = rgba.getUint8(2);
    var samples = 0;
    var opaque = 0;
    var varied = 0;
    for (var pixel = 0; pixel < pixelCount; pixel += stride) {
      final offset = pixel * 4;
      if (offset + 3 >= rgba.lengthInBytes) break;
      final red = rgba.getUint8(offset);
      final green = rgba.getUint8(offset + 1);
      final blue = rgba.getUint8(offset + 2);
      final alpha = rgba.getUint8(offset + 3);
      samples += 1;
      if (alpha > 20) opaque += 1;
      if ((red - firstRed).abs() +
              (green - firstGreen).abs() +
              (blue - firstBlue).abs() >
          12) {
        varied += 1;
      }
    }
    return samples > 0 &&
        opaque / samples >= 0.8 &&
        varied >= math.max(3, samples ~/ 200);
  }

  Future<List<int>?> renderSemanticStartScreenPreview(
    RenderScene scene,
  ) async {
    final viewportScene = sceneForViewport(scene);
    if (viewportScene.objects.isEmpty) return null;
    const width = 640;
    const height = 360;
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    final painter = FallbackRenderScenePainter(
      scene: viewportScene,
      visibleKinds: sessionState.visibleKinds,
      selectedElementIds: const <String>{},
      activeElementId: null,
      selectedLevelId: null,
      highlightedElementId: null,
      projectionMode: sessionState.projectionMode,
      interactionMode: RenderSceneInteractionMode.select,
      orbitProjectionStyle: sessionState.orbitProjectionStyle,
      displayStyle: sessionState.displayStyle,
      viewportTheme: getWidget().viewportTheme,
      camera: viewportController.camera,
      planCamera: viewportController.planCamera,
      draftWallStart: null,
      draftWallEnd: null,
      draftOpening: null,
      draftSurface: null,
      draftWallThicknessMeters:
          RenderSceneEditor.defaultWallThicknessMeters,
      draftWallHeightMeters: RenderSceneEditor.defaultWallHeightMeters,
      showObjectLabels: false,
      showReferenceGrid: false,
      units: sessionState.units,
    );
    painter.paint(canvas, const Size(640.0, 360.0));
    final image = await recorder.endRecording().toImage(width, height);
    try {
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      return byteData?.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  }

  void scheduleRecoveryAutosave() {
    sessionState.recoveryAutosaveTimer?.cancel();
    if (!sessionState.projectHasChanges || !isEngineBacked()) return;
    sessionState.recoveryAutosaveTimer = Timer(const Duration(seconds: 2), () {
      unawaited(writeRecoveryAutosave());
    });
  }

  Future<void> writeRecoveryAutosave({bool ignoreBusy = false}) async {
    if (!sessionState.projectHasChanges || !isEngineBacked() || sessionState.recoveryWriteInFlight) {
      return;
    }
    if (uiController.isBusy && !ignoreBusy) {
      scheduleRecoveryAutosave();
      return;
    }
    final repository = getEngineRepository();
    if (repository == null) return;
    sessionState.recoveryWriteInFlight = true;
    try {
      final json = await repository.snapshotProjectJson();
      await recoveryStore.write(
        projectName: sessionState.currentProjectName,
        json: json,
      );
    } catch (_) {
      // Recovery must never interrupt authoring or explicit saving.
    } finally {
      sessionState.recoveryWriteInFlight = false;
    }
  }

  Future<void> refreshHistoryState() async {
    final repository = getEngineRepository();
    if (!isEngineBacked() || repository == null) {
      notifyState(() {
        sessionState.canUndo = false;
        sessionState.canRedo = false;
      });
      return;
    }
    try {
      final counts = await repository.historyCounts();
      if (!isMounted()) return;
      notifyState(() {
        sessionState.canUndo = counts.undoCount > 0;
        sessionState.canRedo = counts.redoCount > 0;
      });
    } catch (_) {
      if (isMounted()) {
        notifyState(() {
          sessionState.canUndo = false;
          sessionState.canRedo = false;
        });
      }
    }
  }

  Future<void> undoProject() async {
    final repository = getEngineRepository();
    if (!isEngineBacked() || repository == null || uiController.isBusy || !sessionState.canUndo) {
      return;
    }
    notifyState(() {
      uiController.isBusy = true;
      uiController.statusMessage = 'Undoing...';
      uiController.loadError = null;
    });
    try {
      final result = await repository.undo();
      await applyLoadResult(result, sourceLabel: 'Undo');
      notifyState(() {
        sessionState.projectHasChanges = true;
        uiController.statusMessage = 'Undo applied.';
      });
      scheduleRecoveryAutosave();
    } catch (error) {
      if (!isMounted()) return;
      notifyState(() {
        uiController.isBusy = false;
        uiController.loadError = error.toString();
        uiController.statusMessage = 'Undo failed.';
      });
      await refreshHistoryState();
    }
  }

  Future<void> redoProject() async {
    final repository = getEngineRepository();
    if (!isEngineBacked() || repository == null || uiController.isBusy || !sessionState.canRedo) {
      return;
    }
    notifyState(() {
      uiController.isBusy = true;
      uiController.statusMessage = 'Redoing...';
      uiController.loadError = null;
    });
    try {
      final result = await repository.redo();
      await applyLoadResult(result, sourceLabel: 'Redo');
      notifyState(() {
        sessionState.projectHasChanges = true;
        uiController.statusMessage = 'Redo applied.';
      });
      scheduleRecoveryAutosave();
    } catch (error) {
      if (!isMounted()) return;
      notifyState(() {
        uiController.isBusy = false;
        uiController.loadError = error.toString();
        uiController.statusMessage = 'Redo failed.';
      });
      await refreshHistoryState();
    }
  }

  Future<void> exportActiveSheetPdf() async {
    final scene = getSheetSourceScene() ?? sessionState.scene;
    final sheet = sheetWorkspace.activeSheet;
    if (scene == null || sheet == null || !isMounted()) return;
    try {
      const service = DocumentPdfService();
      final settings = SheetDocumentSettings(
        projectName: sheet.projectName.isNotEmpty
            ? sheet.projectName
            : (sessionState.currentProjectName.isNotEmpty
                ? sessionState.currentProjectName
                : ArvelaBrand.projectName),
        author: sheet.designer.isNotEmpty ? sheet.designer : 'Project Team',
        sheetPrefix: sheet.number,
        scaleDenominator: 50,
        scope: DocumentationScope.currentFloorPlan,
        generatedAt: DateTime.now(),
      );
      final pdfBytes = await service.buildComposedSheetPdf(
        scene: scene,
        sheet: sheet,
        resolvedScenes: Map<String, RenderScene>.unmodifiable(getSheetViewScenes()),
        settings: settings,
      );
      await Printing.layoutPdf(
        name: '${sheet.number}_${sheet.title}.pdf',
        onLayout: (_) async => pdfBytes,
      );
    } catch (error) {
      if (!isMounted()) return;
      ScaffoldMessenger.of(getContext()).showSnackBar(
        SnackBar(content: Text('PDF eksportida xatolik: $error')),
      );
    }
  }

}

enum _WorkspaceExitChoice { save, discard }

class _SaveProjectNameDialog extends StatefulWidget {
  const _SaveProjectNameDialog({required this.initialName});

  final String initialName;

  @override
  State<_SaveProjectNameDialog> createState() => _SaveProjectNameDialogState();
}

class _SaveProjectNameDialogState extends State<_SaveProjectNameDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialName);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Loyihani saqlash'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        maxLength: 60,
        decoration: const InputDecoration(
          labelText: 'Loyiha nomi',
          hintText: 'Masalan: Mening yangi uyim',
        ),
        onSubmitted: (val) => Navigator.of(context).pop(val),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Bekor qilish'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: const Text('Saqlash'),
        ),
      ],
    );
  }
}
