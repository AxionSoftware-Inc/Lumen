import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../sync/arvela_wifi_sync_server.dart';

/// Connects the active workspace to [SyncCoordinatorService] for live
/// project export and incoming Wi-Fi project handoff dialogs.
class WorkspaceSyncBridge {
  WorkspaceSyncBridge({
    required SyncCoordinatorService? syncCoordinator,
    required Future<Uint8List?> Function() exportBinaryIfAvailable,
    required Future<void> Function(
      String jsonPayload, {
      required String projectName,
      String? sourcePath,
    }) onIncomingProjectAccepted,
    required bool Function() isMounted,
    required BuildContext Function() contextProvider,
  })  : _syncCoordinator = syncCoordinator,
        _exportBinaryIfAvailable = exportBinaryIfAvailable,
        _onIncomingProjectAccepted = onIncomingProjectAccepted,
        _isMounted = isMounted,
        _contextProvider = contextProvider;

  final SyncCoordinatorService? _syncCoordinator;
  final Future<Uint8List?> Function() _exportBinaryIfAvailable;
  final Future<void> Function(
    String jsonPayload, {
    required String projectName,
    String? sourcePath,
  }) _onIncomingProjectAccepted;
  final bool Function() _isMounted;
  final BuildContext Function() _contextProvider;

  StreamSubscription<SyncIncomingProject>? _incomingProjectSubscription;

  void attach() {
    final sync = _syncCoordinator;
    if (sync == null) return;
    sync.setWorkspaceActive(true);
    sync.registerActiveProjectExporter(() async {
      try {
        return await _exportBinaryIfAvailable();
      } catch (e) {
        debugPrint('[ViewerHomePage] Error exporting live binary project: $e');
        return null;
      }
    });

    _incomingProjectSubscription = sync.incomingProjects.listen((project) async {
      if (!_isMounted()) return;
      final accepted = await SyncIncomingDialog.show(
        _contextProvider(),
        project: project,
      );
      if (accepted == true && _isMounted()) {
        final finalPath =
            await sync.promoteIncomingProject(project);
        if (!_isMounted()) return;
        unawaited(
          _onIncomingProjectAccepted(
            project.jsonPayload,
            projectName: project.projectName,
            sourcePath: finalPath,
          ),
        );
      } else {
        unawaited(sync.discardIncomingProject(project));
      }
    });
  }

  void dispose() {
    _incomingProjectSubscription?.cancel();
    _incomingProjectSubscription = null;
    _syncCoordinator?.unregisterActiveProjectExporter();
    _syncCoordinator?.setWorkspaceActive(false);
  }
}
