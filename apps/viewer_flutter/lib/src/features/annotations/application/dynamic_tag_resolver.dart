import 'dart:math' as math;

import '../../../core/application/render_scene/render_scene_models.dart';
import '../../../core/domain/units/project_unit_settings.dart';

/// Formatting styles for dynamic BIM tags.
enum DynamicTagStyle {
  /// Standard BIM tag format (e.g. "[D-01] 900x2100" or "[W-01] 1200x1500 (Sill: 0.90m)").
  standard,

  /// Only element mark / identifier (e.g. "D-01" or "W-01").
  markOnly,

  /// Only dimensional metadata (e.g. "900 x 2100 mm").
  dimensionsOnly,

  /// Full parameter readout including fire rating, materials, and constraints.
  fullParameters,
}

/// Dynamic resolver that extracts real-time BIM element parameters into live tag text.
///
/// In real BIM environments, placing a tag on a door, window, wall, or room does
/// not prompt for arbitrary static text. It inspects the element's actual geometry,
/// family type, mark, fire rating, and dimensional properties dynamically.
abstract final class DynamicTagResolver {
  /// Resolves the live display label for [object] based on its current BIM parameters.
  static String resolveTagLabel(
    RenderSceneObject object, {
    DynamicTagStyle style = DynamicTagStyle.standard,
    ProjectUnitSettings units = const ProjectUnitSettings.defaults(),
  }) {
    final kind = object.kindKey.toLowerCase();
    return switch (kind) {
      'door' => _formatDoorTag(object, style, units),
      'window' => _formatWindowTag(object, style, units),
      'wall' => _formatWallTag(object, style, units),
      'room' => _formatRoomTag(object, style, units),
      'floor' || 'slab' => _formatFloorTag(object, style, units),
      'stair' => _formatStairTag(object, style, units),
      'roof' => _formatRoofTag(object, style, units),
      'column' || 'beam' => _formatStructuralTag(object, style, units),
      _ => _formatGenericTag(object, style, units),
    };
  }

  /// Calculates a default 3D anchor position for the tag, typically the visual
  /// center or top-level center of the object.
  static RenderScenePoint resolveTagAnchor(RenderSceneObject object) {
    final bounds = object.bounds;
    return RenderScenePoint(
      x: (bounds.min.x + bounds.max.x) * 0.5,
      y: (bounds.min.y + bounds.max.y) * 0.5,
      z: (bounds.min.z + bounds.max.z) * 0.5,
    );
  }

  // --- Door Tag Formatting ---
  static String _formatDoorTag(
    RenderSceneObject object,
    DynamicTagStyle style,
    ProjectUnitSettings units,
  ) {
    final meta = object.metadata;
    final mark = _extractMark(object, fallbackPrefix: 'D');
    final widthM = _extractDouble(meta, <String>[
      'width_meters',
      'widthMeters',
      'width',
      'opening_width',
    ]) ?? (object.bounds.width > 0 ? object.bounds.width : 0.9);
    final heightM = _extractDouble(meta, <String>[
      'height_meters',
      'heightMeters',
      'height',
      'opening_height',
    ]) ?? (object.bounds.height > 0 ? object.bounds.height : 2.1);
    final fireRating = meta['fire_rating'] ?? meta['fireRating'] ?? meta['fire_resistance'];

    final widthMm = (widthM * 1000).round();
    final heightMm = (heightM * 1000).round();
    final dimStr = '${widthMm}x$heightMm mm';

    return switch (style) {
      DynamicTagStyle.markOnly => mark,
      DynamicTagStyle.dimensionsOnly => dimStr,
      DynamicTagStyle.standard => fireRating != null && fireRating.toString().trim().isNotEmpty
          ? '[$mark] $dimStr | ${fireRating.toString().trim()}'
          : '[$mark] $dimStr',
      DynamicTagStyle.fullParameters => [
          '[$mark] $dimStr',
          if (fireRating != null && fireRating.toString().trim().isNotEmpty)
            'Fire: ${fireRating.toString().trim()}',
          if (meta['material'] != null) 'Mat: ${meta['material']}',
        ].join(' · '),
    };
  }

