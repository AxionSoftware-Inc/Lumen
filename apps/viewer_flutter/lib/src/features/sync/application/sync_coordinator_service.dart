import 'dart:async';
import '../../../core/application/signals/application_notifier.dart';
import '../domain/sync_models.dart';
import '../infrastructure/wifi_sync_http_server.dart';

/// Ilova darajasidagi sinxronizatsiya koordinatori (Application Service).
/// StartScreen va Viewer Workspace hayotiy davrlari (Lifecycle) o'rtasida
/// mustaqil turadi va doimiy Wi-Fi ulanishini ta'minlaydi.
final class SyncCoordinatorService extends ApplicationChangeNotifier {
  SyncCoordinatorService({
    WifiSyncHttpServer? server,
  }) : _server = server ?? WifiSyncHttpServer() {
    _initSubscriptions();
  }

  final WifiSyncHttpServer _server;
  StreamSubscription<SyncIncomingProject>? _incomingSub;
  StreamSubscription<SyncServerStatus>? _statusSub;

  SyncServerStatus _status = SyncServerStatus.stopped;
  SyncIncomingProject? _pendingIncomingProject;
  bool _isWorkspaceActive = false;

  /// StartScreen holatida darhol ochish uchun to'g'ridan-to'g'ri tinglovchi
  void Function(SyncIncomingProject incoming)? onAutoOpenRequested;

  SyncServerStatus get status => _status;
  bool get isRunning => _server.isRunning;
  int? get port => _server.actualPort;
  String get authToken => _server.authToken;
  SyncIncomingProject? get pendingIncomingProject => _pendingIncomingProject;
  bool get hasPendingProject => _pendingIncomingProject != null;

  Stream<SyncIncomingProject> get incomingProjects => _server.incomingProjects;

  void _initSubscriptions() {
    _statusSub = _server.statusStream.listen((status) {
      _status = status;
      notifyListeners();
    });

    _incomingSub = _server.incomingProjects.listen((incoming) {
      if (_isWorkspaceActive) {
        // Agar foydalanuvchi hozir biron loyihani tahrirlayotgan bo'lsa,
        // modelni darhol ustiga yozmay, tasdiqlash uchun navbatga qo'yish
        _pendingIncomingProject = incoming;
        notifyListeners();
      } else {
        // StartScreen da turganda avtomatik ochish
        onAutoOpenRequested?.call(incoming);
      }
    });
  }

  /// Faol ishchi maydon (Workspace) holatini belgilash
  void setWorkspaceActive(bool active) {
    if (_isWorkspaceActive == active) return;
    _isWorkspaceActive = active;
    notifyListeners();
  }

  /// Revit `Pull` so'rovlari uchun hozirgi ochiq loyihani xotiradan (RAM)
  /// binary formatda eksport qiluvchi provayderni ro'yxatdan o'tkazish
  void registerActiveProjectExporter(SyncExportBinaryCallback exporter) {
    _server.setExportBinaryProvider(exporter);
  }

  /// Loyiha yopilganda eksport provayderini tozalash
  void unregisterActiveProjectExporter() {
    _server.setExportBinaryProvider(null);
  }

  /// Foydalanuvchi Revitdan kelgan loyihani qabul qilganda uni olish
  SyncIncomingProject? consumePendingProject() {
    final project = _pendingIncomingProject;
    _pendingIncomingProject = null;
    notifyListeners();
    return project;
  }

  /// Foydalanuvchi qabul qilgan loyiha faylini vaqtinchalik staging papkasidan
  /// asosiy loyiha papkasiga ko'chirish.
  Future<String> promoteIncomingProject(SyncIncomingProject project) =>
      _server.promoteIncomingProject(project);

  /// Rad etilgan vaqtinchalik faylni o'chirish.
  Future<void> discardIncomingProject(SyncIncomingProject project) =>
      _server.discardIncomingProject(project);

  /// Kelgan loyihani rad etish / bekor qilish
  void dismissPendingProject() {
    final pending = _pendingIncomingProject;
    _pendingIncomingProject = null;
    if (pending != null) {
      unawaited(_server.discardIncomingProject(pending));
    }
    notifyListeners();
  }

  Future<void> start() async {
    await _server.start();
  }

  Future<void> stop() async {
    await _server.stop();
  }

  @override
  void dispose() {
    _incomingSub?.cancel();
    _statusSub?.cancel();
    _server.dispose();
    super.dispose();
  }
}
