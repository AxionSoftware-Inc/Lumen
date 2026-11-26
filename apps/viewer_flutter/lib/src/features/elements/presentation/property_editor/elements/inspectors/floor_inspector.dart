part of '../../property_editor.dart';

class _FloorPropertiesSection extends StatefulWidget {
  const _FloorPropertiesSection({
    required this.object,
    required this.scene,
    required this.units,
    required this.commands,
    required this.onApplied,
    this.onEditBoundary,
  });

  final RenderSceneObject object;
  final RenderScene scene;
  final ProjectUnitSettings units;
  final AuthoringCommandService commands;
  final ApplyInspectorResult onApplied;
  final ValueChanged<RenderSceneObject>? onEditBoundary;

  @override
  State<_FloorPropertiesSection> createState() =>
      _FloorPropertiesSectionState();
}

class _FloorPropertiesSectionState extends State<_FloorPropertiesSection> {
  late int _assemblyId;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _assemblyId = SurfaceElementParameters.fromObject(widget.object).assemblyId;
  }

  @override
  void didUpdateWidget(covariant _FloorPropertiesSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.object.elementId != widget.object.elementId ||
        oldWidget.object.revision != widget.object.revision) {
      _assemblyId =
          SurfaceElementParameters.fromObject(widget.object).assemblyId;
    }
  }

  Future<void> _save(int previousAssemblyId) async {
    final elementId = widget.object.elementId;
    if (elementId == null || _assemblyId == 0 || _busy) return;
    setState(() => _busy = true);
    try {
      final selected = widget.scene.floorTypes
          .where((floorType) => floorType.id == _assemblyId)
          .firstOrNull;
      final result = await widget.commands.setElementAssembly(
        elementId: elementId,
        assemblyId: _assemblyId,
      );
      if (result.scene == null) {
        if (mounted) setState(() => _assemblyId = previousAssemblyId);
        return;
      }
      await widget.onApplied(
        result,
        selected == null ? 'Floor type applied.' : '${selected.name} applied.',
      );
    } catch (_) {
      if (mounted) setState(() => _assemblyId = previousAssemblyId);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final parameters = SurfaceElementParameters.fromObject(widget.object);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final level = widget.scene.levelById(parameters.levelId)?.name ??
        (parameters.levelId != null ? 'Qavat ${parameters.levelId}' : '-');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _InspectorCard(
          title: 'Pol sozlamalari',
          icon: Icons.layers_outlined,
          children: [
            if (widget.scene.floorTypes.isNotEmpty) ...<Widget>[
              DropdownButtonFormField<int>(
                isExpanded: true,
                initialValue: widget.scene.floorTypes.any(
                  (floorType) => floorType.id == _assemblyId,
                )
                    ? _assemblyId
                    : null,
                decoration: _dropdownDecoration('Pol turi (Floor type)'),
                hint: const Text('Pol turini tanlang'),
                items: [
                  for (final floorType in widget.scene.floorTypes)
                    DropdownMenuItem<int>(
                      value: floorType.id,
                      child: Text(
                        '${floorType.name} · ${floorType.surfaceLabel}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (next) {
                  if (next != null && !_busy) {
                    final previous = _assemblyId;
                    setState(() => _assemblyId = next);
                    unawaited(_save(previous));
                  }
                },
              ),
              const SizedBox(height: 6),
            ] else if (parameters.typeName != null) ...[
              _propertyRow('Pol turi', parameters.typeName!),
            ],
            _propertyRow('Qavat (Level)', level),
            if (parameters.areaSquareMeters != null)
              _propertyRow(
                'Maydoni (${widget.units.areaSymbol})',
                widget.units.formatArea(parameters.areaSquareMeters!),
              ),
            if (widget.onEditBoundary != null) ...[
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: () => widget.onEditBoundary!(widget.object),
                  icon: const Icon(Icons.polyline_outlined, size: 18),
                  label: const Text('Chegarani tahrirlash (Edit boundary)'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: colors.primary,
                    side: BorderSide(color: colors.primary.withValues(alpha: 0.6)),
                    padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(ArvelaRadius.sm),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }
}
