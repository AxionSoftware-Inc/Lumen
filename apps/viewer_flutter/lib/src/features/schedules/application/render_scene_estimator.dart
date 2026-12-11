import 'dart:math' as math;

import '../../../core/application/render_scene/render_scene_models.dart';
import '../../../core/application/render_scene/render_scene_wall_metrics.dart';
import '../../elements/application/opening_element_parameters.dart';
import '../../elements/application/parameters/room_element_parameters.dart';
import '../../elements/application/parameters/surface_element_parameters.dart';
import '../../elements/application/wall_element_parameters.dart';

class EstimateLineItem {
  const EstimateLineItem({
    required this.label,
    required this.quantity,
    required this.unit,
    required this.unitCost,
    required this.totalCost,
  });

  final String label;
  final double quantity;
  final String unit;
  final double unitCost;
  final double totalCost;
}

class RenderSceneEstimateSummary {
  const RenderSceneEstimateSummary({
    required this.roomCount,
    required this.totalRoomArea,
    required this.totalRoomPerimeter,
    required this.wallCount,
    required this.wallGrossVolume,
    required this.wallNetVolume,
    required this.wallGrossArea,
    required this.wallNetArea,
    required this.brickCount,
    required this.floorCount,
    required this.floorArea,
    required this.floorConcreteVolume,
    required this.ceilingCount,
    required this.ceilingArea,
    required this.doorCount,
    required this.windowCount,
    required this.openingArea,
    required this.lineItems,
    required this.totalCost,
    this.excludedRoomCount = 0,
    this.excludedRoomArea = 0.0,
    this.excludedWallCount = 0,
    this.excludedWallArea = 0.0,
  });

  final int roomCount;
  final double totalRoomArea;
  final double totalRoomPerimeter;
  final int wallCount;
  final double wallGrossVolume;
  final double wallNetVolume;
  final double wallGrossArea;
  final double wallNetArea;
  final int brickCount;
  final int floorCount;
  final double floorArea;
  final double floorConcreteVolume;
  final int ceilingCount;
  final double ceilingArea;
  final int doorCount;
  final int windowCount;
  final double openingArea;
  final List<EstimateLineItem> lineItems;
  final double totalCost;
  final int excludedRoomCount;
  final double excludedRoomArea;
  final int excludedWallCount;
  final double excludedWallArea;
}

class RenderSceneEstimateCatalog {
  const RenderSceneEstimateCatalog({
    this.bricksPerCubicMeter = 500.0,
    this.brickUnitCost = 0.32,
    this.concreteCostPerCubicMeter = 95.0,
    this.floorFinishCostPerSquareMeter = 18.0,
    this.ceilingCostPerSquareMeter = 12.0,
    this.doorUnitCost = 180.0,
    this.windowUnitCost = 220.0,
  });

  final double bricksPerCubicMeter;
  final double brickUnitCost;
  final double concreteCostPerCubicMeter;
  final double floorFinishCostPerSquareMeter;
  final double ceilingCostPerSquareMeter;
  final double doorUnitCost;
  final double windowUnitCost;

  RenderSceneEstimateCatalog copyWith({
    double? bricksPerCubicMeter,
    double? brickUnitCost,
    double? concreteCostPerCubicMeter,
    double? floorFinishCostPerSquareMeter,
    double? ceilingCostPerSquareMeter,
    double? doorUnitCost,
    double? windowUnitCost,
  }) {
    return RenderSceneEstimateCatalog(
      bricksPerCubicMeter: bricksPerCubicMeter ?? this.bricksPerCubicMeter,
      brickUnitCost: brickUnitCost ?? this.brickUnitCost,
      concreteCostPerCubicMeter:
          concreteCostPerCubicMeter ?? this.concreteCostPerCubicMeter,
      floorFinishCostPerSquareMeter:
          floorFinishCostPerSquareMeter ?? this.floorFinishCostPerSquareMeter,
      ceilingCostPerSquareMeter:
          ceilingCostPerSquareMeter ?? this.ceilingCostPerSquareMeter,
      doorUnitCost: doorUnitCost ?? this.doorUnitCost,
      windowUnitCost: windowUnitCost ?? this.windowUnitCost,
    );
  }
}

class RenderSceneEstimator {
  const RenderSceneEstimator._();

