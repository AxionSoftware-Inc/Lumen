import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../core/presentation/design_system/arvela_brand.dart';
import '../application/start_screen/start_screen_models.dart';
import '../application/start_screen/start_screen_project_preview_repository.dart';
import '../application/templates/start_screen_template_preferences.dart';
import '../application/templates/start_screen_template_preferences_repository.dart';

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

enum _TemplateCardAction { open, rename, restoreName, remove }

class _TemplateDefinition {
  const _TemplateDefinition(this.template, this.title, this.icon);

  final ProjectTemplate template;
  final String title;
  final IconData icon;
}

const _allTemplateDefinitions = <_TemplateDefinition>[
  _TemplateDefinition(
    ProjectTemplate.default3,
    'Default building',
    Icons.apartment_outlined,
  ),
  _TemplateDefinition(
    ProjectTemplate.tower9,
    'Residential tower',
    Icons.location_city_outlined,
  ),
  _TemplateDefinition(
    ProjectTemplate.campus6x9,
    'Residential campus',
    Icons.grid_view_rounded,
  ),
  _TemplateDefinition(
    ProjectTemplate.town9,
    'Meadow town',
    Icons.location_city_rounded,
  ),
  _TemplateDefinition(
    ProjectTemplate.megatown100x9,
    'Megatown 100×9',
    Icons.holiday_village_outlined,
  ),
  _TemplateDefinition(
    ProjectTemplate.megacity100x90,
    'Megacity 100×90',
    Icons.domain_add_outlined,
  ),
  _TemplateDefinition(
    ProjectTemplate.modern3,
    'Modern glass house',
    Icons.house_siding_outlined,
  ),
  _TemplateDefinition(
    ProjectTemplate.glassTower9,
    'Glass residential tower',
    Icons.business_outlined,
  ),
  _TemplateDefinition(
    ProjectTemplate.glassCampus6x9,
    'Glass courtyard campus',
    Icons.account_balance_outlined,
  ),
  _TemplateDefinition(
    ProjectTemplate.professionalHouse,
    'Professional courtyard villa',
    Icons.home_work_outlined,
  ),
  _TemplateDefinition(
    ProjectTemplate.structuralFrame,
    'Structural concrete frame',
    Icons.architecture_outlined,
  ),
  _TemplateDefinition(
    ProjectTemplate.structuralPlusWalls,
    'Structure + Infill walls',
    Icons.domain_verification_outlined,
  ),
];

class _StartHeader extends StatelessWidget {
  const _StartHeader({
    required this.busy,
    required this.onSettings,
  });

  final bool busy;
  final VoidCallback onSettings;

