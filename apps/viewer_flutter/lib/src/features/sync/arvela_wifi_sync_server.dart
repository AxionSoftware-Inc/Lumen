import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import '../../core/infrastructure/storage/app_project_storage.dart';

class ArvelaWifiSyncServer {
  ArvelaWifiSyncServer({
    required this.onProjectReceived,
    this.onExportBinaryRequested,
    this.port = 48888,
  });

  final Future<void> Function(String json, String projectName, {String? filePath}) onProjectReceived;
  final Future<Uint8List?> Function()? onExportBinaryRequested;
  final int port;

  HttpServer? _server;
  bool _running = false;

  bool get isRunning => _running;
  int? get actualPort => _server?.port;

  Future<void> start() async {
    if (_running) return;
    try {
      _server = await HttpServer.bind(
        InternetAddress.anyIPv4,
        port,
        shared: true,
      );
      _running = true;
      debugPrint('[ArvelaSync] Wi-Fi Sync Server listening on port ${_server?.port}');
      _server?.listen(_handleRequest, onError: (Object error) {
        debugPrint('[ArvelaSync] Server error: $error');
      });
    } catch (e) {
      debugPrint('[ArvelaSync] Failed to bind sync server: $e');
    }
  }

  Future<void> stop() async {
    _running = false;
    await _server?.close(force: true);
    _server = null;
    debugPrint('[ArvelaSync] Wi-Fi Sync Server stopped');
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

    if (request.method == 'GET' && (path == '/' || path == '/status' || path == '/ping')) {
      response.statusCode = HttpStatus.ok;
      response.headers.contentType = ContentType.json;
      response.write(jsonEncode(<String, Object?>{
        'app': 'Arvela BIM',
        'status': 'ready',
        'device': Platform.operatingSystem,
        'timestamp': DateTime.now().toIso8601String(),
      }));
      await response.close();
      return;
    }

    if (request.method == 'GET' && (path == '/export/binary' || path == '/export/project' || path == '/export')) {
      try {
        Uint8List? bytes;
        if (onExportBinaryRequested != null) {
          bytes = await onExportBinaryRequested!();
        }
        if (bytes == null || bytes.isEmpty) {
          final dir = await AppProjectStorage.projectDirectory();
          final entities = dir.listSync();
          File? latestFile;
          DateTime? latestTime;
          for (final entity in entities) {
            if (entity is File && (entity.path.endsWith('.tbe.bin') || entity.path.endsWith('.bin'))) {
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
          response.headers.contentType = ContentType('application', 'octet-stream');
          response.headers.set('Content-Disposition', 'attachment; filename="project.tbe.bin"');
          response.add(bytes);
          await response.close();
          return;
        } else {
          response.statusCode = HttpStatus.notFound;
          response.write('No project available for export');
          await response.close();
          return;
        }
      } catch (e) {
        debugPrint('[ArvelaSync] Error handling project export: $e');
        response.statusCode = HttpStatus.internalServerError;
        response.write('Export error: $e');
        await response.close();
        return;
      }
    }

    if (request.method == 'POST' && (path == '/project' || path == '/sync')) {
      try {
        final queryName = request.uri.queryParameters['name'] ?? 'Revit Project';
        final rawBytes = await request.fold<List<int>>(<int>[], (prev, chunk) => prev..addAll(chunk));
        List<int> bodyBytes = rawBytes;
        final encoding = request.headers.value(HttpHeaders.contentEncodingHeader);
        if (encoding == 'gzip' || (rawBytes.length >= 2 && rawBytes[0] == 0x1f && rawBytes[1] == 0x8b)) {
          try {
            bodyBytes = gzip.decode(rawBytes);
          } catch (e) {
            debugPrint('[ArvelaSync] Gzip decode failed, falling back to raw bytes: $e');
          }
        }

        if (bodyBytes.isEmpty) {
          response.statusCode = HttpStatus.badRequest;
          response.write('Empty body');
          await response.close();
          return;
        }

        final isBinary = (bodyBytes.length >= 4 &&
            bodyBytes[0] == 0x54 && // 'T'
            bodyBytes[1] == 0x42 && // 'B'
            bodyBytes[2] == 0x45 && // 'E'
            bodyBytes[3] == 0x42);   // 'B'

        String? savedFilePath;
        String jsonPayload = '';

        try {
          final dir = await AppProjectStorage.projectDirectory();
          final sanitized = queryName.replaceAll(RegExp(r'[^\w\s\.-]'), '_');
          if (isBinary) {
            final file = File('${dir.path}${Platform.pathSeparator}$sanitized.tbe.bin');
            await file.writeAsBytes(bodyBytes);
            savedFilePath = file.path;
            debugPrint('[ArvelaSync] Binary project saved: ${file.path} (${bodyBytes.length} bytes)');
          } else {
            jsonPayload = utf8.decode(bodyBytes);
            final file = File('${dir.path}${Platform.pathSeparator}$sanitized.tbe.json');
            await file.writeAsString(jsonPayload);
            savedFilePath = file.path;
            debugPrint('[ArvelaSync] JSON project saved: ${file.path} (${bodyBytes.length} bytes)');
          }
        } catch (e) {
          debugPrint('[ArvelaSync] Could not save project file: $e');
        }

        response.statusCode = HttpStatus.ok;
        response.headers.contentType = ContentType.json;
        response.write(jsonEncode(<String, Object?>{
          'success': true,
          'format': isBinary ? 'binary' : 'json',
          'message': 'Project received successfully',
          'bytes': bodyBytes.length,
        }));
        await response.close();

        // Trigger opening in app
        unawaited(onProjectReceived(
          jsonPayload,
          queryName,
          filePath: savedFilePath,
        ));
      } catch (e) {
        debugPrint('[ArvelaSync] Error handling project upload: $e');
        response.statusCode = HttpStatus.internalServerError;
        response.write('Error: $e');
        await response.close();
      }
      return;
    }

    response.statusCode = HttpStatus.notFound;
    await response.close();
  }
}
