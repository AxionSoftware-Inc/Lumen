import 'package:flutter/material.dart';

import '../../../app/settings/app_settings_model.dart';
import '../../../core/presentation/design_system/lumen_brand.dart';

class LumenStartEntry {
  const LumenStartEntry({
    required this.title,
    required this.subtitle,
    required this.category,
    required this.onOpen,
    this.onDelete,
    this.metadata,
    this.sample = false,
  });

  final String title;
  final String subtitle;
  final String category;
  final String? metadata;
  final bool sample;
  final VoidCallback onOpen;
  final VoidCallback? onDelete;
}

class LumenStartScreen extends StatefulWidget {
  const LumenStartScreen({
    super.key,
    required this.entries,
    required this.onCreate,
    required this.onOpen,
    required this.onSettings,
    required this.onRefresh,
    this.loading = false,
    this.busy = false,
  });

  final List<LumenStartEntry> entries;
  final VoidCallback onCreate;
  final VoidCallback onOpen;
  final VoidCallback onSettings;
  final VoidCallback onRefresh;
  final bool loading;
  final bool busy;

  @override
  State<LumenStartScreen> createState() => _LumenStartScreenState();
}

class _LumenStartScreenState extends State<LumenStartScreen> {
  String _filter = 'all';

  @override
  Widget build(BuildContext context) {
    final palette = _StartPalette.of(context);
    final entries = widget.entries
        .where((entry) => switch (_filter) {
              'local' => !entry.sample,
              'samples' => entry.sample,
              _ => true,
            })
        .toList();
    return Scaffold(
      backgroundColor: palette.background,
      body: SafeArea(
        child: LayoutBuilder(builder: (context, bounds) {
          final compact = bounds.maxWidth < 760;
          return CustomScrollView(
            slivers: [
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                    compact ? 20 : 44, 0, compact ? 20 : 44, 30),
                sliver: SliverMainAxisGroup(slivers: [
                  SliverToBoxAdapter(child: _header(palette)),
                  SliverToBoxAdapter(child: _hero(palette, compact)),
                  SliverToBoxAdapter(child: _listHeader(palette)),
                  if (widget.loading || widget.busy)
                    SliverToBoxAdapter(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const LinearProgressIndicator(minHeight: 2),
                          if (widget.busy)
                            Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: Text(
                                'Model konvertatsiya qilinmoqda…',
                                style: TextStyle(
                                  color: palette.muted,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  if (entries.isEmpty && !widget.loading)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 24),
                        child: Text('Bu bo‘limda hozircha loyiha yo‘q.',
                            style: TextStyle(color: palette.muted)),
                      ),
                    )
                  else
                    SliverGrid.builder(
                      itemCount: entries.length,
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: compact ? 1 : 2,
                        mainAxisExtent: 94.0 *
                            MediaQuery.textScalerOf(context)
                                .scale(1)
                                .clamp(1, 2)
                                .toDouble(),
                        mainAxisSpacing: 10,
                        crossAxisSpacing: 12,
                      ),
                      itemBuilder: (context, index) => _ProjectCard(
                        entry: entries[index],
                        palette: palette,
                        busy: widget.busy,
                      ),
                    ),
                ]),
              ),
            ],
          );
        }),
      ),
    );
  }

  Widget _header(_StartPalette palette) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 17),
        child: Row(
          children: [
            Expanded(
                child: Text(LumenBrand.wordmark,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style:
                        LumenBrand.wordmarkStyle.copyWith(color: palette.ink))),
            OutlinedButton(
              onPressed: widget.onSettings,
              style: OutlinedButton.styleFrom(
                  foregroundColor: palette.ink,
                  side: BorderSide(color: palette.line)),
              child: const Text('Sozlamalar'),
            ),
          ],
        ),
      );

  Widget _hero(_StartPalette palette, bool compact) {
    final actions = Padding(
      padding: EdgeInsets.all(compact ? 23 : 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Vizualizatsiya',
              style: LumenBrand.display.copyWith(
                color: palette.heroText,
                fontSize: compact ? 32 : 43,
              )),
          const SizedBox(height: 8),
          Text(
              'Yangi sahna yarating yoki 3D modelni oching (GLB, glTF, OBJ, FBX, STL, PLY, DAE, IFC, DXF, ZIP).',
              style: TextStyle(
                  color: palette.heroMuted, fontSize: 14, height: 1.5)),
          SizedBox(height: compact ? 17 : 25),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: widget.busy ? null : widget.onCreate,
                style: FilledButton.styleFrom(
                    backgroundColor: palette.gold,
                    foregroundColor: const Color(0xFF211C16)),
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Yangi loyiha'),
              ),
              OutlinedButton.icon(
                onPressed: widget.busy ? null : widget.onOpen,
                style: OutlinedButton.styleFrom(
                    foregroundColor: palette.heroText,
                    side: BorderSide(
                        color: palette.heroMuted.withValues(alpha: .55))),
                icon: const Icon(Icons.folder_open_outlined, size: 17),
                label: const Text('Loyihani ochish'),
              ),
            ],
          ),
        ],
      ),
    );
    const image = Image(
      image: AssetImage('assets/visualization/lumen_pavilion.jpg'),
      fit: BoxFit.cover,
      alignment: Alignment(0, .15),
      excludeFromSemantics: true,
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(19),
      child: ColoredBox(
        color: palette.hero,
        child: compact
            ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const SizedBox(height: 170, child: image),
                actions,
              ])
            : IntrinsicHeight(
                child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                          flex: 5,
                          child: Align(
                              alignment: Alignment.centerLeft, child: actions)),
                      const Expanded(
                          flex: 7, child: SizedBox(height: 288, child: image)),
                    ]),
              ),
      ),
    );
  }

  Widget _listHeader(_StartPalette palette) => Padding(
        padding: const EdgeInsets.only(top: 24, bottom: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Expanded(
                  child: Text('Loyihalar',
                      style: LumenBrand.display
                          .copyWith(color: palette.ink, fontSize: 25))),
              IconButton(
                tooltip: 'Tashqi modellarni yangilash',
                onPressed:
                    widget.loading || widget.busy ? null : widget.onRefresh,
                color: palette.muted,
                icon: const Icon(Icons.refresh_rounded, size: 20),
              ),
            ]),
            const SizedBox(height: 3),
            Wrap(spacing: 7, runSpacing: 4, children: [
              for (final (key, label) in const [
                ('all', 'Hammasi'),
                ('local', 'Mening loyihalarim'),
                ('samples', 'Namunalar')
              ])
                ChoiceChip(
                  label: Text(label),
                  selected: _filter == key,
                  showCheckmark: false,
                  labelStyle: TextStyle(
                      color: _filter == key ? palette.background : palette.ink,
                      fontSize: 12),
                  selectedColor: palette.ink,
                  backgroundColor: palette.background,
                  side: BorderSide(
                      color: _filter == key ? palette.ink : palette.line),
                  onSelected: (_) => setState(() => _filter = key),
                ),
            ]),
          ],
        ),
      );
}

