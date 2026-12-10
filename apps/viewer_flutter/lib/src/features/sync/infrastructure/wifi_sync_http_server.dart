import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import '../../../core/infrastructure/storage/app_project_storage.dart';
import '../domain/sync_models.dart';

/// Wi-Fi orqali Revit (va boshqa BIM dasturlar) bilan simsiz ma'lumot
/// almashuvchi past darajali HTTP server infrastruktura qatlami.
class WifiSyncHttpServer {
  WifiSyncHttpServer({
    this.port = 48888,
    String? authToken,
  }) : authToken = authToken == null || authToken.trim().isEmpty
           ? List<String>.generate(4, (_) => Random.secure().nextInt(65536).toRadixString(16).padLeft(4, '0')).join()
           : authToken.trim();

  final int port;
  final String authToken;

  HttpServer? _server;
  bool _running = false;
  SyncExportBinaryCallback? _exportProvider;
  SyncExportBinaryCallback? _deltaProvider;

  final StreamController<SyncIncomingProject> _incomingProjectController =
      StreamController<SyncIncomingProject>.broadcast();

  final StreamController<SyncServerStatus> _statusController =
      StreamController<SyncServerStatus>.broadcast();

  bool get isRunning => _running;
  int? get actualPort => _server?.port;
  Stream<SyncIncomingProject> get incomingProjects =>
      _incomingProjectController.stream;
  Stream<SyncServerStatus> get statusStream => _statusController.stream;

  void setExportBinaryProvider(SyncExportBinaryCallback? provider) {
    _exportProvider = provider;
  }

  void setExportDeltaProvider(SyncExportBinaryCallback? provider) {
    _deltaProvider = provider;
  }

  Future<void> start() async {
    if (_running) return;
    try {
      _server = await HttpServer.bind(
        InternetAddress.anyIPv4,
        port,
        shared: true,
      );
      _running = true;
      debugPrint('[WifiSyncHttpServer] Server listening on port ${_server?.port}');
      _notifyStatus();
      _server?.listen(_handleRequest, onError: (Object error) {
        debugPrint('[WifiSyncHttpServer] Server error: $error');
      });
    } catch (e) {
      debugPrint('[WifiSyncHttpServer] Failed to bind sync server: $e');
      _running = false;
      _notifyStatus();
    }
  }

  Future<void> stop() async {
    _running = false;
    await _server?.close(force: true);
    _server = null;
    debugPrint('[WifiSyncHttpServer] Server stopped');
    _notifyStatus();
  }

  void dispose() {
    _running = false;
    _server?.close(force: true);
    _server = null;
    if (!_incomingProjectController.isClosed) {
      _incomingProjectController.close();
    }
    if (!_statusController.isClosed) {
      _statusController.close();
    }
  }

  void _notifyStatus() {
    if (_statusController.isClosed) return;
    _statusController.add(
      SyncServerStatus(
        isRunning: _running,
        port: _server?.port,
        address: _server?.address.address,
      ),
    );
  }

  Future<void> _handleRequest(HttpRequest request) async {
    final response = request.response;
    response.headers.set('Access-Control-Allow-Origin', '*');
    response.headers.set('Access-Control-Allow-Methods', 'GET, POST, OPTIONS');
    response.headers.set('Access-Control-Allow-Headers', '*');

    if (request.method == 'OPTIONS') {
      response.statusCode = HttpStatus.ok;
      await response.close();
      return;
    }

    final path = request.uri.path;

    // 1. Status va Ping
    if (request.method == 'GET' &&
        (path == '/' || path == '/status' || path == '/ping')) {
      response.statusCode = HttpStatus.ok;
      response.headers.contentType = ContentType.json;
      response.write(jsonEncode(<String, Object?>{
        'app': 'Kanso',
        'status': 'ready',
        'device': Platform.operatingSystem,
        'port': _server?.port,
        'timestamp': DateTime.now().toIso8601String(),
      }));
      await response.close();
      return;
    }

    // 2. Eksport qilish (Revit planshetdan yuklab olishi - Pull / Delta)
    if (request.method == 'GET' &&
        (path == '/export/delta' ||
            path == '/export/binary' ||
            path == '/export/project' ||
            path == '/export')) {
      if (!_isAuthorized(request)) {
        response.statusCode = HttpStatus.unauthorized;
        response.write('Unauthorized: missing or invalid authentication token');
        await response.close();
        return;
      }
      if (path == '/export/delta' && _deltaProvider != null) {
        final deltaBytes = await _deltaProvider!();
        if (deltaBytes != null && deltaBytes.isNotEmpty) {
          response.statusCode = HttpStatus.ok;
          response.headers.contentType = ContentType.binary;
          response.headers.set('X-Kanso-Sync-Mode', 'delta');
          response.add(deltaBytes);
          await response.close();
          return;
        }
      }
      await _handleExportRequest(request, response);
      return;
    }

    // 3. Qabul qilish (Revit planshetga yuborishi - Push)
    if (request.method == 'POST' && (path == '/project' || path == '/sync')) {
      if (!_isAuthorized(request)) {
        response.statusCode = HttpStatus.unauthorized;
        response.write('Unauthorized: missing or invalid authentication token');
        await response.close();
        return;
      }
      await _handleIncomingProject(request, response);
      return;
    }

    response.statusCode = HttpStatus.notFound;
    await response.close();
  }

