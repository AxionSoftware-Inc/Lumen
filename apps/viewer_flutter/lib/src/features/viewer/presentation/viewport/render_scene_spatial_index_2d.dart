import 'dart:math' as math;

import '../../../../core/application/render_scene/render_scene_models.dart';

/// 2D Spatial index (QuadTree) for fast frustum culling and hit-testing in 2D
/// plan and top-down architectural BIM views.
///
/// Immutable [RenderScene] instances cache their spatial index via [Expando],
/// avoiding redundant index reconstructions during pan, zoom, and redraw loops.
class BimSpatialIndex2D {
  BimSpatialIndex2D._({
    required _SpatialRect rootBounds,
    required _QuadTreeNode root,
    required int totalObjects,
  })  : _rootBounds = rootBounds,
        _root = root,
        _totalObjects = totalObjects;

  static final Expando<BimSpatialIndex2D> _cache =
      Expando<BimSpatialIndex2D>('BimSpatialIndex2D');

  final _SpatialRect _rootBounds;
  final _QuadTreeNode _root;
  final int _totalObjects;

  int get totalObjects => _totalObjects;

  /// Returns the cached 2D spatial index for [scene], or builds and caches a
  /// new one if not yet computed.
  factory BimSpatialIndex2D.forScene(RenderScene scene) {
    final cached = _cache[scene];
    if (cached != null) {
      return cached;
    }
    final created = BimSpatialIndex2D._build(scene);
    _cache[scene] = created;
    return created;
  }

  factory BimSpatialIndex2D._build(RenderScene scene) {
    final objects = scene.objects;
    if (objects.isEmpty) {
      const emptyBounds = _SpatialRect(
        minX: -100.0,
        minY: -100.0,
        maxX: 100.0,
        maxY: 100.0,
      );
      return BimSpatialIndex2D._(
        rootBounds: emptyBounds,
        root: _QuadTreeNode(bounds: emptyBounds, depth: 0),
        totalObjects: 0,
      );
    }

    // Determine root 2D bounds from scene bounds or object bounds
    double minX = math.min(scene.bounds.min.x, scene.bounds.max.x);
    double maxX = math.max(scene.bounds.min.x, scene.bounds.max.x);
    double minY = math.min(scene.bounds.min.y, scene.bounds.max.y);
    double maxY = math.max(scene.bounds.min.y, scene.bounds.max.y);

    if (!minX.isFinite || !maxX.isFinite || !minY.isFinite || !maxY.isFinite ||
        minX == maxX || minY == maxY) {
      minX = -100.0;
      maxX = 100.0;
      minY = -100.0;
      maxY = 100.0;
      for (final obj in objects) {
        final bMinX = math.min(obj.bounds.min.x, obj.bounds.max.x);
        final bMaxX = math.max(obj.bounds.min.x, obj.bounds.max.x);
        final bMinY = math.min(obj.bounds.min.y, obj.bounds.max.y);
        final bMaxY = math.max(obj.bounds.min.y, obj.bounds.max.y);
        if (bMinX.isFinite && bMaxX.isFinite && bMinY.isFinite && bMaxY.isFinite) {
          minX = math.min(minX, bMinX);
          maxX = math.max(maxX, bMaxX);
          minY = math.min(minY, bMinY);
          maxY = math.max(maxY, bMaxY);
        }
      }
    }

    // Pad slightly so objects exactly on boundaries don't fall outside
    final padX = math.max((maxX - minX) * 0.05, 1.0);
    final padY = math.max((maxY - minY) * 0.05, 1.0);
    final bounds = _SpatialRect(
      minX: minX - padX,
      minY: minY - padY,
      maxX: maxX + padX,
      maxY: maxY + padY,
    );

    final root = _QuadTreeNode(bounds: bounds, depth: 0);

    for (final obj in objects) {
      var oMinX = math.min(obj.bounds.min.x, obj.bounds.max.x);
      var oMaxX = math.max(obj.bounds.min.x, obj.bounds.max.x);
      var oMinY = math.min(obj.bounds.min.y, obj.bounds.max.y);
      var oMaxY = math.max(obj.bounds.min.y, obj.bounds.max.y);

      if (!oMinX.isFinite || !oMaxX.isFinite || !oMinY.isFinite || !oMaxY.isFinite) {
        continue;
      }
      // Ensure zero-area items have a minimal footprint
      if (oMaxX - oMinX < 0.05) {
        oMinX -= 0.025;
        oMaxX += 0.025;
      }
      if (oMaxY - oMinY < 0.05) {
        oMinY -= 0.025;
        oMaxY += 0.025;
      }

      root.insert(_SpatialEntry(
        object: obj,
        bounds: _SpatialRect(
          minX: oMinX,
          minY: oMinY,
          maxX: oMaxX,
          maxY: oMaxY,
        ),
      ));
    }

    return BimSpatialIndex2D._(
      rootBounds: bounds,
      root: root,
      totalObjects: objects.length,
    );
  }

