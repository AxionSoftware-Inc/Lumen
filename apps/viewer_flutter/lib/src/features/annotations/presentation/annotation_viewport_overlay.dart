import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../core/application/render_scene/render_scene_models.dart';
import '../../../core/domain/units/project_unit_settings.dart';
import '../../viewer/presentation/viewport/render_scene_viewport_controller.dart';
import '../../viewer/presentation/viewport/render_scene_viewport_projection.dart';
import '../../viewer/presentation/viewport/render_scene_viewport_types.dart';
import '../application/annotation_render_batches.dart';
import '../domain/annotation_store.dart';
import '../domain/annotative_scale.dart';
import 'architectural_datum_heads.dart';

/// Flutter annotation renderer used while the native glyph/line atlas is being
/// integrated. It consumes only the active-view render plan, so annotations in
/// unrelated floors/sheets create no paint work.
class AnnotationViewportOverlay extends StatelessWidget {
  const AnnotationViewportOverlay({
    super.key,
    required this.controller,
    required this.store,
    required this.viewId,
    this.selectedAnnotationId,
    this.units = const ProjectUnitSettings.defaults(),
    this.annotativeScale = AnnotativeScale.scale1_100,
    this.isPaperSpace = false,
  });

  final RenderSceneViewportController controller;
  final AnnotationStore store;
  final int viewId;
  final int? selectedAnnotationId;
  final ProjectUnitSettings units;
  final AnnotativeScale annotativeScale;
  final bool isPaperSpace;

  @override
  Widget build(BuildContext context) {
    final hasGrids = controller.scene?.effectiveGrids.isNotEmpty == true &&
        kOrthographicProjectionModes.contains(controller.projectionMode);
    if ((store.isEmpty && !hasGrids) || controller.scene == null) {
      return const SizedBox.shrink();
    }
    final colors = Theme.of(context).colorScheme;
    return IgnorePointer(
      child: RepaintBoundary(
        child: CustomPaint(
          size: Size.infinite,
          painter: _AnnotationPainter(
            repaint: Listenable.merge(<Listenable>[
              controller,
              controller.cameraChanges,
            ]),
            controller: controller,
            store: store,
            plan: AnnotationRenderPlanner.forView(store, viewId),
            selectedAnnotationId: selectedAnnotationId,
            units: units,
            annotativeScale: annotativeScale,
            isPaperSpace: isPaperSpace,
            lineColor: colors.primary,
            textColor: colors.onSurface,
            tagBackground: colors.surface.withValues(alpha: 0.92),
            selectionColor: colors.tertiary,
          ),
        ),
      ),
    );
  }
}

final class _AnnotationPainter extends CustomPainter {
  _AnnotationPainter({
    super.repaint,
    required this.controller,
    required this.store,
    required this.plan,
    required this.selectedAnnotationId,
    required this.units,
    required this.annotativeScale,
    required this.isPaperSpace,
    required this.lineColor,
    required this.textColor,
    required this.tagBackground,
    required this.selectionColor,
  });

  final RenderSceneViewportController controller;
  final AnnotationStore store;
  final AnnotationRenderPlan plan;
  final int? selectedAnnotationId;
  final ProjectUnitSettings units;
  final AnnotativeScale annotativeScale;
  final bool isPaperSpace;
  final Color lineColor;
  final Color textColor;
  final Color tagBackground;
  final Color selectionColor;

