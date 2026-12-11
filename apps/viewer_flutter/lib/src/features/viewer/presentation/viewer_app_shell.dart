import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb, TargetPlatform;
import 'package:flutter/services.dart';

import '../../../app/composition/viewer_start_dependencies.dart';
import '../../../app/routing/onboarding_page.dart';
import '../../../app/settings/app_settings_model.dart';
import '../../../app/settings/app_settings_presentation.dart';
import '../../../app/settings/app_settings_store.dart';
import '../../../core/application/concurrency/async_serial_queue.dart';
import '../../../core/application/engine/viewer_project_session.dart';
import '../../../core/application/render_scene/render_scene_models.dart';
import '../../../core/infrastructure/telemetry/app_telemetry.dart';
import '../../../core/presentation/design_system/arvela_brand.dart';
import '../../../family_authoring/family_authoring_module.dart';
import '../../authoring/application/scene/render_scene_editor.dart';
import '../../projects/application/import/large_project_load_policy.dart';
import '../../projects/application/start_screen/project_launch_controller.dart';
import '../../projects/application/start_screen/project_open_document_picker.dart';
import '../../projects/application/start_screen/start_screen_models.dart';
import '../../projects/application/start_screen/start_screen_project_preview_repository.dart';
import '../../projects/application/start_screen/start_screen_recovery_repository.dart';
import '../../projects/presentation/start_screen.dart';
import '../../../viewer_app.dart';
import '../application/viewport/viewer_viewport_scene_policy.dart';
import '../infrastructure/render_scene_source.dart';
import 'viewport/render_scene_viewport_painter.dart';
import 'viewport/render_scene_viewport_projection.dart';
import 'viewport/render_scene_viewport_types.dart';
import 'workspace/workspace_chrome.dart';

class ViewerApp extends StatefulWidget {
  const ViewerApp({
    super.key,
    this.source,
    this.startDependencies,
    this.preferEngineBackedBundledSample = false,
    this.initialVisualizationSample = false,
  });

  final RenderSceneSource? source;
  final ViewerStartDependencies? startDependencies;
  final bool preferEngineBackedBundledSample;
  final bool initialVisualizationSample;

  @override
  State<ViewerApp> createState() => _ViewerAppState();
}

class _ViewerAppState extends State<ViewerApp> {
  ViewerAppSettings _settings = const ViewerAppSettings.defaults();
  late final ViewerStartDependencies _startDependencies;