  /// Queries all objects whose 2D AABB intersects the specified world coordinate
  /// box [minX, minY, maxX, maxY].
  ///
  /// If [visibleKinds] is provided, only objects matching one of the kinds are
  /// returned.
  List<RenderSceneObject> queryVisible({
    required double minX,
    required double minY,
    required double maxX,
    required double maxY,
    Set<String>? visibleKinds,
  }) {
    if (_totalObjects == 0) return const <RenderSceneObject>[];
    final effectiveKinds =
        (visibleKinds == null || visibleKinds.isEmpty) ? null : visibleKinds;

    // For very small scenes (e.g. <= 16 objects), spatial query overhead is
    // unnecessary: simply scan directly.
    if (_totalObjects <= 16) {
      final results = <RenderSceneObject>[];
      _root.collectAllFiltered(results, minX, minY, maxX, maxY, effectiveKinds);
      return results;
    }

    final queryRect = _SpatialRect(
      minX: minX,
      minY: minY,
      maxX: maxX,
      maxY: maxY,
    );

    final results = <RenderSceneObject>[];
    _root.query(queryRect, results, effectiveKinds);
    return results;
  }

  /// Queries objects near point ([x], [y]) within a given [radius] in world meters.
  List<RenderSceneObject> queryPoint({
    required double x,
    required double y,
    required double radius,
    Set<String>? visibleKinds,
  }) {
    return queryVisible(
      minX: x - radius,
      minY: y - radius,
      maxX: x + radius,
      maxY: y + radius,
      visibleKinds: visibleKinds,
    );
  }
}

class _SpatialRect {
  const _SpatialRect({
    required this.minX,
    required this.minY,
    required this.maxX,
    required this.maxY,
  });

  final double minX;
  final double minY;
  final double maxX;
  final double maxY;

  bool intersects(_SpatialRect other) {
    return !(other.maxX < minX ||
        other.minX > maxX ||
        other.maxY < minY ||
        other.minY > maxY);
  }

  bool contains(_SpatialRect other) {
    return other.minX >= minX &&
        other.maxX <= maxX &&
        other.minY >= minY &&
        other.maxY <= maxY;
  }
}

class _SpatialEntry {
  const _SpatialEntry({
    required this.object,
    required this.bounds,
  });

  final RenderSceneObject object;
  final _SpatialRect bounds;
}

class _QuadTreeNode {
  _QuadTreeNode({
    required this.bounds,
    required this.depth,
  });

  static const int _maxDepth = 6;
  static const int _maxItems = 12;

  final _SpatialRect bounds;
  final int depth;

  final List<_SpatialEntry> _items = <_SpatialEntry>[];
  List<_QuadTreeNode>? _children;

  double get _midX => (bounds.minX + bounds.maxX) * 0.5;
  double get _midY => (bounds.minY + bounds.maxY) * 0.5;

