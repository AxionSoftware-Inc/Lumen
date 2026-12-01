import 'package:flutter/material.dart';

import '../../../../app/settings/app_settings_model.dart';
import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../core/presentation/design_system/arvela_tokens.dart';
import '../../application/workspace/opened_view_tab.dart';
import '../viewport/render_scene_viewport_types.dart';
import 'workspace_render_camera_actions.dart';

/// Context-sensitive Inspector panel card shown when no BIM element is selected.
///
/// Refactored to Arvela Design System tokens:
/// - Crisp hairline borders and 4px/8px modular grid
/// - Compact camera projection, navigation actions, section box, and render launch
/// - Zero unnecessary marketing copy or visual clutter
class ViewportSettingsInspectorCard extends StatelessWidget {
  const ViewportSettingsInspectorCard({
    super.key,
    required this.orbitProjectionStyle,
    required this.onOrbitProjectionStyleChanged,
    required this.onFitCamera,
    required this.hasSectionBox,
    required this.onSectionBox,
    required this.onOpenRender,
    this.onHumanEyeHeight,
    this.displayStyle = RenderSceneDisplayStyle.solid,
    this.onDisplayStyleChanged,
    this.activeCameraTab,
    this.cameraViews = const <OpenedViewTab>[],
    this.cameraState,
    this.activeLevelElevationMeters = 0.0,
    this.onPlaceCameraOnPlan,
    this.onSaveCurrentCamera,
    this.onSelectCamera,
    this.onRenameCamera,
    this.onUpdateCameraState,
    this.onReturnToStandard3D,
    this.settings,
    this.onUpdateSettings,
  });

