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

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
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

          ],
        ),

      ],
    );
  }

}