  void _showHelpDialog(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (context) => const _HelpDocumentationDialog(),
    );
  }

  void _showLicenseDialog(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (context) => const _LicenseStatusDialog(),
    );
  }

  void _showProfileDialog(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (context) => const _UserProfileDialog(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final isNarrow = constraints.maxWidth < 640;
        return Row(
          children: <Widget>[
            Text(
              ArvelaBrand.name,
              style: theme.textTheme.headlineSmall?.copyWith(
                fontFamily: ArvelaBrand.displayFontFamily,
                fontFamilyFallback: ArvelaBrand.fontFallback,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.35,
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
              decoration: BoxDecoration(
                color: colors.surfaceContainerHighest.withValues(alpha: 0.7),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: colors.outlineVariant.withValues(alpha: 0.6),
                  width: 0.8,
                ),
              ),
              child: Text(
                ArvelaBrand.releaseVersion,
                style: theme.textTheme.labelSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: colors.onSurfaceVariant,
                  letterSpacing: 0.2,
                ),
              ),
            ),
            if (!isNarrow) ...<Widget>[
              const SizedBox(width: 10),
              InkWell(
                onTap: () => _showLicenseDialog(context),
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: colors.primaryContainer.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: colors.primary.withValues(alpha: 0.3),
                      width: 0.8,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Container(
                        width: 6,
                        height: 6,
                        decoration: const BoxDecoration(
                          color: Color(0xFF2E7D32),
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 5),
                      Text(
                        'Professional',
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: colors.primary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            const Spacer(),
            if (isNarrow)
              IconButton(
                tooltip: 'Documentation & Help',
                onPressed: busy ? null : () => _showHelpDialog(context),
                icon: const Icon(Icons.help_outline_rounded),
              )
            else
              OutlinedButton.icon(
                onPressed: busy ? null : () => _showHelpDialog(context),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 34),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  side: BorderSide(
                    color: colors.outlineVariant.withValues(alpha: 0.8),
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                icon: const Icon(Icons.help_outline_rounded, size: 16),
                label: const Text('Help', style: TextStyle(fontSize: 13)),
              ),
            const SizedBox(width: 6),
            IconButton(
              tooltip: 'Settings',
              onPressed: busy ? null : onSettings,
              icon: const Icon(Icons.settings_outlined),
            ),
            const SizedBox(width: 4),
            Tooltip(
              message: 'Workspace Profile',
              child: InkWell(
                onTap: () => _showProfileDialog(context),
                borderRadius: BorderRadius.circular(18),
                child: CircleAvatar(
                  radius: 16,
                  backgroundColor: colors.primaryContainer,
                  child: Text(
                    'AR',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: colors.onPrimaryContainer,
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _StartSectionHeader extends StatelessWidget {
  const _StartSectionHeader({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        Text(
          title,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

class _StartCardGrid extends StatelessWidget {
  const _StartCardGrid({
    required this.columnCount,
    required this.gap,
    required this.children,
  });

  final int columnCount;
  final double gap;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: children.length,
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: columnCount,
        crossAxisSpacing: gap,
        mainAxisSpacing: gap,
        mainAxisExtent: columnCount == 5 ? 198 : 224,
      ),
      itemBuilder: (context, index) => children[index],
    );
  }
}

class _StartProjectCard extends StatefulWidget {
  const _StartProjectCard({
    required this.title,
    required this.icon,
    required this.onPressed,
    this.onLongPress,
    this.onAction,
    required this.preview,
  });

  final String title;
  final IconData icon;
  final VoidCallback? onPressed;
  final VoidCallback? onLongPress;
  final VoidCallback? onAction;
  final Widget preview;

  @override
  State<_StartProjectCard> createState() => _StartProjectCardState();
}

class _StartProjectCardState extends State<_StartProjectCard> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(8),
          boxShadow: _isHovered
              ? <BoxShadow>[
                  BoxShadow(
                    color: colors.shadow.withValues(alpha: 0.10),
                    blurRadius: 10,
                    offset: const Offset(0, 4),
                  ),
                ]
              : null,
        ),
        child: Card(
          clipBehavior: Clip.antiAlias,
          margin: EdgeInsets.zero,
          elevation: 0,
          color: colors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: BorderSide(
              color: _isHovered
                  ? colors.primary.withValues(alpha: 0.75)
                  : colors.outlineVariant.withValues(alpha: 0.9),
              width: _isHovered ? 1.4 : 1.0,
            ),
          ),
          child: InkWell(
            onTap: widget.onPressed,
            onLongPress: widget.onLongPress,
            child: Column(
              children: <Widget>[
                Expanded(
                  child: SizedBox(
                    width: double.infinity,
                    child: RepaintBoundary(child: widget.preview),
                  ),
                ),
                Divider(
                  height: 1,
                  color: colors.outlineVariant.withValues(alpha: 0.68),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 8, 4, 8),
                  child: Row(
                    children: <Widget>[
                      Icon(widget.icon, size: 16, color: colors.primary),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          widget.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                            height: 1.15,
                          ),
                        ),
                      ),
                      if (widget.onAction != null)
                        IconButton(
                          iconSize: 16,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 26,
                            minHeight: 26,
                          ),
                          tooltip: 'Card options',
                          icon: Icon(
                            Icons.more_vert,
                            color: colors.onSurfaceVariant
                                .withValues(alpha: 0.75),
                          ),
                          onPressed: widget.onAction,
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RecoveryBanner extends StatelessWidget {
  const _RecoveryBanner({
    required this.entry,
    required this.busy,
    required this.onRecover,
    required this.onDismiss,
  });

  final ProjectRecoverySummary entry;
  final bool busy;
  final VoidCallback? onRecover;
  final VoidCallback? onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 7, 8, 7),
      decoration: BoxDecoration(
        color: colors.tertiaryContainer.withValues(alpha: 0.28),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colors.outlineVariant.withValues(alpha: 0.9)),
      ),
      child: Row(
        children: <Widget>[
          Icon(Icons.restore_outlined, size: 20, color: colors.tertiary),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Unsaved recovery available · ${entry.projectName}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelLarge,
            ),
          ),
          TextButton(
            onPressed: busy ? null : onDismiss,
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 34),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text('Dismiss'),
          ),
          FilledButton.tonal(
            onPressed: busy ? null : onRecover,
            style: FilledButton.styleFrom(
              minimumSize: const Size(0, 34),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(6),
              ),
            ),
            child: const Text('Recover'),
          ),
        ],
      ),
    );
  }
}

class _StartHero extends StatelessWidget {
  const _StartHero({
    required this.busy,
    required this.onOpen,
    required this.onCreate,
    this.onCreateFamily,
  });

  final bool busy;
  final VoidCallback onOpen;
  final VoidCallback onCreate;
  final VoidCallback? onCreateFamily;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colors.outlineVariant.withValues(alpha: 0.9)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final actions = Wrap(
            spacing: 10,
            runSpacing: 10,
            children: <Widget>[
              FilledButton.icon(
                onPressed: busy ? null : onCreate,
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 40),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
                icon: const Icon(Icons.add_box_outlined),
                label: const Text('Create project'),
              ),
              if (onCreateFamily != null)
                OutlinedButton.icon(
                  onPressed: busy ? null : onCreateFamily,
                  style: _startActionButtonStyle(colors.primary),
                  icon: const Icon(Icons.category_outlined),
                  label: const Text('Create family'),
                ),
              OutlinedButton.icon(
                onPressed: busy ? null : onOpen,
                style: _startActionButtonStyle(colors.outline),
                icon: const Icon(Icons.folder_open_outlined),
                label: const Text('Open project'),
              ),
            ],
          );
          final title = Text(
            'Start a project',
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w700,
              color: colors.onSurface,
            ),
          );
          if (constraints.maxWidth < 620) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[title, const SizedBox(height: 14), actions],
            );
          }
          return Row(
            children: <Widget>[
              Expanded(child: title),
              actions,
            ],
          );
        },
      ),
    );
  }
}

