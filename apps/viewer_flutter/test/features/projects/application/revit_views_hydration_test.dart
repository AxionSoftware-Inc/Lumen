import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_models.dart';
import 'package:viewer_flutter/src/features/documentation/application/document_models.dart';
import 'package:viewer_flutter/src/features/projects/application/revit_views_hydration.dart';
import 'package:viewer_flutter/src/features/schedules/domain/project_schedule_kind.dart';
import 'package:viewer_flutter/src/features/viewer/domain/view/view_configuration.dart';

RenderScene _makeTestScene({
  List<RenderSceneLevel> levels = const <RenderSceneLevel>[],
  List<RenderSceneSection> sections = const <RenderSceneSection>[],
  List<RenderSceneImportedSheet> importedSheets = const <RenderSceneImportedSheet>[],
  List<RenderSceneImportedCamera> importedCameras = const <RenderSceneImportedCamera>[],
}) {
  return RenderScene(
    sceneVersion: 1,
    units: 'meters',
    coordinateSystem: 'X/Y plan, Z up',
    objectCount: 0,
    vertexCount: 0,
    indexCount: 0,
    bounds: RenderSceneBounds(
      min: RenderScenePoint.zero(),
      max: const RenderScenePoint(x: 20, y: 20, z: 10),
    ),
    objects: const <RenderSceneObject>[],
    levels: levels,
    materials: const <RenderSceneMaterial>[],
    sections: sections,
    importedSheets: importedSheets,
    importedCameras: importedCameras,
    source: 'test.tbe.bin',
    diagnostics: RenderSceneDiagnostics.empty,
  );
}

void main() {
  test('hydrateCameras preserves perspective orientation and round-trips eye', () {
    final scene = _makeTestScene(
      importedCameras: const <RenderSceneImportedCamera>[
        RenderSceneImportedCamera(
          id: 'camera-revit-42',
          name: 'Lobby Camera',
          isPerspective: true,
          eye: RenderScenePoint(x: 0.0, y: 0.0, z: 5.0),
          forward: RenderScenePoint(x: 1.0, y: 0.0, z: 0.0),
          up: RenderScenePoint(x: 0.0, y: 0.0, z: 1.0),
        ),
      ],
    );

    final cameras = RevitViewsHydration.hydrateCameras(scene);
    expect(cameras, hasLength(1));
    final tab = cameras.first;
    expect(tab.isCameraView, isTrue);
    expect(tab.label, 'Lobby Camera');
    expect(tab.orbitProjectionStyle, RenderSceneOrbitProjectionStyle.perspective);

    final state = tab.cameraState!;
    expect(state.eyePosition.x, closeTo(0.0, 1e-4));
    expect(state.eyePosition.y, closeTo(0.0, 1e-4));
    expect(state.eyePosition.z, closeTo(5.0, 1e-4));
  });

  test('hydrateSheets converts Revit bottom-left Y to paper top-down Y and resolves views', () {
    final scene = _makeTestScene(
      levels: const <RenderSceneLevel>[
        RenderSceneLevel(
          levelId: 1,
          name: 'L1 - Ground',
          elevationMeters: 0.0,
          defaultWallHeightMeters: 3.5,
        ),
      ],
      sections: const <RenderSceneSection>[
        RenderSceneSection(
          name: 'Section 1',
          start: RenderScenePoint(x: 0, y: 5, z: 0),
          end: RenderScenePoint(x: 10, y: 5, z: 0),
        ),
      ],
      importedSheets: const <RenderSceneImportedSheet>[
        RenderSceneImportedSheet(
          id: 'sheet-revit-101',
          number: 'A101',
          name: 'Ground Plan & 3D',
          widthMm: 841.0,
          heightMm: 594.0,
          viewports: <RenderSceneImportedSheetViewport>[
            RenderSceneImportedSheetViewport(
              viewId: '10',
              viewName: 'L1 - Ground',
              viewType: 'FloorPlan',
              centerXMm: 210.25,
              centerYMm: 445.5, // top quarter in Revit (near 594mm)
              widthMm: 350.0,
              heightMm: 220.0,
              scaleDenominator: 100,
            ),
            RenderSceneImportedSheetViewport(
              viewId: '11',
              viewName: 'Door Schedule',
              viewType: 'Schedule',
              centerXMm: 620.0,
              centerYMm: 150.0,
              widthMm: 300.0,
              heightMm: 180.0,
              scaleDenominator: 1,
            ),
          ],
        ),
      ],
    );

    final sheets = RevitViewsHydration.hydrateSheets(scene, projectName: 'Snowdon');
    expect(sheets, hasLength(1));
    final sheet = sheets.first;
    expect(sheet.number, 'A101');
    expect(sheet.title, 'Ground Plan & 3D');
    expect(sheet.paperSize, SheetPaperSize.a1);
    expect(sheet.orientation, SheetOrientation.landscape);
    expect(sheet.placements, hasLength(2));

    final planVp = sheet.placements[0];
    expect(planVp.view.kind, SheetViewKind.floorPlan);
    expect(planVp.view.levelId, 1);
    expect(planVp.top, lessThan(0.25));

    final schedVp = sheet.placements[1];
    expect(schedVp.view.kind, SheetViewKind.schedule);
    expect(schedVp.view.scheduleKind, ProjectScheduleKind.doors);
  });
}
