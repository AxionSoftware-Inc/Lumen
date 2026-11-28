import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/core/application/render_scene/render_scene_models.dart';
import 'package:viewer_flutter/src/features/authoring/application/geometry/datum_guide_editor.dart';

void main() {
  RenderScene buildScene() {
    return RenderScene(
      sceneVersion: 1,
      units: 'meters',
      coordinateSystem: 'z_up',
      objectCount: 0,
      vertexCount: 0,
      indexCount: 0,
      bounds: const RenderSceneBounds(
        min: RenderScenePoint(x: 0, y: 0, z: 0),
        max: RenderScenePoint(x: 10, y: 8, z: 6),
      ),
      objects: const <RenderSceneObject>[],
      levels: const <RenderSceneLevel>[
        RenderSceneLevel(
          levelId: 1,
          name: 'Level 1',
          elevationMeters: 0.0,
          defaultWallHeightMeters: 3.0,
        ),
      ],
      materials: const <RenderSceneMaterial>[],
      grids: const <RenderSceneGridAxis>[
        RenderSceneGridAxis(
          id: 'g1',
          tag: 'A',
          start: RenderScenePoint(x: 0, y: 2, z: 0),
          end: RenderScenePoint(x: 10, y: 2, z: 0),
        ),
      ],
      sections: const <RenderSceneSection>[
        RenderSceneSection(
          name: 'Section 1',
          start: RenderScenePoint(x: 5, y: -1, z: 0),
          end: RenderScenePoint(x: 5, y: 9, z: 0),
        ),
      ],
      source: 'test',
      diagnostics: const RenderSceneDiagnostics(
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
  }

  test('DatumGuideEditor extends and persists Grid, Section, and Level', () {
    final scene = buildScene();

    // 1. Plan guides: Grid & Section
    final planGuides = DatumGuideEditor.guidesForScene(
      scene,
      isPlan: true,
      isElevation: false,
    );
    expect(planGuides.length, 2);

    // Pick Section end handle and extend it along Y from 9 to 13 (even with slight X drift)
    final sectionHit = DatumGuideEditor.pickDatumGuide(
      guides: planGuides,
      point: const RenderScenePoint(x: 5.1, y: 8.9, z: 0),
    );
    expect(sectionHit, isNotNull);
    expect(sectionHit!.guide.kind, DatumGuideKind.section);
    expect(sectionHit.handle, DatumGuideHandle.end);

    final (secStart, secEnd) = DatumGuideEditor.computeUpdatedEndpoints(
      guide: sectionHit.guide,
      handle: sectionHit.handle,
      anchor: const RenderScenePoint(x: 5, y: 9, z: 0),
      current: const RenderScenePoint(x: 6.5, y: 13, z: 0),
    );
    // Remains straight along X=5
    expect(secStart, const RenderScenePoint(x: 5, y: -1, z: 0));
    expect(secEnd.x, closeTo(5.0, 1e-6));
    expect(secEnd.y, closeTo(13.0, 1e-6));

    final updatedSectionScene = DatumGuideEditor.applyDatumGuideUpdate(
      scene: scene,
      guide: sectionHit.guide,
      start: secStart,
      end: secEnd,
    );
    expect(updatedSectionScene.sections.single.end.y, closeTo(13.0, 1e-6));

    // Pick Grid start handle and shorten from x=0 to x=2
    final gridHit = DatumGuideEditor.pickDatumGuide(
      guides: planGuides,
      point: const RenderScenePoint(x: 0.1, y: 2.0, z: 0),
    );
    expect(gridHit, isNotNull);
    expect(gridHit!.guide.kind, DatumGuideKind.grid);
    expect(gridHit.handle, DatumGuideHandle.start);

    final (gridStart, gridEnd) = DatumGuideEditor.computeUpdatedEndpoints(
      guide: gridHit.guide,
      handle: gridHit.handle,
      anchor: const RenderScenePoint(x: 0, y: 2, z: 0),
      current: const RenderScenePoint(x: 2.0, y: 3.5, z: 0),
    );
    expect(gridStart.x, closeTo(2.0, 1e-6));
    expect(gridStart.y, closeTo(2.0, 1e-6));
    expect(gridEnd.x, closeTo(10.0, 1e-6));

    final updatedGridScene = DatumGuideEditor.applyDatumGuideUpdate(
      scene: updatedSectionScene,
      guide: gridHit.guide,
      start: gridStart,
      end: gridEnd,
    );
    expect(updatedGridScene.grids.single.start.x, closeTo(2.0, 1e-6));

    // 2. Elevation guides: Level horizontal extend
    final elevGuides = DatumGuideEditor.guidesForScene(
      updatedGridScene,
      isPlan: false,
      isElevation: true,
    );
    expect(elevGuides.length, 1);
    final levelGuide = elevGuides.single;
    final levelHit = DatumGuideEditor.pickDatumGuide(
      guides: elevGuides,
      point: RenderScenePoint(x: levelGuide.end.x, y: 4.0, z: 0.05),
      isElevation: true,
    );
    expect(levelHit, isNotNull);
    expect(levelHit!.handle, DatumGuideHandle.end);

    final (lvlStart, lvlEnd) = DatumGuideEditor.computeUpdatedEndpoints(
      guide: levelGuide,
      handle: DatumGuideHandle.end,
      anchor: levelGuide.end,
      current: const RenderScenePoint(x: 18.0, y: 4.0, z: 1.5),
    );
    expect(lvlEnd.x, closeTo(18.0, 1e-6));
    expect(lvlEnd.z, closeTo(0.0, 1e-6));

    final updatedLevelScene = DatumGuideEditor.applyDatumGuideUpdate(
      scene: updatedGridScene,
      guide: levelGuide,
      start: lvlStart,
      end: lvlEnd,
    );
    expect(updatedLevelScene.levels.single.extentEnd, closeTo(18.0, 1e-6));
  });
}
