import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class VisualizationNavigationControls extends StatefulWidget {
  const VisualizationNavigationControls({
    required this.viewId,
    required this.panControl,
    this.onExportProgress,
    this.onPresentationChanged,
    super.key,
  });

  final int viewId;
  final Widget panControl;
  final ValueChanged<double>? onExportProgress;
  final ValueChanged<bool>? onPresentationChanged;

  @override
  State<VisualizationNavigationControls> createState() =>
      _VisualizationNavigationControlsState();
}

class _VisualizationNavigationControlsState
    extends State<VisualizationNavigationControls> {
  late final MethodChannel _channel =
      MethodChannel('lumen/visualization_navigation/${widget.viewId}');
  bool _walking = false;
  bool _flying = false;
  bool _showViews = false;
  String? _activeRoomId;
  List<Map<Object?, Object?>> _bookmarks = const [];
  List<Map<Object?, Object?>> _rooms = const [];

  @override
  void initState() {
    super.initState();
    _channel.setMethodCallHandler((call) async {
      if (!mounted) return;
      if (call.method == 'exportProgress') {
        final progress = (call.arguments as num?)?.toDouble();
        if (progress != null) widget.onExportProgress?.call(progress);
        return;
      }
      if (call.method == 'presentation') {
        widget.onPresentationChanged?.call(call.arguments == true);
        return;
      }
      if (call.method != 'state') return;
      final state = call.arguments as Map<Object?, Object?>;
      setState(() {
        _walking = state['walk'] == true;
        _flying = state['flying'] == true;
      });
      if (_rooms.isEmpty) unawaited(_loadRooms());
    });
    Future.delayed(const Duration(milliseconds: 600), () {
      if (mounted && _rooms.isEmpty) unawaited(_loadRooms());
    });
  }

  Future<void> _loadRooms() async {
    final values = await _send<List<Object?>>('getRooms');
    if (!mounted || values == null || values.isEmpty) return;
    setState(() => _rooms = values.cast<Map<Object?, Object?>>());
  }

  @override
  void dispose() {
    _channel.setMethodCallHandler(null);
    super.dispose();
  }

  Future<T?> _send<T>(String method, [Object? arguments]) async {
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  Future<void> _loadViews(String method, [Object? arguments]) async {
    final values = await _send<List<Object?>>(method, arguments);
    if (!mounted || values == null) return;
    setState(() => _bookmarks = values.cast<Map<Object?, Object?>>());
  }

  void _move(Offset input) {
    unawaited(_send<void>('joystick', <String, double>{
      'right': input.dx,
      'forward': -input.dy,
    }));
  }

  Widget _toolbarButton({
    required String text,
    required IconData icon,
    required VoidCallback? onPressed,
    bool active = false,
  }) {
    return FilledButton.tonalIcon(
      onPressed: onPressed,
      icon: Icon(icon, size: 19),
      label: Text(text),
      style: FilledButton.styleFrom(
        backgroundColor:
            active ? const Color(0xFF176E62) : const Color(0xCC0F172A),
        foregroundColor: Colors.white,
      ),
    );
  }

  Widget _viewsPanel(BuildContext context) {
    return Material(
      color: const Color(0xEF182435),
      borderRadius: BorderRadius.circular(16),
      child: SizedBox(
        width: 244,
        child: ConstrainedBox(
          constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * .48),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.all(7),
            children: [
              for (final view in _bookmarks)
                ListTile(
                  dense: true,
                  visualDensity: VisualDensity.compact,
                  leading: const Icon(Icons.videocam_outlined,
                      color: Color(0xFF9DE9D4), size: 18),
                  title: Text(view['name'] as String,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white)),
                  onTap: () => unawaited(_send<bool>('travel', view['id'])),
                  trailing: view['saved'] == true
                      ? IconButton(
                          tooltip: 'Rakursni o‘chirish',
                          color: const Color(0xFFC4CDD6),
                          icon: const Icon(Icons.delete_outline, size: 18),
                          onPressed: () =>
                              unawaited(_loadViews('remove', view['id'])),
                        )
                      : null,
                ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  IconButton(
                    tooltip: 'Joriy rakursni saqlash',
                    onPressed:
                        _flying ? null : () => unawaited(_loadViews('save')),
                    icon: const Icon(Icons.bookmark_add_outlined,
                        color: Colors.white),
                  ),
                  TextButton.icon(
                    onPressed: () =>
                        unawaited(_send<Object?>(_flying ? 'stop' : 'play')),
                    icon: Icon(_flying
                        ? Icons.stop_rounded
                        : Icons.play_arrow_rounded),
                    label: Text(_flying ? 'To‘xtatish' : 'Parvoz'),
                    style: TextButton.styleFrom(
                        foregroundColor: const Color(0xFF9DE9D4)),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_showViews) ...[
          _viewsPanel(context),
          const SizedBox(height: 8),
        ],
        if (_walking && !_flying) ...[
          _WalkStick(onMove: _move),
          const SizedBox(height: 8),
        ],
        if (_rooms.isNotEmpty) ...[
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final room in _rooms) ...[
                  Padding(
                    padding: const EdgeInsets.only(left: 6),
                    child: ActionChip(
                      avatar: Icon(
                        Icons.meeting_room_outlined,
                        size: 16,
                        color: _activeRoomId == room['id']
                            ? const Color(0xFF153238)
                            : const Color(0xFF9DE9D4),
                      ),
                      label: Text(
                        room['name'] as String? ?? 'Xona',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: _activeRoomId == room['id']
                              ? const Color(0xFF153238)
                              : Colors.white,
                        ),
                      ),
                      backgroundColor: _activeRoomId == room['id']
                          ? const Color(0xFF9DE9D4)
                          : const Color(0xCC0F172A),
                      side: const BorderSide(color: Color(0x339DE9D4)),
                      onPressed: _flying
                          ? null
                          : () {
                              final id = room['id'] as String?;
                              setState(() => _activeRoomId = id);
                              if (id != null) unawaited(_send<bool>('goToRoom', id));
                            },
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 8),
        ],
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 6,
          children: [
            if (!_walking && !_flying) widget.panControl,
            _toolbarButton(
              text: _walking ? 'Orbit' : 'Yurish',
              icon: _walking ? Icons.threesixty : Icons.directions_walk_rounded,
              active: _walking,
              onPressed: _flying
                  ? null
                  : () async {
                      final enabled = await _send<bool>('setWalk', !_walking);
                        if (mounted && enabled != null) {
                        setState(() => _walking = enabled);
                        }
                    },
            ),
            _toolbarButton(
              text: 'Rakurslar',
              icon: Icons.videocam_outlined,
              active: _showViews,
              onPressed: () {
                setState(() => _showViews = !_showViews);
                if (_showViews) unawaited(_loadViews('list'));
              },
            ),
          ],
        ),
      ],
    );
  }
}

class _WalkStick extends StatefulWidget {
  const _WalkStick({required this.onMove});
  final ValueChanged<Offset> onMove;

  @override
  State<_WalkStick> createState() => _WalkStickState();
}

class _WalkStickState extends State<_WalkStick> {
  static const _center = Offset(54, 54);
  static const _range = 34.0;
  Offset _offset = Offset.zero;

  void _update(Offset point) {
    final delta = point - _center;
    final length = delta.distance;
    final offset = length > _range ? delta * (_range / length) : delta;
    setState(() => _offset = offset);
    widget.onMove(offset.distance < 3 ? Offset.zero : offset / _range);
  }

  void _release() {
    setState(() => _offset = Offset.zero);
    widget.onMove(Offset.zero);
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Yurish joystigi',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanDown: (event) => _update(event.localPosition),
        onPanUpdate: (event) => _update(event.localPosition),
        onPanEnd: (_) => _release(),
        onPanCancel: _release,
        child: SizedBox.square(
          dimension: 108,
          child: DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: const Color(0xC01B2A3A),
              border: Border.all(color: const Color(0x739DE9D4)),
            ),
            child: Center(
              child: Transform.translate(
                offset: _offset,
                child: const CircleAvatar(
                  radius: 18,
                  backgroundColor: Color(0xFF9DE9D4),
                  foregroundColor: Color(0xFF153238),
                  child: Icon(Icons.open_with_rounded, size: 19),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
