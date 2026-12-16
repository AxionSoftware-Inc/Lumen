import 'dart:math' as math;
import 'dart:typed_data';

import 'glb_packer.dart';
import 'model_import_types.dart';

class IfcImporter {
  static const Set<String> _productTypes = {
    'IFCWALL',
    'IFCWALLSTANDARDCASE',
    'IFCWALLELEMENTEDCASE',
    'IFCSLAB',
    'IFCSLABELEMENTEDCASE',
    'IFCROOF',
    'IFCCOLUMN',
    'IFCBEAM',
    'IFCDOOR',
    'IFCWINDOW',
    'IFCSTAIR',
    'IFCSTAIRFLIGHT',
    'IFCRAMP',
    'IFCRAILING',
    'IFCFURNISHINGELEMENT',
    'IFCFURNITURE',
    'IFCBUILDINGELEMENTPROXY',
    'IFCMEMBER',
    'IFCPLATE',
    'IFCCOVERING',
    'IFCCURTAINWALL',
    'IFCFOOTING',
    'IFCPILE',
  };

  static Uint8List convertToGlb(String text) {
    final entities = _parseStepEntities(text);
    if (entities.isEmpty) {
      throw const FormatException('IFC faylida STEP ma’lumotlari topilmadi.');
    }

    final unitScale = _detectLengthUnitScale(entities);
    final placementCache = <int, Float64List>{};
    final prims = <String, MeshPrimitiveBuilder>{};
    final mats = <String, ImportedMaterial>{};

    MeshPrimitiveBuilder primForType(String ifcType) {
      final key = _materialKey(ifcType);
      mats.putIfAbsent(key, () => _materialForType(key));
      return prims.putIfAbsent(key, () => MeshPrimitiveBuilder(key));
    }

    Float64List resolvePlacement(int? placementId, [Set<int>? visiting]) {
      if (placementId == null) return _identity();
      final cached = placementCache[placementId];
      if (cached != null) return cached;
      final guard = visiting ?? <int>{};
      if (!guard.add(placementId)) return _identity();
      final ent = entities[placementId];
      if (ent == null || ent.type != 'IFCLOCALPLACEMENT' || ent.args.length < 2) {
        return _identity();
      }
      final parentRef = _asRef(ent.args[0]);
      final relRef = _asRef(ent.args[1]);
      final parentMat = resolvePlacement(parentRef, guard);
      final localMat = _resolveAxisPlacement3D(entities, relRef);
      final world = _mul(parentMat, localMat);
      placementCache[placementId] = world;
      return world;
    }

    void emitTriangle(
      MeshPrimitiveBuilder prim,
      Float64List m,
      (double, double, double) a,
      (double, double, double) b,
      (double, double, double) c,
    ) {
      final pa = _xform(m, a.$1, a.$2, a.$3, unitScale);
      final pb = _xform(m, b.$1, b.$2, b.$3, unitScale);
      final pc = _xform(m, c.$1, c.$2, c.$3, unitScale);
      // Convert IFC Z-up (x, y, z) -> glTF Y-up (x, z, -y)
      prim.addTriangle(
        pa.$1, pa.$3, -pa.$2,
        pb.$1, pb.$3, -pb.$2,
        pc.$1, pc.$3, -pc.$2,
      );
    }

    void emitRepItem(
      int? itemId,
      Float64List worldMat,
      MeshPrimitiveBuilder prim,
      int depth,
    ) {
      if (itemId == null || depth > 12) return;
      final item = entities[itemId];
      if (item == null) return;

      switch (item.type) {
        case 'IFCTRIANGULATEDFACESET':
          if (item.args.length >= 4) {
            final pts = _readCartesianPointList3D(entities, _asRef(item.args[0]));
            final tris = _readIntTriples(item.args[3]);
            for (final t in tris) {
              if (t.$1 < 1 || t.$2 < 1 || t.$3 < 1) continue;
              if (t.$1 > pts.length || t.$2 > pts.length || t.$3 > pts.length) continue;
              emitTriangle(prim, worldMat, pts[t.$1 - 1], pts[t.$2 - 1], pts[t.$3 - 1]);
            }
          }
        case 'IFCPOLYGONALFACESET':
          if (item.args.length >= 3) {
            final pts = _readCartesianPointList3D(entities, _asRef(item.args[0]));
            final faces = _asList(item.args[2]);
            for (final faceRef in faces) {
              final fEnt = entities[_asRef(faceRef) ?? -1];
              if (fEnt == null || fEnt.args.isEmpty) continue;
              final indices = _readIntList(fEnt.args[0]);
              for (var i = 1; i < indices.length - 1; i++) {
                final a = indices[0], b = indices[i], c = indices[i + 1];
                if (a < 1 || b < 1 || c < 1 || a > pts.length || b > pts.length || c > pts.length) {
                  continue;
                }
                emitTriangle(prim, worldMat, pts[a - 1], pts[b - 1], pts[c - 1]);
              }
            }
          }
        case 'IFCFACETEDBREP':
          if (item.args.isNotEmpty) {
            _emitShell(entities, _asRef(item.args[0]), worldMat, prim, emitTriangle);
          }
        case 'IFCFACETEDBREPWITHVOIDS':
          if (item.args.isNotEmpty) {
            _emitShell(entities, _asRef(item.args[0]), worldMat, prim, emitTriangle);
          }
        case 'IFCEXTRUDEDAREASOLID':
          if (item.args.length >= 4) {
            final prof = _readProfile2D(entities, _asRef(item.args[0]));
            if (prof != null && prof.length >= 3) {
              final solidMat = _resolveAxisPlacement3D(entities, _asRef(item.args[1]));
              final dir = _readDirection(entities, _asRef(item.args[2])) ?? (0.0, 0.0, 1.0);
              final extDepth = _asDouble(item.args[3]) ?? 0.0;
              if (extDepth > 1e-6) {
                final m = _mul(worldMat, solidMat);
                _emitExtrusion(prim, m, prof, dir, extDepth, emitTriangle);
              }
            }
          }
        case 'IFCBOOLEANCLIPPINGRESULT':
        case 'IFCBOOLEANRESULT':
          if (item.args.length >= 2) {
            emitRepItem(_asRef(item.args[1]), worldMat, prim, depth + 1);
          }
        case 'IFCMAPPEDITEM':
          if (item.args.length >= 2) {
            final mapEnt = entities[_asRef(item.args[0]) ?? -1];
            final opMat = _resolveCartesianTransformOp(entities, _asRef(item.args[1]));
            if (mapEnt != null && mapEnt.type == 'IFCREPRESENTATIONMAP' && mapEnt.args.length >= 2) {
              final originMat = _resolveAxisPlacement3D(entities, _asRef(mapEnt.args[0]));
              final repEnt = entities[_asRef(mapEnt.args[1]) ?? -1];
              final mappedWorld = _mul(_mul(worldMat, opMat), originMat);
              if (repEnt != null && repEnt.args.length >= 4) {
                for (final rItem in _asList(repEnt.args[3])) {
                  emitRepItem(_asRef(rItem), mappedWorld, prim, depth + 1);
                }
              }
            }
          }
        case 'IFCSHAPEMODEL':
        case 'IFCSHAPEREPRESENTATION':
          if (item.args.length >= 4) {
            for (final rItem in _asList(item.args[3])) {
              emitRepItem(_asRef(rItem), worldMat, prim, depth + 1);
            }
          }
      }
    }

    for (final ent in entities.values) {
      if (!_productTypes.contains(ent.type) || ent.args.length < 7) continue;
      final placementId = _asRef(ent.args[5]);
      final repShapeId = _asRef(ent.args[6]);
      if (repShapeId == null) continue;
      final repShape = entities[repShapeId];
      if (repShape == null || repShape.args.length < 3) continue;

      final worldMat = resolvePlacement(placementId);
      final prim = primForType(ent.type);

      final reps = _asList(repShape.args[2]);
      for (final repRef in reps) {
        final rep = entities[_asRef(repRef) ?? -1];
        if (rep == null || rep.args.length < 4) continue;
        final repIdLabel = rep.args[1]?.toString().replaceAll("'", '').toLowerCase() ?? '';
        // Skip 2D footprint annotations when 3D Body/Tessellation exists.
        if (repIdLabel == 'axis' || repIdLabel == 'footprint') continue;
        for (final itemRef in _asList(rep.args[3])) {
          emitRepItem(_asRef(itemRef), worldMat, prim, 0);
        }
      }
    }

    final validPrims = prims.values.where((p) => p.vertexCount >= 3).toList();
    if (validPrims.isEmpty) {
      throw const FormatException('IFC faylida 3D geometriya topilmadi.');
    }
    return GlbPacker.buildMultiPrimitiveGlb(validPrims, mats);
  }