  static RenderSceneEstimateSummary summarize(
    RenderScene scene, {
    RenderSceneEstimateCatalog catalog = const RenderSceneEstimateCatalog(),
    Set<int>? excludedElementIds,
    Set<int>? includedElementIds,
    int? filterLevelId,
  }) {
    var roomCount = 0;
    var totalRoomArea = 0.0;
    var totalRoomPerimeter = 0.0;
    var excludedRoomCount = 0;
    var excludedRoomArea = 0.0;
    var wallCount = 0;
    var wallGrossVolume = 0.0;
    var wallNetVolume = 0.0;
    var wallGrossArea = 0.0;
    var wallNetArea = 0.0;
    var excludedWallCount = 0;
    var excludedWallArea = 0.0;
    var floorCount = 0;
    var floorArea = 0.0;
    var floorConcreteVolume = 0.0;
    var ceilingCount = 0;
    var ceilingArea = 0.0;
    var doorCount = 0;
    var windowCount = 0;
    var openingArea = 0.0;

    final openingsByWall = <int, List<RenderSceneObject>>{};
    for (final object in scene.objects) {
      if (object.kindKey != 'door' && object.kindKey != 'window' &&
          object.kindKey != 'opening') {
        continue;
      }
      final hostWallId = OpeningElementParameters.fromObject(object).hostWallId;
      if (hostWallId == null) {
        continue;
      }
      openingsByWall
          .putIfAbsent(hostWallId, () => <RenderSceneObject>[])
          .add(object);
    }

    for (final object in scene.objects) {
      if (filterLevelId != null &&
          object.levelId != null &&
          object.levelId != filterLevelId) {
        continue;
      }
      final elementId = object.elementId;
      if (includedElementIds != null && includedElementIds.isNotEmpty) {
        if (elementId != null && !includedElementIds.contains(elementId)) {
          continue;
        }
      }
      final isExcluded =
          elementId != null && (excludedElementIds?.contains(elementId) ?? false);

      switch (object.kindKey) {
        case 'room':
          final roomParameters = RoomElementParameters.fromObject(object);
          final area = roomParameters.areaSquareMeters ??
              (object.bounds.width * object.bounds.depth);
          final perimeter = roomParameters.perimeterMeters ??
              ((object.bounds.width + object.bounds.depth) * 2.0);
          if (isExcluded) {
            excludedRoomCount += 1;
            excludedRoomArea += area;
          } else {
            roomCount += 1;
            totalRoomArea += area;
            totalRoomPerimeter += perimeter;
          }
          break;
        case 'wall':
          final wallParameters = WallElementParameters.fromObject(object);
          final length =
              RenderSceneWallMetrics.wallLength(object) ?? object.bounds.width;
          final thickness = RenderSceneWallMetrics.wallThickness(object) ??
              math.min(object.bounds.width, object.bounds.depth);
          final height = wallParameters.heightMeters ?? object.bounds.height;
          final grossVolume = length * thickness * height;
          final grossArea = length * height;
          if (isExcluded) {
            excludedWallCount += 1;
            excludedWallArea += grossArea;
            break;
          }
          wallCount += 1;
          final attachedOpenings =
              openingsByWall[object.elementId] ?? const <RenderSceneObject>[];
          var wallOpeningVolume = 0.0;
          var wallOpeningArea = 0.0;
          for (final opening in attachedOpenings) {
            if (opening.elementId != null &&
                (excludedElementIds?.contains(opening.elementId!) ?? false)) {
              continue;
            }
            final openingParameters =
                OpeningElementParameters.fromObject(opening);
            final width = openingParameters.widthMeters ?? opening.bounds.width;
            final openingHeight =
                openingParameters.heightMeters ?? opening.bounds.height;
            wallOpeningArea += width * openingHeight;
            wallOpeningVolume += width * openingHeight * thickness;
          }
          wallGrossVolume += grossVolume;
          wallNetVolume += math.max(0.0, grossVolume - wallOpeningVolume);
          wallGrossArea += grossArea;
          wallNetArea += math.max(0.0, grossArea - wallOpeningArea);
          break;
        case 'floor':
        case 'slab':
          if (isExcluded) break;
          floorCount += 1;
          final surfaceParameters = SurfaceElementParameters.fromObject(object);
          final area = surfaceParameters.areaSquareMeters ??
              (object.bounds.width * object.bounds.depth);
          final thickness =
              surfaceParameters.thicknessMeters ?? object.bounds.height;
          floorArea += area;
          floorConcreteVolume += area * thickness;
          break;
        case 'ceiling':
          if (isExcluded) break;
          ceilingCount += 1;
          final surfaceParameters = SurfaceElementParameters.fromObject(object);
          ceilingArea += surfaceParameters.areaSquareMeters ??
              (object.bounds.width * object.bounds.depth);
          break;
        case 'door':
          if (isExcluded) break;
          doorCount += 1;
          final doorParameters = OpeningElementParameters.fromObject(object);
          openingArea += (doorParameters.widthMeters ?? object.bounds.width) *
              (doorParameters.heightMeters ?? object.bounds.height);
          break;
        case 'window':
          if (isExcluded) break;
          windowCount += 1;
          final windowParameters = OpeningElementParameters.fromObject(object);
          openingArea += (windowParameters.widthMeters ?? object.bounds.width) *
              (windowParameters.heightMeters ?? object.bounds.height);
          break;
      }
    }

    final brickCount =
        (wallNetVolume * catalog.bricksPerCubicMeter).round().clamp(0, 1 << 30);
    final brickCost = brickCount * catalog.brickUnitCost;
    final concreteCost =
        floorConcreteVolume * catalog.concreteCostPerCubicMeter;
    final floorFinishCost = floorArea * catalog.floorFinishCostPerSquareMeter;
    final ceilingCost = ceilingArea * catalog.ceilingCostPerSquareMeter;
    final doorCost = doorCount * catalog.doorUnitCost;
    final windowCost = windowCount * catalog.windowUnitCost;

    final lineItems = <EstimateLineItem>[
      EstimateLineItem(
        label: 'Brick masonry',
        quantity: brickCount.toDouble(),
        unit: 'pcs',
        unitCost: catalog.brickUnitCost,
        totalCost: brickCost,
      ),
      EstimateLineItem(
        label: 'Concrete floor',
        quantity: floorConcreteVolume,
        unit: 'm³',
        unitCost: catalog.concreteCostPerCubicMeter,
        totalCost: concreteCost,
      ),
      EstimateLineItem(
        label: 'Floor finish',
        quantity: floorArea,
        unit: 'm²',
        unitCost: catalog.floorFinishCostPerSquareMeter,
        totalCost: floorFinishCost,
      ),
      EstimateLineItem(
        label: 'Ceiling finish',
        quantity: ceilingArea,
        unit: 'm²',
        unitCost: catalog.ceilingCostPerSquareMeter,
        totalCost: ceilingCost,
      ),
      EstimateLineItem(
        label: 'Doors',
        quantity: doorCount.toDouble(),
        unit: 'pcs',
        unitCost: catalog.doorUnitCost,
        totalCost: doorCost,
      ),
      EstimateLineItem(
        label: 'Windows',
        quantity: windowCount.toDouble(),
        unit: 'pcs',
        unitCost: catalog.windowUnitCost,
        totalCost: windowCost,
      ),
    ];

    final totalCost = lineItems.fold<double>(
      0.0,
      (sum, item) => sum + item.totalCost,
    );

    return RenderSceneEstimateSummary(
      roomCount: roomCount,
      totalRoomArea: totalRoomArea,
      totalRoomPerimeter: totalRoomPerimeter,
      wallCount: wallCount,
      wallGrossVolume: wallGrossVolume,
      wallNetVolume: wallNetVolume,
      wallGrossArea: wallGrossArea,
      wallNetArea: wallNetArea,
      brickCount: brickCount,
      floorCount: floorCount,
      floorArea: floorArea,
      floorConcreteVolume: floorConcreteVolume,
      ceilingCount: ceilingCount,
      ceilingArea: ceilingArea,
      doorCount: doorCount,
      windowCount: windowCount,
      openingArea: openingArea,
      lineItems: lineItems,
      totalCost: totalCost,
      excludedRoomCount: excludedRoomCount,
      excludedRoomArea: excludedRoomArea,
      excludedWallCount: excludedWallCount,
      excludedWallArea: excludedWallArea,
    );
  }
}
