import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../app/settings/app_settings_model.dart';
import '../../../app/settings/app_settings_presentation.dart';
import '../../../app/settings/app_settings_store.dart';
import '../../../core/presentation/design_system/arvela_brand.dart';
import 'viewport/visualization_material_panel.dart';
import 'viewport/visualization_navigation_controls.dart';
import 'viewport/visualization_presentation_panel.dart';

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
      home: const _VisualizationSamplePage(),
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
    required this.accentColor,
    required this.icon,
    this.assetPath,
    this.filePath,
  });

  final String id;
  final String title;
  final String subtitle;
  final String category;
  final String sizeLabel;
  final bool isExterior;
  final Color accentColor;
  final IconData icon;
  final String? assetPath;
  final String? filePath;

  Map<String, Object> toCreationParams() => <String, Object>{
        'scene': id,
        'isExterior': isExterior,
        if (assetPath != null) 'assetPath': assetPath!,
        if (filePath != null) 'filePath': filePath!,
      };
}

class _VisualizationSamplePage extends StatefulWidget {
  const _VisualizationSamplePage();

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
      id: 'interior',
      title: 'Kvartira (Interyer)',
      subtitle: 'Zamonaviy mehmonxona, TV zona va javonlar',
      category: 'Interyer',
      sizeLabel: '9.6 MB',
      isExterior: false,
      accentColor: Color(0xFF2563EB),
      icon: Icons.living_outlined,
      assetPath: 'assets/visualization/modern_apartment_interior.glb',
    ),
    _VisualizationProjectItem(
      id: 'bedroom',
      title: 'Yotoqxona (Interyer)',
      subtitle: 'Yorug‘ yotoqxona va mebel kompozitsiyasi',
      category: 'Interyer',
      sizeLabel: '1.4 MB',
      isExterior: false,
      accentColor: Color(0xFF7C3AED),
      icon: Icons.bed_outlined,
      assetPath: 'assets/visualization/bedroom_interior.glb',
    ),
    _VisualizationProjectItem(
      id: 'modern_house',
      title: 'Zamonaviy Uy',
      subtitle: 'Kunduzgi yorug‘likdagi zamonaviy villa eksteryeri',
      category: 'Eksteryer',
      sizeLabel: '1.4 MB',
      isExterior: true,
      accentColor: Color(0xFF059669),
      icon: Icons.home_work_outlined,
      assetPath: 'assets/visualization/modern_house.glb',
    ),
    _VisualizationProjectItem(
      id: 'mossgate',
      title: 'Mossgate Bino',
      subtitle: 'Ko‘p qavatli arxitektura va fasad eksteryeri',
      category: 'Eksteryer',
      sizeLabel: '25.0 MB',
      isExterior: true,
      accentColor: Color(0xFFD97706),
      icon: Icons.apartment_outlined,
      assetPath: 'assets/visualization/mossgate_lightweight.glb',
    ),
  ];

  static const MethodChannel _lightingChannel =
      MethodChannel('lumen/visualization_lighting');

  List<_VisualizationProjectItem> _externalProjects =
      const <_VisualizationProjectItem>[];
  _VisualizationProjectItem? _activeProject;
  bool _loadingExternal = false;
  bool _lightingOpen = false;
  bool _presentationOpen = false;
  bool _presentationMode = false;
  bool _exportingVideo = false;
  double _exportProgress = 0.0;
  String _exportResolution = '2k';
  int _exportDuration = 10;
  bool _panMode = false;
  int? _visualizationViewId;
  MethodChannel? _materialChannel;
  bool _materialsOpen = false;
  bool _applyingMaterial = false;
  bool _draggingMaterial = false;
  final _materialDropKey = GlobalKey();
  final _materialShelfKey = GlobalKey();
  String? _materialError;
  List<VisualizationMaterialPreset> _materialPresets = const [];
  VisualizationMaterialSelection? _materialSelection;
  String _lightPreset = 'daylight';
  String _season = 'summer';
  double _sunAzimuth = 215.0;
  double _sunAltitude = 46.0;
  double _exposureBias = 0.0;
  double _cloudCover = 0.45;
  double _skyHaze = 0.40;
  double _skyWarmth = 0.50;
  String _skyTint = 'natural';
  double _buildingLightDensity = 0.45;
  double _buildingLightIntensity = 1.0;
  double _buildingLightWarmth = 0.72;
  bool _lightingInFlight = false;
  bool _lightingPending = false;
  bool _lightingPendingRebake = false;
  bool _lightingPendingInteractive = false;
  bool _backgroundCity = true;
  bool _floorsOpen = false;
  List<String> _floorLabels = const [];
  int? _selectedFloor;
  double _floorExplode = 0.0;
  String _ground = 'site';

  void _openProject(_VisualizationProjectItem project) {
    setState(() {
      _activeProject = project;
      _lightingOpen = false;
      _panMode = false;
      _visualizationViewId = null;
      _materialsOpen = false;
      _materialSelection = null;
      _materialError = null;
      _applyingMaterial = false;
      _draggingMaterial = false;
      _lightPreset = 'daylight';
      _season = 'summer';
      _sunAzimuth = 215.0;
      _sunAltitude = 46.0;
      _exposureBias = 0.0;
      _cloudCover = 0.45;
      _skyHaze = 0.40;
      _skyWarmth = 0.50;
      _skyTint = 'natural';
      _buildingLightDensity = 0.45;
      _buildingLightIntensity = 1.0;
      _buildingLightWarmth = 0.72;
      _backgroundCity = true;
      _floorsOpen = false;
      _floorLabels = const [];
      _selectedFloor = null;
      _floorExplode = 0.0;
      _ground = 'site';
    });
  }

  void _attachMaterialControls(_VisualizationProjectItem project, int viewId) {
    if (!mounted || _activeProject != project) return;
    setState(() => _visualizationViewId = viewId);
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

  Future<void> _toggleMaterials() async {
    final channel = _materialChannel;
    if (channel == null || _applyingMaterial || _draggingMaterial) return;
    final opening = !_materialsOpen;
    try {
      final messages = opening
          ? await channel.invokeListMethod<Map<Object?, Object?>>('catalog')
          : null;
      await channel.invokeMethod<void>('setMode', opening);
      if (!mounted || channel != _materialChannel) return;
      setState(() {
        _materialsOpen = opening;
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
        (Offset.zero & shelf.size).contains(shelf.globalToLocal(details.offset))) {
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
      if (expectedSelection == null || _materialSelection?.id == expectedSelection) {
        if (result != null) {
          _materialSelection = VisualizationMaterialSelection.fromMessage(result);
        } else {
          _materialError = method == 'drop'
              ? 'Bu nuqtada material qo‘llanadigan model yuzasi topilmadi.'
              : 'Bu yuzaga materialni qo‘llab bo‘lmadi.';
        }
      }
    });
  }

  void _closeVisualizationProject() {
    _materialChannel?.setMethodCallHandler(null);
    _materialChannel = null;
    setState(() => _activeProject = null);
  }

  Widget _panControl() {
    return Tooltip(
      message: _panMode ? 'Orbit rejimiga qaytish' : 'Pan rejimini yoqish',
      child: FilledButton.tonalIcon(
        onPressed: _togglePanMode,
        icon: Icon(_panMode ? Icons.threesixty : Icons.pan_tool_outlined),
        label: Text(_panMode ? 'Orbit' : 'Pan'),
        style: FilledButton.styleFrom(
          backgroundColor: const Color(0xCC0F172A),
          foregroundColor: Colors.white,
        ),
      ),
    );
  }

  @override
  void dispose() {
    _materialChannel?.setMethodCallHandler(null);
    super.dispose();
  }

  Future<void> _applyLighting({
    bool reBakeShadows = false,
    bool interactive = false,
  }) async {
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
        <String, Object>{
          'preset': _lightPreset,
          'season': _season,
          'azimuthDegrees': _sunAzimuth,
          'altitudeDegrees': _sunAltitude,
          'exposureBias': _exposureBias,
          'cloudCover': _cloudCover,
          'skyHaze': _skyHaze,
          'skyWarmth': _skyWarmth,
          'skyTint': _skyTint,
          'buildingLightDensity': _buildingLightDensity,
          'buildingLightIntensity': _buildingLightIntensity,
          'buildingLightWarmth': _buildingLightWarmth,
          'reBakeShadows': reBakeShadows,
          'interactive': interactive,
        },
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

  MethodChannel? get _navChannel => _visualizationViewId == null
      ? null
      : MethodChannel('lumen/visualization_navigation/$_visualizationViewId');

  Future<void> _toggleFloors() async {
    if (_floorsOpen) {
      setState(() => _floorsOpen = false);
      return;
    }
    final channel = _navChannel;
    if (channel == null) return;
    try {
      final info = await channel.invokeMapMethod<String, dynamic>('getFloors');
      final labels = (info?['labels'] as List?)?.whereType<String>().toList() ?? const <String>[];
      final sel = (info?['selected'] as num?)?.toInt();
      final exp = (info?['explode'] as num?)?.toDouble() ?? 0.0;
      if (!mounted) return;
      setState(() {
        _materialsOpen = false;
        _floorsOpen = true;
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
          _floorsOpen = false;
          _floorExplode = 0.0;
        });
      }
    } catch (_) {}
  }

  Future<void> _togglePanMode() async {
    final active = _activeProject;
    final next = !_panMode;
    try {
      await _lightingChannel.invokeMethod<void>('setPanMode', next);
      if (mounted && _activeProject == active) {
        setState(() => _panMode = next);
      }
    } on MissingPluginException {
      // The platform view is still opening or has closed.
    }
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
      final res = await channel.invokeMapMethod<String, dynamic>('capturePhoto');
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
      if (!mounted) return;
      final path = res?['path']?.toString();
      final w = res?['width'];
      final h = res?['height'];
      if (path != null) {
        _showToast('Video (${w}x$h) saqlandi: $path');
      }
    } on PlatformException catch (e) {
      if (mounted && e.message != 'Bekor qilindi') {
        _showToast('Video xatosi: ${e.message ?? e.code}');
      }
    } finally {
      if (mounted) {
        setState(() {
          _exportingVideo = false;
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
          _presentationOpen = false;
          _lightingOpen = false;
          _materialsOpen = false;
          _floorsOpen = false;
        }
      });
    } catch (_) {}
  }

  @override
  void initState() {
    super.initState();
    unawaited(_loadExternalModels());
  }

  Future<void> _loadExternalModels() async {
    if (_loadingExternal) return;
    setState(() => _loadingExternal = true);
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
        final isExterior = !lower.contains('interior') &&
            !lower.contains('apartment') &&
            !lower.contains('bedroom') &&
            !lower.contains('room');
        final mb = (bytes / (1024 * 1024)).toStringAsFixed(1);
        final displayName = name
            .replaceAll(RegExp(r'\.glb$', caseSensitive: false), '')
            .replaceAll('-', ' ')
            .replaceAll('_', ' ')
            .trim();
        items.add(
          _VisualizationProjectItem(
            id: lower == 'modern-apartment-4k.glb' ? 'apartment4k' : path,
            title: displayName.isEmpty ? name : displayName,
            subtitle: 'Qurilma xotirasidagi 3D GLB sahna',
            category: isExterior ? 'Eksteryer' : 'Interyer 4K',
            sizeLabel: '$mb MB',
            isExterior: isExterior,
            accentColor:
                isExterior ? const Color(0xFF0F766E) : const Color(0xFF4F46E5),
            icon: isExterior
                ? Icons.location_city_outlined
                : Icons.hd_outlined,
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
              child: AndroidView(
                key: ValueKey<String>(active.id),
                viewType: 'lumen/visualization_sample',
                creationParams: active.toCreationParams(),
                creationParamsCodec: const StandardMessageCodec(),
                onPlatformViewCreated: (id) => _attachMaterialControls(active, id),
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
            Positioned(
              left: 16,
              top: 16,
              child: SafeArea(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    FilledButton.tonalIcon(
                      onPressed: _closeVisualizationProject,
                      icon: const Icon(Icons.arrow_back_rounded, size: 18),
                      label: const Text('Loyihalar'),
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xCC0F172A),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0x990F172A),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        active.title,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Positioned(
              left: 16,
              bottom: 16,
              child: SafeArea(
                child: Column(
                  key: _materialShelfKey,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_materialsOpen) ...[
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxHeight: MediaQuery.sizeOf(context).height * 0.64,
                          maxWidth: MediaQuery.sizeOf(context).width - 32,
                        ),
                        child: VisualizationMaterialPanel(
                          presets: _materialPresets,
                          selection: _materialSelection,
                          applying: _applyingMaterial,
                          onApply: _applyMaterial,
                          onFinish: _adjustMaterialFinish,
                          onDragActivity: _setMaterialDrag,
                          error: _materialError,
                        ),
                      ),
                      const SizedBox(height: 9),
                    ],
                    if (_floorsOpen) ...<Widget>[
                      Container(
                        width: 280,
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: const Color(0xE60F172A),
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: Colors.white12),
                        ),
                        child: _floorLabels.isEmpty
                            ? const Text(
                                'Bu modelda ajratilgan qavatlar yo‘q (alohida bino modelini oching).',
                                style: TextStyle(color: Color(0xFFCBD5E1), fontSize: 12),
                              )
                            : Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  Text(
                                    'Qavatlarni ajratish: ${(_floorExplode * 100).round()}%',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  Slider(
                                    value: _floorExplode,
                                    min: 0.0,
                                    max: 1.0,
                                    onChanged: (v) => unawaited(_setFloorExplode(v)),
                                  ),
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 6,
                                    children: <Widget>[
                                      ChoiceChip(
                                        label: Text(
                                          'Hammasi',
                                          style: TextStyle(
                                            fontSize: 11,
                                            color: _selectedFloor == null ? Colors.white : const Color(0xFFCBD5E1),
                                          ),
                                        ),
                                        selected: _selectedFloor == null,
                                        selectedColor: const Color(0xFF2563EB),
                                        backgroundColor: const Color(0xFF1E293B),
                                        side: BorderSide.none,
                                        onSelected: (_) => unawaited(_selectFloor(null)),
                                      ),
                                      for (int i = 0; i < _floorLabels.length; i++)
                                        ChoiceChip(
                                          label: Text(
                                            _floorLabels[i],
                                            style: TextStyle(
                                              fontSize: 11,
                                              color: _selectedFloor == i ? Colors.white : const Color(0xFFCBD5E1),
                                            ),
                                          ),
                                          selected: _selectedFloor == i,
                                          selectedColor: const Color(0xFF2563EB),
                                          backgroundColor: const Color(0xFF1E293B),
                                          side: BorderSide.none,
                                          onSelected: (_) => unawaited(_selectFloor(i)),
                                        ),
                                    ],
                                  ),
                                  if (_selectedFloor != null) ...<Widget>[
                                    const SizedBox(height: 10),
                                    SizedBox(
                                      width: double.infinity,
                                      child: FilledButton.icon(
                                        onPressed: () => unawaited(_enterSelectedFloor()),
                                        icon: const Icon(Icons.meeting_room_outlined, size: 16),
                                        label: Text('${_floorLabels[_selectedFloor!]} ichiga kirish'),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                      ),
                      const SizedBox(height: 9),
                    ],
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        FilledButton.tonalIcon(
                          onPressed: _toggleMaterials,
                          icon: Icon(_materialsOpen ? Icons.close_rounded : Icons.palette_outlined),
                          label: const Text('Materiallar'),
                          style: FilledButton.styleFrom(
                            backgroundColor: _materialsOpen ? const Color(0xFF176E62) : const Color(0xCC0F172A),
                            foregroundColor: Colors.white,
                          ),
                        ),
                        if (active.isExterior) ...<Widget>[
                          const SizedBox(width: 8),
                          FilledButton.tonalIcon(
                            onPressed: () => unawaited(_toggleFloors()),
                            icon: Icon(_floorsOpen ? Icons.close_rounded : Icons.layers_outlined),
                            label: const Text('Qavatlar'),
                            style: FilledButton.styleFrom(
                              backgroundColor: _floorsOpen ? const Color(0xFF2563EB) : const Color(0xCC0F172A),
                              foregroundColor: Colors.white,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ),
            if (!_presentationMode) ...<Widget>[
            Positioned(
              right: 16,
              bottom: 16,
              child: SafeArea(
                child: _visualizationViewId == null
                    ? _panControl()
                    : VisualizationNavigationControls(
                        key: ValueKey<int>(_visualizationViewId!),
                        viewId: _visualizationViewId!,
                        panControl: _panControl(),
                        onExportProgress: (p) {
                          if (mounted) setState(() => _exportProgress = p);
                        },
                        onPresentationChanged: (active) {
                          if (mounted) setState(() => _presentationMode = active);
                        },
                      ),
              ),
            ),
            Positioned(
              right: 16,
              top: 16,
              bottom: 16,
              child: SafeArea(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: <Widget>[
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        FilledButton.tonalIcon(
                          onPressed: () => setState(() {
                            _presentationOpen = !_presentationOpen;
                            if (_presentationOpen) _lightingOpen = false;
                          }),
                          icon: Icon(
                            _presentationOpen
                                ? Icons.close_rounded
                                : Icons.movie_creation_outlined,
                            size: 18,
                          ),
                          label: const Text('Taqdimot'),
                          style: FilledButton.styleFrom(
                            backgroundColor: _presentationOpen
                                ? const Color(0xFF2563EB)
                                : const Color(0xCC0F172A),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton.tonalIcon(
                          onPressed: () => setState(() {
                            _lightingOpen = !_lightingOpen;
                            if (_lightingOpen) _presentationOpen = false;
                          }),
                          icon: Icon(
                            _lightingOpen
                                ? Icons.close_rounded
                                : Icons.wb_sunny_outlined,
                            size: 18,
                          ),
                          label: const Text('Yorug‘liklar'),
                          style: FilledButton.styleFrom(
                            backgroundColor: _lightingOpen
                                ? const Color(0xFF2563EB)
                                : const Color(0xCC0F172A),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (_presentationOpen) ...<Widget>[
                      const SizedBox(height: 10),
                      VisualizationPresentationPanel(
                        resolution: _exportResolution,
                        durationSeconds: _exportDuration,
                        exporting: _exportingVideo,
                        exportProgress: _exportProgress,
                        presentationMode: _presentationMode,
                        onResolutionChanged: (r) =>
                            setState(() => _exportResolution = r),
                        onDurationChanged: (d) =>
                            setState(() => _exportDuration = d),
                        onCapturePhoto: () => unawaited(_capturePhoto()),
                        onExportVideo: () => unawaited(_exportVideo()),
                        onCancelExport: () => unawaited(_cancelExport()),
                        onTogglePresentation: () =>
                            unawaited(_togglePresentation()),
                      ),
                    ],
                    if (_lightingOpen) ...<Widget>[
                      const SizedBox(height: 10),
                      Flexible(child: Container(
                        width: 280,
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: const Color(0xE60F172A),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.14),
                          ),
                        ),
                        child: ListView(
                          shrinkWrap: true,
                          padding: EdgeInsets.zero,
                          children: <Widget>[
                            const Text(
                              'Fasl',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: <(String, String, double)>[
                                ('spring', 'Bahor', 42.0),
                                ('summer', 'Yoz', 56.0),
                                ('autumn', 'Kuz', 28.0),
                                ('winter', 'Qish', 20.0),
                              ].map(((String, String, double) entry) {
                                final selected = _season == entry.$1;
                                return ChoiceChip(
                                  label: Text(
                                    entry.$2,
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: selected
                                          ? Colors.white
                                          : const Color(0xFFCBD5E1),
                                    ),
                                  ),
                                  selected: selected,
                                  selectedColor: const Color(0xFF059669),
                                  backgroundColor: const Color(0xFF1E293B),
                                  side: BorderSide.none,
                                  onSelected: (_) {
                                    setState(() {
                                      _season = entry.$1;
                                      _sunAltitude = entry.$3;
                                    });
                                    unawaited(_applyLighting(reBakeShadows: true));
                                  },
                                );
                              }).toList(growable: false),
                            ),
                            const SizedBox(height: 10),
                            const Text(
                              'Yorug‘lik rejimi',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: <(String, String)>[
                                ('daylight', 'Kunduz'),
                                ('golden', 'Oltin soat'),
                                ('studio', 'Studiya'),
                                ('evening', 'Kechki'),
                                ('night', 'Tun'),
                              ].map(((String, String) entry) {
                                final selected = _lightPreset == entry.$1;
                                return ChoiceChip(
                                  label: Text(
                                    entry.$2,
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: selected
                                          ? Colors.white
                                          : const Color(0xFFCBD5E1),
                                    ),
                                  ),
                                  selected: selected,
                                  selectedColor: const Color(0xFF2563EB),
                                  backgroundColor: const Color(0xFF1E293B),
                                  side: BorderSide.none,
                                  onSelected: (_) {
                                    setState(() {
                                      _lightPreset = entry.$1;
                                      if (active.isExterior) {
                                        _sunAltitude = switch (entry.$1) {
                                          'golden' => 7.0,
                                          'evening' => -3.5,
                                          'night' => -10.5,
                                          'studio' => 56.0,
                                          _ => 46.0,
                                        };
                                      }
                                    });
                                    unawaited(_applyLighting(reBakeShadows: true));
                                  },
                                );
                              }).toList(growable: false),
                            ),
                            const SizedBox(height: 10),
                            Text(
                              'Quyosh burchagi: ${_sunAzimuth.round()}°',
                              style: const TextStyle(
                                color: Color(0xFFCBD5E1),
                                fontSize: 11,
                              ),
                            ),
                            Slider(
                              value: _sunAzimuth,
                              min: 0,
                              max: 360,
                              onChanged: (v) {
                                setState(() => _sunAzimuth = v);
                                unawaited(_applyLighting(interactive: true));
                              },
                              onChangeEnd: (_) =>
                                  unawaited(_applyLighting(reBakeShadows: true)),
                            ),
                            Text(
                              'Quyosh balandligi: ${_sunAltitude.round()}°',
                              style: const TextStyle(
                                color: Color(0xFFCBD5E1),
                                fontSize: 11,
                              ),
                            ),
                            Slider(
                              value: _sunAltitude,
                              min: active.isExterior ? -12 : 12,
                              max: 78,
                              onChanged: (v) {
                                setState(() => _sunAltitude = v);
                                unawaited(_applyLighting(interactive: true));
                              },
                              onChangeEnd: (_) =>
                                  unawaited(_applyLighting(reBakeShadows: true)),
                            ),
                            Text(
                              'Yorug‘lik kuchi (EV): ${_exposureBias >= 0 ? '+' : ''}${_exposureBias.toStringAsFixed(1)}',
                              style: const TextStyle(
                                color: Color(0xFFCBD5E1),
                                fontSize: 11,
                              ),
                            ),
                            Slider(
                              value: _exposureBias,
                              min: -1.5,
                              max: 1.5,
                              onChanged: (v) {
                                setState(() => _exposureBias = v);
                                unawaited(_applyLighting(interactive: true));
                              },
                              onChangeEnd: (_) => unawaited(_applyLighting()),
                            ),
                            if (active.isExterior) ...<Widget>[
                              Text(
                                'Bulutlar: ${(_cloudCover * 100).round()}%',
                                style: const TextStyle(
                                  color: Color(0xFFCBD5E1),
                                  fontSize: 11,
                                ),
                              ),
                              Slider(
                                value: _cloudCover,
                                min: 0.0,
                                max: 1.0,
                                onChanged: (v) {
                                  setState(() => _cloudCover = v);
                                  unawaited(_applyLighting(interactive: true));
                                },
                                onChangeEnd: (_) => unawaited(_applyLighting()),
                              ),
                              Text(
                                'Ufq tumani (Haze): ${(_skyHaze * 100).round()}%',
                                style: const TextStyle(
                                  color: Color(0xFFCBD5E1),
                                  fontSize: 11,
                                ),
                              ),
                              Slider(
                                value: _skyHaze,
                                min: 0.0,
                                max: 1.0,
                                onChanged: (v) {
                                  setState(() => _skyHaze = v);
                                  unawaited(_applyLighting(interactive: true));
                                },
                                onChangeEnd: (_) => unawaited(_applyLighting()),
                              ),
                              Text(
                                'Osmon iliqligi: ${(_skyWarmth * 100).round()}%',
                                style: const TextStyle(
                                  color: Color(0xFFCBD5E1),
                                  fontSize: 11,
                                ),
                              ),
                              Slider(
                                value: _skyWarmth,
                                min: 0.0,
                                max: 1.0,
                                onChanged: (v) {
                                  setState(() => _skyWarmth = v);
                                  unawaited(_applyLighting(interactive: true));
                                },
                                onChangeEnd: (_) => unawaited(_applyLighting()),
                              ),
                              const Text(
                                'Osmon tusi (Archviz)',
                                style: TextStyle(
                                  color: Color(0xFFCBD5E1),
                                  fontSize: 11,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: <(String, String)>[
                                  ('natural', 'Tabiiy'),
                                  ('rose', 'Pushti'),
                                  ('peach', 'Shaftoli'),
                                  ('lavender', 'Binafsha'),
                                  ('cyan', 'Moviy'),
                                ].map(((String, String) entry) {
                                  final selected = _skyTint == entry.$1;
                                  return ChoiceChip(
                                    label: Text(
                                      entry.$2,
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: selected
                                            ? Colors.white
                                            : const Color(0xFFCBD5E1),
                                      ),
                                    ),
                                    selected: selected,
                                    selectedColor: const Color(0xFF7C3AED),
                                    backgroundColor: const Color(0xFF1E293B),
                                    side: BorderSide.none,
                                    onSelected: (_) {
                                      setState(() => _skyTint = entry.$1);
                                      unawaited(_applyLighting());
                                    },
                                  );
                                }).toList(growable: false),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                'Bino chiroqlari soni: ${(_buildingLightDensity * 100).round()}%',
                                style: const TextStyle(
                                  color: Color(0xFFCBD5E1),
                                  fontSize: 11,
                                ),
                              ),
                              Slider(
                                value: _buildingLightDensity,
                                min: 0.0,
                                max: 1.0,
                                onChanged: (v) {
                                  setState(() => _buildingLightDensity = v);
                                  unawaited(_applyLighting(interactive: true));
                                },
                                onChangeEnd: (_) => unawaited(_applyLighting()),
                              ),
                              Text(
                                'Chiroqlar kuchi: ${(_buildingLightIntensity * 100).round()}%',
                                style: const TextStyle(
                                  color: Color(0xFFCBD5E1),
                                  fontSize: 11,
                                ),
                              ),
                              Slider(
                                value: _buildingLightIntensity,
                                min: 0.0,
                                max: 2.0,
                                onChanged: (v) {
                                  setState(() => _buildingLightIntensity = v);
                                  unawaited(_applyLighting(interactive: true));
                                },
                                onChangeEnd: (_) => unawaited(_applyLighting()),
                              ),
                              Text(
                                'Chiroq iliqligi: ${(_buildingLightWarmth * 100).round()}%',
                                style: const TextStyle(
                                  color: Color(0xFFCBD5E1),
                                  fontSize: 11,
                                ),
                              ),
                              Slider(
                                value: _buildingLightWarmth,
                                min: 0.0,
                                max: 1.0,
                                onChanged: (v) {
                                  setState(() => _buildingLightWarmth = v);
                                  unawaited(_applyLighting(interactive: true));
                                },
                                onChangeEnd: (_) => unawaited(_applyLighting()),
                              ),
                              DropdownButton<String>(
                                isExpanded: true,
                                dropdownColor: const Color(0xFF1E293B),
                                style: const TextStyle(color: Colors.white),
                                value: _ground,
                                items: const <DropdownMenuItem<String>>[
                                  DropdownMenuItem(
                                    value: 'site',
                                    child: Text('Ko‘cha, trotuar va maysazor'),
                                  ),
                                  DropdownMenuItem(
                                    value: 'grass',
                                    child: Text('Maysazor'),
                                  ),
                                  DropdownMenuItem(
                                    value: 'sand',
                                    child: Text('Qum'),
                                  ),
                                ],
                                onChanged: (surface) {
                                  if (surface == null) return;
                                  setState(() => _ground = surface);
                                  unawaited(_applyGround(surface));
                                },
                              ),
                              SwitchListTile.adaptive(
                                contentPadding: EdgeInsets.zero,
                                dense: true,
                                title: const Text(
                                  'Orqa fon shahri',
                                  style: TextStyle(
                                    color: Color(0xFFCBD5E1),
                                    fontSize: 11,
                                  ),
                                ),
                                value: _backgroundCity,
                                onChanged: (enabled) {
                                  setState(() => _backgroundCity = enabled);
                                  unawaited(_applyBackgroundCity(enabled));
                                },
                              ),
                            ],
                          ],
                        ),
                      )),
                    ],
                  ],
                ),
              ),
            ),
            ],
            if (_presentationMode)
              Positioned(
                left: 0,
                right: 0,
                bottom: 20,
                child: SafeArea(
                  child: Center(
                    child: FilledButton.tonalIcon(
                      onPressed: () => unawaited(_togglePresentation()),
                      icon: const Icon(Icons.stop_rounded, size: 18),
                      label: const Text('Prezentatsiyani to‘xtatish'),
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xCC0F172A),
                        foregroundColor: Colors.white,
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

    final allProjects = <_VisualizationProjectItem>[
      ..._bundledProjects,
      ..._externalProjects,
    ];

    return Scaffold(
      backgroundColor: const Color(0xFF0F172A),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(28, 22, 28, 12),
              child: Row(
                children: <Widget>[
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: <Color>[Color(0xFF38BDF8), Color(0xFF2563EB)],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(
                      Icons.view_in_ar_rounded,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(width: 14),
                  const Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        'LUMEN',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 3,
                        ),
                      ),
                      Text(
                        'Barcha 3D interyer va eksteryer loyihalar',
                        style: TextStyle(
                          color: Color(0xFF94A3B8),
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                  const Spacer(),
                  IconButton(
                    tooltip: 'Tashqi modellarni yangilash',
                    onPressed: _loadingExternal ? null : _loadExternalModels,
                    icon: _loadingExternal
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white70,
                            ),
                          )
                        : const Icon(
                            Icons.refresh_rounded,
                            color: Colors.white70,
                          ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: GridView.builder(
                padding: const EdgeInsets.fromLTRB(28, 8, 28, 28),
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 340,
                  mainAxisSpacing: 18,
                  crossAxisSpacing: 18,
                  childAspectRatio: 1.25,
                ),
                itemCount: allProjects.length,
                itemBuilder: (context, index) {
                  final project = allProjects[index];
                  return Material(
                    color: const Color(0xFF1E293B),
                    borderRadius: BorderRadius.circular(18),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => _openProject(project),
                      child: Container(
                        decoration: BoxDecoration(
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.08),
                          ),
                          borderRadius: BorderRadius.circular(18),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Expanded(
                              flex: 5,
                              child: Container(
                                width: double.infinity,
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    colors: <Color>[
                                      project.accentColor.withValues(alpha: 0.85),
                                      const Color(0xFF0F172A),
                                    ],
                                    begin: Alignment.topLeft,
                                    end: Alignment.bottomRight,
                                  ),
                                ),
                                child: Stack(
                                  children: <Widget>[
                                    Center(
                                      child: Icon(
                                        project.icon,
                                        size: 52,
                                        color: Colors.white.withValues(alpha: 0.9),
                                      ),
                                    ),
                                    Positioned(
                                      top: 12,
                                      left: 12,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 4,
                                        ),
                                        decoration: BoxDecoration(
                                          color: Colors.black.withValues(alpha: 0.45),
                                          borderRadius: BorderRadius.circular(20),
                                        ),
                                        child: Text(
                                          project.category,
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 11,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                    ),
                                    Positioned(
                                      top: 12,
                                      right: 12,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 4,
                                        ),
                                        decoration: BoxDecoration(
                                          color: Colors.white.withValues(alpha: 0.16),
                                          borderRadius: BorderRadius.circular(12),
                                        ),
                                        child: Text(
                                          project.sizeLabel,
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 11,
                                            fontWeight: FontWeight.w500,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            Expanded(
                              flex: 4,
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: <Widget>[
                                    Text(
                                      project.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 16,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      project.subtitle,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Color(0xFF94A3B8),
                                        fontSize: 12,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

