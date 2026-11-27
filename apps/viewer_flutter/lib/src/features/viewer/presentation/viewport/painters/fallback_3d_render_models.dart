import 'package:flutter/material.dart';

import '../../../../../core/application/render_scene/render_scene_models.dart';

class SubdividedTriangleGroup {
  const SubdividedTriangleGroup({
    required this.triangles,
    required this.materialId,
  });

  final List<List<RenderScenePoint>> triangles;
  final int? materialId;
}

class Fallback3dRenderPacket {
  const Fallback3dRenderPacket({
    required this.triangles,
    required this.outlines,
    required this.outlineColor,
    required this.outlineStrokeWidth,
  });

  final List<Fallback3dTriangleRender> triangles;
  final List<Fallback3dOutlineSegment> outlines;
  final Color outlineColor;
  final double outlineStrokeWidth;
}

class Fallback3dTriangleRender {
  const Fallback3dTriangleRender({
    required this.a,
    required this.b,
    required this.c,
    required this.depth,
    required this.fillColor,
    required this.strokeColor,
    required this.strokeWidth,
  });

  final Offset a;
  final Offset b;
  final Offset c;
  final double depth;
  final Color fillColor;
  final Color strokeColor;
  final double strokeWidth;
}

class Fallback3dOutlineSegment {
  const Fallback3dOutlineSegment({
    required this.a,
    required this.b,
  });

  final Offset a;
  final Offset b;
}

class Fallback3dEdgeRecord {
  const Fallback3dEdgeRecord({
    required this.start,
    required this.end,
  });

  final RenderScenePoint start;
  final RenderScenePoint end;
}
