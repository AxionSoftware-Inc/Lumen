import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../../../app/settings/app_settings_model.dart';
import '../../../app/settings/app_settings_presentation.dart';
import '../../../app/settings/app_settings_store.dart';
import '../../../core/presentation/design_system/lumen_brand.dart';
import '../infrastructure/importer/platform_file_picker.dart';
import '../infrastructure/lumen_model_importer.dart';
import '../infrastructure/lumen_project_store.dart';
import 'lumen_start_screen.dart';
import 'viewport/visualization_lighting_panel.dart';
import 'viewport/visualization_library_panel.dart';
import 'viewport/visualization_material_panel.dart';
import 'viewport/visualization_navigation_controls.dart';
import 'viewport/visualization_presentation_panel.dart';
import 'viewport/visualization_style.dart';

class ViewerApp extends StatefulWidget {
  const ViewerApp({super.key});

  @override
  State<ViewerApp> createState() => _ViewerAppState();
}

class _ViewerAppState extends State<ViewerApp> {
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
    final settings = await ViewerAppSettingsStore.load();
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
        settings: _settings,
        onSettings: (context) => showDialog<void>(
          context: context,
          builder: (context) => LumenStartSettings(
            settings: _settings,
            onChanged: (settings) {
              setState(() => _settings = settings);
              unawaited(ViewerAppSettingsStore.save(settings));
            },
          ),
        ),
      ),
    );
  }
}

class _VisualizationProjectItem {
  const _VisualizationProjectItem({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.category,
    required this.sizeLabel,
    required this.isExterior,
    this.assetPath,
    this.filePath,
    this.project,
  });

  final String id;
  final String title;
  final String subtitle;
  final String category;
  final String sizeLabel;
  final bool isExterior;
  final String? assetPath;
  final String? filePath;
  final LumenProject? project;

  Map<String, Object> toCreationParams(ViewerAppSettings settings) =>
      <String, Object>{
        'scene': id,
        'isExterior': isExterior,
        'orbitMode': settings.orbitMode,
        'orbitSensitivity': settings.orbitSensitivity,
        'invertZoom': settings.invertZoom,
        'invertHorizontalOrbit': settings.invertHorizontalOrbit,
        'cameraFov': settings.cameraFov,
        if (project != null) 'projectKey': project!.id,
        if (assetPath != null) 'assetPath': assetPath!,
        if (filePath != null) 'filePath': filePath!,
      };
}

enum _ViewportInspector {
  lighting,
  environment,
  materials,
  library,
  floors,
  move,
  presentation,
}

class _VisualizationSamplePage extends StatefulWidget {
  const _VisualizationSamplePage({
    required this.settings,
    required this.onSettings,
  });

  final ViewerAppSettings settings;
  final ValueChanged<BuildContext> onSettings;

  @override
  State<_VisualizationSamplePage> createState() =>
      _VisualizationSamplePageState();
}

class _VisualizationSamplePageState extends State<_VisualizationSamplePage> {
  static const MethodChannel _modelsChannel =
      MethodChannel('lumen/visualization_models');

  static const List<_VisualizationProjectItem> _bundledProjects =
      <_VisualizationProjectItem>[
    _VisualizationProjectItem(
      id: 'interyer1',
      title: 'Interyer 1',
      subtitle:
          'Yuqori sifatli Lumen paketi — zamonaviy oshxona va yashash xonasi',
      category: 'Interyer',
      sizeLabel: '120.1 MB',
      isExterior: false,
      assetPath: 'assets/visualization/interyer1.lumenpkg',
    ),
    _VisualizationProjectItem(
      id: 'interior3',
      title: 'Interyer 3',
      subtitle: 'Keng premium kvartira interyeri',
      category: 'Interyer',
      sizeLabel: '35.6 MB',
      isExterior: false,
      assetPath: 'assets/visualization/interior3.glb',
    ),
    _VisualizationProjectItem(
      id: 'modern_house',
      title: 'Zamonaviy Uy',
      subtitle: 'Kunduzgi yorug‘likdagi zamonaviy villa eksteryeri',
      category: 'Eksteryer',
      sizeLabel: '1.4 MB',
      isExterior: true,
      assetPath: 'assets/visualization/modern_house.glb',
    ),
    _VisualizationProjectItem(
      id: 'mossgate',
      title: 'Mossgate Bino',
      subtitle: 'Ko‘p qavatli arxitektura va fasad eksteryeri',
      category: 'Eksteryer',
      sizeLabel: '25.0 MB',
      isExterior: true,
      assetPath: 'assets/visualization/mossgate_lightweight.glb',
    ),
    _VisualizationProjectItem(
      id: 'city',
      title: 'Shahar (City)',
      subtitle: 'Suvli sohil, ko‘priklar va keng shahar panoramasi',
      category: 'Eksteryer',
      sizeLabel: '45.0 MB',
      isExterior: true,
      assetPath: 'assets/visualization/city.glb',
    ),
  ];

  static const MethodChannel _lightingChannel =
      MethodChannel('lumen/visualization_lighting');

  List<_VisualizationProjectItem> _externalProjects =
      const <_VisualizationProjectItem>[];
  _VisualizationProjectItem? _activeProject;
  bool _loadingExternal = false;
  bool _projectBusy = false;
  final _projectStore = const LumenProjectStore();
  List<LumenProject> _savedProjects = const [];
  _ViewportInspector? _inspector;
  bool _presentationMode = false;
  bool _exportingVideo = false;
  bool _exportCooling = false;
  double _exportProgress = 0.0;
  String _exportResolution = '1080p';
  int _exportDuration = 10;
  int? _visualizationViewId;
  MethodChannel? _materialChannel;
  bool get _materialsOpen => _inspector == _ViewportInspector.materials;
  bool _applyingMaterial = false;
  bool _draggingMaterial = false;
  final _materialDropKey = GlobalKey();
  final _materialShelfKey = GlobalKey();
  final _libraryDropKey = GlobalKey();
  final _libraryShelfKey = GlobalKey();
  bool get _libraryOpen => _inspector == _ViewportInspector.library;
  String? _materialError;
  List<VisualizationMaterialPreset> _materialPresets = const [];
  VisualizationMaterialSelection? _materialSelection;
  ViewportLighting _lighting = ViewportLighting();
  Timer? _lightingPreviewTimer;
  bool _lightingPreviewActive = false;
  bool _lightingInFlight = false;
  bool _lightingPending = false;
  bool _lightingPendingRebake = false;
  bool _lightingPendingInteractive = false;
  bool get _floorsOpen => _inspector == _ViewportInspector.floors;
  List<String> _floorLabels = const [];
  int? _selectedFloor;
  double _floorExplode = 0;
  bool get _moveOpen => _inspector == _ViewportInspector.move;
  bool _moveDragMode = false;
  double _modelX = 0.0;
  double _modelY = 0.0;
  double _modelZ = 0.0;
  double _modelRotY = 0.0;
  double _modelRangeXZ = 60.0;
  double _modelRangeY = 20.0;
  DateTime _lastMovePush = DateTime.fromMillisecondsSinceEpoch(0);
  LibraryStateSnapshot _libraryState = const LibraryStateSnapshot();
  String? _libraryPlaceAssetId;
  bool _libraryMultiStamp = false;
  bool _libraryMoveSelected = false;
  bool _draggingLibrary = false;

