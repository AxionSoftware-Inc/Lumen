/// Minimal platform-neutral observer base for viewer application controllers.
abstract class ViewerChangeNotifier {
  final List<void Function()> _listeners = <void Function()>[];
  bool _disposed = false;

  bool get isDisposed => _disposed;

  void addListener(void Function() listener) {
    if (_disposed) return;
    _listeners.add(listener);
  }

  void removeListener(void Function() listener) {
    _listeners.remove(listener);
  }

  void notifyListeners() {
    if (_disposed || _listeners.isEmpty) return;
    for (final listener in List<void Function()>.of(_listeners)) {
      if (!_disposed) listener();
    }
  }

  void dispose() {
    _disposed = true;
    _listeners.clear();
  }
}
