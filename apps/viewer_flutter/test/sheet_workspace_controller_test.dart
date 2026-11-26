import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/features/documentation/application/document_models.dart';
import 'package:viewer_flutter/src/features/documentation/presentation/sheet_workspace_controller.dart';
import 'package:viewer_flutter/src/features/viewer/domain/view/view_configuration.dart';

void main() {
  group('SheetWorkspaceController', () {
    test('creates deterministic sheet numbers and activates new sheet', () {
      final controller = SheetWorkspaceController();

      final first = controller.createSheet(title: 'Ground Floor');
      final second = controller.createSheet(title: 'Roof');

      expect(first.number, 'A101');
      expect(second.number, 'A102');
      expect(controller.activeSheetId, second.id);
      expect(controller.sheets, hasLength(2));
    });

    test('places each semantic view at most once on an active sheet', () {
      final controller = SheetWorkspaceController();
      controller.createSheet();
      final view = SheetViewReference(
        id: 'view-ground',
        label: 'Ground Floor',
        kind: SheetViewKind.floorPlan,
        projectionMode: RenderSceneProjectionMode.topDown,
        levelId: 1,
      );

      expect(
        controller.placeView(view: view, centerX: 0.5, centerY: 0.5),
        isTrue,
      );
      expect(
        controller.placeView(view: view, centerX: 0.5, centerY: 0.5),
        isFalse,
      );
      expect(controller.activeSheet!.placements, hasLength(1));
      expect(controller.activeSheet!.placements.single.width, 0.52);
      expect(controller.activeSheet!.placements.single.height, 0.60);
    });

    test('updates stored view presentation without changing semantic identity', () {
      final controller = SheetWorkspaceController();
      controller.createSheet();
      final view = SheetViewReference(
        id: 'view-3d',
        label: '3D',
        kind: SheetViewKind.threeD,
        projectionMode: RenderSceneProjectionMode.isometric,
      );
      controller.placeView(view: view, centerX: 0.5, centerY: 0.5);

      controller.updateViewPresentation(
        view.id,
        displayStyle: RenderSceneDisplayStyle.wireframe,
        orbitProjectionStyle: RenderSceneOrbitProjectionStyle.orthographic,
      );

      final updated = controller.activeSheet!.placements.single.view;
      expect(updated.id, view.id);
      expect(updated.displayStyle, RenderSceneDisplayStyle.wireframe);
      expect(
        updated.orbitProjectionStyle,
        RenderSceneOrbitProjectionStyle.orthographic,
      );
    });

    test('supports paper size and orientation configuration', () {
      final controller = SheetWorkspaceController();
      final sheet = controller.createSheet(
        title: 'Site Plan',
        paperSize: SheetPaperSize.a1,
        orientation: SheetOrientation.landscape,
      );

      expect(sheet.paperSize, SheetPaperSize.a1);
      expect(sheet.orientation, SheetOrientation.landscape);
      expect(sheet.formatLabel, 'A1 Landscape');
      expect(sheet.aspectRatio, closeTo(841 / 594, 0.01));

      controller.updatePaperFormat(
        sheet.id,
        paperSize: SheetPaperSize.a4,
        orientation: SheetOrientation.portrait,
      );

      final updated = controller.activeSheet!;
      expect(updated.paperSize, SheetPaperSize.a4);
      expect(updated.orientation, SheetOrientation.portrait);
      expect(updated.aspectRatio, closeTo(210 / 297, 0.01));
    });

    test('duplicates sheet preserving format, metadata, and placements with new ids', () {
      final controller = SheetWorkspaceController();
      final original = controller.createSheet(
        title: 'Original Level 1',
        paperSize: SheetPaperSize.a2,
        projectName: 'Grand Hotel',
        designer: 'John Doe',
      );
      final view = SheetViewReference(
        id: 'view-floor-1',
        label: 'Level 1 Plan',
        kind: SheetViewKind.floorPlan,
      );
      controller.placeView(view: view, centerX: 0.5, centerY: 0.5);

      final originalSnapshot = controller.activeSheet!;
      final duplicate = controller.duplicateSheet(original.id);
      expect(duplicate, isNotNull);
      expect(duplicate!.number, 'A102');
      expect(duplicate.title, 'Original Level 1 (Nusxa)');
      expect(duplicate.paperSize, SheetPaperSize.a2);
      expect(duplicate.projectName, 'Grand Hotel');
      expect(duplicate.designer, 'John Doe');
      expect(duplicate.placements, hasLength(1));
      expect(duplicate.placements.first.view.id, 'view-floor-1');
      expect(duplicate.placements.first.id, isNot(originalSnapshot.placements.first.id));
      expect(controller.activeSheetId, duplicate.id);
      expect(controller.sheets, hasLength(2));
    });

    test('deletes sheet and shifts active sheet cleanly', () {
      final controller = SheetWorkspaceController();
      final first = controller.createSheet(title: 'Sheet 1');
      final second = controller.createSheet(title: 'Sheet 2');

      expect(controller.activeSheetId, second.id);
      final deleted = controller.deleteSheet(second.id);

      expect(deleted, isTrue);
      expect(controller.sheets, hasLength(1));
      expect(controller.activeSheetId, first.id);

      controller.deleteSheet(first.id);
      expect(controller.sheets, isEmpty);
      expect(controller.activeSheetId, isNull);
    });

    test('updates placement scale and aligns placement on sheet', () {
      final controller = SheetWorkspaceController();
      controller.createSheet();
      final view = SheetViewReference(
        id: 'view-elev-north',
        label: 'North Elevation',
        kind: SheetViewKind.elevation,
      );
      controller.placeView(view: view, centerX: 0.5, centerY: 0.5);
      final placementId = controller.activeSheet!.placements.first.id;

      controller.updatePlacementScale(placementId, '1:50');
      expect(controller.activeSheet!.placements.first.scale, '1:50');

      controller.alignPlacement(placementId, SheetAlignment.alignLeft);
      expect(controller.activeSheet!.placements.first.left, 0.02);

      controller.alignPlacement(placementId, SheetAlignment.alignTop);
      expect(controller.activeSheet!.placements.first.top, 0.02);
    });

    test('toggles grid and snapping mode', () {
      final controller = SheetWorkspaceController();
      expect(controller.showGrid, isFalse);
      expect(controller.snapToGrid, isFalse);

      controller.toggleGrid();
      expect(controller.showGrid, isTrue);

      controller.toggleSnap();
      expect(controller.snapToGrid, isTrue);
    });

    test('places view using reference scaleDenominator as default scale', () {
      final controller = SheetWorkspaceController();
      controller.createSheet();
      final view = SheetViewReference(
        id: 'view-plan-50',
        label: 'Level 1 Plan 1:50',
        kind: SheetViewKind.floorPlan,
        scaleDenominator: 50,
      );
      controller.placeView(view: view, centerX: 0.5, centerY: 0.5);
      expect(controller.activeSheet!.placements.first.scale, '1:50');
    });

    test('pans model inside placed viewport', () {
      final controller = SheetWorkspaceController();
      controller.createSheet();
      final view = SheetViewReference(
        id: 'view-plan-pan',
        label: 'Level 1 Plan',
        kind: SheetViewKind.floorPlan,
      );
      controller.placeView(view: view, centerX: 0.5, centerY: 0.5);
      final id = controller.activeSheet!.placements.first.id;
      expect(controller.activeSheet!.placements.first.panX, 0.0);
      expect(controller.activeSheet!.placements.first.panY, 0.0);

      controller.panPlacementModel(id, 2.5, -1.8);
      expect(controller.activeSheet!.placements.first.panX, 2.5);
      expect(controller.activeSheet!.placements.first.panY, -1.8);

      controller.resetPlacementPan(id);
      expect(controller.activeSheet!.placements.first.panX, 0.0);
      expect(controller.activeSheet!.placements.first.panY, 0.0);
    });

    test('updates sheet general notes and metadata', () {
      final controller = SheetWorkspaceController();
      final sheet = controller.createSheet(title: 'Main Plan');
      expect(sheet.generalNotes, isEmpty);

      controller.updateGeneralNotes(sheet.id, '1. Barcha o\'lchamlar mm da ko\'rsatilgan.\n2. GOST talablari.');
      expect(controller.activeSheet!.generalNotes, contains('Barcha o\'lchamlar mm'));

      controller.updateSheetMetadata(
        sheet.id,
        generalNotes: 'Yangilangan eslatma',
      );
      expect(controller.activeSheet!.generalNotes, 'Yangilangan eslatma');
    });
  });

  test('sheet document settings keep a filesystem-safe PDF name', () {
    final settings = SheetDocumentSettings(
      projectName: ' Tower / A ',
      author: 'Team',
      sheetPrefix: 'A',
      scaleDenominator: 50,
      scope: DocumentationScope.currentFloorPlan,
      generatedAt: DateTime.utc(2026, 9, 10),
    );

    expect(settings.safeFileName, 'Tower_A_documentation.pdf');
  });
}