class _ProjectCard extends StatelessWidget {
  const _ProjectCard(
      {required this.entry, required this.palette, required this.busy});

  final LumenStartEntry entry;
  final _StartPalette palette;
  final bool busy;

  @override
  Widget build(BuildContext context) => Material(
        color: palette.card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(11),
          side: BorderSide(color: palette.line),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: busy ? null : entry.onOpen,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              children: [
                Expanded(
                    child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(entry.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            color: palette.ink,
                            fontWeight: FontWeight.w700,
                            fontSize: 16)),
                    const SizedBox(height: 4),
                    Text(entry.subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: palette.muted, fontSize: 12)),
                  ],
                )),
                const SizedBox(width: 10),
                Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(entry.category,
                        style: TextStyle(color: palette.ink, fontSize: 11)),
                    if (entry.metadata != null)
                      Text(entry.metadata!,
                          style: TextStyle(color: palette.muted, fontSize: 11)),
                  ],
                ),
                const SizedBox(width: 10),
                if (entry.onDelete != null) ...[
                  IconButton(
                    onPressed: busy ? null : entry.onDelete,
                    tooltip: 'O‘chirish',
                    visualDensity: VisualDensity.compact,
                    icon: Icon(Icons.delete_outline_rounded,
                        size: 18, color: palette.muted),
                  ),
                ],
                Icon(Icons.arrow_outward_rounded,
                    size: 15, color: palette.muted),
              ],
            ),
          ),
        ),
      );
}

