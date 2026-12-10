import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:google_sign_in/google_sign_in.dart';

import '../../../core/presentation/design_system/arvela_brand.dart';
import '../../../core/services/google_auth_service.dart';
import '../../../core/services/google_drive_service.dart';
import '../application/start_screen/saved_projects_repository.dart';
import '../application/start_screen/start_screen_models.dart';
import '../application/start_screen/start_screen_project_preview_repository.dart';
import '../application/templates/start_screen_template_preferences.dart';
import '../application/templates/start_screen_template_preferences_repository.dart';

part 'start_screen_dialogs.dart';
part 'start_screen_hero.dart';
part 'start_screen_templates.dart';
part 'start_screen_template_painter.dart';
part 'start_screen_cards.dart';

/// Revit-style launch page shown before a project is opened.
class StartScreen extends StatefulWidget {
  const StartScreen({
    super.key,
    required this.onOpen,
    required this.onCreate,
    this.onCreateFamily,
    required this.onSelectTemplate,
    required this.onSettings,
    this.syncToken,
    required this.templatePreferencesRepository,
    required this.projectPreviewRepository,
    this.savedProjectsRepository,
    this.onOpenSavedProject,
    this.onDeleteSavedProject,
    this.onRenderDefaultPreview,
    this.onRenderSavedProjectPreview,
    this.recoveryEntry,
    this.onRecover,
    this.onDismissRecovery,
    this.busy = false,
    this.errorMessage,
    this.onOpenGoogleDrive,
  });

  final VoidCallback onOpen;
  final VoidCallback onCreate;
  final VoidCallback? onCreateFamily;
  final ValueChanged<ProjectTemplate> onSelectTemplate;
  final VoidCallback onSettings;
  final String? syncToken;
  final StartScreenTemplatePreferencesRepository templatePreferencesRepository;
  final StartScreenProjectPreviewRepository projectPreviewRepository;
  final SavedProjectsRepository? savedProjectsRepository;
  final ValueChanged<SavedProjectSummary>? onOpenSavedProject;
  final Future<void> Function(SavedProjectSummary entry)? onDeleteSavedProject;
  final Future<StartScreenProjectPreview?> Function(ProjectTemplate template)?
      onRenderDefaultPreview;
  final Future<StartScreenProjectPreview?> Function(SavedProjectSummary entry)?
      onRenderSavedProjectPreview;
  final ProjectRecoverySummary? recoveryEntry;
  final VoidCallback? onRecover;
  final VoidCallback? onDismissRecovery;
  final bool busy;
  final String? errorMessage;
  final VoidCallback? onOpenGoogleDrive;

  @override
  State<StartScreen> createState() => _StartScreenState();
}

class _StartScreenState extends State<StartScreen> {
  StartScreenTemplatePreferences _preferences =
      const StartScreenTemplatePreferences();
  late Map<String, StartScreenProjectPreview> _projectPreviews =
      Map<String, StartScreenProjectPreview>.of(
        widget.projectPreviewRepository.initialCachedPreviews,
      );
  late List<SavedProjectSummary> _savedProjects = List<SavedProjectSummary>.of(
    widget.savedProjectsRepository?.initialCachedProjects ??
        const <SavedProjectSummary>[],
  );
  bool _warmingDefaultPreviews = false;
  bool _warmingSavedProjectPreviews = false;

  @override
  void initState() {
    super.initState();
    unawaited(GoogleAuthService.instance.initialize());
    unawaited(_loadTemplatePreferences());
    unawaited(_loadProjectPreviews());
    unawaited(_loadSavedProjects());
  }

  Future<void> _loadSavedProjects() async {
    final repo = widget.savedProjectsRepository;
    if (repo == null) return;
    try {
      final list = await repo.list();
      if (!mounted) return;
      if (!_sameSavedProjects(_savedProjects, list)) {
        setState(() => _savedProjects = list);
      }
      unawaited(_warmMissingSavedProjectPreviews());
    } catch (_) {}
  }

