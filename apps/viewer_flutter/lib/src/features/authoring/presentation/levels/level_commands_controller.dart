import 'dart:async';

import 'package:flutter/material.dart';

import '../../../../core/application/engine/viewer_engine_contracts.dart';
import '../../../../core/application/engine/viewer_project_session.dart';
import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../core/domain/units/project_unit_settings.dart';
import '../../../elements/application/opening_element_parameters.dart';
import '../../../elements/application/wall_element_parameters.dart';
import '../../../viewer/presentation/inspector/numeric_field.dart';
import '../../../viewer/presentation/workspace/viewer_workspace_ui_controller.dart';
import '../../../viewer/presentation/workspace/workspace_session_state.dart';
import '../../application/authoring_command_service.dart';
import '../../application/scene/render_scene_editor.dart';
import '../../application/unified_scene_mutation_coordinator.dart';
import '../clipboard/bim_clipboard_service.dart';
import 'level_management.dart';

/// Coordinates level creation, editing, elevation moves, level-manager dialogs,
/// and wall/opening level-constraint dialogs.
class LevelCommandsController {
  const LevelCommandsController({
    required this.uiController,
    required this.sessionState,
    required this.authoringCommands,
    required this.mutationCoordinator,
    required this.clipboard,
    required this.getContext,
    required this.isMounted,
    required this.isEngineBacked,
    required this.getEngineRepository,
    required this.activeLevel,
    required this.setActiveLevel,
    required this.applyEngineSceneResult,
    required this.applySceneChange,
    required this.notifyState,
  });

  final ViewerWorkspaceUiController uiController;
  final WorkspaceSessionState sessionState;
  final AuthoringCommandService authoringCommands;
  final UnifiedSceneMutationCoordinator mutationCoordinator;
  final BimClipboardService clipboard;
  final BuildContext Function() getContext;
  final bool Function() isMounted;
  final bool Function() isEngineBacked;
  final ViewerEngineSession? Function() getEngineRepository;
  final RenderSceneLevel? Function(RenderScene scene) activeLevel;
  final Future<void> Function(int levelId) setActiveLevel;
  final Future<void> Function(RenderSceneLoadResult result, {required String message}) applyEngineSceneResult;
  final Future<void> Function(RenderScene scene, {required String message}) applySceneChange;
  final void Function(VoidCallback fn) notifyState;

