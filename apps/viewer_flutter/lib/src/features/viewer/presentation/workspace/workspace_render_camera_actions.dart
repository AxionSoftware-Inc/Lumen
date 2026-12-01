import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../plugins/architectural_style_renderer/architectural_style_plugin.dart';
import '../../application/workspace/opened_view_tab.dart';
import '../../application/workspace/view_workspace_store.dart';
import '../viewport/render_scene_viewport_controller.dart';
import '../viewport/render_scene_viewport_planar.dart';
import '../viewport/render_scene_viewport_types.dart';
import 'workspace_session_state.dart';

/// Handles architectural render dialog launching and camera eye-height presets
/// for [WorkspaceLayoutBuilder].
class WorkspaceRenderCameraActions {
  const WorkspaceRenderCameraActions._();

  static Future<void> openRenderDialog({
    required BuildContext context,
    required bool Function() isMounted,
    required WorkspaceSessionState sessionState,
    required RenderSceneViewportController viewportController,
    required ViewWorkspaceStore viewWorkspace,
    required ArchitecturalStyleController styleController,
  }) async {
    final scene = sessionState.scene;
    if (scene == null) return;

    final currentCamera = await viewportController.getLiveCamera();
    var renderCamera = currentCamera;

    if (viewportController.projectionMode.isPlanar) {
      final planCenter = viewportController.planCamera.center;
      renderCamera = RenderSceneCameraState(
        center: RenderScenePoint(
          x: planCenter.x,
          y: planCenter.y,
          z: sessionState.scene?.bounds.center.z ?? planCenter.z,
        ),
        distance: math.max(currentCamera.distance, 15.0),
        yawRadians: currentCamera.yawRadians,
        pitchRadians: currentCamera.pitchRadians,
        zoomScale: currentCamera.zoomScale,
        fovDegrees: currentCamera.fovDegrees,
      );
    }

    final activeTab = viewWorkspace.activeTab;
    String cameraLabel;

    if (activeTab != null && activeTab.isCameraView) {
      cameraLabel = activeTab.label;
      final updatedTab = activeTab.copyWith(cameraState: renderCamera);
      viewWorkspace.replaceTab(updatedTab);
    } else {
      final cameraCount = viewWorkspace.cameraViews.length + 1;
      cameraLabel = 'Kamera $cameraCount';
      final tabId = 'camera-$cameraCount-${DateTime.now().millisecondsSinceEpoch}';
      final tab = OpenedViewTab(
        id: tabId,
        label: cameraLabel,
        kind: OpenedViewKind.threeD,
        projectionMode: RenderSceneProjectionMode.isometric,
        orbitProjectionStyle: sessionState.orbitProjectionStyle,
        displayStyle: sessionState.displayStyle,
        cameraState: renderCamera,
      );
      viewWorkspace.registerCameraView(tab);
    }

    if (!isMounted()) return;

    final viewportSize = viewportController.viewportSize;
    await ArchitecturalRenderDialog.show(
      context: context,
      scene: scene,
      camera: renderCamera,
      controller: styleController,
      projectName: sessionState.currentProjectName,
      cameraLabel: cameraLabel,
      orbitProjectionStyle: sessionState.orbitProjectionStyle,
      viewportSize: viewportSize.width > 50 && viewportSize.height > 50
          ? viewportSize
          : null,
      displayStyle: sessionState.displayStyle,
      appSettings: viewportController.settings,
      shadowsEnabled: viewportController.shadowsEnabled,
      visibleKinds: sessionState.visibleKinds,
    );
  }

