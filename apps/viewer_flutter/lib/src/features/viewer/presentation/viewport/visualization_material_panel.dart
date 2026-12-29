import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../domain/viewport_models.dart';
import 'visualization_style.dart';

class VisualizationMaterialPreset {
  const VisualizationMaterialPreset(
      this.id, this.title, this.color, this.preview,
      {this.group = 'Materiallar', this.procedural = false});

  factory VisualizationMaterialPreset.fromDomain(
      ViewportMaterialPreset preset) {
    return VisualizationMaterialPreset(
      preset.id,
      preset.title,
      Color(preset.swatchRgb),
      preset.preview,
      group: preset.group,
      procedural: true,
    );
  }

  factory VisualizationMaterialPreset.fromMessage(Map<Object?, Object?> value) {
    return VisualizationMaterialPreset(
      value['id'] as String,
      value['title'] as String,
      Color(0xff000000 | (value['swatch'] as int)),
      value['preview'] as String?,
      group: value['group'] as String? ?? 'Materiallar',
      procedural: value['procedural'] == true,
    );
  }

  final String id;
  final String title;
  final Color color;
  final String? preview;
  final String group;
  final bool procedural;

  String get category {
    if (id.startsWith('custom_')) return 'Mening';
    switch (group) {
      case 'Yog‘och':
        return 'Yog‘och';
      case 'Tekstil va teri':
        return 'Mato va teri';
      case 'Suv va shisha':
        return 'Shisha';
      case 'Beton va suvoq':
        return 'Beton';
      case 'Plastik va bo‘yoq':
        return 'Plastik';
      case 'Keramika':
        return 'Keramika';
      case 'Rezina':
        return 'Rezina';
      case 'Metall':
        return 'Metall';
      case 'Tashqi muhit':
        return 'Tashqi';
      case 'Mening materiallarim':
        return 'Mening';
      default:
        return 'Tosh';
    }
  }
}

class VisualizationMaterialSelection {
  const VisualizationMaterialSelection(
      this.id, this.name, this.count, this.preset,
      {this.enhanced = false, this.finish});

  factory VisualizationMaterialSelection.fromDomain(
      ViewportMaterialSelection selection) {
    return VisualizationMaterialSelection(
      selection.id,
      selection.name,
      selection.count,
      selection.preset,
      enhanced: selection.enhanced,
      finish: selection.finish,
    );
  }

  factory VisualizationMaterialSelection.fromMessage(
      Map<Object?, Object?> value) {
    return VisualizationMaterialSelection(
      value['id'] as int,
      value['name'] as String,
      value['count'] as int,
      value['preset'] as String?,
      enhanced: value['enhanced'] == true,
      finish: (value['finish'] as Map<Object?, Object?>?)?.map(
        (key, value) => MapEntry(key as String, (value as num).toDouble()),
      ),
    );
  }

  final int id;
  final String name;
  final int count;
  final String? preset;
  final bool enhanced;
  final Map<String, double>? finish;
}

class VisualizationMaterialPanel extends StatefulWidget {
  const VisualizationMaterialPanel({
    super.key,
    required this.presets,
    required this.selection,
    required this.applying,
    required this.onApply,
    required this.onCreate,
    required this.onFinish,
    required this.onDragActivity,
    this.error,
  });

  final List<VisualizationMaterialPreset> presets;
  final VisualizationMaterialSelection? selection;
  final bool applying;
  final ValueChanged<String?> onApply;
  final Future<String?> Function(Map<String, Object?> definition) onCreate;
  final ValueChanged<Map<String, double>> onFinish;
  final ValueChanged<bool> onDragActivity;
  final String? error;

  @override
  State<VisualizationMaterialPanel> createState() =>
      _VisualizationMaterialPanelState();
}