  Future<void> _handleExportRequest(
    HttpRequest request,
    HttpResponse response,
  ) async {
    try {
      Uint8List? bytes;
      if (_exportProvider != null) {
        bytes = await _exportProvider!();
      }

      // Agar provayder xotiradan bermasa, diskdagi eng so'nggi .tbe.bin faylni topish
      if (bytes == null || bytes.isEmpty) {
        final dir = await AppProjectStorage.projectDirectory();
        final entities = dir.listSync();
        File? latestFile;
        DateTime? latestTime;
        for (final entity in entities) {
          if (entity is File &&
              (entity.path.endsWith('.tbe.bin') ||
                  entity.path.endsWith('.bin'))) {
            final mod = entity.lastModifiedSync();
            if (latestTime == null || mod.isAfter(latestTime)) {
              latestTime = mod;
              latestFile = entity;
            }
          }
        }
        if (latestFile != null) {
          bytes = await latestFile.readAsBytes();
        }
      }

      if (bytes != null && bytes.isNotEmpty) {
        response.statusCode = HttpStatus.ok;
        response.headers.contentType =
            ContentType('application', 'octet-stream');
        response.headers.set(
          'Content-Disposition',
          'attachment; filename="project.tbe.bin"',
        );
        response.add(bytes);
        await response.close();
        return;
      } else {
        response.statusCode = HttpStatus.notFound;
        response.write('No active or saved project available for export');
        await response.close();
        return;
      }
    } catch (e) {
      debugPrint('[WifiSyncHttpServer] Error exporting project: $e');
      response.statusCode = HttpStatus.internalServerError;
      response.write('Export error: $e');
      await response.close();
    }
  }