  // --- Window Tag Formatting ---
  static String _formatWindowTag(
    RenderSceneObject object,
    DynamicTagStyle style,
    ProjectUnitSettings units,
  ) {
    final meta = object.metadata;
    final mark = _extractMark(object, fallbackPrefix: 'W');
    final widthM = _extractDouble(meta, <String>[
      'width_meters',
      'widthMeters',
      'width',
      'opening_width',
    ]) ?? (object.bounds.width > 0 ? object.bounds.width : 1.2);
    final heightM = _extractDouble(meta, <String>[
      'height_meters',
      'heightMeters',
      'height',
      'opening_height',
    ]) ?? (object.bounds.height > 0 ? object.bounds.height : 1.5);
    final sillM = _extractDouble(meta, <String>[
      'sill_height_meters',
      'sillHeightMeters',
      'sill_height',
      'sillHeight',
    ]);

    final widthMm = (widthM * 1000).round();
    final heightMm = (heightM * 1000).round();
    final dimStr = '${widthMm}x$heightMm mm';
    final sillStr = sillM != null ? ' (Sill: ${units.formatLength(sillM)})' : '';

    return switch (style) {
      DynamicTagStyle.markOnly => mark,
      DynamicTagStyle.dimensionsOnly => '$dimStr$sillStr',
      DynamicTagStyle.standard => '[$mark] $dimStr$sillStr',
      DynamicTagStyle.fullParameters => [
          '[$mark] $dimStr$sillStr',
          if (meta['glazing_type'] != null) 'Glass: ${meta['glazing_type']}',
        ].join(' · '),
    };
  }

  // --- Wall Tag Formatting ---
  static String _formatWallTag(
    RenderSceneObject object,
    DynamicTagStyle style,
    ProjectUnitSettings units,
  ) {
    final meta = object.metadata;
    final mark = _extractMark(object, fallbackPrefix: 'WALL');
    final wallType = meta['wall_type_name'] ??
        meta['wall_type'] ??
        meta['type_name'] ??
        meta['familyName'] ??
        'Wall';
    final thicknessM = _extractDouble(meta, <String>[
      'thickness_meters',
      'thicknessMeters',
      'thickness',
      'wall_thickness',
    ]) ?? 0.20;
    final heightM = _extractDouble(meta, <String>[
      'height_meters',
      'heightMeters',
      'height',
      'wall_height',
    ]) ?? (object.bounds.height > 0 ? object.bounds.height : 3.0);

    final thicknessMm = (thicknessM * 1000).round();
    final lengthM = math.sqrt(
      object.bounds.width * object.bounds.width +
      object.bounds.depth * object.bounds.depth,
    );

    return switch (style) {
      DynamicTagStyle.markOnly => mark,
      DynamicTagStyle.dimensionsOnly => 'T: ${thicknessMm}mm · H: ${units.formatLength(heightM)}',
      DynamicTagStyle.standard => '$wallType (${thicknessMm}mm)',
      DynamicTagStyle.fullParameters => [
          '$wallType (${thicknessMm}mm)',
          'H: ${units.formatLength(heightM)}',
          if (lengthM > 0.05) 'L: ${units.formatLength(lengthM)}',
          if (meta['fire_rating'] != null) 'FR: ${meta['fire_rating']}',
        ].join(' · '),
    };
  }

  // --- Room Tag Formatting ---
  static String _formatRoomTag(
    RenderSceneObject object,
    DynamicTagStyle style,
    ProjectUnitSettings units,
  ) {
    final meta = object.metadata;
    final roomName = meta['name'] ?? meta['room_name'] ?? meta['roomName'] ?? 'Room';
    var roomNumber = (meta['number'] ?? meta['room_number'] ?? object.elementId ?? '101').toString();
    if (roomNumber.endsWith('.0')) {
      roomNumber = roomNumber.substring(0, roomNumber.length - 2);
    }
    final areaSqm = _extractDouble(meta, <String>[
      'area',
      'area_sqm',
      'floor_area',
    ]) ?? (object.bounds.width * object.bounds.depth);

    final areaStr = areaSqm > 0 ? '${areaSqm.round()} m²' : '';

    return switch (style) {
      DynamicTagStyle.markOnly => '#$roomNumber',
      DynamicTagStyle.dimensionsOnly => areaStr,
      DynamicTagStyle.standard => areaStr.isNotEmpty ? '$roomName · $areaStr' : '$roomName (#$roomNumber)',
      DynamicTagStyle.fullParameters => [
          '$roomName (#$roomNumber)',
          if (areaStr.isNotEmpty) 'Area: $areaStr',
          if (meta['occupancy'] != null) 'Occ: ${meta['occupancy']}',
        ].join(' · '),
    };
  }

