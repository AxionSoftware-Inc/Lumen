part of 'sheet_canvas.dart';

class _SheetTitleBlock extends StatelessWidget {
  const _SheetTitleBlock({
    required this.sheet,
    this.onTap,
  });

  final ProjectSheet sheet;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final border = Border.all(color: const Color(0xFF111827), width: 1.2);
    const dividerColor = Color(0xFF111827);

    return Positioned(
      left: 10,
      right: 10,
      bottom: 10,
      height: 56,
      child: RepaintBoundary(
        child: Material(
          color: Colors.white,
          child: InkWell(
          onTap: onTap,
          child: Container(
            decoration: BoxDecoration(border: border),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                // Organization & Project block
                Expanded(
                  flex: 5,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: <Widget>[
                        Text(
                          sheet.projectName.toUpperCase(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.8,
                            color: Color(0xFF0F172A),
                          ),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          'Rev: ${sheet.revision} · Sana: ${sheet.date.isEmpty ? DateTime.now().year.toString() : sheet.date}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 8, color: Color(0xFF475569)),
                        ),
                      ],
                    ),
                  ),
                ),
                // Designer / Engineer credits block
                Container(
                  width: 1,
                  color: dividerColor,
                ),
                Expanded(
                  flex: 4,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: <Widget>[
                        Text(
                          'Chizdi: ${sheet.designer}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 8.5, color: Color(0xFF1E293B)),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          'Tekshirdi: ${sheet.checker}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 8.5, color: Color(0xFF1E293B)),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          'Format: ${sheet.formatLabel}',
                          style: const TextStyle(
                            fontSize: 7.5,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF475569),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                // Sheet title & Sheet number block
                Container(
                  width: 1,
                  color: dividerColor,
                ),
                Expanded(
                  flex: 4,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: <Widget>[
                              const Text(
                                'SHEET NAME',
                                style: TextStyle(
                                  fontSize: 6.5,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 0.6,
                                  color: Color(0xFF64748B),
                                ),
                              ),
                              const SizedBox(height: 1),
                              Text(
                                sheet.title.toUpperCase(),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF0F172A),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      Container(
                        width: 1,
                        color: dividerColor,
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: <Widget>[
                            const Text(
                              'SHEET NO.',
                              style: TextStyle(
                                fontSize: 6.5,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.6,
                                color: Color(0xFF64748B),
                              ),
                            ),
                            Text(
                              sheet.number,
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.4,
                                color: Color(0xFF0F172A),
                              ),
                            ),
                          ],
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
