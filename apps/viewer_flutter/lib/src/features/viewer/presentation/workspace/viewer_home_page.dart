import 'package:flutter/material.dart';

import '../../../../app/composition/viewer_app_dependencies.dart';
import '../../../../app/settings/app_settings_model.dart';
import '../../../projects/application/start_screen/start_screen_project_preview_repository.dart';
import 'workspace_app_bar.dart';
import '../../../sync/arvela_wifi_sync_server.dart';
import '../../infrastructure/render_scene_source.dart';
import '../viewport/render_scene_viewport_types.dart';
import 'viewer_home_page_state.dart';

class ViewerHomePage extends StatefulWidget {
  const ViewerHomePage({
    super.key,
    required this.source,
    this.dependencies,
    this.syncCoordinator,
    this.preferEngineBackedBundledSample = false,
    this.initialVisualizationSample = false,
    this.initialTemplate,
    this.initialIfcPath,
    this.initialProjectJson,
    this.initialProjectName,
    this.initialProjectPath,
    this.projectPreviewRepository,
    this.projectPreviewKey,
    this.initialBlankProject = false,
    this.initialSelectKind,
    this.initialOpenMaterials = false,
    this.viewportTheme = RenderSceneViewportTheme.light,
    this.appTheme = AppThemeMode.light,
    this.largeTouchTargets = true,
    this.highContrast = false,
    this.textScale = 1.0,
    this.onAppThemeChanged,
    this.onViewportThemeChanged,
    this.onLargeTouchTargetsChanged,
    this.onHighContrastChanged,
    this.onTextScaleChanged,
    this.settings,
    this.onSettingsChanged,
    this.onReturnToStart,
  });

  final RenderSceneSource source;
  final ViewerAppDependencies? dependencies;
  final SyncCoordinatorService? syncCoordinator;
  final bool preferEngineBackedBundledSample;
  final bool initialVisualizationSample;
  final WorkspaceTemplate? initialTemplate;
  final String? initialIfcPath;
  final String? initialProjectJson;
  final String? initialProjectName;
  final String? initialProjectPath;
  final StartScreenProjectPreviewRepository? projectPreviewRepository;
  final String? projectPreviewKey;
  final bool initialBlankProject;
  final String? initialSelectKind;
  final bool initialOpenMaterials;
  final RenderSceneViewportTheme viewportTheme;
  final AppThemeMode appTheme;
  final bool largeTouchTargets;
  final bool highContrast;
  final double textScale;
  final ValueChanged<AppThemeMode>? onAppThemeChanged;
  final ValueChanged<AppViewportTheme>? onViewportThemeChanged;
  final ValueChanged<bool>? onLargeTouchTargetsChanged;
  final ValueChanged<bool>? onHighContrastChanged;
  final ValueChanged<double>? onTextScaleChanged;
  final ViewerAppSettings? settings;
  final ValueChanged<ViewerAppSettings>? onSettingsChanged;
  final Future<void> Function()? onReturnToStart;

  @override
  State<ViewerHomePage> createState() => createViewerHomePageState();
}