  @override
  void paint(Canvas canvas, Size size) {
    final projection = RenderSceneProjection(
      sceneBounds: controller.sceneBounds,
      canvasSize: size,
      projectionMode: controller.projectionMode,
      orbitProjectionStyle: controller.orbitProjectionStyle,
      planCamera: controller.planCamera,
      camera: controller.camera,
      padding: 48,
    );

    // Architectural standards: Always render building grid axes in planar floor views
    _paintBuildingGrids(canvas, projection);

    if (plan.visibleAnnotationCount == 0) return;

    final textRow = _rowLookup(store.length, store.text.annotationIndices);
    final dimensionRow =
        _rowLookup(store.length, store.dimensions.annotationIndices);
    final tagRow = _rowLookup(store.length, store.tags.annotationIndices);
    final detailRow =
        _rowLookup(store.length, store.detailLines.annotationIndices);
    final symbolRow = _rowLookup(store.length, store.symbols.annotationIndices);
    final leaderNoteRow =
        _rowLookup(store.length, store.leaderNotes.annotationIndices);
    final spotElevationRow =
        _rowLookup(store.length, store.spotElevations.annotationIndices);
    final revisionCloudRow =
        _rowLookup(store.length, store.revisionClouds.annotationIndices);

    for (final batch in plan.batches) {
      final style = store.styles[batch.styleId];
      switch (batch.kind) {
        case AnnotationKind.text:
          for (final annotationIndex in batch.annotationIndices) {
            final row = textRow[annotationIndex];
            if (row < 0) continue;
            final anchor = _anchor(annotationIndex);
            final point = projection.project(anchor).screen;
            _paintLabel(
              canvas,
              point,
              store.strings[store.text.stringIds[row]],
              style,
              background: false,
            );
          }
        case AnnotationKind.linearDimension:
          for (final annotationIndex in batch.annotationIndices) {
            final row = dimensionRow[annotationIndex];
            if (row < 0) continue;
            _paintDimension(canvas, projection, row, style);
          }
        case AnnotationKind.tag:
          for (final annotationIndex in batch.annotationIndices) {
            final row = tagRow[annotationIndex];
            if (row < 0) continue;
            final anchor = _anchor(annotationIndex);
            final point = projection.project(anchor).screen;
            _paintLabel(
              canvas,
              point,
              store.strings[store.tags.labelStringIds[row]],
              style,
              background: true,
            );
          }
        case AnnotationKind.detailLine:
          for (final annotationIndex in batch.annotationIndices) {
            final row = detailRow[annotationIndex];
            if (row < 0) continue;
            _paintDetailLine(canvas, projection, row, style);
          }
        case AnnotationKind.symbol:
          for (final annotationIndex in batch.annotationIndices) {
            final row = symbolRow[annotationIndex];
            if (row < 0) continue;
            _paintSymbol(canvas, projection, annotationIndex, row, style);
          }
        case AnnotationKind.leaderNote:
          for (final annotationIndex in batch.annotationIndices) {
            final row = leaderNoteRow[annotationIndex];
            if (row < 0) continue;
            _paintLeaderNote(canvas, projection, row, style);
          }
        case AnnotationKind.spotElevation:
          for (final annotationIndex in batch.annotationIndices) {
            final row = spotElevationRow[annotationIndex];
            if (row < 0) continue;
            _paintSpotElevation(
              canvas,
              projection,
              annotationIndex,
              row,
              style,
            );
          }
        case AnnotationKind.revisionCloud:
          for (final annotationIndex in batch.annotationIndices) {
            final row = revisionCloudRow[annotationIndex];
            if (row < 0) continue;
            _paintRevisionCloud(canvas, projection, row, style);
          }
      }
    }

    _paintSelection(canvas, projection);
  }

  Int32List _rowLookup(int length, Uint32List annotationIndices) {
    final rows = Int32List(length)..fillRange(0, length, -1);
    for (var row = 0; row < annotationIndices.length; row++) {
      final annotationIndex = annotationIndices[row];
      if (annotationIndex < length) rows[annotationIndex] = row;
    }
    return rows;
  }

  RenderScenePoint _anchor(int annotationIndex) {
    final offset = annotationIndex * 3;
    return RenderScenePoint(
      x: store.anchors[offset],
      y: store.anchors[offset + 1],
      z: store.anchors[offset + 2],
    );
  }

  void _paintSelection(
    Canvas canvas,
    RenderSceneProjection projection,
  ) {
    final selectedId = selectedAnnotationId;
    if (selectedId == null) return;
    final visible = store.queryView(plan.viewId);
    var selectedIndex = -1;
    for (final annotationIndex in visible) {
      if (annotationIndex < store.length &&
          store.annotationIds[annotationIndex] == selectedId) {
        selectedIndex = annotationIndex;
        break;
      }
    }
    if (selectedIndex < 0) return;
    final point = projection.project(_anchor(selectedIndex)).screen;
    final paint = Paint()
      ..color = selectionColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    canvas.drawCircle(point, 11, paint);
    canvas.drawLine(point + const Offset(-14, 0), point + const Offset(-8, 0), paint);
    canvas.drawLine(point + const Offset(8, 0), point + const Offset(14, 0), paint);
    canvas.drawLine(point + const Offset(0, -14), point + const Offset(0, -8), paint);
    canvas.drawLine(point + const Offset(0, 8), point + const Offset(0, 14), paint);
  }

