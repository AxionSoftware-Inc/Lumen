import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../../../app/composition/viewer_app_dependencies.dart';
import '../../../app/settings/app_settings_model.dart';
import '../../../app/settings/app_settings_presentation.dart';
import '../../../core/presentation/design_system/lumen_brand.dart';
import '../application/viewer_project_controller.dart';
import '../application/viewport_session_controller.dart';
import '../domain/viewer_project_item.dart';
import 'lumen_start_screen.dart';
import 'viewer_project_dialogs.dart';
import 'viewport/visualization_library_panel.dart';
import 'viewport/visualization_material_panel.dart';
import 'viewport/visualization_style.dart';
import 'viewport/visualization_viewport_overlay.dart';

class ViewerApp extends StatefulWidget {
  const ViewerApp({super.key, this.dependencies});

  final ViewerAppDependencies? dependencies;

  @override
  State<ViewerApp> createState() => _ViewerAppState();
}

class _ViewerAppState extends State<ViewerApp> {
  late final ViewerAppDependencies _dependencies =
      widget.dependencies ?? ViewerAppDependencies.live();
  ViewerAppSettings _settings = const ViewerAppSettings.defaults();

  @override
  void initState() {
    super.initState();
    SystemChrome.setPreferredOrientations(const <DeviceOrientation>[
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    _loadSettings();
  }

  Future<void> _loadSettings() async {
    final settings = await _dependencies.settingsRepository.load();
    if (!mounted) return;
    setState(() => _settings = settings);
  }

  @override
  Widget build(BuildContext context) {
    final baseTheme = viewerThemeFor(_settings.appTheme);
    return MaterialApp(
      title: LumenBrand.name,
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
      home: _VisualizationSamplePage(
        dependencies: _dependencies,
        settings: _settings,
        onSettings: (context) => showDialog<void>(
          context: context,
          builder: (context) => LumenStartSettings(
            settings: _settings,
            onChanged: (settings) {
              setState(() => _settings = settings);
              unawaited(_dependencies.settingsRepository.save(settings));
            },
          ),
        ),
      ),
    );
  }
}

class _VisualizationSamplePage extends StatefulWidget {
  const _VisualizationSamplePage({
    required this.dependencies,
    required this.settings,
    required this.onSettings,
  });

  final ViewerAppDependencies dependencies;
  final ViewerAppSettings settings;
  final ValueChanged<BuildContext> onSettings;

  @override
  State<_VisualizationSamplePage> createState() =>
      _VisualizationSamplePageState();
}

class _VisualizationSamplePageState extends State<_VisualizationSamplePage> {
  late final ViewerProjectController _projects;
  late final ViewportSessionController _session;
  late final Listenable _sessionListenable;
  late final Listenable _materialDragListenable;
  final _materialDropKey = GlobalKey();
  final _materialShelfKey = GlobalKey();
  final _libraryDropKey = GlobalKey();
  final _libraryShelfKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    _projects = ViewerProjectController(
      repository: widget.dependencies.projectRepository,
      onMessage: _showToast,
    )..addListener(_onControllerChanged);
    _session = ViewportSessionController(
      gateway: widget.dependencies.createViewportGateway(),
      libraryAssetPicker: widget.dependencies.libraryAssetPicker,
      onMessage: _showToast,
    );
    _sessionListenable = _ViewerCallbackListenable(
      _session.addListener,
      _session.removeListener,
    );
    _materialDragListenable = _ViewerCallbackListenable(
      _session.addMaterialDragListener,
      _session.removeMaterialDragListener,
    );
    unawaited(_projects.loadExternalModels());
  }

  void _onControllerChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(covariant _VisualizationSamplePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_projects.activeProject != null &&
        (oldWidget.settings.orbitMode != widget.settings.orbitMode ||
            oldWidget.settings.orbitSensitivity !=
                widget.settings.orbitSensitivity ||
            oldWidget.settings.invertZoom != widget.settings.invertZoom ||
            oldWidget.settings.invertHorizontalOrbit !=
                widget.settings.invertHorizontalOrbit ||
            oldWidget.settings.cameraFov != widget.settings.cameraFov)) {
      unawaited(_session.syncOrbitPreferences(widget.settings));
    }
  }

  @override
  void dispose() {
    ViewportStyle.backdropBlurSuspended.value = false;
    _projects.removeListener(_onControllerChanged);
    _projects.dispose();
    _session.dispose();
    super.dispose();
  }

