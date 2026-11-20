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

    final existingNames =
        scene.sections.map((s) => s.name.trim().toLowerCase()).toSet();
    var defaultName = 'Section 1';
    for (var i = 1; i <= 50; i++) {
      if (!existingNames.contains('section $i')) {
        defaultName = 'Section $i';
        break;
      }
    }

    final nameController = TextEditingController(text: defaultName);
    var isLongitudinal = true; // true = Bo'ylama (X), false = Ko'ndalang (Y)
    var lookPositive = false; // Direction
    var positionPercent = 50.0;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        final theme = Theme.of(dialogContext);
        return StatefulBuilder(
          builder: (context, setState) {
            return AlertDialog(
              title: Row(
                children: [
                  Icon(Icons.content_cut_outlined,
                      color: theme.colorScheme.primary),
                  const SizedBox(width: 8),
                  const Text('Yangi qirqim (Section)'),
                ],
              ),
              content: SizedBox(
                width: 360,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: nameController,
                      decoration: const InputDecoration(
                        labelText: 'Qirqim nomi',
                        hintText: 'Masalan: Section 1',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      "Yo'nalish (Orientation)",
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 8),
                    SegmentedButton<bool>(
                      segments: const [
                        ButtonSegment<bool>(
                          value: true,
                          icon: Icon(Icons.swap_horiz),
                          label: Text("Bo'ylama (X)"),
                        ),
                        ButtonSegment<bool>(
                          value: false,
                          icon: Icon(Icons.swap_vert),
                          label: Text("Ko'ndalang (Y)"),
                        ),
                      ],
                      selected: {isLongitudinal},
                      onSelectionChanged: (Set<bool> newSelection) {
                        setState(() {
                          isLongitudinal = newSelection.first;
                        });
                      },
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Qarash tomoni (View direction)',
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 8),
                    SegmentedButton<bool>(
                      segments: isLongitudinal
                          ? const [
                              ButtonSegment<bool>(
                                value: false,
                                icon: Icon(Icons.arrow_downward, size: 16),
                                label: Text('Janub (South)'),
                              ),
                              ButtonSegment<bool>(
                                value: true,
                                icon: Icon(Icons.arrow_upward, size: 16),
                                label: Text('Shimol (North)'),
                              ),
                            ]
                          : const [
                              ButtonSegment<bool>(
                                value: false,
                                icon: Icon(Icons.arrow_forward, size: 16),
                                label: Text('Sharq (East)'),
                              ),
                              ButtonSegment<bool>(
                                value: true,
                                icon: Icon(Icons.arrow_back, size: 16),
                                label: Text("G'arb (West)"),
                              ),
                            ],
                      selected: {lookPositive},
                      onSelectionChanged: (Set<bool> newSelection) {
                        setState(() {
                          lookPositive = newSelection.first;
                        });
                      },
                    ),
                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          "Kesim o'rni (Joylashuv)",
                          style: theme.textTheme.labelMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          '${positionPercent.round()}%',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.primary,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                    Slider(
                      value: positionPercent,
                      min: 10,
                      max: 90,
                      divisions: 16,
                      label: '${positionPercent.round()}%',
                      onChanged: (val) {
                        setState(() {
                          positionPercent = val;
                        });
                      },
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(false),
                  child: const Text('Bekor qilish'),
                ),
                FilledButton.icon(
                  onPressed: () => Navigator.of(dialogContext).pop(true),
                  icon: const Icon(Icons.check, size: 18),
                  label: const Text('Yaratish'),
                ),
              ],
            );
          },
        );
      },
    );

    if (confirmed != true || !mounted) return;

    final trimmedName = nameController.text.trim().isEmpty
        ? defaultName
        : nameController.text.trim();

    final margin =
        math.max(scene.bounds.width, scene.bounds.depth) * 0.08 + 0.5;
    final ratio = (positionPercent / 100.0).clamp(0.05, 0.95);

    RenderScenePoint start;
    RenderScenePoint end;

    if (isLongitudinal) {
      final y = scene.bounds.min.y + scene.bounds.depth * ratio;
      if (!lookPositive) {
        // Look South (start.x < end.x => rawDx > 0)
        start = RenderScenePoint(x: scene.bounds.min.x - margin, y: y, z: 0);
        end = RenderScenePoint(x: scene.bounds.max.x + margin, y: y, z: 0);
      } else {
        // Look North (start.x > end.x => rawDx < 0)
        start = RenderScenePoint(x: scene.bounds.max.x + margin, y: y, z: 0);
        end = RenderScenePoint(x: scene.bounds.min.x - margin, y: y, z: 0);
      }
    } else {
      final x = scene.bounds.min.x + scene.bounds.width * ratio;
      if (!lookPositive) {
        // Look East (start.y < end.y => rawDy > 0)
        start = RenderScenePoint(x: x, y: scene.bounds.min.y - margin, z: 0);
        end = RenderScenePoint(x: x, y: scene.bounds.max.y + margin, z: 0);
      } else {
        // Look West (start.y > end.y => rawDy < 0)
        start = RenderScenePoint(x: x, y: scene.bounds.max.y + margin, z: 0);
        end = RenderScenePoint(x: x, y: scene.bounds.min.y - margin, z: 0);
      }
    }

    final newSection = RenderSceneSection(
      name: trimmedName,
      start: start,
      end: end,
    );

    final nextScene =
        RenderSceneEditor.addSection(scene: scene, section: newSection);
    _updateViewportState(() {
      _scene = nextScene;
      _projectHasChanges = true;
      _statusMessage = '${newSection.name} yaratildi';
    });

    await _viewportController.updateRenderScene(_sceneForViewport(nextScene));
    await _openSectionViewTab(newSection);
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