class _StartPalette {
  const _StartPalette(
      this.background, this.card, this.ink, this.muted, this.line);

  factory _StartPalette.of(BuildContext context) {
    final theme = Theme.of(context);
    if (theme.brightness == Brightness.dark) {
      return _StartPalette(
          theme.scaffoldBackgroundColor,
          const Color(0xFF1D211F),
          const Color(0xFFF4F0E8),
          const Color(0xFFBCB9B0),
          const Color(0xFF3A3E39));
    }
    return const _StartPalette(Color(0xFFF5F3ED), Color(0xFFFCFAF5),
        Color(0xFF252824), Color(0xFF595C54), Color(0xFFD9D5CA));
  }

  final Color background, card, ink, muted, line;
  final Color hero = const Color(0xFF222924);
  final Color gold = const Color(0xFFE9C595);
  final Color heroText = const Color(0xFFF8F3E8);
  final Color heroMuted = const Color(0xFFD5D0C4);
}

class LumenStartSettings extends StatefulWidget {
  const LumenStartSettings(
      {super.key, required this.settings, required this.onChanged});

  final ViewerAppSettings settings;
  final ValueChanged<ViewerAppSettings> onChanged;

  @override
  State<LumenStartSettings> createState() => _LumenStartSettingsState();
}

class _LumenStartSettingsState extends State<LumenStartSettings> {
  late ViewerAppSettings _settings = widget.settings;

  void _change(ViewerAppSettings value) {
    setState(() => _settings = value);
    widget.onChanged(value);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text('Sozlamalar',
            style: LumenBrand.display.copyWith(fontSize: 24)),
        scrollable: true,
        content: SizedBox(
            width: 390,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<AppThemeMode>(
                  initialValue: _settings.appTheme,
                  decoration: const InputDecoration(labelText: 'Ilova mavzusi'),
                  items: const [
                    DropdownMenuItem(
                        value: AppThemeMode.light, child: Text('Yorug‘')),
                    DropdownMenuItem(
                        value: AppThemeMode.standardDark,
                        child: Text('Qorong‘i')),
                    DropdownMenuItem(
                        value: AppThemeMode.amoledBlack, child: Text('AMOLED')),
                  ],
                  onChanged: (value) {
                    if (value != null) {
                      _change(_settings.copyWith(appTheme: value));
                    }
                  },
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Katta bosish maydoni'),
                  value: _settings.largeTouchTargets,
                  onChanged: (value) =>
                      _change(_settings.copyWith(largeTouchTargets: value)),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Yuqori kontrast'),
                  value: _settings.highContrast,
                  onChanged: (value) =>
                      _change(_settings.copyWith(highContrast: value)),
                ),
                Text('Matn o‘lchami · ${(_settings.textScale * 100).round()}%'),
                Slider(
                  min: .9,
                  max: 1.4,
                  divisions: 5,
                  value: _settings.textScale.clamp(.9, 1.4).toDouble(),
                  onChanged: (value) =>
                      _change(_settings.copyWith(textScale: value)),
                ),
              ],
            )),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Yopish'))
        ],
      );
}
