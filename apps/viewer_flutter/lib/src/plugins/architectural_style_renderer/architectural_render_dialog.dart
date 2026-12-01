import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../app/settings/app_settings_model.dart';
import '../../core/application/render_scene/render_scene_models.dart';
import '../../features/viewer/presentation/viewport/render_scene_viewport_types.dart';
import 'architectural_drawing_renderer.dart';
import 'architectural_render_mode.dart';
import 'architectural_style_controller.dart';
import 'render_image_export_service.dart';

/// Interactive modal dialog displaying the high-quality architectural drawing render.
///
/// Provides live style adjustments (Chizma, Blueprint, Clay, Shaded), edge width,
/// and instant saving to device storage as a high-resolution PNG.
class ArchitecturalRenderDialog extends StatefulWidget {
  const ArchitecturalRenderDialog({
    super.key,
    required this.scene,
    required this.camera,
    required this.controller,
    this.projectName = 'BIM Loyiha',
    this.cameraLabel = 'Kamera 1',
    this.exportService = const RenderImageExportService(),
    this.drawingRenderer = const ArchitecturalDrawingRenderer(),
    this.orbitProjectionStyle = RenderSceneOrbitProjectionStyle.perspective,
    this.viewportSize,
    this.displayStyle,
    this.appSettings,
    this.shadowsEnabled,
    this.visibleKinds,
  });

  final RenderScene scene;
  final RenderSceneCameraState camera;
  final ArchitecturalStyleController controller;
  final String projectName;
  final String cameraLabel;
  final RenderImageExportService exportService;
  final ArchitecturalDrawingRenderer drawingRenderer;
  final RenderSceneOrbitProjectionStyle orbitProjectionStyle;
  final Size? viewportSize;
  final RenderSceneDisplayStyle? displayStyle;
  final ViewerAppSettings? appSettings;
  final bool? shadowsEnabled;
  final Set<String>? visibleKinds;

  static Future<void> show({
    required BuildContext context,
    required RenderScene scene,
    required RenderSceneCameraState camera,
    required ArchitecturalStyleController controller,
    String projectName = 'BIM Loyiha',
    String cameraLabel = 'Kamera 1',
    RenderSceneOrbitProjectionStyle orbitProjectionStyle =
        RenderSceneOrbitProjectionStyle.perspective,
    Size? viewportSize,
    RenderSceneDisplayStyle? displayStyle,
    ViewerAppSettings? appSettings,
    bool? shadowsEnabled,
    Set<String>? visibleKinds,
  }) {
    return showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (context) => Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: 1040,
          height: 720,
          child: ArchitecturalRenderDialog(
            scene: scene,
            camera: camera,
            controller: controller,
            projectName: projectName,
            cameraLabel: cameraLabel,
            orbitProjectionStyle: orbitProjectionStyle,
            viewportSize: viewportSize,
            displayStyle: displayStyle,
            appSettings: appSettings,
            shadowsEnabled: shadowsEnabled,
            visibleKinds: visibleKinds,
          ),
        ),
      ),
    );
  }

  @override
  State<ArchitecturalRenderDialog> createState() =>
      _ArchitecturalRenderDialogState();
}

enum _RenderPreset {
  hiddenLine('Chizma (CAD)', Icons.draw_outlined),
  blueprint('Moviy (Blueprint)', Icons.architecture_outlined),
  clay('Gips (Clay)', Icons.view_in_ar_outlined),
  shaded('Rangli Shaded', Icons.palette_outlined),
  dark('Qora chizma', Icons.dark_mode_outlined),
  depthAi('Depth (AI)', Icons.layers_outlined),
  normalAi('Normal (AI)', Icons.gradient_outlined),
  edgeAi('Kontur (Edge AI)', Icons.polyline_outlined);

  const _RenderPreset(this.label, this.icon);
  final String label;
  final IconData icon;
}

class RenderResolutionOption {
  const RenderResolutionOption({
    required this.id,
    required this.label,
    required this.size,
  });

  final String id;
  final String label;
  final Size size;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is RenderResolutionOption &&
          other.id == id &&
          other.size == size;