  void insert(_SpatialEntry entry) {
    if (_children != null) {
      final childIndex = _quadrantFor(entry.bounds);
      if (childIndex != -1) {
        _children![childIndex].insert(entry);
        return;
      }
      _items.add(entry);
      return;
    }

    _items.add(entry);

    if (_items.length > _maxItems && depth < _maxDepth) {
      _subdivide();
      final remaining = <_SpatialEntry>[];
      for (final item in _items) {
        final childIndex = _quadrantFor(item.bounds);
        if (childIndex != -1) {
          _children![childIndex].insert(item);
        } else {
          remaining.add(item);
        }
      }
      _items
        ..clear()
        ..addAll(remaining);
    }
  }

  int _quadrantFor(_SpatialRect rect) {
    final mx = _midX;
    final my = _midY;

    final inLeft = rect.maxX <= mx;
    final inRight = rect.minX >= mx;
    final inBottom = rect.maxY <= my;
    final inTop = rect.minY >= my;

    // 0: NW (left, top)
    if (inLeft && inTop) return 0;
    // 1: NE (right, top)
    if (inRight && inTop) return 1;
    // 2: SW (left, bottom)
    if (inLeft && inBottom) return 2;
    // 3: SE (right, bottom)
    if (inRight && inBottom) return 3;

    // Straddles quadrant boundary: stays in this node
    return -1;
  }

  void _subdivide() {
    final mx = _midX;
    final my = _midY;
    _children = [
      // 0: NW
      _QuadTreeNode(
        bounds: _SpatialRect(
          minX: bounds.minX,
          minY: my,
          maxX: mx,
          maxY: bounds.maxY,
        ),
        depth: depth + 1,
      ),
      // 1: NE
      _QuadTreeNode(
        bounds: _SpatialRect(
          minX: mx,
          minY: my,
          maxX: bounds.maxX,
          maxY: bounds.maxY,
        ),
        depth: depth + 1,
      ),
      // 2: SW
      _QuadTreeNode(
        bounds: _SpatialRect(
          minX: bounds.minX,
          minY: bounds.minY,
          maxX: mx,
          maxY: my,
        ),
        depth: depth + 1,
      ),
      // 3: SE
      _QuadTreeNode(
        bounds: _SpatialRect(
          minX: mx,
          minY: bounds.minY,
          maxX: bounds.maxX,
          maxY: my,
        ),
        depth: depth + 1,
      ),
    ];
  }

  void query(
    _SpatialRect queryRect,
    List<RenderSceneObject> results,
    Set<String>? visibleKinds,
  ) {
    if (!bounds.intersects(queryRect)) return;

    for (var i = 0; i < _items.length; i++) {
      final entry = _items[i];
      if (visibleKinds != null && !visibleKinds.contains(entry.object.kindKey)) {
        continue;
      }
      if (entry.bounds.intersects(queryRect)) {
        results.add(entry.object);
      }
    }

    final children = _children;
    if (children != null) {
      for (var i = 0; i < children.length; i++) {
        children[i].query(queryRect, results, visibleKinds);
      }
    }
  }

  void collectAllFiltered(
    List<RenderSceneObject> results,
    double qMinX,
    double qMinY,
    double qMaxX,
    double qMaxY,
    Set<String>? visibleKinds,
  ) {
    final qRect = _SpatialRect(
      minX: qMinX,
      minY: qMinY,
      maxX: qMaxX,
      maxY: qMaxY,
    );
    for (var i = 0; i < _items.length; i++) {
      final entry = _items[i];
      if (visibleKinds != null && !visibleKinds.contains(entry.object.kindKey)) {
        continue;
      }
      if (entry.bounds.intersects(qRect)) {
        results.add(entry.object);
      }
    }
    final children = _children;
    if (children != null) {
      for (var i = 0; i < children.length; i++) {
        children[i].collectAllFiltered(results, qMinX, qMinY, qMaxX, qMaxY, visibleKinds);
      }
    }
  }
}
