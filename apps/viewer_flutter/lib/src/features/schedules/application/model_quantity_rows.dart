import '../../../core/application/render_scene/render_scene_models.dart';
import '../../elements/application/element_parameter_values.dart';
import '../../elements/application/opening_element_parameters.dart';
import '../../elements/application/parameters/room_element_parameters.dart';

/// Quantities use model dimensions and contours. Unknown values are omitted.
final class ModelQuantityRows {
  ModelQuantityRows(this.scene) {
    for (final object in scene.objects) {
      if (!isModelOpening(object)) continue;
      final host = OpeningElementParameters.fromObject(object).hostWallId;
      if (host != null) (_openings[host] ??= []).add(object);
    }
  }

  final RenderScene scene;
  final _openings = <int, List<RenderSceneObject>>{};

  static bool isModelOpening(RenderSceneObject object) =>
      const {'door', 'window', 'opening'}.contains(object.kindKey) &&
      !object.metadata.containsKey('parent_element_id');

  static double? positive(RenderSceneObject object, String key) {
    final value = elementParameterDouble(object, key) ??
        elementParameterDouble(object, 'property.$key');
    return value != null && value > 0 ? value : null;
  }

  static double? openingArea(RenderSceneObject object) {
    final width = positive(object, 'width_meters');
    final height = positive(object, 'height_meters');
    return width == null || height == null ? null : width * height;
  }

  double? wallArea(RenderSceneObject wall) {
    final length = positive(wall, 'length_meters');
    final height = positive(wall, 'height_meters');
    return length == null || height == null ? null : length * height;
  }

  double? netWallArea(RenderSceneObject wall) {
    final gross = wallArea(wall);
    if (gross == null) return null;
    final modelDeduction = elementParameterDouble(wall, 'opening_area_m2');
    if (modelDeduction != null) {
      return modelDeduction < 0 || modelDeduction > gross
          ? null
          : gross - modelDeduction;
    }
    var deducted = 0.0;
    for (final opening in _openings[wall.elementId] ?? const []) {
      final area = openingArea(opening);
      if (area == null) return null;
      deducted += area;
    }
    return deducted > gross ? null : gross - deducted;
  }

  double? surfaceArea(RenderSceneObject object) {
    final net = positive(object, 'net_area_m2');
    if (net != null) return net;
    if ((elementParameterInt(object, 'stair_opening_count') ?? 0) > 0) {
      return null;
    }
    final area = positive(object, 'area_m2');
    if (area != null) return area;
    final raw = object.metadata['footprint_points'];
    if (raw is! String) return null;
    final points = <(double, double)>[];
    for (final pair in raw.split(';')) {
      final values = pair.split(',');
      if (values.length != 2) return null;
      final x = double.tryParse(values.first);
      final y = double.tryParse(values.last);
      if (x == null || y == null || !x.isFinite || !y.isFinite) return null;
      points.add((x, y));
    }
    if (points.length < 3) return null;
    final origin = points.first;
    var sum = 0.0;
    for (var i = 1; i < points.length - 1; i++) {
      final a = points[i];
      final b = points[i + 1];
      sum += (a.$1 - origin.$1) * (b.$2 - origin.$2) -
          (b.$1 - origin.$1) * (a.$2 - origin.$2);
    }
    return sum.abs() / 2;
  }

  Iterable<(int, double)> _explicitLayers(RenderSceneObject object) sync* {
    final wallProfile = elementParameterText(object, 'layer_profile');
    final source =
        wallProfile ?? elementParameterText(object, 'quantity_layers');
    if (source == null) return;
    for (final layer in source.split(';')) {
      final pair = layer.split(wallProfile == null ? ',' : ':');
      if (pair.length != 2) continue;
      final id = int.tryParse(pair.first);
      final thickness = double.tryParse(pair.last);
      if (id != null &&
          thickness != null &&
          thickness.isFinite &&
          thickness > 0) {
        yield (id, thickness);
      }
    }
  }

