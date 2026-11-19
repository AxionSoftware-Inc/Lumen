import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../core/presentation/design_system/arvela_brand.dart';
import '../application/start_screen/start_screen_models.dart';
import '../application/start_screen/start_screen_project_preview_repository.dart';
import '../application/templates/start_screen_template_preferences.dart';
import '../application/templates/start_screen_template_preferences_repository.dart';

part 'start_screen_dialogs.dart';
part 'start_screen_hero.dart';
part 'start_screen_templates.dart';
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
    required this.templatePreferencesRepository,
    required this.projectPreviewRepository,
    this.onRenderDefaultPreview,
    this.recoveryEntry,
    this.onRecover,
    this.onDismissRecovery,
    this.busy = false,
    this.errorMessage,
  });

  final VoidCallback onOpen;
  final VoidCallback onCreate;
  final VoidCallback? onCreateFamily;
  final ValueChanged<ProjectTemplate> onSelectTemplate;
  final VoidCallback onSettings;
  final StartScreenTemplatePreferencesRepository templatePreferencesRepository;
  final StartScreenProjectPreviewRepository projectPreviewRepository;
  final Future<StartScreenProjectPreview?> Function(ProjectTemplate template)?
      onRenderDefaultPreview;
  final ProjectRecoverySummary? recoveryEntry;
  final VoidCallback? onRecover;
  final VoidCallback? onDismissRecovery;
  final bool busy;
  final String? errorMessage;

  @override
  State<StartScreen> createState() => _StartScreenState();
}

class _StartScreenState extends State<StartScreen> {
  StartScreenTemplatePreferences _preferences =
      const StartScreenTemplatePreferences();
  Map<String, StartScreenProjectPreview> _projectPreviews =
      <String, StartScreenProjectPreview>{};
  bool _warmingDefaultPreviews = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadTemplatePreferences());
    unawaited(_loadProjectPreviews());
  }

  @override
  void didUpdateWidget(covariant StartScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.onRenderDefaultPreview == null &&
        widget.onRenderDefaultPreview != null) {
      unawaited(_warmMissingTemplatePreviews());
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
  }

  Future<void> _warmMissingTemplatePreviews() async {
    final renderDefault = widget.onRenderDefaultPreview;
    if (renderDefault == null || _warmingDefaultPreviews) return;
    _warmingDefaultPreviews = true;
    try {
      for (final definition in _allTemplateDefinitions) {
        if (!mounted) return;
        await Future<void>.delayed(const Duration(milliseconds: 60));
        if (!mounted) return;
        final key = definition.template.name;
        final existing = _projectPreviews[key];
        if (existing != null &&
            existing.imageBytes.isNotEmpty &&
            (existing.viewKind != null ||
                existing.viewLabel == '3D Camera View')) {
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
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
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
        title: const Text('Remove project card?'),
        content: Text(
          '“${_titleFor(definition)}” will be hidden from the start screen. '
          'The template itself is not deleted.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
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
      backgroundColor: colors.surfaceContainerLowest,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final availableWidth =
                constraints.maxWidth.isFinite ? constraints.maxWidth : 1600.0;
            final horizontalPadding = availableWidth >= 1200 ? 32.0 : 18.0;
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
            const cardGap = 14.0;

            return SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                horizontalPadding,
                18,
                horizontalPadding,
                36,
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
                      const SizedBox(height: 20),
                      _StartHero(
                        busy: widget.busy,
                        onOpen: widget.onOpen,
                        onCreate: widget.onCreate,
                        onCreateFamily: widget.onCreateFamily,
                      ),
                      if (widget.recoveryEntry != null) ...<Widget>[
                        const SizedBox(height: 14),
                        _RecoveryBanner(
                          entry: widget.recoveryEntry!,
                          busy: widget.busy,
                          onRecover: widget.onRecover,
                          onDismiss: widget.onDismissRecovery,
                        ),
                      ],
                      if (widget.errorMessage != null) ...<Widget>[
                        const SizedBox(height: 18),
                        _StartError(message: widget.errorMessage!),
                      ],
                      const SizedBox(height: 26),
                      const _StartSectionHeader(title: 'Project templates'),
                      const SizedBox(height: 12),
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
                          const SizedBox(height: 14),
                          OutlinedButton.icon(
                            onPressed: widget.busy ? null : _restoreTemplates,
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