  static void _emitShell(
    Map<int, _StepEntity> entities,
    int? shellId,
    Float64List worldMat,
    MeshPrimitiveBuilder prim,
    void Function(MeshPrimitiveBuilder, Float64List, (double, double, double), (double, double, double), (double, double, double)) emitTriangle,
  ) {
    final shell = entities[shellId ?? -1];
    if (shell == null || shell.args.isEmpty) return;
    for (final faceRef in _asList(shell.args[0])) {
      final face = entities[_asRef(faceRef) ?? -1];
      if (face == null || face.args.isEmpty) continue;
      for (final boundRef in _asList(face.args[0])) {
        final bound = entities[_asRef(boundRef) ?? -1];
        if (bound == null || bound.args.isEmpty) continue;
        final isOuter = bound.type == 'IFCFACEOUTERBOUND';
        if (!isOuter && bound.type != 'IFCFACEBOUND') continue;
        final loop = entities[_asRef(bound.args[0]) ?? -1];
        if (loop == null || loop.args.isEmpty) continue;
        final pts = <(double, double, double)>[];
        for (final ptRef in _asList(loop.args[0])) {
          final p = _readPoint(entities, _asRef(ptRef));
          if (p != null) pts.add((p.$1, p.$2, p.$3));
        }
        if (pts.length < 3) continue;
        for (var i = 1; i < pts.length - 1; i++) {
          emitTriangle(prim, worldMat, pts[0], pts[i], pts[i + 1]);
        }
      }
    }
  }

