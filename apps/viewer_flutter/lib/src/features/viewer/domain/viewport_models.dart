enum ViewportInspector {
  lighting,
  environment,
  materials,
  library,
  floors,
  move,
  presentation,
}

class ViewportLighting {
  String preset = 'daylight';
  String season = 'summer';
  double azimuth = 215;
  double altitude = 46;
  double exposure = 0;
  double cloudCover = .45;
  double haze = .40;
  double skyWarmth = .50;
  String tint = 'natural';
  double windStrength = .38;
  double windDirection = 48;
  double windGustiness = .55;
  bool grassEnabled = true;
  double grassDensity = .72;
  double grassHeight = 1.0;
  double grassDryness = .20;
  double treeDensity = .68;
  double treeHeight = 1.0;
  String treeFamily = 'mixed';
  double lightDensity = .45;
  double lightIntensity = 1;
  double lightWarmth = .72;
  String ground = 'site';
  bool backgroundCity = false;
  double cityHeightScale = 1.0;
  bool cityRoads = true;
  double cityStreetLights = 1.0;
  bool animate = false;
  bool clayRender = false;
  String interiorBackdrop = 'garden';

  Map<String, Object> message(
          {required bool interactive, required bool rebake}) =>
      {
        'preset': preset,
        'season': season,
        'azimuthDegrees': azimuth,
        'altitudeDegrees': altitude,
        'exposureBias': exposure,
        'cloudCover': cloudCover,
        'skyHaze': haze,
        'skyWarmth': skyWarmth,
        'skyTint': tint,
        'buildingLightDensity': lightDensity,
        'buildingLightIntensity': lightIntensity,
        'buildingLightWarmth': lightWarmth,
        'reBakeShadows': rebake,
        'interactive': interactive,
        'animate': !interactive && animate,
      };
}

class LibraryCatalogItem {
  const LibraryCatalogItem({
    required this.id,
    required this.title,
    required this.category,
    required this.previewPath,
    required this.isUserAsset,
    required this.sourceTris,
    required this.trisLod0,
    required this.sizeKb,
  });

  final String id;
  final String title;
  final String category;
  final String previewPath;
  final bool isUserAsset;
  final int sourceTris;
  final int trisLod0;
  final int sizeKb;

  factory LibraryCatalogItem.fromMap(Map<Object?, Object?> map) =>
      LibraryCatalogItem(
        id: map['id']?.toString() ?? '',
        title: map['title']?.toString() ?? '',
        category: map['category']?.toString() ?? 'decor',
        previewPath: map['previewPath']?.toString() ?? '',
        isUserAsset: map['isUserAsset'] == true,
        sourceTris: (map['sourceTris'] as num?)?.toInt() ?? 0,
        trisLod0: (map['trisLod0'] as num?)?.toInt() ?? 0,
        sizeKb: (map['sizeKb'] as num?)?.toInt() ?? 0,
      );
}

class PlacedLibraryItem {
  const PlacedLibraryItem({
    required this.instanceId,
    required this.assetId,
    required this.title,
    required this.x,
    required this.y,
    required this.z,
    required this.rotY,
    required this.scale,
    required this.dimW,
    required this.dimH,
    required this.dimD,
    required this.activeLod,
  });

  final String instanceId;
  final String assetId;
  final String title;
  final double x;
  final double y;
  final double z;
  final double rotY;
  final double scale;
  final double dimW;
  final double dimH;
  final double dimD;
  final int activeLod;

  factory PlacedLibraryItem.fromMap(Map<Object?, Object?> map) =>
      PlacedLibraryItem(
        instanceId: map['instanceId']?.toString() ?? '',
        assetId: map['assetId']?.toString() ?? '',
        title: map['title']?.toString() ?? '',
        x: (map['x'] as num?)?.toDouble() ?? 0.0,
        y: (map['y'] as num?)?.toDouble() ?? 0.0,
        z: (map['z'] as num?)?.toDouble() ?? 0.0,
        rotY: (map['rotY'] as num?)?.toDouble() ?? 0.0,
        scale: (map['scale'] as num?)?.toDouble() ?? 1.0,
        dimW: (map['dimW'] as num?)?.toDouble() ?? 1.0,
        dimH: (map['dimH'] as num?)?.toDouble() ?? 1.0,
        dimD: (map['dimD'] as num?)?.toDouble() ?? 1.0,
        activeLod: (map['activeLod'] as num?)?.toInt() ?? 0,
      );
}

class LibraryStateSnapshot {
  const LibraryStateSnapshot({
    this.catalog = const [],
    this.placedCount = 0,
    this.visibleCount = 0,
    this.shadowCasters = 0,
    this.prototypeCount = 0,
    this.uniquePrototypeCount = 0,
    this.renderedTris = 0,
    this.standardScale = 1.0,
    this.selected,
  });

