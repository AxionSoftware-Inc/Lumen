import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:viewer_flutter/src/core/application/render_scene/render_scene_models.dart';
import 'package:viewer_flutter/src/features/projects/presentation/browser/project_browser_panel.dart';
import 'package:viewer_flutter/src/features/projects/presentation/browser/project_browser_views.dart';
import 'package:viewer_flutter/src/features/viewer/application/workspace/opened_view_tab.dart';
import 'package:viewer_flutter/src/features/viewer/application/workspace/view_workspace_store.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_projection.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_types.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/workspace/viewport_settings_inspector_card.dart';
import 'package:viewer_flutter/src/plugins/architectural_style_renderer/architectural_drawing_renderer.dart';
import 'package:viewer_flutter/src/plugins/architectural_style_renderer/architectural_render_dialog.dart';
import 'support/legacy_render_scene_editor.dart';
import 'package:viewer_flutter/src/features/authoring/application/scene/render_scene_ground_helper.dart';
import 'package:viewer_flutter/src/plugins/architectural_style_renderer/architectural_render_inspector_card.dart';
import 'package:viewer_flutter/src/plugins/architectural_style_renderer/architectural_render_mode.dart';
import 'package:viewer_flutter/src/plugins/architectural_style_renderer/architectural_style_controller.dart';

RenderScene _sceneWithLevel() => const RenderScene(
      sceneVersion: 1,
      units: 'meters',
      coordinateSystem: 'X/Y plan, Z up',
      objectCount: 0,
      vertexCount: 0,
      indexCount: 0,
      bounds: RenderSceneBounds(
        min: RenderScenePoint(x: 0, y: 0, z: 0),
        max: RenderScenePoint(x: 10, y: 10, z: 3),
      ),
      objects: <RenderSceneObject>[],
      levels: <RenderSceneLevel>[
        RenderSceneLevel(
          levelId: 1,
          name: 'Level 1',
          elevationMeters: 0,
          defaultWallHeightMeters: 3,
        ),
      ],
      materials: <RenderSceneMaterial>[],
      sections: <RenderSceneSection>[],
      source: 'test',
      diagnostics: RenderSceneDiagnostics(
        source: 'test',
        objectCount: 0,
        selectableObjectCount: 0,
        visibleObjectCount: 0,
        vertexCount: 0,
        indexCount: 0,
        triangleCount: 0,
        levelCount: 1,
        missingGeometryCount: 0,
        invalidBoundsCount: 0,
        invalidIndexCount: 0,
        kindCounts: <String, int>{},
        warnings: <String>[],
        errors: <String>[],
      ),
    );

