import 'dart:math' as math;

import '../../../core/application/render_scene/render_scene_models.dart';
import '../../documentation/application/document_models.dart';
import '../../schedules/domain/project_schedule_kind.dart';
import '../../viewer/application/workspace/opened_view_tab.dart';
import '../../viewer/application/workspace/view_workspace_store.dart';
import '../../viewer/domain/view/view_configuration.dart';
import '../../viewer/presentation/viewport/render_scene_viewport_planar.dart';
import '../../viewer/presentation/viewport/render_scene_viewport_types.dart';
import '../presentation/browser/project_browser_views.dart';

/// Utilities that promote Revit-exported `view_3d` cameras and `sheet` layouts
/// into native workspace views (`Kameralar`) and editable `ProjectSheet`s.
abstract final class RevitViewsHydration {
  static List<OpenedViewTab> hydrateCameras(RenderScene scene) {
    if (scene.importedCameras.isEmpty) return const <OpenedViewTab>[];
    final boundsCenter = scene.bounds.isFinite
        ? scene.bounds.center
        : RenderScenePoint.zero();
    final tabs = <OpenedViewTab>[];
    for (final cam in scene.importedCameras) {
      final fx = cam.forward.x;
      final fy = cam.forward.y;
      final fz = cam.forward.z;
      final fLen = math.sqrt(fx * fx + fy * fy + fz * fz);
      final nfx = fLen > 1e-6 ? fx / fLen : 0.7071;
      final nfy = fLen > 1e-6 ? fy / fLen : 0.7071;
      final nfz = fLen > 1e-6 ? fz / fLen : -0.35;

      final dx = boundsCenter.x - cam.eye.x;
      final dy = boundsCenter.y - cam.eye.y;
      final dz = boundsCenter.z - cam.eye.z;
      final dist = math.sqrt(dx * dx + dy * dy + dz * dz).clamp(4.0, 120.0);

      final center = RenderScenePoint(
        x: cam.eye.x + nfx * dist,
        y: cam.eye.y + nfy * dist,
        z: cam.eye.z + nfz * dist,
      );
      final pitchRadians = math.asin((-nfz).clamp(-0.98, 0.98));
      final yawRadians = math.atan2(nfy, -nfx);

      tabs.add(
        OpenedViewTab(
          id: cam.id,
          label: cam.name,
          kind: OpenedViewKind.threeD,
          projectionMode: RenderSceneProjectionMode.isometric,
          orbitProjectionStyle: cam.isPerspective
              ? RenderSceneOrbitProjectionStyle.perspective
              : RenderSceneOrbitProjectionStyle.orthographic,
          displayStyle: RenderSceneDisplayStyle.shaded,
          cameraState: RenderSceneCameraState(
            center: center,
            distance: dist,
            yawRadians: yawRadians,
            pitchRadians: pitchRadians,
            zoomScale: 1.0,
            fovDegrees: cam.isPerspective ? 48.0 : 35.0,
          ),
        ),
      );
    }
    return tabs;
  }

  static List<ProjectSheet> hydrateSheets(
    RenderScene scene, {
    required String projectName,
  }) {
    if (scene.importedSheets.isEmpty) return const <ProjectSheet>[];
    final browserSections = projectBrowserSections(scene);
    final sheets = <ProjectSheet>[];
    for (final rawSheet in scene.importedSheets) {
      final isLandscape = rawSheet.widthMm >= rawSheet.heightMm;
      final orientation =
          isLandscape ? SheetOrientation.landscape : SheetOrientation.portrait;
      final paperSize = _nearestPaperSize(rawSheet.widthMm, rawSheet.heightMm);
      final sheetW = rawSheet.widthMm > 10.0
          ? rawSheet.widthMm
          : (isLandscape ? paperSize.longerMm : paperSize.shorterMm);
      final sheetH = rawSheet.heightMm > 10.0
          ? rawSheet.heightMm
          : (isLandscape ? paperSize.shorterMm : paperSize.longerMm);

      final placements = <SheetViewportPlacement>[];
      var viewNumber = 1;
      for (final vp in rawSheet.viewports) {
        final reference = _resolveSheetViewReference(
          vp,
          scene: scene,
          browserSections: browserSections,
        );
        final normW = (vp.widthMm / sheetW).clamp(0.12, 0.83);
        final normH = (vp.heightMm / sheetH).clamp(0.12, 0.94);
        final rawLeft = (vp.centerXMm - vp.widthMm * 0.5) / sheetW;
        // Revit sheet coordinates have +Y upward from bottom-left; Flutter paper
        // layout has +Y downward from top-left.
        final rawTop = 1.0 - ((vp.centerYMm + vp.heightMm * 0.5) / sheetH);
        final left = rawLeft.clamp(0.015, math.max(0.015, 0.85 - normW)).toDouble();
        final top = rawTop.clamp(0.015, math.max(0.015, 0.985 - normH)).toDouble();

        final scaleLabel = switch (reference.kind) {
          SheetViewKind.threeD => 'NTS',
          SheetViewKind.schedule => 'Jadval',
          _ => '1:${vp.scaleDenominator}',
        };
        final parsedDetailNum =
            int.tryParse(vp.detailNumber?.trim() ?? '');
        placements.add(
          SheetViewportPlacement(
            id: '${rawSheet.id}-vp-$viewNumber',
            view: reference,
            left: left,
            top: top,
            width: normW,
            height: normH,
            scale: scaleLabel,
            viewNumber: parsedDetailNum ?? viewNumber,
          ),
        );
        viewNumber++;
      }

      final resolvedPlacements = _resolveSheetOverlaps(placements);

      sheets.add(
        ProjectSheet(
          id: rawSheet.id,
          number: rawSheet.number,
          title: rawSheet.name,
          paperSize: paperSize,
          orientation: orientation,
          projectName: projectName,
          designer: rawSheet.drawnBy.isNotEmpty ? rawSheet.drawnBy : 'Architect',
          checker:
              rawSheet.checkedBy.isNotEmpty ? rawSheet.checkedBy : 'Lead Engineer',
          date: rawSheet.issueDate,
          customWidthMm: rawSheet.widthMm > 10.0 ? rawSheet.widthMm : null,
          customHeightMm: rawSheet.heightMm > 10.0 ? rawSheet.heightMm : null,
          placements: resolvedPlacements,
        ),
      );
    }
    return sheets;
  }

