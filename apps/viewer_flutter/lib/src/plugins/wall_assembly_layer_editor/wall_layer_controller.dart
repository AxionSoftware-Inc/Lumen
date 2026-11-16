import 'package:flutter/material.dart';
import '../../core/domain/assemblies/wall_type_catalog.dart';
import '../bim_material_manager/bim_material_models.dart';
import '../bim_material_manager/bim_material_registry.dart';
import 'wall_layer_models.dart';

/// Reactive, decoupled controller for managing compound wall layers and assemblies.
class WallLayerController extends ChangeNotifier {
  WallLayerController({
    String initialName = 'Yangi ko\'p qatlamli devor',
    WallTypeCategory initialCategory = WallTypeCategory.exterior,
    List<WallLayerItem>? initialLayers,
  })  : _name = initialName,
        _category = initialCategory,
        _layers = List<WallLayerItem>.of(
          initialLayers ?? StandardWallAssemblyTemplates.brickInsulated(),
        );

  String _name;
  WallTypeCategory _category;
  final List<WallLayerItem> _layers;

  String get name => _name;
  set name(String val) {
    if (_name == val) return;
    _name = val;
    notifyListeners();
  }

  WallTypeCategory get category => _category;
  set category(WallTypeCategory cat) {
    if (_category == cat) return;
    _category = cat;
    notifyListeners();
  }

  List<WallLayerItem> get layers => List.unmodifiable(_layers);

  /// Total combined wall thickness in meters.
  double get totalThicknessMeters =>
      _layers.fold(0.0, (sum, layer) => sum + layer.thicknessMeters);

  /// Total combined wall thickness in millimeters.
  double get totalThicknessMm => totalThicknessMeters * 1000.0;

  /// Combined thickness of core structural layers.
  double get coreThicknessMeters => _layers
      .where((l) => l.function == AssemblyLayerFunction.core)
      .fold(0.0, (sum, layer) => sum + layer.thicknessMeters);

  /// Total thermal resistance R-Value (m²·K/W) = sum of (d / λ) for all layers
  double get totalRValue =>
      _layers.fold(0.0, (sum, layer) => sum + layer.rValue);

  /// Thermal transmittance U-Value (W/m²·K) = 1 / (Rsi + R + Rse)
  /// Standard surface resistances: Rsi = 0.13, Rse = 0.04 m²·K/W (ISO 6946)
  double get uValue {
    final rTotal = totalRValue + 0.17;
    return rTotal > 0.0 ? 1.0 / rTotal : 0.0;
  }

  /// Total mass per square meter of wall assembly (kg/m²)
  double get totalMassPerM2 =>
      _layers.fold(0.0, (sum, layer) => sum + layer.weightKgM2);

  /// Overall Fire Resistance Class (determined by weakest structural or finish component)
  String get fireResistanceSummary {
    final structuralLayer = _layers.where((l) => l.structural).firstOrNull;
    if (structuralLayer != null) {
      return structuralLayer.physicalProperties.fireResistanceClass;
    }
    return _layers.isNotEmpty
        ? _layers.first.physicalProperties.fireResistanceClass
        : 'EI 30';
  }

  /// Adds a new layer at the specified index or at the end.
  void addLayer({
    int? atIndex,
    String? name,
    double thicknessMeters = 0.05,
    int materialId = 1,
    String materialName = 'Umumiy material',
    AssemblyLayerFunction function = AssemblyLayerFunction.generic,
    Color color = const Color(0xFFCFD8DC),
    bool structural = false,
  }) {
    final newLayer = WallLayerItem(
      id: 'layer_${DateTime.now().millisecondsSinceEpoch}_${_layers.length + 1}',
      name: name ?? 'Yangi qatlam ${_layers.length + 1}',
      materialId: materialId,
      materialName: materialName,
      thicknessMeters: thicknessMeters,
      function: function,
      color: color,
      structural: structural,
    );

    if (atIndex != null && atIndex >= 0 && atIndex <= _layers.length) {
      _layers.insert(atIndex, newLayer);
    } else {
      _layers.add(newLayer);
    }
    notifyListeners();
  }

  /// Removes a layer by index. At least one layer must remain.
  bool removeLayer(int index) {
    if (_layers.length <= 1 || index < 0 || index >= _layers.length) {
      return false;
    }
    _layers.removeAt(index);
    notifyListeners();
    return true;
  }

  /// Moves a layer one position up (closer to exterior face).
  bool moveLayerUp(int index) {
    if (index <= 0 || index >= _layers.length) return false;
    final item = _layers.removeAt(index);
    _layers.insert(index - 1, item);
    notifyListeners();
    return true;
  }

  /// Moves a layer one position down (closer to interior face).
  bool moveLayerDown(int index) {
    if (index < 0 || index >= _layers.length - 1) return false;
    final item = _layers.removeAt(index);
    _layers.insert(index + 1, item);
    notifyListeners();
    return true;
  }