ButtonStyle _startActionButtonStyle(Color borderColor) {
  return OutlinedButton.styleFrom(
    minimumSize: const Size(0, 40),
    padding: const EdgeInsets.symmetric(horizontal: 14),
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
    side: BorderSide(color: borderColor.withValues(alpha: 0.8)),
  );
}

class _TemplateCard extends StatelessWidget {
  const _TemplateCard({
    required this.template,
    required this.title,
    required this.icon,
    this.projectPreview,
    required this.onPressed,
    this.onLongPress,
    this.onAction,
  });

  final ProjectTemplate template;
  final String title;
  final IconData icon;
  final StartScreenProjectPreview? projectPreview;
  final VoidCallback? onPressed;
  final VoidCallback? onLongPress;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return _StartProjectCard(
      title: title,
      icon: icon,
      onPressed: onPressed,
      onLongPress: onLongPress,
      onAction: onAction,
      preview: _TemplatePreview(
        template: template,
        primary: colors.primary,
        secondary: colors.tertiary,
        surface: colors.surfaceContainerHighest,
        projectPreview: projectPreview,
      ),
    );
  }
}

class _TemplatePreview extends StatelessWidget {
  const _TemplatePreview({
    required this.template,
    required this.primary,
    required this.secondary,
    required this.surface,
    this.projectPreview,
  });

  final ProjectTemplate template;
  final Color primary;
  final Color secondary;
  final Color surface;
  final StartScreenProjectPreview? projectPreview;

