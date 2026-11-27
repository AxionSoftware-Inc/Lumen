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
    var renderCamera = currentCamera.copyWith(fovDegrees: 45.0);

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
        fovDegrees: 45.0,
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
    );
  }

  static void applyHumanEyeHeight({
    required BuildContext context,
    required RenderSceneViewportController viewportController,
    required void Function(RenderSceneOrbitProjectionStyle)
        setOrbitProjectionStyle,
  }) {
    unawaited(
      viewportController.setOrbitOrientation(
        yawRadians: viewportController.camera.yawRadians,
        pitchRadians: 0.05,
      ),
    );
    setOrbitProjectionStyle(RenderSceneOrbitProjectionStyle.perspective);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Kamera inson ko‘zi darajasiga (1.65m) to‘g‘rilandi'),
        duration: Duration(seconds: 2),
      ),
    );
  }
}