  static void _emitExtrusion(
    MeshPrimitiveBuilder prim,
    Float64List m,
    List<(double, double)> poly,
    (double, double, double) dir,
    double depth,
    void Function(MeshPrimitiveBuilder, Float64List, (double, double, double), (double, double, double), (double, double, double)) emitTriangle,
  ) {
    final dLen = math.sqrt(dir.$1 * dir.$1 + dir.$2 * dir.$2 + dir.$3 * dir.$3);
    final dx = (dLen > 1e-8 ? dir.$1 / dLen : 0.0) * depth;
    final dy = (dLen > 1e-8 ? dir.$2 / dLen : 0.0) * depth;
    final dz = (dLen > 1e-8 ? dir.$3 / dLen : 1.0) * depth;

    final n = poly.length;
    final bot = List<(double, double, double)>.generate(n, (i) => (poly[i].$1, poly[i].$2, 0.0));
    final top = List<(double, double, double)>.generate(n, (i) => (poly[i].$1 + dx, poly[i].$2 + dy, dz));

    // Ear-clipping triangulation for arbitrary simple 2D polygons (convex or concave I/L shapes).
    final capTris = _triangulate2D(poly);
    for (final t in capTris) {
      emitTriangle(prim, m, bot[t.$1], bot[t.$3], bot[t.$2]);
      emitTriangle(prim, m, top[t.$1], top[t.$2], top[t.$3]);
    }
    // Side walls
    for (var i = 0; i < n; i++) {
      final next = (i + 1) % n;
      emitTriangle(prim, m, bot[i], bot[next], top[next]);
      emitTriangle(prim, m, bot[i], top[next], top[i]);
    }
  }