  static void applyHumanEyeHeight({
    required BuildContext context,
    required RenderSceneViewportController viewportController,
    required void Function(RenderSceneOrbitProjectionStyle)
        setOrbitProjectionStyle,
    double levelElevationMeters = 0.0,
  }) {
    final current = viewportController.camera;
    final currentEye = current.eyePosition;
    final eyeZ = levelElevationMeters + 1.65;
    final nextCamera = RenderSceneCameraState.fromEyeAndTarget(
      eye: RenderScenePoint(x: currentEye.x, y: currentEye.y, z: eyeZ),
      target: RenderScenePoint(
        x: current.center.x,
        y: current.center.y,
        z: eyeZ - 0.08,
      ),
      fovDegrees: current.fovDegrees,
      zoomScale: current.zoomScale,
    );
    unawaited(viewportController.restoreCameraState(nextCamera));
    setOrbitProjectionStyle(RenderSceneOrbitProjectionStyle.perspective);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Kamera inson ko‘zi darajasiga (${eyeZ.toStringAsFixed(2)} m) to‘g‘rilandi',
        ),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  static Future<String?> showRenameCameraDialog({
    required BuildContext context,
    required String initialLabel,
  }) async {
    final controller = TextEditingController(text: initialLabel);
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Kamera nomini o‘zgartirish'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Kamera nomi',
            border: OutlineInputBorder(),
          ),
          onSubmitted: (value) => Navigator.of(ctx).pop(value.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Bekor qilish'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
            child: const Text('Saqlash'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (result == null || result.isEmpty) return null;
    return result;
  }

  static Future<void> showCameraMenu({
    required BuildContext context,
    required ViewWorkspaceStore viewWorkspace,
    required bool isPlanView,
    required Future<void> Function() onPlaceCameraOnPlan,
    required Future<void> Function() onSaveCurrentViewAsCamera,
    required VoidCallback onApplyHumanEyeHeight,
    required Future<void> Function(OpenedViewTab cam) onOpenCamera,
    required Future<void> Function(OpenedViewTab cam) onRenderCamera,
    required Future<void> Function(String id, String newLabel) onRenameCamera,
    required Future<void> Function(String id) onDeleteCamera,
  }) async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetCtx) {
        final cameras = viewWorkspace.cameraViews;
        final activeId = viewWorkspace.activeTabId;
        final theme = Theme.of(sheetCtx);
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(Icons.videocam_outlined,
                        color: theme.colorScheme.primary),
                    const SizedBox(width: 10),
                    Text(
                      'Kamera (Revit 3D)',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                ListTile(
                  leading: const Icon(Icons.add_location_alt_outlined),
                  title: const Text('Planda kamera qo‘yish (Revit)'),
                  subtitle: Text(
                    isPlanView
                        ? '1-nuqta: kamera, 2-nuqta: nishon yo‘nalishi'
                        : '2D rejaga o‘tib kamera va nishonni belgilash',
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                  onTap: () {
                    Navigator.of(sheetCtx).pop();
                    unawaited(onPlaceCameraOnPlan());
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.photo_camera_outlined),
                  title: const Text('Joriy ko‘rinishdan kamera saqlash'),
                  subtitle: const Text('Hozirgi 3D burchakni kamera sifatida saqlaydi'),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                  onTap: () {
                    Navigator.of(sheetCtx).pop();
                    unawaited(onSaveCurrentViewAsCamera());
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.person_pin_circle_outlined),
                  title: const Text('Inson ko‘zi balandligi (1.65 m)'),
                  subtitle: const Text('Perspektivani tabiiy ko‘z darajasiga qo‘yadi'),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                  onTap: () {
                    Navigator.of(sheetCtx).pop();
                    onApplyHumanEyeHeight();
                  },
                ),
                if (cameras.isNotEmpty) ...[
                  const Divider(height: 20),
                  Text(
                    'Saqlangan kameralar (${cameras.length})',
                    style: theme.textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 6),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 220),
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: cameras.length,
                      itemBuilder: (_, idx) {
                        final cam = cameras[idx];
                        final isSelected = cam.id == activeId;
                        return ListTile(
                          dense: true,
                          selected: isSelected,
                          leading: Icon(
                            Icons.videocam,
                            size: 20,
                            color: isSelected
                                ? theme.colorScheme.primary
                                : null,
                          ),
                          title: Text(
                            cam.label,
                            style: TextStyle(
                              fontWeight: isSelected
                                  ? FontWeight.bold
                                  : FontWeight.w500,
                            ),
                          ),
                          subtitle: cam.cameraState != null
                              ? Text(
                                  'FOV ${cam.cameraState!.fovDegrees.round()}° · Balandlik ${cam.cameraState!.eyePosition.z.toStringAsFixed(1)} m',
                                )
                              : null,
                          onTap: () {
                            Navigator.of(sheetCtx).pop();
                            unawaited(onOpenCamera(cam));
                          },
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                icon: const Icon(Icons.edit_outlined, size: 18),
                                tooltip: 'Nomini o‘zgartirish',
                                onPressed: () async {
                                  Navigator.of(sheetCtx).pop();
                                  final nextName = await showRenameCameraDialog(
                                    context: context,
                                    initialLabel: cam.label,
                                  );
                                  if (nextName != null) {
                                    await onRenameCamera(cam.id, nextName);
                                  }
                                },
                              ),
                              IconButton(
                                icon: const Icon(Icons.auto_awesome, size: 18),
                                tooltip: 'Render',
                                onPressed: () {
                                  Navigator.of(sheetCtx).pop();
                                  unawaited(onRenderCamera(cam));
                                },
                              ),
                              IconButton(
                                icon: const Icon(Icons.delete_outline, size: 18),
                                tooltip: 'Kamerani o‘chirish',
                                onPressed: () {
                                  Navigator.of(sheetCtx).pop();
                                  unawaited(onDeleteCamera(cam.id));
                                },
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}