  @override
  int get hashCode => Object.hash(id, size);
}

class _ArchitecturalRenderDialogState extends State<ArchitecturalRenderDialog> {
  Uint8List? _renderedBytes;
  bool _isRendering = false;
  String? _errorMessage;
  late ArchitecturalStyleOptions _options;
  late RenderSceneOrbitProjectionStyle _projectionStyle;
  late List<RenderResolutionOption> _resolutions;
  late RenderResolutionOption _activeResolution;
  _RenderPreset _activePreset = _RenderPreset.shaded;
  bool _isSaving = false;
  Timer? _debounceTimer;

  @override
  void initState() {
    super.initState();
    _options = widget.controller.options;
    _projectionStyle = widget.orbitProjectionStyle;

    final vp = widget.viewportSize;
    if (vp != null && vp.width > 50 && vp.height > 50) {
      final aspect = vp.width / vp.height;
      _resolutions = [
        RenderResolutionOption(
          id: 'viewport',
          label: 'Viewport (100%)',
          size: Size(vp.width.roundToDouble(), vp.height.roundToDouble()),
        ),
        RenderResolutionOption(
          id: 'viewport_2x',
          label: 'Viewport Retina (2x)',
          size: Size((vp.width * 2).roundToDouble(), (vp.height * 2).roundToDouble()),
        ),
        RenderResolutionOption(
          id: 'fhd',
          label: 'Standart (1080p)',
          size: Size((1080.0 * aspect).roundToDouble(), 1080.0),
        ),
        RenderResolutionOption(
          id: 'twoK',
          label: '2K QHD (1440p)',
          size: Size((1440.0 * aspect).roundToDouble(), 1440.0),
        ),
        RenderResolutionOption(
          id: 'fourK',
          label: '4K UHD (2160p)',
          size: Size((2160.0 * aspect).roundToDouble(), 2160.0),
        ),
      ];
      _activeResolution = _resolutions[0];
    } else {
      _resolutions = const [
        RenderResolutionOption(
          id: 'fhd',
          label: 'Full HD (1080p)',
          size: Size(1920, 1080),
        ),
        RenderResolutionOption(
          id: 'twoK',
          label: '2K QHD (1440p)',
          size: Size(2560, 1440),
        ),
        RenderResolutionOption(
          id: 'fourK',
          label: '4K UHD (2160p)',
          size: Size(3840, 2160),
        ),
      ];
      _activeResolution = _resolutions[1];
    }

    final app = widget.appSettings;
    final initialShowEdges = app != null ? app.edgeLineStyle != 'off' : true;
    final initialSketchy = app?.edgeLineStyle == 'sketchy';
    final initialEdgeWidth =
        app != null ? (app.edgeLineWidthPx * 1.4).clamp(0.6, 3.0) : 1.15;
    _options = _options.copyWith(
      castShadows: widget.shadowsEnabled ?? app?.dynamicShadows ?? _options.castShadows,
      lightAzimuthDegrees: app?.sunAzimuthDegrees ?? _options.lightAzimuthDegrees,
      lightElevationDegrees:
          app?.sunAltitudeDegrees ?? _options.lightElevationDegrees,
      shadowIntensity: app?.shadowIntensity ?? _options.shadowIntensity,
      showEdges: initialShowEdges,
      sketchyEdges: initialSketchy,
      edgeWidth: initialEdgeWidth,
    );

    final style = widget.displayStyle;
    if (style == RenderSceneDisplayStyle.wireframe) {
      _activePreset = _RenderPreset.hiddenLine;
      _options = _options.copyWith(
        mode: ArchitecturalRenderMode.hiddenLine,
        showEdges: true,
      );
    } else if (style == RenderSceneDisplayStyle.shaded ||
        style == RenderSceneDisplayStyle.solid) {
      _activePreset = _RenderPreset.shaded;
      _options = _options.copyWith(
        mode: ArchitecturalRenderMode.shadedWithEdges,
        ambientOcclusionIntensity: 0.25,
      );
    } else if (_options.clayTone == ClayTone.blueprintCyan) {
      _activePreset = _RenderPreset.blueprint;
    } else if (_options.mode == ArchitecturalRenderMode.clay) {
      if (_options.clayTone == ClayTone.graphite) {
        _activePreset = _RenderPreset.dark;
      } else {
        _activePreset = _RenderPreset.clay;
      }
    } else if (_options.mode == ArchitecturalRenderMode.shadedWithEdges) {
      _activePreset = _RenderPreset.shaded;
    } else {
      _activePreset = _RenderPreset.shaded;
      _options = _options.copyWith(
        mode: ArchitecturalRenderMode.shadedWithEdges,
        showEdges: true,
        edgeWidth: 1.15,
        ambientOcclusionIntensity: 0.25,
      );
    }

    _renderCurrent();
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    super.dispose();
  }

