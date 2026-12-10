import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'google_auth_service.dart';

final class GoogleDriveBimFile {
  const GoogleDriveBimFile({
    required this.id,
    required this.name,
    required this.sizeBytes,
    required this.modifiedTime,
  });

  final String id;
  final String name;
  final int sizeBytes;
  final DateTime modifiedTime;
}

/// Google Drive REST v3 client sharing the `Kanso BIM` folder with the
/// Kanso Revit Desktop connector (`GoogleDriveSyncService.cs`).
final class GoogleDriveService {
  GoogleDriveService._();

  static final GoogleDriveService instance = GoogleDriveService._();
  static const String _folderName = 'Kanso BIM';

  Future<String> _requireToken() async {
    final token = await GoogleAuthService.instance.authorizeDriveToken();
    if (token == null || token.isEmpty) {
      throw StateError(
        GoogleAuthService.instance.lastError.value ??
            'Google Drive ruxsati olinmadi.',
      );
    }
    return token;
  }

  Future<String> _ensureKansoFolderId(String token) async {
    final client = HttpClient();
    try {
      final q = Uri.encodeQueryComponent(
        "name='$_folderName' and mimeType='application/vnd.google-apps.folder' and trashed=false",
      );
      final listReq = await client.getUrl(
        Uri.parse(
          'https://www.googleapis.com/drive/v3/files?q=$q&fields=files(id,name)&pageSize=5',
        ),
      );
      listReq.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      final listRes = await listReq.close();
      final listBody = await utf8.decodeStream(listRes);
      if (listRes.statusCode >= 200 && listRes.statusCode < 300) {
        final decoded = jsonDecode(listBody) as Map<String, dynamic>;
        final files = decoded['files'] as List<dynamic>? ?? const <dynamic>[];
        if (files.isNotEmpty) {
          return (files.first as Map<String, dynamic>)['id'] as String;
        }
      }

      final createReq = await client.postUrl(
        Uri.parse('https://www.googleapis.com/drive/v3/files?fields=id'),
      );
      createReq.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      createReq.headers.contentType = ContentType.json;
      createReq.write(
        jsonEncode(<String, String>{
          'name': _folderName,
          'mimeType': 'application/vnd.google-apps.folder',
        }),
      );
      final createRes = await createReq.close();
      final createBody = await utf8.decodeStream(createRes);
      if (createRes.statusCode < 200 || createRes.statusCode >= 300) {
        throw HttpException('Drive folder creation failed: $createBody');
      }
      final created = jsonDecode(createBody) as Map<String, dynamic>;
      return created['id'] as String;
    } finally {
      client.close(force: true);
    }
  }

  Future<List<GoogleDriveBimFile>> listProjects() async {
    final token = await _requireToken();
    final folderId = await _ensureKansoFolderId(token);
    final client = HttpClient();
    try {
      final q = Uri.encodeQueryComponent(
        "('$folderId' in parents or sharedWithMe=true) and trashed=false",
      );
      final req = await client.getUrl(
        Uri.parse(
          'https://www.googleapis.com/drive/v3/files?q=$q&orderBy=modifiedTime%20desc&fields=files(id,name,size,modifiedTime)&pageSize=50',
        ),
      );
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      final res = await req.close();
      final body = await utf8.decodeStream(res);
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw HttpException('Drive list failed: $body');
      }
      final decoded = jsonDecode(body) as Map<String, dynamic>;
      final files = decoded['files'] as List<dynamic>? ?? const <dynamic>[];
      final out = <GoogleDriveBimFile>[];
      for (final raw in files) {
        final m = raw as Map<String, dynamic>;
        final name = (m['name'] as String?) ?? '';
        if (!name.toLowerCase().endsWith('.tbe.bin') &&
            !name.toLowerCase().endsWith('.tec')) {
          continue;
        }
        out.add(
          GoogleDriveBimFile(
            id: m['id'] as String,
            name: name,
            sizeBytes: int.tryParse('${m['size'] ?? 0}') ?? 0,
            modifiedTime: DateTime.tryParse('${m['modifiedTime'] ?? ''}') ??
                DateTime.now(),
          ),
        );
      }
      return out;
    } finally {
      client.close(force: true);
    }
  }

  Future<Uint8List> downloadProject(String fileId) async {
    final token = await _requireToken();
    final client = HttpClient();
    try {
      final req = await client.getUrl(
        Uri.parse('https://www.googleapis.com/drive/v3/files/$fileId?alt=media'),
      );
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      final res = await req.close();
      if (res.statusCode < 200 || res.statusCode >= 300) {
        final err = await utf8.decodeStream(res);
        throw HttpException('Drive download failed: $err');
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in res) {
        builder.add(chunk);
      }
      return builder.takeBytes();
    } finally {
      client.close(force: true);
    }
  }

  Future<String> uploadProject({
    required String fileName,
    required Uint8List bytes,
  }) async {
    final token = await _requireToken();
    final folderId = await _ensureKansoFolderId(token);
    final client = HttpClient();
    try {
      final boundary = 'kanso_${DateTime.now().millisecondsSinceEpoch}';
      final metaJson = jsonEncode(<String, dynamic>{
        'name': fileName,
        'parents': <String>[folderId],
      });
      final header = utf8.encode(
        '--$boundary\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n$metaJson\r\n'
        '--$boundary\r\nContent-Type: application/octet-stream\r\n\r\n',
      );
      final footer = utf8.encode('\r\n--$boundary--\r\n');

      final req = await client.postUrl(
        Uri.parse(
          'https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart&fields=id,name',
        ),
      );
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      req.headers.set(
        HttpHeaders.contentTypeHeader,
        'multipart/related; boundary=$boundary',
      );
      req.contentLength = header.length + bytes.length + footer.length;
      req.add(header);
      req.add(bytes);
      req.add(footer);

      final res = await req.close();
      final body = await utf8.decodeStream(res);
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw HttpException('Drive upload failed: $body');
      }
      final decoded = jsonDecode(body) as Map<String, dynamic>;
      return decoded['id'] as String;
    } finally {
      client.close(force: true);
    }
  }
}