  @override
  void didUpdateWidget(covariant _VisualizationSamplePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_activeProject != null &&
        (oldWidget.settings.orbitMode != widget.settings.orbitMode ||
            oldWidget.settings.orbitSensitivity !=
                widget.settings.orbitSensitivity ||
            oldWidget.settings.invertZoom != widget.settings.invertZoom ||
            oldWidget.settings.invertHorizontalOrbit !=
                widget.settings.invertHorizontalOrbit ||
            oldWidget.settings.cameraFov != widget.settings.cameraFov)) {
      unawaited(_syncOrbitPreferences());
    }
  }

  Future<void> _syncOrbitPreferences() async {
    try {
      await _lightingChannel
          .invokeMethod<void>('setOrbitPreferences', <String, Object>{
        'orbitMode': widget.settings.orbitMode,
        'orbitSensitivity': widget.settings.orbitSensitivity,
        'invertZoom': widget.settings.invertZoom,
        'invertHorizontalOrbit': widget.settings.invertHorizontalOrbit,
        'cameraFov': widget.settings.cameraFov,
      });
    } on MissingPluginException {
      // Viewport may not be mounted.
    }
  }

  void _openProject(_VisualizationProjectItem project) {
    setState(() {
      _activeProject = project;
      _inspector = null;
      _presentationMode = false;
      _exportingVideo = false;
      _exportCooling = false;
      _visualizationViewId = null;
      _materialSelection = null;
      _materialError = null;
      _applyingMaterial = false;
      _draggingMaterial = false;
      _lighting = ViewportLighting();
      _floorLabels = const [];
      _selectedFloor = null;
      _floorExplode = 0.0;
      _moveDragMode = false;
      _modelX = 0.0;
      _modelY = 0.0;
      _modelZ = 0.0;
      _modelRotY = 0.0;
      _modelRangeXZ = 60.0;
      _modelRangeY = 20.0;
      _libraryState = const LibraryStateSnapshot();
      _libraryPlaceAssetId = null;
      _libraryMultiStamp = false;
      _libraryMoveSelected = false;
      _draggingLibrary = false;
    });
  }

  void _attachMaterialControls(_VisualizationProjectItem project, int viewId) {
    if (!mounted || _activeProject != project) return;
    setState(() => _visualizationViewId = viewId);
    if (!project.isExterior) _syncInteriorSun(viewId);
    _materialChannel?.setMethodCallHandler(null);
    final channel = MethodChannel('lumen/visualization_materials/$viewId');
    _materialChannel = channel;
    channel.setMethodCallHandler((call) async {
      if (!mounted || _materialChannel != channel || !_materialsOpen) return;
      if (call.method == 'selection') {
        final payload = call.arguments as Map<Object?, Object?>?;
        setState(() {
          _materialSelection = payload == null
              ? null
              : VisualizationMaterialSelection.fromMessage(payload);
          _materialError = null;
        });
      }
    });
  }

  // Read the room's detected window orientation before the first sky edit.
  Future<void> _syncInteriorSun(int viewId) async {
    try {
      final angles = await _lightingChannel
          .invokeMapMethod<String, double>('getSunAngles');
      if (!mounted || viewId != _visualizationViewId || angles == null) return;
      setState(() {
        _lighting.azimuth = angles['azimuth'] ?? _lighting.azimuth;
        _lighting.altitude = angles['altitude'] ?? _lighting.altitude;
      });
    } on PlatformException {
      // The platform view may have been closed during creation.
    } on MissingPluginException {
      // Older renderers use the panel defaults.
    }
  }

  Future<void> _toggleMaterials() async {
    final channel = _materialChannel;
    if (channel == null || _applyingMaterial || _draggingMaterial) return;
    final opening = !_materialsOpen;
    final previous = _inspector;
    try {
      final messages = opening
          ? await channel.invokeListMethod<Map<Object?, Object?>>('catalog')
          : null;
      if (!mounted || channel != _materialChannel || previous != _inspector) {
        return;
      }
      await channel.invokeMethod<void>('setMode', opening);
      if (!mounted || channel != _materialChannel) return;
      if (previous != _inspector) {
        if (opening && !_materialsOpen) await _disablePicking(channel);
        return;
      }
      if (opening && _moveDragMode) {
        unawaited(_setMoveDragMode(false));
      }
      setState(() {
        _inspector = opening ? _ViewportInspector.materials : null;
        _materialSelection = null;
        _materialError = null;
        if (messages != null) {
          _materialPresets = messages
              .map(VisualizationMaterialPreset.fromMessage)
              .toList(growable: false);
        }
      });
    } on PlatformException {
      // The viewer will remain available if the material panel cannot open.
    } on MissingPluginException {
      // The platform view can close while the action is in flight.
    }
  }

  Future<void> _applyMaterial(String? preset) async {
    final selected = _materialSelection;
    if (selected == null) return;
    await _submitMaterial(
      'apply',
      <String, Object?>{'material': selected.id, 'preset': preset},
      expectedSelection: selected.id,
    );
  }

  void _adjustMaterialFinish(Map<String, double> finish) {
    final selected = _materialSelection;
    if (selected == null || selected.preset == null) return;
    unawaited(_submitMaterial(
      'apply',
      <String, Object?>{
        'material': selected.id,
        'preset': selected.preset,
        'finish': finish,
      },
      expectedSelection: selected.id,
    ));
  }

  void _setMaterialDrag(bool active) {
    if (mounted && _draggingMaterial != active) {
      setState(() => _draggingMaterial = active);
    }
  }

  void _dropMaterial(DragTargetDetails<VisualizationMaterialPreset> details) {
    final viewport = _materialDropKey.currentContext?.findRenderObject();
    if (viewport is! RenderBox || !viewport.hasSize) return;
    final shelf = _materialShelfKey.currentContext?.findRenderObject();
    if (shelf is RenderBox &&
        (Offset.zero & shelf.size)
            .contains(shelf.globalToLocal(details.offset))) {
      return;
    }
    final position = viewport.globalToLocal(details.offset);
    if (!(Offset.zero & viewport.size).contains(position)) return;
    unawaited(_submitMaterial('drop', <String, Object?>{
      'preset': details.data.id,
      'x': position.dx / viewport.size.width,
      'y': position.dy / viewport.size.height,
    }));
  }

  Future<void> _submitMaterial(
    String method,
    Map<String, Object?> arguments, {
    int? expectedSelection,
  }) async {
    final channel = _materialChannel;
    if (channel == null || _applyingMaterial) return;
    setState(() {
      _applyingMaterial = true;
      _materialError = null;
    });
    Map<Object?, Object?>? result;
    try {
      result = await channel.invokeMapMethod<Object?, Object?>(
        method,
        arguments,
      );
    } on PlatformException {
      // A failed material build leaves the original surface assigned.
    } on MissingPluginException {
      // The platform view may have closed before the reply.
    }
    if (!mounted || channel != _materialChannel) return;
    setState(() {
      _applyingMaterial = false;
      if (expectedSelection == null ||
          _materialSelection?.id == expectedSelection) {
        if (result != null) {
          _materialSelection =
              VisualizationMaterialSelection.fromMessage(result);
        } else {
          _materialError = method == 'drop'
              ? 'Bu nuqtada material qo‘llanadigan model yuzasi topilmadi.'
              : 'Bu yuzaga materialni qo‘llab bo‘lmadi.';
        }
      }
    });
  }

  void _closeVisualizationProject() {
    _lightingPreviewTimer?.cancel();
    _lightingPreviewTimer = null;
    _lightingPreviewActive = false;
    _lightingPending = false;
    _lightingPendingRebake = false;
    _materialChannel?.setMethodCallHandler(null);
    _materialChannel = null;
    setState(() => _activeProject = null);
  }

  @override
  void dispose() {
    _lightingPreviewTimer?.cancel();
    _materialChannel?.setMethodCallHandler(null);
    super.dispose();
  }

  void _previewLighting() {
    _lightingPreviewActive = true;
    _lightingPreviewTimer ??= Timer(const Duration(milliseconds: 80), () {
      _lightingPreviewTimer = null;
      unawaited(_applyLighting(interactive: true));
    });
  }

  void _commitLighting(bool shadows) {
    _lightingPreviewTimer?.cancel();
    _lightingPreviewTimer = null;
    _lightingPreviewActive = false;
    unawaited(_applyLighting(reBakeShadows: shadows));
  }

  void _leaveLighting() {
    if (_lightingPreviewActive) _commitLighting(true);
  }

  void _toggleInspector(_ViewportInspector inspector) {
    if (_exportingVideo) return;
    _leaveLighting();
    if (inspector == _ViewportInspector.materials) {
      unawaited(_toggleMaterials());
      return;
    }
    final opening = _inspector != inspector;
    if (_materialsOpen) {
      final channel = _materialChannel;
      if (channel != null) unawaited(_disablePicking(channel));
    }
    if (_moveOpen && (!opening || inspector != _ViewportInspector.move)) {
      unawaited(_setMoveDragMode(false));
    }
    if (_inspector == _ViewportInspector.library &&
        (!opening || inspector != _ViewportInspector.library)) {
      unawaited(_syncLibraryMode(
        placeAssetId: null,
        browseMode: false,
        moveSelected: false,
      ));
    }
    setState(() {
      _inspector = opening ? inspector : null;
      _draggingMaterial = false;
      if (!opening || inspector != _ViewportInspector.library) {
        _libraryPlaceAssetId = null;
        _libraryMoveSelected = false;
      }
    });
    if (opening && inspector == _ViewportInspector.floors) {
      unawaited(_refreshFloors());
    } else if (opening && inspector == _ViewportInspector.move) {
      unawaited(_refreshModelTransform());
    } else if (opening && inspector == _ViewportInspector.library) {
      unawaited(_openLibraryInspector());
    }
  }

  Future<void> _openLibraryInspector() async {
    await _syncLibraryMode(
      placeAssetId: _libraryPlaceAssetId,
      browseMode: true,
      moveSelected: _libraryMoveSelected,
    );
    try {
      final snap = await _navChannel
          ?.invokeMapMethod<Object?, Object?>('libraryGetState');
      if (mounted && snap != null) {
        setState(() => _libraryState = LibraryStateSnapshot.fromMap(snap));
      }
    } catch (_) {}
  }

  Future<void> _syncLibraryMode({
    String? placeAssetId,
    bool? multiStamp,
    bool? browseMode,
    bool? moveSelected,
  }) async {
    try {
      await _navChannel?.invokeMethod<void>('librarySetMode', <String, Object?>{
        'placeAssetId': placeAssetId,
        'multiStamp': multiStamp ?? _libraryMultiStamp,
        'browseMode': browseMode ?? (_inspector == _ViewportInspector.library),
        'moveSelected': moveSelected ?? _libraryMoveSelected,
      });
    } catch (_) {}
  }

  void _applyLibraryStateMap(Map<Object?, Object?> map) {
    final snap = LibraryStateSnapshot.fromMap(map);
    setState(() {
      _libraryState = snap;
      if (!_libraryMultiStamp && snap.selected != null) {
        _libraryPlaceAssetId = null;
      }
    });
  }

  void _setLibraryDrag(bool active) {
    if (mounted && _draggingLibrary != active) {
      setState(() => _draggingLibrary = active);
    }
  }

  void _dropLibraryAsset(DragTargetDetails<LibraryCatalogItem> details) {
    final viewport = _libraryDropKey.currentContext?.findRenderObject();
    if (viewport is! RenderBox || !viewport.hasSize) return;
    final shelf = _libraryShelfKey.currentContext?.findRenderObject();
    if (shelf is RenderBox &&
        (Offset.zero & shelf.size)
            .contains(shelf.globalToLocal(details.offset))) {
      return;
    }
    final position = viewport.globalToLocal(details.offset);
    if (!(Offset.zero & viewport.size).contains(position)) return;
    unawaited(_navChannel?.invokeMethod<void>('libraryDropAt', <String, Object>{
      'assetId': details.data.id,
      'x': position.dx / viewport.size.width,
      'y': position.dy / viewport.size.height,
    }));
  }

  Future<void> _importLibraryAsset() async {
    try {
      final selection = await PlatformFilePicker.pickModelFiles();
      if (selection == null) return;
      try {
        final res = await _navChannel?.invokeMapMethod<Object?, Object?>(
          'libraryImportFile',
          <String, Object?>{'path': selection.primary.path},
        );
        if (!mounted || res == null) return;
        final imported = res['imported'] as Map<Object?, Object?>?;
        final stateMap = res['state'] as Map<Object?, Object?>?;
        if (stateMap != null) _applyLibraryStateMap(stateMap);
        if (imported != null) {
          _showToast(
              'Kutubxonaga qo‘shildi: ${imported['title'] ?? 'Yangi model'}');
        } else {
          _showToast('Faqat .lumenasset yoki .glb faylni tanlang');
        }
      } finally {
        await PlatformFilePicker.cleanupStaging(selection.stagingDir);
      }
    } catch (e) {
      _showToast('Import xatosi: $e');
    }
  }

  Future<void> _disablePicking(MethodChannel channel) async {
    try {
      await channel.invokeMethod<void>('setMode', false);
    } on PlatformException {
      // Viewport may have closed.
    } on MissingPluginException {
      // Viewport may have closed.
    }
  }

  Future<void> _applyLighting({
    bool reBakeShadows = false,
    bool interactive = false,
  }) async {
    if (!mounted || _activeProject == null) return;
    if (_lightingInFlight) {
      _lightingPending = true;
      _lightingPendingRebake = _lightingPendingRebake || reBakeShadows;
      _lightingPendingInteractive = interactive;
      return;
    }
    _lightingInFlight = true;
    try {
      await _lightingChannel.invokeMethod<void>(
        'setLighting',
        _lighting.message(interactive: interactive, rebake: reBakeShadows),
      );
    } catch (_) {
      // View may still be initializing.
    } finally {
      _lightingInFlight = false;
      if (_lightingPending) {
        final nextRebake = _lightingPendingRebake;
        final nextInteractive = _lightingPendingInteractive;
        _lightingPending = false;
        _lightingPendingRebake = false;
        _lightingPendingInteractive = false;
        unawaited(_applyLighting(
          reBakeShadows: nextRebake,
          interactive: nextInteractive,
        ));
      }
    }
  }

  Future<void> _applyGround(String surface) async {
    try {
      await _lightingChannel.invokeMethod<void>('setGround', surface);
    } on MissingPluginException {
      // The platform view can be disposed while the dropdown closes.
    }
  }

  Future<void> _applyBackgroundCity(bool enabled) async {
    try {
      await _lightingChannel.invokeMethod<void>('setBackgroundCity', enabled);
    } on MissingPluginException {
      // The platform view can be disposed while toggling.
    }
  }

  Future<void> _applyCityConfig(Map<String, Object> config) async {
    try {
      await _lightingChannel.invokeMethod<void>('setCityConfig', config);
    } on MissingPluginException {
      // The platform view can be disposed while adjusting city parameters.
    }
  }

  Future<void> _applyWind(Map<String, Object> config) async {
    try {
      await _lightingChannel.invokeMethod<void>('setWind', config);
    } on MissingPluginException {
      // The platform view can be disposed while adjusting wind parameters.
    }
  }

  Future<void> _applyGrass(Map<String, Object> config) async {
    try {
      await _lightingChannel.invokeMethod<void>('setGrass', config);
    } on MissingPluginException {
      // The platform view can be disposed while adjusting grass parameters.
    }
  }

  Future<void> _applyTreeDensity(double density) async {
    try {
      await _lightingChannel.invokeMethod<void>('setTreeDensity', density);
    } on MissingPluginException {
      // The platform view can be disposed while adjusting tree density.
    }
  }

  Future<void> _applyTreeHeight(double height) async {
    try {
      await _lightingChannel.invokeMethod<void>('setTreeHeight', height);
    } on MissingPluginException {
      // The platform view can be disposed while adjusting tree height.
    }
  }

  Future<void> _applyTreeFamily(String family) async {
    try {
      await _lightingChannel.invokeMethod<void>('setTreeFamily', family);
    } on MissingPluginException {
      // The platform view can be disposed while switching tree family.
    }
  }

  MethodChannel? get _navChannel => _visualizationViewId == null
      ? null
      : MethodChannel('lumen/visualization_navigation/$_visualizationViewId');

  Future<void> _refreshFloors() async {
    final channel = _navChannel;
    if (channel == null) return;
    try {
      final info = await channel.invokeMapMethod<String, dynamic>('getFloors');
      final labels = (info?['labels'] as List?)?.whereType<String>().toList() ??
          const <String>[];
      final sel = (info?['selected'] as num?)?.toInt();
      final exp = (info?['explode'] as num?)?.toDouble() ?? 0.0;
      if (!mounted || channel.name != _navChannel?.name || !_floorsOpen) return;
      setState(() {
        _floorLabels = labels;
        _selectedFloor = sel;
        _floorExplode = exp;
      });
    } catch (_) {
      // Ignore if still loading.
    }
  }

  Future<void> _setFloorExplode(double amount) async {
    setState(() => _floorExplode = amount);
    try {
      await _navChannel?.invokeMethod<void>('setExplode', amount);
    } catch (_) {}
  }

  DateTime _lastExplodePush = DateTime.fromMillisecondsSinceEpoch(0);
  void _onFloorExplodeChanged(double amount) {
    setState(() => _floorExplode = amount);
    final now = DateTime.now();
    if (now.difference(_lastExplodePush).inMilliseconds >= 45) {
      _lastExplodePush = now;
      unawaited(_navChannel?.invokeMethod<void>('setExplode', amount));
    }
  }

  Future<void> _selectFloor(int? index) async {
    setState(() => _selectedFloor = index);
    try {
      await _navChannel?.invokeMethod<void>('selectFloor', index);
    } catch (_) {}
  }

  Future<void> _enterSelectedFloor() async {
    final idx = _selectedFloor ?? 0;
    try {
      await _navChannel?.invokeMethod<void>('enterFloor', idx);
      if (mounted) {
        setState(() {
          _inspector = null;
          _floorExplode = 0.0;
        });
      }
    } catch (_) {}
  }

  void _applyModelTransformMap(Map<Object?, Object?> info) {
    setState(() {
      _modelX = (info['x'] as num?)?.toDouble() ?? _modelX;
      _modelY = (info['y'] as num?)?.toDouble() ?? _modelY;
      _modelZ = (info['z'] as num?)?.toDouble() ?? _modelZ;
      _modelRotY = (info['rotY'] as num?)?.toDouble() ?? _modelRotY;
      final rXZ = (info['rangeXZ'] as num?)?.toDouble();
      final rY = (info['rangeY'] as num?)?.toDouble();
      if (rXZ != null && rXZ > 0) _modelRangeXZ = rXZ;
      if (rY != null && rY > 0) _modelRangeY = rY;
    });
  }

  Future<void> _refreshModelTransform() async {
    final channel = _navChannel;
    if (channel == null) return;
    try {
      final info =
          await channel.invokeMapMethod<Object?, Object?>('getModelTransform');
      if (!mounted || channel.name != _navChannel?.name || info == null) return;
      _applyModelTransformMap(info);
    } catch (_) {}
  }

  Future<void> _setMoveDragMode(bool enabled) async {
    setState(() => _moveDragMode = enabled);
    try {
      await _navChannel?.invokeMethod<void>('setMoveMode', enabled);
    } catch (_) {}
  }

  void _pushModelTransform({bool persist = false, bool force = false}) {
    final now = DateTime.now();
    if (!force && now.difference(_lastMovePush).inMilliseconds < 24) return;
    _lastMovePush = now;
    unawaited(
        _navChannel?.invokeMethod<void>('setModelTransform', <String, Object>{
      'x': _modelX,
      'y': _modelY,
      'z': _modelZ,
      'rotY': _modelRotY,
      'persist': persist,
    }));
  }

  Future<void> _snapModelToGround() async {
    try {
      final info = await _navChannel
          ?.invokeMapMethod<Object?, Object?>('snapModelToGround');
      if (mounted && info != null) _applyModelTransformMap(info);
    } catch (_) {}
  }

  Future<void> _resetModelTransform() async {
    try {
      final info = await _navChannel
          ?.invokeMapMethod<Object?, Object?>('resetModelTransform');
      if (mounted && info != null) _applyModelTransformMap(info);
    } catch (_) {}
  }

  void _showToast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _capturePhoto() async {
    final channel = _navChannel;
    if (channel == null) return;
    try {
      final res =
          await channel.invokeMapMethod<String, dynamic>('capturePhoto');
      final path = res?['path']?.toString();
      if (path != null) _showToast('Rasm saqlandi: $path');
    } on PlatformException catch (e) {
      _showToast('Rasm saqlanmadi: ${e.message ?? e.code}');
    } catch (_) {}
  }

  Future<void> _exportVideo() async {
    final channel = _navChannel;
    if (channel == null || _exportingVideo) return;
    setState(() {
      _exportingVideo = true;
      _exportCooling = false;
      _exportProgress = 0.0;
    });
    try {
      final res = await channel.invokeMapMethod<String, dynamic>(
        'exportVideo',
        <String, dynamic>{
          'resolution': _exportResolution,
          'duration': _exportDuration,
        },
      );
      if (!mounted || channel.name != _navChannel?.name) return;
      final path = res?['path']?.toString();
      final w = res?['width'];
      final h = res?['height'];
      if (path != null) {
        _showToast('Video (${w}x$h) saqlandi: $path');
      }
    } on PlatformException catch (e) {
      if (mounted &&
          channel.name == _navChannel?.name &&
          e.message != 'Bekor qilindi') {
        _showToast('Video xatosi: ${e.message ?? e.code}');
      }
    } finally {
      if (mounted && channel.name == _navChannel?.name) {
        setState(() {
          _exportingVideo = false;
          _exportCooling = false;
          _exportProgress = 0.0;
        });
      }
    }
  }

  Future<void> _cancelExport() async {
    try {
      await _navChannel?.invokeMethod<void>('cancelExport');
    } catch (_) {}
  }

  Future<void> _setClayRender(bool enabled) async {
    setState(() => _lighting.clayRender = enabled);
    try {
      await _lightingChannel.invokeMethod<void>('setClayRender', enabled);
    } catch (_) {}
  }

  Future<void> _togglePresentation() async {
    final channel = _navChannel;
    if (channel == null) return;
    final next = !_presentationMode;
    try {
      final active = await channel.invokeMethod<bool>('setPresentation', next);
      if (!mounted) return;
      setState(() {
        _presentationMode = active == true;
        if (_presentationMode) {
          _inspector = null;
          if (_moveDragMode) unawaited(_setMoveDragMode(false));
        }
      });
    } catch (_) {}
  }

  Widget _viewportControls(_VisualizationProjectItem active,
      {required bool compact}) {
    final tools = <Widget>[
      for (final (inspector, label, icon) in [
        (_ViewportInspector.lighting, 'Yoritish', Icons.wb_sunny_outlined),
        (_ViewportInspector.environment, 'Muhit', Icons.landscape_outlined),
        (_ViewportInspector.materials, 'Materiallar', Icons.palette_outlined),
        (_ViewportInspector.library, 'Kutubxona', Icons.weekend_outlined),
        (_ViewportInspector.floors, 'Qavatlar', Icons.stairs_outlined),
        (_ViewportInspector.move, 'Ko‘chirish', Icons.transform_rounded),
      ])
        ViewportTool(
          label: label,
          icon: icon,
          compact: compact,
          selected: _inspector == inspector,
          onPressed: _exportingVideo ? null : () => _toggleInspector(inspector),
        ),
      ViewportTool(
        label: 'Oq maket',
        icon: Icons.contrast_rounded,
        compact: compact,
        selected: _lighting.clayRender,
        onPressed: _exportingVideo
            ? null
            : () => unawaited(_setClayRender(!_lighting.clayRender)),
      ),
      ViewportTool(
        label: 'Taqdimot',
        icon: Icons.movie_creation_outlined,
        compact: compact,
        selected: _inspector == _ViewportInspector.presentation,
        onPressed: _exportingVideo
            ? null
            : () => _toggleInspector(_ViewportInspector.presentation),
      ),
    ];
    final inspector = switch (_inspector) {
      _ViewportInspector.lighting => VisualizationLightingPanel(
          values: _lighting,
          exterior: active.isExterior,
          environmentOnly: false,
          onPreview: _previewLighting,
          onCommit: _commitLighting,
          onGround: (ground) => unawaited(_applyGround(ground)),
          onBackgroundCity: (enabled) =>
              unawaited(_applyBackgroundCity(enabled)),
          onCityConfig: (config) => unawaited(_applyCityConfig(config)),
          onClayRender: (enabled) => unawaited(_setClayRender(enabled)),
          onInteriorBackdrop: (mode) => unawaited(
              _lightingChannel.invokeMethod<void>('setInteriorBackdrop', mode)),
          onWind: (config) => unawaited(_applyWind(config)),
          onGrass: (config) => unawaited(_applyGrass(config)),
          onTreeDensity: (d) => unawaited(_applyTreeDensity(d)),
          onTreeHeight: (h) => unawaited(_applyTreeHeight(h)),
          onTreeFamily: (f) => unawaited(_applyTreeFamily(f)),
        ),
      _ViewportInspector.environment => VisualizationLightingPanel(
          values: _lighting,
          exterior: active.isExterior,
          environmentOnly: true,
          onPreview: _previewLighting,
          onCommit: _commitLighting,
          onGround: (ground) => unawaited(_applyGround(ground)),
          onBackgroundCity: (enabled) =>
              unawaited(_applyBackgroundCity(enabled)),
          onCityConfig: (config) => unawaited(_applyCityConfig(config)),
          onClayRender: (enabled) => unawaited(_setClayRender(enabled)),
          onInteriorBackdrop: (mode) => unawaited(
              _lightingChannel.invokeMethod<void>('setInteriorBackdrop', mode)),
          onWind: (config) => unawaited(_applyWind(config)),
          onGrass: (config) => unawaited(_applyGrass(config)),
          onTreeDensity: (d) => unawaited(_applyTreeDensity(d)),
          onTreeHeight: (h) => unawaited(_applyTreeHeight(h)),
          onTreeFamily: (f) => unawaited(_applyTreeFamily(f)),
        ),
      _ViewportInspector.materials => VisualizationMaterialPanel(
          key: _materialShelfKey,
          presets: _materialPresets,
          selection: _materialSelection,
          applying: _applyingMaterial,
          onApply: _applyMaterial,
          onFinish: _adjustMaterialFinish,
          onDragActivity: _setMaterialDrag,
          error: _materialError,
        ),
      _ViewportInspector.library => VisualizationLibraryPanel(
          key: _libraryShelfKey,
          state: _libraryState,
          placeAssetId: _libraryPlaceAssetId,
          multiStamp: _libraryMultiStamp,
          moveSelected: _libraryMoveSelected,
          onSelectPlaceAsset: (id) {
            setState(() {
              _libraryPlaceAssetId = id;
              if (id != null) _libraryMoveSelected = false;
            });
            unawaited(_syncLibraryMode(
              placeAssetId: id,
              browseMode: true,
              moveSelected: false,
            ));
          },
          onMultiStampChanged: (multi) {
            setState(() => _libraryMultiStamp = multi);
            unawaited(_syncLibraryMode(
              placeAssetId: _libraryPlaceAssetId,
              multiStamp: multi,
              browseMode: true,
            ));
          },
          onMoveSelectedChanged: (move) {
            setState(() {
              _libraryMoveSelected = move;
              if (move) _libraryPlaceAssetId = null;
            });
            unawaited(_syncLibraryMode(
              placeAssetId: move ? null : _libraryPlaceAssetId,
              browseMode: true,
              moveSelected: move,
            ));
          },
          onQuickDropAtCamera: (assetId) => unawaited(() async {
            final snap = await _navChannel?.invokeMapMethod<Object?, Object?>(
                'libraryPlaceAtCamera', assetId);
            if (mounted && snap != null) _applyLibraryStateMap(snap);
          }()),
          onBulkTest: (assetId, count) => unawaited(() async {
            final snap = await _navChannel?.invokeMapMethod<Object?, Object?>(
              'libraryPlaceBulkTest',
              <String, Object>{'assetId': assetId, 'count': count},
            );
            if (mounted && snap != null) _applyLibraryStateMap(snap);
          }()),
          onUniqueStressTest: (count) => unawaited(() async {
            final snap = await _navChannel?.invokeMapMethod<Object?, Object?>(
                'libraryPlaceUniqueTest', count);
            if (mounted && snap != null) _applyLibraryStateMap(snap);
          }()),
          onPlaceShowcase: () => unawaited(() async {
            final snap = await _navChannel
                ?.invokeMapMethod<Object?, Object?>('libraryPlaceShowcase');
            if (mounted && snap != null) _applyLibraryStateMap(snap);
          }()),
          onDragActivity: _setLibraryDrag,
          onImportAsset: () => unawaited(_importLibraryAsset()),
          onDeleteUserAsset: (id) => unawaited(() async {
            final res = await _navChannel?.invokeMapMethod<Object?, Object?>(
                'libraryDeleteUserAsset', id);
            final s = res?['state'] as Map<Object?, Object?>?;
            if (mounted && s != null) _applyLibraryStateMap(s);
          }()),
          onUpdateSelectedTransform: ({y, rotY, scale, persist = false}) =>
              unawaited(() async {
            final snap = await _navChannel?.invokeMapMethod<Object?, Object?>(
              'libraryUpdateTransform',
              <String, Object?>{
                if (y != null) 'y': y,
                if (rotY != null) 'rotY': rotY,
                if (scale != null) 'scale': scale,
                'persist': persist,
              },
            );
            if (mounted && snap != null) _applyLibraryStateMap(snap);
          }()),
          onDuplicateSelected: () => unawaited(() async {
            final snap = await _navChannel
                ?.invokeMapMethod<Object?, Object?>('libraryDuplicateSelected');
            if (mounted && snap != null) _applyLibraryStateMap(snap);
          }()),
          onDeleteSelected: () => unawaited(() async {
            setState(() => _libraryMoveSelected = false);
            await _syncLibraryMode(moveSelected: false);
            final snap = await _navChannel
                ?.invokeMapMethod<Object?, Object?>('libraryDeleteSelected');
            if (mounted && snap != null) _applyLibraryStateMap(snap);
          }()),
          onClearSelection: () => unawaited(() async {
            setState(() => _libraryMoveSelected = false);
            await _syncLibraryMode(moveSelected: false);
            final snap = await _navChannel?.invokeMapMethod<Object?, Object?>(
                'librarySelect', null);
            if (mounted && snap != null) _applyLibraryStateMap(snap);
          }()),
          onClearAll: () => unawaited(() async {
            setState(() => _libraryMoveSelected = false);
            await _syncLibraryMode(moveSelected: false);
            final snap = await _navChannel
                ?.invokeMapMethod<Object?, Object?>('libraryClearAll');
            if (mounted && snap != null) _applyLibraryStateMap(snap);
          }()),
        ),
      _ViewportInspector.floors => _floorsPanel(),
      _ViewportInspector.move => _movePanel(),
      _ViewportInspector.presentation => VisualizationPresentationPanel(
          resolution: _exportResolution,
          durationSeconds: _exportDuration,
          exporting: _exportingVideo,
          cooling: _exportCooling,
          exportProgress: _exportProgress,
          presentationMode: _presentationMode,
          onResolutionChanged: (value) =>
              setState(() => _exportResolution = value),
          onDurationChanged: (value) => setState(() => _exportDuration = value),
          onCapturePhoto: () => unawaited(_capturePhoto()),
          onExportVideo: () => unawaited(_exportVideo()),
          onCancelExport: () => unawaited(_cancelExport()),
          onTogglePresentation: () => unawaited(_togglePresentation()),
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
                onPressed: _closeVisualizationProject),
          ]),
        ),
        if (!_presentationMode)
          Align(
            alignment: Alignment.topRight,
            child: ViewportDock(tools: tools),
          ),
        if (!_presentationMode && inspector != null)
          Positioned(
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
                  key: ValueKey(_inspector),
                  child: inspector is VisualizationLightingPanel ||
                          inspector is VisualizationMaterialPanel ||
                          inspector is VisualizationLibraryPanel
                      ? inspector
                      : SingleChildScrollView(child: inspector),
                ),
              ),
            ),
          ),
        if (!_presentationMode)
          Align(
            alignment: Alignment.bottomCenter,
            child: _visualizationViewId == null
                ? const SizedBox.shrink()
                : VisualizationNavigationControls(
                    key: ValueKey<int>(_visualizationViewId!),
                    viewId: _visualizationViewId!,
                    tools: const [],
                    compact: compact,
                    inspectorOpen: inspector != null,
                    enabled: !_exportingVideo,
                    onViewsOpened: () {
                      _leaveLighting();
                      final channel = _materialChannel;
                      if (_materialsOpen && channel != null) {
                        unawaited(_disablePicking(channel));
                      }
                      if (_moveDragMode) {
                        unawaited(_setMoveDragMode(false));
                      }
                      setState(() => _inspector = null);
                    },
                    onWalkChanged: (walkActive) {
                      if (walkActive && _moveDragMode && mounted) {
                        setState(() => _moveDragMode = false);
                      }
                    },
                    onModelTransformChanged: (map) {
                      if (mounted) _applyModelTransformMap(map);
                    },
                    onLibraryStateChanged: (map) {
                      if (mounted) _applyLibraryStateMap(map);
                    },
                    onExportProgress: (p) {
                      if (mounted) setState(() => _exportProgress = p);
                    },
                    onExportCooling: (cooling) {
                      if (mounted) setState(() => _exportCooling = cooling);
                    },
                    onPresentationChanged: (active) {
                      if (mounted) setState(() => _presentationMode = active);
                    },
                  ),
          )
        else
          Align(
            alignment: Alignment.bottomCenter,
            child: ViewportDock(tools: [
              ViewportTool(
                label: 'Prezentatsiyani to‘xtatish',
                icon: Icons.stop_rounded,
                onPressed: () => unawaited(_togglePresentation()),
              ),
            ]),
          ),
      ],
    );
  }

  Widget _movePanel() {
    String fmt(double v) => '${v >= 0 ? '+' : ''}${v.toStringAsFixed(1)} m';
    final hasChange = _modelX.abs() > 0.01 ||
        _modelY.abs() > 0.01 ||
        _modelZ.abs() > 0.01 ||
        _modelRotY.abs() > 0.1;
    return ViewportPanel(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Modelni ko‘chirish', style: ViewportStyle.title),
            const SizedBox(height: 10),
            FilledButton.icon(
              style: _moveDragMode
                  ? null
                  : FilledButton.styleFrom(
                      backgroundColor: ViewportStyle.surface,
                      foregroundColor: ViewportStyle.text,
                      side: const BorderSide(color: ViewportStyle.border),
                    ),
              onPressed: () => unawaited(_setMoveDragMode(!_moveDragMode)),
              icon: Icon(
                _moveDragMode
                    ? Icons.pan_tool_rounded
                    : Icons.touch_app_outlined,
                size: 16,
              ),
              label: Text(
                _moveDragMode
                    ? 'Surish rejimi faol (yopish)'
                    : 'Barmoq bilan surish',
              ),
            ),
            if (_moveDragMode) ...[
              const SizedBox(height: 6),
              const Text(
                '1 barmoq — binoni yerda surish. 2 barmoq — yaqinlashtirish/pan.',
                style: ViewportStyle.detail,
              ),
            ],
            const SizedBox(height: 12),
            ViewportSlider(
              label: 'Chap / O‘ng (X)',
              display: fmt(_modelX),
              min: -_modelRangeXZ,
              max: _modelRangeXZ,
              value: _modelX.clamp(-_modelRangeXZ, _modelRangeXZ),
              onChanged: (v) {
                setState(() => _modelX = v);
                _pushModelTransform();
              },
              onChangeEnd: (v) {
                setState(() => _modelX = v);
                _pushModelTransform(persist: true, force: true);
              },
            ),
            ViewportSlider(
              label: 'Old / Orqa (Z)',
              display: fmt(_modelZ),
              min: -_modelRangeXZ,
              max: _modelRangeXZ,
              value: _modelZ.clamp(-_modelRangeXZ, _modelRangeXZ),
              onChanged: (v) {
                setState(() => _modelZ = v);
                _pushModelTransform();
              },
              onChangeEnd: (v) {
                setState(() => _modelZ = v);
                _pushModelTransform(persist: true, force: true);
              },
            ),
            ViewportSlider(
              label: 'Balandlik (Y)',
              display: fmt(_modelY),
              min: -_modelRangeY,
              max: _modelRangeY,
              value: _modelY.clamp(-_modelRangeY, _modelRangeY),
              onChanged: (v) {
                setState(() => _modelY = v);
                _pushModelTransform();
              },
              onChangeEnd: (v) {
                setState(() => _modelY = v);
                _pushModelTransform(persist: true, force: true);
              },
            ),
            ViewportSlider(
              label: 'Burish (Y o‘qi)',
              display: '${_modelRotY.round()}°',
              min: -180,
              max: 180,
              value: _modelRotY.clamp(-180, 180),
              onChanged: (v) {
                setState(() => _modelRotY = v);
                _pushModelTransform();
              },
              onChangeEnd: (v) {
                setState(() => _modelRotY = v);
                _pushModelTransform(persist: true, force: true);
              },
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _modelY.abs() > 0.01
                        ? () => unawaited(_snapModelToGround())
                        : null,
                    icon: const Icon(Icons.vertical_align_bottom_rounded,
                        size: 16),
                    label: const Text('Yerga'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: hasChange
                        ? () => unawaited(_resetModelTransform())
                        : null,
                    icon: const Icon(Icons.restart_alt_rounded, size: 16),
                    label: const Text('Qaytarish'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _floorsPanel() => ViewportPanel(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('Qavatlar', style: ViewportStyle.title),
              const SizedBox(height: 10),
              if (_floorLabels.isEmpty)
                const Text('Bu modelda ajratilgan qavatlar yo‘q.',
                    style: ViewportStyle.detail)
              else ...[
                ViewportOptions(
                  items: [
                    ('all', 'Hammasi'),
                    for (var i = 0; i < _floorLabels.length; i++)
                      ('$i', _floorLabels[i])
                  ],
                  selected: _selectedFloor?.toString() ?? 'all',
                  onSelected: (id) => unawaited(_selectFloor(int.tryParse(id))),
                ),
                const SizedBox(height: 10),
                ViewportSlider(
                  label: 'Qavatlarni ajratish',
                  display: '${(_floorExplode * 100).round()}%',
                  value: _floorExplode,
                  onChanged: _onFloorExplodeChanged,
                  onChangeEnd: (value) => unawaited(_setFloorExplode(value)),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () => unawaited(
                      _setFloorExplode(_floorExplode >= 0.5 ? 0.0 : 1.0)),
                  icon: Icon(
                    _floorExplode >= 0.5
                        ? Icons.layers_clear_outlined
                        : Icons.layers_outlined,
                    size: 16,
                  ),
                  label: Text(_floorExplode >= 0.5
                      ? 'Qavatlarni yig‘ish'
                      : 'Exploded view (yoyish)'),
                ),
                if (_selectedFloor != null) ...[
                  const SizedBox(height: 6),
                  FilledButton.icon(
                    onPressed: () => unawaited(_enterSelectedFloor()),
                    icon: const Icon(Icons.meeting_room_outlined, size: 16),
                    label: const Text('Ichkariga kirish (yurish)'),
                  ),
                ],
              ],
            ],
          ),
        ),
      );

  @override
  void initState() {
    super.initState();
    unawaited(_loadExternalModels());
  }

  LumenStartEntry _entry(_VisualizationProjectItem item,
          {bool sample = false}) =>
      LumenStartEntry(
        title: item.title,
        subtitle: item.subtitle,
        category: item.category,
        metadata: item.sizeLabel.isEmpty ? null : item.sizeLabel,
        sample: sample,
        onOpen: () => _openProject(item),
        onDelete: !sample && item.project != null
            ? () => _confirmDeleteProject(item.project!)
            : null,
      );

  Future<void> _confirmDeleteProject(LumenProject project) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Loyihani o‘chirish'),
        content: Text(
          '“${project.name}” loyihasi qurilmadan butunlay o‘chiriladi. Davom etasizmi?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Bekor qilish'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('O‘chirish'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await _projectStore.delete(project);
      if (!mounted) return;
      setState(() {
        _savedProjects =
            _savedProjects.where((p) => p.id != project.id).toList();
      });
      _showToast('Loyiha o‘chirildi.');
    } catch (_) {
      if (mounted) _showToast('Loyihani o‘chirib bo‘lmadi.');
    }
  }

  _VisualizationProjectItem _savedItem(LumenProject project) {
    final template = _bundledProjects
        .where((item) => item.id == project.templateId)
        .firstOrNull;
    final size = project.sizeBytes > 0
        ? '${(project.sizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB'
        : template?.sizeLabel ?? '';
    return _VisualizationProjectItem(
      id: 'lumen:${project.id}',
      title: project.name,
      subtitle: project.isEmpty
          ? 'Bo‘sh sahna'
          : template == null
              ? (project.sourceFormat != null
                  ? 'Import qilingan ${project.sourceFormat}'
                  : 'Import qilingan 3D model')
              : 'Namuna asosidagi loyiha',
      category: project.isExterior ? 'Eksteryer' : 'Interyer',
      sizeLabel: size,
      isExterior: project.isExterior,
      assetPath: template?.assetPath,
      filePath: project.modelPath,
      project: project,
    );
  }

  Future<void> _createProject() async {
    if (_projectBusy) return;
    final form = GlobalKey<FormState>();
    var name = '';
    var templateId = '';
    var exterior = true;
    final choice = await showDialog<(String, String, bool)>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          scrollable: true,
          title: Text('Yangi loyiha',
              style: LumenBrand.display.copyWith(fontSize: 25)),
          content: SizedBox(
            width: 400,
            child: Form(
              key: form,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextFormField(
                    textCapitalization: TextCapitalization.sentences,
                    maxLength: 64,
                    decoration: const InputDecoration(labelText: 'Loyiha nomi'),
                    onChanged: (value) => name = value,
                    validator: (value) => (value ?? '').trim().isEmpty
                        ? 'Loyiha nomini kiriting.'
                        : null,
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: templateId,
                    isExpanded: true,
                    decoration:
                        const InputDecoration(labelText: 'Boshlang‘ich sahna'),
                    items: [
                      const DropdownMenuItem(
                          value: '', child: Text('Bo‘sh sahna')),
                      for (final item in _bundledProjects)
                        DropdownMenuItem(
                            value: item.id,
                            child: Text(item.title,
                                overflow: TextOverflow.ellipsis)),
                    ],
                    onChanged: (value) =>
                        update(() => templateId = value ?? ''),
                  ),
                  if (templateId.isEmpty) ...[
                    const SizedBox(height: 12),
                    DropdownButtonFormField<bool>(
                      initialValue: exterior,
                      decoration:
                          const InputDecoration(labelText: 'Sahna turi'),
                      items: const [
                        DropdownMenuItem(value: true, child: Text('Eksteryer')),
                        DropdownMenuItem(value: false, child: Text('Interyer')),
                      ],
                      onChanged: (value) => exterior = value ?? true,
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Bekor qilish')),
            FilledButton(
              onPressed: () {
                if (form.currentState?.validate() != true) return;
                final template = _bundledProjects
                    .where((item) => item.id == templateId)
                    .firstOrNull;
                Navigator.pop(context, (
                  name.trim(),
                  templateId,
                  template?.isExterior ?? exterior
                ));
              },
              child: const Text('Yaratish'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || choice == null) return;
    await _saveAndOpen(() => _projectStore.create(
          name: choice.$1,
          templateId: choice.$2.isEmpty ? null : choice.$2,
          isExterior: choice.$3,
        ));
  }

  Future<void> _pickModel({LumenProject? into}) => _saveAndOpen(() async {
        final selection = await PlatformFilePicker.pickModelFiles();
        if (selection == null) return null;
        try {
          final selected = selection.primary;
          if (into != null) {
            return await _projectStore.addModel(
              into,
              selected,
              companionFiles: selection.companions,
            );
          }
          final name = LumenModelImporter.stripExtension(selected.name);
          final lower = name.toLowerCase();
          final exterior = ![
            'interior',
            'interyer',
            'apartment',
            'bedroom',
            'room',
            'xona',
            'oshxona',
            'mehmonxona',
            'zal',
            'office',
            'ofis',
            'kitchen',
            'living',
            'lobby',
            'salon',
            'hall',
            'showroom',
            'studio',
            'kabinet',
            'cafe',
            'kafe',
            'shop',
            'store',
            'boutique',
            'reception',
            'corridor',
          ].any(lower.contains);
          return await _projectStore.create(
            name: name.isEmpty
                ? 'Import qilingan loyiha'
                : String.fromCharCodes(name.runes.take(64)),
            isExterior: exterior,
            model: selected,
            companionFiles: selection.companions,
          );
        } finally {
          await PlatformFilePicker.cleanupStaging(selection.stagingDir);
        }
      });

  Future<void> _saveAndOpen(Future<LumenProject?> Function() action) async {
    if (_projectBusy) return;
    setState(() => _projectBusy = true);
    try {
      final project = await action();
      if (!mounted || project == null) return;
      _savedProjects = [
        project,
        ..._savedProjects.where((item) => item.id != project.id)
      ];
      _openProject(_savedItem(project));
    } on FormatException catch (error) {
      _showToast(error.message);
    } on PlatformException catch (error, stackTrace) {
      debugPrint('Lumen import platform error: $error\n$stackTrace');
      _showToast(error.message ?? 'Fayl tanlashda xatolik yuz berdi.');
    } on FileSystemException catch (error, stackTrace) {
      debugPrint('Lumen import IO error: $error\n$stackTrace');
      _showToast('Faylni o‘qib yoki saqlab bo‘lmadi.');
    } catch (error, stackTrace) {
      debugPrint('Lumen import failed: $error\n$stackTrace');
      _showToast('Modelni import qilib bo‘lmadi.');
    } finally {
      if (mounted) setState(() => _projectBusy = false);
    }
  }

  Widget _emptyProject(LumenProject project) => PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && !_projectBusy) _closeVisualizationProject();
        },
        child: Scaffold(
          appBar: AppBar(
            leading: IconButton(
                tooltip: 'Loyihalar',
                onPressed: _projectBusy ? null : _closeVisualizationProject,
                icon: const Icon(Icons.arrow_back_rounded)),
            title: Text(project.name),
          ),
          body: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text('Bo‘sh sahna',
                    style: LumenBrand.display.copyWith(fontSize: 35)),
                const SizedBox(height: 8),
                const Text(
                    'Vizualizatsiyani boshlash uchun 3D modelni qo‘shing (GLB, glTF, OBJ, FBX, STL, PLY, DAE, IFC, DXF, ZIP).',
                    textAlign: TextAlign.center),
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: _projectBusy
                      ? null
                      : () => unawaited(_pickModel(into: project)),
                  child: const Text('3D model qo‘shish'),
                ),
                if (_projectBusy)
                  const Padding(
                    padding: EdgeInsets.all(12),
                    child:
                        SizedBox(width: 140, child: LinearProgressIndicator()),
                  ),
              ]),
            ),
          ),
        ),
      );

  Future<void> _loadExternalModels() async {
    if (_loadingExternal) return;
    setState(() => _loadingExternal = true);
    try {
      final saved = await _projectStore.list();
      if (mounted) {
        setState(() {
          // A project created while refresh was running is already in the shelf.
          _savedProjects = {
            for (final p in _savedProjects) p.id: p,
            for (final p in saved) p.id: p
          }.values.toList();
        });
      }
    } catch (_) {
      if (mounted) _showToast('Lokal loyihalar ro‘yxatini o‘qib bo‘lmadi.');
    }
    try {
      final raw = await _modelsChannel
          .invokeMethod<List<Object?>>('listExternalModels');
      if (!mounted || raw == null) return;
      final items = <_VisualizationProjectItem>[];
      for (final entry in raw) {
        if (entry is! Map) continue;
        final name = entry['name']?.toString() ?? '';
        final path = entry['path']?.toString() ?? '';
        final bytes = (entry['sizeBytes'] as num?)?.toDouble() ?? 0.0;
        if (name.isEmpty || path.isEmpty) continue;
        final lower = name.toLowerCase();
        final isExterior = ![
          'interior',
          'interyer',
          'apartment',
          'bedroom',
          'room',
          'xona',
          'oshxona',
          'mehmonxona',
          'zal',
          'office',
          'ofis',
          'kitchen',
          'living',
          'lobby',
          'salon',
          'hall',
          'showroom',
          'studio',
          'kabinet',
          'cafe',
          'kafe',
          'shop',
          'store',
          'boutique',
          'reception',
          'corridor',
        ].any(lower.contains);
        final isPkg = lower.endsWith('.lumenpkg');
        final mb = (bytes / (1024 * 1024)).toStringAsFixed(1);
        final displayName = name
            .replaceAll(RegExp(r'\.(glb|lumenpkg)$', caseSensitive: false), '')
            .replaceAll('-', ' ')
            .replaceAll('_', ' ')
            .trim();
        items.add(
          _VisualizationProjectItem(
            id: lower == 'modern-apartment-4k.glb' ? 'apartment4k' : path,
            title: displayName.isEmpty ? name : displayName,
            subtitle: isPkg
                ? 'PC Pre-Bake Paket (Tezkor .lumenpkg)'
                : 'Qurilma xotirasidagi 3D GLB sahna',
            category: isExterior ? 'Eksteryer' : 'Interyer 4K',
            sizeLabel: '$mb MB',
            isExterior: isExterior,
            filePath: path,
          ),
        );
      }
      setState(() => _externalProjects = items);
    } catch (_) {
      // External models directory may be empty or unavailable.
    } finally {
      if (mounted) {
        setState(() => _loadingExternal = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final active = _activeProject;
    if (active != null) {
      if (active.project?.isEmpty == true) {
        return _emptyProject(active.project!);
      }
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && mounted) {
            _closeVisualizationProject();
          }
        },
        child: Scaffold(
          body: Stack(
            children: <Widget>[
              Positioned.fill(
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
                        _attachMaterialControls(active, id);
                      })
                      ..create();
                    return controller;
                  },
                ),
              ),
              if (_materialsOpen && _draggingMaterial)
                Positioned.fill(
                  child: DragTarget<VisualizationMaterialPreset>(
                    key: _materialDropKey,
                    onWillAcceptWithDetails: (_) => true,
                    onAcceptWithDetails: _dropMaterial,
                    builder: (_, __, ___) => const SizedBox.expand(),
                  ),
                ),
              if (_libraryOpen && _draggingLibrary)
                Positioned.fill(
                  child: DragTarget<LibraryCatalogItem>(
                    key: _libraryDropKey,
                    onWillAcceptWithDetails: (_) => true,
                    onAcceptWithDetails: _dropLibraryAsset,
                    builder: (_, __, ___) => const SizedBox.expand(),
                  ),
                ),
              Positioned.fill(
                child: SafeArea(
                  minimum: const EdgeInsets.all(12),
                  child: Theme(
                    data: ViewportStyle.overlayTheme(context),
                    child: LayoutBuilder(
                      builder: (context, constraints) => _viewportControls(
                          active,
                          compact: constraints.maxWidth < 820),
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
        for (final saved in _savedProjects) _entry(_savedItem(saved)),
        for (final project in _externalProjects) _entry(project),
        for (final project in _bundledProjects) _entry(project, sample: true),
      ],
      loading: _loadingExternal,
      busy: _projectBusy,
      onCreate: () => unawaited(_createProject()),
      onOpen: () => unawaited(_pickModel()),
      onSettings: () => widget.onSettings(context),
      onRefresh: () => unawaited(_loadExternalModels()),
    );
  }
}