  void _applyPreset(_RenderPreset preset) {
    if (_activePreset == preset) return;
    setState(() {
      _activePreset = preset;
      switch (preset) {
        case _RenderPreset.hiddenLine:
          _options = _options.copyWith(
            mode: ArchitecturalRenderMode.hiddenLine,
            clayTone: ClayTone.warmPlaster,
            paperColor: const Color(0xFFFAFAFA),
            inkEdgeColor: const Color(0xFF0F172A),
            showEdges: true,
            edgeWidth: 1.25,
            ambientOcclusionIntensity: 0.15,
          );
        case _RenderPreset.blueprint:
          _options = _options.copyWith(
            mode: ArchitecturalRenderMode.hiddenLine,
            clayTone: ClayTone.blueprintCyan,
            paperColor: const Color(0xFF0C2146),
            inkEdgeColor: const Color(0xFFE0F2FE),
            showEdges: true,
            edgeWidth: 1.35,
            ambientOcclusionIntensity: 0.25,
          );
        case _RenderPreset.clay:
          _options = _options.copyWith(
            mode: ArchitecturalRenderMode.clay,
            clayTone: ClayTone.warmPlaster,
            showEdges: true,
            edgeWidth: 1.25,
            ambientOcclusionIntensity: 0.40,
          );
        case _RenderPreset.shaded:
          _options = _options.copyWith(
            mode: ArchitecturalRenderMode.shadedWithEdges,
            showEdges: true,
            edgeWidth: 1.15,
            ambientOcclusionIntensity: 0.25,
          );
        case _RenderPreset.dark:
          _options = _options.copyWith(
            mode: ArchitecturalRenderMode.clay,
            clayTone: ClayTone.graphite,
            showEdges: true,
            edgeWidth: 1.30,
            ambientOcclusionIntensity: 0.35,
          );
        case _RenderPreset.depthAi:
        case _RenderPreset.normalAi:
          _options = _options.copyWith(
            mode: ArchitecturalRenderMode.clay,
            clayTone: ClayTone.warmPlaster,
            showEdges: false,
          );
        case _RenderPreset.edgeAi:
          _options = _options.copyWith(
            mode: ArchitecturalRenderMode.hiddenLine,
            showEdges: true,
          );
      }
    });

    widget.controller.updateOptions(_options);
    _scheduleRender();
  }

  void _setProjectionStyle(RenderSceneOrbitProjectionStyle style) {
    if (_projectionStyle == style) return;
    setState(() {
      _projectionStyle = style;
    });
    _scheduleRender();
  }

  void _setResolution(RenderResolutionOption resolution) {
    if (_activeResolution == resolution) return;
    setState(() {
      _activeResolution = resolution;
    });
    _scheduleRender();
  }

  void _scheduleRender() {
    _debounceTimer?.cancel();
    _debounceTimer = Timer(const Duration(milliseconds: 90), _renderCurrent);
  }