  void _openProject(ViewerProjectItem project) {
    _session.resetForProject(project);
    _projects.openProject(project);
  }

  void _closeProject() {
    _session.closeProject();
    _projects.closeProject();
  }

  void _showToast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void _handleDrop<T>({
    required GlobalKey dropKey,
    required GlobalKey shelfKey,
    required DragTargetDetails<T> details,
    required void Function(T item, double nx, double ny) onDropNormalized,
  }) {
    final viewport = dropKey.currentContext?.findRenderObject();
    if (viewport is! RenderBox || !viewport.hasSize) return;
    final shelf = shelfKey.currentContext?.findRenderObject();
    if (shelf is RenderBox &&
        (Offset.zero & shelf.size)
            .contains(shelf.globalToLocal(details.offset))) {
      return;
    }
    final position = viewport.globalToLocal(details.offset);
    if (!(Offset.zero & viewport.size).contains(position)) return;
    onDropNormalized(
      details.data,
      position.dx / viewport.size.width,
      position.dy / viewport.size.height,
    );
  }

  void _handleMaterialPreview(
      DragTargetDetails<VisualizationMaterialPreset> details) {
    final viewport = _materialDropKey.currentContext?.findRenderObject();
    if (viewport is! RenderBox || !viewport.hasSize) return;
    final shelf = _materialShelfKey.currentContext?.findRenderObject();
    if (shelf is RenderBox &&
        (Offset.zero & shelf.size)
            .contains(shelf.globalToLocal(details.offset))) {
      _session.cancelMaterialPreview();
      return;
    }
    final position = viewport.globalToLocal(details.offset);
    if (!(Offset.zero & viewport.size).contains(position)) {
      _session.cancelMaterialPreview();
      return;
    }
    _session.previewMaterialAtNormalized(
      details.data.id,
      position.dx / viewport.size.width,
      position.dy / viewport.size.height,
    );
  }

  LumenStartEntry _entry(ViewerProjectItem item, {bool sample = false}) =>
      LumenStartEntry(
        title: item.title,
        subtitle: item.subtitle,
        category: item.category,
        metadata: item.sizeLabel.isEmpty ? null : item.sizeLabel,
        sample: sample,
        onOpen: () => _openProject(item),
        onDelete: !sample && item.project != null
            ? () => unawaited(_confirmDelete(item))
            : null,
      );

  Future<void> _confirmDelete(ViewerProjectItem item) async {
    final project = item.project;
    if (project == null) return;
    final confirmed = await showDeleteProjectDialog(context, project);
    if (confirmed && mounted) await _projects.deleteProject(project);
  }

  Future<void> _createProject() async {
    if (_projects.projectBusy) return;
    final choice = await showCreateProjectDialog(
      context,
      bundledProjects: _projects.bundledProjects,
    );
    if (!mounted || choice == null) return;
    final previous = _projects.activeProject;
    await _projects.createProject(
      name: choice.$1,
      templateId: choice.$2,
      isExterior: choice.$3,
    );
    final created = _projects.activeProject;
    if (created != null && created != previous) {
      _session.resetForProject(created);
    }
  }

  Future<void> _pickModel({bool intoActive = false}) async {
    final previous = _projects.activeProject;
    await _projects.pickModel(into: intoActive ? previous?.project : null);
    final next = _projects.activeProject;
    if (next != null && next != previous) _session.resetForProject(next);
  }