  @override
  Widget build(BuildContext context) {
    final savedPreview = projectPreview;
    final hasSavedImage =
        savedPreview != null && savedPreview.imageBytes.isNotEmpty;

    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        if (hasSavedImage)
          Image.memory(
            Uint8List.fromList(savedPreview.imageBytes),
            fit: BoxFit.cover,
            gaplessPlayback: true,
            filterQuality: FilterQuality.low,
            cacheWidth: 640,
            cacheHeight: 360,
            errorBuilder: (context, error, stackTrace) => _fallbackPreview(),
          )
        else
          _fallbackPreview(),

        // 3D Viewport Top-Right: Mini ViewCube
        const Positioned(
          top: 6,
          right: 6,
          child: _MiniViewCubeIndicator(),
        ),

        // 3D Viewport Bottom-Left: Camera / View Mode Badge
        Positioned(
          left: 6,
          bottom: 6,
          child: _ViewportCameraBadge(
            label: hasSavedImage && savedPreview.viewLabel.trim().isNotEmpty
                ? savedPreview.viewLabel.trim()
                : '{3D} Default View',
            isSaved: hasSavedImage && savedPreview.viewKind != null,
          ),
        ),
      ],
    );
  }

  Widget _fallbackPreview() {
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        CustomPaint(
          painter: _TemplatePreviewPainter(
            template: template,
            primary: primary,
            secondary: secondary,
            surface: surface,
          ),
          child: const SizedBox.expand(),
        ),
        Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: surface.withValues(alpha: 0.78),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: primary.withValues(alpha: 0.22),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(
                  Icons.videocam_outlined,
                  size: 13,
                  color: primary,
                ),
                const SizedBox(width: 6),
                Text(
                  '3D Camera View',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: primary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _TemplatePreviewPainter extends CustomPainter {
  const _TemplatePreviewPainter({
    required this.template,
    required this.primary,
    required this.secondary,
    required this.surface,
  });

  final ProjectTemplate template;
  final Color primary;
  final Color secondary;
  final Color surface;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final gradient = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: <Color>[
        surface.withValues(alpha: 0.32),
        surface.withValues(alpha: 0.60),
      ],
    );
    canvas.drawRect(rect, Paint()..shader = gradient.createShader(rect));
    _drawViewportGroundGrid(canvas, size);
  }

  void _drawViewportGroundGrid(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = primary.withValues(alpha: 0.10)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.85;

    final centerY = size.height * 0.70;
    final startY = size.height * 0.44;
    final endY = size.height * 0.94;
    final vanishingX = size.width * 0.50;

    for (var i = -5; i <= 5; i++) {
      final spread = i * (size.width * 0.16);
      canvas.drawLine(
        Offset(vanishingX + spread * 0.22, startY),
        Offset(vanishingX + spread, endY),
        gridPaint,
      );
    }

    for (var step = 0; step < 4; step++) {
      final y = centerY + (step - 1.5) * (size.height * 0.085);
      if (y > startY && y < size.height) {
        final factor = 0.45 + (y - startY) / (endY - startY) * 0.55;
        final halfW = size.width * 0.46 * factor;
        canvas.drawLine(
          Offset(vanishingX - halfW, y),
          Offset(vanishingX + halfW, y),
          gridPaint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_TemplatePreviewPainter oldDelegate) =>
      oldDelegate.template != template ||
      oldDelegate.primary != primary ||
      oldDelegate.secondary != secondary ||
      oldDelegate.surface != surface;
}

class _StartError extends StatelessWidget {
  const _StartError({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: colors.errorContainer,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Text(
        message,
        style: TextStyle(color: colors.onErrorContainer),
      ),
    );
  }
}

class _ViewportCameraBadge extends StatelessWidget {
  const _ViewportCameraBadge({
    required this.label,
    required this.isSaved,
  });

  final String label;
  final bool isSaved;

  @override
  Widget build(BuildContext context) {
    final isOrthographic = isSaved &&
        (label.contains('Level') ||
            label.contains('Floor') ||
            label.contains('Plan'));
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2.5),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.22),
          width: 0.6,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(
            isOrthographic ? Icons.grid_on_outlined : Icons.videocam_outlined,
            size: 11,
            color: isSaved
                ? const Color(0xFF81C784)
                : Colors.white.withValues(alpha: 0.9),
          ),
          const SizedBox(width: 4),
          Text(
            label,
            style: const TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w600,
              color: Colors.white,
              letterSpacing: 0.2,
            ),
          ),
        ],
      ),
    );
  }
}

class _MiniViewCubeIndicator extends StatelessWidget {
  const _MiniViewCubeIndicator();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 32,
      height: 32,
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.48),
        shape: BoxShape.circle,
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.22),
          width: 0.8,
        ),
      ),
      child: const Center(
        child: CustomPaint(
          size: Size(20, 20),
          painter: _MiniViewCubePainter(),
        ),
      ),
    );
  }
}