class _VisualizationMaterialPanelState
    extends State<VisualizationMaterialPanel> {
  final TextEditingController _searchController = TextEditingController();
  late final ValueNotifier<String?> _selectedPresetNotifier =
      ValueNotifier<String?>(widget.selection?.preset);
  String _query = '';
  String _category = 'Hammasi';
  String _tab = 'catalog';

  static const _categoryItems = <({String label, IconData icon})>[
    (label: 'Hammasi', icon: Icons.apps_rounded),
    (label: 'Tosh', icon: Icons.landscape_rounded),
    (label: 'Yog‘och', icon: Icons.park_rounded),
    (label: 'Metall', icon: Icons.auto_awesome_rounded),
    (label: 'Plastik', icon: Icons.layers_rounded),
    (label: 'Shisha', icon: Icons.water_drop_outlined),
    (label: 'Mato va teri', icon: Icons.texture_rounded),
    (label: 'Keramika', icon: Icons.grid_4x4_rounded),
    (label: 'Beton', icon: Icons.blur_on_rounded),
    (label: 'Rezina', icon: Icons.circle_outlined),
    (label: 'Tashqi', icon: Icons.grass_rounded),
    (label: 'Mening', icon: Icons.person_outline_rounded),
  ];

  @override
  void initState() {
    super.initState();
    _selectedPresetNotifier.value = widget.selection?.preset;
  }

  @override
  void didUpdateWidget(covariant VisualizationMaterialPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selection?.id != widget.selection?.id ||
        widget.selection?.finish == null) {
      _tab = 'catalog';
    }
    final nextPreset = widget.selection?.preset;
    final prevPreset = oldWidget.selection?.preset;
    if (nextPreset != prevPreset) {
      if (nextPreset != null) {
        _selectedPresetNotifier.value = nextPreset;
      } else if (oldWidget.selection?.id == widget.selection?.id &&
          prevPreset != null) {
        _selectedPresetNotifier.value = null;
      }
    }
  }

  VisualizationMaterialPreset? _presetById(String? id) {
    if (id == null) return null;
    for (final p in widget.presets) {
      if (p.id == id) return p;
    }
    return null;
  }

  void _selectPreset(VisualizationMaterialPreset preset) {
    HapticFeedback.selectionClick();
    _selectedPresetNotifier.value = preset.id;
    if (widget.selection != null) {
      widget.onApply(preset.id);
    }
  }

  @override
  void dispose() {
    _selectedPresetNotifier.dispose();
    _searchController.dispose();
    super.dispose();
  }

  List<VisualizationMaterialPreset> _filteredPresets() {
    final result = <VisualizationMaterialPreset>[];
    for (final preset in widget.presets) {
      final inCategory = _category == 'Hammasi' ||
          preset.category == _category ||
          (_category == 'Mening' && preset.group == 'Mening materiallarim');
      if (!inCategory) continue;
      if (_query.isNotEmpty) {
        final q = _query;
        final matches = preset.title.toLowerCase().contains(q) ||
            preset.group.toLowerCase().contains(q) ||
            preset.id.toLowerCase().contains(q);
        if (!matches) continue;
      }
      result.add(preset);
    }
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final selected = widget.selection;
    final finish = selected?.finish;
    final activeTab = finish != null && _tab == 'settings' ? 'settings' : 'catalog';
    final items = activeTab == 'catalog'
        ? _filteredPresets()
        : const <VisualizationMaterialPreset>[];

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxH = constraints.hasBoundedHeight ? constraints.maxHeight : 560.0;
        return ViewportPanel(
          width: 316,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxH),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildHeader(selected, finish, activeTab),
                const Divider(height: 1),
                if (activeTab == 'settings' && selected != null && finish != null)
                  Flexible(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
                      child: _FinishControls(
                        key: ValueKey((selected.id, selected.preset)),
                        finish: finish,
                        applying: widget.applying,
                        onChange: widget.onFinish,
                      ),
                    ),
                  )
                else
                  ..._buildCatalogBody(items, selected),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildHeader(
    VisualizationMaterialSelection? selected,
    Map<String, double>? finish,
    String activeTab,
  ) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text('Materiallar', style: ViewportStyle.title),
              ),
              InkWell(
                onTap: widget.applying ? null : _openCreateMaterial,
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: ViewportStyle.surface,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: ViewportStyle.border),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.add_rounded,
                          size: 14, color: ViewportStyle.accentGlow),
                      SizedBox(width: 3),
                      Text(
                        'Yangi',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: ViewportStyle.text,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          if (selected != null) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
              decoration: BoxDecoration(
                color: ViewportStyle.surface,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(
                    color: ViewportStyle.accent.withAlpha(110)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            Container(
                              width: 7,
                              height: 7,
                              margin: const EdgeInsets.only(right: 6),
                              decoration: const BoxDecoration(
                                color: ViewportStyle.accent,
                                shape: BoxShape.circle,
                              ),
                            ),
                            Flexible(
                              child: Text(
                                selected.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            if (selected.count > 1) ...[
                              const SizedBox(width: 5),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 5, vertical: 1),
                                decoration: BoxDecoration(
                                  color: ViewportStyle.accent.withAlpha(32),
                                  borderRadius: BorderRadius.circular(5),
                                ),
                                child: Text(
                                  '${selected.count}×',
                                  style: const TextStyle(
                                    color: ViewportStyle.accentGlow,
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 1),
                        Text(
                          selected.preset != null
                              ? 'Kutubxona materiali'
                              : selected.enhanced
                                  ? 'Avtomatik yaxshilangan'
                                  : 'Import materiali',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Color(0xFF9CEFD9),
                            fontSize: 10.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                  ValueListenableBuilder<String?>(
                    valueListenable: _selectedPresetNotifier,
                    builder: (_, selectedPresetId, __) {
                      if (selectedPresetId == null ||
                          selected.preset == selectedPresetId) {
                        return const SizedBox.shrink();
                      }
                      return Padding(
                        padding: const EdgeInsets.only(left: 6),
                        child: InkWell(
                          onTap: () => widget.onApply(selectedPresetId),
                          borderRadius: BorderRadius.circular(7),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 5),
                            decoration: BoxDecoration(
                              color: ViewportStyle.accent,
                              borderRadius: BorderRadius.circular(7),
                            ),
                            child: const Text(
                              'Qo‘llash',
                              style: TextStyle(
                                color: ViewportStyle.ink,
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                  if (selected.preset != null) ...[
                    const SizedBox(width: 6),
                    InkWell(
                      onTap: () => widget.onApply(null),
                      borderRadius: BorderRadius.circular(7),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 7, vertical: 5),
                        decoration: BoxDecoration(
                          color: ViewportStyle.accent.withAlpha(24),
                          borderRadius: BorderRadius.circular(7),
                          border: Border.all(
                              color: ViewportStyle.accent.withAlpha(110)),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.undo_rounded,
                                size: 13, color: ViewportStyle.accentGlow),
                            SizedBox(width: 3),
                            Text(
                              'Tiklash',
                              style: TextStyle(
                                color: ViewportStyle.accentGlow,
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ] else
            ValueListenableBuilder<String?>(
              valueListenable: _selectedPresetNotifier,
              builder: (_, selectedPresetId, __) {
                final activePreset = _presetById(selectedPresetId);
                if (activePreset == null) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                    decoration: BoxDecoration(
                      color: ViewportStyle.accent.withAlpha(24),
                      borderRadius: BorderRadius.circular(9),
                      border:
                          Border.all(color: ViewportStyle.accent.withAlpha(120)),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 14,
                          height: 14,
                          decoration: BoxDecoration(
                            color: activePreset.color,
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white54, width: 1),
                          ),
                        ),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Text(
                            'Tanlangan: ${activePreset.title} — yuzaga sudrang',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: ViewportStyle.accentGlow,
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          if (finish != null) ...[
            const SizedBox(height: 8),
            ViewportSegmentedControl(
              items: const [('catalog', 'Katalog'), ('settings', 'Sozlamalar')],
              selected: activeTab,
              onSelected: (v) => setState(() => _tab = v),
            ),
          ],
          if (widget.applying)
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: LinearProgressIndicator(minHeight: 2),
            ),
          if (widget.error != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                widget.error!,
                style: const TextStyle(
                  color: Color(0xFFFFCBAE),
                  fontSize: 11.5,
                ),
              ),
            ),
        ],
      ),
    );
  }

  List<Widget> _buildCatalogBody(
    List<VisualizationMaterialPreset> items,
    VisualizationMaterialSelection? selected,
  ) {
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _searchController,
              onChanged: (value) =>
                  setState(() => _query = value.trim().toLowerCase()),
              style: const TextStyle(color: Colors.white, fontSize: 12.5),
              decoration: InputDecoration(
                isDense: true,
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                hintText: 'Material qidirish...',
                hintStyle:
                    const TextStyle(color: ViewportStyle.muted, fontSize: 12),
                prefixIcon: const Icon(Icons.search_rounded,
                    size: 18, color: ViewportStyle.muted),
                prefixIconConstraints:
                    const BoxConstraints(minWidth: 34, minHeight: 34),
                suffixIcon: _query.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.close_rounded,
                            size: 16, color: ViewportStyle.muted),
                        padding: EdgeInsets.zero,
                        constraints:
                            const BoxConstraints(minWidth: 30, minHeight: 30),
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _query = '');
                        },
                      ),
              ),
            ),
            const SizedBox(height: 8),
            _CategoryBar(
              items: _categoryItems,
              selected: _category,
              onSelected: (value) => setState(() => _category = value),
            ),
            if (selected == null)
              const Padding(
                padding: EdgeInsets.only(top: 6),
                child: Text(
                  'Yuzani bosing yoki kartani ushlab modelga sudrang',
                  style: TextStyle(color: ViewportStyle.muted, fontSize: 11),
                ),
              ),
          ],
        ),
      ),
      if (items.isEmpty)
        const Padding(
          padding: EdgeInsets.fromLTRB(12, 12, 12, 18),
          child: Text(
            'Material topilmadi',
            textAlign: TextAlign.center,
            style: TextStyle(color: ViewportStyle.muted, fontSize: 12.5),
          ),
        )
      else
        Flexible(
          child: RepaintBoundary(
            child: GridView.builder(
              shrinkWrap: items.length <= 4,
              padding: const EdgeInsets.fromLTRB(12, 2, 12, 12),
              keyboardDismissBehavior:
                  ScrollViewKeyboardDismissBehavior.onDrag,
              itemCount: items.length,
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                crossAxisSpacing: 8,
                mainAxisSpacing: 8,
                childAspectRatio: 1.03,
              ),
              itemBuilder: (context, index) =>
                  _draggable(items[index], selected),
            ),
          ),
        ),
    ];
  }

  Future<void> _openCreateMaterial() async {
    FocusScope.of(context).unfocus();
    final definition = await showDialog<Map<String, Object?>>(
      context: context,
      builder: (_) => const _CreateMaterialDialog(),
    );
    if (!mounted || definition == null) return;
    await widget.onCreate(definition);
  }

  Widget _draggable(VisualizationMaterialPreset preset,
      VisualizationMaterialSelection? selected) {
    return LongPressDraggable<VisualizationMaterialPreset>(
      key: ValueKey(preset.id),
      data: preset,
      delay: const Duration(milliseconds: 45),
      hapticFeedbackOnStart: true,
      maxSimultaneousDrags: 1,
      dragAnchorStrategy: pointerDragAnchorStrategy,
      onDragStarted: () {
        FocusScope.of(context).unfocus();
        _selectedPresetNotifier.value = preset.id;
        widget.onDragActivity(true);
      },
      onDragEnd: (_) => widget.onDragActivity(false),
      onDraggableCanceled: (_, __) => widget.onDragActivity(false),
      feedback: RepaintBoundary(
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Transform.translate(
              offset: const Offset(-11, -11),
              child: Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: ViewportStyle.accent, width: 2),
                  color: ViewportStyle.accent.withAlpha(45),
                ),
                child: Center(
                  child: Container(
                    width: 5,
                    height: 5,
                    decoration: const BoxDecoration(
                      color: Colors.white,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              ),
            ),
            Transform.translate(
              offset: const Offset(16, -98),
              child: _DragFeedbackCard(preset: preset),
            ),
          ],
        ),
      ),
      childWhenDragging: ValueListenableBuilder<String?>(
        valueListenable: _selectedPresetNotifier,
        builder: (_, selectedId, __) => Opacity(
          opacity: .36,
          child: _MaterialTile(
            preset: preset,
            selected: (selectedId ?? selected?.preset) == preset.id,
          ),
        ),
      ),
      child: ValueListenableBuilder<String?>(
        valueListenable: _selectedPresetNotifier,
        builder: (_, selectedId, __) => _MaterialTile(
          preset: preset,
          selected: (selectedId ?? selected?.preset) == preset.id,
          onTap: () => _selectPreset(preset),
        ),
      ),
    );
  }
}

