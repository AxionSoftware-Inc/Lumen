// ignore_for_file: unused_element, unused_element_parameter

part of 'viewer_app.dart';

/// Section creation/deletion dialogs and plan view range controls.
extension _ViewerWorkspaceSectionDialog on _ViewerHomePageState {
  Future<void> _setPlanViewRangeMeters(double value) async {
    if (!value.isFinite || value <= 0.05) {
      return;
    }
    _updateViewportState(() {
      _planViewRangeMeters = value.clamp(0.1, 20.0);
      _statusMessage =
          'Plan view range: ${_projectUnitSettings.formatLength(_planViewRangeMeters)}';
    });
    final scene = _scene;
    if (scene != null && _projectionMode == RenderSceneProjectionMode.topDown) {
      await _viewportController.updateRenderScene(_sceneForViewport(scene));
      await _viewportController.setVisibleKinds(_visibleKinds);
    }
  }

  Future<void> _showSectionDialog() async {
    final scene = _scene;
    if (scene == null || _workspaceBusy || !mounted) return;
    await _startSectionDrafting();
  }

  Future<void> _startSectionDrafting() async {
    final scene = _scene;
    if (scene == null || _workspaceBusy || !mounted) return;

    if (_projectionMode != RenderSceneProjectionMode.topDown) {
      await _setProjectionMode(RenderSceneProjectionMode.topDown);
    }

    await _setInteractionMode(RenderSceneInteractionMode.addSection);
    _updateViewportState(() {
      _draftSectionStart = null;
      _draftSectionEnd = null;
      _editStatusMessage =
          'Qirqim (Section) chizish: rejadagi boshlang‘ich nuqtani bosing yoki torting.';
      _statusMessage = _editStatusMessage;
    });
    _viewportController.setSectionDraft(null);
  }

  String _nextAvailableSectionName() {
    final scene = _scene;
    final existingNames =
        scene?.sections.map((s) => s.name.trim().toLowerCase()).toSet() ??
            <String>{};
    for (var i = 1; i <= 100; i++) {
      if (!existingNames.contains('section $i')) {
        return 'Section $i';
      }
    }
    return 'Section ${(scene?.sections.length ?? 0) + 1}';
  }

  void _updateSectionDraftPreview(
    RenderScenePoint start,
    RenderScenePoint end,
  ) {
    final name = _nextAvailableSectionName();
    final draft = RenderSceneSection(name: name, start: start, end: end);
    _draftSectionEnd = end;
    _viewportController.setSectionDraft(draft);
    _updateViewportState(() {
      final dist = start.distanceTo(end);
      _editStatusMessage =
          'Qirqim ($name): ${_projectUnitSettings.formatLength(dist)}';
      _statusMessage = _editStatusMessage;
    });
  }

  Future<void> _handleAddSectionTap(RenderScenePoint? modelPoint) async {
    if (modelPoint == null) {
      _updateViewportState(() {
        _editStatusMessage =
            'Qirqim nuqtasini belgilash uchun 2D rejani bosing.';
        _statusMessage = _editStatusMessage;
      });
      return;
    }

    final snappedPoint =
        _snapDraftToGrid ? _snapPoint(modelPoint) : modelPoint;

    if (_draftSectionStart == null) {
      _updateViewportState(() {
        _draftSectionStart = snappedPoint;
        _draftSectionEnd = snappedPoint;
        _editStatusMessage =
            'Boshlang‘ich nuqta qo‘yildi. Qirqim oxirgi nuqtasini bosing yoki torting.';
        _statusMessage = _editStatusMessage;
      });
      _updateSectionDraftPreview(snappedPoint, snappedPoint);
      return;
    }

    final start = _draftSectionStart!;
    final end = snappedPoint;
    if (start.distanceTo(end) < 0.3) {
      return;
    }

    await _commitSectionDraft(start, end);
  }

  Future<void> _commitSectionDraft(
    RenderScenePoint start,
    RenderScenePoint end,
  ) async {
    final scene = _scene;
    if (scene == null) return;

    final name = _nextAvailableSectionName();
    final newSection = RenderSceneSection(
      name: name,
      start: start,
      end: end,
    );

    final nextScene = RenderSceneEditor.addSection(
      scene: scene,
      section: newSection,
    );

    _viewportController.setSectionDraft(null);

    _updateViewportState(() {
      _scene = nextScene;
      _draftSectionStart = null;
      _draftSectionEnd = null;
      _interactionMode = RenderSceneInteractionMode.select;
      _projectHasChanges = true;
      _statusMessage = 'Qirqim "$name" yaratildi';
      _editStatusMessage = null;
    });

    await _viewportController.updateRenderScene(_sceneForViewport(nextScene));

    if (mounted) {
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Qirqim "$name" yaratildi'),
          action: SnackBarAction(
            label: 'Ochish',
            onPressed: () => _openSectionViewTab(newSection),
          ),
          duration: const Duration(seconds: 4),
        ),
      );
    }
  }

  Future<void> _deleteSection(RenderSceneSection section) async {
    final scene = _scene;
    if (scene == null || _workspaceBusy || !mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text("Qirqimni o'chirish: ${section.name}"),
        content: Text(
          'Haqiqatan ham "${section.name}" qirqimini loyihadan o\'chirmoqchimisiz?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Bekor qilish'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
            ),
            child: const Text("O'chirish"),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    unawaited(_closeOpenedViewTab('section-${section.name}'));
    final nextScene = RenderSceneEditor.removeSection(
      scene: scene,
      sectionName: section.name,
    );
    _updateViewportState(() {
      _scene = nextScene;
      if (_activeSectionView?.name == section.name) {
        _activeSectionView = null;
      }
      _projectHasChanges = true;
      _statusMessage = "${section.name} o'chirildi";
    });
    if (_activeSectionView == null) {
      await _viewportController.setSectionView(null);
    }
    await _viewportController.updateRenderScene(_sceneForViewport(nextScene));
  }


}
