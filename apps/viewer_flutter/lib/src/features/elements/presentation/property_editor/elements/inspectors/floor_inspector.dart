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
    final current = widget.scene.floorTypes
        .where((floorType) => floorType.id == _assemblyId)
        .firstOrNull;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        // Header Identity Bar
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          margin: const EdgeInsets.only(bottom: 8),
          decoration: BoxDecoration(
            color: colors.primaryContainer.withValues(alpha: 0.35),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: colors.primary.withValues(alpha: 0.2),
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
                alignment: Alignment.center,
                child: Icon(
                  _icon(widget.object.kindKey),
                  size: 16,
                  color: Colors.white,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Pol / Plita xususiyatlari',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                      ),
                    ),
                    Text(
                      'Element #${widget.object.elementId ?? '-'} · ${current?.name ?? parameters.typeName ?? 'Standart'}',
                      style: TextStyle(
                        fontSize: 10.5,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              if (current != null)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                  decoration: BoxDecoration(
                    color: colors.primaryContainer,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    _number(current.totalThicknessMeters, units: widget.units),
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: colors.onPrimaryContainer,
                    ),
                  ),
                ),
            ],
          ),
        ),

        // Section 1: Konstruksiya va Turlar (Floor Type)
        _InspectorCollapsibleSection(
          title: 'KONSTRUKSIYA VA TURLAR',
          icon: Icons.layers_outlined,
          initiallyExpanded: true,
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
              if (current != null) ...[
                const SizedBox(height: 6),
                _propertyRow('Qatlamlar soni', '${current.layers.length} ta'),
                _propertyRow('Konstruktsiya turi', current.surfaceLabel),
                _propertyRow(
                  'Umumiy qalinlik',
                  _number(current.totalThicknessMeters, units: widget.units),
                ),
              ],
            ] else
              _propertyRow('Pol turi', parameters.typeName ?? '-'),
          ],
        ),
        const SizedBox(height: 6),

        // Section 2: Geometriya va Joylashuv
        _InspectorCollapsibleSection(
          title: 'GEOMETRIYA VA JOYLASHUV',
          icon: Icons.square_foot_outlined,
          initiallyExpanded: true,
          children: [
            _propertyRow('Qavat (Level)', parameters.levelId?.toString() ?? '-'),
            _propertyRow(
              'Maydoni (${widget.units.areaSymbol})',
              parameters.areaSquareMeters == null
                  ? '-'
                  : widget.units.formatArea(parameters.areaSquareMeters!),
            ),
            _propertyRow(
              'Vertikal siljish (${widget.units.lengthSymbol})',
              parameters.verticalOffsetMeters == null
                  ? '-'
                  : widget.units.formatLength(parameters.verticalOffsetMeters!),
            ),
            if (widget.onEditBoundary != null) ...[
              const SizedBox(height: 10),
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