class _MiniViewCubePainter extends CustomPainter {
  const _MiniViewCubePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width * 0.5, size.height * 0.5);
    final r = size.width * 0.42;
    const cos30 = 0.86602540378;

    final topPt = Offset(center.dx, center.dy - r);
    final centerPt = center;
    final btmPt = Offset(center.dx, center.dy + r);

    final trPt = Offset(center.dx + r * cos30, center.dy - r * 0.5);
    final brPt = Offset(center.dx + r * cos30, center.dy + r * 0.5);
    final tlPt = Offset(center.dx - r * cos30, center.dy - r * 0.5);
    final blPt = Offset(center.dx - r * cos30, center.dy + r * 0.5);

    final edgePaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.8)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8;

    // Top face
    final topPath = Path()
      ..moveTo(topPt.dx, topPt.dy)
      ..lineTo(trPt.dx, trPt.dy)
      ..lineTo(centerPt.dx, centerPt.dy)
      ..lineTo(tlPt.dx, tlPt.dy)
      ..close();
    canvas.drawPath(
      topPath,
      Paint()..color = const Color(0xFF64B5F6).withValues(alpha: 0.85),
    );
    canvas.drawPath(topPath, edgePaint);

    // Front (left) face
    final frontPath = Path()
      ..moveTo(tlPt.dx, tlPt.dy)
      ..lineTo(centerPt.dx, centerPt.dy)
      ..lineTo(btmPt.dx, btmPt.dy)
      ..lineTo(blPt.dx, blPt.dy)
      ..close();
    canvas.drawPath(
      frontPath,
      Paint()..color = Colors.white.withValues(alpha: 0.90),
    );
    canvas.drawPath(frontPath, edgePaint);

    // Right face
    final rightPath = Path()
      ..moveTo(centerPt.dx, centerPt.dy)
      ..lineTo(trPt.dx, trPt.dy)
      ..lineTo(brPt.dx, brPt.dy)
      ..lineTo(btmPt.dx, btmPt.dy)
      ..close();
    canvas.drawPath(
      rightPath,
      Paint()..color = const Color(0xFFB0BEC5).withValues(alpha: 0.90),
    );
    canvas.drawPath(rightPath, edgePaint);
  }

  @override
  bool shouldRepaint(covariant _MiniViewCubePainter oldDelegate) => false;
}

class _EmptyTemplatesState extends StatelessWidget {
  const _EmptyTemplatesState({
    required this.busy,
    required this.onRestore,
    required this.onCreate,
  });

