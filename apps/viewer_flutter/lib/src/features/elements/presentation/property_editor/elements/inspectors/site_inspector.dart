part of '../../property_editor.dart';

class _SitePropertiesSection extends StatefulWidget {
  const _SitePropertiesSection({
    required this.object,
    required this.scene,
    required this.levels,
    required this.units,
    required this.commands,
    required this.onApplied,
  });

  final RenderSceneObject object;
  final RenderScene scene;
  final List<RenderSceneLevel> levels;
  final ProjectUnitSettings units;
  final AuthoringCommandService commands;
  final ApplyInspectorResult onApplied;

  @override
  State<_SitePropertiesSection> createState() => _SitePropertiesSectionState();
}

class _SitePropertiesSectionState extends State<_SitePropertiesSection> {
  late final TextEditingController _elevationController;
  late double _elevation;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _elevation = (widget.object.metadata['elevation'] as num?)?.toDouble() ??
        widget.object.bounds.max.z;
    _elevationController = TextEditingController(
      text: _elevation.toStringAsFixed(2),
    );
  }

  @override
  void didUpdateWidget(covariant _SitePropertiesSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.object.elementId != widget.object.elementId ||
        oldWidget.object.revision != widget.object.revision) {
      _elevation = (widget.object.metadata['elevation'] as num?)?.toDouble() ??
          widget.object.bounds.max.z;
      if (!_busy) {
        _elevationController.text = _elevation.toStringAsFixed(2);
      }
    }
  }

  @override
  void dispose() {
    _elevationController.dispose();
    super.dispose();
  }

  Future<void> _applyElevation(double newZ) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final updatedScene = RenderSceneEditor.updateGroundElevation(
        widget.scene,
        newZ,
      );
      final result = RenderSceneLoadResult(
        scene: updatedScene,
        warnings: const <String>[],
        errors: const <String>[],
      );
      await widget.onApplied(
        result,
        'Yer sathi ${widget.units.formatLength(newZ)} ga o\'zgartirildi',
      );
      if (mounted) {
        setState(() {
          _elevation = newZ;
          _elevationController.text = newZ.toStringAsFixed(2);
        });
      }
    } catch (_) {
      // Ignore
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _applyColor(String hexColor, String colorName) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final updatedMetadata = Map<String, Object?>.from(widget.object.metadata)
        ..['material_color'] = hexColor
        ..['material_name'] = colorName;
      final updatedGround = widget.object.copyWith(
        metadata: updatedMetadata,
        revision: widget.object.revision + 1,
      );
      final nextObjects = widget.scene.objects
          .map((o) => o.elementId == widget.object.elementId ? updatedGround : o)
          .toList(growable: false);
      final updatedScene = widget.scene.copyWith(objects: nextObjects);
      final result = RenderSceneLoadResult(
        scene: updatedScene,
        warnings: const <String>[],
        errors: const <String>[],
      );
      await widget.onApplied(result, 'Yer rangi $colorName ga o‘rnatildi');
    } catch (_) {
      // Ignore
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteGround() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final updatedScene = RenderSceneEditor.deleteObject(
        scene: widget.scene,
        target: widget.object,
      );
      final result = RenderSceneLoadResult(
        scene: updatedScene,
        warnings: const <String>[],
        errors: const <String>[],
      );
      await widget.onApplied(result, 'Yer tekisligi o‘chirildi');
    } catch (_) {
      // Ignore
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final currentColor = widget.object.metadata['material_color']?.toString() ?? '#DCE1E3';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        // Identity Banner
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          margin: const EdgeInsets.only(bottom: 8),
          decoration: BoxDecoration(
            color: colors.primaryContainer.withValues(alpha: 0.35),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: colors.primary.withValues(alpha: 0.25),
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: colors.primary,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: const Icon(
                  Icons.landscape_outlined,
                  size: 16,
                  color: Colors.white,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Yer / Landshaft tekisligi',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                    ),
                    Text(
                      'Balandlik: ${widget.units.formatLength(_elevation)}',
                      style: TextStyle(fontSize: 10, color: colors.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: Icon(Icons.delete_outline, size: 18, color: colors.error),
                tooltip: 'Yerni o‘chirish',
                onPressed: _deleteGround,
              ),
            ],
          ),
        ),

        // Elevation / Level Card
        _InspectorCard(
          title: 'Yer Sathi va Balandligi',
          icon: Icons.height,
          children: <Widget>[
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _elevationController,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                    decoration: InputDecoration(
                      labelText: 'Balandlik (${widget.units.lengthSymbol})',
                      isDense: true,
                      border: const OutlineInputBorder(),
                    ),
                    onSubmitted: (val) {
                      final parsed = double.tryParse(val.trim());
                      if (parsed != null && parsed.isFinite) {
                        _applyElevation(parsed);
                      }
                    },
                  ),
                ),
                const SizedBox(width: 6),
                IconButton.filledTonal(
                  icon: const Icon(Icons.remove, size: 16),
                  tooltip: '-0.10m',
                  onPressed: () => _applyElevation(_elevation - 0.10),
                ),
                const SizedBox(width: 4),
                IconButton.filledTonal(
                  icon: const Icon(Icons.add, size: 16),
                  tooltip: '+0.10m',
                  onPressed: () => _applyElevation(_elevation + 0.10),
                ),
              ],
            ),
            const SizedBox(height: 8),
            // Quick Level Selection Chips
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                ActionChip(
                  label: const Text('0.00 m (Standart)', style: TextStyle(fontSize: 10)),
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _applyElevation(0.0),
                ),
                ActionChip(
                  label: const Text('-0.05 m (Ostki)', style: TextStyle(fontSize: 10)),
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _applyElevation(-0.05),
                ),
                ActionChip(
                  label: const Text('-0.50 m', style: TextStyle(fontSize: 10)),
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _applyElevation(-0.50),
                ),
                for (final lvl in widget.levels.take(2))
                  ActionChip(
                    label: Text('${lvl.name} (${widget.units.formatLength(lvl.elevationMeters)})',
                        style: const TextStyle(fontSize: 10)),
                    visualDensity: VisualDensity.compact,
                    onPressed: () => _applyElevation(lvl.elevationMeters - 0.005),
                  ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 6),

        // Material & Color Presets Card
        _InspectorCard(
          title: 'Yer Qoplamasi va Rangi',
          icon: Icons.palette_outlined,
          children: <Widget>[
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                _buildColorPreset(
                  color: const Color(0xFFDCE1E3),
                  hex: '#DCE1E3',
                  name: 'Arxitektura Kulrang',
                  isSelected: currentColor.toUpperCase() == '#DCE1E3',
                ),
                _buildColorPreset(
                  color: const Color(0xFF70A288),
                  hex: '#70A288',
                  name: 'Tabiiy Maysazor',
                  isSelected: currentColor.toUpperCase() == '#70A288',
                ),
                _buildColorPreset(
                  color: const Color(0xFFA4917B),
                  hex: '#A4917B',
                  name: 'Quruq Tuproq',
                  isSelected: currentColor.toUpperCase() == '#A4917B',
                ),
                _buildColorPreset(
                  color: const Color(0xFF94A3B8),
                  hex: '#94A3B8',
                  name: 'Asfalt / Yo‘l',
                  isSelected: currentColor.toUpperCase() == '#94A3B8',
                ),
                _buildColorPreset(
                  color: const Color(0xFF0F2B48),
                  hex: '#0F2B48',
                  name: 'Chizma (Cyan)',
                  isSelected: currentColor.toUpperCase() == '#0F2B48',
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 6),

        // Action Buttons Card
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            foregroundColor: colors.error,
            side: BorderSide(color: colors.error.withValues(alpha: 0.5)),
          ),
          icon: const Icon(Icons.delete_outline, size: 16),
          label: const Text('Yer tekisligini o‘chirib tashlash'),
          onPressed: _deleteGround,
        ),
      ],
    );
  }

  Widget _buildColorPreset({
    required Color color,
    required String hex,
    required String name,
    required bool isSelected,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: () => _applyColor(hex, name),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.25),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: isSelected ? Theme.of(context).colorScheme.primary : color,
            width: isSelected ? 2.0 : 1.0,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 14,
              height: 14,
              decoration: BoxDecoration(
                color: color,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.black26),
              ),
            ),
            const SizedBox(width: 6),
            Text(name, style: const TextStyle(fontSize: 11)),
          ],
        ),
      ),
    );
  }
}