  static List<(int, int, int)> _triangulate2D(List<(double, double)> poly) {
    final n = poly.length;
    if (n < 3) return const [];
    if (n == 3) return const [(0, 1, 2)];

    var area = 0.0;
    for (var i = 0; i < n; i++) {
      final j = (i + 1) % n;
      area += poly[i].$1 * poly[j].$2 - poly[j].$1 * poly[i].$2;
    }
    final ccw = area >= 0;
    final indices = List<int>.generate(n, (i) => i);
    final work = ccw ? indices : indices.reversed.toList();

    bool pointInTri(
      (double, double) p,
      (double, double) a,
      (double, double) b,
      (double, double) c,
    ) {
      double cross((double, double) u, (double, double) v, (double, double) w) =>
          (v.$1 - u.$1) * (w.$2 - u.$2) - (v.$2 - u.$2) * (w.$1 - u.$1);
      return cross(a, b, p) >= -1e-9 &&
          cross(b, c, p) >= -1e-9 &&
          cross(c, a, p) >= -1e-9;
    }

    final tris = <(int, int, int)>[];
    var guard = work.length * 4;
    while (work.length > 3 && guard-- > 0) {
      var clipped = false;
      for (var i = 0; i < work.length; i++) {
        final prev = work[(i - 1 + work.length) % work.length];
        final curr = work[i];
        final next = work[(i + 1) % work.length];
        final a = poly[prev], b = poly[curr], c = poly[next];
        final cross = (b.$1 - a.$1) * (c.$2 - a.$2) - (b.$2 - a.$2) * (c.$1 - a.$1);
        if (cross <= 1e-9) continue;

        var containsOther = false;
        for (final other in work) {
          if (other == prev || other == curr || other == next) continue;
          if (pointInTri(poly[other], a, b, c)) {
            containsOther = true;
            break;
          }
        }
        if (containsOther) continue;

        tris.add((prev, curr, next));
        work.removeAt(i);
        clipped = true;
        break;
      }
      if (!clipped) break;
    }
    if (work.length == 3) {
      tris.add((work[0], work[1], work[2]));
    }
    if (tris.isEmpty) {
      return <(int, int, int)>[for (var i = 1; i < n - 1; i++) (0, i, i + 1)];
    }
    return tris;
  }

  static List<(double, double)>? _readProfile2D(Map<int, _StepEntity> entities, int? profId) {
    final ent = entities[profId ?? -1];
    if (ent == null) return null;
    if ((ent.type == 'IFCRECTANGLEPROFILEDEF' ||
            ent.type == 'IFCRECTANGLEHOLLOWPROFILEDEF') &&
        ent.args.length >= 5) {
      final mat2d = _resolveAxisPlacement2D(entities, _asRef(ent.args[2]));
      final hx = (_asDouble(ent.args[3]) ?? 0.0) * 0.5;
      final hy = (_asDouble(ent.args[4]) ?? 0.0) * 0.5;
      if (hx <= 0 || hy <= 0) return null;
      return [
        _xform2d(mat2d, -hx, -hy),
        _xform2d(mat2d, hx, -hy),
        _xform2d(mat2d, hx, hy),
        _xform2d(mat2d, -hx, hy),
      ];
    }
    if ((ent.type == 'IFCCIRCLEPROFILEDEF' ||
            ent.type == 'IFCCIRCLEHOLLOWPROFILEDEF') &&
        ent.args.length >= 4) {
      final mat2d = _resolveAxisPlacement2D(entities, _asRef(ent.args[2]));
      final r = _asDouble(ent.args[3]) ?? 0.0;
      if (r <= 0) return null;
      const segs = 16;
      return List<(double, double)>.generate(segs, (i) {
        final a = (i / segs) * math.pi * 2.0;
        return _xform2d(mat2d, r * math.cos(a), r * math.sin(a));
      });
    }
    if (ent.type == 'IFCISHAPEPROFILEDEF' && ent.args.length >= 7) {
      final mat2d = _resolveAxisPlacement2D(entities, _asRef(ent.args[2]));
      final w = _asDouble(ent.args[3]) ?? 0.0;
      final h = _asDouble(ent.args[4]) ?? 0.0;
      final tw = (_asDouble(ent.args[5]) ?? w * 0.1).clamp(1e-4, w * 0.9);
      final tf = (_asDouble(ent.args[6]) ?? h * 0.1).clamp(1e-4, h * 0.45);
      if (w <= 0 || h <= 0) return null;
      final hw = w * 0.5, hh = h * 0.5, htw = tw * 0.5;
      final pts = <(double, double)>[
        (-hw, -hh),
        (hw, -hh),
        (hw, -hh + tf),
        (htw, -hh + tf),
        (htw, hh - tf),
        (hw, hh - tf),
        (hw, hh),
        (-hw, hh),
        (-hw, hh - tf),
        (-htw, hh - tf),
        (-htw, -hh + tf),
        (-hw, -hh + tf),
      ];
      return pts.map((p) => _xform2d(mat2d, p.$1, p.$2)).toList();
    }
    if ((ent.type == 'IFCARBITRARYCLOSEDPROFILEDEF' ||
            ent.type == 'IFCARBITRARYPROFILEDEFWITHVOIDS') &&
        ent.args.length >= 3) {
      final curve = entities[_asRef(ent.args[2]) ?? -1];
      if (curve == null) return null;
      final pts = <(double, double)>[];
      if (curve.type == 'IFCPOLYLINE' && curve.args.isNotEmpty) {
        for (final pRef in _asList(curve.args[0])) {
          final p = _readPoint(entities, _asRef(pRef));
          if (p != null) pts.add((p.$1, p.$2));
        }
      } else if (curve.type == 'IFCINDEXEDPOLYCURVE' && curve.args.isNotEmpty) {
        final listEnt = entities[_asRef(curve.args[0]) ?? -1];
        if (listEnt != null && listEnt.args.isNotEmpty) {
          for (final item in _asList(listEnt.args[0])) {
            final coords = _asList(item);
            if (coords.length >= 2) {
              pts.add((
                _asDouble(coords[0]) ?? 0.0,
                _asDouble(coords[1]) ?? 0.0,
              ));
            }
          }
        }
      }
      if (pts.length > 2 &&
          (pts.first.$1 - pts.last.$1).abs() < 1e-6 &&
          (pts.first.$2 - pts.last.$2).abs() < 1e-6) {
        pts.removeLast();
      }
      return pts.length >= 3 ? pts : null;
    }
    return null;
  }

