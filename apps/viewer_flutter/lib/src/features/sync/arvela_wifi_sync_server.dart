import 'dart:async';
import 'dart:typed_data';

import 'domain/sync_models.dart';
import 'infrastructure/wifi_sync_http_server.dart';

export 'domain/sync_models.dart';
export 'infrastructure/wifi_sync_http_server.dart';
export 'application/sync_coordinator_service.dart';
export 'presentation/sync_incoming_dialog.dart';

/// Orqaga moslik (Backward Compatibility) uchun adapter.
/// Yangi kodlar to'g'ridan-to'g'ri `SyncCoordinatorService` va `WifiSyncHttpServer` dan foydalanadi.
class ArvelaWifiSyncServer {
  ArvelaWifiSyncServer({
    required this.onProjectReceived,
    this.onExportBinaryRequested,
    this.port = 48888,
  }) : _server = WifiSyncHttpServer(port: port) {
    if (onExportBinaryRequested != null) {
      _server.setExportBinaryProvider(onExportBinaryRequested);
    }
    _subscription = _server.incomingProjects.listen((project) {
      unawaited(onProjectReceived(
        project.jsonPayload,
        project.projectName,
        filePath: project.filePath,
      ));
    });
  }

  final Future<void> Function(String json, String projectName, {String? filePath}) onProjectReceived;
  final Future<Uint8List?> Function()? onExportBinaryRequested;
  final int port;

  final WifiSyncHttpServer _server;
  StreamSubscription<SyncIncomingProject>? _subscription;

  bool get isRunning => _server.isRunning;
  int? get actualPort => _server.actualPort;

  Future<void> start() => _server.start();
  Future<void> stop() => _server.stop();

  void dispose() {
    _subscription?.cancel();
    _server.dispose();
  }
}