  @override
  Widget build(BuildContext context) {
    final active = _projects.activeProject;
    if (active != null) {
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && mounted) _closeProject();
        },
        child: Scaffold(
          body: Stack(
            children: <Widget>[
              Positioned.fill(
                child: RepaintBoundary(
                  child: PlatformViewLink(
                    key: ValueKey<String>(active.id),
                    viewType: 'lumen/visualization_sample',
                    surfaceFactory: (context, controller) => AndroidViewSurface(
                      controller: controller as AndroidViewController,
                      gestureRecognizers: const <Factory<
                          OneSequenceGestureRecognizer>>{
                        Factory<OneSequenceGestureRecognizer>(
                            EagerGestureRecognizer.new),
                      },
                      hitTestBehavior: PlatformViewHitTestBehavior.opaque,
                    ),
                    onCreatePlatformView: (params) {
                      final controller =
                          PlatformViewsService.initExpensiveAndroidView(
                        id: params.id,
                        viewType: 'lumen/visualization_sample',
                        layoutDirection: TextDirection.ltr,
                        creationParams: active.toCreationParams(widget.settings),
                        creationParamsCodec: const StandardMessageCodec(),
                        onFocus: () => params.onFocusChanged(true),
                      );
                      controller
                        ..addOnPlatformViewCreatedListener((id) {
                          params.onPlatformViewCreated(id);
                          _session.attachPlatformView(active, id);
                        })
                        ..create();
                      return controller;
                    },
                  ),
                ),
              ),
              Positioned.fill(
                child: ListenableBuilder(
                  listenable: _materialDragListenable,
                  child: DragTarget<VisualizationMaterialPreset>(
                    key: _materialDropKey,
                    onWillAcceptWithDetails: (_) => _session.materialsOpen,
                    onMove: _handleMaterialPreview,
                    onLeave: (_) => _session.cancelMaterialPreview(),
                    onAcceptWithDetails: (details) => _handleDrop(
                      dropKey: _materialDropKey,
                      shelfKey: _materialShelfKey,
                      details: details,
                      onDropNormalized: (preset, nx, ny) =>
                          _session.dropMaterialAtNormalized(preset.id, nx, ny),
                    ),
                    builder: (_, __, ___) => const SizedBox.expand(),
                  ),
                  builder: (_, child) {
                    final activeDrag =
                        _session.materialsOpen && _session.draggingMaterial;
                    final suspend = activeDrag || _session.draggingLibrary;
                    if (ViewportStyle.backdropBlurSuspended.value != suspend) {
                      ViewportStyle.backdropBlurSuspended.value = suspend;
                    }
                    return IgnorePointer(ignoring: !activeDrag, child: child);
                  },
                ),
              ),
              Positioned.fill(
                child: ListenableBuilder(
                  listenable: _sessionListenable,
                  builder: (context, _) {
                    final suspend =
                        _session.draggingMaterial || _session.draggingLibrary;
                    if (ViewportStyle.backdropBlurSuspended.value != suspend) {
                      ViewportStyle.backdropBlurSuspended.value = suspend;
                    }
                    if (!_session.libraryOpen || !_session.draggingLibrary) {
                      return const SizedBox.shrink();
                    }
                    return DragTarget<LibraryCatalogItem>(
                      key: _libraryDropKey,
                      onWillAcceptWithDetails: (_) => true,
                      onAcceptWithDetails: (details) => _handleDrop(
                        dropKey: _libraryDropKey,
                        shelfKey: _libraryShelfKey,
                        details: details,
                        onDropNormalized: (item, nx, ny) => _session
                            .dropLibraryAssetAtNormalized(item.id, nx, ny),
                      ),
                      builder: (_, __, ___) => const SizedBox.expand(),
                    );
                  },
                ),
              ),
              Positioned.fill(
                child: RepaintBoundary(
                  child: SafeArea(
                    minimum: const EdgeInsets.all(12),
                    child: Theme(
                      data: ViewportStyle.overlayTheme(context),
                      child: ListenableBuilder(
                        listenable: _sessionListenable,
                        builder: (context, _) => LayoutBuilder(
                          builder: (context, constraints) =>
                              VisualizationViewportOverlay(
                            active: active,
                            session: _session,
                            compact: constraints.maxWidth < 820,
                            materialShelfKey: _materialShelfKey,
                            libraryShelfKey: _libraryShelfKey,
                            onCloseProject: _closeProject,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return LumenStartScreen(
      entries: [
        for (final saved in _projects.savedProjects)
          _entry(_projects.savedItem(saved)),
        for (final project in _projects.externalProjects) _entry(project),
        for (final project in _projects.bundledProjects)
          _entry(project, sample: true),
      ],
      loading: _projects.loadingExternal,
      busy: _projects.projectBusy,
      onCreate: () => unawaited(_createProject()),
      onOpen: () => unawaited(_pickModel()),
      onSettings: () => widget.onSettings(context),
      onRefresh: () => unawaited(_projects.loadExternalModels()),
    );
  }
}

class _ViewerCallbackListenable extends Listenable {
  const _ViewerCallbackListenable(this._add, this._remove);

  final void Function(void Function()) _add;
  final void Function(void Function()) _remove;

  @override
  void addListener(VoidCallback listener) => _add(listener);

  @override
  void removeListener(VoidCallback listener) => _remove(listener);
}