  final RenderSceneOrbitProjectionStyle orbitProjectionStyle;
  final ValueChanged<RenderSceneOrbitProjectionStyle> onOrbitProjectionStyleChanged;
  final VoidCallback onFitCamera;
  final bool hasSectionBox;
  final VoidCallback onSectionBox;
  final VoidCallback onOpenRender;
  final VoidCallback? onHumanEyeHeight;
  final RenderSceneDisplayStyle displayStyle;
  final ValueChanged<RenderSceneDisplayStyle>? onDisplayStyleChanged;
  final OpenedViewTab? activeCameraTab;
  final List<OpenedViewTab> cameraViews;
  final RenderSceneCameraState? cameraState;
  final double activeLevelElevationMeters;
  final VoidCallback? onPlaceCameraOnPlan;
  final VoidCallback? onSaveCurrentCamera;
  final ValueChanged<OpenedViewTab>? onSelectCamera;
  final void Function(String id, String newLabel)? onRenameCamera;
  final ValueChanged<RenderSceneCameraState>? onUpdateCameraState;
  final VoidCallback? onReturnToStandard3D;
  final ViewerAppSettings? settings;
  final ValueChanged<ViewerAppSettings>? onUpdateSettings;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final borderColor = isDark ? ArvelaColors.borderDark : ArvelaColors.borderLight;

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
      decoration: BoxDecoration(
        color: isDark ? ArvelaColors.surfaceDarkContainer : ArvelaColors.surfaceLight,
        borderRadius: BorderRadius.circular(ArvelaRadius.sm),
        border: Border.all(color: borderColor),
      ),
      child: Padding(
        padding: const EdgeInsets.all(ArvelaSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            // Header Bar
            Row(
              children: [
                Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    color: isDark ? ArvelaColors.primaryHover : ArvelaColors.primaryContainer,
                    borderRadius: BorderRadius.circular(ArvelaRadius.xs),
                  ),
                  alignment: Alignment.center,
                  child: Icon(
                    Icons.videocam_outlined,
                    size: 15,
                    color: isDark ? ArvelaColors.accentDark : ArvelaColors.primary,
                  ),
                ),
                ArvelaSpacing.hGapSm,
                Text(
                  activeCameraTab != null
                      ? activeCameraTab!.label
                      : 'Kamera & Viewport',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                  ),
                ),
                if (activeCameraTab != null && onRenameCamera != null) ...[
                  const SizedBox(width: 4),
                  InkWell(
                    borderRadius: BorderRadius.circular(4),
                    onTap: () async {
                      final next = await WorkspaceRenderCameraActions
                          .showRenameCameraDialog(
                        context: context,
                        initialLabel: activeCameraTab!.label,
                      );
                      if (next != null) {
                        onRenameCamera!(activeCameraTab!.id, next);
                      }
                    },
                    child: const Padding(
                      padding: EdgeInsets.all(2),
                      child: Icon(Icons.edit_outlined, size: 14),
                    ),
                  ),
                ],
                const Spacer(),
                if (activeCameraTab != null && onReturnToStandard3D != null)
                  IconButton(
                    icon: const Icon(Icons.close, size: 15),
                    tooltip: 'Oddiy 3D ga qaytish',
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
                    onPressed: onReturnToStandard3D,
                  )
                else
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: (isDark ? ArvelaColors.slate800 : ArvelaColors.slate100),
                      borderRadius: BorderRadius.circular(ArvelaRadius.xs),
                    ),
                    child: Text(
                      orbitProjectionStyle == RenderSceneOrbitProjectionStyle.perspective
                          ? '3D Perspektiv'
                          : '3D Ortografik',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        color: isDark ? ArvelaColors.slate300 : ArvelaColors.slate600,
                      ),
                    ),
                  ),
              ],
            ),
            ArvelaSpacing.vGapMd,

            // 1. Camera Projection Selector
            Text(
              'PROYEKSIYA',
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.5,
                color: isDark ? ArvelaColors.slate400 : ArvelaColors.slate500,
              ),
            ),
            ArvelaSpacing.vGapXs,
            SizedBox(
              height: 32,
              child: SegmentedButton<RenderSceneOrbitProjectionStyle>(
                style: SegmentedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  textStyle: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w500),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(ArvelaRadius.xs),
                  ),
                ),
                segments: const [
                  ButtonSegment(
                    value: RenderSceneOrbitProjectionStyle.perspective,
                    label: Text('Perspektiv'),
                    icon: Icon(Icons.camera_alt_outlined, size: 14),
                  ),
                  ButtonSegment(
                    value: RenderSceneOrbitProjectionStyle.orthographic,
                    label: Text('Ortografik'),
                    icon: Icon(Icons.view_in_ar_outlined, size: 14),
                  ),
                ],
                selected: {orbitProjectionStyle},
                onSelectionChanged: (set) {
                  if (set.isNotEmpty) {
                    onOrbitProjectionStyleChanged(set.first);
                  }
                },
              ),
            ),
            ArvelaSpacing.vGapSm,

            // 2. Navigation Actions: Fit Camera & Eye-Level Height
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 32,
                    child: OutlinedButton.icon(
                      onPressed: onFitCamera,
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        side: BorderSide(color: borderColor),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(ArvelaRadius.xs),
                        ),
                      ),
                      icon: const Icon(Icons.center_focus_strong_outlined, size: 15),
                      label: const Text('Markazlash', style: TextStyle(fontSize: 11.5)),
                    ),
                  ),
                ),
                if (onHumanEyeHeight != null) ...[
                  ArvelaSpacing.hGapSm,
                  Expanded(
                    child: SizedBox(
                      height: 32,
                      child: OutlinedButton.icon(
                        onPressed: onHumanEyeHeight,
                        style: OutlinedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          side: BorderSide(color: borderColor),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(ArvelaRadius.xs),
                          ),
                        ),
                        icon: const Icon(Icons.person_pin_circle_outlined, size: 15),
                        label: const Text('Ko‘z (1.65m)', style: TextStyle(fontSize: 11.5)),
                      ),
                    ),
                  ),
                ],
              ],
            ),
            ArvelaSpacing.vGapMd,

            // 2b. Revit Camera Tools (Place on Plan / Save Current View)
            if (onPlaceCameraOnPlan != null || onSaveCurrentCamera != null) ...[
              Row(
                children: [
                  if (onPlaceCameraOnPlan != null)
                    Expanded(
                      child: SizedBox(
                        height: 32,
                        child: FilledButton.tonalIcon(
                          onPressed: onPlaceCameraOnPlan,
                          style: FilledButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(ArvelaRadius.xs),
                            ),
                          ),
                          icon: const Icon(Icons.add_location_alt_outlined, size: 15),
                          label: const Text('Planda qo‘yish', style: TextStyle(fontSize: 11.5)),
                        ),
                      ),
                    ),
                  if (onPlaceCameraOnPlan != null && onSaveCurrentCamera != null)
                    ArvelaSpacing.hGapSm,
                  if (onSaveCurrentCamera != null)
                    Expanded(
                      child: SizedBox(
                        height: 32,
                        child: FilledButton.tonalIcon(
                          onPressed: onSaveCurrentCamera,
                          style: FilledButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(ArvelaRadius.xs),
                            ),
                          ),
                          icon: const Icon(Icons.photo_camera_outlined, size: 15),
                          label: const Text('Kamera saqlash', style: TextStyle(fontSize: 11.5)),
                        ),
                      ),
                    ),
                ],
              ),
              ArvelaSpacing.vGapMd,
            ],

            // 2c. Revit Camera Properties (Eye Elevation, Target Elevation, Lens / FOV)
            if (cameraState != null && onUpdateCameraState != null) ...[
              _RevitCameraPropertiesSection(
                camera: cameraState!,
                levelElevationMeters: activeLevelElevationMeters,
                onCameraChanged: onUpdateCameraState!,
                borderColor: borderColor,
                isDark: isDark,
              ),
              ArvelaSpacing.vGapMd,
            ],

            // 2d. Saved Cameras Quick Switcher
            if (cameraViews.isNotEmpty && onSelectCamera != null) ...[
              Text(
                'KAMERALAR (${cameraViews.length})',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.5,
                  color: isDark ? ArvelaColors.slate400 : ArvelaColors.slate500,
                ),
              ),
              ArvelaSpacing.vGapXs,
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final cam in cameraViews)
                    ChoiceChip(
                      label: Text(cam.label, style: const TextStyle(fontSize: 11)),
                      selected: activeCameraTab?.id == cam.id,
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      onSelected: (_) => onSelectCamera!(cam),
                    ),
                ],
              ),
              ArvelaSpacing.vGapMd,
            ],

            // 3. Section Box (3D Kesim)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: hasSectionBox
                    ? (isDark ? ArvelaColors.primaryHover.withValues(alpha: 0.3) : ArvelaColors.primaryContainer.withValues(alpha: 0.4))
                    : (isDark ? ArvelaColors.slate900 : ArvelaColors.slate50),
                borderRadius: BorderRadius.circular(ArvelaRadius.xs),
                border: Border.all(
                  color: hasSectionBox ? ArvelaColors.primary : borderColor,
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.crop_free,
                    size: 16,
                    color: hasSectionBox ? ArvelaColors.primary : (isDark ? ArvelaColors.slate400 : ArvelaColors.slate600),
                  ),
                  ArvelaSpacing.hGapSm,
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Section Box (3D Kesim)',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: hasSectionBox ? ArvelaColors.primary : null,
                          ),
                        ),
                        Text(
                          hasSectionBox ? 'Faol kesim' : 'O‘chirilgan',
                          style: TextStyle(
                            fontSize: 10,
                            color: isDark ? ArvelaColors.slate400 : ArvelaColors.slate500,
                          ),
                        ),
                      ],
                    ),
                  ),
                  SizedBox(
                    height: 28,
                    child: TextButton(
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      onPressed: onSectionBox,
                      child: Text(
                        hasSectionBox ? 'Sozlash' : 'Yoqish',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.bold,
                          color: hasSectionBox ? ArvelaColors.primary : null,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            ArvelaSpacing.vGapMd,

            if (settings != null && onUpdateSettings != null) ...[
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: isDark
                      ? ArvelaColors.slate800.withValues(alpha: 0.45)
                      : ArvelaColors.slate100,
                  borderRadius: BorderRadius.circular(ArvelaRadius.sm),
                  border: Border.all(
                    color: isDark ? ArvelaColors.slate700 : ArvelaColors.slate200,
                    width: 0.5,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Qirqim va Soya',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: isDark ? ArvelaColors.slate200 : ArvelaColors.slate800,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final item in <(String, String, Color)>[
                          ('charcoal', 'Ko‘mir', const Color(0xFF1E2022)),
                          ('black', 'Qora', const Color(0xFF0F1115)),
                          ('slate', 'Kulrang', const Color(0xFF64748B)),
                          ('light', 'Och', const Color(0xFFE2E8F0)),
                          ('terracotta', 'G‘isht', const Color(0xFF8B3A2B)),
                          ('material', 'Material', ArvelaColors.primary),
                        ])
                          InkWell(
                            borderRadius: BorderRadius.circular(6),
                            onTap: () => onUpdateSettings!(
                              settings!.copyWith(sectionCutFillColor: item.$1),
                            ),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(6),
                                color: settings!.sectionCutFillColor == item.$1
                                    ? ArvelaColors.primary.withValues(alpha: 0.16)
                                    : Colors.transparent,
                                border: Border.all(
                                  color: settings!.sectionCutFillColor == item.$1
                                      ? ArvelaColors.primary
                                      : (isDark ? ArvelaColors.slate700 : ArvelaColors.slate300),
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    width: 10,
                                    height: 10,
                                    decoration: BoxDecoration(
                                      color: item.$3,
                                      shape: BoxShape.circle,
                                      border: Border.all(color: Colors.black26, width: 0.5),
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  Text(item.$2, style: const TextStyle(fontSize: 10.5)),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        const Expanded(
                          child: Text('Ramka', style: TextStyle(fontSize: 11)),
                        ),
                        Switch.adaptive(
                          value: settings!.showSectionBoxFrame,
                          onChanged: (v) => onUpdateSettings!(
                            settings!.copyWith(showSectionBoxFrame: v),
                          ),
                        ),
                      ],
                    ),
                    Row(
                      children: [
                        const Expanded(
                          child: Text('Soya', style: TextStyle(fontSize: 11)),
                        ),
                        Switch.adaptive(
                          value: settings!.dynamicShadows,
                          onChanged: (v) => onUpdateSettings!(
                            settings!.copyWith(dynamicShadows: v),
                          ),
                        ),
                      ],
                    ),
                    Row(
                      children: [
                        const Expanded(
                          child: Text('Burchak soyasi (SSAO)', style: TextStyle(fontSize: 11)),
                        ),
                        Switch.adaptive(
                          value: settings!.ambientOcclusion,
                          onChanged: (v) => onUpdateSettings!(
                            settings!.copyWith(ambientOcclusion: v),
                          ),
                        ),
                      ],
                    ),
                    Row(
                      children: [
                        Text(
                          'Quyosh ${settings!.sunAzimuthDegrees.round()}°',
                          style: const TextStyle(fontSize: 11),
                        ),
                        Expanded(
                          child: Slider(
                            value: settings!.sunAzimuthDegrees.clamp(0.0, 360.0),
                            min: 0.0,
                            max: 360.0,
                            divisions: 36,
                            onChanged: (v) => onUpdateSettings!(
                              settings!.copyWith(sunAzimuthDegrees: v),
                            ),
                          ),
                        ),
                      ],
                    ),
                    Row(
                      children: [
                        Text(
                          'Soya ${(settings!.shadowIntensity * 100).round()}%',
                          style: const TextStyle(fontSize: 11),
                        ),
                        Expanded(
                          child: Slider(
                            value: settings!.shadowIntensity.clamp(0.10, 0.90),
                            min: 0.10,
                            max: 0.90,
                            divisions: 16,
                            onChanged: (v) => onUpdateSettings!(
                              settings!.copyWith(shadowIntensity: v),
                            ),
                          ),
                        ),
                      ],
                    ),
                    Row(
                      children: [
                        for (final soft in <(String, String)>[
                          ('sharp', 'Qirrali'),
                          ('balanced', 'O‘rta'),
                          ('soft', 'Yumshoq'),
                        ])
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 2),
                              child: ChoiceChip(
                                label: Text(soft.$2, style: const TextStyle(fontSize: 10.5)),
                                selected: settings!.shadowSoftness == soft.$1,
                                visualDensity: VisualDensity.compact,
                                onSelected: (_) => onUpdateSettings!(
                                  settings!.copyWith(shadowSoftness: soft.$1),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              ArvelaSpacing.vGapMd,
            ],

            // 4. Architectural Render Launch Button
            SizedBox(
              height: 34,
              child: FilledButton.icon(
                onPressed: onOpenRender,
                style: FilledButton.styleFrom(
                  backgroundColor: ArvelaColors.primary,
                  foregroundColor: ArvelaColors.white,
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(ArvelaRadius.xs),
                  ),
                ),
                icon: const Icon(Icons.auto_awesome, size: 15),
                label: const Text(
                  'Render oynasi (Chizma / Gips)',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RevitCameraPropertiesSection extends StatelessWidget {
  const _RevitCameraPropertiesSection({
    required this.camera,
    required this.levelElevationMeters,
    required this.onCameraChanged,
    required this.borderColor,
    required this.isDark,
  });

  final RenderSceneCameraState camera;
  final double levelElevationMeters;
  final ValueChanged<RenderSceneCameraState> onCameraChanged;
  final Color borderColor;
  final bool isDark;

  void _shiftEyeElevation(double delta) {
    final eye = camera.eyePosition;
    final next = RenderSceneCameraState.fromEyeAndTarget(
      eye: RenderScenePoint(x: eye.x, y: eye.y, z: eye.z + delta),
      target: camera.center,
      fovDegrees: camera.fovDegrees,
      zoomScale: camera.zoomScale,
    );
    onCameraChanged(next);
  }

  void _shiftTargetElevation(double delta) {
    final eye = camera.eyePosition;
    final nextTarget = RenderScenePoint(
      x: camera.center.x,
      y: camera.center.y,
      z: camera.center.z + delta,
    );
    final next = RenderSceneCameraState.fromEyeAndTarget(
      eye: eye,
      target: nextTarget,
      fovDegrees: camera.fovDegrees,
      zoomScale: camera.zoomScale,
    );
    onCameraChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    final eyeZ = camera.eyePosition.z - levelElevationMeters;
    final targetZ = camera.center.z - levelElevationMeters;
    final focalMm = camera.focalLengthMm;

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: isDark ? ArvelaColors.slate900 : ArvelaColors.slate50,
        borderRadius: BorderRadius.circular(ArvelaRadius.xs),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                'KAMERA XUSUSIYATLARI',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.5,
                  color: isDark ? ArvelaColors.slate400 : ArvelaColors.slate500,
                ),
              ),
              const Spacer(),
              Text(
                '${focalMm.round()} mm · ${camera.fovDegrees.round()}°',
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                  color: isDark ? ArvelaColors.slate300 : ArvelaColors.slate700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          _ElevationRow(
            label: 'Ko‘z (Eye Z)',
            valueMeters: eyeZ,
            onMinus: () => _shiftEyeElevation(-0.25),
            onPlus: () => _shiftEyeElevation(0.25),
          ),
          const SizedBox(height: 4),
          _ElevationRow(
            label: 'Nishon (Target Z)',
            valueMeters: targetZ,
            onMinus: () => _shiftTargetElevation(-0.25),
            onPlus: () => _shiftTargetElevation(0.25),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 4,
            runSpacing: 4,
            children: [
              for (final preset in const <(String, double)>[
                ('24mm', 53.0),
                ('35mm', 38.0),
                ('45°', 45.0),
                ('50mm', 27.0),
                ('Keng', 68.0),
              ])
                ActionChip(
                  label: Text(preset.$1, style: const TextStyle(fontSize: 10.5)),
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  backgroundColor: (camera.fovDegrees - preset.$2).abs() < 2.0
                      ? ArvelaColors.primaryContainer
                      : null,
                  onPressed: () => onCameraChanged(
                    camera.copyWith(fovDegrees: preset.$2),
                  ),
                ),
            ],
          ),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 2.5,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
            ),
            child: Slider(
              value: camera.fovDegrees.clamp(20.0, 85.0),
              min: 20.0,
              max: 85.0,
              divisions: 13,
              onChanged: (val) => onCameraChanged(
                camera.copyWith(fovDegrees: val),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ElevationRow extends StatelessWidget {
  const _ElevationRow({
    required this.label,
    required this.valueMeters,
    required this.onMinus,
    required this.onPlus,
  });

  final String label;
  final double valueMeters;
  final VoidCallback onMinus;
  final VoidCallback onPlus;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w500),
          ),
        ),
        IconButton(
          icon: const Icon(Icons.remove, size: 15),
          visualDensity: VisualDensity.compact,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
          onPressed: onMinus,
        ),
        SizedBox(
          width: 54,
          child: Text(
            '${valueMeters.toStringAsFixed(2)} m',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
          ),
        ),
        IconButton(
          icon: const Icon(Icons.add, size: 15),
          visualDensity: VisualDensity.compact,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
          onPressed: onPlus,
        ),
      ],
    );
  }
}