  Future<void> _renderCurrent() async {
    if (!mounted) return;
    setState(() {
      _isRendering = true;
      _errorMessage = null;
    });

    try {
      final Uint8List bytes;
      if (_activePreset == _RenderPreset.depthAi ||
          _activePreset == _RenderPreset.normalAi ||
          _activePreset == _RenderPreset.edgeAi) {
        final result = await widget.drawingRenderer.renderResult(
          scene: widget.scene,
          camera: widget.camera,
          options: _options,
          targetSize: _activeResolution.size,
          orbitProjectionStyle: _projectionStyle,
          visibleKinds: widget.visibleKinds,
        );
        bytes = switch (_activePreset) {
          _RenderPreset.normalAi => await result.toNormalPngBytes(),
          _RenderPreset.edgeAi => await result.toEdgePngBytes(),
          _ => await result.toDepthPngBytes(),
        };
      } else {
        bytes = await widget.drawingRenderer.renderToPngBytes(
          scene: widget.scene,
          camera: widget.camera,
          options: _options,
          targetSize: _activeResolution.size,
          orbitProjectionStyle: _projectionStyle,
          projectName: widget.projectName,
          cameraLabel: widget.cameraLabel,
          visibleKinds: widget.visibleKinds,
        );
      }

      if (!mounted) return;
      setState(() {
        _renderedBytes = bytes;
        _isRendering = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = e.toString();
        _isRendering = false;
      });
    }
  }