  void _paintDimension(
    Canvas canvas,
    RenderSceneProjection projection,
    int row,
    AnnotationStyle style,
  ) {
    final startOffset = row * 3;
    final start = RenderScenePoint(
      x: store.dimensions.startPoints[startOffset],
      y: store.dimensions.startPoints[startOffset + 1],
      z: store.dimensions.startPoints[startOffset + 2],
    );
    final end = RenderScenePoint(
      x: store.dimensions.endPoints[startOffset],
      y: store.dimensions.endPoints[startOffset + 1],
      z: store.dimensions.endPoints[startOffset + 2],
    );
    var a = projection.project(start).screen;
    var b = projection.project(end).screen;
    final delta = b - a;
    final lengthPixels = delta.distance;
    if (lengthPixels <= 1e-6) return;
    final normal = Offset(-delta.dy / lengthPixels, delta.dx / lengthPixels);
    final screenOffsetVal = annotativeScale.computeScreenDimensionOffset(
      baseOffsetMeters: store.dimensions.offsets[row],
      isPaperSpace: isPaperSpace,
    );
    final screenOffset = normal * screenOffsetVal;
    a += screenOffset;
    b += screenOffset;

    final arrowLen = annotativeScale.computeScreenArrowSize(
      styleArrowSizeMeters: style.arrowSizeMeters,
      isPaperSpace: isPaperSpace,
    );
    final tickLen = math.max(4.0, arrowLen * 0.5);

    final paint = Paint()
      ..color = lineColor
      ..strokeWidth = math.max(style.lineWeight.toDouble(), 1)
      ..style = PaintingStyle.stroke;
    canvas.drawLine(a, b, paint);
    final tick = normal * tickLen;
    canvas.drawLine(a - tick, a + tick, paint);
    canvas.drawLine(b - tick, b + tick, paint);

    final dx = end.x - start.x;
    final dy = end.y - start.y;
    final dz = end.z - start.z;
    final meters = math.sqrt(dx * dx + dy * dy + dz * dz);
    _paintLabel(
      canvas,
      Offset((a.dx + b.dx) * 0.5, (a.dy + b.dy) * 0.5),
      units.formatLength(meters),
      style,
      background: true,
      centered: true,
    );
  }

  void _paintDetailLine(
    Canvas canvas,
    RenderSceneProjection projection,
    int row,
    AnnotationStyle style,
  ) {
    final offset = row * 3;
    final start = projection
        .project(RenderScenePoint(
          x: store.detailLines.startPoints[offset],
          y: store.detailLines.startPoints[offset + 1],
          z: store.detailLines.startPoints[offset + 2],
        ))
        .screen;
    final end = projection
        .project(RenderScenePoint(
          x: store.detailLines.endPoints[offset],
          y: store.detailLines.endPoints[offset + 1],
          z: store.detailLines.endPoints[offset + 2],
        ))
        .screen;
    canvas.drawLine(
      start,
      end,
      Paint()
        ..color = lineColor
        ..strokeWidth = math.max(style.lineWeight.toDouble(), 1)
        ..style = PaintingStyle.stroke,
    );
  }

