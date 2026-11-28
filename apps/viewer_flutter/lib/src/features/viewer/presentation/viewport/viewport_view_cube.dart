import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../core/domain/units/project_unit_settings.dart';
import 'render_scene_viewport_types.dart';


enum _ViewCubeFace { top, bottom, front, back, right, left }

@immutable
class ViewportViewCubeView {
  const ViewportViewCubeView({
    required this.label,
    required this.yawRadians,
    required this.pitchRadians,
  });

  final String label;
  final double yawRadians;
  final double pitchRadians;
}

class ViewportViewCube extends StatefulWidget {
  const ViewportViewCube({
    super.key,
    required this.camera,
    this.cameraChanges,
    this.cameraProvider,
    required this.onViewChanged,
    this.onOrbitChanged,
    this.enabled = true,
  });

  final RenderSceneCameraState camera;
  final Listenable? cameraChanges;
  final RenderSceneCameraState Function()? cameraProvider;
  final ValueChanged<ViewportViewCubeView> onViewChanged;

  /// Called for every drag sample. This is intentionally separate from
  /// [onViewChanged], whose face taps are discrete navigation actions.
  final ValueChanged<ViewportViewCubeView>? onOrbitChanged;
  final bool enabled;

  @override
  State<ViewportViewCube> createState() => _ViewportViewCubeState();
}

