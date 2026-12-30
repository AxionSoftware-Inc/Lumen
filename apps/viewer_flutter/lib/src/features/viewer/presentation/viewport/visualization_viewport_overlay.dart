import 'dart:async';

import 'package:flutter/material.dart';

import '../../application/viewport_session_controller.dart';
import '../../domain/viewer_project_item.dart';
import '../../domain/viewport_models.dart';
import 'visualization_floors_panel.dart';
import 'visualization_interior_lights_section.dart';
import 'visualization_library_panel.dart';
import 'visualization_lighting_panel.dart';
import 'visualization_material_panel.dart';
import 'visualization_move_panel.dart';
import 'visualization_navigation_controls.dart';
import 'visualization_presentation_panel.dart';
import 'visualization_style.dart';

class VisualizationViewportOverlay extends StatelessWidget {
  const VisualizationViewportOverlay({
    super.key,
    required this.active,
    required this.session,
    required this.compact,
    required this.materialShelfKey,
    required this.libraryShelfKey,
    required this.onCloseProject,
  });

  final ViewerProjectItem active;
  final ViewportSessionController session;
  final bool compact;
  final GlobalKey materialShelfKey;
  final GlobalKey libraryShelfKey;
  final VoidCallback onCloseProject;

  @override
  Widget build(BuildContext context) {
    final tools = <Widget>[
      for (final (inspector, label, icon) in const [
        (ViewportInspector.lighting, 'Yoritish', Icons.wb_sunny_outlined),
        (ViewportInspector.environment, 'Muhit', Icons.landscape_outlined),
        (ViewportInspector.materials, 'Materiallar', Icons.palette_outlined),
        (ViewportInspector.library, 'Kutubxona', Icons.weekend_outlined),
        (ViewportInspector.floors, 'Qavatlar', Icons.stairs_outlined),
        (ViewportInspector.move, 'Ko‘chirish', Icons.transform_rounded),
      ])
        ViewportTool(
          label: label,
          icon: icon,
          compact: compact,
          iconOnly: true,
          selected: session.inspector == inspector,
          onPressed: session.exportingVideo
              ? null
              : () => session.toggleInspector(inspector),
        ),
    ];

    final inspector = switch (session.inspector) {
      ViewportInspector.lighting ||
      ViewportInspector.environment =>
        VisualizationLightingPanel(
          values: session.lighting,
          exterior: active.isExterior,
          environmentOnly: session.inspector == ViewportInspector.environment,
          onPreview: session.previewLighting,
          onCommit: session.commitLighting,
          onGround: session.applyGround,
          onBackgroundCity: session.applyBackgroundCity,
          onCityConfig: session.applyCityConfig,
          onClayRender: (enabled) => unawaited(session.setClayRender(enabled)),
          onInteriorBackdrop: session.applyInteriorBackdrop,
          onWind: session.applyWind,
          onGrass: session.applyGrass,
          onTreeDensity: session.applyTreeDensity,
          onTreeHeight: session.applyTreeHeight,
          onTreeFamily: session.applyTreeFamily,
          onLandscapeZoneMode: ({
            required String mode,
            required double width,
            required double grassDensity,
            required double treeDensity,
          }) =>
              session.setLandscapeZoneMode(
            mode: mode,
            width: width,
            grassDensity: grassDensity,
            treeDensity: treeDensity,
          ),
          onClearLandscapeZone: session.clearLandscapeZone,
          interiorLights: session.interiorLights,
          lightBrowseMode: session.lightBrowseMode,
          onSetInteriorLightsMode: (m) =>
              unawaited(session.setInteriorLightsMode(m)),
          onToggleLightPlaceCategory: (c) =>
              unawaited(session.toggleInteriorLightPlaceCategory(c)),
          onSetLightBrowseMode: (v) => unawaited(session.setLightBrowseMode(v)),
          onAddLightAtCamera: (c) =>
              unawaited(session.addInteriorLightAtCamera(c)),
          onSelectInteriorLight: (id) =>
              unawaited(session.selectInteriorLight(id)),
          onUpdateInteriorLight: ({
            required String id,
            bool? enabled,
            bool? castShadows,
            double? intensity,
            int? kelvin,
            double? outerConeDeg,
            double? py,
          }) =>
              unawaited(session.updateInteriorLight(
            id: id,
            enabled: enabled,
            castShadows: castShadows,
            intensity: intensity,
            kelvin: kelvin,
            outerConeDeg: outerConeDeg,
            py: py,
          )),
          onUpdateInteriorLightCategory: ({
            required String category,
            bool? enabled,
            double? intensity,
            int? kelvin,
          }) =>
              unawaited(session.updateInteriorLightCategory(
            category: category,
            enabled: enabled,
            intensity: intensity,
            kelvin: kelvin,
          )),
          onDuplicateInteriorLight: (id) =>
              unawaited(session.duplicateInteriorLight(id)),
          onDeleteInteriorLight: (id) =>
              unawaited(session.deleteInteriorLight(id)),
          onClearUserLights: () => unawaited(session.clearUserInteriorLights()),
        ),
      ViewportInspector.materials => VisualizationMaterialPanel(
          key: materialShelfKey,
          presets: session.materialPresets
              .map(VisualizationMaterialPreset.fromDomain)
              .toList(growable: false),
          selection: session.materialSelection == null
              ? null
              : VisualizationMaterialSelection.fromDomain(
                  session.materialSelection!,
                ),
          applying: session.applyingMaterial,
          onApply: session.applyMaterial,
          onCreate: session.createCustomMaterial,
          onFinish: session.adjustMaterialFinish,
          onDragActivity: session.setMaterialDrag,
          error: session.materialError,
        ),
      ViewportInspector.library => VisualizationLibraryPanel(
          key: libraryShelfKey,
          state: session.libraryState,
          placeAssetId: session.libraryPlaceAssetId,
          multiStamp: session.libraryMultiStamp,
          moveSelected: session.libraryMoveSelected,
          onSelectPlaceAsset: session.selectLibraryPlaceAsset,
          onMultiStampChanged: session.setLibraryMultiStamp,
          onMoveSelectedChanged: session.setLibraryMoveSelected,
          onQuickDropAtCamera: (id) =>
              unawaited(session.quickDropLibraryAtCamera(id)),
          onBulkTest: (id, count) =>
              unawaited(session.runLibraryBulkTest(id, count)),
          onUniqueStressTest: (count) =>
              unawaited(session.runLibraryUniqueStressTest(count)),
          onPlaceShowcase: () => unawaited(session.placeLibraryShowcase()),
          onDragActivity: session.setLibraryDrag,
          onImportAsset: () => unawaited(session.importLibraryAsset()),
          onDeleteUserAsset: (id) =>
              unawaited(session.deleteUserLibraryAsset(id)),
          onUpdateSelectedTransform: ({y, rotY, scale, persist = false}) =>
              unawaited(session.updateSelectedLibraryTransform(
            y: y,
            rotY: rotY,
            scale: scale,
            persist: persist,
          )),
          onDuplicateSelected: () =>
              unawaited(session.duplicateSelectedLibraryAsset()),
          onDeleteSelected: () =>
              unawaited(session.deleteSelectedLibraryAsset()),
          onClearSelection: () => unawaited(session.clearLibrarySelection()),
          onClearAll: () => unawaited(session.clearAllLibraryAssets()),
        ),
      ViewportInspector.floors => VisualizationFloorsPanel(
          floors: session.floors,
          onSelectFloor: (idx) => unawaited(session.selectFloor(idx)),
          onExplodeChanged: session.onFloorExplodeChanged,
          onExplodeChangeEnd: (v) => unawaited(session.setFloorExplode(v)),
          onEnterFloor: () => unawaited(session.enterSelectedFloor()),
        ),
      ViewportInspector.move => VisualizationMovePanel(
          transform: session.modelTransform,
          moveDragMode: session.moveDragMode,
          onToggleDragMode: (enabled) =>
              unawaited(session.setMoveDragMode(enabled)),
          onUpdateTransform: session.updateModelTransformLocal,
          onSnapToGround: () => unawaited(session.snapModelToGround()),
          onReset: () => unawaited(session.resetModelTransform()),
        ),
      ViewportInspector.presentation => VisualizationPresentationPanel(
          resolution: session.exportResolution,
          durationSeconds: session.exportDuration,
          exporting: session.exportingVideo,
          cooling: session.exportCooling,
          exportProgress: session.exportProgress,
          presentationMode: session.presentationMode,
          onResolutionChanged: session.setExportResolution,
          onDurationChanged: session.setExportDuration,
          onCapturePhoto: () => unawaited(session.capturePhoto()),
          onExportVideo: () => unawaited(session.exportVideo()),
          onCancelExport: () => unawaited(session.cancelExport()),
          onTogglePresentation: () => unawaited(session.togglePresentation()),
        ),
      null => null,
    };

    return Stack(
      children: [
        Align(
          alignment: Alignment.topLeft,
          child: ViewportDock(tools: [
            ViewportTool(
              label: 'Loyihalar',
              icon: Icons.arrow_back_rounded,
              compact: true,
              onPressed: onCloseProject,
            ),
          ]),
        ),
        if (!session.presentationMode)
          Align(
            alignment: Alignment.topRight,
            child: ViewportDock(tools: tools),
          ),
        if (!session.presentationMode && inspector != null)
          Positioned(
            key: const ValueKey('inspector_slot'),
            top: 52,
            bottom: 64,
            right: 0,
            left: 0,
            child: Align(
              alignment: Alignment.topRight,
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 220),
                switchInCurve: Curves.easeOutExpo,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: (child, anim) => FadeTransition(
                  opacity: anim,
                  child: SlideTransition(
                    position: Tween<Offset>(
                      begin: const Offset(0, -0.05),
                      end: Offset.zero,
                    ).animate(anim),
                    child: ScaleTransition(
                      scale: Tween<double>(begin: 0.97, end: 1.0).animate(anim),
                      alignment: Alignment.topRight,
                      child: child,
                    ),
                  ),
                ),
                child: KeyedSubtree(
                  key: ValueKey(session.inspector),
                  child: inspector is VisualizationLightingPanel ||
                          inspector is VisualizationMaterialPanel ||
                          inspector is VisualizationLibraryPanel
                      ? inspector
                      : SingleChildScrollView(child: inspector),
                ),
              ),
            ),
          ),
        if (!session.presentationMode)
          Align(
            alignment: Alignment.bottomRight,
            child: Padding(
              padding: const EdgeInsets.only(right: 14, bottom: 14),
              child: session.viewId == null
                  ? const SizedBox.shrink()
                  : VisualizationNavigationControls(
                      key: ValueKey<int>(session.viewId!),
                      viewId: session.viewId!,
                      tools: [
                        _ViewportRenderMenu(
                          claySelected: session.lighting.clayRender,
                          presentationSelected: session.inspector ==
                              ViewportInspector.presentation,
                          enabled: !session.exportingVideo,
                          onClayChanged: (enabled) =>
                              unawaited(session.setClayRender(enabled)),
                          onPresentationPressed: () => session.toggleInspector(
                            ViewportInspector.presentation,
                          ),
                        ),
                      ],
                      compact: compact,
                      inspectorOpen: inspector != null,
                      enabled: !session.exportingVideo,
                      onViewsOpened: session.onViewsOpened,
                      onWalkChanged: session.onWalkChanged,
                      onModelTransformChanged: session.applyModelTransformMap,
                      onExportProgress: session.onExportProgress,
                      onExportCooling: session.onExportCooling,
                      onPresentationChanged: session.onPresentationChanged,
                    ),
            ),
          )
        else
          Align(
            alignment: Alignment.bottomCenter,
            child: ViewportDock(tools: [
              ViewportTool(
                label: 'Prezentatsiyani to‘xtatish',
                icon: Icons.stop_rounded,
                onPressed: () => unawaited(session.togglePresentation()),
              ),
            ]),
          ),
        if (!session.presentationMode &&
            !active.isExterior &&
            session.interiorLights.placingCategory != null)
          Positioned(
            key: const ValueKey('light_place_banner'),
            bottom: 66,
            left: 0,
            right: 0,
            child: Center(
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                decoration: BoxDecoration(
                  color: ViewportStyle.panel,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: ViewportStyle.accentGlow),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.lightbulb_outline,
                      size: 16,
                      color: ViewportStyle.sun,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'Joylash: ${interiorLightCategoryLabel(session.interiorLights.placingCategory!)} · Sirtga bosing',
                      style: ViewportStyle.label,
                    ),
                    const SizedBox(width: 10),
                    GestureDetector(
                      onTap: () => unawaited(
                          session.setInteriorLightPlaceCategory(null)),
                      child: const Icon(
                        Icons.close_rounded,
                        size: 16,
                        color: ViewportStyle.muted,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

enum _ViewportRenderAction { clay, presentation }

/// One icon for the lower-right render controls. The two actions stay grouped
/// in a small menu so the viewport itself remains free of text-heavy buttons.
class _ViewportRenderMenu extends StatelessWidget {
  const _ViewportRenderMenu({
    required this.claySelected,
    required this.presentationSelected,
    required this.enabled,
    required this.onClayChanged,
    required this.onPresentationPressed,
  });

  final bool claySelected;
  final bool presentationSelected;
  final bool enabled;
  final ValueChanged<bool> onClayChanged;
  final VoidCallback onPresentationPressed;

  @override
  Widget build(BuildContext context) {
    final selected = claySelected || presentationSelected;
    final foreground = selected
        ? ViewportStyle.ink
        : (enabled
            ? ViewportStyle.text
            : ViewportStyle.muted.withValues(alpha: .45));

    return Tooltip(
      message: 'Render rejimlari',
      child: PopupMenuButton<_ViewportRenderAction>(
        enabled: enabled,
        tooltip: 'Render rejimlari',
        padding: EdgeInsets.zero,
        offset: const Offset(0, -8),
        color: const Color(0xF0181F2D),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        onSelected: (action) {
          switch (action) {
            case _ViewportRenderAction.clay:
              onClayChanged(!claySelected);
            case _ViewportRenderAction.presentation:
              onPresentationPressed();
          }
        },
        itemBuilder: (_) => [
          CheckedPopupMenuItem<_ViewportRenderAction>(
            value: _ViewportRenderAction.clay,
            checked: claySelected,
            child: const Text('Clay mode'),
          ),
          CheckedPopupMenuItem<_ViewportRenderAction>(
            value: _ViewportRenderAction.presentation,
            checked: presentationSelected,
            child: const Text('Render / taqdimot'),
          ),
        ],
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 10.5, vertical: 8.5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            color: selected ? const Color(0xF0FFFFFF) : Colors.transparent,
          ),
          child: Icon(
            Icons.auto_awesome_motion_rounded,
            size: 18,
            color: foreground,
          ),
        ),
      ),
    );
  }
}