  Future<void> _handleIncomingProject(
    HttpRequest request,
    HttpResponse response,
  ) async {
    try {
      final queryName =
          request.uri.queryParameters['name'] ?? 'Revit Project';
      final builder = BytesBuilder(copy: false);
      await for (final chunk in request) {
        builder.add(chunk);
      }
      final rawBytes = builder.takeBytes();
      List<int> bodyBytes = rawBytes;

      // Gzip dekompressiya
      final encoding =
          request.headers.value(HttpHeaders.contentEncodingHeader);
      if (encoding == 'gzip' ||
          (rawBytes.length >= 2 &&
              rawBytes[0] == 0x1f &&
              rawBytes[1] == 0x8b)) {
        try {
          bodyBytes = gzip.decode(rawBytes);
        } catch (e) {
          debugPrint(
            '[WifiSyncHttpServer] Gzip decode failed, falling back to raw: $e',
          );
        }
      }

      if (bodyBytes.isEmpty) {
        response.statusCode = HttpStatus.badRequest;
        response.write('Empty body');
        await response.close();
        return;
      }

      // Formatni aniqlash: .tec ZIP ('PK\x03\x04') yoki TBEB binary ('T','B','E','B')
      final isTecPackage = bodyBytes.length >= 4 &&
          bodyBytes[0] == 0x50 &&
          bodyBytes[1] == 0x4B &&
          bodyBytes[2] == 0x03 &&
          bodyBytes[3] == 0x04;
      final isRawBinary = bodyBytes.length >= 4 &&
          bodyBytes[0] == 0x54 &&
          bodyBytes[1] == 0x42 &&
          bodyBytes[2] == 0x45 &&
          bodyBytes[3] == 0x42;
      final isBinary = isTecPackage || isRawBinary;

      final dir = await AppProjectStorage.projectDirectory();
      final stagingDir = Directory(
        '${dir.path}${Platform.pathSeparator}.incoming',
      );
      if (!stagingDir.existsSync()) {
        await stagingDir.create(recursive: true);
      }
      final sanitized = queryName.replaceAll(RegExp(r'[^\w\s\.-]'), '_');
      final stamp = DateTime.now().microsecondsSinceEpoch;

      String savedFilePath;
      String jsonPayload = '';

      if (isBinary) {
        final ext = isTecPackage ? '.tec' : '.tbe.bin';
        final file = File(
          '${stagingDir.path}${Platform.pathSeparator}${sanitized}_$stamp$ext',
        );
        await file.writeAsBytes(bodyBytes);
        savedFilePath = file.path;
      } else {
        jsonPayload = utf8.decode(bodyBytes);
        final file = File(
          '${stagingDir.path}${Platform.pathSeparator}${sanitized}_$stamp.tbe.json',
        );
        await file.writeAsString(jsonPayload);
        savedFilePath = file.path;
      }

      final incoming = SyncIncomingProject(
        projectName: queryName,
        format: isBinary ? SyncIncomingFormat.binary : SyncIncomingFormat.json,
        filePath: savedFilePath,
        jsonPayload: jsonPayload,
        byteCount: bodyBytes.length,
        receivedAt: DateTime.now(),
        sourceAddress: request.connectionInfo?.remoteAddress.address,
      );

      response.statusCode = HttpStatus.ok;
      response.headers.contentType = ContentType.json;
      response.write(jsonEncode(<String, Object?>{
        'success': true,
        'format': isBinary ? 'binary' : 'json',
        'message': 'Project received successfully',
        'bytes': bodyBytes.length,
      }));
      await response.close();

      // Loyihani oqimga (stream) uzatish
      _incomingProjectController.add(incoming);
    } catch (e) {
      debugPrint('[WifiSyncHttpServer] Error handling incoming project: $e');
      response.statusCode = HttpStatus.internalServerError;
      response.write('Error: $e');
      await response.close();
    }
  }

  bool _isAuthorized(HttpRequest request) {
    final expected = authToken;
    final headerToken = request.headers.value('x-arvela-token')?.trim();
    return headerToken == expected;
  }

  /// Moves a staged incoming file into the canonical project directory once the
  /// user explicitly accepts it, preventing rejected transfers from overwriting
  /// an existing saved project with the same name.
  Future<String> promoteIncomingProject(SyncIncomingProject incoming) async {
    final staged = File(incoming.filePath);
    if (!staged.existsSync()) return incoming.filePath;
    final dir = await AppProjectStorage.projectDirectory();
    final sanitized =
        incoming.projectName.replaceAll(RegExp(r'[^\w\s\.-]'), '_');
    final lowerPath = staged.path.toLowerCase();
    final ext = lowerPath.endsWith('.tec')
        ? '.tec'
        : (incoming.isBinary ? '.tbe.bin' : '.tbe.json');
    final targetPath = '${dir.path}${Platform.pathSeparator}$sanitized$ext';
    if (staged.path == targetPath) return targetPath;
    final targetFile = File(targetPath);
    if (targetFile.existsSync()) {
      await targetFile.delete();
    }
    try {
      await staged.rename(targetPath);
    } on FileSystemException {
      await staged.copy(targetPath);
      await staged.delete();
    }
    return targetPath;
  }

  /// Deletes a staged incoming file if the user rejects the incoming transfer.
  Future<void> discardIncomingProject(SyncIncomingProject incoming) async {
    try {
      final staged = File(incoming.filePath);
      if (staged.existsSync()) {
        await staged.delete();
      }
    } catch (_) {}
  }
}