void main() {
  group('Camera views and render workflow', () {
    test('ViewWorkspaceStore tracks, retrieves, and removes camera views', () {
      final store = ViewWorkspaceStore.standard();
      store.resetForScene(_sceneWithLevel());

      expect(store.cameraViews, isEmpty);

      final cam1 = OpenedViewTab(
        id: 'camera-1-12345',
        label: 'Kamera 1',
        kind: OpenedViewKind.threeD,
        projectionMode: RenderSceneProjectionMode.isometric,
        orbitProjectionStyle: RenderSceneOrbitProjectionStyle.perspective,
      );

      store.registerCameraView(cam1);
      expect(store.cameraViews, hasLength(1));
      expect(store.cameraViews.first.label, 'Kamera 1');
      expect(store.cameraById('camera-1-12345'), isNotNull);

      // Adding tab also registers camera view if isCameraView
      final cam2 = OpenedViewTab(
        id: 'camera-2-67890',
        label: 'Kamera 2',
        kind: OpenedViewKind.threeD,
        projectionMode: RenderSceneProjectionMode.isometric,
      );
      store.addTab(cam2);
      expect(store.cameraViews, hasLength(2));

      // Removing camera view
      store.removeCameraView('camera-1-12345');
      expect(store.cameraViews, hasLength(1));
      expect(store.cameraViews.first.id, 'camera-2-67890');
    });

    testWidgets('ProjectBrowserViews displays Kameralar group and triggers open, render, and delete callbacks', (tester) async {
      final camTab = OpenedViewTab(
        id: 'camera-1-test',
        label: 'Kamera 1',
        kind: OpenedViewKind.threeD,
        projectionMode: RenderSceneProjectionMode.isometric,
      );

      OpenedViewTab? openedCam;
      OpenedViewTab? renderedCam;
      OpenedViewTab? deletedCam;
      var createdCamera = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ProjectBrowserViews(
                scene: _sceneWithLevel(),
                activeViewTabId: 'view-3d-default',
                onOpen3d: () async {},
                onOpenFloorPlan: (_) async {},
                onOpenElevation: (_) async {},
                onOpenSection: (_) async {},
                viewPresentationById: const {},
                sheets: const [],
                onCreateSheet: () {},
                onOpenSheet: (_) {},
                cameraViews: <OpenedViewTab>[camTab],
                onCreateCamera: () => createdCamera = true,
                onOpenCamera: (cam) => openedCam = cam,
                onRenderCamera: (cam) => renderedCam = cam,
                onDeleteCamera: (cam) => deletedCam = cam,
              ),
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Kameralar group should be present
      expect(find.text('Kameralar (1)'), findsOneWidget);
      expect(find.text('Kamera 1'), findsOneWidget);

      // Tap on the camera tile to open
      await tester.tap(find.text('Kamera 1'));
      await tester.pumpAndSettle();
      expect(openedCam?.id, 'camera-1-test');

      // Tap on render button for camera
      final renderBtn = find.byTooltip('Render');
      expect(renderBtn, findsOneWidget);
      await tester.tap(renderBtn);
      await tester.pumpAndSettle();
      expect(renderedCam?.id, 'camera-1-test');

      // Tap on delete button for camera
      final deleteBtn = find.byTooltip('Kamerani o\'chirish');
      expect(deleteBtn, findsOneWidget);
      await tester.tap(deleteBtn);
      await tester.pumpAndSettle();
      expect(deletedCam?.id, 'camera-1-test');

      // Tap on create camera button in list
      final addTile = find.text("Yangi kamera qo'yish");
      expect(addTile, findsOneWidget);
      await tester.tap(addTile);
      await tester.pumpAndSettle();
      expect(createdCamera, isTrue);
    });

    test('ArchitecturalDrawingRenderer produces valid PNG image bytes', () async {
      const renderer = ArchitecturalDrawingRenderer();
      final scene = _sceneWithLevel();
      const camera = RenderSceneCameraState(
        yawRadians: 0.5,
        pitchRadians: 0.3,
        distance: 15.0,
        zoomScale: 1.0,
        center: RenderScenePoint(x: 5, y: 5, z: 1.5),
      );

      final bytes = await renderer.renderToPngBytes(
        scene: scene,
        camera: camera,
        options: ArchitecturalStyleOptions.hiddenLinePreset,
        targetSize: const Size(640, 360),
      );

      expect(bytes, isNotEmpty);
      // PNG header signature: 0x89, 'P', 'N', 'G', 0x0D, 0x0A, 0x1A, 0x0A
      expect(bytes.sublist(0, 8), equals(<int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]));
    });

    testWidgets('ArchitecturalRenderInspectorCard displays RENDER QILISH button and triggers callback', (tester) async {
      final controller = ArchitecturalStyleController();
      var renderTriggered = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ArchitecturalRenderInspectorCard(
              controller: controller,
              isCameraView: true,
              activeViewLabel: 'Kamera 1',
              onOpenRenderDialog: () => renderTriggered = true,
            ),
          ),
        ),
      );

      expect(find.text('Kamera 1'), findsOneWidget);
      expect(find.text('RENDER QILISH'), findsOneWidget);
      expect(find.text('Chizma'), findsOneWidget);
      expect(find.text('Blueprint'), findsOneWidget);

      await tester.tap(find.text('RENDER QILISH'));
      await tester.pumpAndSettle();
      expect(renderTriggered, isTrue);
    });

    testWidgets('ArchitecturalRenderDialog displays preview, preset buttons and save button', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final controller = ArchitecturalStyleController();
      final scene = _sceneWithLevel();
      const camera = RenderSceneCameraState(
        yawRadians: 0.5,
        pitchRadians: 0.3,
        distance: 15.0,
        zoomScale: 1.0,
        center: RenderScenePoint(x: 5, y: 5, z: 1.5),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 1200,
              height: 760,
              child: ArchitecturalRenderDialog(
                scene: scene,
                camera: camera,
                controller: controller,
                cameraLabel: 'Kamera 1',
              ),
            ),
          ),
        ),
      );

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Arxitektura Chizma Renderi'), findsOneWidget);
      expect(find.text('Kamera Proyeksiyasi'), findsOneWidget);
      expect(find.text('Perspektiv'), findsOneWidget);
      expect(find.text('Ortografik'), findsOneWidget);
      expect(find.text('Render Uslubi'), findsOneWidget);
      expect(find.text('Gips (Clay)'), findsOneWidget);
      expect(find.text('Render Sifati (Rezolyutsiya)'), findsOneWidget);
      expect(find.text('2K QHD (1440p)'), findsOneWidget);
      expect(find.text('Rasmni Saqlash (PNG)'), findsOneWidget);

      // Open Render Uslubi dropdown
      await tester.tap(find.text('Gips (Clay)'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Moviy (Blueprint)'), findsWidgets);
      expect(find.text('Chizma (CAD)'), findsWidgets);

      // Select Chizma (CAD)
      await tester.tap(find.text('Chizma (CAD)').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // Tap Ortografik toggle
      await tester.tap(find.text('Ortografik'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
    });

    test('Perspective projection produces natural proportional scale matching orthographic at focus center', () {
      final scene = _sceneWithLevel();
      const camera = RenderSceneCameraState(
        yawRadians: 0.0,
        pitchRadians: 0.0,
        distance: 20.0,
        zoomScale: 1.0,
        center: RenderScenePoint(x: 0, y: 0, z: 0),
      );

      final orthoProj = RenderSceneProjection(
        sceneBounds: scene.bounds,
        canvasSize: const Size(1920, 1080),
        projectionMode: RenderSceneProjectionMode.isometric,
        orbitProjectionStyle: RenderSceneOrbitProjectionStyle.orthographic,
        planCamera: const RenderScenePlanCameraState(
          center: RenderScenePoint(x: 0, y: 0, z: 0),
          zoom: 1.0,
        ),
        camera: camera,
        padding: 0.0,
      );

      final perspProj = RenderSceneProjection(
        sceneBounds: scene.bounds,
        canvasSize: const Size(1920, 1080),
        projectionMode: RenderSceneProjectionMode.isometric,
        orbitProjectionStyle: RenderSceneOrbitProjectionStyle.perspective,
        planCamera: const RenderScenePlanCameraState(
          center: RenderScenePoint(x: 0, y: 0, z: 0),
          zoom: 1.0,
        ),
        camera: camera,
        padding: 0.0,
      );

      // A point 2 meters to the side at the focus plane (depth = distance = 20)
      final testPoint = const RenderScenePoint(x: 0, y: 2, z: 0);
      final orthoScreen = orthoProj.project(testPoint).screen;
      final perspScreen = perspProj.project(testPoint).screen;

      // In natural perspective, at the focus center distance, scale matches orthographic
      expect(perspScreen.dx, closeTo(orthoScreen.dx, 0.001));
      expect(perspScreen.dy, closeTo(orthoScreen.dy, 0.001));

      // Near point (depth = 15) is moderately larger (approx 20/15 = 1.33x)
      final nearPoint = const RenderScenePoint(x: 5, y: 2, z: 0); // eye is at (20, 0, 0), so x=5 is distance 15
      final nearProj = perspProj.project(nearPoint).screen;
      final centerOffset = perspProj.viewportCenter;
      final distFromCenter = (nearProj - centerOffset).distance;
      expect(distFromCenter, greaterThan(0));
      expect(distFromCenter.isFinite, isTrue);
      // Ensure no rubber explosion (not thousands of pixels off)
      expect(distFromCenter, lessThan(3000));
    });

    test('Ground plane is attached by default, selectable, level editable, deletable, and rendered', () async {
      // Create a scene with a wall
      final baseScene = _sceneWithLevel().copyWith(
        objects: [
          const RenderSceneObject(
            elementId: 101,
            kind: 'wall',
            levelId: 1,
            selectable: true,
            visibleByDefault: true,
            revision: 1,
            bounds: RenderSceneBounds(
              min: RenderScenePoint(x: 0, y: 0, z: 0),
              max: RenderScenePoint(x: 5, y: 0.3, z: 3),
            ),
            mesh: RenderSceneMesh(
              positions: [
                RenderScenePoint(x: 0, y: 0, z: 0),
                RenderScenePoint(x: 5, y: 0, z: 0),
                RenderScenePoint(x: 5, y: 0, z: 3),
                RenderScenePoint(x: 0, y: 0, z: 3),
              ],
              indices: [0, 1, 2, 0, 2, 3],
              normals: [
                RenderScenePoint(x: 0, y: -1, z: 0),
                RenderScenePoint(x: 0, y: -1, z: 0),
                RenderScenePoint(x: 0, y: -1, z: 0),
                RenderScenePoint(x: 0, y: -1, z: 0),
              ],
              triangleMaterialIds: [],
            ),
            materialCategory: 'wall',
          ),
        ],
      );

      // 1. Ensure default ground attaches a selectable ground plane
      final sceneWithGround = RenderSceneGroundHelper.ensureDefaultGround(baseScene);
      expect(RenderSceneGroundHelper.hasGround(sceneWithGround), isTrue);

      final ground = RenderSceneGroundHelper.findGround(sceneWithGround);
      expect(ground, isNotNull);
      expect(ground!.elementId, RenderSceneGroundHelper.defaultGroundElementId);
      expect(ground.kindKey, 'site');
      expect(ground.selectable, isTrue);

      // 2. Change ground elevation level
      final elevatedScene = RenderSceneEditor.updateGroundElevation(sceneWithGround, -0.50);
      final elevatedGround = RenderSceneGroundHelper.findGround(elevatedScene);
      expect(elevatedGround, isNotNull);
      expect(elevatedGround!.metadata['elevation'], -0.50);
      expect(elevatedGround.bounds.max.z, closeTo(-0.50 + 0.02, 0.01));

      // 3. Render includes the ground plane
      const renderer = ArchitecturalDrawingRenderer();
      const camera = RenderSceneCameraState(
        center: RenderScenePoint(x: 2.5, y: 0, z: 1.5),
        yawRadians: 0.785,
        pitchRadians: 0.523,
        distance: 12.0,
        zoomScale: 1.0,
      );

      final renderBytes = await renderer.renderToPngBytes(
        scene: elevatedScene,
        camera: camera,
        options: const ArchitecturalStyleOptions(
          mode: ArchitecturalRenderMode.shadedWithEdges,
          groundShadows: true,
          castShadows: true,
        ),
      );
      expect(renderBytes, isNotEmpty);

      // 4. Delete ground plane
      final deletedScene = RenderSceneEditor.deleteObject(
        scene: elevatedScene,
        target: elevatedGround,
      );
      expect(RenderSceneGroundHelper.hasGround(deletedScene), isFalse);

      // Render produces valid bytes even when ground is deleted
      final renderNoGround = await renderer.renderToPngBytes(
        scene: deletedScene,
        camera: camera,
        options: const ArchitecturalStyleOptions(
          mode: ArchitecturalRenderMode.shadedWithEdges,
          groundShadows: true,
        ),
      );
      expect(renderNoGround, isNotEmpty);
    });

    test('RenderSceneCameraState.fromEyeAndTarget round-trips eyePosition and focalLengthMm', () {
      const eye = RenderScenePoint(x: 2.0, y: -3.0, z: 1.65);
      const target = RenderScenePoint(x: 7.0, y: 4.0, z: 2.15);
      final cam = RenderSceneCameraState.fromEyeAndTarget(
        eye: eye,
        target: target,
        fovDegrees: 53.0,
      );

      final computedEye = cam.eyePosition;
      expect(computedEye.x, closeTo(eye.x, 1e-4));
      expect(computedEye.y, closeTo(eye.y, 1e-4));
      expect(computedEye.z, closeTo(eye.z, 1e-4));
      expect(cam.center, equals(target));
      expect(cam.fovDegrees, equals(53.0));
      expect(cam.focalLengthMm, closeTo(24.0, 1.0));
    });

    test('ViewWorkspaceStore.renameCameraView updates both camera list and opened tab', () {
      final store = ViewWorkspaceStore.standard();
      store.resetForScene(_sceneWithLevel());
      final cam = OpenedViewTab(
        id: 'camera-1-rename',
        label: 'Kamera 1',
        kind: OpenedViewKind.threeD,
        projectionMode: RenderSceneProjectionMode.isometric,
      );
      store.addTab(cam);

      expect(store.renameCameraView('camera-1-rename', 'Mehmonxona'), isTrue);
      expect(store.cameraById('camera-1-rename')?.label, 'Mehmonxona');
      expect(store.tabById('camera-1-rename')?.label, 'Mehmonxona');
    });

    testWidgets('ViewportSettingsInspectorCard exposes Revit camera controls and updates state', (tester) async {
      final camTab = OpenedViewTab(
        id: 'camera-1-ui',
        label: 'Kirish perspektivasi',
        kind: OpenedViewKind.threeD,
        projectionMode: RenderSceneProjectionMode.isometric,
      );
      final initialCam = RenderSceneCameraState.fromEyeAndTarget(
        eye: const RenderScenePoint(x: 0, y: 0, z: 1.65),
        target: const RenderScenePoint(x: 5, y: 5, z: 1.65),
        fovDegrees: 45.0,
      );

      RenderSceneCameraState? updatedCam;
      var placeOnPlanTapped = false;
      var saveCurrentTapped = false;
      var returnedTo3d = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ViewportSettingsInspectorCard(
                orbitProjectionStyle: RenderSceneOrbitProjectionStyle.perspective,
                onOrbitProjectionStyleChanged: (_) {},
                onFitCamera: () {},
                hasSectionBox: false,
                onSectionBox: () {},
                onOpenRender: () {},
                activeCameraTab: camTab,
                cameraViews: [camTab],
                cameraState: initialCam,
                onPlaceCameraOnPlan: () => placeOnPlanTapped = true,
                onSaveCurrentCamera: () => saveCurrentTapped = true,
                onSelectCamera: (_) {},
                onUpdateCameraState: (next) => updatedCam = next,
                onReturnToStandard3D: () => returnedTo3d = true,
              ),
            ),
          ),
        ),
      );

      expect(find.text('Kirish perspektivasi'), findsAtLeastNWidgets(1));
      expect(find.text('KAMERA XUSUSIYATLARI'), findsOneWidget);
      expect(find.text('Planda qo‘yish'), findsOneWidget);
      expect(find.text('Kamera saqlash'), findsOneWidget);

      await tester.tap(find.text('Planda qo‘yish'));
      expect(placeOnPlanTapped, isTrue);

      await tester.tap(find.text('Kamera saqlash'));
      expect(saveCurrentTapped, isTrue);

      await tester.tap(find.text('24mm'));
      expect(updatedCam?.fovDegrees, equals(53.0));

      await tester.tap(find.byTooltip('Oddiy 3D ga qaytish'));
      expect(returnedTo3d, isTrue);
    });

    testWidgets('ProjectBrowserPanel omits Categories section', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ProjectBrowserPanel(
              scene: _sceneWithLevel(),
              availableKinds: const <String>['wall', 'door'],
              visibleKinds: const <String>{},
              activeViewTabId: 'view-3d-default',
              onClose: () {},
              onVisibleKindsChanged: (_) {},
              onOpen3d: () async {},
              onOpenFloorPlan: (_) async {},
              onOpenElevation: (_) async {},
              onOpenSection: (_) async {},
              viewPresentationById: const {},
              sheets: const [],
              onCreateSheet: () {},
              onOpenSheet: (_) {},
              onOpenSchedule: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Schedules'), findsOneWidget);
      expect(find.text('Categories'), findsNothing);
    });
  });
}
