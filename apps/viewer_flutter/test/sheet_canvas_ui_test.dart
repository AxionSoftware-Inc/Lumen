import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_models.dart';
import 'package:viewer_flutter/src/features/documentation/application/document_models.dart';
import 'package:viewer_flutter/src/features/documentation/presentation/sheet_canvas.dart';
import 'package:viewer_flutter/src/features/documentation/presentation/sheet_workspace_controller.dart';
import 'package:viewer_flutter/src/features/viewer/domain/view/view_configuration.dart';

void main() {
  late RenderScene sampleScene;

  setUpAll(() {
    final file = File('test/fixtures/render_scene_sample.json');
    sampleScene = parseRenderSceneJson(file.readAsStringSync()).scene!;
  });

  Widget buildTestWidget({
    required SheetWorkspaceController controller,
    VoidCallback? onClose,
    VoidCallback? onOpenPdf,
    ValueChanged<SheetViewReference>? onOpenView,
  }) {
    return MaterialApp(
      home: Scaffold(
        body: SheetCanvas(
          controller: controller,
          fallbackScene: sampleScene,
          resolvedScenes: const <String, RenderScene>{},
          onPlaceView: (view, x, y) async => controller.placeView(
            view: view,
            centerX: x,
            centerY: y,
          ),
          onClose: onClose ?? () {},
          onOpenPdf: onOpenPdf ?? () {},
          onOpenView: onOpenView,
        ),
      ),
    );
  }

  testWidgets('SheetCanvas renders sheet title block, format badge, and empty hint',
      (tester) async {
    tester.view.physicalSize = const Size(1024, 768);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final controller = SheetWorkspaceController();
    controller.createSheet(
      title: 'Architectural Floor Plan',
      paperSize: SheetPaperSize.a3,
      orientation: SheetOrientation.landscape,
      projectName: 'Highrise Center',
      designer: 'Ali Valiyev',
    );

    await tester.pumpWidget(buildTestWidget(controller: controller));
    await tester.pumpAndSettle();

    expect(find.textContaining('A101 · Architectural Floor Plan'), findsOneWidget);
    expect(find.text('HIGHRISE CENTER'), findsOneWidget);
    expect(find.text('A3 Landscape'), findsWidgets);
    expect(find.text('Chizdi: Ali Valiyev'), findsOneWidget);
    expect(find.text('Sheet is empty'), findsOneWidget);
  });

  testWidgets('SheetCanvas renders placed view with architectural view title and scale',
      (tester) async {
    tester.view.physicalSize = const Size(1024, 768);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final controller = SheetWorkspaceController();
    controller.createSheet(title: 'Level 1 Document');

    final view = SheetViewReference(
      id: 'view-plan-1',
      label: 'Level 1 Plan',
      kind: SheetViewKind.floorPlan,
      levelId: 1,
    );
    controller.placeView(view: view, centerX: 0.5, centerY: 0.4);

    await tester.pumpWidget(buildTestWidget(controller: controller));
    await tester.pumpAndSettle();

    expect(find.text('LEVEL 1 PLAN'), findsOneWidget);
    expect(find.text('1:100'), findsOneWidget);
    expect(find.text('1'), findsWidgets); // View number 1
  });

  testWidgets('SheetCanvas toggles grid and snap from context bar', (tester) async {
    tester.view.physicalSize = const Size(1024, 768);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final controller = SheetWorkspaceController();
    controller.createSheet();

    await tester.pumpWidget(buildTestWidget(controller: controller));
    await tester.pumpAndSettle();

    expect(controller.showGrid, isFalse);
    expect(controller.snapToGrid, isFalse);

    final gridButton = find.byTooltip('Chizma setkasi (Grid)');
    expect(gridButton, findsOneWidget);
    await tester.tap(gridButton);
    await tester.pumpAndSettle();
    expect(controller.showGrid, isTrue);

    final snapButton = find.byTooltip('Setkaga bog\'lash (Snap)');
    expect(snapButton, findsOneWidget);
    await tester.tap(snapButton);
    await tester.pumpAndSettle();
    expect(controller.snapToGrid, isTrue);
  });

  testWidgets('SheetCanvas renders general notes card when notes are present', (tester) async {
    tester.view.physicalSize = const Size(1024, 768);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final controller = SheetWorkspaceController();
    final sheet = controller.createSheet(title: 'Notes Test');
    controller.updateGeneralNotes(sheet.id, 'DIQQAT: Devorlar g\'ishtdan terilsin.');

    await tester.pumpWidget(buildTestWidget(controller: controller));
    await tester.pumpAndSettle();

    expect(find.text('UMUMIY QAYDLAR'), findsOneWidget);
    expect(find.text('DIQQAT: Devorlar g\'ishtdan terilsin.'), findsOneWidget);
  });

  testWidgets('SheetCanvas triggers onOpenView and toggles pan mode on placed viewport', (tester) async {
    tester.view.physicalSize = const Size(1024, 768);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final controller = SheetWorkspaceController();
    controller.createSheet();
    final view = SheetViewReference(
      id: 'view-plan-open',
      label: 'Level 1 Plan',
      kind: SheetViewKind.floorPlan,
      levelId: 1,
    );
    controller.placeView(view: view, centerX: 0.5, centerY: 0.4);

    SheetViewReference? openedRef;
    await tester.pumpWidget(
      buildTestWidget(
        controller: controller,
        onOpenView: (ref) => openedRef = ref,
      ),
    );
    await tester.pumpAndSettle();

    final openViewButton = find.byTooltip('Viewni ochish va tahrirlash (Open View)');
    expect(openViewButton, findsOneWidget);
    await tester.tap(openViewButton);
    await tester.pumpAndSettle();
    expect(openedRef?.id, 'view-plan-open');

    final panButton = find.byTooltip('Modelni crop-box ichida siljitish (Pan Model)');
    expect(panButton, findsOneWidget);
    await tester.tap(panButton);
    await tester.pumpAndSettle();

    expect(find.text('Pan Mode: Modelni siljiting'), findsOneWidget);

    controller.panPlacementModel('viewport-1', 2.0, 2.0);
    await tester.pumpAndSettle();
    expect(find.text('Markazga'), findsOneWidget);
    await tester.tap(find.text('Markazga'));
    await tester.pumpAndSettle();
    expect(controller.activeSheet!.placements.first.panX, 0.0);
    expect(controller.activeSheet!.placements.first.panY, 0.0);
  });

  testWidgets('SheetCanvas places and renders 3D isometric view with bounded framing', (tester) async {
    tester.view.physicalSize = const Size(1024, 768);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final controller = SheetWorkspaceController();
    controller.createSheet(title: '3D Presentation Sheet');
    final view3d = SheetViewReference(
      id: 'view-3d-iso',
      label: '3D Izometriya',
      kind: SheetViewKind.threeD,
      projectionMode: RenderSceneProjectionMode.isometric,
    );
    final placed = controller.placeView(view: view3d, centerX: 0.5, centerY: 0.5);
    expect(placed, isTrue);

    await tester.pumpWidget(buildTestWidget(controller: controller));
    await tester.pumpAndSettle();

    expect(find.text('3D IZOMETRIYA'), findsOneWidget);
    expect(find.text('NTS'), findsOneWidget);
  });

  testWidgets('SheetCanvas dragging viewport smoothly updates placement position', (tester) async {
    tester.view.physicalSize = const Size(1024, 768);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final controller = SheetWorkspaceController();
    controller.createSheet(title: 'Drag Test Sheet');
    final view = SheetViewReference(
      id: 'view-plan-drag',
      label: 'Level 1 Plan',
      kind: SheetViewKind.floorPlan,
      levelId: 1,
    );
    controller.placeView(view: view, centerX: 0.3, centerY: 0.3);

    await tester.pumpWidget(buildTestWidget(controller: controller));
    await tester.pumpAndSettle();

    final initialLeft = controller.activeSheet!.placements.first.left;
    final initialTop = controller.activeSheet!.placements.first.top;

    // Drag the view by its title bar
    await tester.drag(find.text('LEVEL 1 PLAN'), const Offset(80, 60));
    await tester.pumpAndSettle();

    final updatedLeft = controller.activeSheet!.placements.first.left;
    final updatedTop = controller.activeSheet!.placements.first.top;

    expect(updatedLeft, greaterThan(initialLeft));
    expect(updatedTop, greaterThan(initialTop));
  });
}