  void _paintSymbol(
    Canvas canvas,
    RenderSceneProjection projection,
    int annotationIndex,
    int row,
    AnnotationStyle style,
  ) {
    final point = projection.project(_anchor(annotationIndex)).screen;
    final scale = store.symbols.scales[row].clamp(0.25, 8.0);
    final rotation = store.symbols.rotations[row];
    final radius = 10.0 * scale;
    final strokePaint = Paint()
      ..color = lineColor
      ..strokeWidth = math.max(style.lineWeight.toDouble(), 1.5)
      ..style = PaintingStyle.stroke;
    final fillPaint = Paint()
      ..color = lineColor
      ..style = PaintingStyle.fill;
    final assetKey = store.strings[store.symbols.assetStringIds[row]];

    canvas.save();
    canvas.translate(point.dx, point.dy);
    canvas.rotate(rotation);

    if (assetKey == 'builtin:north_arrow') {
      // Architectural North Arrow
      canvas.drawCircle(Offset.zero, radius, strokePaint);
      final needle = Path()
        ..moveTo(0, -radius * 1.3)
        ..lineTo(-radius * 0.38, radius * 0.8)
        ..lineTo(0, radius * 0.4)
        ..close();
      canvas.drawPath(needle, fillPaint);
      final rightNeedle = Path()
        ..moveTo(0, -radius * 1.3)
        ..lineTo(radius * 0.38, radius * 0.8)
        ..lineTo(0, radius * 0.4)
        ..close();
      canvas.drawPath(rightNeedle, strokePaint);
      final textPainter = TextPainter(
        text: TextSpan(
          text: 'N',
          style: TextStyle(
            color: textColor,
            fontSize: math.max(10, radius * 0.75),
            fontWeight: FontWeight.bold,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      textPainter.paint(
        canvas,
        Offset(-textPainter.width * 0.5, -radius * 1.3 - textPainter.height - 2),
      );
    } else if (assetKey == 'builtin:section_callout') {
      canvas.drawCircle(Offset.zero, radius, strokePaint);
      canvas.drawLine(Offset(-radius, 0), Offset(radius, 0), strokePaint);
      final arrow = Path()
        ..moveTo(0, -radius)
        ..lineTo(-radius * 0.4, -radius - radius * 0.6)
        ..lineTo(radius * 0.4, -radius - radius * 0.6)
        ..close();
      canvas.drawPath(arrow, fillPaint);
    } else if (assetKey == 'builtin:elevation_marker') {
      final marker = Path()
        ..moveTo(0, -radius * 1.2)
        ..lineTo(radius, 0)
        ..lineTo(0, radius * 1.2)
        ..lineTo(-radius, 0)
        ..close();
      canvas.drawPath(marker, strokePaint);
      final pointer = Path()
        ..moveTo(0, -radius * 1.2)
        ..lineTo(radius * 0.5, -radius * 0.5)
        ..lineTo(-radius * 0.5, -radius * 0.5)
        ..close();
      canvas.drawPath(pointer, fillPaint);
    } else {
      // Classic CAD datum marker with quadrant fills
      canvas.drawCircle(Offset.zero, radius, strokePaint);
      canvas.drawLine(Offset(-radius, 0), Offset(radius, 0), strokePaint);
      canvas.drawLine(Offset(0, -radius), Offset(0, radius), strokePaint);
      canvas.drawArc(
        Rect.fromCircle(center: Offset.zero, radius: radius),
        -math.pi * 0.5,
        math.pi * 0.5,
        true,
        fillPaint,
      );
      canvas.drawArc(
        Rect.fromCircle(center: Offset.zero, radius: radius),
        math.pi * 0.5,
        math.pi * 0.5,
        true,
        fillPaint,
      );
    }
    canvas.restore();
  }

  void _paintLeaderNote(
    Canvas canvas,
    RenderSceneProjection projection,
    int row,
    AnnotationStyle style,
  ) {
    final p = row * 3;
    final start = projection
        .project(RenderScenePoint(
          x: store.leaderNotes.startPoints[p],
          y: store.leaderNotes.startPoints[p + 1],
          z: store.leaderNotes.startPoints[p + 2],
        ))
        .screen;
    final elbow = projection
        .project(RenderScenePoint(
          x: store.leaderNotes.elbowPoints[p],
          y: store.leaderNotes.elbowPoints[p + 1],
          z: store.leaderNotes.elbowPoints[p + 2],
        ))
        .screen;
    final end = projection
        .project(RenderScenePoint(
          x: store.leaderNotes.endPoints[p],
          y: store.leaderNotes.endPoints[p + 1],
          z: store.leaderNotes.endPoints[p + 2],
        ))
        .screen;

    final strokeWidth = math.max(style.lineWeight.toDouble(), 1.5);
    final linePaint = Paint()
      ..color = lineColor
      ..strokeWidth = strokeWidth
      ..style = PaintingStyle.stroke;
    final fillPaint = Paint()
      ..color = lineColor
      ..style = PaintingStyle.fill;

    canvas.drawLine(start, elbow, linePaint);
    canvas.drawLine(elbow, end, linePaint);

    final delta = elbow - start;
    final dist = delta.distance;
    if (dist > 1e-4) {
      final unit = delta / dist;
      final normal = Offset(-unit.dy, unit.dx);
      final arrowLen = annotativeScale.computeScreenArrowSize(
        styleArrowSizeMeters: style.arrowSizeMeters,
        isPaperSpace: isPaperSpace,
      );
      final arrowHalfWidth = arrowLen * 0.4;
      final arrowBase = start + unit * arrowLen;
      final arrowPath = Path()
        ..moveTo(start.dx, start.dy)
        ..lineTo(arrowBase.dx + normal.dx * arrowHalfWidth,
            arrowBase.dy + normal.dy * arrowHalfWidth)
        ..lineTo(arrowBase.dx - normal.dx * arrowHalfWidth,
            arrowBase.dy - normal.dy * arrowHalfWidth)
        ..close();
      canvas.drawPath(arrowPath, fillPaint);
    }

    final text = store.strings[store.leaderNotes.stringIds[row]];
    _paintLabel(
      canvas,
      end,
      text,
      style,
      background: true,
      centered: false,
    );
  }

  void _paintSpotElevation(
    Canvas canvas,
    RenderSceneProjection projection,
    int annotationIndex,
    int row,
    AnnotationStyle style,
  ) {
    final anchorPoint = projection.project(_anchor(annotationIndex)).screen;
    final p = row * 3;
    final leaderEnd = projection
        .project(RenderScenePoint(
          x: store.spotElevations.leaderEndPoints[p],
          y: store.spotElevations.leaderEndPoints[p + 1],
          z: store.spotElevations.leaderEndPoints[p + 2],
        ))
        .screen;

    final strokeWidth = math.max(style.lineWeight.toDouble(), 1.5);
    final strokePaint = Paint()
      ..color = lineColor
      ..strokeWidth = strokeWidth
      ..style = PaintingStyle.stroke;
    final fillPaint = Paint()
      ..color = lineColor
      ..style = PaintingStyle.fill;

    if ((leaderEnd - anchorPoint).distance > 4) {
      canvas.drawLine(anchorPoint, leaderEnd, strokePaint);
    }

    const radius = 6.0;
    canvas.drawCircle(anchorPoint, radius, strokePaint);
    canvas.drawLine(Offset(anchorPoint.dx - radius - 2, anchorPoint.dy),
        Offset(anchorPoint.dx + radius + 2, anchorPoint.dy), strokePaint);
    canvas.drawLine(Offset(anchorPoint.dx, anchorPoint.dy - radius - 2),
        Offset(anchorPoint.dx, anchorPoint.dy + radius + 2), strokePaint);
    canvas.drawArc(
      Rect.fromCircle(center: anchorPoint, radius: radius),
      -math.pi * 0.5,
      math.pi * 0.5,
      true,
      fillPaint,
    );
    canvas.drawArc(
      Rect.fromCircle(center: anchorPoint, radius: radius),
      math.pi * 0.5,
      math.pi * 0.5,
      true,
      fillPaint,
    );

    final elev = store.spotElevations.elevationValues[row];
    final prefix = store.strings[store.spotElevations.prefixStringIds[row]];
    final sign = elev >= 0 ? '+' : '';
    final elevStr = '$prefix$sign${elev.toStringAsFixed(3)} m';

    final textPainter = TextPainter(
      text: TextSpan(
        text: elevStr,
        style: TextStyle(
          color: textColor,
          fontSize: annotativeScale.computeScreenFontSize(
            styleTextHeightMeters: style.textHeightMeters,
            isPaperSpace: isPaperSpace,
          ),
          fontWeight: FontWeight.w600,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();

    final textOrigin = leaderEnd + const Offset(4, -14);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(
          textOrigin.dx - 4,
          textOrigin.dy - 2,
          textPainter.width + 8,
          textPainter.height + 4,
        ),
        const Radius.circular(4),
      ),
      Paint()..color = tagBackground,
    );
    textPainter.paint(canvas, textOrigin);
    canvas.drawLine(
      Offset(leaderEnd.dx, leaderEnd.dy),
      Offset(textOrigin.dx + textPainter.width + 4, leaderEnd.dy),
      strokePaint,
    );
  }

  void _paintRevisionCloud(
    Canvas canvas,
    RenderSceneProjection projection,
    int row,
    AnnotationStyle style,
  ) {
    final p = row * 3;
    final p1 = projection
        .project(RenderScenePoint(
          x: store.revisionClouds.minPoints[p],
          y: store.revisionClouds.minPoints[p + 1],
          z: store.revisionClouds.minPoints[p + 2],
        ))
        .screen;
    final p2 = projection
        .project(RenderScenePoint(
          x: store.revisionClouds.maxPoints[p],
          y: store.revisionClouds.maxPoints[p + 1],
          z: store.revisionClouds.maxPoints[p + 2],
        ))
        .screen;

    final left = math.min(p1.dx, p2.dx);
    final right = math.max(p1.dx, p2.dx);
    final top = math.min(p1.dy, p2.dy);
    final bottom = math.max(p1.dy, p2.dy);

    final width = right - left;
    final height = bottom - top;
    if (width < 8 || height < 8) return;

    final path = Path();
    const step = 20.0;

    void addScallopedSide(Offset from, Offset to, Offset outward) {
      final len = (to - from).distance;
      final count = math.max((len / step).round(), 1);
      final segDelta = (to - from) / count.toDouble();
      var current = from;
      for (var i = 0; i < count; i++) {
        final next = current + segDelta;
        final mid = (current + next) * 0.5;
        final bulge = mid + outward * 7.0;
        path.quadraticBezierTo(bulge.dx, bulge.dy, next.dx, next.dy);
        current = next;
      }
    }

    path.moveTo(left, top);
    addScallopedSide(
        Offset(left, top), Offset(right, top), const Offset(0, -1));
    addScallopedSide(
        Offset(right, top), Offset(right, bottom), const Offset(1, 0));
    addScallopedSide(
        Offset(right, bottom), Offset(left, bottom), const Offset(0, 1));
    addScallopedSide(
        Offset(left, bottom), Offset(left, top), const Offset(-1, 0));
    path.close();

    final cloudFill = Paint()
      ..color = lineColor.withValues(alpha: 0.05)
      ..style = PaintingStyle.fill;
    final cloudStroke = Paint()
      ..color = lineColor
      ..strokeWidth = math.max(style.lineWeight.toDouble() + 0.5, 2.0)
      ..style = PaintingStyle.stroke;

    canvas.drawPath(path, cloudFill);
    canvas.drawPath(path, cloudStroke);

    final comment = store.strings[store.revisionClouds.commentStringIds[row]];
    if (comment.isNotEmpty) {
      _paintLabel(
        canvas,
        Offset(left + 6, top - 12),
        comment,
        style,
        background: true,
        centered: false,
      );
    }
  }

  void _paintLabel(
    Canvas canvas,
    Offset point,
    String value,
    AnnotationStyle style, {
    required bool background,
    bool centered = false,
  }) {
    final fontSize = annotativeScale.computeScreenFontSize(
      styleTextHeightMeters: style.textHeightMeters,
      viewportZoomScale: controller.planCamera.zoom,
      isPaperSpace: isPaperSpace,
    );
    final painter = TextPainter(
      text: TextSpan(
        text: value,
        style: TextStyle(
          color: textColor,
          fontSize: fontSize,
          fontWeight: FontWeight.w500,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 2,
      ellipsis: '…',
    )..layout(maxWidth: 260);
    final origin = centered
        ? point - Offset(painter.width * 0.5, painter.height * 0.5)
        : point + const Offset(5, -5);
    if (background) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(
            origin.dx - 4,
            origin.dy - 2,
            painter.width + 8,
            painter.height + 4,
          ),
          const Radius.circular(4),
        ),
        Paint()..color = tagBackground,
      );
    }
    painter.paint(canvas, origin);
  }

  void _paintBuildingGrids(Canvas canvas, RenderSceneProjection projection) {
    if (!kOrthographicProjectionModes.contains(controller.projectionMode)) return;
    // When Flutter's FallbackRenderScenePainter is active in 2D topDown mode,
    // it already renders building grids, bubbles, and dimension chains.
    // Suppress duplicate overlay rendering to prevent doubled strokes and wasted layout.
    if (controller.projectionMode == RenderSceneProjectionMode.topDown &&
        controller.backend != RenderSceneViewportBackend.native) {
      return;
    }
    final scene = controller.scene;
    if (scene == null) return;
    final grids = scene.effectiveGrids;
    if (grids.isEmpty) return;

    final is3d = controller.projectionMode != RenderSceneProjectionMode.topDown;
    if (is3d) {
      final bounds = scene.bounds;
      final buildingHeight = (bounds.max.z - bounds.min.z).abs();
      final gridZ = bounds.min.z - math.max(2.0, buildingHeight * 0.25);

      final center = RenderScenePoint(
        x: (bounds.min.x + bounds.max.x) * 0.5,
        y: (bounds.min.y + bounds.max.y) * 0.5,
        z: gridZ,
      );
      final pCenter = projection.project(center).screen;
      final pUnit = projection
          .project(RenderScenePoint(x: center.x + 1.0, y: center.y, z: gridZ))
          .screen;
      final pixelsPerMeter = (pUnit - pCenter).distance;

      if (pixelsPerMeter < 6.0) return;
      final fade = ((pixelsPerMeter - 6.0) / 14.0).clamp(0.0, 1.0);
      final radius3d = (pixelsPerMeter * 0.35).clamp(5.0, 15.0);
      final showBubbles = pixelsPerMeter >= 10.0;

      for (final grid in grids) {
        final dx = grid.end.x - grid.start.x;
        final dy = grid.end.y - grid.start.y;
        final len = math.sqrt(dx * dx + dy * dy);
        final ext = len > 1e-4 ? 2.5 / len : 0.0;

        final start3d = RenderScenePoint(
          x: grid.start.x - dx * ext,
          y: grid.start.y - dy * ext,
          z: gridZ,
        );
        final end3d = RenderScenePoint(
          x: grid.end.x + dx * ext,
          y: grid.end.y + dy * ext,
          z: gridZ,
        );

        final startScreen = projection.project(start3d).screen;
        final endScreen = projection.project(end3d).screen;

        ArchitecturalDatumRenderer.drawGridLine(
          canvas: canvas,
          start: startScreen,
          end: endScreen,
          color: const Color(0xFF64748B).withValues(alpha: 0.45 * fade),
          lineWeight: 0.85,
        );

        if (showBubbles) {
          ArchitecturalDatumRenderer.drawGridHead(
            canvas: canvas,
            center: startScreen,
            label: grid.tag,
            strokeColor: const Color(0xFF334155).withValues(alpha: 0.75 * fade),
            textColor: const Color(0xFF0F172A).withValues(alpha: 0.85 * fade),
            backgroundColor: Colors.white.withValues(alpha: 0.85 * fade),
            radius: radius3d,
          );
          ArchitecturalDatumRenderer.drawGridHead(
            canvas: canvas,
            center: endScreen,
            label: grid.tag,
            strokeColor: const Color(0xFF334155).withValues(alpha: 0.75 * fade),
            textColor: const Color(0xFF0F172A).withValues(alpha: 0.85 * fade),
            backgroundColor: Colors.white.withValues(alpha: 0.85 * fade),
            radius: radius3d,
          );
        }
      }
      return;
    }

    final bubbleRadius =
        annotativeScale.computeScreenFontSize(isPaperSpace: isPaperSpace) * 1.05;

    for (final grid in grids) {
      final startScreen = projection.project(grid.start).screen;
      final endScreen = projection.project(grid.end).screen;

      ArchitecturalDatumRenderer.drawGridLine(
        canvas: canvas,
        start: startScreen,
        end: endScreen,
        color: const Color(0xFF64748B).withValues(alpha: 0.75),
        lineWeight: 1.2,
      );

      ArchitecturalDatumRenderer.drawGridHead(
        canvas: canvas,
        center: startScreen,
        label: grid.tag,
        strokeColor: const Color(0xFF334155),
        textColor: const Color(0xFF0F172A),
        radius: bubbleRadius.clamp(12.0, 24.0),
      );
      ArchitecturalDatumRenderer.drawGridHead(
        canvas: canvas,
        center: endScreen,
        label: grid.tag,
        strokeColor: const Color(0xFF334155),
        textColor: const Color(0xFF0F172A),
        radius: bubbleRadius.clamp(12.0, 24.0),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _AnnotationPainter oldDelegate) =>
      oldDelegate.store != store ||
      oldDelegate.plan.viewId != plan.viewId ||
      oldDelegate.selectedAnnotationId != selectedAnnotationId ||
      oldDelegate.annotativeScale != annotativeScale ||
      oldDelegate.isPaperSpace != isPaperSpace ||
      oldDelegate.lineColor != lineColor ||
      oldDelegate.textColor != textColor ||
      oldDelegate.tagBackground != tagBackground ||
      oldDelegate.selectionColor != selectionColor ||
      oldDelegate.controller.planCamera != controller.planCamera ||
      oldDelegate.controller.camera != controller.camera ||
      oldDelegate.controller.projectionMode != controller.projectionMode;
}
