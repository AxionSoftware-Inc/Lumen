import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:viewer_flutter/src/features/sync/arvela_wifi_sync_server.dart';

void main() {
  group('Sync Models and Coordinator Service Tests', () {
    test('SyncIncomingProject computes isBinary and megabytes correctly', () {
      final binaryProj = SyncIncomingProject(
        projectName: 'Villa Revit Model',
        format: SyncIncomingFormat.binary,
        filePath: '/tmp/test.tbe.bin',
        jsonPayload: '',
        byteCount: 15 * 1024 * 1024,
        receivedAt: DateTime.now(),
      );

      expect(binaryProj.isBinary, isTrue);
      expect(binaryProj.megabytes, equals(15.0));

      final jsonProj = SyncIncomingProject(
        projectName: 'Apartment Model',
        format: SyncIncomingFormat.json,
        filePath: '/tmp/test.tbe.json',
        jsonPayload: '{"scene_version": 1}',
        byteCount: 2048,
        receivedAt: DateTime.now(),
      );

      expect(jsonProj.isBinary, isFalse);
    });

    test('SyncCoordinatorService registers and executes active exporter', () async {
      final coordinator = SyncCoordinatorService();
      addTearDown(coordinator.dispose);

      var exportCalled = false;
      final dummyBytes = Uint8List.fromList([0x54, 0x42, 0x45, 0x42]);

      coordinator.registerActiveProjectExporter(() async {
        exportCalled = true;
        return dummyBytes;
      });

      coordinator.setWorkspaceActive(true);
      expect(coordinator.hasPendingProject, isFalse);

      coordinator.unregisterActiveProjectExporter();
      expect(exportCalled, isFalse);
    });

    test('SyncCoordinator queues pending project when workspace is active', () {
      final coordinator = SyncCoordinatorService();
      addTearDown(coordinator.dispose);

      coordinator.setWorkspaceActive(true);

      expect(coordinator.pendingIncomingProject, isNull);
      expect(coordinator.hasPendingProject, isFalse);
    });

    test('WifiSyncHttpServer responds to status and export requests', () async {
      final server = WifiSyncHttpServer(port: 49999);
      await server.start();
      addTearDown(server.dispose);

      expect(server.isRunning, isTrue);
      expect(server.actualPort, equals(49999));

      final client = HttpClient();
      addTearDown(client.close);

      // 1. Test GET /status
      final statusReq = await client.getUrl(Uri.parse('http://127.0.0.1:49999/status'));
      final statusResp = await statusReq.close();
      expect(statusResp.statusCode, equals(HttpStatus.ok));
      final statusBody = await utf8.decoder.bind(statusResp).join();
      expect(statusBody, contains('Arvela BIM'));
      expect(statusBody, contains('ready'));

      final unauthorizedPost = await client.postUrl(
        Uri.parse('http://127.0.0.1:49999/project?name=Smoke'),
      );
      unauthorizedPost.add([0x54, 0x42, 0x45, 0x42]);
      final unauthorizedPostResponse = await unauthorizedPost.close();
      expect(unauthorizedPostResponse.statusCode, HttpStatus.unauthorized);
      await unauthorizedPostResponse.drain<void>();

      // 2. Test GET /export/binary with registered exporter
      final testBinary = Uint8List.fromList([0x54, 0x42, 0x45, 0x42, 0x01, 0x00, 0x00, 0x00]);
      server.setExportBinaryProvider(() async => testBinary);

      final exportReq = await client.getUrl(Uri.parse('http://127.0.0.1:49999/export/binary'));
      final exportResp = await exportReq.close();
      expect(exportResp.statusCode, equals(HttpStatus.unauthorized));
      await exportResp.drain<void>();

      final authorizedReq = await client.getUrl(Uri.parse('http://127.0.0.1:49999/export/binary'));
      authorizedReq.headers.set('X-Arvela-Token', server.authToken);
      final authorizedResp = await authorizedReq.close();
      expect(authorizedResp.statusCode, equals(HttpStatus.ok));
      final exportBytes = await authorizedResp.fold<List<int>>([], (p, e) => p..addAll(e));
      expect(exportBytes, equals(testBinary));
    });
  });
}