  static double _detectLengthUnitScale(Map<int, _StepEntity> entities) {
    for (final ent in entities.values) {
      if (ent.type == 'IFCSIUNIT' && ent.args.length >= 4) {
        final unitType = ent.args[1]?.toString() ?? '';
        if (unitType.contains('LENGTHUNIT')) {
          final prefix = ent.args[2]?.toString() ?? '';
          if (prefix.contains('MILLI')) return 0.001;
          if (prefix.contains('CENTI')) return 0.01;
          return 1.0;
        }
      }
    }
    return 1.0;
  }

  static Float64List _resolveAxisPlacement3D(Map<int, _StepEntity> entities, int? id) {
    final ent = entities[id ?? -1];
    if (ent == null || ent.type != 'IFCAXIS2PLACEMENT3D' || ent.args.isEmpty) {
      return _identity();
    }
    final loc = _readPoint(entities, _asRef(ent.args[0])) ?? (0.0, 0.0, 0.0);
    final axis = ent.args.length > 1
        ? (_readDirection(entities, _asRef(ent.args[1])) ?? (0.0, 0.0, 1.0))
        : (0.0, 0.0, 1.0);
    final refDir = ent.args.length > 2
        ? (_readDirection(entities, _asRef(ent.args[2])) ?? (1.0, 0.0, 0.0))
        : (1.0, 0.0, 0.0);

    final z = _norm(axis.$1, axis.$2, axis.$3);
    final xRaw = _sub(refDir, _scale(z, _dot(refDir, z)));
    final x = _norm(xRaw.$1, xRaw.$2, xRaw.$3, fallback: (1.0, 0.0, 0.0));
    final y = _cross(z, x);

    return Float64List.fromList([
      x.$1, x.$2, x.$3, 0,
      y.$1, y.$2, y.$3, 0,
      z.$1, z.$2, z.$3, 0,
      loc.$1, loc.$2, loc.$3, 1,
    ]);
  }

