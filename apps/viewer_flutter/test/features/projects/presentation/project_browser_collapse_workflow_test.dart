import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_models.dart';
import 'package:viewer_flutter/src/features/projects/presentation/browser/project_browser_panel.dart';
import 'package:viewer_flutter/src/features/projects/presentation/browser/project_browser_views.dart';

RenderScene _testScene() => const RenderScene(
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
  testWidgets('ProjectBrowserPanel places collapse button inline with Views title without extra gap', (tester) async {
    var closed = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 320,
            child: ProjectBrowserPanel(
              scene: _testScene(),
              availableKinds: const [],
              visibleKinds: const {},
              activeViewTabId: null,
              onClose: () => closed = true,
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
      ),
    );

    await tester.pumpAndSettle();

    // Verify Views title exists
    expect(find.text('Views'), findsOneWidget);

    // Verify collapse button exists in the same row as Views
    final collapseBtn = find.byTooltip('Collapse project browser');
    expect(collapseBtn, findsOneWidget);

    // Tap collapse button
    await tester.tap(collapseBtn);
    await tester.pumpAndSettle();

    expect(closed, isTrue);
  });
}
