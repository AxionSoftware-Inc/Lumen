part of 'render_scene_viewport_widget.dart';

enum _ViewCubeFace { top, front, right, isometric }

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
    required this.onViewChanged,
    this.enabled = true,
  });

  final RenderSceneCameraState camera;
  final ValueChanged<ViewportViewCubeView> onViewChanged;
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
    _fromYaw = widget.camera.yawRadians;
    _fromPitch = widget.camera.pitchRadians;
    _rotationController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 360),
    );
  }

  @override
  void didUpdateWidget(covariant ViewportViewCube oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_rotationController.isAnimating && _dragYaw == null) {
      _fromYaw = widget.camera.yawRadians;
      _fromPitch = widget.camera.pitchRadians;
      _targetView = null;
    }
  }

  @override
  void dispose() {
    _rotationController.dispose();
    super.dispose();
  }

  double get _displayYaw {
    final dragYaw = _dragYaw;
    if (dragYaw != null) return dragYaw;
    final target = _targetView;
    if (target == null) return widget.camera.yawRadians;
    final progress = Curves.easeInOut.transform(_rotationController.value);
    return _lerpAngle(_fromYaw, target.yawRadians, progress);
  }

  double get _displayPitch {
    final dragPitch = _dragPitch;
    if (dragPitch != null) return dragPitch;
    final target = _targetView;
    if (target == null) return widget.camera.pitchRadians;
    final progress = Curves.easeInOut.transform(_rotationController.value);
    return _fromPitch + (target.pitchRadians - _fromPitch) * progress;
  }

  void _handleTap(Offset position, Size size) {
    final face = _ViewCubeGeometry(size).faceAt(position);
    if (face == null) return;
    _animateTo(_viewForFace(face));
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
    _dragYaw =
        (_dragYaw ?? widget.camera.yawRadians) - details.delta.dx * 0.018;
    _dragPitch =
        ((_dragPitch ?? widget.camera.pitchRadians) - details.delta.dy * 0.018)
            .clamp(-math.pi / 2.0 + 0.12, math.pi / 2.0 - 0.12);
    setState(() {});
  }

  void _handlePanEnd(DragEndDetails details) {
    if (!_dragged) return;
    final yaw = _dragYaw;
    final pitch = _dragPitch;
    if (yaw == null || pitch == null) return;
    _dragYaw = null;
    _dragPitch = null;
    widget.onViewChanged(
      ViewportViewCubeView(
          label: 'Orbit', yawRadians: yaw, pitchRadians: pitch),
    );
  }

  ViewportViewCubeView _viewForFace(_ViewCubeFace face) => switch (face) {
        _ViewCubeFace.top => const ViewportViewCubeView(
            label: 'Top',
            yawRadians: 0.0,
            pitchRadians: math.pi / 2.0 - 0.12,
          ),
        _ViewCubeFace.front => const ViewportViewCubeView(
            label: 'Front',
            yawRadians: -math.pi / 2.0,
            pitchRadians: 0.0,
          ),
        _ViewCubeFace.right => const ViewportViewCubeView(
            label: 'Right',
            yawRadians: math.pi,
            pitchRadians: 0.0,
          ),
        _ViewCubeFace.isometric => const ViewportViewCubeView(
            label: '3D',
            yawRadians: math.pi / 4.0,
            pitchRadians: math.pi / 5.2,
          ),
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Tooltip(
      message: 'Drag to orbit · tap a face to view it in 3D',
      child: Material(
        elevation: 3,
        color: colors.surface.withValues(alpha: 0.96),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: colors.outlineVariant.withValues(alpha: 0.8)),
        ),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: 148,
          height: 152,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 7, 8, 6),
            child: Column(
              children: <Widget>[
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: <Widget>[
                    Icon(Icons.threed_rotation,
                        size: 16, color: colors.primary),
                    const SizedBox(width: 4),
                    Text(
                      'ViewCube',
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) => GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTapDown: (_) => _dragged = false,
                      onTapUp: widget.enabled
                          ? (details) {
                              if (!_dragged) {
                                _handleTap(
                                  details.localPosition,
                                  constraints.biggest,
                                );
                              }
                            }
                          : null,
                      onPanStart: _handlePanStart,
                      onPanUpdate: _handlePanUpdate,
                      onPanEnd: _handlePanEnd,
                      child: AnimatedBuilder(
                        animation: _rotationController,
                        builder: (context, child) => Transform(
                          alignment: Alignment.center,
                          transform: Matrix4.identity()
                            ..setEntry(3, 2, 0.0012)
                            ..rotateY(
                              _shortestAngleDelta(math.pi / 4.0, _displayYaw) *
                                  0.30,
                            )
                            ..rotateX(
                              (_displayPitch - math.pi / 5.2) * 0.22,
                            ),
                          child: child,
                        ),
                        child: CustomPaint(
                          painter: _ViewCubePainter(
                            activeFace: _activeViewCubeFace(widget.camera),
                            colors: colors,
                            textStyle: theme.textTheme.labelSmall,
                          ),
                          child: const SizedBox.expand(),
                        ),
                      ),
                    ),
                  ),
                ),
                Text(
                  'Drag to orbit',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colors.onSurfaceVariant,
                    fontSize: 9,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

_ViewCubeFace? _activeViewCubeFace(RenderSceneCameraState camera) {
  final pitch = camera.pitchRadians;
  if (pitch > math.pi / 2.0 - 0.25) return _ViewCubeFace.top;
  if (pitch.abs() > 0.2) return null;
  final yaw = _normalizeAngle(camera.yawRadians);
  if ((_normalizeAngle(yaw + math.pi / 2.0)).abs() < 0.25) {
    return _ViewCubeFace.front;
  }
  if ((_normalizeAngle(yaw - math.pi)).abs() < 0.25) {
    return _ViewCubeFace.right;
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

double _lerpAngle(double from, double to, double progress) =>
    from + _shortestAngleDelta(from, to) * progress;

class _ViewCubeGeometry {
  _ViewCubeGeometry(Size size) {
    final halfSide = math.min(size.width, size.height) * 0.34;
    final depth = halfSide * 0.62;
    final center = Offset(size.width * 0.5, size.height * 0.54);

    topLeft = Offset(center.dx - halfSide, center.dy - depth * 0.45);
    top = Offset(center.dx, center.dy - depth * 1.35);
    topRight = Offset(center.dx + halfSide, center.dy - depth * 0.45);
    middle = Offset(center.dx, center.dy + depth * 0.45);
    frontLeft = Offset(center.dx - halfSide, center.dy + depth * 1.1);
    frontBottom = Offset(center.dx, center.dy + depth * 1.95);
    rightBottom = Offset(center.dx + halfSide, center.dy + depth * 1.1);
  }

  late final Offset topLeft;
  late final Offset top;
  late final Offset topRight;
  late final Offset middle;
  late final Offset frontLeft;
  late final Offset frontBottom;
  late final Offset rightBottom;

  Path get topPath => _path(<Offset>[topLeft, top, topRight, middle]);
  Path get frontPath =>
      _path(<Offset>[topLeft, middle, frontBottom, frontLeft]);
  Path get rightPath =>
      _path(<Offset>[middle, topRight, rightBottom, frontBottom]);

  Rect get cubeBounds => Rect.fromPoints(
        Offset(math.min(topLeft.dx, frontLeft.dx), top.dy),
        Offset(math.max(topRight.dx, rightBottom.dx), frontBottom.dy),
      );

  _ViewCubeFace? faceAt(Offset position) {
    if (topPath.contains(position)) return _ViewCubeFace.top;
    if (frontPath.contains(position)) return _ViewCubeFace.front;
    if (rightPath.contains(position)) return _ViewCubeFace.right;
    if (cubeBounds.inflate(8).contains(position)) {
      return _ViewCubeFace.isometric;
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

class _ViewCubePainter extends CustomPainter {
  const _ViewCubePainter({
    required this.activeFace,
    required this.colors,
    required this.textStyle,
  });

  final _ViewCubeFace? activeFace;
  final ColorScheme colors;
  final TextStyle? textStyle;

  @override
  void paint(Canvas canvas, Size size) {
    final geometry = _ViewCubeGeometry(size);
    _paintFace(
      canvas,
      geometry.topPath,
      activeFace == _ViewCubeFace.top
          ? colors.primary
          : colors.primaryContainer,
    );
    _paintFace(
      canvas,
      geometry.frontPath,
      activeFace == _ViewCubeFace.front
          ? colors.primary
          : colors.surfaceContainerHighest,
    );
    _paintFace(
      canvas,
      geometry.rightPath,
      activeFace == _ViewCubeFace.right
          ? colors.primary
          : colors.secondaryContainer,
    );

    _paintLabel(
      canvas,
      'TOP',
      _average(<Offset>[geometry.topLeft, geometry.topRight, geometry.middle]),
      colors.onPrimaryContainer,
      geometry.topPath,
    );
    _paintLabel(
      canvas,
      'FRONT',
      _average(<Offset>[
        geometry.topLeft,
        geometry.middle,
        geometry.frontBottom,
        geometry.frontLeft
      ]),
      colors.onSurface,
      geometry.frontPath,
    );
    _paintLabel(
      canvas,
      'RIGHT',
      _average(<Offset>[
        geometry.middle,
        geometry.topRight,
        geometry.rightBottom,
        geometry.frontBottom
      ]),
      colors.onSecondaryContainer,
      geometry.rightPath,
    );
  }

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
          fontSize: 8,
          fontWeight: FontWeight.w700,
          letterSpacing: 0,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout(maxWidth: 46);
    canvas.save();
    canvas.clipPath(facePath);
    painter.paint(
        canvas, center - Offset(painter.width * 0.5, painter.height * 0.5));
    canvas.restore();
  }

  static Offset _average(List<Offset> points) {
    var dx = 0.0;
    var dy = 0.0;
    for (final point in points) {
      dx += point.dx;
      dy += point.dy;
    }
    return Offset(dx / points.length, dy / points.length);
  }

  @override
  bool shouldRepaint(covariant _ViewCubePainter oldDelegate) =>
      oldDelegate.activeFace != activeFace || oldDelegate.colors != colors;
}

class _InlineLevelElevationField extends StatefulWidget {
  const _InlineLevelElevationField({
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
  State<_InlineLevelElevationField> createState() =>
      _InlineLevelElevationFieldState();
}

class _InlineLevelElevationFieldState
    extends State<_InlineLevelElevationField> {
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
  void didUpdateWidget(covariant _InlineLevelElevationField oldWidget) {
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
    return SizedBox(
      width: 124,
      child: TextField(
        controller: _controller,
        autofocus: true,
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
          border: const OutlineInputBorder(),
        ),
      ),
    );
  }
}

class _ViewportStatsCard extends StatelessWidget {
  const _ViewportStatsCard({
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
