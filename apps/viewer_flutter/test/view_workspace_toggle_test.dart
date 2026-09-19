import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:viewer_flutter/src/core/application/render_scene/render_scene_models.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_types.dart';
import 'package:viewer_flutter/src/features/viewer/application/workspace/view_workspace_store.dart';
import 'package:viewer_flutter/src/features/viewer/application/workspace/opened_view_tab.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/workspace/workspace_chrome.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_controller.dart';
import 'package:viewer_flutter/src/features/viewer/presentation/viewport/render_scene_viewport_widget.dart';

void main() {
  test('workspace opens one default view and can restore a preferred 3D view',
      () {
    final store = ViewWorkspaceStore.standard();
    store.resetForScene(_sceneWithLevel());

    expect(store.activeTabId, ViewWorkspaceStore.floorPlanId(1));
    expect(store.tabs, hasLength(1));
    expect(store.tabs.single.kind, OpenedViewKind.floorPlan);
    expect(store.tabById(ViewWorkspaceStore.threeDViewId), isNull);

    store.resetForScene(
      _sceneWithLevel(),
      preferredView: OpenedViewTab(
        id: ViewWorkspaceStore.threeDViewId,
        label: '3D View',
        kind: OpenedViewKind.threeD,
        projectionMode: RenderSceneProjectionMode.isometric,
      ),
    );
    expect(store.activeTabId, ViewWorkspaceStore.threeDViewId);
    expect(store.tabs, hasLength(1));
    expect(store.tabs.single.kind, OpenedViewKind.threeD);
  });

  testWidgets('viewport deck exposes one dynamic 2D/3D destination button',
      (tester) async {
    RenderSceneProjectionMode? requestedMode;

    Future<void> pump(RenderSceneProjectionMode mode) {
      return tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: ViewportControlDeck(
                hasScene: true,
                projectionMode: mode,
                displayStyle: RenderSceneDisplayStyle.solid,
                orbitStyle: RenderSceneOrbitProjectionStyle.perspective,
                onProjectionChanged: (value) => requestedMode = value,
                onDisplayStyleChanged: (_) {},
                shadowsEnabled: false,
                onShadowsChanged: (_) {},
                hdriVisible: false,
                onHdriChanged: (_) {},
                onOrbitStyleChanged: (_) {},
                onFit: () {},
                hasSectionBox: false,
                onSectionBox: () {},
              ),
            ),
          ),
        ),
      );
    }

    await pump(RenderSceneProjectionMode.northElevation);
    expect(find.text('3D'), findsOneWidget);
    expect(find.text('2D'), findsNothing);
    await tester.tap(find.text('3D'));
    expect(requestedMode, RenderSceneProjectionMode.isometric);

    requestedMode = null;
    await pump(RenderSceneProjectionMode.isometric);
    expect(find.text('2D'), findsOneWidget);
    expect(find.text('3D'), findsNothing);
    await tester.tap(find.text('2D'));
    expect(requestedMode, RenderSceneProjectionMode.topDown);
  });

  testWidgets(
      'authoring palette keeps model tools in one column and swipes to annotations',
      (tester) async {
    WorkspaceToolSelection.tab = WorkspaceToolTab.model;
    addTearDown(() => WorkspaceToolSelection.tab = WorkspaceToolTab.model);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AuthoringToolPalette(
            mode: RenderSceneInteractionMode.select,
            enabled: true,
            dockSide: AuthoringToolDockSide.left,
            onModeChanged: (_) {},
          ),
        ),
      ),
    );

    final wall = tester.getRect(find.text('Wall'));
    final door = tester.getRect(find.text('Door'));
    expect(find.text('Tools'), findsNothing);
    expect(find.text('Model'), findsNothing);
    expect(find.text('Annotate'), findsNothing);
    expect((wall.center.dx - door.center.dx).abs(), lessThan(1));

    await tester.drag(
      find.text('Select'),
      const Offset(120, 0),
    );
    await tester.pumpAndSettle();

    expect(find.text('Text'), findsOneWidget);
    expect(find.text('Wall'), findsNothing);
  });

  testWidgets('ViewCube maps top, front and right faces to 3D orbit views',
      (tester) async {
    final requestedViews = <ViewportViewCubeView>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: ViewportViewCube(
              camera: const RenderSceneCameraState(
                center: RenderScenePoint(x: 0, y: 0, z: 0),
                distance: 10,
                yawRadians: 0.785,
                pitchRadians: 0.604,
                zoomScale: 1,
              ),
              onViewChanged: requestedViews.add,
            ),
          ),
        ),
      ),
    );

    final paint = find
        .descendant(
          of: find.byType(ViewportViewCube),
          matching: find.byType(CustomPaint),
        )
        .last;
    final rect = tester.getRect(paint);

    await tester.tapAt(
      Offset(rect.left + rect.width * 0.5, rect.top + rect.height * 0.4),
    );
    await tester.tapAt(
      Offset(rect.left + rect.width * 0.38, rect.top + rect.height * 0.66),
    );
    await tester.tapAt(
      Offset(rect.left + rect.width * 0.62, rect.top + rect.height * 0.66),
    );

    expect(requestedViews.map((view) => view.label), <String>[
      'Top',
      'Front',
      'Right',
    ]);
    expect(
      requestedViews.every(
        (view) =>
            view.label == 'Top' ||
            view.label == 'Front' ||
            view.label == 'Right',
      ),
      isTrue,
    );

    expect(
      find.descendant(
        of: find.byType(ViewportViewCube),
        matching: find.byType(Material),
      ),
      findsNothing,
    );

    await tester.drag(
      paint,
      const Offset(24, -12),
    );
    expect(requestedViews.last.label, 'Orbit');
  });

  testWidgets(
      'ViewCube streams orbit drag samples with viewport pitch direction',
      (tester) async {
    final liveViews = <ViewportViewCubeView>[];
    const initialPitch = 0.4;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: ViewportViewCube(
              camera: const RenderSceneCameraState(
                center: RenderScenePoint(x: 0, y: 0, z: 0),
                distance: 10,
                yawRadians: 0.785,
                pitchRadians: initialPitch,
                zoomScale: 1,
              ),
              onViewChanged: (_) {},
              onOrbitChanged: liveViews.add,
            ),
          ),
        ),
      ),
    );

    final paint = find
        .descendant(
          of: find.byType(ViewportViewCube),
          matching: find.byType(CustomPaint),
        )
        .last;
    await tester.drag(paint, const Offset(0, 24));

    expect(liveViews, isNotEmpty);
    expect(liveViews.last.label, 'Orbit');
    expect(liveViews.last.pitchRadians, greaterThan(initialPitch));
  });

  testWidgets('ViewCube does not resend an already active face',
      (tester) async {
    final requestedViews = <ViewportViewCubeView>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: ViewportViewCube(
              camera: const RenderSceneCameraState(
                center: RenderScenePoint(x: 0, y: 0, z: 0),
                distance: 10,
                yawRadians: 0,
                pitchRadians: 0,
                zoomScale: 1,
              ),
              onViewChanged: requestedViews.add,
            ),
          ),
        ),
      ),
    );

    final paint = find
        .descendant(
          of: find.byType(ViewportViewCube),
          matching: find.byType(CustomPaint),
        )
        .last;
    final rect = tester.getRect(paint);
    await tester.tapAt(rect.center);

    expect(requestedViews, isEmpty);
  });

  testWidgets('preview mode keeps ViewCube out of the captured viewport',
      (tester) async {
    final controller = RenderSceneViewportController(
      backend: RenderSceneViewportBackend.fallback,
    );
    await controller.updateRenderScene(_sceneWithLevel(), resetView: true);
    final activeView = OpenedViewTab(
      id: '3d',
      label: '3D View',
      kind: OpenedViewKind.threeD,
      projectionMode: RenderSceneProjectionMode.isometric,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RenderSceneViewport(
            controller: controller,
            activeView: activeView,
            showViewCube: false,
            onViewCubeChanged: (_) {},
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(ViewportViewCube), findsNothing);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RenderSceneViewport(
            controller: controller,
            activeView: activeView,
            showViewCube: true,
            onViewCubeChanged: (_) {},
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(ViewportViewCube), findsOneWidget);
  });
}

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