  static List<SheetViewportPlacement> _resolveSheetOverlaps(
    List<SheetViewportPlacement> placements,
  ) {
    if (placements.length <= 1) return placements;
    var hasOverlap = false;
    for (var i = 0; i < placements.length && !hasOverlap; i++) {
      final a = placements[i];
      for (var j = i + 1; j < placements.length; j++) {
        final b = placements[j];
        final ix = math.max(
          0.0,
          math.min(a.left + a.width, b.left + b.width) - math.max(a.left, b.left),
        );
        final iy = math.max(
          0.0,
          math.min(a.top + a.height, b.top + b.height) - math.max(a.top, b.top),
        );
        final interArea = ix * iy;
        final minArea = math.min(a.width * a.height, b.width * b.height);
        if (minArea > 0 && interArea > minArea * 0.08) {
          hasOverlap = true;
          break;
        }
      }
    }
    if (!hasOverlap) return placements;

    // Revit's Viewport.GetBoxOutline() includes annotation/grid tails extending
    // beyond the crop region, causing adjacent viewports to overlap on sheets.
    // Re-pack into a clean non-overlapping grid preserving top-to-bottom,
    // left-to-right reading order inside the printable sheet area.
    final ordered = List<SheetViewportPlacement>.from(placements)
      ..sort((a, b) {
        final rowDiff = (a.top - b.top).abs();
        if (rowDiff > 0.14) return a.top.compareTo(b.top);
        return a.left.compareTo(b.left);
      });

    const marginX = 0.02;
    const marginTop = 0.025;
    // Reserve the right ~14% of the sheet for the Revit-style vertical title block.
    const printableW = 0.83;
    const printableH = 0.95;
    const gap = 0.015;

    final count = ordered.length;
    final cols = count <= 3 ? count : math.min(3, math.sqrt(count).ceil());
    final rows = (count / cols).ceil();
    final cellW = (printableW - gap * (cols - 1)) / cols;
    final cellH = (printableH - gap * (rows - 1)) / rows;

    return <SheetViewportPlacement>[
      for (var i = 0; i < count; i++)
        ordered[i].copyWith(
          left: marginX + (i % cols) * (cellW + gap),
          top: marginTop + (i ~/ cols) * (cellH + gap),
          width: cellW,
          height: cellH,
        ),
    ];
  }

  static SheetPaperSize _nearestPaperSize(double widthMm, double heightMm) {
    final longSide = math.max(widthMm, heightMm);
    var best = SheetPaperSize.a3;
    var bestDiff = double.infinity;
    for (final candidate in SheetPaperSize.values) {
      final diff = (candidate.longerMm - longSide).abs();
      if (diff < bestDiff) {
        bestDiff = diff;
        best = candidate;
      }
    }
    return best;
  }

