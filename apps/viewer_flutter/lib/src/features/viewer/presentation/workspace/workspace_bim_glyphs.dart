import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../viewport/render_scene_viewport_types.dart';

WorkspaceBimGlyphKind workspaceDisplayGlyph(RenderSceneDisplayStyle style) =>
    switch (style) {
      RenderSceneDisplayStyle.shaded => WorkspaceBimGlyphKind.displayShaded,
      RenderSceneDisplayStyle.solid => WorkspaceBimGlyphKind.displaySolid,
      RenderSceneDisplayStyle.wireframe =>
        WorkspaceBimGlyphKind.displayWireframe,
    };

String workspaceDisplayLabel(RenderSceneDisplayStyle style) => switch (style) {
      RenderSceneDisplayStyle.shaded => 'Shaded',
      RenderSceneDisplayStyle.solid => 'Solid',
      RenderSceneDisplayStyle.wireframe => 'Wireframe',
    };

enum WorkspaceBimGlyphKind {
  selectCursor,
  wall,
  door,
  window,
  room,
  floor,
  ceiling,
  roof,
  stair,
  column,
  beam,
  slab,
  level,
  section,
  textNote,
  dimension,
  chainDimension,
  angularDimension,
  radialDimension,
  roomTag,
  hatchRegion,
  tag,
  detailLine,
  symbol,
  leaderNote,
  spotElevation,
  revisionCloud,
  view2d,
  view3d,
  displayShaded,
  displaySolid,
  displayWireframe,
  projectionPerspective,
  projectionOrthographic,
  sectionBox,
  fitView,
  cameraView,
  renderView,
}

class WorkspaceBimGlyph extends StatelessWidget {
  const WorkspaceBimGlyph(this.kind, {this.size = 20});

  final WorkspaceBimGlyphKind kind;
  final double size;

  @override
  Widget build(BuildContext context) {
    final iconTheme = IconTheme.of(context);
    final color =
        iconTheme.color ?? Theme.of(context).colorScheme.onSurfaceVariant;
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(
        painter: _BimGlyphPainter(kind: kind, color: color),
      ),
    );
  }
}

class _BimGlyphPainter extends CustomPainter {
  const _BimGlyphPainter({
    required this.kind,
    required this.color,
  });

  final WorkspaceBimGlyphKind kind;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    Offset pt(double nx, double ny) => Offset(nx * w, ny * h);

    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = (w * 0.082).clamp(1.35, 1.85)
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final thinStroke = Paint()
      ..color = color.withValues(alpha: (color.a * 0.72).clamp(0.0, 1.0))
      ..style = PaintingStyle.stroke
      ..strokeWidth = (w * 0.062).clamp(1.0, 1.4)
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final fill = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    final softFill = Paint()
      ..color = color.withValues(alpha: (color.a * 0.22).clamp(0.0, 1.0))
      ..style = PaintingStyle.fill;

    final mediumFill = Paint()
      ..color = color.withValues(alpha: (color.a * 0.42).clamp(0.0, 1.0))
      ..style = PaintingStyle.fill;