  List<List<String>> build(Iterable<RenderSceneObject> objects) {
    final totals = <(String, String), (double, int)>{};
    final materialNames = {for (final m in scene.materials) m.id: m.name};
    final wallLayers = {for (final t in scene.wallTypes) t.id: t.layers};
    final surfaceLayers = {
      for (final t in [...scene.floorTypes, ...scene.roofTypes]) t.id: t.layers,
    };
    void add(String name, String unit, double? value) {
      final (total, missing) = totals[(name, unit)] ?? (0.0, 0);
      totals[(name, unit)] =
          (total + (value ?? 0), missing + (value == null ? 1 : 0));
    }

    for (final object in objects) {
      final kind = object.kindKey;
      if (object.metadata.containsKey('parent_element_id') &&
          const {'door', 'window', 'opening'}.contains(kind)) {
        continue;
      }
      add(kind, 'ta', 1);
      double? layerArea;
      Iterable<(int, double)> layers = const [];
      final isCurvedWall = kind == 'wall' &&
          (object.metadata['curve_kind'] == 'arc' ||
              positive(object, 'curve_radius_meters') != null);
      if (kind == 'wall') {
        final gross = wallArea(object);
        final net = netWallArea(object);
        final thickness = positive(object, 'thickness_meters');
        add('Devor · yalpi maydon', 'm²', gross);
        add('Devor · sof maydon', 'm²', net);
        add('Devor · sof hajm', 'm³',
            net == null || thickness == null ? null : net * thickness);
        layerArea = net;
        // A curved layer needs its own radius, so a centerline area alone
        // cannot give that layer's volume.
        if (!isCurvedWall) {
          final explicit = _explicitLayers(object).toList(growable: false);
          layers = explicit.isNotEmpty
              ? explicit
              : wallLayers[elementParameterInt(object, 'wall_type_id')]?.map(
                      (layer) => (layer.materialId, layer.thicknessMeters)) ??
                  const [];
        }
      } else if (const {'floor', 'slab', 'ceiling', 'roof'}.contains(kind)) {
        layerArea =
            kind == 'roof' ? positive(object, 'area_m2') : surfaceArea(object);
        add('$kind · maydon', 'm²', layerArea);
        layers = surfaceLayers[elementParameterInt(object, 'assembly_id')]
                ?.map((layer) => (layer.materialId, layer.thicknessMeters)) ??
            _explicitLayers(object);
      } else if (kind == 'room') {
        add('Xona · maydon', 'm²',
            RoomElementParameters.fromObject(object).areaSquareMeters);
      } else if (isModelOpening(object)) {
        add('O‘yiqlar · maydon', 'm²', openingArea(object));
      }
      if (const {'wall', 'floor', 'slab', 'ceiling', 'roof'}.contains(kind)) {
        if (layers.isEmpty) {
          final name =
              materialNames[elementParameterInt(object, 'material_id')];
          final thickness = positive(object, 'thickness_meters');
          if (name == null ||
              layerArea == null ||
              thickness == null ||
              isCurvedWall) {
            add('Materiali yoki hajmi aniqlanmagan', 'ta', 1);
          } else {
            add('Material · $name', 'm³', layerArea * thickness);
          }
        } else {
          for (final layer in layers) {
            final name = materialNames[layer.$1];
            if (name == null) {
              add('Nomi aniqlanmagan material qatlami', 'ta', 1);
              continue;
            }
            add('Material · $name', 'm³',
                layerArea == null ? null : layerArea * layer.$2);
          }
        }
      }
    }
    return [
      for (final entry in totals.entries)
        [
          entry.key.$1,
          entry.value.$2 > 0 && entry.value.$1 == 0
              ? '—'
              : entry.value.$1.toStringAsFixed(entry.key.$2 == 'ta' ? 0 : 3),
          entry.key.$2,
          entry.value.$2 == 0 ? '—' : '${entry.value.$2} ta qiymat yetishmaydi',
        ],
    ];
  }
}