  static bool _sameSavedProjects(
    List<SavedProjectSummary> a,
    List<SavedProjectSummary> b,
  ) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id ||
          a[i].name != b[i].name ||
          a[i].fileSizeBytes != b[i].fileSizeBytes ||
          a[i].modifiedAt != b[i].modifiedAt) {
        return false;
      }
    }
    return true;
  }


  @override
  void didUpdateWidget(covariant StartScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.onRenderDefaultPreview == null &&
        widget.onRenderDefaultPreview != null) {
      unawaited(_warmMissingTemplatePreviews());
    }
    if (oldWidget.onRenderSavedProjectPreview == null &&
        widget.onRenderSavedProjectPreview != null) {
      unawaited(_warmMissingSavedProjectPreviews());
    }
  }

  Future<void> _loadTemplatePreferences() async {
    final preferences = await widget.templatePreferencesRepository.load();
    if (mounted) setState(() => _preferences = preferences);
  }

  Future<void> _loadProjectPreviews() async {
    final previews = await widget.projectPreviewRepository.load();
    if (!mounted) return;
    setState(() => _projectPreviews = previews);
    unawaited(_warmMissingTemplatePreviews());
    unawaited(_warmMissingSavedProjectPreviews());
  }

  Future<void> _warmMissingTemplatePreviews() async {
    final renderDefault = widget.onRenderDefaultPreview;
    if (renderDefault == null || _warmingDefaultPreviews) return;
    _warmingDefaultPreviews = true;
    try {
      // Yield to startup UI rendering so start screen is immediately 60 FPS
      await Future<void>.delayed(const Duration(milliseconds: 60));
      for (final definition in _allTemplateDefinitions) {
        if (!mounted) return;
        await Future<void>.delayed(const Duration(milliseconds: 32));
        if (!mounted) return;
        final key = definition.template.name;
        final existing = _projectPreviews[key];
        if (existing != null && existing.imageBytes.isNotEmpty) {
          continue;
        }
        try {
          final preview = await renderDefault(definition.template);
          if (!mounted || preview == null || preview.imageBytes.isEmpty) {
            continue;
          }
          setState(() {
            _projectPreviews = <String, StartScreenProjectPreview>{
              ..._projectPreviews,
              key: preview,
            };
          });
          await widget.projectPreviewRepository.save(key, preview);
        } catch (_) {
          // Best-effort 3D camera preview generation for unopened templates.
        }
      }
    } finally {
      _warmingDefaultPreviews = false;
    }
  }

  Future<void> _warmMissingSavedProjectPreviews() async {
    final renderSaved = widget.onRenderSavedProjectPreview;
    if (renderSaved == null ||
        _warmingSavedProjectPreviews ||
        _savedProjects.isEmpty) {
      return;
    }
    _warmingSavedProjectPreviews = true;
    try {
      // Yield to startup UI rendering so start screen is immediately 60 FPS
      await Future<void>.delayed(const Duration(milliseconds: 60));
      for (final entry in _savedProjects) {
        if (!mounted) return;
        // Never attempt offscreen 3D C++ engine loading on massive files (> 4MB) during startup
        if (entry.fileSizeBytes > 4 * 1024 * 1024) continue;
        await Future<void>.delayed(const Duration(milliseconds: 32));
        if (!mounted) return;
        final key = 'project-path:${entry.path}';
        final existing = _projectPreviews[key] ??
            _projectPreviews['project-name:${entry.name}'] ??
            _projectPreviews[entry.name];
        if (existing != null && existing.imageBytes.isNotEmpty) {
          continue;
        }
        try {
          final preview = await renderSaved(entry);
          if (!mounted || preview == null || preview.imageBytes.isEmpty) {
            continue;
          }
          setState(() {
            _projectPreviews = <String, StartScreenProjectPreview>{
              ..._projectPreviews,
              key: preview,
              'project-name:${entry.name}': preview,
            };
          });
          await widget.projectPreviewRepository.save(key, preview);
        } catch (_) {
          // Best-effort 3D camera preview generation for unopened saved projects.
        }
      }
    } finally {
      _warmingSavedProjectPreviews = false;
    }
  }

  Future<void> _saveTemplatePreferences(
    StartScreenTemplatePreferences preferences,
  ) async {
    setState(() => _preferences = preferences);
    await widget.templatePreferencesRepository.save(preferences);
  }

  List<_TemplateDefinition> get _templateDefinitions => _allTemplateDefinitions
      .where((definition) =>
          !_preferences.hidden.contains(definition.template.name))
      .toList(growable: false);

  String _titleFor(_TemplateDefinition definition) =>
      _preferences.names[definition.template.name] ?? definition.title;

  Future<void> _showTemplateActions(_TemplateDefinition definition) async {
    final hasCustomName =
        _preferences.names.containsKey(definition.template.name);
    final isCompact = MediaQuery.of(context).size.width < 600;

    final action = isCompact
        ? await showModalBottomSheet<_TemplateCardAction>(
            context: context,
            showDragHandle: true,
            shape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.vertical(
                top: Radius.circular(ArvelaRadius.xl),
              ),
            ),
            builder: (context) => SafeArea(
              child: _TemplateActionList(
                definition: definition,
                title: _titleFor(definition),
                hasCustomName: hasCustomName,
              ),
            ),
          )
        : await showDialog<_TemplateCardAction>(
            context: context,
            builder: (context) => AlertDialog(
              shape: ArvelaRadius.shapeXl,
              contentPadding: const EdgeInsets.symmetric(vertical: 8),
              content: SizedBox(
                width: 320,
                child: _TemplateActionList(
                  definition: definition,
                  title: _titleFor(definition),
                  hasCustomName: hasCustomName,
                ),
              ),
            ),
          );
    if (!mounted || action == null) return;
    switch (action) {
      case _TemplateCardAction.open:
        widget.onSelectTemplate(definition.template);
      case _TemplateCardAction.rename:
        await _renameTemplate(definition);
      case _TemplateCardAction.restoreName:
        final names = Map<String, String>.of(_preferences.names)
          ..remove(definition.template.name);
        await _saveTemplatePreferences(
          StartScreenTemplatePreferences(
            names: names,
            hidden: Set<String>.of(_preferences.hidden),
          ),
        );
      case _TemplateCardAction.remove:
        await _removeTemplate(definition);
    }
  }

  Future<void> _renameTemplate(_TemplateDefinition definition) async {
    final controller = TextEditingController(text: _titleFor(definition));
    final title = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        shape: ArvelaRadius.shapeXl,
        title: const Text('Rename project card'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 48,
          decoration: const InputDecoration(labelText: 'Card name'),
          onSubmitted: (value) => Navigator.of(context).pop(value),
        ),
        actions: <Widget>[
          TextButton(
            style: TextButton.styleFrom(shape: ArvelaRadius.shapeMd),
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(shape: ArvelaRadius.shapeMd),
            onPressed: () => Navigator.of(context).pop(controller.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    controller.dispose();
    final normalized = title?.trim() ?? '';
    if (!mounted || normalized.isEmpty) return;
    final names = Map<String, String>.of(_preferences.names)
      ..[definition.template.name] = normalized;
    await _saveTemplatePreferences(
      StartScreenTemplatePreferences(
        names: names,
        hidden: Set<String>.of(_preferences.hidden),
      ),
    );
  }

  Future<void> _removeTemplate(_TemplateDefinition definition) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        shape: ArvelaRadius.shapeXl,
        title: const Text('Remove project card?'),
        content: Text(
          '“${_titleFor(definition)}” will be hidden from the start screen. '
          'The template itself is not deleted.',
        ),
        actions: <Widget>[
          TextButton(
            style: TextButton.styleFrom(shape: ArvelaRadius.shapeMd),
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: ArvelaColors.danger,
              foregroundColor: ArvelaColors.white,
              shape: ArvelaRadius.shapeMd,
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Remove card'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    final hidden = Set<String>.of(_preferences.hidden)
      ..add(definition.template.name);
    await _saveTemplatePreferences(
      StartScreenTemplatePreferences(
        names: Map<String, String>.of(_preferences.names),
        hidden: hidden,
      ),
    );
  }

  Future<void> _restoreTemplates() => _saveTemplatePreferences(
        const StartScreenTemplatePreferences(),
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Scaffold(
      resizeToAvoidBottomInset: false,
      backgroundColor: theme.scaffoldBackgroundColor,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final availableWidth =
                constraints.maxWidth.isFinite ? constraints.maxWidth : 1600.0;
            final horizontalPadding =
                availableWidth >= 1200 ? ArvelaSpacing.xxl : ArvelaSpacing.lg;
            final contentWidth = (availableWidth - horizontalPadding * 2)
                .clamp(0.0, 1480.0)
                .toDouble();
            final columnCount = contentWidth >= 1080
                ? 5
                : contentWidth >= 680
                    ? 3
                    : contentWidth >= 420
                        ? 2
                        : 1;
            const cardGap = ArvelaSpacing.md;

            return SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                horizontalPadding,
                ArvelaSpacing.lg,
                horizontalPadding,
                ArvelaSpacing.section,
              ),
              child: Center(
                child: SizedBox(
                  width: contentWidth,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      _StartHeader(
                        busy: widget.busy,
                        onSettings: widget.onSettings,
                      ),
                      if (widget.syncToken != null) ...<Widget>[
                        ArvelaSpacing.vGapSm,
                        SelectableText(
                          'Wi-Fi ulanish tokeni: ${widget.syncToken}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                      ArvelaSpacing.vGapLg,
                      _StartHero(
                        busy: widget.busy,
                        onOpen: widget.onOpen,
                        onCreate: widget.onCreate,
                        onCreateFamily: widget.onCreateFamily,
                        onOpenGoogleDrive: widget.onOpenGoogleDrive,
                      ),
                      if (widget.recoveryEntry != null) ...<Widget>[
                        ArvelaSpacing.vGapMd,
                        _RecoveryBanner(
                          entry: widget.recoveryEntry!,
                          busy: widget.busy,
                          onRecover: widget.onRecover,
                          onDismiss: widget.onDismissRecovery,
                        ),
                      ],
                      if (widget.errorMessage != null) ...<Widget>[
                        ArvelaSpacing.vGapBase,
                        _StartError(message: widget.errorMessage!),
                      ],
                      if (_savedProjects.isNotEmpty) ...<Widget>[
                        ArvelaSpacing.vGapXl,
                        _StartSectionHeader(
                          title: 'Saved projects (Saqlangan loyihalar)',
                          trailing: Text(
                            '${_savedProjects.length} ta loyiha',
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: colors.onSurfaceVariant,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        ArvelaSpacing.vGapMd,
                        _StartCardGrid(
                          columnCount: columnCount,
                          gap: cardGap,
                          children: _savedProjects
                              .map(
                                (entry) => _SavedProjectCard(
                                  entry: entry,
                                  projectPreview: _projectPreviews[
                                          'project-path:${entry.path}'] ??
                                      _projectPreviews[
                                          'project-name:${entry.name}'] ??
                                      _projectPreviews[entry.name],
                                  onPressed: widget.busy
                                      ? null
                                      : () => widget.onOpenSavedProject?.call(entry),
                                  onDelete: widget.busy
                                      ? null
                                      : () async {
                                          await widget.onDeleteSavedProject?.call(entry);
                                          await _loadSavedProjects();
                                        },
                                ),
                              )
                              .toList(),
                        ),
                      ],
                      ArvelaSpacing.vGapXl,
                      const _StartSectionHeader(
                        title: 'Project templates (Yangi loyiha andozalari)',
                      ),
                      ArvelaSpacing.vGapMd,

                      if (_templateDefinitions.isNotEmpty) ...<Widget>[
                        _StartCardGrid(
                          columnCount: columnCount,
                          gap: cardGap,
                          children: _templateDefinitions
                              .map(
                                (definition) => _TemplateCard(
                                  template: definition.template,
                                  title: _titleFor(definition),
                                  icon: definition.icon,
                                  projectPreview: _projectPreviews[
                                      definition.template.name],
                                  onPressed: widget.busy
                                      ? null
                                      : () => widget.onSelectTemplate(
                                            definition.template,
                                          ),
                                  onLongPress: widget.busy
                                      ? null
                                      : () => _showTemplateActions(definition),
                                  onAction: widget.busy
                                      ? null
                                      : () => _showTemplateActions(definition),
                                ),
                              )
                              .toList(),
                        ),
                        if (_templateDefinitions.length <
                            _allTemplateDefinitions.length) ...<Widget>[
                          ArvelaSpacing.vGapMd,
                          OutlinedButton.icon(
                            onPressed: widget.busy ? null : _restoreTemplates,
                            style: OutlinedButton.styleFrom(
                              shape: ArvelaRadius.shapeMd,
                            ),
                            icon: const Icon(Icons.restore_outlined),
                            label: Text(
                              'Restore hidden cards (${_allTemplateDefinitions.length - _templateDefinitions.length} hidden)',
                            ),
                          ),
                        ],
                      ] else ...<Widget>[
                        _EmptyTemplatesState(
                          busy: widget.busy,
                          onRestore: _restoreTemplates,
                          onCreate: widget.onCreate,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
