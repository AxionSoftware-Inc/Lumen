import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../../../app/settings/app_settings_model.dart';
import '../../../../../core/application/render_scene/render_scene_models.dart';
import '../../../../../core/domain/units/project_unit_settings.dart';
import '../../../../../plugins/object_pattern_style/object_pattern_style_plugin.dart';
import '../../../../annotations/domain/annotative_scale.dart';
import '../../../../authoring/application/geometry/wall_authoring_geometry.dart';
import '../../../../authoring/application/scene/render_scene_editor.dart';
import '../../../../elements/domain/types/opening_type_catalog.dart';
import '../../../../families/application/representation/family_plan_symbol.dart';
import '../../../../families/domain/document/family_document.dart';
import '../../../../families/presentation/runtime/family_runtime_scene_cache.dart';
import '../../../application/viewport/viewer_viewport_scene_policy.dart';
import '../render_scene_level_overlay.dart';
import '../render_scene_native_overlay_painter.dart';
import '../render_scene_viewport_planar.dart';
import '../render_scene_viewport_projection.dart';
import '../render_scene_viewport_types.dart';
import '../room_plan_renderer.dart';
import '../underlay_image_cache.dart';
import 'plan_scene_mixin.dart';
import 'viewport_painter_models.dart';


mixin PlanSymbolsMixin on PlanSceneMixin {
  static final Expando<Float32List> _proxyEdgeCache =
      Expando<Float32List>('planProxySharpEdges');
  static final Expando<Float32List> _fittingEdgeCache =
      Expando<Float32List>('planFittingSharpEdges');

  static bool _isMepFittingObject(RenderSceneObject object) {
    final cat = (object.metadata['revit_category'] ??
            object.metadata['category'] ??
            object.metadata['family_category'] ??
            object.metadata['family_name'] ??
            '')
        .toString()
        .toLowerCase();
    if (cat.isEmpty) return false;
    return cat.contains('fitting') ||
        cat.contains('accessory') ||
        cat.contains('elbow') ||
        cat.contains('tee') ||
        cat.contains('transition') ||
        cat.contains('damper') ||
        cat.contains('valve') ||
        cat.contains('coupling') ||
        cat.contains('union');
  }

  static Float32List _extractProxyEdges(
    RenderSceneMesh mesh, {
    bool isFitting = false,
  }) {
    final cache = isFitting ? _fittingEdgeCache : _proxyEdgeCache;
    final cached = cache[mesh];
    if (cached != null) return cached;

    final positions = mesh.positions;
    final indices = mesh.indices;
    final weldIds = Int32List(positions.length);
    for (var i = 0; i < weldIds.length; i++) {
      weldIds[i] = -1;
    }
    final weldMap = <int, int>{};
    final fallbackWeldMap = <String, int>{};
    final weldedPts = <RenderScenePoint>[];

    int weldIndex(int rawIdx) {
      final existing = weldIds[rawIdx];
      if (existing >= 0) return existing;
      final pt = positions[rawIdx];
      final qx = (pt.x * 1000.0).round();
      final qy = (pt.y * 1000.0).round();
      final qz = (pt.z * 1000.0).round();
      final int w;
      if (qx >= -1048575 &&
          qx <= 1048575 &&
          qy >= -1048575 &&
          qy <= 1048575 &&
          qz >= -1048575 &&
          qz <= 1048575) {
        final key =
            ((qx + 1048576) << 42) | ((qy + 1048576) << 21) | (qz + 1048576);
        w = weldMap.putIfAbsent(key, () {
          final next = weldedPts.length;
          weldedPts.add(pt);
          return next;
        });
      } else {
        final key = '$qx,$qy,$qz';
        w = fallbackWeldMap.putIfAbsent(key, () {
          final next = weldedPts.length;
          weldedPts.add(pt);
          return next;
        });
      }
      weldIds[rawIdx] = w;
      return w;
    }

    // Store first two normals per edge without List allocation per edge:
    // edgeCount[key], n0x, n0y, n0z, n1x, n1y, n1z
    final edgeData = <int, Float32List>{};
    final edgeVerts = <int, int>{};
    final posLen = positions.length;

    for (var i = 0; i + 2 < indices.length; i += 3) {
      final i1 = indices[i];
      final i2 = indices[i + 1];
      final i3 = indices[i + 2];
      if (i1 >= posLen || i2 >= posLen || i3 >= posLen) continue;
      final w1 = weldIndex(i1);
      final w2 = weldIndex(i2);
      final w3 = weldIndex(i3);
      if (w1 == w2 || w2 == w3 || w1 == w3) continue;
      final a = weldedPts[w1];
      final b = weldedPts[w2];
      final c = weldedPts[w3];
      final ux = b.x - a.x, uy = b.y - a.y, uz = b.z - a.z;
      final vx = c.x - a.x, vy = c.y - a.y, vz = c.z - a.z;
      final cx = uy * vz - uz * vy;
      final cy = uz * vx - ux * vz;
      final cz = ux * vy - uy * vx;
      final len = math.sqrt(cx * cx + cy * cy + cz * cz);
      if (len < 1e-9) continue;
      final invLen = 1.0 / len;
      final nx = cx * invLen, ny = cy * invLen, nz = cz * invLen;

      void addEdge(int ea, int eb) {
        final lo = ea < eb ? ea : eb;
        final hi = ea < eb ? eb : ea;
        final edgeKey = (lo << 21) | hi;
        final existing = edgeData[edgeKey];
        if (existing == null) {
          edgeVerts[edgeKey] = edgeKey;
          final arr = Float32List(7);
          arr[0] = 1.0;
          arr[1] = nx;
          arr[2] = ny;
          arr[3] = nz;
          edgeData[edgeKey] = arr;
        } else {
          final count = existing[0].toInt();
          if (count == 1) {
            existing[4] = nx;
            existing[5] = ny;
            existing[6] = nz;
          }
          existing[0] = (count + 1).toDouble();
        }
      }

      addEdge(w1, w2);
      addEdge(w2, w3);
      addEdge(w3, w1);
    }

    final creaseDotThreshold = isFitting ? 0.80 : 0.78;
    var hasClosedEdges = false;
    if (isFitting) {
      for (final d in edgeData.values) {
        if (d[0].toInt() >= 2) {
          hasClosedEdges = true;
          break;
        }
      }
    }
    final out = <double>[];
    for (final entry in edgeData.entries) {
      final d = entry.value;
      final count = d[0].toInt();
      var draw = count == 1 && !(isFitting && hasClosedEdges);
      if (!draw && count >= 2) {
        final dot = d[1] * d[4] + d[2] * d[5] + d[3] * d[6];
        draw = dot < creaseDotThreshold || (d[3] * d[6] < 0);
      }
      if (!draw) continue;
      final packed = edgeVerts[entry.key]!;
      final va = packed >> 21;
      final vb = packed & 0x1FFFFF;
      final pa = weldedPts[va];
      final pb = weldedPts[vb];
      out.add(pa.x);
      out.add(pa.y);
      out.add(pa.z);
      out.add(pb.x);
      out.add(pb.y);
      out.add(pb.z);
    }

    final result = Float32List.fromList(out);
    cache[mesh] = result;
    return result;
  }
  bool isFamilyPlanObject(RenderSceneObject object) {
    if (object.kindKey != 'column' &&
        object.kindKey != 'proxy' &&
        object.kindKey != 'furniture' &&
        object.kindKey != 'fixture' &&
        object.kindKey != 'equipment' &&
        object.kindKey != 'generic') {
      return false;
    }
    final hasSvg = (object.metadata['family_plan_svg'] ??
            object.metadata['property.family_plan_svg'])
        ?.toString()
        .trim()
        .isNotEmpty ??
        false;
    if (hasSvg) return true;
    final assetId = object.metadata['family_asset_id'] ??
        object.metadata['property.family_asset_id'] ??
        object.metadata['asset_id'];
    if (assetId != null && assetId.toString().trim().isNotEmpty) return true;
    return object.kindKey == 'furniture' ||
        object.kindKey == 'fixture' ||
        object.kindKey == 'equipment';
  }

  void drawPlanFamilySymbols(
    Canvas canvas,
    RenderSceneProjection projection,
    Iterable<RenderSceneObject> objects,
  ) {
    final movingId = draftObjectMove?.object.elementId;
    final visibleBounds = (Offset.zero & projection.canvasSize).inflate(40.0);
    final deferredFittings = <RenderSceneObject>[];

    double? activeLevelMinZ;
    double? activeLevelMaxZ;
    if (selectedLevelId != null && scene.levels.isNotEmpty) {
      final sortedLevels = List<RenderSceneLevel>.of(scene.levels)
        ..sort((a, b) => a.elevationMeters.compareTo(b.elevationMeters));
      final idx = sortedLevels.indexWhere((l) => l.levelId == selectedLevelId);
      if (idx >= 0) {
        final elev = sortedLevels[idx].elevationMeters;
        final nextElev = idx + 1 < sortedLevels.length
            ? sortedLevels[idx + 1].elevationMeters
            : elev + 3.8;
        activeLevelMinZ = elev - 0.6;
        activeLevelMaxZ = math.max(nextElev + 0.3, elev + 3.2);
      }
    }

    for (final object in objects) {
      if (object.elementId == movingId) continue;
      if (selectedLevelId != null) {
        if (object.levelId != null && object.levelId != 0) {
          if (object.levelId != selectedLevelId) continue;
        } else if (activeLevelMinZ != null &&
            activeLevelMaxZ != null &&
            object.bounds.isFinite) {
          final midZ = (object.bounds.min.z + object.bounds.max.z) * 0.5;
          if (midZ < activeLevelMinZ || midZ > activeLevelMaxZ) {
            continue;
          }
        }
      }

      // Fast AABB screen culling
      final pMin = projection.project(object.bounds.min).screen;
      final pMax = projection.project(object.bounds.max).screen;
      final screenAabb = Rect.fromPoints(pMin, pMax);
      if (!screenAabb.overlaps(visibleBounds)) continue;

      if (ViewerViewportScenePolicy.isMepObject(object)) {
        final hasPlanSvg = (object.metadata['family_plan_svg'] ??
                    object.metadata['property.family_plan_svg'])
                ?.toString()
                .trim()
                .isNotEmpty ??
            false;
        if (hasPlanSvg &&
            !_isMepFittingObject(object) &&
            object.kindKey != 'pipe' &&
            object.kindKey != 'duct') {
          _drawPlanFamilySymbol(canvas, projection, object);
        } else if (_tryDrawElectricalPlanSymbol(canvas, projection, object)) {
          continue;
        } else if (_isMepFittingObject(object)) {
          deferredFittings.add(object);
        } else {
          _drawPlanCadProxy(canvas, projection, object);
        }
      } else if (isFamilyPlanObject(object)) {
        final hasPlanSvg = (object.metadata['family_plan_svg'] ??
                    object.metadata['property.family_plan_svg'])
                ?.toString()
                .trim()
                .isNotEmpty ??
            false;
        final hasMesh =
            object.featureEdges.isNotEmpty || object.mesh.indices.isNotEmpty;
        if (hasPlanSvg || !hasMesh) {
          _drawPlanFamilySymbol(canvas, projection, object);
        } else {
          _drawPlanCadProxy(canvas, projection, object);
        }
      } else if (object.kindKey == 'proxy') {
        _drawPlanCadProxy(canvas, projection, object);
      }
    }
    for (final fitting in deferredFittings) {
      _drawPlanCadProxy(canvas, projection, fitting);
    }
  }

  bool _tryDrawElectricalPlanSymbol(
    Canvas canvas,
    RenderSceneProjection projection,
    RenderSceneObject object,
  ) {
    final cat = (object.metadata['revit_category'] ??
            object.metadata['category'] ??
            object.metadata['family_category'] ??
            '')
        .toString()
        .trim()
        .toLowerCase();
    if (cat.isEmpty) return false;

    final isWire = cat.contains('wire');
    final isLightingFix = cat.contains('lighting fixture');
    final isLightingDev = cat.contains('lighting device');
    final isElecFix = cat.contains('electrical fixture');
    final isElecEquip = cat.contains('electrical equipment');
    final isFireAlarm = cat.contains('fire alarm');
    final isLowVolt = cat.contains('data device') ||
        cat.contains('communication') ||
        cat.contains('security') ||
        cat.contains('telephone') ||
        cat.contains('nurse call');
    final isConduitOrTray =
        cat.contains('conduit') || cat.contains('cable tray');

    if (!isWire &&
        !isLightingFix &&
        !isLightingDev &&
        !isElecFix &&
        !isElecEquip &&
        !isFireAlarm &&
        !isLowVolt &&
        !isConduitOrTray) {
      return false;
    }

    final id = object.elementId?.toString();
    final isSelected = id != null && selectedElementIds.contains(id);
    final color = isSelected
        ? const Color(0xFF2563EB)
        : (displayStyle == RenderSceneDisplayStyle.solid
            ? const Color(0xFF334155)
            : _resolvePlanProxyColor(object));

    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = isSelected ? 2.2 : 1.4
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = color;
    final fill = Paint()
      ..style = PaintingStyle.fill
      ..color = color.withValues(alpha: isSelected ? 0.25 : 0.14);

    if (isWire) {
      final rawWirePts = object.metadata['wire_points']?.toString() ?? '';
      if (rawWirePts.isNotEmpty) {
        final screenPts = <Offset>[];
        for (final token in rawWirePts.split(';')) {
          final coords = token.split(',');
          if (coords.length >= 2) {
            final wx = double.tryParse(coords[0]);
            final wy = double.tryParse(coords[1]);
            final wz = coords.length >= 3 ? (double.tryParse(coords[2]) ?? 0.0) : 0.0;
            if (wx != null && wy != null) {
              screenPts.add(projection
                  .project(RenderScenePoint(x: wx, y: wy, z: wz))
                  .screen);
            }
          }
        }
        if (screenPts.length >= 2) {
          final path = Path()..moveTo(screenPts.first.dx, screenPts.first.dy);
          for (var i = 1; i < screenPts.length; i++) {
            path.lineTo(screenPts[i].dx, screenPts[i].dy);
          }
          canvas.drawPath(
            path,
            stroke..strokeWidth = isSelected ? 2.2 : 1.25,
          );
          return true;
        }
      }
      final pts = object.mesh.positions;
      if (pts.length >= 2) {
        final start = projection.project(pts.first).screen;
        final end = projection.project(pts.last).screen;
        if ((end - start).distance >= 2.0) {
          final mid = Offset(
            (start.dx + end.dx) * 0.5,
            (start.dy + end.dy) * 0.5 - math.min(18.0, (end - start).distance * 0.12),
          );
          final path = Path()
            ..moveTo(start.dx, start.dy)
            ..quadraticBezierTo(mid.dx, mid.dy, end.dx, end.dy);
          canvas.drawPath(
            path,
            stroke..strokeWidth = isSelected ? 2.0 : 1.15,
          );
        }
      }
      return true;
    }

    if (isConduitOrTray) {
      if (_isMepFittingObject(object)) {
        final center = projection.project(object.bounds.center).screen;
        canvas.drawCircle(center, 3.2, fill);
        canvas.drawCircle(center, 3.2, stroke);
        return true;
      }
      final pMin = projection.project(object.bounds.min).screen;
      final pMax = projection.project(object.bounds.max).screen;
      final rect = Rect.fromPoints(pMin, pMax);
      if (cat.contains('cable tray')) {
        canvas.drawRect(rect, fill);
        canvas.drawRect(rect, stroke);
      } else {
        // Conduit: crisp single line along major axis
        if (rect.width >= rect.height) {
          canvas.drawLine(
            Offset(rect.left, rect.center.dy),
            Offset(rect.right, rect.center.dy),
            stroke..strokeWidth = isSelected ? 2.2 : 1.5,
          );
        } else {
          canvas.drawLine(
            Offset(rect.center.dx, rect.top),
            Offset(rect.center.dx, rect.bottom),
            stroke..strokeWidth = isSelected ? 2.2 : 1.5,
          );
        }
      }
      return true;
    }

    final center = projection.project(object.bounds.center).screen;
    final pMin = projection.project(object.bounds.min).screen;
    final pMax = projection.project(object.bounds.max).screen;
    final rect = Rect.fromPoints(pMin, pMax);

    if (isElecEquip) {
      final box = Rect.fromCenter(
        center: center,
        width: rect.width.clamp(12.0, 36.0),
        height: rect.height.clamp(8.0, 24.0),
      );
      canvas.drawRect(box, fill);
      canvas.drawRect(box, stroke);
      final tri = Path()
        ..moveTo(box.left, box.bottom)
        ..lineTo(box.right, box.top)
        ..lineTo(box.right, box.bottom)
        ..close();
      canvas.drawPath(tri, Paint()..color = color.withValues(alpha: 0.45));
      return true;
    }

    if (isLightingFix) {
      if (rect.width > 16.0 || rect.height > 16.0) {
        final box = Rect.fromCenter(
          center: center,
          width: rect.width.clamp(10.0, 40.0),
          height: rect.height.clamp(6.0, 24.0),
        );
        canvas.drawRect(box, fill);
        canvas.drawRect(box, stroke);
        canvas.drawLine(box.topLeft, box.bottomRight, stroke..strokeWidth = 1.0);
        canvas.drawLine(box.bottomLeft, box.topRight, stroke..strokeWidth = 1.0);
      } else {
        const r = 6.5;
        canvas.drawCircle(center, r, fill);
        canvas.drawCircle(center, r, stroke);
        canvas.drawLine(center + const Offset(-4, -4), center + const Offset(4, 4), stroke);
        canvas.drawLine(center + const Offset(-4, 4), center + const Offset(4, -4), stroke);
      }
      return true;
    }

    if (isLightingDev || isElecFix) {
      const r = 5.5;
      canvas.drawCircle(center, r, fill);
      canvas.drawCircle(center, r, stroke);
      if (isElecFix) {
        canvas.drawLine(center + const Offset(-3, -2), center + const Offset(-7, -2), stroke);
        canvas.drawLine(center + const Offset(-3, 2), center + const Offset(-7, 2), stroke);
      } else {
        canvas.drawLine(center, center + const Offset(6, -6), stroke);
      }
      return true;
    }

    // Fire Alarm / Low Voltage: crisp diamond symbol
    const d = 6.0;
    final diamond = Path()
      ..moveTo(center.dx, center.dy - d)
      ..lineTo(center.dx + d, center.dy)
      ..lineTo(center.dx, center.dy + d)
      ..lineTo(center.dx - d, center.dy)
      ..close();
    canvas.drawPath(diamond, fill);
    canvas.drawPath(diamond, stroke);
    return true;
  }

  Color _resolvePlanProxyColor(RenderSceneObject object) {
    final isUnderlay =
        object.metadata['is_context_underlay']?.toString().toLowerCase() ==
            'true';
    if (isUnderlay) {
      return const Color(0xFF475569).withValues(alpha: 0.80);
    }
    final rawHex = (object.metadata['material_color'] ??
            object.metadata['color'] ??
            '')
        .toString()
        .trim();
    Color? parsedColor;
    if (rawHex.startsWith('#') && rawHex.length >= 7) {
      final parsed = int.tryParse(rawHex.substring(1, 7), radix: 16);
      if (parsed != null) {
        parsedColor = Color(0xFF000000 | parsed);
        final r = (parsed >> 16) & 0xFF;
        final g = (parsed >> 8) & 0xFF;
        final b = parsed & 0xFF;
        final maxDiff = math.max(
          (r - g).abs(),
          math.max((g - b).abs(), (r - b).abs()),
        );
        if (maxDiff >= 20) {
          return parsedColor;
        }
      }
    }
    final sys = (object.metadata['mep_system_classification'] ??
            object.metadata['mep_system_name'] ??
            '')
        .toString()
        .trim()
        .toLowerCase();
    final cat = (object.metadata['revit_category'] ??
            object.metadata['category'] ??
            object.metadata['family_category'] ??
            '')
        .toString()
        .trim()
        .toLowerCase();
    if (cat.contains('plumbing fixture')) return const Color(0xFF64748B);
    if (cat.contains('mechanical equipment')) return const Color(0xFF475569);
    if (cat.contains('electrical equipment')) return const Color(0xFFEA580C);
    if (sys.contains('hot water') || sys.contains('dhw')) {
      return const Color(0xFFDC2626);
    }
    if (sys.contains('cold water') || sys.contains('dcw')) {
      return const Color(0xFF0284C7);
    }
    if (sys.contains('vent')) return const Color(0xFF84CC16);
    if (sys.contains('sanitary') ||
        sys.contains('waste') ||
        sys.contains('sewer')) {
      return const Color(0xFF15803D);
    }
    if (sys.contains('storm') || sys.contains('drain')) {
      return const Color(0xFF0D9488);
    }
    if (sys.contains('fire') || sys.contains('sprinkler')) {
      return const Color(0xFFEF4444);
    }
    if (sys.contains('hydronic return') || sys.contains('chw return')) {
      return const Color(0xFF2563EB);
    }
    if (sys.contains('hydronic') || sys.contains('heating')) {
      return const Color(0xFFEA580C);
    }
    if (sys.contains('outside') || sys.contains('fresh')) {
      return const Color(0xFF10B981);
    }
    if (sys.contains('supply air')) return const Color(0xFF0EA5E9);
    if (sys.contains('return air')) return const Color(0xFF8B5CF6);
    if (sys.contains('exhaust air')) return const Color(0xFFF59E0B);
    if (cat.contains('air terminal')) return const Color(0xFF38BDF8);
    if (cat.contains('duct')) return const Color(0xFF0EA5E9);
    if (cat.contains('pipe')) return const Color(0xFF0284C7);
    if (cat.contains('conduit')) return const Color(0xFFD97706);
    if (cat.contains('cable tray')) return const Color(0xFFB45309);
    if (cat.contains('wire')) return const Color(0xFFE11D48);
    if (cat.contains('lighting fixture')) return const Color(0xFFEAB308);
    if (cat.contains('lighting device')) return const Color(0xFFF59E0B);
    if (cat.contains('electrical fixture')) return const Color(0xFFF97316);
    if (cat.contains('fire alarm')) return const Color(0xFFEF4444);
    if (cat.contains('data device') ||
        cat.contains('communication') ||
        cat.contains('security') ||
        cat.contains('telephone') ||
        cat.contains('nurse call')) {
      return const Color(0xFF7C3AED);
    }
    return parsedColor ?? const Color(0xFF475569);
  }

  Path? buildCadProxyPlanPath(
    RenderSceneObject object,
    RenderSceneProjection projection,
  ) {
    if (object.featureEdges.isNotEmpty) {
      final path = Path();
      for (final edge in object.featureEdges) {
        final p1 = projection.project(edge.start).screen;
        final p2 = projection.project(edge.end).screen;
        if ((p2 - p1).distanceSquared >= 0.25) {
          path.moveTo(p1.dx, p1.dy);
          path.lineTo(p2.dx, p2.dy);
        }
      }
      return path;
    }
    final positions = object.mesh.positions;
    final indices = object.mesh.indices;
    if (positions.isEmpty || indices.isEmpty) return null;
    final segments =
        _extractProxyEdges(object.mesh, isFitting: _isMepFittingObject(object));
    if (segments.isEmpty) return null;
    final path = Path();
    for (var i = 0; i + 5 < segments.length; i += 6) {
      final p1 = projection
          .project(RenderScenePoint(
              x: segments[i], y: segments[i + 1], z: segments[i + 2]))
          .screen;
      final p2 = projection
          .project(RenderScenePoint(
              x: segments[i + 3], y: segments[i + 4], z: segments[i + 5]))
          .screen;
      final dx = p2.dx - p1.dx;
      final dy = p2.dy - p1.dy;
      if (dx * dx + dy * dy >= 0.25) {
        path.moveTo(p1.dx, p1.dy);
        path.lineTo(p2.dx, p2.dy);
      }
    }
    return path;
  }

  void _drawPlanCadProxy(
    Canvas canvas,
    RenderSceneProjection projection,
    RenderSceneObject object,
  ) {
    final format =
        object.metadata['source_format']?.toString().toLowerCase() ?? '';
    if (format == 'image') return;

    final id = object.elementId?.toString();
    final isSelected = id != null && selectedElementIds.contains(id);
    final isUnderlay =
        object.metadata['is_context_underlay']?.toString().toLowerCase() ==
            'true';
    final isFitting = !isUnderlay && _isMepFittingObject(object);
    final baseColor = isSelected
        ? const Color(0xFF2563EB)
        : id != null && id == highlightedElementId
            ? const Color(0xFFDC2626)
            : _resolvePlanProxyColor(object);
    final color = isFitting && !isSelected
        ? (Color.lerp(baseColor, const Color(0xFF0F172A), 0.35) ?? baseColor)
        : baseColor;

    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round
      ..strokeWidth = isSelected
          ? 2.2
          : (isUnderlay ? 0.95 : (isFitting ? 1.55 : 1.20))
      ..color = color;

    if (object.featureEdges.isNotEmpty) {
      final path = Path();
      for (final edge in object.featureEdges) {
        final p1 = projection.project(edge.start).screen;
        final p2 = projection.project(edge.end).screen;
        if ((p2 - p1).distanceSquared >= 0.25) {
          path.moveTo(p1.dx, p1.dy);
          path.lineTo(p2.dx, p2.dy);
        }
      }
      if (isFitting && displayStyle != RenderSceneDisplayStyle.wireframe) {
        canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeJoin = StrokeJoin.round
            ..strokeCap = StrokeCap.round
            ..strokeWidth = 2.4
            ..color = baseColor.withValues(alpha: 0.32),
        );
      }
      canvas.drawPath(path, paint);
      return;
    }

    final positions = object.mesh.positions;
    final indices = object.mesh.indices;
    if (positions.isEmpty || indices.isEmpty) {
      if (isFitting || ViewerViewportScenePolicy.isMepObject(object)) {
        return;
      }
      final pMin = projection.project(object.bounds.min).screen;
      final pMax = projection.project(object.bounds.max).screen;
      final rect = Rect.fromPoints(pMin, pMax);
      if (rect.width >= 1.5 || rect.height >= 1.5) {
        final fillPaint = Paint()
          ..style = PaintingStyle.fill
          ..color = baseColor.withValues(alpha: isUnderlay ? 0.08 : 0.22);
        canvas.drawRect(rect, fillPaint);
        canvas.drawRect(rect, paint);
      }
      return;
    }

    final segments = _extractProxyEdges(object.mesh, isFitting: isFitting);
    if (segments.isEmpty) return;
    final path = Path();
    for (var i = 0; i + 5 < segments.length; i += 6) {
      final p1 = projection
          .project(RenderScenePoint(
              x: segments[i], y: segments[i + 1], z: segments[i + 2]))
          .screen;
      final p2 = projection
          .project(RenderScenePoint(
              x: segments[i + 3], y: segments[i + 4], z: segments[i + 5]))
          .screen;
      final dx = p2.dx - p1.dx;
      final dy = p2.dy - p1.dy;
      if (dx * dx + dy * dy >= 0.25) {
        path.moveTo(p1.dx, p1.dy);
        path.lineTo(p2.dx, p2.dy);
      }
    }
    if (isFitting) {
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeJoin = StrokeJoin.round
          ..strokeCap = StrokeCap.round
          ..strokeWidth = 2.4
          ..color = baseColor.withValues(alpha: 0.32),
      );
    }
    canvas.drawPath(path, paint);
  }

  FamilyCategory _familyCategoryForKind(String kindKey) => switch (kindKey) {
        'furniture' => FamilyCategory.furniture,
        'fixture' || 'equipment' => FamilyCategory.casework,
        'column' => FamilyCategory.column,
        _ => FamilyCategory.genericModel,
      };

  void _drawPlanFamilySymbol(
    Canvas canvas,
    RenderSceneProjection projection,
    RenderSceneObject object, {
    RenderScenePoint delta = const RenderScenePoint(x: 0, y: 0, z: 0),
  }) {
    final id = object.elementId?.toString();
    final color = id != null && selectedElementIds.contains(id)
        ? const Color(0xFF2563EB)
        : id != null && id == highlightedElementId
            ? const Color(0xFFDC2626)
            : const Color(0xFF475569);
    final center = object.bounds.center;

    // Fast screen-size evaluation for 2D LOD (Level of Detail)
    final pMin = projection.project(object.bounds.min).screen;
    final pMax = projection.project(object.bounds.max).screen;
    final screenSpan = math.max((pMax.dx - pMin.dx).abs(), (pMax.dy - pMin.dy).abs());
    final isCoarseLod = screenSpan < 16.0;

    var svg = object.metadata['family_plan_svg'] ??
        object.metadata['property.family_plan_svg'];
    if (svg == null || (svg is String && svg.trim().isEmpty)) {
      final name = object.metadata['name']?.toString() ??
          object.metadata['family_name']?.toString() ??
          object.kindKey;
      final width = (object.bounds.max.x - object.bounds.min.x).abs();
      final depth = (object.bounds.max.y - object.bounds.min.y).abs();
      final rawRad = double.tryParse(
          '${object.metadata['rotation_radians'] ?? object.metadata['rotationRadians'] ?? ''}');
      final rawDeg = double.tryParse(
          '${object.metadata['rotation_degrees'] ?? object.metadata['rotationDegrees'] ?? ''}');
      final rotationRadians = rawRad ??
          (rawDeg != null ? rawDeg * math.pi / 180.0 : 0.0);
      if (width > 0.05 && depth > 0.05) {
        svg = FamilyPlanSymbolGenerator.svgForDimensions(
          width: width,
          depth: depth,
          name: name,
          category: _familyCategoryForKind(object.kindKey),
          rotationRadians: rotationRadians,
          detailLevel: isCoarseLod
              ? FamilyPlanDetailLevel.coarse
              : FamilyPlanDetailLevel.fine,
        );
      }
    }

    final symbols = svg is String && svg.isNotEmpty
        ? (familyPlanSymbolCache[object] ??= FamilyPlanSymbolPath.parse(svg))
        : const <FamilyPlanSymbolPath>[];
    if (symbols.isNotEmpty) {
      final symbolList = isCoarseLod && symbols.length > 1
          ? symbols.take(1)
          : symbols;
      for (final symbol in symbolList) {
        final path = Path();
        final symbolPts = <Offset>[];
        for (final command in symbol.commands) {
          if (command.isClose) {
            path.close();
            continue;
          }
          final point = projection
              .project(
                RenderScenePoint(
                  x: center.x + command.x + delta.x,
                  y: center.y + command.y + delta.y,
                  z: object.bounds.min.z,
                ),
              )
              .screen;
          symbolPts.add(point);
          if (command.kind == 'M') {
            path.moveTo(point.dx, point.dy);
          } else {
            path.lineTo(point.dx, point.dy);
          }
        }
        if (symbol.isClosed) {
          if (shadowsEnabled && displayStyle != RenderSceneDisplayStyle.wireframe) {
            final azRad = settings.sunAzimuthDegrees * math.pi / 180.0;
            final altRad = settings.sunAltitudeDegrees * math.pi / 180.0;
            final cotAlt =
                (math.cos(altRad) / math.max(math.sin(altRad), 0.25))
                    .clamp(0.35, 1.65);
            final fDist = projection.planCamera.zoom * 0.28 * cotAlt;
            final fDelta = Offset(math.cos(azRad) * fDist, math.sin(azRad) * fDist);
            final fAlpha =
                (settings.shadowIntensity * 85).round().clamp(22, 68);
            final shadowPath = Path();
            if (symbolPts.length >= 3) {
              appendExtrudedPlanShadow(shadowPath, symbolPts, fDelta);
            } else {
              shadowPath.addPath(path, fDelta);
            }
            drawUniformPlanShadow(canvas, shadowPath, fAlpha);
          }
          final customStyle = effectiveStyleRegistry?.getEffectiveStyle(
            elementId: id,
            kindKey: object.kindKey,
          );
          if (customStyle != null && customStyle.hasPattern) {
            final anchor = projection.project(
              RenderScenePoint(
                x: center.x + delta.x,
                y: center.y + delta.y,
                z: object.bounds.min.z,
              ),
            ).screen;
            const ArchitecturalPatternRasterizer().drawStyledSurface(
              canvas: canvas,
              path: path,
              style: customStyle,
              defaultFillColor: color.withValues(alpha: 0.12),
              zoomFactor: (projection.planCamera.zoom / 40.0).clamp(0.3, 4.0),
              anchor: anchor,
            );
          } else {
            final fillColor = customStyle?.fillColor?.withValues(
                  alpha: math.min(1.0, (customStyle.opacity * 0.5) + 0.15),
                ) ??
                color.withValues(alpha: 0.12);
            canvas.drawPath(
              path,
              Paint()
                ..style = PaintingStyle.fill
                ..color = fillColor,
            );
          }
        }
        canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth =
                id != null && selectedElementIds.contains(id) ? 2.2 : 1.25
            ..strokeJoin = StrokeJoin.round
            ..color = color,
        );
      }
      return;
    }

    final corners = <RenderScenePoint>[
      RenderScenePoint(
        x: object.bounds.min.x + delta.x,
        y: object.bounds.min.y + delta.y,
        z: object.bounds.min.z,
      ),
      RenderScenePoint(
        x: object.bounds.max.x + delta.x,
        y: object.bounds.min.y + delta.y,
        z: object.bounds.min.z,
      ),
      RenderScenePoint(
        x: object.bounds.max.x + delta.x,
        y: object.bounds.max.y + delta.y,
        z: object.bounds.min.z,
      ),
      RenderScenePoint(
        x: object.bounds.min.x + delta.x,
        y: object.bounds.max.y + delta.y,
        z: object.bounds.min.z,
      ),
    ].map((point) => projection.project(point).screen).toList(growable: false);
    if (corners.length < 4) return;
    final path = Path()..moveTo(corners.first.dx, corners.first.dy);
    for (final point in corners.skip(1)) {
      path.lineTo(point.dx, point.dy);
    }
    path.close();
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.25
        ..color = color,
    );
  }

}