  final bool busy;
  final VoidCallback onRestore;
  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 24),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: colors.outlineVariant.withValues(alpha: 0.8),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Container(
            width: 68,
            height: 68,
            decoration: BoxDecoration(
              color: colors.primaryContainer.withValues(alpha: 0.35),
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.view_in_ar_outlined,
              size: 36,
              color: colors.primary,
            ),
          ),
          const SizedBox(height: 18),
          Text(
            'All project templates are hidden',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Text(
              'You have hidden all project template cards from this screen. The built-in architectural templates are safe and can be restored at any time.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colors.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(height: 24),
          Wrap(
            spacing: 12,
            runSpacing: 10,
            alignment: WrapAlignment.center,
            children: <Widget>[
              FilledButton.icon(
                onPressed: busy ? null : onRestore,
                icon: const Icon(Icons.restore_outlined, size: 18),
                label: const Text('Restore project cards'),
              ),
              OutlinedButton.icon(
                onPressed: busy ? null : onCreate,
                icon: const Icon(Icons.add_box_outlined, size: 18),
                label: const Text('Create blank project'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _TemplateActionList extends StatelessWidget {
  const _TemplateActionList({
    required this.definition,
    required this.title,
    required this.hasCustomName,
  });

  final _TemplateDefinition definition;
  final String title;
  final bool hasCustomName;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        ListTile(
          leading: Icon(definition.icon),
          title: Text(title),
          subtitle: const Text('Project card actions'),
        ),
        const Divider(height: 1),
        ListTile(
          leading: const Icon(Icons.open_in_new_outlined),
          title: const Text('Open project'),
          onTap: () => Navigator.of(context).pop(_TemplateCardAction.open),
        ),
        ListTile(
          leading: const Icon(Icons.drive_file_rename_outline),
          title: const Text('Rename card'),
          onTap: () => Navigator.of(context).pop(_TemplateCardAction.rename),
        ),
        if (hasCustomName)
          ListTile(
            leading: const Icon(Icons.restart_alt_outlined),
            title: const Text('Restore default name'),
            onTap: () =>
                Navigator.of(context).pop(_TemplateCardAction.restoreName),
          ),
        ListTile(
          leading: const Icon(Icons.visibility_off_outlined),
          title: const Text('Remove from start screen'),
          onTap: () => Navigator.of(context).pop(_TemplateCardAction.remove),
        ),
      ],
    );
  }
}

class _HelpDocumentationDialog extends StatelessWidget {
  const _HelpDocumentationDialog();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return AlertDialog(
      title: Row(
        children: <Widget>[
          Icon(Icons.menu_book_rounded, color: colors.primary),
          const SizedBox(width: 10),
          const Expanded(child: Text('Arvela BIM Documentation')),
        ],
      ),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              _helpSection(
                title: '3D Viewport & Navigation',
                icon: Icons.threed_rotation_outlined,
                body:
                    '• 1-Finger / Left Click: Select elements or draw geometry.\n'
                    '• 2-Fingers / Right Click + Drag: Orbit and pan camera.\n'
                    '• Pinch / Scroll Wheel: Zoom in and out smoothly.\n'
                    '• ViewCube: Tap faces (Top, Front, Right) or corners to snap to standard views.',
                colors: colors,
                theme: theme,
              ),
              const SizedBox(height: 14),
              _helpSection(
                title: 'BIM Authoring Tools',
                icon: Icons.architecture_outlined,
                body:
                    '• Walls: Create exterior and interior partitions with real-time length snapping.\n'
                    '• Openings: Hosted doors and windows cut CSG voids automatically into walls.\n'
                    '• Multi-Level: Add and manage stories with independent floor plans.\n'
                    '• Families: Author custom parametric furniture and architectural components.',
                colors: colors,
                theme: theme,
              ),
              const SizedBox(height: 14),
              _helpSection(
                title: 'Projects & Auto-Recovery',
                icon: Icons.save_outlined,
                body:
                    '• Built-in Templates: Kickstart residential, tower, and campus projects.\n'
                    '• Autosave & Recovery: Work is continuously backed up locally.\n'
                    '• Formats: Native high-performance JSON format and open IFC support.',
                colors: colors,
                theme: theme,
              ),
            ],
          ),
        ),
      ),
      actions: <Widget>[
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }

  static Widget _helpSection({
    required String title,
    required IconData icon,
    required String body,
    required ColorScheme colors,
    required ThemeData theme,
  }) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: colors.outlineVariant.withValues(alpha: 0.6),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(icon, size: 18, color: colors.primary),
              const SizedBox(width: 8),
              Text(
                title,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            body,
            style: theme.textTheme.bodySmall?.copyWith(
              height: 1.45,
              color: colors.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _LicenseStatusDialog extends StatelessWidget {
  const _LicenseStatusDialog();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return AlertDialog(
      title: Row(
        children: <Widget>[
          Icon(Icons.verified_outlined, color: colors.primary),
          const SizedBox(width: 10),
          const Text('License & Workspace'),
        ],
      ),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFF2E7D32).withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: const Color(0xFF2E7D32).withValues(alpha: 0.4),
                ),
              ),
              child: Row(
                children: <Widget>[
                  const Icon(
                    Icons.check_circle_rounded,
                    size: 18,
                    color: Color(0xFF2E7D32),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'Active License — Commercial Professional',
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: const Color(0xFF2E7D32),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            _infoRow(theme, 'Edition', 'Arvela Native BIM Client'),
            _infoRow(theme, 'Version', '${ArvelaBrand.releaseVersion} (Release)'),
            _infoRow(theme, 'Core Engine', 'Native C++ High-Performance CSG'),
            _infoRow(theme, 'Workspace', 'Offline-First Device Storage'),
            _infoRow(theme, 'Cloud Sync', 'Ready (Conflict-free synchronization)'),
          ],
        ),
      ),
      actions: <Widget>[
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('OK'),
        ),
      ],
    );
  }

  static Widget _infoRow(ThemeData theme, String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: <Widget>[
          Text(
            label,
            style: theme.textTheme.bodySmall?.copyWith(
              fontWeight: FontWeight.w500,
            ),
          ),
          Text(
            value,
            style: theme.textTheme.bodySmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _UserProfileDialog extends StatelessWidget {
  const _UserProfileDialog();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return AlertDialog(
      title: Row(
        children: <Widget>[
          CircleAvatar(
            radius: 18,
            backgroundColor: colors.primaryContainer,
            child: Text(
              'AR',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: colors.onPrimaryContainer,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text('Project Architect', style: theme.textTheme.titleMedium),
              Text(
                'architect@arvela.local',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ],
      ),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Divider(height: 1),
            const SizedBox(height: 10),
            _LicenseStatusDialog._infoRow(theme, 'Role', 'Lead Modeler / Admin'),
            _LicenseStatusDialog._infoRow(theme, 'Organization', 'Arvela Studio'),
            _LicenseStatusDialog._infoRow(theme, 'Access', 'Full Read & Write'),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: colors.surfaceContainerHighest.withValues(alpha: 0.5),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Row(
                children: <Widget>[
                  Icon(
                    Icons.cloud_done_outlined,
                    size: 16,
                    color: colors.primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'All local projects backed up to disk',
                      style: theme.textTheme.labelSmall,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}
