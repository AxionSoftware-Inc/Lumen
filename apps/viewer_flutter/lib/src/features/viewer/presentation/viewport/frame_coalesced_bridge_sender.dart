import 'dart:async';

import 'package:flutter/scheduler.dart';


/// Frame-coalesced single-in-flight sender for high-frequency MethodChannel
/// preview updates (e.g., object-move drag preview and selection marquee).
class FrameCoalescedBridgeSender<T> {
  FrameCoalescedBridgeSender(this._send);

  final Future<void> Function(T payload) _send;
  bool _scheduled = false;
  bool _pending = false;
  bool _sending = false;
  bool _disposed = false;
  late T _latestPayload;

  void schedule(T payload) {
    if (_disposed) return;
    _latestPayload = payload;
    _pending = true;
    _ensureScheduled();
  }

  void reset() {
    _pending = false;
  }

  void dispose() {
    _disposed = true;
    _scheduled = false;
    _pending = false;
  }

  void _ensureScheduled() {
    if (_scheduled || _disposed) return;
    _scheduled = true;
    SchedulerBinding.instance.scheduleFrameCallback((_) {
      _scheduled = false;
      if (!_disposed && _pending) {
        _flush();
      }
    });
  }

  void _flush() {
    if (_disposed || !_pending || _sending) return;
    _pending = false;
    final payload = _latestPayload;
    _sending = true;
    unawaited(
      _send(payload).whenComplete(() {
        _sending = false;
        if (_pending && !_disposed) {
          _ensureScheduled();
        }
      }),
    );
  }
}