class _CategoryBar extends StatelessWidget {
  const _CategoryBar({
    required this.items,
    required this.selected,
    required this.onSelected,
  });

  final List<({String label, IconData icon})> items;
  final String selected;
  final ValueChanged<String>? onSelected;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 30,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: items.length,
        separatorBuilder: (_, __) => const SizedBox(width: 6),
        itemBuilder: (context, index) {
          final item = items[index];
          final active = selected == item.label;
          return Material(
            color: active ? ViewportStyle.accent : ViewportStyle.surface,
            borderRadius: BorderRadius.circular(15),
            child: InkWell(
              onTap: onSelected == null ? null : () => onSelected!(item.label),
              borderRadius: BorderRadius.circular(15),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(15),
                  border: Border.all(
                    color: active ? ViewportStyle.accent : ViewportStyle.border,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      item.icon,
                      size: 13.5,
                      color: active ? ViewportStyle.ink : ViewportStyle.text,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      item.label,
                      style: TextStyle(
                        color: active ? ViewportStyle.ink : ViewportStyle.text,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _CreateMaterialDialog extends StatefulWidget {
  const _CreateMaterialDialog();

  @override
  State<_CreateMaterialDialog> createState() => _CreateMaterialDialogState();
}

class _CreateMaterialDialogState extends State<_CreateMaterialDialog> {
  final _name = TextEditingController(text: 'Mening materialim');
  final _hex = TextEditingController(text: '#B8A58A');
  Color _color = const Color(0xffb8a58a);
  double _metallic = 0.0;
  double _roughness = 0.55;
  double _reflectance = 0.5;
  double _clearCoat = 0.0;
  double _emission = 0.0;
  double _pattern = 0.0;
  double _profile = 7.0;
  double _variation = 0.55;
  double _wear = 0.18;
  double _dirt = 0.12;

  @override
  void dispose() {
    _name.dispose();
    _hex.dispose();
    super.dispose();
  }

  void _setColor(Color color) {
    setState(() {
      _color = color;
      _hex.text =
          '#${(color.toARGB32() & 0xffffff).toRadixString(16).padLeft(6, '0').toUpperCase()}';
    });
  }

  void _parseHex(String raw) {
    final value = raw.trim().replaceFirst('#', '');
    final parsed =
        int.tryParse(value.length == 6 ? 'ff$value' : value, radix: 16);
    if (parsed == null || value.length != 6) return;
    setState(() => _color = Color(parsed));
  }

  Widget _slider(String label, double value, double min, double max,
      ValueChanged<double> onChanged) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('$label  ${value.toStringAsFixed(2)}',
            style: const TextStyle(color: ViewportStyle.text, fontSize: 12)),
        Slider(value: value, min: min, max: max, onChanged: onChanged),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: ViewportStyle.panel,
      title: const Text('Parametrik material',
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _name,
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(labelText: 'Material nomi'),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: _color,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.white54),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _hex,
                      onChanged: _parseHex,
                      style: const TextStyle(color: Colors.white),
                      decoration: const InputDecoration(
                        labelText: 'Rang (HEX)',
                        hintText: '#B8A58A',
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 7,
                children: [
                  for (final color in const [
                    Color(0xffb8a58a),
                    Color(0xffd8d9d5),
                    Color(0xff374452),
                    Color(0xff8f3e2e),
                    Color(0xff315c68),
                    Color(0xffc79b52),
                  ])
                    InkWell(
                      onTap: () => _setColor(color),
                      borderRadius: BorderRadius.circular(20),
                      child: CircleAvatar(radius: 13, backgroundColor: color),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<double>(
                initialValue: _pattern,
                dropdownColor: ViewportStyle.panel,
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(labelText: 'Sirt naqshi'),
                items: const [
                  DropdownMenuItem(
                      value: 0, child: Text('Beton / tabiiy donador')),
                  DropdownMenuItem(value: 1, child: Text('Yog‘och tolasi')),
                  DropdownMenuItem(value: 2, child: Text('Tosh teksturasi')),
                  DropdownMenuItem(value: 3, child: Text('Plitka')),
                  DropdownMenuItem(value: 4, child: Text('Metall brush')),
                ],
                onChanged: (value) => setState(() => _pattern = value ?? 0),
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<double>(
                initialValue: _profile,
                dropdownColor: ViewportStyle.panel,
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(
                    labelText: 'Procedural shader profili'),
                items: const [
                  DropdownMenuItem(value: 1, child: Text('Yog‘och / tolalar')),
                  DropdownMenuItem(
                      value: 2, child: Text('Marmar / tosh / terrazzo')),
                  DropdownMenuItem(
                      value: 3, child: Text('Metall / brush / oksid')),
                  DropdownMenuItem(
                      value: 4, child: Text('Mato / baxmal to‘qimasi')),
                  DropdownMenuItem(
                      value: 5, child: Text('Charm / g‘adir-budir don')),
                  DropdownMenuItem(
                      value: 6, child: Text('Keramika / plitka / grout')),
                  DropdownMenuItem(
                      value: 7, child: Text('Beton / suvoq / asfalt')),
                  DropdownMenuItem(
                      value: 8, child: Text('Bo‘yoq / qoplama / chip')),
                  DropdownMenuItem(
                      value: 9, child: Text('Rezina / mat mikrograin')),
                ],
                onChanged: (value) => setState(() => _profile = value ?? 7),
              ),
              const SizedBox(height: 8),
              _slider('Variatsiya / seed', _variation, .05, 1,
                  (value) => setState(() => _variation = value)),
              _slider('Metallik', _metallic, 0, 1,
                  (value) => setState(() => _metallic = value)),
              _slider('G‘adir-budurlik', _roughness, .02, 1,
                  (value) => setState(() => _roughness = value)),
              _slider('Specular / aks', _reflectance, 0, 1,
                  (value) => setState(() => _reflectance = value)),
              _slider('Clearcoat / lak', _clearCoat, 0, 1,
                  (value) => setState(() => _clearCoat = value)),
              _slider('Eskirish / edge wear', _wear, 0, 1,
                  (value) => setState(() => _wear = value)),
              _slider('Chang / ifloslik', _dirt, 0, 1,
                  (value) => setState(() => _dirt = value)),
              _slider('Emissive / yoritish', _emission, 0, 2,
                  (value) => setState(() => _emission = value)),
              const Padding(
                padding: EdgeInsets.only(top: 4),
                child: Text(
                  'Material yaratilgach tanlangan yuzaga avtomatik qo‘llanadi. Naqsh masshtabi va relyefini material panelidan keyin ham sozlash mumkin.',
                  style: TextStyle(color: ViewportStyle.muted, fontSize: 11),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Bekor qilish'),
        ),
        FilledButton.icon(
          onPressed: () => Navigator.pop(context, <String, Object?>{
            'name': _name.text.trim(),
            'swatch': _color.toARGB32() & 0xffffff,
            'pattern': _pattern,
            'metallic': _metallic,
            'roughness': _roughness,
            'reflectance': _reflectance,
            'clearCoat': _clearCoat,
            'emission': _emission,
            'profile': _profile,
            'variation': _variation,
            'wear': _wear,
            'dirt': _dirt,
          }),
          icon: const Icon(Icons.check_rounded),
          label: const Text('Yaratish'),
        ),
      ],
    );
  }
}

class _FinishControls extends StatefulWidget {
  const _FinishControls({
    super.key,
    required this.finish,
    required this.applying,
    required this.onChange,
  });

  final Map<String, double> finish;
  final bool applying;
  final ValueChanged<Map<String, double>> onChange;

  @override
  State<_FinishControls> createState() => _FinishControlsState();
}

class _FinishControlsState extends State<_FinishControls> {
  final Map<String, double> _draft = {};
  Timer? _liveThrottle;
  Map<String, double>? _queuedLive;

  @override
  void didUpdateWidget(covariant _FinishControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.applying && !widget.applying) _draft.clear();
  }

  @override
  void dispose() {
    _liveThrottle?.cancel();
    super.dispose();
  }

  void _scheduleLiveUpdate(String key, double value) {
    final merged = {...widget.finish, ..._draft, key: value};
    _queuedLive = merged;
    if (_liveThrottle?.isActive == true) return;
    _liveThrottle = Timer(const Duration(milliseconds: 70), () {
      final pending = _queuedLive;
      _queuedLive = null;
      if (mounted && pending != null) widget.onChange(pending);
    });
  }

  void _commit(String key, double value) {
    _liveThrottle?.cancel();
    _queuedLive = null;
    widget.onChange({...widget.finish, ..._draft, key: value});
  }

  void _resetDefaults() {
    _liveThrottle?.cancel();
    _queuedLive = null;
    const defaults = <String, double>{
      'scale': 1.0,
      'relief': 1.0,
      'roughness': 0.0,
      'wear': 0.0,
      'dirt': 0.0,
    };
    setState(() => _draft.addAll(defaults));
    widget.onChange(defaults);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _slider('scale', 'Naqsh masshtabi', .25, 4, 1),
        _slider('relief', 'Relyef', 0, 2, 1),
        _slider('roughness', 'G‘adir-budurlik', -.4, .4, 0),
        _slider('wear', 'Eskirish', 0, 1, 0),
        _slider('dirt', 'Chang / ifloslik', 0, 1, 0),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            onPressed: widget.applying ? null : _resetDefaults,
            icon: const Icon(Icons.refresh_rounded, size: 15),
            label: const Text('Sozlamalarni nollash',
                style: TextStyle(fontSize: 11.5)),
            style: TextButton.styleFrom(foregroundColor: ViewportStyle.muted),
          ),
        ),
      ],
    );
  }

  Widget _slider(
      String key, String label, double min, double max, double fallback) {
    final value = (_draft[key] ?? widget.finish[key] ?? fallback)
        .clamp(min, max)
        .toDouble();
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Semantics(
        label: label,
        child: ViewportSlider(
          label: label,
          display: value.toStringAsFixed(2),
          value: value,
          min: min,
          max: max,
          onChanged: widget.applying
              ? null
              : (v) {
                  setState(() => _draft[key] = v);
                  _scheduleLiveUpdate(key, v);
                },
          onChangeEnd: (v) => _commit(key, v),
        ),
      ),
    );
  }
}

class _DragFeedbackCard extends StatelessWidget {
  const _DragFeedbackCard({required this.preset});

  final VisualizationMaterialPreset preset;

  @override
  Widget build(BuildContext context) {
    final preview = preset.preview;
    return DefaultTextStyle(
      style: const TextStyle(decoration: TextDecoration.none),
      child: Container(
        width: 116,
        height: 102,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: const Color(0xEC121723),
          borderRadius: BorderRadius.circular(11),
          border: Border.all(color: ViewportStyle.accent, width: 1.6),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: preview == null
                  ? ColoredBox(color: preset.color)
                  : Image.asset(
                      preview,
                      fit: BoxFit.cover,
                      cacheWidth: 220,
                      gaplessPlayback: true,
                      filterQuality: FilterQuality.low,
                      excludeFromSemantics: true,
                      errorBuilder: (_, __, ___) =>
                          ColoredBox(color: preset.color),
                    ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(7, 5, 7, 5),
              child: Text(
                preset.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MaterialTile extends StatelessWidget {
  const _MaterialTile({
    required this.preset,
    this.selected = false,
    this.onTap,
  });

  final VisualizationMaterialPreset preset;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final preview = preset.preview;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 130),
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(11),
        boxShadow: selected
            ? [
                BoxShadow(
                  color: ViewportStyle.accent.withAlpha(88),
                  blurRadius: 11,
                  spreadRadius: 0.5,
                ),
              ]
            : null,
      ),
      child: Material(
        color: selected
            ? ViewportStyle.accent.withAlpha(36)
            : ViewportStyle.surface,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(11),
          side: BorderSide(
            color: selected ? ViewportStyle.accent : ViewportStyle.border,
            width: selected ? 1.8 : 1,
          ),
        ),
        child: InkWell(
          onTap: onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: RepaintBoundary(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      preview == null && preset.procedural
                          ? CustomPaint(
                              isComplex: false,
                              willChange: false,
                              painter: _MaterialPreviewPainter(
                                color: preset.color,
                                category: preset.category,
                                seed: preset.id.hashCode,
                              ),
                              child: const SizedBox.expand(),
                            )
                          : preview == null
                              ? ColoredBox(color: preset.color)
                              : Image.asset(
                                  preview,
                                  fit: BoxFit.cover,
                                  cacheWidth: 260,
                                  filterQuality: FilterQuality.low,
                                  excludeFromSemantics: true,
                                  errorBuilder: (_, __, ___) =>
                                      ColoredBox(color: preset.color),
                                ),
                      if (selected)
                        Positioned(
                          top: 6,
                          right: 6,
                          child: Container(
                            width: 21,
                            height: 21,
                            decoration: const BoxDecoration(
                              color: ViewportStyle.accent,
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.check_rounded,
                              size: 14,
                              color: ViewportStyle.ink,
                            ),
                          ),
                        )
                      else if (preset.group == 'Mening materiallarim')
                        const Positioned(
                          top: 6,
                          right: 6,
                          child: _MapBadge('Mening'),
                        ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 6, 8, 7),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      preset.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: selected ? ViewportStyle.accentGlow : Colors.white,
                        fontSize: 12,
                        fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                        height: 1.15,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      selected ? 'Tanlangan' : preset.category,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: selected
                            ? ViewportStyle.accent
                            : ViewportStyle.muted,
                        fontSize: 10,
                        fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                        height: 1.1,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MapBadge extends StatelessWidget {
  const _MapBadge(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xCC10252A),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
        child: Text(
          label,
          style: const TextStyle(
            color: Color(0xff9cefd9),
            fontSize: 8.5,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

class _MaterialPreviewPainter extends CustomPainter {
  const _MaterialPreviewPainter({
    required this.color,
    required this.category,
    required this.seed,
  });

  final Color color;
  final String category;
  final int seed;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final base = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Color.lerp(color, Colors.white, .20)!,
          color,
          Color.lerp(color, Colors.black, .24)!,
        ],
        stops: const [.0, .48, 1.0],
      ).createShader(rect);
    canvas.drawRect(rect, base);

    final detail = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..color = Colors.white.withAlpha(34);
    final dark = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = .9
      ..color = Colors.black.withAlpha(38);

    switch (category) {
      case 'Yog‘och':
        final offset = (seed % 7) * 2.0;
        for (var i = 0; i < 4; i++) {
          final x = size.width * (.16 + i * .22) + (offset % 6);
          canvas.drawLine(
              Offset(x, 0), Offset(x - 4, size.height), i.isEven ? detail : dark);
        }
      case 'Tosh':
      case 'Beton':
        final r = math.Random(seed);
        for (var i = 0; i < 5; i++) {
          final cx = (.15 + r.nextDouble() * .7) * size.width;
          final cy = (.2 + r.nextDouble() * .6) * size.height;
          canvas.drawCircle(Offset(cx, cy), 3.2 + i * 1.1, i.isEven ? detail : dark);
        }
      case 'Metall':
      case 'Plastik':
      case 'Shisha':
        final gloss = Paint()
          ..color = Colors.white.withAlpha(category == 'Shisha' ? 68 : 42)
          ..strokeWidth = category == 'Shisha' ? 2.4 : 1.3;
        canvas.drawLine(Offset(size.width * .12, size.height),
            Offset(size.width * .55, 0), gloss);
        canvas.drawLine(Offset(size.width * .42, size.height),
            Offset(size.width * .85, 0), detail);
      case 'Mato va teri':
      case 'Keramika':
        for (var i = 1; i < 3; i++) {
          final x = i * size.width / 3;
          final y = i * size.height / 3;
          canvas.drawLine(Offset(x, 0), Offset(x, size.height), dark);
          canvas.drawLine(Offset(0, y), Offset(size.width, y), detail);
        }
      case 'Rezina':
        for (var i = 1; i <= 3; i++) {
          canvas.drawCircle(
              Offset(size.width * (.25 * i), size.height * .5), 2.2, dark);
        }
    }
  }

  @override
  bool shouldRepaint(covariant _MaterialPreviewPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.category != category ||
      oldDelegate.seed != seed;
}
