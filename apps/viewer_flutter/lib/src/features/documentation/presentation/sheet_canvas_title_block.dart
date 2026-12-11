part of 'sheet_canvas.dart';

class _SheetTitleBlock extends StatelessWidget {
  const _SheetTitleBlock({
    required this.sheet,
    required this.width,
    this.onTap,
  });

  final ProjectSheet sheet;
  final double width;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    const lineColor = Color(0xFF111827);
    const labelStyle = TextStyle(
      fontSize: 6.0,
      fontWeight: FontWeight.w700,
      letterSpacing: 0.4,
      color: Color(0xFF64748B),
    );
    const valueStyle = TextStyle(
      fontSize: 7.5,
      fontWeight: FontWeight.w600,
      color: Color(0xFF0F172A),
    );
    final dateStr =
        sheet.date.isEmpty ? DateTime.now().year.toString() : sheet.date;

    return Positioned(
      top: 10,
      right: 10,
      bottom: 10,
      width: width,
      child: RepaintBoundary(
        child: Material(
          color: Colors.white,
          child: InkWell(
            onTap: onTap,
            child: Container(
              decoration: const BoxDecoration(
                border: Border(
                  left: BorderSide(color: lineColor, width: 1.3),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  // 1. Brand / Studio Header (Revit top title block cell)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                    decoration: const BoxDecoration(
                      border: Border(bottom: BorderSide(color: lineColor, width: 1.0)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            Container(
                              width: 12,
                              height: 12,
                              decoration: BoxDecoration(
                                border: Border.all(color: lineColor, width: 1.2),
                              ),
                              alignment: Alignment.center,
                              child: const Text(
                                'K',
                                style: TextStyle(
                                  fontSize: 7.5,
                                  fontWeight: FontWeight.w900,
                                  color: lineColor,
                                ),
                              ),
                            ),
                            const SizedBox(width: 5),
                            const Expanded(
                              child: Text(
                                'KANSO',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 1.2,
                                  color: lineColor,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        const Text(
                          'BIM DOCUMENTATION',
                          style: TextStyle(
                            fontSize: 5.5,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 0.6,
                            color: Color(0xFF64748B),
                          ),
                        ),
                      ],
                    ),
                  ),
                  // 2. Consultant / Credits Boxes
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
                    decoration: const BoxDecoration(
                      border: Border(bottom: BorderSide(color: lineColor, width: 0.8)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Text('DRAWN BY', style: labelStyle),
                        Text(
                          sheet.designer,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: valueStyle,
                        ),
                        const SizedBox(height: 3),
                        const Text('CHECKED BY', style: labelStyle),
                        Text(
                          sheet.checker,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: valueStyle,
                        ),
                        const SizedBox(height: 3),
                        const Text('FORMAT', style: labelStyle),
                        Text(
                          sheet.formatLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: valueStyle,
                        ),
                      ],
                    ),
                  ),
                  // 3. Revit-style Revisions Schedule Table
                  Expanded(
                    child: Container(
                      decoration: const BoxDecoration(
                        border: Border(bottom: BorderSide(color: lineColor, width: 1.0)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2.5),
                            decoration: const BoxDecoration(
                              color: Color(0xFFF8FAFC),
                              border: Border(bottom: BorderSide(color: lineColor, width: 0.8)),
                            ),
                            child: const Row(
                              children: <Widget>[
                                SizedBox(width: 18, child: Text('No.', style: labelStyle)),
                                Expanded(child: Text('Description', style: labelStyle)),
                                SizedBox(width: 28, child: Text('Date', style: labelStyle)),
                              ],
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                            decoration: const BoxDecoration(
                              border: Border(bottom: BorderSide(color: Color(0xFFCBD5E1), width: 0.6)),
                            ),
                            child: Row(
                              children: <Widget>[
                                SizedBox(
                                  width: 18,
                                  child: Text(
                                    sheet.revision,
                                    style: const TextStyle(fontSize: 6.5, color: lineColor),
                                  ),
                                ),
                                const Expanded(
                                  child: Text(
                                    'Issued',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 6.5, color: lineColor),
                                  ),
                                ),
                                SizedBox(
                                  width: 28,
                                  child: Text(
                                    dateStr,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 6.0, color: Color(0xFF475569)),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          for (var i = 0; i < 6; i++)
                            Expanded(
                              child: Container(
                                decoration: const BoxDecoration(
                                  border: Border(
                                    bottom: BorderSide(color: Color(0xFFE2E8F0), width: 0.5),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  // 4. Project Name
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
                    decoration: const BoxDecoration(
                      border: Border(bottom: BorderSide(color: lineColor, width: 0.8)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Text('PROJECT', style: labelStyle),
                        const SizedBox(height: 1),
                        Text(
                          sheet.projectName.toUpperCase(),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 8.5,
                            fontWeight: FontWeight.w800,
                            color: lineColor,
                          ),
                        ),
                      ],
                    ),
                  ),
                  // 5. Sheet Name
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
                    decoration: const BoxDecoration(
                      border: Border(bottom: BorderSide(color: lineColor, width: 0.8)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Text('SHEET NAME', style: labelStyle),
                        const SizedBox(height: 1),
                        Text(
                          sheet.title.toUpperCase(),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 8.0,
                            fontWeight: FontWeight.w700,
                            color: lineColor,
                          ),
                        ),
                      ],
                    ),
                  ),
                  // 6. Sheet Number Cell (Bottom-Right Revit box)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                    color: const Color(0xFFF8FAFC),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: <Widget>[
                        const Text('SHEET NUMBER', style: labelStyle),
                        const SizedBox(height: 2),
                        Text(
                          sheet.number,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 0.5,
                            color: lineColor,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

RenderScene _sceneForReference(
  RenderScene scene,
  SheetViewReference reference,
) {
  final level = reference.levelId != null
      ? scene.levelById(reference.levelId)
      : null;
  final crop = reference.cropBounds;
  if (level == null && crop == null) {
    return scene;
  }

  final cutMinZ = level != null ? level.elevationMeters - 1.5 : -1e9;
  final cutMaxZ = level != null ? level.elevationMeters + 3.2 : 1e9;
  const cropMargin = 1.5;

  final filteredObjects = scene.objects.where((obj) {
    if (crop != null && crop.isFinite && obj.bounds.isFinite) {
      if (obj.bounds.max.x < crop.min.x - cropMargin ||
          obj.bounds.min.x > crop.max.x + cropMargin ||
          obj.bounds.max.y < crop.min.y - cropMargin ||
          obj.bounds.min.y > crop.max.y + cropMargin) {
        return false;
      }
    }
    if (level != null && reference.kind == SheetViewKind.floorPlan) {
      if (obj.levelId == level.levelId) return true;
      if (obj.bounds.isFinite) {
        return obj.bounds.max.z >= cutMinZ && obj.bounds.min.z <= cutMaxZ;
      }
      return obj.levelId == null;
    }
    return true;
  }).toList(growable: false);

  if (filteredObjects.isEmpty) {
    return scene;
  }
  return scene.copyWith(
    objects: filteredObjects,
    objectCount: filteredObjects.length,
  );
}

RenderScenePlanCameraState _fitPlanCamera(
  RenderSceneBounds sceneBounds,
  RenderSceneProjectionMode mode,
  Size size, {
  RenderSceneBounds? cropBounds,
  String scale = 'Fit',
  double? paperPixelsPerMm,
  double panX = 0.0,
  double panY = 0.0,
}) {
  final bounds =
      (cropBounds != null && cropBounds.isFinite) ? cropBounds : sceneBounds;
  final descriptor = mode.planarDescriptor;
  if (descriptor == null) {
    return RenderScenePlanCameraState(center: bounds.center, zoom: 1);
  }
  final rawWidth = descriptor.boundsWidth(bounds);
  final rawHeight = descriptor.boundsHeight(bounds);
  // For elevations/sections, account for datum level extension lines & bubbles so they are never clipped
  final extraHorizontal =
      mode.isElevation ? ((rawWidth * 0.15).clamp(2.5, 8.0) * 2.0) : 0.0;
  final width = math.max(rawWidth + extraHorizontal, 0.25);
  final height = math.max(rawHeight, 0.25);

  final padX = math.max(16.0, size.width * 0.05);
  final padY = math.max(16.0, size.height * 0.05);
  final usableWidth = math.max(size.width - padX * 2, 1);
  final usableHeight = math.max(size.height - padY * 2, 1);
  final fitZoom = math.min(usableWidth / width, usableHeight / height);

  var zoom = fitZoom;
  if (scale.startsWith('1:') && paperPixelsPerMm != null && paperPixelsPerMm > 0) {
    final denom = int.tryParse(scale.substring(2).trim());
    if (denom != null && denom > 0) {
      final metricZoom = (1000.0 / denom) * paperPixelsPerMm;
      // If the metric zoom would severely clip the drawing inside this viewport box,
      // gracefully fit it so the user never sees a cut-off drawing!
      zoom = math.min(metricZoom, fitZoom);
    }
  }

  // Correctly apply pan in planar coordinates along horizontal and vertical axes
  final center = descriptor.pointOnPlane(
    bounds: bounds,
    horizontalValue: descriptor.axisValue(bounds.center, descriptor.horizontalAxis) + panX,
    verticalValue: descriptor.axisValue(bounds.center, descriptor.verticalAxis) + panY,
  );

  return RenderScenePlanCameraState(
    center: center,
    zoom: zoom,
  );
}
