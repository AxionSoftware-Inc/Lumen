import 'dart:math' as math;
import 'package:flutter/material.dart';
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
  String _query = '';
  String _category = 'Hammasi';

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
  Widget build(BuildContext context) {
    final selected = widget.selection;
    final finish = selected?.finish;
    final groups = <String, List<VisualizationMaterialPreset>>{};
    for (final preset in widget.presets) {
      final inCategory = _category == 'Hammasi' ||
          preset.category == _category ||
          (_category == 'Mening' && preset.group == 'Mening materiallarim');
      final matchesQuery = _query.isEmpty ||
          '${preset.title} ${preset.group} ${preset.id}'
              .toLowerCase()
              .contains(_query);
      if (inCategory && matchesQuery) {
        groups.putIfAbsent(preset.category, () => []).add(preset);
      }
    }
    return ViewportPanel(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: widget.applying ? null : _openCreateMaterial,
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('Yangi parametrik material'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: ViewportStyle.accent,
                  side: const BorderSide(color: ViewportStyle.accent),
                ),
              ),
            ),
            const SizedBox(height: 10),
            const Text(
              'Material kategoriyasi',
              style: TextStyle(
                color: ViewportStyle.text,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            _CategoryBar(
              items: _categoryItems,
              selected: _category,
              onSelected: widget.applying
                  ? null
                  : (value) => setState(() => _category = value),
            ),
            if (selected == null)
              const Text(
                'Materialni model yuzasiga sudrab tashlang.',
                style: TextStyle(color: ViewportStyle.text),
              )
            else ...[
              Text(
                selected.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                selected.preset != null
                    ? 'Kutubxona materiali'
                    : selected.enhanced
                        ? 'Importda avtomatik yaxshilangan'
                        : 'Import materiali',
                style: const TextStyle(color: Color(0xFF9CEFD9), fontSize: 12),
              ),
              if (selected.count > 1)
                Text(
                  'Shu material ${selected.count} ta yuzada ishlatilgan',
                  style:
                      const TextStyle(color: ViewportStyle.muted, fontSize: 12),
                ),
              if (selected.preset != null)
                TextButton.icon(
                  onPressed:
                      widget.applying ? null : () => widget.onApply(null),
                  icon: const Icon(Icons.undo_rounded, size: 18),
                  label: Text(selected.enhanced
                      ? 'Avtomatik holatga qaytish'
                      : 'Import materialini tiklash'),
                  style: TextButton.styleFrom(
                    foregroundColor: ViewportStyle.accent,
                  ),
                ),
              if (finish != null)
                _FinishControls(
                  key: ValueKey((selected.id, selected.preset)),
                  finish: finish,
                  applying: widget.applying,
                  onChange: widget.onFinish,
                ),
            ],
            const SizedBox(height: 10),
            TextField(
              onChanged: (value) =>
                  setState(() => _query = value.trim().toLowerCase()),
              style: const TextStyle(color: Colors.white, fontSize: 13),
              decoration: const InputDecoration(
                isDense: true,
                hintText: 'Material qidirish',
                hintStyle: TextStyle(color: ViewportStyle.muted),
                prefixIcon: Icon(Icons.search, color: ViewportStyle.muted),
              ),
            ),
            if (groups.isEmpty)
              const Padding(
                padding: EdgeInsets.only(top: 10),
                child: Text('Material topilmadi',
                    style: TextStyle(color: ViewportStyle.muted)),
              ),
            for (final group in groups.entries) ...[
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 7),
                child: Text(group.key,
                    style: const TextStyle(
                        color: ViewportStyle.text,
                        fontSize: 12,
                        fontWeight: FontWeight.w600)),
              ),
              Wrap(
                spacing: 7,
                runSpacing: 7,
                children: [
                  for (final preset in group.value)
                    _draggable(preset, selected),
                ],
              ),
            ],
            if (widget.applying) const LinearProgressIndicator(),
            if (widget.error != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(widget.error!,
                    style: const TextStyle(color: Color(0xFFFFCBAE))),
              ),
          ],
        ),
      ),
    );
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
    return Draggable<VisualizationMaterialPreset>(
      key: ValueKey(preset.id),
      data: preset,
      maxSimultaneousDrags: widget.applying ? 0 : 1,
      dragAnchorStrategy: pointerDragAnchorStrategy,
      onDragStarted: () {
        FocusScope.of(context).unfocus();
        widget.onDragActivity(true);
      },
      onDragEnd: (_) => widget.onDragActivity(false),
      feedback: Transform.translate(
        offset: const Offset(12, -45),
        child: _MaterialTile(preset: preset, selected: true),
      ),
      childWhenDragging:
          Opacity(opacity: .36, child: _MaterialTile(preset: preset)),
      child: _MaterialTile(
        preset: preset,
        selected: selected?.preset == preset.id,
        onTap: widget.applying || selected == null
            ? null
            : () => widget.onApply(preset.id),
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
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.only(bottom: 2),
      child: Row(
        children: [
          for (final item in items)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: ChoiceChip(
                selected: selected == item.label,
                label: Text(item.label),
                avatar: Icon(item.icon, size: 15),
                labelStyle: TextStyle(
                  color: selected == item.label
                      ? ViewportStyle.ink
                      : ViewportStyle.text,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
                backgroundColor: ViewportStyle.surface,
                selectedColor: ViewportStyle.accent,
                side: BorderSide(
                  color: selected == item.label
                      ? ViewportStyle.accent
                      : ViewportStyle.border,
                ),
                onSelected: onSelected == null
                    ? null
                    : (value) {
                        if (value) onSelected!(item.label);
                      },
              ),
            ),
        ],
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
  const _FinishControls(
      {super.key,
      required this.finish,
      required this.applying,
      required this.onChange});

  final Map<String, double> finish;
  final bool applying;
  final ValueChanged<Map<String, double>> onChange;

  @override
  State<_FinishControls> createState() => _FinishControlsState();
}

class _FinishControlsState extends State<_FinishControls> {
  final Map<String, double> _draft = {};

  @override
  void didUpdateWidget(covariant _FinishControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.applying && !widget.applying) _draft.clear();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _slider('scale', 'Naqsh masshtabi', .25, 4, 1),
        _slider('relief', 'Relyef', 0, 2, 1),
        _slider('roughness', 'G‘adir-budurlik', -.4, .4, 0),
        _slider('wear', 'Eskirish', 0, 1, 0),
        _slider('dirt', 'Chang / ifloslik', 0, 1, 0),
      ],
    );
  }

  Widget _slider(
      String key, String label, double min, double max, double fallback) {
    final value = (_draft[key] ?? widget.finish[key] ?? fallback)
        .clamp(min, max)
        .toDouble();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('$label  ${value.toStringAsFixed(2)}',
            style: const TextStyle(color: ViewportStyle.text, fontSize: 12)),
        Semantics(
          label: label,
          child: Slider(
            value: value,
            min: min,
            max: max,
            onChanged:
                widget.applying ? null : (v) => setState(() => _draft[key] = v),
            onChangeEnd: (v) => widget.onChange({...widget.finish, key: v}),
          ),
        ),
      ],
    );
  }
}