  Future<void> _saveRenderImage() async {
    if (_renderedBytes == null || _isSaving) return;

    setState(() => _isSaving = true);
    try {
      final timeStamp = DateTime.now().millisecondsSinceEpoch;
      final cleanName = widget.cameraLabel.replaceAll(' ', '_').toLowerCase();
      final suggestedName = 'render_${cleanName}_$timeStamp.png';

      final savedPath = await widget.exportService.saveImageFile(
        suggestedName: suggestedName,
        bytes: _renderedBytes!,
      );

      if (!mounted) return;
      if (savedPath != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: const Color(0xFF15803D),
            content: Row(
              children: [
                const Icon(Icons.check_circle_outline, color: Colors.white),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Render saqlandi: $suggestedName',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
            duration: const Duration(seconds: 3),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Theme.of(context).colorScheme.error,
          content: Text('Saqlashda xatolik: $e'),
        ),
      );
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Scaffold(
      resizeToAvoidBottomInset: false,
      backgroundColor: colorScheme.surface,
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.auto_awesome, size: 20),
                const SizedBox(width: 8),
                Text(
                  'Arxitektura Chizma Renderi',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            Text(
              '${widget.projectName} • ${widget.cameraLabel} • ${_activeResolution.size.width.toInt()}×${_activeResolution.size.height.toInt()} (${_activeResolution.label})',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Yopish va kameraga qaytish',
            icon: const Icon(Icons.close),
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
        elevation: 0,
        scrolledUnderElevation: 1,
      ),
      body: Row(
        children: [
          // Left: Rendered Image Viewport
          Expanded(
            flex: 7,
            child: Container(
              color: colorScheme.surfaceContainerLowest,
              child: Stack(
                fit: StackFit.expand,
                alignment: Alignment.center,
                children: [
                  if (_renderedBytes != null)
                    InteractiveViewer(
                      maxScale: 4.0,
                      minScale: 0.5,
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: Image.memory(
                              _renderedBytes!,
                              fit: BoxFit.contain,
                              filterQuality: FilterQuality.high,
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (_isRendering)
                    Container(
                      color: Colors.black.withValues(alpha: 0.15),
                      child: Center(
                        child: Card(
                          elevation: 4,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 16, vertical: 12),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2.2),
                                ),
                                const SizedBox(width: 12),
                                Flexible(
                                  child: Text(
                                    'Chizma renderi tayyorlanmoqda...',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w600,
                                      color: colorScheme.onSurface,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (_errorMessage != null)
                    Center(
                      child: Card(
                        color: colorScheme.errorContainer,
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Text(
                            'Renderlashda xatolik: $_errorMessage',
                            style: TextStyle(color: colorScheme.onErrorContainer),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),

          // Right: Render Settings & Quick Adjustments
          Container(
            width: 320,
            decoration: BoxDecoration(
              border: Border(
                left: BorderSide(color: colorScheme.outlineVariant),
              ),
              color: colorScheme.surface,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Kamera Proyeksiyasi',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 8),
                        SegmentedButton<RenderSceneOrbitProjectionStyle>(
                          segments: const [
                            ButtonSegment(
                              value: RenderSceneOrbitProjectionStyle.perspective,
                              label: Text('Perspektiv', style: TextStyle(fontSize: 12)),
                              icon: Icon(Icons.camera_alt_outlined, size: 16),
                            ),
                            ButtonSegment(
                              value: RenderSceneOrbitProjectionStyle.orthographic,
                              label: Text('Ortografik', style: TextStyle(fontSize: 12)),
                              icon: Icon(Icons.view_in_ar_outlined, size: 16),
                            ),
                          ],
                          selected: {_projectionStyle},
                          onSelectionChanged: (set) {
                            if (set.isNotEmpty) _setProjectionStyle(set.first);
                          },
                        ),
                        const Divider(height: 28),

                        // Style Dropdown
                        Text(
                          'Render Uslubi',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 8),
                        DropdownButtonFormField<_RenderPreset>(
                          value: _activePreset,
                          isDense: true,
                          isExpanded: true,
                          decoration: InputDecoration(
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                          items: _RenderPreset.values.map((preset) {
                            return DropdownMenuItem<_RenderPreset>(
                              value: preset,
                              child: Row(
                                children: [
                                  Icon(preset.icon, size: 18),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      preset.label,
                                      style: const TextStyle(fontSize: 13),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ),
                            );
                          }).toList(),
                          onChanged: (preset) {
                            if (preset != null) _applyPreset(preset);
                          },
                        ),
                        const SizedBox(height: 16),

                        // Resolution Dropdown
                        Text(
                          'Render Sifati (Rezolyutsiya)',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 8),
                        DropdownButtonFormField<RenderResolutionOption>(
                          value: _activeResolution,
                          isDense: true,
                          isExpanded: true,
                          decoration: InputDecoration(
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                          items: _resolutions.map((res) {
                            return DropdownMenuItem<RenderResolutionOption>(
                              value: res,
                              child: Row(
                                children: [
                                  const Icon(Icons.high_quality_outlined, size: 18),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      res.label,
                                      style: const TextStyle(fontSize: 13),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    '${res.size.width.toInt()}×${res.size.height.toInt()}',
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: colorScheme.outline,
                                    ),
                                  ),
                                ],
                              ),
                            );
                          }).toList(),
                          onChanged: (res) {
                            if (res != null) _setResolution(res);
                          },
                        ),
                        const Divider(height: 28),

                        // Line Width Slider
                        Text(
                          'Chiziq qalinligi',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Row(
                          children: [
                            Expanded(
                              child: Slider(
                                value: _options.edgeWidth,
                                min: 0.6,
                                max: 3.0,
                                divisions: 12,
                                label:
                                    '${_options.edgeWidth.toStringAsFixed(1)}px',
                                onChanged: (val) {
                                  setState(() {
                                    _options = _options.copyWith(edgeWidth: val);
                                  });
                                  widget.controller.updateOptions(_options);
                                  _scheduleRender();
                                },
                              ),
                            ),
                            Text(
                              '${_options.edgeWidth.toStringAsFixed(1)}px',
                              style: const TextStyle(
                                fontFamily: 'monospace',
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),

                        // Edge Toggles
                        SwitchListTile.adaptive(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          value: _options.showEdges,
                          title: const Text('Burchak chiziqlari',
                              style: TextStyle(
                                  fontSize: 13, fontWeight: FontWeight.w600)),
                          onChanged: (val) {
                            setState(() {
                              _options = _options.copyWith(showEdges: val);
                            });
                            widget.controller.updateOptions(_options);
                            _scheduleRender();
                          },
                        ),
                        if (_options.showEdges)
                          SwitchListTile.adaptive(
                            contentPadding: EdgeInsets.zero,
                            dense: true,
                            value: _options.sketchyEdges,
                            title: const Text('Qo‘lda chizilgan (Sketchy)',
                                style: TextStyle(
                                    fontSize: 13, fontWeight: FontWeight.w600)),
                            onChanged: (val) {
                              setState(() {
                                _options =
                                    _options.copyWith(sketchyEdges: val);
                              });
                              widget.controller.updateOptions(_options);
                              _scheduleRender();
                            },
                          ),
                        const Divider(height: 20),

                        // Sun & Shadows Controls
                        SwitchListTile.adaptive(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          value: _options.castShadows,
                          title: const Text('Quyosh soyalari',
                              style: TextStyle(
                                  fontSize: 13, fontWeight: FontWeight.w600)),
                          onChanged: (val) {
                            setState(() {
                              _options = _options.copyWith(castShadows: val);
                            });
                            widget.controller.updateOptions(_options);
                            _scheduleRender();
                          },
                        ),
                        if (_options.castShadows) ...[
                          Text(
                            'Quyosh azimuti: ${_options.lightAzimuthDegrees.round()}°',
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Slider(
                            value: _options.lightAzimuthDegrees.clamp(0.0, 360.0),
                            min: 0.0,
                            max: 360.0,
                            divisions: 24,
                            onChanged: (val) {
                              setState(() {
                                _options = _options.copyWith(
                                    lightAzimuthDegrees: val);
                              });
                              widget.controller.updateOptions(_options);
                              _scheduleRender();
                            },
                          ),
                          Text(
                            'Quyosh balandligi: ${_options.lightElevationDegrees.round()}°',
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Slider(
                            value:
                                _options.lightElevationDegrees.clamp(15.0, 80.0),
                            min: 15.0,
                            max: 80.0,
                            divisions: 13,
                            onChanged: (val) {
                              setState(() {
                                _options = _options.copyWith(
                                    lightElevationDegrees: val);
                              });
                              widget.controller.updateOptions(_options);
                              _scheduleRender();
                            },
                          ),
                        ],
                        const Divider(height: 20),

                        // Shadows / Contrast Slider
                        Text(
                          'Burchak soyasi va kontrast',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Row(
                          children: [
                            Expanded(
                              child: Slider(
                                value: _options.ambientOcclusionIntensity,
                                min: 0.0,
                                max: 0.7,
                                divisions: 7,
                                label:
                                    '${(_options.ambientOcclusionIntensity * 100).round()}%',
                                onChanged: (val) {
                                  setState(() {
                                    _options = _options.copyWith(
                                        ambientOcclusionIntensity: val);
                                  });
                                  widget.controller.updateOptions(_options);
                                  _scheduleRender();
                                },
                              ),
                            ),
                            Text(
                              '${(_options.ambientOcclusionIntensity * 100).round()}%',
                              style: const TextStyle(
                                fontFamily: 'monospace',
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                        const Divider(height: 28),

                        // Camera advice card
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: colorScheme.surfaceContainerHighest
                                .withValues(alpha: 0.5),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: colorScheme.outlineVariant
                                  .withValues(alpha: 0.6),
                            ),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(Icons.info_outline,
                                  size: 18, color: colorScheme.primary),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Kamerani o‘zgartirmoqchi bo‘lsangiz, oynani yopib viewportda orbit qiling va qayta Render tugmasini bosing.',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    fontSize: 11.5,
                                    color: colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                // Bottom Action buttons
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    children: [
                      SizedBox(
                        width: double.infinity,
                        height: 44,
                        child: FilledButton.icon(
                          onPressed: _isSaving || _renderedBytes == null
                              ? null
                              : _saveRenderImage,
                          icon: _isSaving
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Icon(Icons.file_download_outlined,
                                  size: 20),
                          label: Text(
                            _isSaving ? 'Saqlanmoqda...' : 'Rasmni Saqlash (PNG)',
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 14,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: _isRendering ? null : _renderCurrent,
                              icon: const Icon(Icons.refresh, size: 16),
                              label: const Text('Qayta render'),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () => Navigator.of(context).pop(),
                              icon: const Icon(Icons.videocam_outlined,
                                  size: 16),
                              label: const Text('Kameraga'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