    switch (kind) {
      case WorkspaceBimGlyphKind.selectCursor:
        final cursor = Path()
          ..moveTo(w * 0.24, h * 0.14)
          ..lineTo(w * 0.24, h * 0.78)
          ..lineTo(w * 0.43, h * 0.62)
          ..lineTo(w * 0.56, h * 0.86)
          ..lineTo(w * 0.67, h * 0.80)
          ..lineTo(w * 0.54, h * 0.56)
          ..lineTo(w * 0.78, h * 0.56)
          ..close();
        canvas.drawPath(cursor, softFill);
        canvas.drawPath(cursor, stroke);

      case WorkspaceBimGlyphKind.wall:
        // Isometric 3D architectural wall segment with brick/course joints.
        final topFace = Path()
          ..moveTo(w * 0.14, h * 0.34)
          ..lineTo(w * 0.30, h * 0.20)
          ..lineTo(w * 0.86, h * 0.20)
          ..lineTo(w * 0.70, h * 0.34)
          ..close();
        final frontFace = Path()
          ..moveTo(w * 0.14, h * 0.34)
          ..lineTo(w * 0.70, h * 0.34)
          ..lineTo(w * 0.70, h * 0.80)
          ..lineTo(w * 0.14, h * 0.80)
          ..close();
        final sideFace = Path()
          ..moveTo(w * 0.70, h * 0.34)
          ..lineTo(w * 0.86, h * 0.20)
          ..lineTo(w * 0.86, h * 0.66)
          ..lineTo(w * 0.70, h * 0.80)
          ..close();
        canvas.drawPath(topFace, softFill);
        canvas.drawPath(sideFace, mediumFill);
        canvas.drawPath(topFace, stroke);
        canvas.drawPath(frontFace, stroke);
        canvas.drawPath(sideFace, stroke);
        canvas.drawLine(pt(0.14, 0.57), pt(0.70, 0.57), thinStroke);
        canvas.drawLine(pt(0.42, 0.34), pt(0.42, 0.57), thinStroke);
        canvas.drawLine(pt(0.30, 0.57), pt(0.30, 0.80), thinStroke);
        canvas.drawLine(pt(0.54, 0.57), pt(0.54, 0.80), thinStroke);

      case WorkspaceBimGlyphKind.door:
        // CAD/BIM door frame with open leaf and swing arc.
        canvas.drawLine(pt(0.14, 0.82), pt(0.26, 0.82), stroke);
        canvas.drawLine(pt(0.74, 0.82), pt(0.86, 0.82), stroke);
        final panel = Rect.fromLTRB(w * 0.26, h * 0.18, w * 0.70, h * 0.82);
        canvas.drawRect(panel, softFill);
        canvas.drawRect(panel, stroke);
        canvas.drawCircle(pt(0.61, 0.52), w * 0.035, fill);

      case WorkspaceBimGlyphKind.window:
        // Architectural 4-pane window with sill.
        final frame = RRect.fromRectAndRadius(
          Rect.fromLTRB(w * 0.18, h * 0.18, w * 0.82, h * 0.76),
          Radius.circular(w * 0.04),
        );
        canvas.drawRRect(frame, softFill);
        canvas.drawRRect(frame, stroke);
        canvas.drawLine(pt(0.50, 0.18), pt(0.50, 0.76), stroke);
        canvas.drawLine(pt(0.18, 0.47), pt(0.82, 0.47), stroke);
        canvas.drawLine(pt(0.12, 0.82), pt(0.88, 0.82), stroke);

      case WorkspaceBimGlyphKind.room:
        // Room enclosure boundary with corner ticks and center room tag diamond.
        final roomRect = Rect.fromLTRB(w * 0.16, h * 0.18, w * 0.84, h * 0.82);
        canvas.drawRect(roomRect, stroke);
        final diamond = Path()
          ..moveTo(w * 0.50, h * 0.34)
          ..lineTo(w * 0.66, h * 0.50)
          ..lineTo(w * 0.50, h * 0.66)
          ..lineTo(w * 0.34, h * 0.50)
          ..close();
        canvas.drawPath(diamond, softFill);
        canvas.drawPath(diamond, stroke);
        canvas.drawLine(pt(0.16, 0.32), pt(0.28, 0.32), thinStroke);
        canvas.drawLine(pt(0.72, 0.68), pt(0.84, 0.68), thinStroke);

      case WorkspaceBimGlyphKind.floor:
        // Isometric horizontal floor slab with slab thickness edge.
        final slabTop = Path()
          ..moveTo(w * 0.12, h * 0.52)
          ..lineTo(w * 0.50, h * 0.30)
          ..lineTo(w * 0.88, h * 0.52)
          ..lineTo(w * 0.50, h * 0.74)
          ..close();
        final slabLeft = Path()
          ..moveTo(w * 0.12, h * 0.52)
          ..lineTo(w * 0.50, h * 0.74)
          ..lineTo(w * 0.50, h * 0.84)
          ..lineTo(w * 0.12, h * 0.62)
          ..close();
        final slabRight = Path()
          ..moveTo(w * 0.50, h * 0.74)
          ..lineTo(w * 0.88, h * 0.52)
          ..lineTo(w * 0.88, h * 0.62)
          ..lineTo(w * 0.50, h * 0.84)
          ..close();
        canvas.drawPath(slabTop, softFill);
        canvas.drawPath(slabLeft, mediumFill);
        canvas.drawPath(slabRight, mediumFill);
        canvas.drawPath(slabTop, stroke);
        canvas.drawPath(slabLeft, stroke);
        canvas.drawPath(slabRight, stroke);
        canvas.drawLine(pt(0.31, 0.41), pt(0.69, 0.63), thinStroke);
        canvas.drawLine(pt(0.69, 0.41), pt(0.31, 0.63), thinStroke);

      case WorkspaceBimGlyphKind.ceiling:
        // Overhead suspended ceiling grid plane with hanger lines above.
        canvas.drawLine(pt(0.30, 0.14), pt(0.30, 0.32), thinStroke);
        canvas.drawLine(pt(0.70, 0.14), pt(0.70, 0.32), thinStroke);
        final ceilingPlane = Path()
          ..moveTo(w * 0.12, h * 0.50)
          ..lineTo(w * 0.30, h * 0.32)
          ..lineTo(w * 0.88, h * 0.32)
          ..lineTo(w * 0.70, h * 0.50)
          ..close();
        canvas.drawPath(ceilingPlane, softFill);
        canvas.drawPath(ceilingPlane, stroke);
        canvas.drawLine(pt(0.41, 0.50), pt(0.59, 0.32), thinStroke);
        canvas.drawLine(pt(0.21, 0.41), pt(0.79, 0.41), thinStroke);
        // Subtle room walls below to indicate overhead placement.
        canvas.drawLine(pt(0.18, 0.58), pt(0.18, 0.82), thinStroke);
        canvas.drawLine(pt(0.82, 0.58), pt(0.82, 0.82), thinStroke);

      case WorkspaceBimGlyphKind.roof:
        // Pitched gable roof with ridge depth.
        final frontSlope = Path()
          ..moveTo(w * 0.12, h * 0.62)
          ..lineTo(w * 0.44, h * 0.26)
          ..lineTo(w * 0.88, h * 0.44)
          ..lineTo(w * 0.56, h * 0.80)
          ..close();
        final gableEnd = Path()
          ..moveTo(w * 0.12, h * 0.62)
          ..lineTo(w * 0.44, h * 0.26)
          ..lineTo(w * 0.56, h * 0.80)
          ..close();
        canvas.drawPath(frontSlope, softFill);
        canvas.drawPath(gableEnd, mediumFill);
        canvas.drawPath(frontSlope, stroke);
        canvas.drawLine(pt(0.44, 0.26), pt(0.56, 0.80), stroke);
        canvas.drawLine(pt(0.64, 0.34), pt(0.74, 0.60), thinStroke);

      case WorkspaceBimGlyphKind.column:
        // Structural rectangular column in isometric relief with cross-cut top.
        final colTop = Path()
          ..moveTo(w * 0.30, h * 0.24)
          ..lineTo(w * 0.52, h * 0.14)
          ..lineTo(w * 0.74, h * 0.24)
          ..lineTo(w * 0.52, h * 0.34)
          ..close();
        final colFront = Path()
          ..moveTo(w * 0.30, h * 0.24)
          ..lineTo(w * 0.52, h * 0.34)
          ..lineTo(w * 0.52, h * 0.86)
          ..lineTo(w * 0.30, h * 0.76)
          ..close();
        final colSide = Path()
          ..moveTo(w * 0.52, h * 0.34)
          ..lineTo(w * 0.74, h * 0.24)
          ..lineTo(w * 0.74, h * 0.76)
          ..lineTo(w * 0.52, h * 0.86)
          ..close();
        canvas.drawPath(colTop, mediumFill);
        canvas.drawPath(colFront, softFill);
        canvas.drawPath(colSide, mediumFill);
        canvas.drawPath(colTop, stroke);
        canvas.drawPath(colFront, stroke);
        canvas.drawPath(colSide, stroke);

      case WorkspaceBimGlyphKind.beam:
        // Structural I-beam / girder profile supported cleanly across span.
        canvas.drawLine(pt(0.14, 0.28), pt(0.86, 0.28), stroke);
        canvas.drawLine(pt(0.14, 0.40), pt(0.42, 0.40), stroke);
        canvas.drawLine(pt(0.58, 0.40), pt(0.86, 0.40), stroke);
        canvas.drawLine(pt(0.14, 0.28), pt(0.14, 0.40), stroke);
        canvas.drawLine(pt(0.86, 0.28), pt(0.86, 0.40), stroke);
        final web = Rect.fromLTRB(w * 0.42, h * 0.40, w * 0.58, h * 0.70);
        canvas.drawRect(web, softFill);
        canvas.drawRect(web, stroke);
        canvas.drawLine(pt(0.24, 0.70), pt(0.76, 0.70), stroke);
        canvas.drawLine(pt(0.24, 0.80), pt(0.76, 0.80), stroke);
        canvas.drawLine(pt(0.24, 0.70), pt(0.24, 0.80), stroke);
        canvas.drawLine(pt(0.76, 0.70), pt(0.76, 0.80), stroke);

      case WorkspaceBimGlyphKind.slab:
        // Thick reinforced structural slab plate with rebar grid hints.
        final plate = Rect.fromLTRB(w * 0.14, h * 0.34, w * 0.86, h * 0.66);
        canvas.drawRect(plate, mediumFill);
        canvas.drawRect(plate, stroke);
        canvas.drawLine(pt(0.20, 0.50), pt(0.80, 0.50), thinStroke);
        canvas.drawLine(pt(0.32, 0.42), pt(0.32, 0.58), thinStroke);
        canvas.drawLine(pt(0.50, 0.42), pt(0.50, 0.58), thinStroke);
        canvas.drawLine(pt(0.68, 0.42), pt(0.68, 0.58), thinStroke);

      case WorkspaceBimGlyphKind.stair:
        // Architectural stepped stair profile with stringer and direction arrow.
        final steps = Path()
          ..moveTo(w * 0.16, h * 0.80)
          ..lineTo(w * 0.16, h * 0.64)
          ..lineTo(w * 0.38, h * 0.64)
          ..lineTo(w * 0.38, h * 0.48)
          ..lineTo(w * 0.60, h * 0.48)
          ..lineTo(w * 0.60, h * 0.32)
          ..lineTo(w * 0.84, h * 0.32)
          ..lineTo(w * 0.84, h * 0.46)
          ..lineTo(w * 0.32, h * 0.80)
          ..close();
        canvas.drawPath(steps, softFill);
        canvas.drawPath(steps, stroke);
        // Upward travel arrow above steps.
        canvas.drawLine(pt(0.22, 0.44), pt(0.56, 0.18), thinStroke);
        canvas.drawLine(pt(0.43, 0.18), pt(0.56, 0.18), thinStroke);
        canvas.drawLine(pt(0.56, 0.18), pt(0.54, 0.31), thinStroke);

      case WorkspaceBimGlyphKind.textNote:
        // Architectural 'A' / 'T' text note frame.
        final box = RRect.fromRectAndRadius(
          Rect.fromLTRB(w * 0.16, h * 0.16, w * 0.84, h * 0.84),
          Radius.circular(w * 0.08),
        );
        canvas.drawRRect(box, softFill);
        canvas.drawRRect(box, thinStroke);
        canvas.drawLine(pt(0.30, 0.32), pt(0.70, 0.32), stroke);
        canvas.drawLine(pt(0.50, 0.32), pt(0.50, 0.70), stroke);
        canvas.drawLine(pt(0.40, 0.70), pt(0.60, 0.70), stroke);

      case WorkspaceBimGlyphKind.dimension:
        // CAD linear dimension with extension lines and 45-degree architectural ticks.
        canvas.drawLine(pt(0.18, 0.24), pt(0.18, 0.78), thinStroke);
        canvas.drawLine(pt(0.82, 0.24), pt(0.82, 0.78), thinStroke);
        canvas.drawLine(pt(0.14, 0.46), pt(0.86, 0.46), stroke);
        canvas.drawLine(pt(0.12, 0.54), pt(0.24, 0.38), stroke);
        canvas.drawLine(pt(0.76, 0.54), pt(0.88, 0.38), stroke);

      case WorkspaceBimGlyphKind.chainDimension:
        // Continuous chain dimension: two linked segments in a row.
        canvas.drawLine(pt(0.14, 0.28), pt(0.14, 0.72), thinStroke);
        canvas.drawLine(pt(0.50, 0.28), pt(0.50, 0.72), thinStroke);
        canvas.drawLine(pt(0.86, 0.28), pt(0.86, 0.72), thinStroke);
        canvas.drawLine(pt(0.10, 0.50), pt(0.90, 0.50), stroke);
        canvas.drawLine(pt(0.10, 0.56), pt(0.18, 0.44), stroke);
        canvas.drawLine(pt(0.46, 0.56), pt(0.54, 0.44), stroke);
        canvas.drawLine(pt(0.82, 0.56), pt(0.90, 0.44), stroke);

      case WorkspaceBimGlyphKind.angularDimension:
        // Angular dimension: vertex, two rays, and dimension arc.
        canvas.drawLine(pt(0.20, 0.80), pt(0.80, 0.80), stroke);
        canvas.drawLine(pt(0.20, 0.80), pt(0.68, 0.24), stroke);
        final arcRect = Rect.fromCircle(center: pt(0.20, 0.80), radius: w * 0.45);
        canvas.drawArc(arcRect, -0.9, 0.9, false, stroke);
        canvas.drawCircle(pt(0.20, 0.80), w * 0.04, fill);

      case WorkspaceBimGlyphKind.radialDimension:
        // Radial dimension: circle arc with radius leader from center.
        final rimArc = Rect.fromCircle(center: pt(0.30, 0.70), radius: w * 0.48);
        canvas.drawArc(rimArc, -1.2, 1.2, false, stroke);
        canvas.drawCircle(pt(0.30, 0.70), w * 0.04, fill);
        canvas.drawLine(pt(0.30, 0.70), pt(0.70, 0.30), stroke);
        canvas.drawLine(pt(0.70, 0.30), pt(0.88, 0.30), stroke);

      case WorkspaceBimGlyphKind.roomTag:
        // Room Tag: room box with division line and area notation.
        final roomBox = Rect.fromLTRB(w * 0.16, h * 0.22, w * 0.84, h * 0.78);
        canvas.drawRect(roomBox, softFill);
        canvas.drawRect(roomBox, stroke);
        canvas.drawLine(pt(0.16, 0.50), pt(0.84, 0.50), thinStroke);
        canvas.drawCircle(pt(0.50, 0.36), w * 0.05, fill);
        canvas.drawLine(pt(0.34, 0.64), pt(0.66, 0.64), stroke);

      case WorkspaceBimGlyphKind.hatchRegion:
        // Hatching: boundary box with diagonal construction stripes.
        final hatchBox = Rect.fromLTRB(w * 0.16, h * 0.20, w * 0.84, h * 0.80);
        canvas.drawRect(hatchBox, softFill);
        canvas.drawRect(hatchBox, stroke);
        canvas.save();
        canvas.clipRect(hatchBox);
        for (var x = -0.2; x <= 1.2; x += 0.20) {
          canvas.drawLine(pt(x, 0.20), pt(x + 0.6, 0.80), thinStroke);
        }
        canvas.restore();

      case WorkspaceBimGlyphKind.tag:
        // BIM element tag with leader line and hexagonal callout badge.
        canvas.drawLine(pt(0.14, 0.78), pt(0.34, 0.54), stroke);
        canvas.drawCircle(pt(0.14, 0.78), w * 0.045, fill);
        final badge = Path()
          ..moveTo(w * 0.34, h * 0.54)
          ..lineTo(w * 0.44, h * 0.34)
          ..lineTo(w * 0.80, h * 0.34)
          ..lineTo(w * 0.88, h * 0.54)
          ..lineTo(w * 0.80, h * 0.74)
          ..lineTo(w * 0.44, h * 0.74)
          ..close();
        canvas.drawPath(badge, softFill);
        canvas.drawPath(badge, stroke);
        canvas.drawLine(pt(0.52, 0.54), pt(0.74, 0.54), thinStroke);

      case WorkspaceBimGlyphKind.detailLine:
        // CAD polyline with vertex grip points.
        canvas.drawLine(pt(0.18, 0.74), pt(0.46, 0.30), stroke);
        canvas.drawLine(pt(0.46, 0.30), pt(0.82, 0.54), stroke);
        for (final vertex in <Offset>[
          pt(0.18, 0.74),
          pt(0.46, 0.30),
          pt(0.82, 0.54),
        ]) {
          canvas.drawCircle(vertex, w * 0.065, fill);
        }

      case WorkspaceBimGlyphKind.symbol:
        // BIM datum / elevation target symbol (circle + crosshair + filled quadrant).
        final center = pt(0.50, 0.50);
        final radius = w * 0.28;
        canvas.drawArc(
          Rect.fromCircle(center: center, radius: radius),
          -math.pi / 2,
          math.pi / 2,
          true,
          mediumFill,
        );
        canvas.drawArc(
          Rect.fromCircle(center: center, radius: radius),
          math.pi / 2,
          math.pi / 2,
          true,
          mediumFill,
        );
        canvas.drawCircle(center, radius, stroke);
        canvas.drawLine(pt(0.12, 0.50), pt(0.88, 0.50), stroke);
        canvas.drawLine(pt(0.50, 0.12), pt(0.50, 0.88), stroke);

      case WorkspaceBimGlyphKind.leaderNote:
        // Leader line with pointer arrow and text shoulder
        canvas.drawLine(pt(0.16, 0.80), pt(0.48, 0.44), stroke);
        canvas.drawLine(pt(0.48, 0.44), pt(0.86, 0.44), stroke);
        final leaderArrow = Path()
          ..moveTo(w * 0.16, h * 0.80)
          ..lineTo(w * 0.28, h * 0.74)
          ..lineTo(w * 0.22, h * 0.68)
          ..close();
        canvas.drawPath(leaderArrow, fill);
        canvas.drawLine(pt(0.52, 0.28), pt(0.82, 0.28), thinStroke);
        canvas.drawLine(pt(0.52, 0.36), pt(0.74, 0.36), thinStroke);

      case WorkspaceBimGlyphKind.spotElevation:
        // Spot elevation benchmark marker
        final tri = Path()
          ..moveTo(w * 0.38, h * 0.72)
          ..lineTo(w * 0.22, h * 0.42)
          ..lineTo(w * 0.54, h * 0.42)
          ..close();
        canvas.drawPath(tri, stroke);
        final triRight = Path()
          ..moveTo(w * 0.38, h * 0.72)
          ..lineTo(w * 0.38, h * 0.42)
          ..lineTo(w * 0.54, h * 0.42)
          ..close();
        canvas.drawPath(triRight, fill);
        canvas.drawLine(pt(0.14, 0.72), pt(0.62, 0.72), stroke);
        canvas.drawLine(pt(0.38, 0.42), pt(0.86, 0.42), stroke);
        canvas.drawLine(pt(0.66, 0.26), pt(0.78, 0.26), thinStroke);
        canvas.drawLine(pt(0.72, 0.20), pt(0.72, 0.32), thinStroke);

      case WorkspaceBimGlyphKind.revisionCloud:
        // Scalloped revision cloud loop
        final cloud = Path();
        cloud.moveTo(w * 0.22, h * 0.45);
        cloud.arcToPoint(pt(0.38, 0.24), radius: Radius.circular(w * 0.16));
        cloud.arcToPoint(pt(0.64, 0.24), radius: Radius.circular(w * 0.16));
        cloud.arcToPoint(pt(0.82, 0.44), radius: Radius.circular(w * 0.18));
        cloud.arcToPoint(pt(0.76, 0.72), radius: Radius.circular(w * 0.18));
        cloud.arcToPoint(pt(0.48, 0.78), radius: Radius.circular(w * 0.18));
        cloud.arcToPoint(pt(0.24, 0.72), radius: Radius.circular(w * 0.18));
        cloud.arcToPoint(pt(0.22, 0.45), radius: Radius.circular(w * 0.16));
        cloud.close();
        canvas.drawPath(cloud, softFill);
        canvas.drawPath(cloud, stroke);

      case WorkspaceBimGlyphKind.view2d:
        // 2D floor plan blueprint layout.
        final outer = Rect.fromLTRB(w * 0.16, h * 0.18, w * 0.84, h * 0.82);
        canvas.drawRect(outer, softFill);
        canvas.drawRect(outer, stroke);
        canvas.drawLine(pt(0.52, 0.18), pt(0.52, 0.56), stroke);
        canvas.drawLine(pt(0.16, 0.56), pt(0.38, 0.56), stroke);
        canvas.drawLine(pt(0.52, 0.56), pt(0.84, 0.56), stroke);

      case WorkspaceBimGlyphKind.view3d:
        // Isometric 3D cube.
        _paintIsometricCube(
          canvas,
          size,
          stroke: stroke,
          topPaint: softFill,
          leftPaint: null,
          rightPaint: mediumFill,
          wireframeBackEdges: null,
        );

      case WorkspaceBimGlyphKind.displayShaded:
        _paintIsometricCube(
          canvas,
          size,
          stroke: stroke,
          topPaint: softFill,
          leftPaint: mediumFill,
          rightPaint: Paint()
            ..color = color.withValues(alpha: (color.a * 0.65).clamp(0.0, 1.0))
            ..style = PaintingStyle.fill,
          wireframeBackEdges: null,
        );

      case WorkspaceBimGlyphKind.displaySolid:
        _paintIsometricCube(
          canvas,
          size,
          stroke: stroke,
          topPaint: mediumFill,
          leftPaint: mediumFill,
          rightPaint: mediumFill,
          wireframeBackEdges: null,
        );

      case WorkspaceBimGlyphKind.displayWireframe:
        _paintIsometricCube(
          canvas,
          size,
          stroke: stroke,
          topPaint: null,
          leftPaint: null,
          rightPaint: null,
          wireframeBackEdges: thinStroke,
        );

      case WorkspaceBimGlyphKind.projectionPerspective:
        // Converging perspective frustum cube.
        final front = Rect.fromLTRB(w * 0.16, h * 0.34, w * 0.64, h * 0.82);
        final back = Rect.fromLTRB(w * 0.44, h * 0.16, w * 0.82, h * 0.54);
        canvas.drawRect(back, thinStroke);
        canvas.drawLine(front.topLeft, back.topLeft, thinStroke);
        canvas.drawLine(front.topRight, back.topRight, stroke);
        canvas.drawLine(front.bottomRight, back.bottomRight, stroke);
        canvas.drawLine(front.bottomLeft, back.bottomLeft, thinStroke);
        canvas.drawRect(front, softFill);
        canvas.drawRect(front, stroke);

      case WorkspaceBimGlyphKind.projectionOrthographic:
        // Parallel axonometric projection cube.
        _paintIsometricCube(
          canvas,
          size,
          stroke: stroke,
          topPaint: softFill,
          leftPaint: null,
          rightPaint: null,
          wireframeBackEdges: thinStroke,
        );

      case WorkspaceBimGlyphKind.level:
        // Revit-style level datum head (target circle + horizontal elevation line)
        canvas.drawLine(pt(0.10, 0.56), pt(0.72, 0.56), stroke);
        canvas.drawCircle(pt(0.76, 0.56), w * 0.16, stroke);
        final topRight = Path()
          ..moveTo(pt(0.76, 0.56).dx, pt(0.56, 0.56).dy)
          ..lineTo(pt(0.76, 0.40).dx, pt(0.76, 0.40).dy)
          ..arcToPoint(
            pt(0.92, 0.56),
            radius: Radius.circular(w * 0.16),
          )
          ..close();
        final bottomLeft = Path()
          ..moveTo(pt(0.76, 0.56).dx, pt(0.76, 0.56).dy)
          ..lineTo(pt(0.76, 0.72).dx, pt(0.76, 0.72).dy)
          ..arcToPoint(
            pt(0.60, 0.56),
            radius: Radius.circular(w * 0.16),
          )
          ..close();
        canvas.drawPath(topRight, fill);
        canvas.drawPath(bottomLeft, fill);
        canvas.drawLine(pt(0.14, 0.36), pt(0.48, 0.36), thinStroke);

      case WorkspaceBimGlyphKind.section:
        // Revit-style section head bubble, pointer arrow, and cut line
        canvas.drawCircle(pt(0.28, 0.52), w * 0.18, stroke);
        final sectionArrow = Path()
          ..moveTo(pt(0.18, 0.32).dx, pt(0.18, 0.32).dy)
          ..lineTo(pt(0.28, 0.14).dx, pt(0.28, 0.14).dy)
          ..lineTo(pt(0.38, 0.32).dx, pt(0.38, 0.32).dy)
          ..close();
        canvas.drawPath(sectionArrow, fill);
        canvas.drawLine(pt(0.46, 0.52), pt(0.66, 0.52), stroke);
        canvas.drawLine(pt(0.74, 0.52), pt(0.92, 0.52), stroke);
        canvas.drawLine(pt(0.92, 0.38), pt(0.92, 0.66), stroke);

      case WorkspaceBimGlyphKind.sectionBox:
        // 3D section box with cut plane and grip arrows.
        _paintIsometricCube(
          canvas,
          size,
          stroke: stroke,
          topPaint: softFill,
          leftPaint: null,
          rightPaint: mediumFill,
          wireframeBackEdges: null,
        );
        // Corner crop brackets around the cube to signify active section clipping.
        canvas.drawLine(pt(0.10, 0.26), pt(0.10, 0.12), thinStroke);
        canvas.drawLine(pt(0.10, 0.12), pt(0.24, 0.12), thinStroke);
        canvas.drawLine(pt(0.90, 0.74), pt(0.90, 0.88), thinStroke);
        canvas.drawLine(pt(0.90, 0.88), pt(0.76, 0.88), thinStroke);

      case WorkspaceBimGlyphKind.fitView:
        // View extents brackets with centered diamond.
        canvas.drawLine(pt(0.16, 0.34), pt(0.16, 0.16), stroke);
        canvas.drawLine(pt(0.16, 0.16), pt(0.34, 0.16), stroke);

        canvas.drawLine(pt(0.84, 0.34), pt(0.84, 0.16), stroke);
        canvas.drawLine(pt(0.84, 0.16), pt(0.66, 0.16), stroke);

        canvas.drawLine(pt(0.16, 0.66), pt(0.16, 0.84), stroke);
        canvas.drawLine(pt(0.16, 0.84), pt(0.34, 0.84), stroke);

        canvas.drawLine(pt(0.84, 0.66), pt(0.84, 0.84), stroke);
        canvas.drawLine(pt(0.84, 0.84), pt(0.66, 0.84), stroke);

        final target = Path()
          ..moveTo(w * 0.50, h * 0.34)
          ..lineTo(w * 0.66, h * 0.50)
          ..lineTo(w * 0.50, h * 0.66)
          ..lineTo(w * 0.34, h * 0.50)
          ..close();
        canvas.drawPath(target, softFill);
        canvas.drawPath(target, stroke);

      case WorkspaceBimGlyphKind.cameraView:
        // Clean CAD perspective camera: camera body, lens ring, and top viewfinder
        final bodyRect = RRect.fromRectAndRadius(
          Rect.fromLTRB(w * 0.16, h * 0.32, w * 0.84, h * 0.82),
          Radius.circular(w * 0.08),
        );
        canvas.drawRRect(bodyRect, softFill);
        canvas.drawRRect(bodyRect, stroke);
        canvas.drawCircle(Offset(w * 0.50, h * 0.57), w * 0.18, stroke);
        canvas.drawCircle(Offset(w * 0.50, h * 0.57), w * 0.09, mediumFill);
        final topNotch = Path()
          ..moveTo(w * 0.32, h * 0.32)
          ..lineTo(w * 0.38, h * 0.20)
          ..lineTo(w * 0.62, h * 0.20)
          ..lineTo(w * 0.68, h * 0.32)
          ..close();
        canvas.drawPath(topNotch, softFill);
        canvas.drawPath(topNotch, stroke);

      case WorkspaceBimGlyphKind.renderView:
        // Stylized render sparkle
        final center = Offset(w * 0.50, h * 0.50);
        final r = w * 0.38;
        final star = Path();
        for (var i = 0; i < 8; i++) {
          final rad = i.isEven ? r : r * 0.44;
          final angle = i * math.pi / 4;
          final x = center.dx + math.cos(angle) * rad;
          final y = center.dy + math.sin(angle) * rad;
          if (i == 0) {
            star.moveTo(x, y);
          } else {
            star.lineTo(x, y);
          }
        }
        star.close();
        canvas.drawPath(star, softFill);
        canvas.drawPath(star, stroke);
    }
  }

  void _paintIsometricCube(
    Canvas canvas,
    Size size, {
    required Paint stroke,
    required Paint? topPaint,
    required Paint? leftPaint,
    required Paint? rightPaint,
    required Paint? wireframeBackEdges,
  }) {
    final w = size.width;
    final h = size.height;
    final top = Offset(w * 0.50, h * 0.14);
    final upperLeft = Offset(w * 0.16, h * 0.32);
    final upperRight = Offset(w * 0.84, h * 0.32);
    final center = Offset(w * 0.50, h * 0.50);
    final lowerLeft = Offset(w * 0.16, h * 0.68);
    final lowerRight = Offset(w * 0.84, h * 0.68);
    final bottom = Offset(w * 0.50, h * 0.86);

    final topFace = Path()
      ..moveTo(top.dx, top.dy)
      ..lineTo(upperRight.dx, upperRight.dy)
      ..lineTo(center.dx, center.dy)
      ..lineTo(upperLeft.dx, upperLeft.dy)
      ..close();
    final leftFace = Path()
      ..moveTo(upperLeft.dx, upperLeft.dy)
      ..lineTo(center.dx, center.dy)
      ..lineTo(bottom.dx, bottom.dy)
      ..lineTo(lowerLeft.dx, lowerLeft.dy)
      ..close();
    final rightFace = Path()
      ..moveTo(center.dx, center.dy)
      ..lineTo(upperRight.dx, upperRight.dy)
      ..lineTo(lowerRight.dx, lowerRight.dy)
      ..lineTo(bottom.dx, bottom.dy)
      ..close();

    if (topPaint != null) canvas.drawPath(topFace, topPaint);
    if (leftPaint != null) canvas.drawPath(leftFace, leftPaint);
    if (rightPaint != null) canvas.drawPath(rightFace, rightPaint);

    if (wireframeBackEdges != null) {
      final backCenter = Offset(w * 0.50, h * 0.50);
      canvas.drawLine(top, backCenter, wireframeBackEdges);
      canvas.drawLine(lowerLeft, backCenter, wireframeBackEdges);
      canvas.drawLine(lowerRight, backCenter, wireframeBackEdges);
    }

    canvas.drawPath(topFace, stroke);
    canvas.drawPath(leftFace, stroke);
    canvas.drawPath(rightFace, stroke);
  }

  @override
  bool shouldRepaint(covariant _BimGlyphPainter oldDelegate) {
    return oldDelegate.kind != kind || oldDelegate.color != color;
  }
}