class _MaterialTile extends StatelessWidget {
  const _MaterialTile(
      {required this.preset, this.selected = false, this.onTap});

  final VisualizationMaterialPreset preset;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final preview = preset.preview;
    return SizedBox(
      width: 88,
      child: Material(
        color: selected ? ViewportStyle.ink : ViewportStyle.surface,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(9),
          side: BorderSide(
            color: selected ? ViewportStyle.accent : ViewportStyle.border,
          ),
        ),
        child: InkWell(
          onTap: onTap,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Stack(
                children: [
                  SizedBox(
                    width: double.infinity,
                    height: 43,
                    child: preview == null && preset.procedural
                        ? CustomPaint(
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
                                cacheWidth: 180,
                                excludeFromSemantics: true,
                                errorBuilder: (_, __, ___) =>
                                    ColoredBox(color: preset.color),
                              ),
                  ),
                  if (preset.procedural)
                    const Positioned(top: 4, right: 4, child: _MapBadge('PBR')),
                  if (preset.procedural || preview != null)
                    const Positioned(
                        bottom: 4, left: 4, child: _MapBadge('NRM')),
                ],
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 5, 4, 6),
                child: Text(
                  preset.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 10),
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
        color: const Color(0xdd10252a),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        child: Text(
          label,
          style: const TextStyle(
            color: Color(0xff9cefd9),
            fontSize: 8,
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
          Color.lerp(color, Colors.white, .18)!,
          color,
          Color.lerp(color, Colors.black, .22)!,
        ],
        stops: const [.0, .46, 1.0],
      ).createShader(rect);
    canvas.drawRect(rect, base);

    final detail = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1
      ..color = Colors.white.withAlpha(38);
    final dark = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = .9
      ..color = Colors.black.withAlpha(42);
    final random = math.Random(seed);

    switch (category) {
      case 'Yog‘och':
        for (var i = -2; i < 9; i++) {
          final x = i * size.width / 6.5;
          final path = Path()..moveTo(x, -4);
          path.cubicTo(x + 8, size.height * .22, x - 10, size.height * .67,
              x + math.sin(i * 2.2) * 8, size.height + 4);
          canvas.drawPath(path, i.isEven ? detail : dark);
        }
      case 'Tosh':
      case 'Beton':
        for (var i = 0; i < 15; i++) {
          final center = Offset(random.nextDouble() * size.width,
              random.nextDouble() * size.height);
          final radius = 1.5 + random.nextDouble() * 5;
          canvas.drawOval(
            Rect.fromCenter(
                center: center, width: radius * 2.2, height: radius),
            i.isEven ? detail : dark,
          );
        }
      case 'Metall':
      case 'Plastik':
        for (var i = -2; i < 12; i++) {
          final x = i * size.width / 8;
          canvas.drawLine(Offset(x, size.height), Offset(x + size.height, 0),
              i.isEven ? detail : dark);
        }
      case 'Shisha':
        final glass = Paint()
          ..color = Colors.white.withAlpha(65)
          ..strokeWidth = 2;
        for (var i = -1; i < 6; i++) {
          final x = i * size.width / 4;
          canvas.drawLine(
              Offset(x, size.height), Offset(x + size.height, 0), glass);
        }
      case 'Mato va teri':
        for (var i = 0; i < 11; i++) {
          final y = i * size.height / 10;
          canvas.drawLine(Offset(0, y), Offset(size.width, y), detail);
          final x = i * size.width / 10;
          canvas.drawLine(Offset(x, 0), Offset(x, size.height), dark);
        }
      case 'Keramika':
        for (var i = 1; i < 4; i++) {
          final x = i * size.width / 4;
          final y = i * size.height / 2;
          canvas.drawLine(Offset(x, 0), Offset(x, size.height), dark);
          canvas.drawLine(Offset(0, y), Offset(size.width, y), dark);
        }
      case 'Rezina':
        for (var y = 5.0; y < size.height; y += 9) {
          for (var x = 4.0; x < size.width; x += 9) {
            canvas.drawCircle(Offset(x, y), 1.2, dark);
          }
        }
    }
    canvas.drawRect(
      rect.deflate(.5),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = Colors.white.withAlpha(28),
    );
  }

  @override
  bool shouldRepaint(covariant _MaterialPreviewPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.category != category ||
      oldDelegate.seed != seed;
}
