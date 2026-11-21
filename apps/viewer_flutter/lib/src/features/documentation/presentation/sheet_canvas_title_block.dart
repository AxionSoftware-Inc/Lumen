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
                            color: Color(0xFF0284C7),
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
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: <Widget>[
                              Text(
                                sheet.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF0F172A),
                                ),
                              ),
                              const SizedBox(height: 2),
                              const Text(
                                'Tahrirlash',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 7.5,
                                  fontWeight: FontWeight.w500,
                                  color: Color(0xFF2563EB),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(
                            border: Border.all(color: const Color(0xFF0F172A), width: 1.2),
                            borderRadius: BorderRadius.circular(3),
                          ),
                          child: Text(
                            sheet.number,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.5,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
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
  if (reference.kind == SheetViewKind.floorPlan) {
    return scene.filteredByLevel(reference.levelId);
  }
  return scene;
}

RenderScenePlanCameraState _fitPlanCamera(
  RenderSceneBounds bounds,
  RenderSceneProjectionMode mode,
  Size size, {
  String scale = 'Fit',
  double? paperPixelsPerMm,
  double panX = 0.0,
  double panY = 0.0,
}) {
  final descriptor = mode.planarDescriptor;
  if (descriptor == null) {
    return RenderScenePlanCameraState(center: bounds.center, zoom: 1);
  }
  final width = math.max(descriptor.boundsWidth(bounds), 0.25);
  final height = math.max(descriptor.boundsHeight(bounds), 0.25);
  final usableWidth = math.max(size.width - 20, 1);
  final usableHeight = math.max(size.height - 20, 1);
  final fitZoom = math.min(usableWidth / width, usableHeight / height);

  var zoom = fitZoom;
  if (scale.startsWith('1:') && paperPixelsPerMm != null && paperPixelsPerMm > 0) {
    final denom = int.tryParse(scale.substring(2).trim());
    if (denom != null && denom > 0) {
      zoom = (1000.0 / denom) * paperPixelsPerMm;
    }
  }

  return RenderScenePlanCameraState(
    center: RenderScenePoint(
      x: bounds.center.x + panX,
      y: bounds.center.y + panY,
      z: bounds.center.z,
    ),
    zoom: zoom,
  );
}
