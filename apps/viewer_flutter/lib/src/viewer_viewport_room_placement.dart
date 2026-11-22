part of 'viewer_app.dart';

/// Revit-like room placement interaction.
///
/// Room detection is cheap and local while the finger moves, so the preview
/// never waits for a native round-trip. Release is the only point at which the
/// authoritative engine is asked to persist the room graph.
extension _ViewerViewportRoomPlacement on _ViewerHomePageState {
  List<RenderScenePoint> _buildInvalidRoomMarker(RenderScenePoint point, [double size = 0.9]) {
    final half = size * 0.5;
    return [
      RenderScenePoint(x: point.x - half, y: point.y - half, z: point.z),
      RenderScenePoint(x: point.x + half, y: point.y - half, z: point.z),
      RenderScenePoint(x: point.x + half, y: point.y + half, z: point.z),
      RenderScenePoint(x: point.x - half, y: point.y + half, z: point.z),
    ];
  }

  void _updateRoomPlacementPreview(RenderSceneTapDetails details) {
    if (details.pointerCount > 1) return;
    final scene = _scene;
    final point = details.modelPoint;
    if (scene == null || point == null) return;

    final plan = RoomPlacementPreviewPlanner.plan(
      scene: scene,
      point: point,
      activeLevelId: _activeLevelId,
      pickedObject: details.pickedObject,
    );
    final area = plan.areaSquareMeters;

    _updateViewportState(() {
      _draftRoom = plan.room;
      _draftRoomPoint = point;
      _draftRoomValid = plan.valid;
      _editStatusMessage = plan.valid
          ? 'Valid room: ${area == null ? '--' : area.toStringAsFixed(2)} m². Qo‘yish uchun bosing/qo‘yib yuboring (Release to place).'
          : 'Xona joylashuvi xato: devorlar bilan to‘liq o‘ralmagan (Not Enclosed).';
      _statusMessage = _editStatusMessage;
    });

    final List<RenderScenePoint> draftPoints;
    final String draftLabel;
    final double? draftArea;
    final String kind;

    if (plan.valid && plan.previewPoints.isNotEmpty) {
      kind = 'room-valid';
      draftPoints = plan.previewPoints;
      draftLabel = plan.room?.metadata['name']?.toString() ??
          plan.room?.metadata['room_name']?.toString() ??
          'Xona';
      draftArea = area;
    } else {
      kind = 'room-invalid';
      draftPoints = _buildInvalidRoomMarker(point);
      draftLabel = 'Yopiq emas';
      draftArea = null;
    }

    _viewportController.setSurfaceDraft(
      RenderSceneSurfaceDraft(
        kind: kind,
        points: draftPoints,
        closed: true,
        label: draftLabel,
        areaSquareMeters: draftArea,
      ),
    );
  }

  Future<void> _commitRoomPlacement({RenderScenePoint? point}) async {
    final scene = _scene;
    final roomPreview = _draftRoom;
    final targetPoint = point ?? _draftRoomPoint;
    if (scene == null || !_draftRoomValid || roomPreview == null) {
      if (mounted) {
        _updateViewportState(() {
          _editStatusMessage =
              'Xona joylashtirilmadi: hudud devorlar bilan to‘liq o‘ralmagan (Not Enclosed).';
          _statusMessage = _editStatusMessage;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              '⚠️ Xona joylashtirilmadi: Hudud devorlar bilan to‘liq o‘ralmagan (Not Enclosed). Devorlar tutashganini tekshiring.',
            ),
            backgroundColor: Color(0xFFD97706),
            duration: Duration(seconds: 3),
          ),
        );
      }
      return;
    }

    try {
      RenderSceneObject? committedRoom = roomPreview;
      final repository = _engineRepository;
      if (_engineBackedMode && repository != null) {
        final result = await _authoringCommands.detectRooms();
        final resultScene = result.scene;
        if (resultScene == null) {
          throw StateError('Room detection returned no scene.');
        }
        committedRoom = (targetPoint != null
                ? RenderSceneEditor.roomContainingPoint(
                    resultScene,
                    targetPoint,
                    levelId: _activeLevelId,
                  )
                : null) ??
            (targetPoint != null
                ? RenderSceneEditor.roomContainingPoint(
                    resultScene,
                    targetPoint,
                  )
                : null) ??
            (roomPreview.elementId != null
                ? resultScene.objectById(roomPreview.elementId)
                : null) ??
            (roomPreview.bounds.isFinite
                ? RenderSceneEditor.roomContainingPoint(
                    resultScene,
                    roomPreview.bounds.center,
                  )
                : null) ??
            resultScene.objects
                .where((o) => o.kindKey == 'room')
                .firstOrNull ??
            roomPreview;

        await _applyEngineSceneResult(
          result,
          message: 'Room placed and room quantities updated.',
        );
      } else {
        final nextScene = RenderSceneEditor.detectRooms(scene);
        committedRoom = (targetPoint != null
                ? RenderSceneEditor.roomContainingPoint(
                    nextScene,
                    targetPoint,
                    levelId: _activeLevelId,
                  )
                : null) ??
            (targetPoint != null
                ? RenderSceneEditor.roomContainingPoint(
                    nextScene,
                    targetPoint,
                  )
                : null) ??
            (roomPreview.elementId != null
                ? nextScene.objectById(roomPreview.elementId)
                : null) ??
            (roomPreview.bounds.isFinite
                ? RenderSceneEditor.roomContainingPoint(
                    nextScene,
                    roomPreview.bounds.center,
                  )
                : null) ??
            nextScene.objects
                .where((o) => o.kindKey == 'room')
                .firstOrNull ??
            roomPreview;

        await _applySceneChange(
          nextScene,
          message: 'Room placed and room quantities updated.',
        );
      }

      final id = committedRoom.elementId;
      if (id != null) {
        await _viewportController.selectElement(id.toString());
        await _viewportController.highlightElement(id.toString());
      }
      await _clearDraft();

      if (mounted) {
        final roomName = committedRoom.metadata['name']?.toString() ??
            committedRoom.metadata['room_name']?.toString() ??
            'Xona';
        final roomArea = committedRoom.metadata['area_m2'];
        final areaStr =
            roomArea is num ? '${roomArea.toStringAsFixed(1)} m²' : '';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '✓ Xona qo‘yildi: $roomName${areaStr.isNotEmpty ? " ($areaStr)" : ""}',
            ),
            backgroundColor: const Color(0xFF059669),
            duration: const Duration(seconds: 2),
          ),
        );
      }
    } catch (error) {
      if (!mounted) return;
      _updateViewportState(() {
        _editStatusMessage = 'Room placement failed: $error';
        _statusMessage = _editStatusMessage;
      });
    }
  }
}