  // --- Floor / Slab Formatting ---
  static String _formatFloorTag(
    RenderSceneObject object,
    DynamicTagStyle style,
    ProjectUnitSettings units,
  ) {
    final meta = object.metadata;
    final name = meta['type_name'] ?? meta['name'] ?? 'Floor Slab';
    final thicknessM = _extractDouble(meta, <String>['thickness_meters', 'thickness']) ?? 0.2;
    final thicknessMm = (thicknessM * 1000).round();
    return switch (style) {
      DynamicTagStyle.markOnly => 'SLAB',
      DynamicTagStyle.dimensionsOnly => 'T: ${thicknessMm}mm',
      _ => '$name (${thicknessMm}mm)',
    };
  }

  // --- Stair Formatting ---
  static String _formatStairTag(
    RenderSceneObject object,
    DynamicTagStyle style,
    ProjectUnitSettings units,
  ) {
    final meta = object.metadata;
    final risers = meta['riser_count'] ?? meta['risers'] ?? meta['steps'];
    final riserStr = risers != null ? ' ($risers risers)' : '';
    return 'Stair$riserStr';
  }

  // --- Roof Formatting ---
  static String _formatRoofTag(
    RenderSceneObject object,
    DynamicTagStyle style,
    ProjectUnitSettings units,
  ) {
    final meta = object.metadata;
    final slope = meta['slope_degrees'] ?? meta['roof_slope'];
    final slopeStr = slope != null ? ' · Slope: $slope°' : '';
    return 'Roof$slopeStr';
  }

  // --- Structural Formatting ---
  static String _formatStructuralTag(
    RenderSceneObject object,
    DynamicTagStyle style,
    ProjectUnitSettings units,
  ) {
    final mark = _extractMark(object, fallbackPrefix: object.kindKey.toUpperCase());
    final meta = object.metadata;
    final profile = meta['profile'] ?? meta['section'] ?? meta['type_name'];
    return profile != null ? '[$mark] $profile' : '[$mark] ${object.kind}';
  }

  // --- Generic Fallback Formatting ---
  static String _formatGenericTag(
    RenderSceneObject object,
    DynamicTagStyle style,
    ProjectUnitSettings units,
  ) {
    final meta = object.metadata;
    final name = meta['name'] ??
        meta['type_name'] ??
        meta['family_name'] ??
        meta['familyName'];
    if (name != null && name.toString().trim().isNotEmpty) {
      return name.toString().trim();
    }
    final mark = _extractMark(object, fallbackPrefix: object.kindKey.toUpperCase());
    return '[$mark]';
  }

  // --- Helper Methods ---
  static String _extractMark(RenderSceneObject object, {required String fallbackPrefix}) {
    final meta = object.metadata;
    final rawMark = meta['mark'] ??
        meta['tag'] ??
        meta['door_mark'] ??
        meta['window_mark'] ??
        meta['type_mark'];
    if (rawMark != null && rawMark.toString().trim().isNotEmpty) {
      return rawMark.toString().trim();
    }
    final id = object.elementId;
    return id != null ? '$fallbackPrefix-${id.toString().padLeft(2, '0')}' : fallbackPrefix;
  }

  static double? _extractDouble(Map<String, Object?> meta, List<String> candidateKeys) {
    for (final key in candidateKeys) {
      final val = meta[key];
      if (val is num) return val.toDouble();
      if (val is String) {
        final parsed = double.tryParse(val);
        if (parsed != null) return parsed;
      }
    }
    return null;
  }
}
