part of '../../property_editor.dart';

class _WallPropertiesSection extends StatefulWidget {
  const _WallPropertiesSection({
    required this.object,
    required this.scene,
    required this.levels,
    required this.units,
    required this.commands,
    this.styleRegistry,
    required this.onApplied,
  });
  final RenderSceneObject object;
  final RenderScene scene;
  final List<RenderSceneLevel> levels;
  final ProjectUnitSettings units;
  final AuthoringCommandService commands;
  final ObjectStyleRegistry? styleRegistry;
  final ApplyInspectorResult onApplied;
  @override
  State<_WallPropertiesSection> createState() => _WallPropertiesSectionState();
}

class _WallPropertiesSectionState extends State<_WallPropertiesSection> {
  late int _base;
  late int _top;
  late int _wallTypeId;
  late bool _connected;
  late double _baseOffset;
  late double _topOffset;
  late TextEditingController _baseOffsetController;
  late TextEditingController _topOffsetController;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final parameters = WallElementParameters.fromObject(widget.object);
    _base = parameters.baseLevelId ??
        widget.object.levelId ??
        (widget.levels.isNotEmpty ? widget.levels.first.levelId : 0);
    _top = parameters.topLevelId ?? 0;
    _wallTypeId = parameters.wallTypeId;
    _connected = parameters.isTopConnected;
    _baseOffset = parameters.baseOffsetMeters;
    _topOffset = parameters.topOffsetMeters;
    _baseOffsetController = TextEditingController(
      text: widget.units.formatLength(_baseOffset, withUnit: false),
    );
    _topOffsetController = TextEditingController(
      text: widget.units.formatLength(_topOffset, withUnit: false),
    );
  }

  @override
  void didUpdateWidget(covariant _WallPropertiesSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.object.elementId == widget.object.elementId &&
        oldWidget.object.revision == widget.object.revision) {
      return;
    }
    final parameters = WallElementParameters.fromObject(widget.object);
    _base = parameters.baseLevelId ??
        widget.object.levelId ??
        (widget.levels.isNotEmpty ? widget.levels.first.levelId : 0);
    _top = parameters.topLevelId ?? 0;
    _wallTypeId = parameters.wallTypeId;
    _connected = parameters.isTopConnected;
    _baseOffset = parameters.baseOffsetMeters;
    _topOffset = parameters.topOffsetMeters;
    _baseOffsetController.text =
        widget.units.formatLength(_baseOffset, withUnit: false);
    _topOffsetController.text =
        widget.units.formatLength(_topOffset, withUnit: false);
  }

  @override
  void dispose() {
    _baseOffsetController.dispose();
    _topOffsetController.dispose();
    super.dispose();
  }

  Future<void> _saveWallType(int previousTypeId) async {
    final wallId = widget.object.elementId;
    if (wallId == null) return;
    final selected = widget.scene.wallTypes
        .where((wallType) => wallType.id == _wallTypeId)
        .firstOrNull;
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final result = await widget.commands.setWallType(
        wallId: wallId,
        wallTypeId: _wallTypeId,
      );
      if (result.scene == null) {
        if (mounted) setState(() => _wallTypeId = previousTypeId);
        return;
      }
      await widget.onApplied(
        result,
        selected == null
            ? 'Wall type cleared.'
            : '${selected.name} applied to wall.',
      );
    } catch (_) {
      if (mounted) setState(() => _wallTypeId = previousTypeId);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _applyWallLayers(
    String name,
    WallTypeCategory category,
    List<WallTypeLayerDefinition> layers,
  ) async {
    final wallId = widget.object.elementId;
    if (wallId == null || layers.isEmpty || _busy) return false;
    setState(() => _busy = true);
    try {
      final result = await widget.commands.createWallTypeForWall(
        wallId: wallId,
        category: category,
        name: name,
        layers: layers,
      );
      if (result.scene == null) return false;
      await widget.onApplied(result, 'Wall layers updated.');
      return true;
    } catch (_) {
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openWallAssemblyOverlay(BuildContext context) async {
    final selectedWallType = widget.scene.wallTypes
        .where((type) => type.id == _wallTypeId)
        .firstOrNull;

    WallLayerController controller;
    if (selectedWallType != null) {
      controller = WallLayerController.fromWallTypeDefinition(
        selectedWallType,
        availableMaterials: widget.scene.materials,
      );
    } else {
      controller = WallLayerController();
    }

    final updatedType = await WallLayerEditorDialog.show(
      context: context,
      controller: controller,
      availableMaterials: widget.scene.materials,
    );

    if (updatedType != null && mounted) {
      // Register in Flyweight registry for instant caching and global reuse
      WallTypeFlyweightRegistry.instance.registerType(updatedType);

      await _applyWallLayers(
        updatedType.name,
        updatedType.category,
        updatedType.layers,
      );
    }
  }

  Future<void> _saveConstraints({
    required int previousBase,
    required int previousTop,
    required bool previousConnected,
    double? newBaseOffset,
    double? newTopOffset,
  }) async {
    if (widget.levels.isEmpty || widget.object.elementId == null) return;
    if (_connected && _top == _base) {
      if (mounted) {
        setState(() {
          _base = previousBase;
          _top = previousTop;
          _connected = previousConnected;
        });
      }
      return;
    }
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final baseOffsetToSave = newBaseOffset ?? _baseOffset;
      final topOffsetToSave = newTopOffset ?? _topOffset;
      final top =
          _connected ? (_top == 0 ? widget.levels.last.levelId : _top) : 0;
      final result = await widget.commands.setWallConstraints(
          wallId: widget.object.elementId!,
          baseLevelId: _base,
          topLevelId: top,
          heightMode: _connected ? 1 : 0,
          baseOffsetMeters: baseOffsetToSave,
          topOffsetMeters: topOffsetToSave);
      if (result.scene == null) {
        if (mounted) {
          setState(() {
            _base = previousBase;
            _top = previousTop;
            _connected = previousConnected;
          });
        }
        return;
      }
      _baseOffset = baseOffsetToSave;
      _topOffset = topOffsetToSave;
      _baseOffsetController.text =
          widget.units.formatLength(_baseOffset, withUnit: false);
      _topOffsetController.text =
          widget.units.formatLength(_topOffset, withUnit: false);
      await widget.onApplied(result, 'Wall constraints updated.');
    } catch (_) {
      if (mounted) {
        setState(() {
          _base = previousBase;
          _top = previousTop;
          _connected = previousConnected;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _submitBaseOffset() {
    final parsed = double.tryParse(_baseOffsetController.text.trim());
    if (parsed == null || (parsed - _baseOffset).abs() < 1e-5) return;
    unawaited(_saveConstraints(
      previousBase: _base,
      previousTop: _top,
      previousConnected: _connected,
      newBaseOffset: parsed,
    ));
  }

  void _submitTopOffset() {
    final parsed = double.tryParse(_topOffsetController.text.trim());
    if (parsed == null || (parsed - _topOffset).abs() < 1e-5) return;
    unawaited(_saveConstraints(
      previousBase: _base,
      previousTop: _top,
      previousConnected: _connected,
      newTopOffset: parsed,
    ));
  }

  @override
  Widget build(BuildContext context) {
    if (widget.object.kindKey != 'wall') {
      return const SizedBox.shrink();
    }
    final parameters = WallElementParameters.fromObject(widget.object);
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
                child: const Icon(
                  Icons.architecture_outlined,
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
                      'Devor xususiyatlari',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                      ),
                    ),
                    Text(
                      'Element #${widget.object.elementId ?? '-'} · ${parameters.wallTypeCategory ?? 'Standart'}',
                      style: TextStyle(
                        fontSize: 10.5,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),

        // Section 1: Level & Constraints
        _InspectorCollapsibleSection(
          title: 'Qavat va Chegaralar',
          icon: Icons.straighten_outlined,
          badge: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
            decoration: BoxDecoration(
              color: colors.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              _connected ? 'Bog‘langan' : 'Erkin',
              style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: colors.onSurfaceVariant),
            ),
          ),
          children: <Widget>[
            _levelDrop(
              'Asosiy qavat (Base level)',
              _base,
              (value) {
                if (_busy) return;
                final previousBase = _base;
                final previousTop = _top;
                final previousConnected = _connected;
                setState(() => _base = value);
                unawaited(_saveConstraints(
                  previousBase: previousBase,
                  previousTop: previousTop,
                  previousConnected: previousConnected,
                ));
              },
            ),
            const SizedBox(height: 6),
            _field(
              'Pastki chekinish (Base offset, ${widget.units.lengthSymbol})',
              _baseOffsetController,
              numeric: true,
              onEditingComplete: _submitBaseOffset,
            ),
            const SizedBox(height: 4),
            _compactSwitch(
              label: 'Yuqori qavatga bog‘lash (Top constraint)',
              value: _connected,
              onChanged: widget.levels.isEmpty
                  ? null
                  : (value) {
                      if (_busy) return;
                      final previousBase = _base;
                      final previousTop = _top;
                      final previousConnected = _connected;
                      setState(() => _connected = value);
                      unawaited(_saveConstraints(
                        previousBase: previousBase,
                        previousTop: previousTop,
                        previousConnected: previousConnected,
                      ));
                    },
            ),
            if (_connected && widget.levels.isNotEmpty) ...<Widget>[
              const SizedBox(height: 4),
              _levelDrop(
                'Yuqori qavat (Top level)',
                _top == 0 ? widget.levels.last.levelId : _top,
                (value) {
                  if (_busy) return;
                  final previousBase = _base;
                  final previousTop = _top;
                  final previousConnected = _connected;
                  setState(() => _top = value);
                  unawaited(_saveConstraints(
                    previousBase: previousBase,
                    previousTop: previousTop,
                    previousConnected: previousConnected,
                  ));
                },
              ),
              const SizedBox(height: 6),
              _field(
                'Yuqori chekinish (Top offset, ${widget.units.lengthSymbol})',
                _topOffsetController,
                numeric: true,
                onEditingComplete: _submitTopOffset,
              ),
            ],
          ],
        ),

        // Section 2: Geometry & Joins
        _InspectorCollapsibleSection(
          title: 'Geometriya va Birlashmalar',
          icon: Icons.square_foot_outlined,
          children: <Widget>[
            _propertyRow('Qalinlik (Thickness)', _number(parameters.thicknessMeters, units: widget.units)),
            _propertyRow('Uzunlik (Length)', _number(parameters.lengthMeters, units: widget.units)),
            if (parameters.heightMeters != null)
              _propertyRow('Balandlik (Height)', _number(parameters.heightMeters!, units: widget.units)),
            _propertyRow('Yon maydoni (Gross area)', '${_wallGrossArea().toStringAsFixed(2)} m²'),
            _propertyRow('Hajmi (Volume)', '${_wallGrossVolume().toStringAsFixed(2)} m³'),
            const SizedBox(height: 6),
            _wallJoinAndFlipControls(),
          ],
        ),

        // Section 3: Assembly & Materials (HYBRID OVERLAY APPROACH)
        _InspectorCollapsibleSection(
          title: 'Konstruksiya va Qatlamlar',
          icon: Icons.layers_outlined,
          badge: widget.scene.wallTypes.isNotEmpty
              ? Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                  decoration: BoxDecoration(
                    color: colors.secondaryContainer,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    '${_layerCount()} qatlam',
                    style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: colors.onSecondaryContainer),
                  ),
                )
              : null,
          children: <Widget>[
            if (widget.scene.wallTypes.isNotEmpty) ...<Widget>[
              _wallTypeDrop(),
              const SizedBox(height: 8),
            ],
            _wallAssemblyHybridSection(),
          ],
        ),

        // Section 4: BIM & IFC (Initially collapsed for compactness)
        _InspectorCollapsibleSection(
          title: 'BIM / IFC Standart',
          icon: Icons.data_object_outlined,
          initiallyExpanded: false,
          children: <Widget>[
            _propertyRow('IFC Entity', 'IfcWallStandardCase'),
            _propertyRow('Property Set', 'Pset_WallCommon'),
            _propertyRow('LoadBearing (Ko‘taruvchi)', _wallIsLoadBearing() ? 'Ha (Structural)' : 'Yo‘q'),
            _propertyRow('IsExternal (Joylashuvi)', _wallIsExternal() ? 'Tashqi devor' : 'Ichki devor'),
            _propertyRow('FireRating (Yong‘in)', _wallFireRating()),
          ],
        ),
      ],
    );
  }

  Widget _wallAssemblyHybridSection() {
    final wallType = widget.scene.wallTypes
        .where((type) => type.id == _wallTypeId)
        .firstOrNull;
    final layers = wallType?.layers ?? const <WallTypeLayerDefinition>[];
    final totalThickness = wallType?.totalThicknessMeters ??
        WallElementParameters.fromObject(widget.object).thicknessMeters;

    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: colors.outlineVariant.withValues(alpha: 0.6),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  wallType?.name ?? 'Standart Devor',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: colors.primaryContainer,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  _number(totalThickness, units: widget.units),
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: colors.onPrimaryContainer,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),

          // Mini Visual Layer Cross-Section Strip
          if (layers.isNotEmpty) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: SizedBox(
                height: 18,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (int i = 0; i < layers.length; i++) ...[
                      Expanded(
                        flex: math.max((layers[i].thicknessMeters * 1000).round(), 1),
                        child: Tooltip(
                          message:
                              '${_materialNameForLayer(layers[i].materialId, layers[i].function)} (${(layers[i].thicknessMeters * 1000).toStringAsFixed(0)} mm)',
                          child: Container(
                            color: _materialColorForLayer(layers[i].materialId, i),
                          ),
                        ),
                      ),
                      if (i < layers.length - 1)
                        Container(width: 1, color: Colors.black26),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 6),
            for (int i = 0; i < layers.length; i++) ...[
              Builder(
                builder: (context) {
                  final layer = layers[i];
                  final bimMat = BimMaterialRegistry.instance.getMaterial(layer.materialId);
                  final lambda = bimMat?.thermalConductivityW_mK;
                  final density = bimMat?.densityKgM3;

                  return Container(
                    margin: const EdgeInsets.symmetric(vertical: 2),
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                    decoration: BoxDecoration(
                      color: colors.surface,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: colors.outlineVariant.withValues(alpha: 0.5)),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 12,
                          height: 12,
                          decoration: BoxDecoration(
                            color: _materialColorForLayer(layer.materialId, i),
                            borderRadius: BorderRadius.circular(3),
                            border: Border.all(color: Colors.black26),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _materialNameForLayer(layer.materialId, layer.function),
                                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
                                overflow: TextOverflow.ellipsis,
                              ),
                              Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 0.5),
                                    decoration: BoxDecoration(
                                      color: layer.structural
                                          ? colors.primaryContainer
                                          : colors.surfaceContainerHighest,
                                      borderRadius: BorderRadius.circular(3),
                                    ),
                                    child: Text(
                                      layer.function.label,
                                      style: TextStyle(
                                        fontSize: 9,
                                        fontWeight: layer.structural ? FontWeight.bold : FontWeight.normal,
                                        color: layer.structural ? colors.onPrimaryContainer : colors.onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                                  if (lambda != null) ...[
                                    const SizedBox(width: 4),
                                    Text(
                                      'λ=${lambda.toStringAsFixed(2)}',
                                      style: TextStyle(fontSize: 9.5, color: colors.onSurfaceVariant),
                                    ),
                                  ],
                                  if (density != null) ...[
                                    const SizedBox(width: 4),
                                    Text(
                                      'ρ=${density.toStringAsFixed(0)}',
                                      style: TextStyle(fontSize: 9.5, color: colors.onSurfaceVariant),
                                    ),
                                  ],
                                ],
                              ),
                            ],
                          ),
                        ),
                        Text(
                          '${(layer.thicknessMeters * 1000).toStringAsFixed(0)} mm',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: colors.onSurface,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ],
            const SizedBox(height: 8),

            // Live Physical / Thermal metrics summary
            Builder(
              builder: (context) {
                double totalR = 0.0;
                double totalMass = 0.0;
                String fireClass = 'EI 30';

                for (final l in layers) {
                  final bimMat = BimMaterialRegistry.instance.getMaterial(l.materialId);
                  final lambda = bimMat?.thermalConductivityW_mK ?? 0.81;
                  final density = bimMat?.densityKgM3 ?? 1800.0;
                  if (lambda > 0) totalR += l.thicknessMeters / lambda;
                  totalMass += density * l.thicknessMeters;
                  if (bimMat != null && l.structural) {
                    fireClass = bimMat.fireResistanceClass;
                  }
                }
                final uVal = (totalR + 0.17) > 0 ? 1.0 / (totalR + 0.17) : 0.0;

                return Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  margin: const EdgeInsets.only(bottom: 8),
                  decoration: BoxDecoration(
                    color: colors.surfaceContainerHighest.withValues(alpha: 0.5),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: colors.outlineVariant.withValues(alpha: 0.5)),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      Column(
                        children: [
                          Text('R-qiymat', style: TextStyle(fontSize: 9.5, color: colors.onSurfaceVariant)),
                          Text('${totalR.toStringAsFixed(2)}', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                        ],
                      ),
                      Column(
                        children: [
                          Text('U-qiymat', style: TextStyle(fontSize: 9.5, color: colors.onSurfaceVariant)),
                          Text('${uVal.toStringAsFixed(2)}', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                        ],
                      ),
                      Column(
                        children: [
                          Text('Massa', style: TextStyle(fontSize: 9.5, color: colors.onSurfaceVariant)),
                          Text('${totalMass.toStringAsFixed(0)} kg/m²', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                        ],
                      ),
                      Column(
                        children: [
                          Text('Yong‘in', style: TextStyle(fontSize: 9.5, color: colors.onSurfaceVariant)),
                          Text(fireClass, style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold)),
                        ],
                      ),
                    ],
                  ),
                );
              },
            ),
          ],

          // Big Full Modal Overlay Button (Hybrid approach)
          FilledButton.tonalIcon(
            key: const ValueKey('open_wall_layer_editor_btn'),
            icon: const Icon(Icons.open_in_full, size: 15),
            label: const Text(
              'Qatlamlar va Materiallar (To‘liq oyna)',
              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
            ),
            style: FilledButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 10),
            ),
            onPressed: _busy ? null : () => _openWallAssemblyOverlay(context),
          ),
          const SizedBox(height: 6),
          OutlinedButton.icon(
            key: const ValueKey('open_material_manager_btn'),
            icon: const Icon(Icons.palette_outlined, size: 15),
            label: const Text(
              'Materiallar Kutubxonasi (To‘liq oyna)',
              style: TextStyle(fontSize: 11.5),
            ),
            style: OutlinedButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
            ),
            onPressed: () => BimMaterialManagerDialog.show(
              context,
              selectedObjectId: widget.object.elementId,
              selectedObjectKind: widget.object.kind,
              selectedObjectName: 'Devor #${widget.object.elementId}',
              onApplyToElement: (material) async {
                final service = BimMaterialService(
                  commands: widget.commands,
                  registry: BimMaterialRegistry.instance,
                  styleRegistry: widget.styleRegistry,
                );
                final result = await service.applyMaterialToElement(
                  elementId: widget.object.elementId!,
                  material: material,
                  currentScene: widget.scene,
                );
                await widget.onApplied(
                  result,
                  'Material "${material.name}" devorga qo‘llandi',
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Color _materialColorForLayer(int? matId, int index) {
    if (matId != null) {
      final mat =
          widget.scene.materials.where((m) => m.id == matId).firstOrNull;
      if (mat != null) {
        final parsed = Color(
          int.tryParse(mat.displayColor.replaceFirst('#', '0xFF')) ??
              0xFF9E9E9E,
        );
        return parsed;
      }
      final bimMat = BimMaterialRegistry.instance.getMaterial(matId);
      if (bimMat != null) {
        return bimMat.color;
      }
    }
    const fallbackColors = [
      Color(0xFFB0BEC5),
      Color(0xFFCFD8DC),
      Color(0xFF90A4AE),
      Color(0xFF78909C),
      Color(0xFFBCAAA4),
    ];
    return fallbackColors[index % fallbackColors.length];
  }

  String _materialNameForLayer(int? matId, AssemblyLayerFunction function) {
    if (matId != null) {
      final mat =
          widget.scene.materials.where((m) => m.id == matId).firstOrNull;
      if (mat != null && mat.name.trim().isNotEmpty) {
        return mat.name;
      }
      final bimMat = BimMaterialRegistry.instance.getMaterial(matId);
      if (bimMat != null && bimMat.name.trim().isNotEmpty) {
        return bimMat.name;
      }
    }
    return function.label;
  }

  bool _wallIsLoadBearing() {
    final meta = widget.object.metadata['property.LoadBearing'] ??
        widget.object.metadata['LoadBearing'];
    if (meta == 'false' || meta == false) return false;
    return true;
  }

  bool _wallIsExternal() {
    final cat = WallElementParameters.fromObject(widget.object)
            .wallTypeCategory
            ?.toLowerCase() ??
        '';
    if (cat.contains('interior')) return false;
    if (cat.contains('exterior')) return true;
    final meta = widget.object.metadata['property.IsExternal'] ??
        widget.object.metadata['IsExternal'];
    if (meta == 'false' || meta == false) return false;
    return true;
  }

  String _wallFireRating() {
    final meta = widget.object.metadata['property.FireRating'] ??
        widget.object.metadata['FireRating'];
    if (meta != null && meta.toString().trim().isNotEmpty) {
      return meta.toString();
    }
    return _wallIsExternal() ? 'EI 60' : 'EI 30';
  }

  double _wallGrossArea() {
    final params = WallElementParameters.fromObject(widget.object);
    final h = params.heightMeters ?? 2.8;
    return params.lengthMeters * h;
  }

  double _wallGrossVolume() {
    final params = WallElementParameters.fromObject(widget.object);
    return _wallGrossArea() * params.thicknessMeters;
  }

  Widget _wallTypeDrop() {
    final value = widget.scene.wallTypes.any(
      (wallType) => wallType.id == _wallTypeId,
    )
        ? _wallTypeId
        : 0;
    return DropdownButtonFormField<int>(
      isExpanded: true,
      initialValue: value,
      decoration: _dropdownDecoration('Wall type'),
      items: [
        const DropdownMenuItem<int>(
          value: 0,
          child: Text('Unassigned · Generic'),
        ),
        for (final wallType in widget.scene.wallTypes)
          DropdownMenuItem<int>(
            value: wallType.id,
            child: Text(
              '${wallType.name} · ${wallType.categoryLabel}',
              overflow: TextOverflow.ellipsis,
            ),
          ),
      ],
      onChanged: (next) {
        if (next != null && !_busy) {
          final previous = _wallTypeId;
          setState(() => _wallTypeId = next);
          unawaited(_saveWallType(previous));
        }
      },
    );
  }

  Future<void> _flipWall() async {
    final wallId = widget.object.elementId;
    if (wallId == null || _busy) return;
    setState(() => _busy = true);
    try {
      final result = await widget.commands.flipWall(wallId: wallId);
      if (result.scene != null) {
        await widget.onApplied(result, 'Wall orientation flipped.');
      }
    } catch (_) {
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _toggleJoinAllowed({required bool start}) async {
    final wallId = widget.object.elementId;
    if (wallId == null || _busy) return;
    final disallowStart = widget.object.metadata['disallow_join_start'] == 'true' ||
        widget.object.metadata['disallow_join_start'] == true;
    final disallowEnd = widget.object.metadata['disallow_join_end'] == 'true' ||
        widget.object.metadata['disallow_join_end'] == true;
    setState(() => _busy = true);
    try {
      final result = await widget.commands.setWallJoinAllowed(
        wallId: wallId,
        startAllowed: start ? disallowStart : !disallowStart,
        endAllowed: !start ? disallowEnd : !disallowEnd,
      );
      if (result.scene != null) {
        await widget.onApplied(result, 'Wall join setting updated.');
      }
    } catch (_) {
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _wallJoinAndFlipControls() {
    final disallowStart = widget.object.metadata['disallow_join_start'] == 'true' ||
        widget.object.metadata['disallow_join_start'] == true;
    final disallowEnd = widget.object.metadata['disallow_join_end'] == 'true' ||
        widget.object.metadata['disallow_join_end'] == true;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.swap_horiz, size: 16),
                  label: const Text('Flip Wall'),
                  onPressed: _busy ? null : _flipWall,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  icon: Icon(disallowStart ? Icons.link_off : Icons.link, size: 16),
                  label: Text(disallowStart ? 'Start: Unjoined' : 'Start: Joined'),
                  onPressed: _busy ? null : () => _toggleJoinAllowed(start: true),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  icon: Icon(disallowEnd ? Icons.link_off : Icons.link, size: 16),
                  label: Text(disallowEnd ? 'End: Unjoined' : 'End: Joined'),
                  onPressed: _busy ? null : () => _toggleJoinAllowed(start: false),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  int _layerCount() {
    final parameters = WallElementParameters.fromObject(widget.object);
    if (parameters.layerCount > 0) {
      return parameters.layerCount;
    }
    return widget.scene.wallTypes
            .where((wallType) => wallType.id == _wallTypeId)
            .firstOrNull
            ?.layers
            .length ??
        0;
  }

  Widget _levelDrop(String label, int value, ValueChanged<int> onChanged) =>
      DropdownButtonFormField<int>(
          isExpanded: true,
          initialValue: widget.levels.any((level) => level.levelId == value)
              ? value
              : (widget.levels.isNotEmpty ? widget.levels.first.levelId : null),
          decoration: _dropdownDecoration(label),
          items: [
            for (final level in widget.levels)
              DropdownMenuItem(
                  value: level.levelId,
                  child: Text(
                      '${level.name} (${_number(level.elevationMeters, units: widget.units)})'))
          ],
          onChanged: widget.levels.isEmpty
              ? null
              : (next) {
                  if (next != null) onChanged(next);
                });
}