  final List<LibraryCatalogItem> catalog;
  final int placedCount;
  final int visibleCount;
  final int shadowCasters;
  final int prototypeCount;
  final int uniquePrototypeCount;
  final int renderedTris;
  final double standardScale;
  final PlacedLibraryItem? selected;

  factory LibraryStateSnapshot.fromMap(Map<Object?, Object?> map) {
    final rawCatalog = map['catalog'] as List<Object?>? ?? const [];
    final rawSel = map['selected'] as Map<Object?, Object?>?;
    return LibraryStateSnapshot(
      catalog: rawCatalog
          .whereType<Map<Object?, Object?>>()
          .map(LibraryCatalogItem.fromMap)
          .toList(growable: false),
      placedCount: (map['placedCount'] as num?)?.toInt() ?? 0,
      visibleCount: (map['visibleCount'] as num?)?.toInt() ?? 0,
      shadowCasters: (map['shadowCasters'] as num?)?.toInt() ?? 0,
      prototypeCount: (map['prototypeCount'] as num?)?.toInt() ?? 0,
      uniquePrototypeCount: (map['uniquePrototypeCount'] as num?)?.toInt() ?? 0,
      renderedTris: (map['renderedTris'] as num?)?.toInt() ?? 0,
      standardScale: (map['standardScale'] as num?)?.toDouble() ?? 1.0,
      selected: rawSel == null ? null : PlacedLibraryItem.fromMap(rawSel),
    );
  }
}

class ViewportMaterialPreset {
  const ViewportMaterialPreset(
    this.id,
    this.title,
    this.swatchRgb,
    this.preview, {
    this.group = 'Materiallar',
  });

  factory ViewportMaterialPreset.fromMessage(Map<Object?, Object?> value) {
    return ViewportMaterialPreset(
      value['id'] as String,
      value['title'] as String,
      0xff000000 | (value['swatch'] as int),
      value['preview'] as String?,
      group: value['group'] as String? ?? 'Materiallar',
    );
  }

  final String id;
  final String title;
  final int swatchRgb;
  final String? preview;
  final String group;
}

class ViewportMaterialSelection {
  const ViewportMaterialSelection(
    this.id,
    this.name,
    this.count,
    this.preset, {
    this.enhanced = false,
    this.finish,
  });

  factory ViewportMaterialSelection.fromMessage(Map<Object?, Object?> value) {
    return ViewportMaterialSelection(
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

class ModelTransformState {
  const ModelTransformState({
    this.x = 0.0,
    this.y = 0.0,
    this.z = 0.0,
    this.rotY = 0.0,
    this.rangeXZ = 60.0,
    this.rangeY = 20.0,
  });

  final double x;
  final double y;
  final double z;
  final double rotY;
  final double rangeXZ;
  final double rangeY;

  bool get hasChange =>
      x.abs() > 0.01 || y.abs() > 0.01 || z.abs() > 0.01 || rotY.abs() > 0.1;

  ModelTransformState mergeMap(Map<Object?, Object?> info) {
    final rXZ = (info['rangeXZ'] as num?)?.toDouble();
    final rY = (info['rangeY'] as num?)?.toDouble();
    return ModelTransformState(
      x: (info['x'] as num?)?.toDouble() ?? x,
      y: (info['y'] as num?)?.toDouble() ?? y,
      z: (info['z'] as num?)?.toDouble() ?? z,
      rotY: (info['rotY'] as num?)?.toDouble() ?? rotY,
      rangeXZ: (rXZ != null && rXZ > 0) ? rXZ : rangeXZ,
      rangeY: (rY != null && rY > 0) ? rY : rangeY,
    );
  }

  ModelTransformState copyWith({
    double? x,
    double? y,
    double? z,
    double? rotY,
    double? rangeXZ,
    double? rangeY,
  }) =>
      ModelTransformState(
        x: x ?? this.x,
        y: y ?? this.y,
        z: z ?? this.z,
        rotY: rotY ?? this.rotY,
        rangeXZ: rangeXZ ?? this.rangeXZ,
        rangeY: rangeY ?? this.rangeY,
      );
}

class FloorExplorerState {
  const FloorExplorerState({
    this.labels = const [],
    this.selectedFloor,
    this.explode = 0.0,
  });

  final List<String> labels;
  final int? selectedFloor;
  final double explode;

  FloorExplorerState copyWith({
    List<String>? labels,
    Object? selectedFloor = _unset,
    double? explode,
  }) =>
      FloorExplorerState(
        labels: labels ?? this.labels,
        selectedFloor: identical(selectedFloor, _unset)
            ? this.selectedFloor
            : selectedFloor as int?,
        explode: explode ?? this.explode,
      );
}

const Object _unset = Object();