class _ViewportViewCubeState extends State<ViewportViewCube>
    with SingleTickerProviderStateMixin {
  late final AnimationController _rotationController;
  ViewportViewCubeView? _targetView;
  double _fromYaw = 0.0;
  double _fromPitch = 0.0;
  double? _dragYaw;
  double? _dragPitch;
  bool _dragged = false;

  @override
  void initState() {
    super.initState();
    widget.cameraChanges?.addListener(_handleCameraChanged);
    _fromYaw = _camera.yawRadians;
    _fromPitch = _camera.pitchRadians;
    _rotationController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
    );
  }

  RenderSceneCameraState get _camera =>
      widget.cameraProvider?.call() ?? widget.camera;

  void _handleCameraChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(covariant ViewportViewCube oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.cameraChanges != widget.cameraChanges) {
      oldWidget.cameraChanges?.removeListener(_handleCameraChanged);
      widget.cameraChanges?.addListener(_handleCameraChanged);
    }
    if (!_rotationController.isAnimating && _dragYaw == null) {
      _fromYaw = _camera.yawRadians;
      _fromPitch = _camera.pitchRadians;
      _targetView = null;
    }
  }

  @override
  void dispose() {
    widget.cameraChanges?.removeListener(_handleCameraChanged);
    _rotationController.dispose();
    super.dispose();
  }

  double get _displayYaw {
    final dragYaw = _dragYaw;
    if (dragYaw != null) return dragYaw;
    final target = _targetView;
    if (target == null) return _camera.yawRadians;
    final progress = Curves.easeInOut.transform(_rotationController.value);
    return _lerpAngle(_fromYaw, target.yawRadians, progress);
  }

  double get _displayPitch {
    final dragPitch = _dragPitch;
    if (dragPitch != null) return dragPitch;
    final target = _targetView;
    if (target == null) return _camera.pitchRadians;
    final progress = Curves.easeInOut.transform(_rotationController.value);
    return _fromPitch + (target.pitchRadians - _fromPitch) * progress;
  }

  void _handleTap(Offset position, Size size) {
    final face = _ViewCubeGeometry(
      size,
      yaw: _displayYaw,
      pitch: _displayPitch,
    ).faceAt(position);
    if (face == null) return;
    final view = _viewForFace(face);
    if (_isSameOrientation(
      _camera.yawRadians,
      _camera.pitchRadians,
      view.yawRadians,
      view.pitchRadians,
    )) {
      // The visible face is already the active view. Do not start another
      // cube animation or send a redundant native camera command.
      return;
    }
    _animateTo(view);
  }

  void _animateTo(ViewportViewCubeView view) {
    _fromYaw = _displayYaw;
    _fromPitch = _displayPitch;
    _dragYaw = null;
    _dragPitch = null;
    _targetView = view;
    _rotationController.forward(from: 0.0);
    widget.onViewChanged(view);
  }

  void _handlePanStart(DragStartDetails details) {
    if (!widget.enabled) return;
    _dragged = false;
    _rotationController.stop();
    _targetView = null;
    _dragYaw = _displayYaw;
    _dragPitch = _displayPitch;
  }

  void _handlePanUpdate(DragUpdateDetails details) {
    if (!widget.enabled) return;
    _dragged = true;
    // Match the native viewport's yaw convention: dragging right turns the
    // ViewCube and scene naturally in the drag direction.
    _dragYaw = (_dragYaw ?? _camera.yawRadians) + details.delta.dx * 0.018;
    // Match the native viewport's orbit convention: dragging down raises the
    // camera pitch and dragging up lowers it. The old minus sign made the
    // ViewCube feel vertically inverted even though horizontal orbit matched.
    _dragPitch =
        ((_dragPitch ?? _camera.pitchRadians) + details.delta.dy * 0.018)
            .clamp(-math.pi / 2.0 + 0.12, math.pi / 2.0 - 0.12);
    setState(() {});
    widget.onOrbitChanged?.call(
      ViewportViewCubeView(
        label: 'Orbit',
        yawRadians: _dragYaw!,
        pitchRadians: _dragPitch!,
      ),
    );
  }

  void _handlePanEnd(DragEndDetails details) {
    if (!_dragged) {
      _dragYaw = null;
      _dragPitch = null;
      return;
    }
    final yaw = _dragYaw;
    final pitch = _dragPitch;
    if (yaw == null || pitch == null) {
      _dragYaw = null;
      _dragPitch = null;
      return;
    }
    _dragYaw = null;
    _dragPitch = null;
    _dragged = false;
    setState(() {});
    final view = ViewportViewCubeView(
      label: 'Orbit',
      yawRadians: yaw,
      pitchRadians: pitch,
    );
    if (widget.onOrbitChanged != null) {
      widget.onOrbitChanged!(view);
    } else {
      widget.onViewChanged(view);
    }
  }

  ViewportViewCubeView _viewForFace(_ViewCubeFace face) => switch (face) {
        _ViewCubeFace.top => const ViewportViewCubeView(
            label: 'Top',
            yawRadians: 0.0,
            pitchRadians: math.pi / 2.0 - 0.12,
          ),
        _ViewCubeFace.bottom => const ViewportViewCubeView(
            label: 'Bottom',
            yawRadians: 0.0,
            pitchRadians: -math.pi / 2.0 + 0.12,
          ),
        _ViewCubeFace.front => const ViewportViewCubeView(
            label: 'Front',
            yawRadians: 0.0,
            pitchRadians: 0.0,
          ),
        _ViewCubeFace.right => const ViewportViewCubeView(
            label: 'Right',
            yawRadians: -math.pi / 2.0,
            pitchRadians: 0.0,
          ),
        _ViewCubeFace.back => const ViewportViewCubeView(
            label: 'Back',
            yawRadians: math.pi,
            pitchRadians: 0.0,
          ),
        _ViewCubeFace.left => const ViewportViewCubeView(
            label: 'Left',
            yawRadians: math.pi / 2.0,
            pitchRadians: 0.0,
          ),
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final activeFace = _activeViewCubeFaceForAngles(
      _displayYaw,
      _displayPitch,
    );
    return Semantics(
      container: true,
      label: 'ViewCube · ${activeFace?.name ?? '3D orbit'}',
      hint: 'Drag to orbit. Tap a visible face to look from that side.',
      child: Tooltip(
        message: 'Drag to orbit · tap a face to view it in 3D',
        child: SizedBox(
          width: 84,
          height: 84,
          child: LayoutBuilder(
            builder: (context, constraints) => GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: widget.enabled
                  ? (details) {
                      if (!_dragged) {
                        _handleTap(
                          details.localPosition,
                          constraints.biggest,
                        );
                      }
                      _dragged = false;
                    }
                  : null,
              onPanStart: _handlePanStart,
              onPanUpdate: _handlePanUpdate,
              onPanEnd: _handlePanEnd,
              child: AnimatedBuilder(
                animation: _rotationController,
                builder: (context, child) {
                  final yaw = _displayYaw;
                  final pitch = _displayPitch;
                  return CustomPaint(
                    painter: _ViewCubePainter(
                      yaw: yaw,
                      pitch: pitch,
                      activeFace: _activeViewCubeFaceForAngles(yaw, pitch),
                      colors: colors,
                      textStyle: theme.textTheme.labelSmall,
                    ),
                    child: child,
                  );
                },
                child: const SizedBox.expand(),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

_ViewCubeFace? _activeViewCubeFaceForAngles(double yaw, double pitch) {
  if (pitch > math.pi / 2.0 - 0.25) return _ViewCubeFace.top;
  if (pitch < -math.pi / 2.0 + 0.25) return _ViewCubeFace.bottom;
  if (pitch.abs() > 0.2) return null;
  final normalizedYaw = _normalizeAngle(yaw);
  if (normalizedYaw.abs() < 0.25) return _ViewCubeFace.front;
  if ((_normalizeAngle(normalizedYaw + math.pi / 2.0)).abs() < 0.25) {
    return _ViewCubeFace.right;
  }
  if ((_normalizeAngle(normalizedYaw - math.pi)).abs() < 0.25) {
    return _ViewCubeFace.back;
  }
  if ((_normalizeAngle(normalizedYaw - math.pi / 2.0)).abs() < 0.25) {
    return _ViewCubeFace.left;
  }
  return null;
}

double _normalizeAngle(double angle) {
  var normalized = angle % (math.pi * 2.0);
  if (normalized > math.pi) normalized -= math.pi * 2.0;
  if (normalized <= -math.pi) normalized += math.pi * 2.0;
  return normalized;
}

double _shortestAngleDelta(double from, double to) =>
    _normalizeAngle(to - from);

bool _isSameOrientation(
  double firstYaw,
  double firstPitch,
  double secondYaw,
  double secondPitch,
) =>
    _shortestAngleDelta(firstYaw, secondYaw).abs() < 0.01 &&
    (firstPitch - secondPitch).abs() < 0.01;

double _lerpAngle(double from, double to, double progress) =>
    from + _shortestAngleDelta(from, to) * progress;

class _ViewCubeGeometry {
  static const double _perspectiveDistance = 5.0;

  _ViewCubeGeometry(
    Size size, {
    required double yaw,
    required double pitch,
  }) {
    final halfSide = math.min(size.width, size.height) * 0.28;
    final center = Offset(size.width * 0.5, size.height * 0.52);
    final eye = _CubeVector(
      math.cos(pitch) * math.cos(yaw),
      -math.cos(pitch) * math.sin(yaw),
      math.sin(pitch),
    );
    final forward = _CubeVector(-eye.x, -eye.y, -eye.z);
    var right = _CubeVector(forward.y, -forward.x, 0.0);
    final rightLength = right.length;
    if (rightLength < 1e-6) {
      right = const _CubeVector(1.0, 0.0, 0.0);
    } else {
      right = right / rightLength;
    }
    final up = right.cross(forward).normalized();

    Offset project(_CubeVector point) {
      // Keep the cube a real perspective cue instead of six flat
      // orthographic polygons. The distance is deliberately long enough to
      // stay readable while still making the near face visibly larger.
      final depth = (_perspectiveDistance + point.dot(forward)).clamp(
        0.25,
        double.infinity,
      );
      final perspectiveScale = _perspectiveDistance / depth;
      return Offset(
        center.dx + point.dot(right) * halfSide * perspectiveScale,
        center.dy - point.dot(up) * halfSide * perspectiveScale,
      );
    }

    final faces = <_ViewCubeFaceShape>[];
    for (final definition in _faceDefinitions) {
      if (definition.normal.dot(eye) <= 0.0) continue;
      final projected = definition.vertices.map(project).toList();
      final path = _path(projected);
      final depth = definition.vertices
              .map((point) => point.dot(forward))
              .reduce((a, b) => a + b) /
          definition.vertices.length;
      final faceCenter =
          projected.reduce((a, b) => a + b) / projected.length.toDouble();
      faces.add(
        _ViewCubeFaceShape(
          face: definition.face,
          path: path,
          depth: depth,
          center: faceCenter,
        ),
      );
    }
    faces.sort((a, b) => b.depth.compareTo(a.depth));
    _faces = List<_ViewCubeFaceShape>.unmodifiable(faces);
  }

  late final List<_ViewCubeFaceShape> _faces;

  List<_ViewCubeFaceShape> get faces => _faces;

  _ViewCubeFace? faceAt(Offset position) {
    for (final face in _faces.reversed) {
      if (face.path.contains(position)) return face.face;
    }
    return null;
  }

  static Path _path(List<Offset> points) {
    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (final point in points.skip(1)) {
      path.lineTo(point.dx, point.dy);
    }
    return path..close();
  }
}

class _ViewCubeFaceShape {
  const _ViewCubeFaceShape({
    required this.face,
    required this.path,
    required this.depth,
    required this.center,
  });

  final _ViewCubeFace face;
  final Path path;
  final double depth;
  final Offset center;
}

class _CubeVector {
  const _CubeVector(this.x, this.y, this.z);

  final double x;
  final double y;
  final double z;

  double get length => math.sqrt(x * x + y * y + z * z);

  double dot(_CubeVector other) => x * other.x + y * other.y + z * other.z;

  _CubeVector cross(_CubeVector other) => _CubeVector(
        y * other.z - z * other.y,
        z * other.x - x * other.z,
        x * other.y - y * other.x,
      );

  _CubeVector normalized() {
    final value = length;
    return value < 1e-6 ? this : this / value;
  }

  _CubeVector operator /(double value) =>
      _CubeVector(x / value, y / value, z / value);
}

class _ViewCubeFaceDefinition {
  const _ViewCubeFaceDefinition({
    required this.face,
    required this.normal,
    required this.vertices,
  });

  final _ViewCubeFace face;
  final _CubeVector normal;
  final List<_CubeVector> vertices;
}

const _faceDefinitions = <_ViewCubeFaceDefinition>[
  _ViewCubeFaceDefinition(
    face: _ViewCubeFace.top,
    normal: _CubeVector(0.0, 0.0, 1.0),
    vertices: <_CubeVector>[
      _CubeVector(-1.0, -1.0, 1.0),
      _CubeVector(1.0, -1.0, 1.0),
      _CubeVector(1.0, 1.0, 1.0),
      _CubeVector(-1.0, 1.0, 1.0),
    ],
  ),
  _ViewCubeFaceDefinition(
    face: _ViewCubeFace.bottom,
    normal: _CubeVector(0.0, 0.0, -1.0),
    vertices: <_CubeVector>[
      _CubeVector(-1.0, 1.0, -1.0),
      _CubeVector(1.0, 1.0, -1.0),
      _CubeVector(1.0, -1.0, -1.0),
      _CubeVector(-1.0, -1.0, -1.0),
    ],
  ),
  _ViewCubeFaceDefinition(
    face: _ViewCubeFace.front,
    normal: _CubeVector(1.0, 0.0, 0.0),
    vertices: <_CubeVector>[
      _CubeVector(1.0, -1.0, -1.0),
      _CubeVector(1.0, 1.0, -1.0),
      _CubeVector(1.0, 1.0, 1.0),
      _CubeVector(1.0, -1.0, 1.0),
    ],
  ),
  _ViewCubeFaceDefinition(
    face: _ViewCubeFace.back,
    normal: _CubeVector(-1.0, 0.0, 0.0),
    vertices: <_CubeVector>[
      _CubeVector(-1.0, 1.0, -1.0),
      _CubeVector(-1.0, -1.0, -1.0),
      _CubeVector(-1.0, -1.0, 1.0),
      _CubeVector(-1.0, 1.0, 1.0),
    ],
  ),
  _ViewCubeFaceDefinition(
    face: _ViewCubeFace.right,
    normal: _CubeVector(0.0, 1.0, 0.0),
    vertices: <_CubeVector>[
      _CubeVector(1.0, 1.0, -1.0),
      _CubeVector(-1.0, 1.0, -1.0),
      _CubeVector(-1.0, 1.0, 1.0),
      _CubeVector(1.0, 1.0, 1.0),
    ],
  ),
  _ViewCubeFaceDefinition(
    face: _ViewCubeFace.left,
    normal: _CubeVector(0.0, -1.0, 0.0),
    vertices: <_CubeVector>[
      _CubeVector(-1.0, -1.0, -1.0),
      _CubeVector(1.0, -1.0, -1.0),
      _CubeVector(1.0, -1.0, 1.0),
      _CubeVector(-1.0, -1.0, 1.0),
    ],
  ),
];

class _ViewCubePainter extends CustomPainter {
  const _ViewCubePainter({
    required this.yaw,
    required this.pitch,
    required this.activeFace,
    required this.colors,
    required this.textStyle,
  });

  final double yaw;
  final double pitch;
  final _ViewCubeFace? activeFace;
  final ColorScheme colors;
  final TextStyle? textStyle;

  @override
  void paint(Canvas canvas, Size size) {
    final geometry = _ViewCubeGeometry(size, yaw: yaw, pitch: pitch);
    for (final face in geometry.faces) {
      final isActive = face.face == activeFace;
      final fill = isActive ? colors.primary : _faceColor(face.face);
      _paintFace(canvas, face.path, fill);
      _paintLabel(
        canvas,
        face.face.name.toUpperCase(),
        face.center,
        isActive ? colors.onPrimary : _labelColor(face.face),
        face.path,
      );
    }
  }

  Color _faceColor(_ViewCubeFace face) => switch (face) {
        _ViewCubeFace.top => colors.primaryContainer,
        _ViewCubeFace.bottom => colors.surfaceContainerHighest,
        _ViewCubeFace.front => colors.surfaceContainerHighest,
        _ViewCubeFace.back => colors.surfaceContainer,
        _ViewCubeFace.right => colors.secondaryContainer,
        _ViewCubeFace.left => colors.tertiaryContainer,
      };

  Color _labelColor(_ViewCubeFace face) => switch (face) {
        _ViewCubeFace.top => colors.onPrimaryContainer,
        _ViewCubeFace.bottom => colors.onSurfaceVariant,
        _ViewCubeFace.front => colors.onSurface,
        _ViewCubeFace.back => colors.onSurfaceVariant,
        _ViewCubeFace.right => colors.onSecondaryContainer,
        _ViewCubeFace.left => colors.onTertiaryContainer,
      };

  void _paintFace(Canvas canvas, Path path, Color color) {
    canvas.drawPath(path, Paint()..color = color);
    canvas.drawPath(
      path,
      Paint()
        ..color = colors.outline
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.1,
    );
  }

  void _paintLabel(
    Canvas canvas,
    String label,
    Offset center,
    Color color,
    Path facePath,
  ) {
    final painter = TextPainter(
      text: TextSpan(
        text: label,
        style: textStyle?.copyWith(
          color: color,
          fontSize: 7.2,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.2,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout(maxWidth: 30);
    canvas.save();
    canvas.clipPath(facePath);
    painter.paint(
        canvas, center - Offset(painter.width * 0.5, painter.height * 0.5));
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _ViewCubePainter oldDelegate) =>
      oldDelegate.yaw != yaw ||
      oldDelegate.pitch != pitch ||
      oldDelegate.activeFace != activeFace ||
      oldDelegate.colors != colors;
}

class InlineLevelElevationField extends StatefulWidget {
  const InlineLevelElevationField({
    super.key,
    required this.level,
    required this.units,
    required this.onSubmitted,
  });

  final RenderSceneLevel level;
  final ProjectUnitSettings units;
  final Future<void> Function(RenderSceneLevel level, String value)?
      onSubmitted;

  @override
  State<InlineLevelElevationField> createState() =>
      _InlineLevelElevationFieldState();
}

class _InlineLevelElevationFieldState
    extends State<InlineLevelElevationField> {
  late final TextEditingController _controller;
  bool _isCommitting = false;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(
      text: widget.units
          .fromMeters(widget.level.elevationMeters)
          .toStringAsFixed(widget.units.lengthDecimals),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant InlineLevelElevationField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.units != widget.units ||
        (oldWidget.level.elevationMeters - widget.level.elevationMeters).abs() >
            1e-6) {
      _controller.text = widget.units
          .fromMeters(widget.level.elevationMeters)
          .toStringAsFixed(widget.units.lengthDecimals);
    }
  }

  Future<void> _commit() async {
    if (_isCommitting) {
      return;
    }
    final displayValue = _controller.text.trim();
    final parsedValue = double.tryParse(displayValue);
    if (displayValue.isEmpty || parsedValue == null) {
      return;
    }
    setState(() => _isCommitting = true);
    try {
      await widget.onSubmitted?.call(
        widget.level,
        widget.units.toMeters(parsedValue).toString(),
      );
      if (mounted) {
        FocusScope.of(context).unfocus();
      }
    } finally {
      if (mounted) {
        setState(() => _isCommitting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      elevation: 4,
      borderRadius: BorderRadius.circular(8),
      color: const Color(0xFFFFFFFF),
      child: SizedBox(
        width: 172,
        child: TextField(
          controller: _controller,
          autofocus: false,
          style: const TextStyle(
            color: Color(0xFF0F172A),
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
          keyboardType:
              const TextInputType.numberWithOptions(decimal: true, signed: true),
          textInputAction: TextInputAction.done,
          onTap: () => _controller.selection = TextSelection(
            baseOffset: 0,
            extentOffset: _controller.text.length,
          ),
          onSubmitted: (_) => _commit(),
          onEditingComplete: _commit,
          decoration: InputDecoration(
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 10,
              vertical: 8,
            ),
            suffixText: widget.units.lengthSymbol,
            suffixIcon: IconButton(
              tooltip: 'Apply elevation',
              onPressed: _isCommitting ? null : _commit,
              icon: _isCommitting
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.check),
            ),
            filled: true,
            fillColor: const Color(0xFFFFFFFF),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
            ),
          ),
        ),
      ),
    );
  }
}

class ViewportStatsCard extends StatelessWidget {
  const ViewportStatsCard({
    super.key,
    required this.scene,
    required this.native,
    required this.units,
  });

  final RenderScene scene;
  final bool native;
  final ProjectUnitSettings units;

  @override
  Widget build(BuildContext context) {
    return Card(
      color: Colors.white.withValues(alpha: 0.90),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: DefaultTextStyle(
          style: Theme.of(context).textTheme.bodySmall ?? const TextStyle(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                  native ? 'Renderer: Filament' : 'Renderer: Flutter fallback'),
              Text('Objects: ${scene.objectCount}'),
              Text('Vertices: ${scene.vertexCount}'),
              Text('Indices: ${scene.indexCount}'),
              Text('Triangles: ${scene.triangleCount}'),
              Text(
                'Bounds: ${units.formatLength(scene.bounds.width, withUnit: false)} × '
                '${units.formatLength(scene.bounds.depth, withUnit: false)} × '
                '${units.formatLength(scene.bounds.height)}',
              ),
            ],
          ),
        ),
      ),
    );
  }
}