  static (double, double, double, double, double, double) _resolveAxisPlacement2D(
    Map<int, _StepEntity> entities,
    int? id,
  ) {
    final ent = entities[id ?? -1];
    if (ent == null || ent.type != 'IFCAXIS2PLACEMENT2D' || ent.args.isEmpty) {
      return (0.0, 0.0, 1.0, 0.0, 0.0, 1.0);
    }
    final loc = _readPoint(entities, _asRef(ent.args[0])) ?? (0.0, 0.0, 0.0);
    final ref = ent.args.length > 1
        ? (_readDirection(entities, _asRef(ent.args[1])) ?? (1.0, 0.0, 0.0))
        : (1.0, 0.0, 0.0);
    final len = math.sqrt(ref.$1 * ref.$1 + ref.$2 * ref.$2);
    final ux = len > 1e-8 ? ref.$1 / len : 1.0;
    final uy = len > 1e-8 ? ref.$2 / len : 0.0;
    return (loc.$1, loc.$2, ux, uy, -uy, ux);
  }

  static (double, double) _xform2d(
    (double, double, double, double, double, double) m,
    double x,
    double y,
  ) =>
      (m.$1 + m.$3 * x + m.$5 * y, m.$2 + m.$4 * x + m.$6 * y);

  static Float64List _resolveCartesianTransformOp(Map<int, _StepEntity> entities, int? id) {
    final ent = entities[id ?? -1];
    if (ent == null || !ent.type.startsWith('IFCCARTESIANTRANSFORMATIONOPERATOR')) {
      return _identity();
    }
    final xDir = _norm3(ent.args.isNotEmpty ? _readDirection(entities, _asRef(ent.args[0])) : null, (1, 0, 0));
    final yRaw = ent.args.length > 1 ? _readDirection(entities, _asRef(ent.args[1])) : null;
    final yDir = _norm3(yRaw, (0, 1, 0));
    final loc = (ent.args.length > 2 ? _readPoint(entities, _asRef(ent.args[2])) : null) ?? (0.0, 0.0, 0.0);
    final scale = (ent.args.length > 3 ? _asDouble(ent.args[3]) : null) ?? 1.0;
    final zDir = _cross(xDir, yDir);
    return Float64List.fromList([
      xDir.$1 * scale, xDir.$2 * scale, xDir.$3 * scale, 0,
      yDir.$1 * scale, yDir.$2 * scale, yDir.$3 * scale, 0,
      zDir.$1 * scale, zDir.$2 * scale, zDir.$3 * scale, 0,
      loc.$1, loc.$2, loc.$3, 1,
    ]);
  }

  static List<(double, double, double)> _readCartesianPointList3D(
    Map<int, _StepEntity> entities,
    int? id,
  ) {
    final ent = entities[id ?? -1];
    if (ent == null || ent.args.isEmpty) return const [];
    final out = <(double, double, double)>[];
    for (final item in _asList(ent.args[0])) {
      final coords = _asList(item);
      if (coords.length >= 3) {
        out.add((
          _asDouble(coords[0]) ?? 0.0,
          _asDouble(coords[1]) ?? 0.0,
          _asDouble(coords[2]) ?? 0.0,
        ));
      }
    }
    return out;
  }

  static List<(int, int, int)> _readIntTriples(Object? arg) {
    final out = <(int, int, int)>[];
    for (final item in _asList(arg)) {
      final t = _asList(item);
      if (t.length >= 3) {
        final a = _asInt(t[0]), b = _asInt(t[1]), c = _asInt(t[2]);
        if (a != null && b != null && c != null) out.add((a, b, c));
      }
    }
    return out;
  }

  static List<int> _readIntList(Object? arg) {
    final out = <int>[];
    for (final item in _asList(arg)) {
      final v = _asInt(item);
      if (v != null) out.add(v);
    }
    return out;
  }

  static (double, double, double)? _readPoint(Map<int, _StepEntity> entities, int? id) {
    final ent = entities[id ?? -1];
    if (ent == null || ent.args.isEmpty) return null;
    final c = _asList(ent.args[0]);
    if (c.length < 2) return null;
    return (
      _asDouble(c[0]) ?? 0.0,
      _asDouble(c[1]) ?? 0.0,
      c.length >= 3 ? (_asDouble(c[2]) ?? 0.0) : 0.0,
    );
  }