  Future<void> showCreateLevelDialog() async {
    final scene = sessionState.scene;
    if (scene == null) {
      return;
    }
    final suggestedIndex = scene.levels.length + 1;
    final currentLevel = activeLevel(scene);
    final defaultElevation = currentLevel == null
        ? 0.0
        : currentLevel.elevationMeters + currentLevel.defaultWallHeightMeters;
    final nameController = TextEditingController(text: 'Level $suggestedIndex');
    final elevationController = TextEditingController(
      text: sessionState.units.formatLength(
        defaultElevation,
        withUnit: false,
      ),
    );
    final heightController = TextEditingController(
      text: sessionState.units.formatLength(
        currentLevel?.defaultWallHeightMeters ??
            RenderSceneEditor.defaultWallHeightMeters,
        withUnit: false,
      ),
    );

    final payload =
        await showDialog<({String name, double elevation, double wallHeight})>(
      context: getContext(),
      builder: (BuildContext context) {
        return AlertDialog(
          title: const Text('Create level'),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                TextField(
                  controller: nameController,
                  decoration: const InputDecoration(
                    labelText: 'Name',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                NumericField(
                  label: 'Elevation (${sessionState.units.lengthSymbol})',
                  controller: elevationController,
                  onChanged: (_) {},
                ),
                NumericField(
                  label:
                      'Default wall height (${sessionState.units.lengthSymbol})',
                  controller: heightController,
                  onChanged: (_) {},
                ),
              ],
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                final name = nameController.text.trim();
                final elevationDisplay =
                    double.tryParse(elevationController.text.trim());
                final wallHeightDisplay =
                    double.tryParse(heightController.text.trim());
                final elevation = elevationDisplay == null
                    ? null
                    : sessionState.units.toMeters(elevationDisplay);
                final wallHeight = wallHeightDisplay == null
                    ? null
                    : sessionState.units.toMeters(wallHeightDisplay);
                if (name.isEmpty ||
                    elevation == null ||
                    wallHeight == null ||
                    wallHeight <= 0) {
                  return;
                }
                Navigator.of(context).pop((
                  name: name,
                  elevation: elevation,
                  wallHeight: wallHeight,
                ));
              },
              child: const Text('Create'),
            ),
          ],
        );
      },
    );

    if (!isMounted() || payload == null) {
      return;
    }

    await mutationCoordinator.execute(
      scene: scene,
      message: 'Level created.',
      engineAction: (commands) => commands.createLevel(
        name: payload.name,
        elevationMeters: payload.elevation,
        defaultWallHeightMeters: payload.wallHeight,
      ),
      fallbackAction: (current) => RenderSceneEditor.createLevel(
        scene: current,
        name: payload.name,
        elevationMeters: payload.elevation,
        defaultWallHeightMeters: payload.wallHeight,
      ),
    );
  }

  Future<void> showWallLevelConstraintsDialog(RenderSceneObject object) async {
    final repository = getEngineRepository();
    final scene = sessionState.scene;
    final wallId = object.elementId;
    if (!isEngineBacked() ||
        repository == null ||
        scene == null ||
        wallId == null) {
      notifyState(() {
        uiController.editStatusMessage =
            'Wall level constraints engine-backed mode talab qiladi.';
      });
      return;
    }
    final levels = scene.levels;
    if (levels.isEmpty) {
      return;
    }

    final wallParameters = WallElementParameters.fromObject(object);
    int baseLevelId =
        wallParameters.baseLevelId ?? object.levelId ?? levels.first.levelId;
    int topLevelId = wallParameters.topLevelId ?? 0;
    int heightMode = wallParameters.isTopConnected ? 1 : 0;
    final baseOffsetController = TextEditingController(
      text: sessionState.units.formatLength(
        wallParameters.baseOffsetMeters,
        withUnit: false,
      ),
    );
    final topOffsetController = TextEditingController(
      text: sessionState.units.formatLength(
        wallParameters.topOffsetMeters,
        withUnit: false,
      ),
    );

    final payload = await showDialog<
        ({
          int baseLevelId,
          int topLevelId,
          int heightMode,
          double baseOffset,
          double topOffset
        })>(
      context: getContext(),
      builder: (BuildContext context) {
        return StatefulBuilder(
          builder: (context, setLocalState) {
            return AlertDialog(
              title: Text('Wall #$wallId levels'),
              content: SizedBox(
                width: 380,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    DropdownButtonFormField<int>(
                      initialValue: baseLevelId,
                      decoration: const InputDecoration(
                        labelText: 'Base level',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: levels
                          .map((level) => DropdownMenuItem<int>(
                                value: level.levelId,
                                child: Text(level.name),
                              ))
                          .toList(growable: false),
                      onChanged: (value) {
                        if (value != null) {
                          setLocalState(() {
                            baseLevelId = value;
                          });
                        }
                      },
                    ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<int>(
                      initialValue: heightMode,
                      decoration: const InputDecoration(
                        labelText: 'Height mode',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: const <DropdownMenuItem<int>>[
                        DropdownMenuItem(value: 0, child: Text('Unconnected')),
                        DropdownMenuItem(value: 1, child: Text('Top level')),
                      ],
                      onChanged: (value) {
                        if (value != null) {
                          setLocalState(() {
                            heightMode = value;
                            if (heightMode == 0) {
                              topLevelId = 0;
                            }
                          });
                        }
                      },
                    ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<int>(
                      initialValue: topLevelId == 0 ? null : topLevelId,
                      decoration: const InputDecoration(
                        labelText: 'Top level',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: levels
                          .map((level) => DropdownMenuItem<int>(
                                value: level.levelId,
                                child: Text(level.name),
                              ))
                          .toList(growable: false),
                      onChanged: heightMode == 0
                          ? null
                          : (value) {
                              setLocalState(() {
                                topLevelId = value ?? 0;
                              });
                            },
                    ),
                    const SizedBox(height: 8),
                    NumericField(
                      label:
                          'Base offset (${sessionState.units.lengthSymbol})',
                      controller: baseOffsetController,
                      onChanged: (_) {},
                    ),
                    NumericField(
                      label:
                          'Top offset (${sessionState.units.lengthSymbol})',
                      controller: topOffsetController,
                      onChanged: (_) {},
                    ),
                  ],
                ),
              ),
              actions: <Widget>[
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () {
                    final baseOffsetDisplay =
                        double.tryParse(baseOffsetController.text.trim());
                    final topOffsetDisplay =
                        double.tryParse(topOffsetController.text.trim());
                    final baseOffset = baseOffsetDisplay == null
                        ? null
                        : sessionState.units.toMeters(baseOffsetDisplay);
                    final topOffset = topOffsetDisplay == null
                        ? null
                        : sessionState.units.toMeters(topOffsetDisplay);
                    if (baseOffset == null ||
                        topOffset == null ||
                        (heightMode == 1 && topLevelId == 0)) {
                      return;
                    }
                    Navigator.of(context).pop((
                      baseLevelId: baseLevelId,
                      topLevelId: topLevelId,
                      heightMode: heightMode,
                      baseOffset: baseOffset,
                      topOffset: topOffset,
                    ));
                  },
                  child: const Text('Apply'),
                ),
              ],
            );
          },
        );
      },
    );

    if (!isMounted() || payload == null) {
      return;
    }

    final result = await repository.setWallLevelConstraints(
      wallId: wallId,
      baseLevelId: payload.baseLevelId,
      topLevelId: payload.topLevelId,
      baseOffsetMeters: payload.baseOffset,
      topOffsetMeters: payload.topOffset,
      heightMode: payload.heightMode,
    );
    await applyEngineSceneResult(result,
        message: 'Wall level constraints updated.');
  }

  Future<void> showOpeningLevelDialog(RenderSceneObject object) async {
    final scene = sessionState.scene;
    final repository = getEngineRepository();
    final openingId = object.elementId;
    if (scene == null ||
        repository == null ||
        !isEngineBacked() ||
        openingId == null ||
        (object.kindKey != 'door' && object.kindKey != 'window')) {
      notifyState(() {
        uiController.editStatusMessage =
            'Opening level move engine-backed mode talab qiladi.';
      });
      return;
    }
    final levels = scene.levels;
    if (levels.isEmpty) {
      return;
    }
    int selectedLevelId =
        object.levelId ?? sessionState.activeLevelId ?? levels.first.levelId;
    final levelOffsetController = TextEditingController(
      text: sessionState.units.formatLength(
        OpeningElementParameters.fromObject(object).levelOffsetMeters,
        withUnit: false,
      ),
    );
    final resultConstraint = await showDialog<({int levelId, double offset})>(
      context: getContext(),
      builder: (BuildContext context) {
        return StatefulBuilder(
          builder: (context, setLocalState) {
            return AlertDialog(
              title: Text('Move ${prettySceneKind(object.kind)} to level'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  DropdownButtonFormField<int>(
                    initialValue: selectedLevelId,
                    decoration: const InputDecoration(
                      labelText: 'Base level',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: levels
                        .map((level) => DropdownMenuItem<int>(
                              value: level.levelId,
                              child: Text(
                                '${level.name} (${sessionState.units.formatLength(level.elevationMeters)})',
                              ),
                            ))
                        .toList(growable: false),
                    onChanged: (value) {
                      if (value != null) {
                        setLocalState(() {
                          selectedLevelId = value;
                        });
                      }
                    },
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: levelOffsetController,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      labelText:
                          'Offset from level (${sessionState.units.lengthSymbol})',
                      helperText:
                          'Enter the offset in ${sessionState.units.lengthSymbol}.',
                      border: const OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );

    levelOffsetController.dispose();
    if (!isMounted() || resultConstraint == null) {
      return;
    }

    final result = await repository.setOpeningLevelConstraint(
      openingId: openingId,
      levelId: resultConstraint.levelId,
      levelOffsetMeters: resultConstraint.offset,
    );
    await applyEngineSceneResult(
      result,
      message:
          '${prettySceneKind(object.kind)} ${scene.levelById(resultConstraint.levelId)?.name ?? 'level'} + ${sessionState.units.formatLength(resultConstraint.offset)} ga biriktirildi.',
    );
  }

  Future<void> showEditLevelDialog(RenderSceneLevel level) async {
    final scene = sessionState.scene;
    final repository = getEngineRepository();
    if (scene == null || !isEngineBacked() || repository == null) {
      notifyState(() {
        uiController.editStatusMessage = 'Level edit engine-backed mode talab qiladi.';
      });
      return;
    }

    final nameController = TextEditingController(text: level.name);
    final elevationController = TextEditingController(
        text: sessionState.units.formatLength(level.elevationMeters,
            withUnit: false));
    final heightController = TextEditingController(
      text: sessionState.units.formatLength(
        level.defaultWallHeightMeters,
        withUnit: false,
      ),
    );

    final payload =
        await showDialog<({String name, double elevation, double wallHeight})>(
      context: getContext(),
      builder: (BuildContext context) {
        return AlertDialog(
          title: Text('Edit ${level.name}'),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                TextField(
                  controller: nameController,
                  decoration: const InputDecoration(
                    labelText: 'Name',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                NumericField(
                  label: 'Elevation (${sessionState.units.lengthSymbol})',
                  controller: elevationController,
                  onChanged: (_) {},
                ),
                NumericField(
                  label:
                      'Default wall height (${sessionState.units.lengthSymbol})',
                  controller: heightController,
                  onChanged: (_) {},
                ),
              ],
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                final name = nameController.text.trim();
                final elevationDisplay =
                    double.tryParse(elevationController.text.trim());
                final wallHeightDisplay =
                    double.tryParse(heightController.text.trim());
                final elevation = elevationDisplay == null
                    ? null
                    : sessionState.units.toMeters(elevationDisplay);
                final wallHeight = wallHeightDisplay == null
                    ? null
                    : sessionState.units.toMeters(wallHeightDisplay);
                if (name.isEmpty ||
                    elevation == null ||
                    wallHeight == null ||
                    wallHeight <= 0) {
                  return;
                }
                Navigator.of(context).pop((
                  name: name,
                  elevation: elevation,
                  wallHeight: wallHeight,
                ));
              },
              child: const Text('Apply'),
            ),
          ],
        );
      },
    );

    if (!isMounted() || payload == null) {
      return;
    }

    final result = await repository.updateLevel(
      levelId: level.levelId,
      name: payload.name,
      elevationMeters: payload.elevation,
      defaultWallHeightMeters: payload.wallHeight,
    );
    await applyEngineSceneResult(
      result,
      message: '${payload.name} updated.',
    );
  }

  Future<void> moveSelectedLevelElevation(
    RenderSceneLevel level,
    String value,
  ) async {
    final elevation = double.tryParse(value.trim());
    if (elevation == null) {
      notifyState(() {
        uiController.editStatusMessage = 'Enter a valid elevation.';
      });
      return;
    }
    if ((elevation - level.elevationMeters).abs() < 0.0001) {
      return;
    }
    await mutationCoordinator.execute(
      scene: sessionState.scene,
      message:
          '${level.name} elevation: ${sessionState.units.formatLength(elevation)}.',
      engineAction: (commands) async {
        final result = await commands.moveLevelElevation(
          levelId: level.levelId,
          elevationMeters: elevation,
        );
        final updated = result.scene?.levelById(level.levelId);
        if (updated == null ||
            (updated.elevationMeters - elevation).abs() > 0.0001) {
          notifyState(() {
            uiController.editStatusMessage =
                'The engine did not return the level elevation: ${result.errors.join(' ')}';
          });
          return const RenderSceneLoadResult(
            scene: null,
            errors: <String>[],
            warnings: <String>[],
          );
        }
        return result;
      },
      fallbackAction: (current) => RenderSceneEditor.setLevelElevation(
        scene: current,
        levelId: level.levelId,
        elevationMeters: elevation,
      ),
      authoritativeFallback: true,
    );
  }

  Future<void> setSelectedObjectLevelLock(
    RenderSceneObject object,
    bool locked,
  ) async {
    final scene = sessionState.scene;
    if (scene == null) return;
    final repository = getEngineRepository();
    final elementId = object.elementId;
    if (isEngineBacked() && repository != null && object.kindKey == 'wall') {
      notifyState(() {
        uiController.editStatusMessage =
            'Wall level locking will be connected to the constraint Inspector in a later engine mode.';
      });
      return;
    }
    final statusMsg = locked
        ? '${prettySceneKind(object.kind)} levelga lock qilindi.'
        : '${prettySceneKind(object.kind)} leveldan unlock qilindi.';
    await mutationCoordinator.execute(
      scene: scene,
      message: statusMsg,
      engineAction: (_) async {
        if (repository == null ||
            elementId == null ||
            (object.kindKey != 'door' && object.kindKey != 'window')) {
          return const RenderSceneLoadResult(
            scene: null,
            errors: <String>[],
            warnings: <String>[],
          );
        }
        return repository.setOpeningLevelLock(
          openingId: elementId,
          locked: locked,
        );
      },
      fallbackAction: (current) => RenderSceneEditor.setElementLevelLock(
        scene: current,
        object: object,
        locked: locked,
      ),
    );
  }

  Future<void> showLevelManagerDialog() async {
    final scene = sessionState.scene;
    if (scene == null) return;
    await LevelManagerDialog.show(
      context: getContext(),
      scene: scene,
      activeLevelId: sessionState.activeLevelId,
      commands: authoringCommands,
      units: sessionState.units,
      onSceneUpdated: (result, message) async {
        await applyEngineSceneResult(result, message: message);
      },
      onSelectActiveLevel: (levelId) => setActiveLevel(levelId),
    );
  }

  Future<void> duplicateActiveLevelWithContents({int? sourceLevelId}) async {
    final scene = sessionState.scene;
    final levelId = sourceLevelId ?? sessionState.activeLevelId;
    if (scene == null || levelId == null) return;
    final srcLevel = scene.levelById(levelId);
    if (srcLevel == null) return;

    notifyState(() => uiController.isBusy = true);
    try {
      final result = await LevelQuickActions.duplicateLevelWithContents(
        scene: scene,
        sourceLevelId: levelId,
        authoringCommands: authoringCommands,
      );
      if (result != null && result.scene != null) {
        final newLevel = result.scene!.levels.last;
        await applyEngineSceneResult(
          result,
          message: '${srcLevel.name} nusxalandi va yangi qavat (${newLevel.name}) yaratildi.',
        );
        setActiveLevel(newLevel.levelId);
      }
    } catch (e) {
      if (isMounted()) {
        ScaffoldMessenger.of(getContext()).showSnackBar(
          SnackBar(
            content: Text('Qavat nusxalashda xatolik: $e'),
            backgroundColor: Theme.of(getContext()).colorScheme.error,
          ),
        );
      }
    } finally {
      if (isMounted()) notifyState(() => uiController.isBusy = false);
    }
  }

  Future<void> copyActiveLevel() async {
    final scene = sessionState.scene;
    final levelId = sessionState.activeLevelId;
    if (scene == null || levelId == null) return;

    clipboard.copyEntireLevel(levelId: levelId, scene: scene);

    if (isMounted()) {
      ScaffoldMessenger.of(getContext()).showSnackBar(
        SnackBar(
          content: Text('Qavat nusxalandi: ${clipboard.data?.summaryUz}'),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

}