  /// Updates properties of an existing layer.
  void updateLayer(
    int index, {
    String? name,
    double? thicknessMeters,
    int? materialId,
    String? materialName,
    AssemblyLayerFunction? function,
    Color? color,
    bool? structural,
    bool? wrapsOpenings,
    bool? wrapsEnds,
    LayerPhysicalProperties? physicalProperties,
  }) {
    if (index < 0 || index >= _layers.length) return;
    final current = _layers[index];
    _layers[index] = current.copyWith(
      name: name,
      thicknessMeters: thicknessMeters,
      materialId: materialId,
      materialName: materialName,
      function: function,
      color: color,
      structural: structural,
      wrapsOpenings: wrapsOpenings,
      wrapsEnds: wrapsEnds,
      physicalProperties: physicalProperties,
    );
    notifyListeners();
  }

  /// Loads a predefined template.
  void loadTemplate(List<WallLayerItem> template, {String? templateName}) {
    _layers.clear();
    for (final item in template) {
      _layers.add(item.copyWith());
    }
    if (templateName != null) {
      _name = templateName;
    }
    notifyListeners();
  }

  /// Assigns a BIM Material from the central registry, instantly syncing
  /// visual color, name, and physical/thermal properties (λ, density, fire resistance).
  void assignMaterial(
    int index,
    BimMaterialDefinition material, {
    bool updateName = true,
  }) {
    if (index < 0 || index >= _layers.length) return;
    updateLayer(
      index,
      materialId: material.id,
      materialName: material.name,
      name: updateName ? material.name : null,
      color: material.color,
      physicalProperties: LayerPhysicalProperties(
        densityKgM3: material.densityKgM3,
        thermalConductivityW_mK: material.thermalConductivityW_mK,
        fireResistanceClass: material.fireResistanceClass,
      ),
    );
  }

  /// Creates a controller pre-loaded from an existing WallTypeDefinition.
  factory WallLayerController.fromWallTypeDefinition(
    WallTypeDefinition wallType, {
    List<dynamic> availableMaterials = const [],
  }) {
    final materialMap = <int, dynamic>{};
    for (final mat in availableMaterials) {
      if (mat != null) {
        try {
          materialMap[mat.id as int] = mat;
        } catch (_) {}
      }
    }

    final items = <WallLayerItem>[];
    for (int i = 0; i < wallType.layers.length; i++) {
      final l = wallType.layers[i];
      final mat = materialMap[l.materialId];
      final bimMat = BimMaterialRegistry.instance.getMaterial(l.materialId);
      final matName = bimMat != null
          ? bimMat.name
          : (mat != null ? (mat.name as String) : 'Material ${l.materialId}');

      // Select layer color based on BimMaterial, scene material, or function
      Color col = bimMat?.color ?? const Color(0xFFCFD8DC);
      if (bimMat == null) {
        if (l.function == AssemblyLayerFunction.core) {
          col = const Color(0xFFB0BEC5);
        } else if (l.function == AssemblyLayerFunction.insulation) {
          col = const Color(0xFFFFD54F);
        } else if (l.function == AssemblyLayerFunction.exteriorFinish) {
          col = const Color(0xFFD32F2F);
        } else if (l.function == AssemblyLayerFunction.interiorFinish) {
          col = const Color(0xFFFAFAFA);
        }
      }

      final physicalProps = bimMat != null
          ? LayerPhysicalProperties(
              densityKgM3: bimMat.densityKgM3,
              thermalConductivityW_mK: bimMat.thermalConductivityW_mK,
              fireResistanceClass: bimMat.fireResistanceClass,
            )
          : const LayerPhysicalProperties();

      items.add(WallLayerItem(
        id: 'layer_${i + 1}',
        name: matName,
        materialId: l.materialId,
        materialName: matName,
        thicknessMeters: l.thicknessMeters,
        function: l.function,
        color: col,
        structural: l.structural,
        wrapsOpenings: l.wrapsOpenings,
        wrapsEnds: l.wrapsEnds,
        physicalProperties: physicalProps,
      ));
    }

    return WallLayerController(
      initialName: wallType.name,
      initialCategory: wallType.category,
      initialLayers: items.isNotEmpty ? items : null,
    );
  }

  /// Exports current layer configuration to native WallTypeDefinition.
  WallTypeDefinition toWallTypeDefinition(int id) {
    final assemblyLayers =
        _layers.map((l) => l.toAssemblyLayerDefinition()).toList();

    int coreStart = -1;
    int coreEnd = -1;
    for (int i = 0; i < _layers.length; i++) {
      if (_layers[i].function == AssemblyLayerFunction.core) {
        if (coreStart == -1) coreStart = i;
        coreEnd = i;
      }
    }

    return WallTypeDefinition(
      id: id,
      name: _name,
      category: _category,
      totalThicknessMeters: totalThicknessMeters,
      layers: assemblyLayers,
      coreStartLayer: coreStart,
      coreEndLayer: coreEnd,
    );
  }
}