  @override
  void initState() {
    super.initState();
    SystemChrome.setPreferredOrientations(const <DeviceOrientation>[
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    _startDependencies = widget.startDependencies ??
        ViewerStartDependencies.production(
          projectLabel: '${ArvelaBrand.name} projects',
        );
    unawaited(_startDependencies.projectPreviews.load());
    unawaited(_startDependencies.savedProjects.list());
    _loadSettings();
  }

  Future<void> _loadSettings() async {
    final settings = await ViewerAppSettingsStore.load();
    if (!mounted) return;
    setState(() => _settings = settings);
  }

  void _updateSettings(ViewerAppSettings settings) {
    setState(() => _settings = settings);
    unawaited(ViewerAppSettingsStore.save(settings));
  }

  @override
  void dispose() {
    _startDependencies.syncCoordinator?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final baseTheme = viewerThemeFor(_settings.appTheme);
    return MaterialApp(
      title: ArvelaBrand.name,
      debugShowCheckedModeBanner: false,
      theme: viewerAccessibilityTheme(
        baseTheme,
        largeTouchTargets: _settings.largeTouchTargets,
        highContrast: _settings.highContrast,
      ),
      themeMode: ThemeMode.light,
      builder: (context, child) {
        final media = MediaQuery.of(context);
        return MediaQuery(
          data: media.copyWith(
            textScaler: TextScaler.linear(_settings.textScale),
          ),
          child: child ?? const SizedBox.shrink(),
        );
      },
      home: widget.initialVisualizationSample && widget.source == null &&
              !kIsWeb && defaultTargetPlatform == TargetPlatform.android
          ? const _VisualizationSamplePage()
          : widget.initialVisualizationSample && widget.source == null
          ? ViewerHomePage(
              source: const AssetRenderSceneSource(),
              initialVisualizationSample: true,
              viewportTheme: _settings.viewportTheme.renderSceneTheme,
              settings: _settings,
              onSettingsChanged: _updateSettings,
            )
          : widget.source == null
              ? _settings.onboardingComplete
                  ? _StartScreenGate(
                      dependencies: _startDependencies,
                      preferEngineBackedBundledSample:
                          widget.preferEngineBackedBundledSample,
                      appTheme: _settings.appTheme,
                      viewportTheme: _settings.viewportTheme,
                      largeTouchTargets: _settings.largeTouchTargets,
                      highContrast: _settings.highContrast,
                      textScale: _settings.textScale,
                      onAppThemeChanged: (theme) => _updateSettings(
                        _settings.copyWith(appTheme: theme),
                      ),
                      onViewportThemeChanged: (theme) => _updateSettings(
                        _settings.copyWith(viewportTheme: theme),
                      ),
                      onLargeTouchTargetsChanged: (value) => _updateSettings(
                        _settings.copyWith(largeTouchTargets: value),
                      ),
                      onHighContrastChanged: (value) => _updateSettings(
                        _settings.copyWith(highContrast: value),
                      ),
                      onTextScaleChanged: (value) => _updateSettings(
                        _settings.copyWith(textScale: value),
                      ),
                      settings: _settings,
                      onSettingsChanged: _updateSettings,
                    )
                  : OnboardingPage(
                      onComplete: () => _updateSettings(
                        _settings.copyWith(onboardingComplete: true),
                      ),
                    )
              : ViewerHomePage(
                  source: widget.source!,
                  preferEngineBackedBundledSample:
                      widget.preferEngineBackedBundledSample,
                  viewportTheme: _settings.viewportTheme.renderSceneTheme,
                  settings: _settings,
                  onSettingsChanged: _updateSettings,
                ),
    );
  }
}

class _VisualizationSamplePage extends StatefulWidget {
  const _VisualizationSamplePage();

  @override
  State<_VisualizationSamplePage> createState() => _VisualizationSamplePageState();
}

class _VisualizationSamplePageState extends State<_VisualizationSamplePage> {
  String _scene = 'interior';

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Stack(
          children: <Widget>[
            Positioned.fill(
              child: AndroidView(
                key: ValueKey<String>(_scene),
                viewType: 'lumen/visualization_sample',
                creationParams: <String, Object>{'scene': _scene},
                creationParamsCodec: const StandardMessageCodec(),
              ),
            ),
            const Positioned(
              left: 20,
              top: 20,
              child: SafeArea(
                child: Text(
                  'LUMEN',
                  style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 3,
                    color: Colors.white,
                    shadows: <Shadow>[
                      Shadow(
                        color: Color(0x99000000),
                        blurRadius: 6,
                        offset: Offset(0, 1),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Positioned(
              top: 20,
              right: 20,
              child: SafeArea(
                child: Material(
                  elevation: 2,
                  borderRadius: BorderRadius.circular(12),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        value: _scene,
                        items: const <DropdownMenuItem<String>>[
                          DropdownMenuItem(value: 'interior', child: Text('Kvartira')),
                          DropdownMenuItem(value: 'apartment4k', child: Text('Kvartira 4K')),
                        ],
                        onChanged: (value) {
                          if (value != null && value != _scene) setState(() => _scene = value);
                        },
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
}

class _StartScreenGate extends StatefulWidget {
  const _StartScreenGate({
    required this.dependencies,
    required this.preferEngineBackedBundledSample,
    required this.appTheme,
    required this.viewportTheme,
    required this.largeTouchTargets,
    required this.highContrast,
    required this.textScale,
    required this.onAppThemeChanged,
    required this.onViewportThemeChanged,
    required this.onLargeTouchTargetsChanged,
    required this.onHighContrastChanged,
    required this.onTextScaleChanged,
    this.settings,
    this.onSettingsChanged,
  });

  final ViewerStartDependencies dependencies;
  final bool preferEngineBackedBundledSample;
  final AppThemeMode appTheme;
  final AppViewportTheme viewportTheme;
  final bool largeTouchTargets;
  final bool highContrast;
  final double textScale;
  final ValueChanged<AppThemeMode> onAppThemeChanged;
  final ValueChanged<AppViewportTheme> onViewportThemeChanged;
  final ValueChanged<bool> onLargeTouchTargetsChanged;
  final ValueChanged<bool> onHighContrastChanged;
  final ValueChanged<double> onTextScaleChanged;
  final ViewerAppSettings? settings;
  final ValueChanged<ViewerAppSettings>? onSettingsChanged;

  @override
  State<_StartScreenGate> createState() => _StartScreenGateState();
}

class _StartScreenGateState extends State<_StartScreenGate> {
  late final ProjectLaunchController _launch;
  late final StartScreenRecoveryRepository _recoveryRepository;
  late final ProjectOpenDocumentPicker _projectPicker;
  final AsyncSerialQueue _previewRenderQueue = AsyncSerialQueue();
  ViewerEngineSession? _previewSession;
  bool _previewSessionFullScopeEnabled = false;
  Timer? _previewSessionIdleTimer;
  StartScreenRecoveryCandidate? _recoveryEntry;
  String? _initialSelectKind;
  bool _initialOpenMaterials = false;
  String? _initialIfcPath;

  @override
  void initState() {
    super.initState();
    _launch = ProjectLaunchController()..addListener(_handleLaunchChanged);
    _recoveryRepository = widget.dependencies.recovery;
    _projectPicker = widget.dependencies.projectPicker;
    final syncCoordinator = widget.dependencies.syncCoordinator;
    if (syncCoordinator != null) {
      unawaited(syncCoordinator.start());
      syncCoordinator.onAutoOpenRequested = (incoming) {
        if (!mounted) return;
        _launch.openProject(
          json: incoming.jsonPayload,
          projectName: incoming.projectName,
          projectPath: incoming.filePath,
        );
      };
    }
    unawaited(_loadRecoveryEntry());
    unawaited(_loadInitialLaunchFromIntent());
  }

  Future<void> _loadInitialLaunchFromIntent() async {
    try {
      const channel = MethodChannel('tbe/app_launch');
      channel.setMethodCallHandler((call) async {
        if (call.method == 'onNewIntentArgs' && mounted) {
          final args = call.arguments as Map?;
          if (args != null) {
            _applyLaunchArgs(Map<String, dynamic>.from(args));
          }
        }
      });
      final args =
          await channel.invokeMapMethod<String, dynamic>('getLaunchArgs');
      if (args != null && mounted) {
        _applyLaunchArgs(args);
      }
    } catch (_) {}
  }

  void _applyLaunchArgs(Map<String, dynamic> args) {
    final templateName = args['template'] as String?;
    final createBlank = args['create_blank'] as bool? ?? false;
    final ifcPath = args['ifc_path'] as String?;
    _initialSelectKind = args['select_kind'] as String?;
    _initialOpenMaterials = args['open_materials'] as bool? ?? false;
    if (ifcPath != null && ifcPath.isNotEmpty) {
      _initialIfcPath = ifcPath;
      _launch.openProject(
        json: '{}',
        projectName: ifcPath.split('/').last,
        projectPath: ifcPath,
      );
    } else if (templateName != null && templateName.isNotEmpty) {
      final tmpl = ProjectTemplate.values
          .where((t) => t.name == templateName)
          .firstOrNull;
      if (tmpl != null) {
        _selectTemplate(tmpl);
      }
    } else if (createBlank) {
      unawaited(_createProject());
    }
  }

  @override
  void dispose() {
    _disposePreviewSession();
    _launch
      ..removeListener(_handleLaunchChanged)
      ..dispose();
    super.dispose();
  }

  void _disposePreviewSession() {
    _previewSessionIdleTimer?.cancel();
    _previewSessionIdleTimer = null;
    final session = _previewSession;
    _previewSession = null;
    _previewSessionFullScopeEnabled = false;
    session?.dispose();
  }

  void _schedulePreviewSessionIdleDisposal() {
    _previewSessionIdleTimer?.cancel();
    _previewSessionIdleTimer = Timer(
      const Duration(seconds: 2),
      _disposePreviewSession,
    );
  }

  void _handleLaunchChanged() {
    if (_launch.state.hasLaunchTarget) {
      _disposePreviewSession();
    }
    if (mounted) setState(() {});
  }

  Future<void> _loadRecoveryEntry() async {
    try {
      final entries = await _recoveryRepository.list();
      if (mounted && entries.isNotEmpty) {
        setState(() => _recoveryEntry = entries.first);
      }
    } catch (_) {}
  }

  Future<void> _recoverProject() async {
    final entry = _recoveryEntry;
    if (_launch.state.busy || entry == null) return;
    try {
      final json = await _recoveryRepository.readJson(entry);
      if (!mounted) return;
      _launch.recoverProject(json: json, projectName: entry.projectName);
    } catch (error) {
      if (!mounted) return;
      _launch.fail('Recovery file could not be opened: $error');
    }
  }

  Future<void> _dismissRecovery() async {
    final entry = _recoveryEntry;
    if (entry == null) return;
    await _recoveryRepository.delete(entry);
    if (mounted) setState(() => _recoveryEntry = null);
  }

  Future<void> _openProject() async {
    if (_launch.state.busy) return;
    AppTelemetry.track('project_open_started');
    try {
      final document = await _projectPicker.pick();
      if (document == null || !mounted) return;
      _launch.openProject(
        json: document.json,
        projectName: document.projectName,
        projectPath: document.projectPath,
      );
      AppTelemetry.track('project_opened');
    } catch (error) {
      if (!mounted) return;
      _launch.fail('Could not open the project: $error');
    }
  }

  Future<void> _openSavedProject(SavedProjectSummary entry) async {
    if (_launch.state.busy) return;
    AppTelemetry.track('saved_project_open_started');
    try {
      final json = await widget.dependencies.savedProjects.readJson(entry);
      if (!mounted) return;
      _launch.openProject(
        json: json,
        projectName: entry.name,
        projectPath: entry.path,
      );
      AppTelemetry.track('saved_project_opened');
    } catch (error) {
      if (!mounted) return;
      _launch.fail('Loyihani ochib bo‘lmadi: $error');
    }
  }

  Future<void> _deleteSavedProject(SavedProjectSummary entry) async {
    try {
      await widget.dependencies.savedProjects.delete(entry);
    } catch (_) {}
  }

  Future<void> _createProject() async {
    if (_launch.state.busy) return;
    AppTelemetry.track('blank_project_started');
    _launch.createBlankProject();
  }

  Future<void> _createFamily() async {
    if (_launch.state.busy) return;
    AppTelemetry.track('family_create_started');
    await FamilyAuthoringModule.createFamily(context);
  }

  void _selectTemplate(ProjectTemplate template) {
    if (_launch.state.busy) return;
    AppTelemetry.track(
      'template_selected',
      properties: <String, Object?>{'template': template.name},
    );
    _launch.selectTemplate(template);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _launch.finishTemplateSelection();
    });
  }

  Future<StartScreenProjectPreview?> _renderDefaultTemplatePreview(
    ProjectTemplate template,
  ) {
    final sessionFactory = widget.dependencies.sessionFactory;
    if (sessionFactory == null)
      return Future<StartScreenProjectPreview?>.value();
    return _previewRenderQueue.run<StartScreenProjectPreview?>(() async {
      if (!mounted || _launch.state.hasLaunchTarget) return null;
      await Future<void>.delayed(Duration.zero);
      if (!mounted || _launch.state.hasLaunchTarget) return null;

      final session = _previewSession ??= await sessionFactory.create();
      if (!mounted || _launch.state.hasLaunchTarget) {
        _disposePreviewSession();
        return null;
      }

      final showcaseKind = switch (template) {
        ProjectTemplate.modern3 => 0,
        ProjectTemplate.glassTower9 => 1,
        ProjectTemplate.glassCampus6x9 => 2,
        ProjectTemplate.professionalHouse => 3,
        ProjectTemplate.town9 => 4,
        ProjectTemplate.structuralFrame => 5,
        ProjectTemplate.structuralPlusWalls => 6,
        ProjectTemplate.megatown100x9 => null,
        ProjectTemplate.megacity100x90 => null,
        _ => null,
      };

      var result = showcaseKind == null
          ? await session.createResidentialTemplate(
              buildingCount: template == ProjectTemplate.campus6x9
                  ? 4
                  : (template == ProjectTemplate.megatown100x9 ||
                          template == ProjectTemplate.megacity100x90
                      ? 3
                      : 1),
              storyCount: template == ProjectTemplate.default3 ? 3 : 9,
            )
          : await session.createShowcaseTemplate(
              templateKind: showcaseKind,
            );
      if (!_previewSessionFullScopeEnabled) {
        result = await session.setFullSceneRenderScope(true);
        _previewSessionFullScopeEnabled = true;
      }

      final rawScene = result.scene;
      if (rawScene == null || !mounted || _launch.state.hasLaunchTarget) {
        return null;
      }
      _schedulePreviewSessionIdleDisposal();
      final bytes = await _renderTemplateScenePreviewBytes(
        rawScene,
        template: template,
      );
      if (bytes == null || bytes.isEmpty) return null;
      return StartScreenProjectPreview(
        imageBytes: bytes,
        viewLabel: '3D Camera View',
        capturedAt: DateTime.now().toUtc(),
      );
    });
  }

  Future<StartScreenProjectPreview?> _renderSavedProjectPreview(
    SavedProjectSummary entry,
  ) {
    final sessionFactory = widget.dependencies.sessionFactory;
    final savedRepo = widget.dependencies.savedProjects;
    if (sessionFactory == null) {
      return Future<StartScreenProjectPreview?>.value();
    }
    return _previewRenderQueue.run<StartScreenProjectPreview?>(() async {
      if (!mounted || _launch.state.hasLaunchTarget) return null;
      await Future<void>.delayed(Duration.zero);
      if (!mounted || _launch.state.hasLaunchTarget) return null;

      String json;
      try {
        json = await savedRepo.readJson(entry);
      } catch (_) {
        return null;
      }
      final isBinaryPackage = entry.path.endsWith('.tec') ||
          entry.path.endsWith('.bin') ||
          entry.path.endsWith('.tbe.bin');
      if ((json.isEmpty && !isBinaryPackage) ||
          !mounted ||
          _launch.state.hasLaunchTarget) {
        return null;
      }

      final session = _previewSession ??= await sessionFactory.create();
      if (!mounted || _launch.state.hasLaunchTarget) {
        _disposePreviewSession();
        return null;
      }

      try {
        await session.loadFromJson(
          projectName: entry.name,
          json: json,
          sourcePath: entry.path,
        );
        if (!_previewSessionFullScopeEnabled) {
          await session.setFullSceneRenderScope(true);
          _previewSessionFullScopeEnabled = true;
        }

        final sceneResult = await session.currentRenderScene();
        final rawScene = sceneResult.scene;
        if (rawScene == null || !mounted || _launch.state.hasLaunchTarget) {
          return null;
        }
        _schedulePreviewSessionIdleDisposal();
        final bytes = await _renderTemplateScenePreviewBytes(
          rawScene,
          template: ProjectTemplate.default3,
        );
        if (bytes == null || bytes.isEmpty) return null;
        return StartScreenProjectPreview(
          imageBytes: bytes,
          viewLabel: '3D Camera View',
          capturedAt: DateTime.now().toUtc(),
        );
      } catch (_) {
        return null;
      }
    });
  }

  Future<List<int>?> _renderTemplateScenePreviewBytes(
    RenderScene rawScene, {
    required ProjectTemplate template,
  }) async {
    const policy = ViewerViewportScenePolicy(
      projectionMode: RenderSceneProjectionMode.isometric,
      activeLevelId: null,
    );
    final viewportScene = policy.sceneForViewport(rawScene);
    if (viewportScene.objects.isEmpty) return null;

    final defaults = policy.defaultVisibleKinds(viewportScene);
    final baseKinds = template == ProjectTemplate.campus6x9
        ? LargeProjectLoadPolicy.openingKindsFor(
            viewportScene,
            LargeProjectLoadPolicy.initialKinds(viewportScene, defaults),
          )
        : defaults;
    final visibleKinds = <String>{...baseKinds}
      ..remove('level')
      ..remove('room');

    const width = 480;
    const height = 270;
    const canvasSize = Size(480.0, 270.0);
    final bounds = viewportScene.bounds;
    final boundWidth = math.max(bounds.width, 0.001);
    final boundDepth = math.max(bounds.depth, 0.001);
    final boundHeight = math.max(bounds.height, 0.001);
    final maxExtent = math.max(boundWidth, math.max(boundDepth, boundHeight));
    final center = RenderScenePoint(
      x: (bounds.min.x + bounds.max.x) * 0.5,
      y: (bounds.min.y + bounds.max.y) * 0.5,
      z: (bounds.min.z + bounds.max.z) * 0.5,
    );
    final distance = math.max(maxExtent * 2.2, 10.0);
    const yawRadians = math.pi / 4;
    const pitchRadians = math.pi / 5.2;
    const planCamera = RenderScenePlanCameraState(
      center: RenderScenePoint(x: 0, y: 0, z: 0),
      zoom: 1.0,
    );

    final unitProjection = RenderSceneProjection(
      sceneBounds: bounds,
      canvasSize: canvasSize,
      projectionMode: RenderSceneProjectionMode.isometric,
      orbitProjectionStyle: RenderSceneOrbitProjectionStyle.perspective,
      planCamera: planCamera,
      camera: RenderSceneCameraState(
        center: center,
        distance: distance,
        yawRadians: yawRadians,
        pitchRadians: pitchRadians,
        zoomScale: 1.0,
      ),
      padding: FallbackRenderScenePainter.padding,
    );
    final corners = <RenderScenePoint>[
      RenderScenePoint(x: bounds.min.x, y: bounds.min.y, z: bounds.min.z),
      RenderScenePoint(x: bounds.max.x, y: bounds.min.y, z: bounds.min.z),
      RenderScenePoint(x: bounds.min.x, y: bounds.max.y, z: bounds.min.z),
      RenderScenePoint(x: bounds.max.x, y: bounds.max.y, z: bounds.min.z),
      RenderScenePoint(x: bounds.min.x, y: bounds.min.y, z: bounds.max.z),
      RenderScenePoint(x: bounds.max.x, y: bounds.min.y, z: bounds.max.z),
      RenderScenePoint(x: bounds.min.x, y: bounds.max.y, z: bounds.max.z),
      RenderScenePoint(x: bounds.max.x, y: bounds.max.y, z: bounds.max.z),
    ];
    var maxAbsX = 1.0;
    var maxAbsY = 1.0;
    for (final corner in corners) {
      final offset =
          unitProjection.project(corner).screen - unitProjection.viewportCenter;
      maxAbsX = math.max(maxAbsX, offset.dx.abs());
      maxAbsY = math.max(maxAbsY, offset.dy.abs());
    }
    final fitZoom = math
        .min((width * 0.46) / maxAbsX, (height * 0.44) / maxAbsY)
        .clamp(0.75, 3.6)
        .toDouble();

    final camera = RenderSceneCameraState(
      center: center,
      distance: distance,
      yawRadians: yawRadians,
      pitchRadians: pitchRadians,
      zoomScale: fitZoom,
    );

    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    final painter = FallbackRenderScenePainter(
      scene: viewportScene,
      visibleKinds: visibleKinds,
      selectedElementIds: const <String>{},
      activeElementId: null,
      selectedLevelId: null,
      highlightedElementId: null,
      projectionMode: RenderSceneProjectionMode.isometric,
      interactionMode: RenderSceneInteractionMode.select,
      orbitProjectionStyle: RenderSceneOrbitProjectionStyle.perspective,
      displayStyle: RenderSceneDisplayStyle.solid,
      viewportTheme: widget.viewportTheme.renderSceneTheme,
      camera: camera,
      planCamera: planCamera,
      draftWallStart: null,
      draftWallEnd: null,
      draftOpening: null,
      draftSurface: null,
      draftWallThicknessMeters: RenderSceneEditor.defaultWallThicknessMeters,
      draftWallHeightMeters: RenderSceneEditor.defaultWallHeightMeters,
      showObjectLabels: false,
      showReferenceGrid: false,
    );
    painter.paint(canvas, canvasSize);
    final image = await recorder.endRecording().toImage(width, height);
    try {
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      return byteData?.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  }

  String? _projectPreviewKey(
    ProjectLaunchState launch, {
    WorkspaceTemplate? template,
  }) {
    if (template != null) return template.name;
    final path = launch.projectPath?.trim();
    if (path != null && path.isNotEmpty) return 'project-path:$path';
    final name = launch.projectName?.trim();
    if (name != null && name.isNotEmpty) return 'project-name:$name';
    if (launch.createBlank) return 'project:blank';
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final launch = _launch.state;
    final template = launch.selectedTemplate == null
        ? null
        : WorkspaceTemplate.values.byName(launch.selectedTemplate!.name);
    final json = launch.projectJson;
    if (launch.hasLaunchTarget) {
      final Object gateKey =
          '${launch.generation}_${template ?? (json != null && json.isNotEmpty ? json : launch.projectPath) ?? 'blank-project'}';
      return ViewerHomePage(
        key: ValueKey<Object>(gateKey),
        source: const AssetRenderSceneSource(),
        syncCoordinator: widget.dependencies.syncCoordinator,
        preferEngineBackedBundledSample: true,
        initialTemplate: template,
        initialIfcPath: template == null &&
                !launch.createBlank &&
                launch.projectPath == _initialIfcPath
            ? _initialIfcPath
            : null,
        initialBlankProject: launch.createBlank,
        initialProjectJson: (template != null ||
                launch.createBlank ||
                launch.projectPath == _initialIfcPath)
            ? null
            : json,
        initialProjectName: launch.projectName,
        initialProjectPath: launch.projectPath,
        initialSelectKind: _initialSelectKind,
        initialOpenMaterials: _initialOpenMaterials,
        projectPreviewRepository: widget.dependencies.projectPreviews,
        projectPreviewKey: _projectPreviewKey(launch, template: template),
        viewportTheme: widget.viewportTheme.renderSceneTheme,
        appTheme: widget.appTheme,
        largeTouchTargets: widget.largeTouchTargets,
        highContrast: widget.highContrast,
        textScale: widget.textScale,
        onAppThemeChanged: widget.onAppThemeChanged,
        onViewportThemeChanged: widget.onViewportThemeChanged,
        onLargeTouchTargetsChanged: widget.onLargeTouchTargetsChanged,
        onHighContrastChanged: widget.onHighContrastChanged,
        onTextScaleChanged: widget.onTextScaleChanged,
        settings: widget.settings,
        onSettingsChanged: widget.onSettingsChanged,
        onReturnToStart: _returnToStart,
      );
    }
    final recoveryEntry = _recoveryEntry;
    return StartScreen(
      syncToken: widget.dependencies.syncCoordinator?.authToken,
      onOpen: _openProject,
      onOpenGoogleDrive: () => showGoogleDriveProjectsDialog(
        context,
        onOpenFile: (path, name) => _launch.openProject(
          json: '',
          projectName: name,
          projectPath: path,
        ),
      ),
      onCreate: _createProject,
      onCreateFamily: () => unawaited(_createFamily()),
      onSelectTemplate: _selectTemplate,
      onSettings: () => _showSettings(context),
      templatePreferencesRepository: widget.dependencies.templatePreferences,
      projectPreviewRepository: widget.dependencies.projectPreviews,
      savedProjectsRepository: widget.dependencies.savedProjects,
      onOpenSavedProject: _openSavedProject,
      onDeleteSavedProject: _deleteSavedProject,
      onRenderDefaultPreview: widget.dependencies.sessionFactory == null
          ? null
          : _renderDefaultTemplatePreview,
      onRenderSavedProjectPreview: widget.dependencies.sessionFactory == null
          ? null
          : _renderSavedProjectPreview,
      recoveryEntry: recoveryEntry == null
          ? null
          : ProjectRecoverySummary(projectName: recoveryEntry.projectName),
      onRecover: _recoverProject,
      onDismissRecovery: () => unawaited(_dismissRecovery()),
      busy: launch.busy,
      errorMessage: launch.errorMessage,
    );
  }

  Future<void> _showSettings(BuildContext context) async {
    await showDialog<void>(
      context: context,
      builder: (_) => ViewerSettingsDialog(
        appTheme: widget.appTheme,
        viewportTheme: widget.viewportTheme,
        largeTouchTargets: widget.largeTouchTargets,
        highContrast: widget.highContrast,
        textScale: widget.textScale,
        settings: widget.settings,
        onAppThemeChanged: widget.onAppThemeChanged,
        onViewportThemeChanged: widget.onViewportThemeChanged,
        onLargeTouchTargetsChanged: widget.onLargeTouchTargetsChanged,
        onHighContrastChanged: widget.onHighContrastChanged,
        onTextScaleChanged: widget.onTextScaleChanged,
        onSettingsChanged: widget.onSettingsChanged,
      ),
    );
  }

  Future<void> _returnToStart() async {
    if (_launch.state.busy) return;
    _initialIfcPath = null;
    _initialSelectKind = null;
    _initialOpenMaterials = false;
    _launch.returnToStart();
  }
}