  static (double, double, double)? _readDirection(Map<int, _StepEntity> entities, int? id) =>
      _readPoint(entities, id);

  static Map<int, _StepEntity> _parseStepEntities(String text) {
    final dataIdx = text.indexOf('DATA;');
    if (dataIdx < 0) return const {};
    final body = text.substring(dataIdx + 5);
    final entities = <int, _StepEntity>{};

    final len = body.length;
    var i = 0;
    while (i < len) {
      if (body.codeUnitAt(i) != 35 /* '#' */) {
        i++;
        continue;
      }
      final start = i++;
      while (i < len && _isDigit(body.codeUnitAt(i))) {
        i++;
      }
      if (i == start + 1) continue;
      final id = int.tryParse(body.substring(start + 1, i));
      while (i < len && body.codeUnitAt(i) <= 32) {
        i++;
      }
      if (id == null || i >= len || body.codeUnitAt(i) != 61 /* '=' */) {
        continue;
      }
      i++;
      while (i < len && body.codeUnitAt(i) <= 32) {
        i++;
      }
      final typeStart = i;
      while (i < len && _isIdent(body.codeUnitAt(i))) {
        i++;
      }
      final type = body.substring(typeStart, i).toUpperCase();
      while (i < len && body.codeUnitAt(i) <= 32) {
        i++;
      }
      if (i >= len || body.codeUnitAt(i) != 40 /* '(' */) continue;

      final (args, nextIdx) = _parseArgList(body, i);
      i = nextIdx;
      entities[id] = _StepEntity(type, args);
    }
    return entities;
  }

  static (List<Object?>, int) _parseArgList(String s, int openParen) {
    final items = <Object?>[];
    var i = openParen + 1;
    final len = s.length;
    while (i < len) {
      while (i < len && (s.codeUnitAt(i) <= 32 || s.codeUnitAt(i) == 44)) {
        i++;
      }
      if (i >= len) break;
      final ch = s.codeUnitAt(i);
      if (ch == 41 /* ')' */) {
        return (items, i + 1);
      }
      if (ch == 40 /* '(' */) {
        final (nested, next) = _parseArgList(s, i);
        items.add(nested);
        i = next;
      } else if (ch == 39 /* '\'' */) {
        final buf = StringBuffer("'");
        i++;
        while (i < len) {
          final c = s.codeUnitAt(i);
          buf.writeCharCode(c);
          i++;
          if (c == 39) {
            if (i < len && s.codeUnitAt(i) == 39) {
              buf.writeCharCode(39);
              i++;
            } else {
              break;
            }
          }
        }
        items.add(buf.toString());
      } else {
        final tokenStart = i;
        while (i < len) {
          final c = s.codeUnitAt(i);
          if (c == 44 || c == 41 || c == 40 || c <= 32) break;
          i++;
        }
        items.add(s.substring(tokenStart, i));
      }
    }
    return (items, i);
  }