  static SheetViewReference _resolveSheetViewReference(
    RenderSceneImportedSheetViewport vp, {
    required RenderScene scene,
    required List<RenderSceneSection> browserSections,
  }) {
    final typeLower = vp.viewType.trim().toLowerCase();
    final nameLower = vp.viewName.trim().toLowerCase();

    if (typeLower.contains('threed') || typeLower == '3d') {
      RenderSceneImportedCamera? matchedCam;
      for (final cam in scene.importedCameras) {
        if ((cam.revitId.isNotEmpty && cam.revitId == vp.viewId) ||
            cam.name.trim().toLowerCase() == nameLower) {
          matchedCam = cam;
          break;
        }
      }
      return SheetViewReference(
        id: matchedCam?.id ?? ViewWorkspaceStore.threeDViewId,
        label: vp.viewName,
        kind: SheetViewKind.threeD,
        projectionMode: RenderSceneProjectionMode.isometric,
        orbitProjectionStyle: matchedCam?.isPerspective == true
            ? RenderSceneOrbitProjectionStyle.perspective
            : RenderSceneOrbitProjectionStyle.orthographic,
        camera: matchedCam,
        scaleDenominator: vp.scaleDenominator,
      );
    }

    if (typeLower.contains('schedule')) {
      final scheduleKind = nameLower.contains('door')
          ? ProjectScheduleKind.doors
          : nameLower.contains('window')
              ? ProjectScheduleKind.windows
              : nameLower.contains('wall')
                  ? ProjectScheduleKind.walls
                  : nameLower.contains('room')
                      ? ProjectScheduleKind.rooms
                      : ProjectScheduleKind.quantities;
      return SheetViewReference(
        id: 'schedule-${scheduleKind.name}-${vp.viewId}',
        label: vp.viewName,
        kind: SheetViewKind.schedule,
        scheduleKind: scheduleKind,
        scaleDenominator: vp.scaleDenominator,
      );
    }

    if (typeLower.contains('section') || typeLower.contains('detail')) {
      RenderSceneSection? matchedSection;
      for (final sec in browserSections) {
        final secLower = sec.name.trim().toLowerCase();
        if (secLower == nameLower ||
            secLower.contains(nameLower) ||
            nameLower.contains(secLower)) {
          matchedSection = sec;
          break;
        }
      }
      matchedSection ??=
          browserSections.isNotEmpty ? browserSections.first : null;
      if (matchedSection != null) {
        return SheetViewReference(
          id: 'section-${matchedSection.name}-${vp.viewId}',
          label: vp.viewName,
          kind: SheetViewKind.section,
          projectionMode: projectionModeForSection(matchedSection),
          section: matchedSection,
          scaleDenominator: vp.scaleDenominator,
        );
      }
    }

    if (typeLower.contains('elevation') || typeLower.contains('section')) {
      final mode = nameLower.contains('south')
          ? RenderSceneProjectionMode.southElevation
          : nameLower.contains('east')
              ? RenderSceneProjectionMode.eastElevation
              : nameLower.contains('west')
                  ? RenderSceneProjectionMode.westElevation
                  : RenderSceneProjectionMode.northElevation;
      return SheetViewReference(
        id: 'elevation-${mode.name}-${vp.viewId}',
        label: vp.viewName,
        kind: SheetViewKind.elevation,
        projectionMode: mode,
        scaleDenominator: vp.scaleDenominator,
      );
    }

    // FloorPlan, CeilingPlan, EngineeringPlan, AreaPlan, etc.
    RenderSceneImportedFloorPlan? matchedPlan;
    for (final fp in scene.importedFloorPlans) {
      if ((fp.revitId.isNotEmpty && fp.revitId == vp.viewId) ||
          fp.name.trim().toLowerCase() == nameLower) {
        matchedPlan = fp;
        break;
      }
    }
    RenderSceneLevel? matchedLevel =
        matchedPlan?.levelId != null ? scene.levelById(matchedPlan!.levelId) : null;
    if (matchedLevel == null) {
      for (final lvl in scene.levels) {
        final lvlLower = lvl.name.trim().toLowerCase();
        if (lvlLower.isNotEmpty &&
            (lvlLower == nameLower ||
                nameLower.contains(lvlLower) ||
                lvlLower.contains(nameLower))) {
          matchedLevel = lvl;
          break;
        }
      }
    }
    matchedLevel ??= scene.levels.isNotEmpty ? scene.levels.first : null;
    if (matchedLevel != null) {
      return SheetViewReference(
        id: '${ViewWorkspaceStore.floorPlanId(matchedLevel.levelId)}-${vp.viewId}',
        label: vp.viewName,
        kind: SheetViewKind.floorPlan,
        projectionMode: RenderSceneProjectionMode.topDown,
        levelId: matchedLevel.levelId,
        cropBounds: matchedPlan?.cropBounds,
        scaleDenominator: vp.scaleDenominator,
      );
    }

    return SheetViewReference(
      id: '${ViewWorkspaceStore.threeDViewId}-${vp.viewId}',
      label: vp.viewName,
      kind: SheetViewKind.threeD,
      projectionMode: RenderSceneProjectionMode.isometric,
      scaleDenominator: vp.scaleDenominator,
    );
  }
}