  static bool _isDigit(int c) => c >= 48 && c <= 57;
  static bool _isIdent(int c) =>
      (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || (c >= 48 && c <= 57) || c == 95;

  static int? _asRef(Object? v) {
    if (v is String && v.startsWith('#')) {
      return int.tryParse(v.substring(1));
    }
    return null;
  }

  static int? _asInt(Object? v) {
    if (v is int) return v;
    if (v is String) return int.tryParse(v);
    return null;
  }

  static double? _asDouble(Object? v) {
    if (v is num) return v.toDouble();
    if (v is String) return double.tryParse(v);
    return null;
  }

  static List<Object?> _asList(Object? v) => v is List<Object?> ? v : const [];

  static (double, double, double) _xform(
    Float64List m,
    double x,
    double y,
    double z,
    double scale,
  ) =>
      (
        (m[0] * x + m[4] * y + m[8] * z + m[12]) * scale,
        (m[1] * x + m[5] * y + m[9] * z + m[13]) * scale,
        (m[2] * x + m[6] * y + m[10] * z + m[14]) * scale,
      );

  static (double, double, double) _norm(
    double x,
    double y,
    double z, {
    (double, double, double) fallback = (0.0, 0.0, 1.0),
  }) {
    final len = math.sqrt(x * x + y * y + z * z);
    if (!len.isFinite || len < 1e-8) return fallback;
    return (x / len, y / len, z / len);
  }

  static (double, double, double) _norm3(
    (double, double, double)? v,
    (double, double, double) fallback,
  ) =>
      v == null ? fallback : _norm(v.$1, v.$2, v.$3, fallback: fallback);

  static double _dot((double, double, double) a, (double, double, double) b) =>
      a.$1 * b.$1 + a.$2 * b.$2 + a.$3 * b.$3;

  static (double, double, double) _scale((double, double, double) a, double s) =>
      (a.$1 * s, a.$2 * s, a.$3 * s);

  static (double, double, double) _sub((double, double, double) a, (double, double, double) b) =>
      (a.$1 - b.$1, a.$2 - b.$2, a.$3 - b.$3);

  static (double, double, double) _cross((double, double, double) a, (double, double, double) b) =>
      (
        a.$2 * b.$3 - a.$3 * b.$2,
        a.$3 * b.$1 - a.$1 * b.$3,
        a.$1 * b.$2 - a.$2 * b.$1,
      );

  static Float64List _identity() => Float64List.fromList([
        1, 0, 0, 0,
        0, 1, 0, 0,
        0, 0, 1, 0,
        0, 0, 0, 1,
      ]);

  static Float64List _mul(Float64List a, Float64List b) {
    final out = Float64List(16);
    for (var c = 0; c < 4; c++) {
      for (var r = 0; r < 4; r++) {
        out[c * 4 + r] = a[r] * b[c * 4] +
            a[4 + r] * b[c * 4 + 1] +
            a[8 + r] * b[c * 4 + 2] +
            a[12 + r] * b[c * 4 + 3];
      }
    }
    return out;
  }

  static String _materialKey(String ifcType) => switch (ifcType) {
        'IFCWALL' || 'IFCWALLSTANDARDCASE' || 'IFCWALLELEMENTEDCASE' => 'IFC_Wall',
        'IFCSLAB' || 'IFCSLABELEMENTEDCASE' || 'IFCFOOTING' => 'IFC_Slab',
        'IFCROOF' => 'IFC_Roof',
        'IFCWINDOW' || 'IFCCURTAINWALL' => 'IFC_Glass',
        'IFCDOOR' => 'IFC_Door',
        'IFCCOLUMN' || 'IFCBEAM' || 'IFCMEMBER' || 'IFCPLATE' => 'IFC_Structure',
        'IFCFURNISHINGELEMENT' || 'IFCFURNITURE' => 'IFC_Furniture',
        _ => 'IFC_Element',
      };

  static ImportedMaterial _materialForType(String key) => switch (key) {
        'IFC_Wall' => ImportedMaterial(key, r: 0.89, g: 0.87, b: 0.83, roughness: 0.82),
        'IFC_Slab' => ImportedMaterial(key, r: 0.72, g: 0.72, b: 0.70, roughness: 0.78),
        'IFC_Roof' => ImportedMaterial(key, r: 0.28, g: 0.30, b: 0.34, roughness: 0.68),
        'IFC_Glass' => ImportedMaterial(key, r: 0.68, g: 0.84, b: 0.92, alpha: 0.45, roughness: 0.08),
        'IFC_Door' => ImportedMaterial(key, r: 0.54, g: 0.36, b: 0.22, roughness: 0.55),
        'IFC_Structure' => ImportedMaterial(key, r: 0.60, g: 0.62, b: 0.65, roughness: 0.65),
        'IFC_Furniture' => ImportedMaterial(key, r: 0.76, g: 0.68, b: 0.56, roughness: 0.64),
        _ => ImportedMaterial(key, r: 0.76, g: 0.76, b: 0.74, roughness: 0.76),
      };
}

class _StepEntity {
  _StepEntity(this.type, this.args);
  final String type;
  final List<Object?> args;
}
