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
    return Positioned(
      left: 8,
      right: 8,
      bottom: 8,
      height: 52,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const Expanded(
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border.fromBorderSide(
                  BorderSide(color: Color(0xFF111827)),
                ),
              ),
              child: Padding(
                padding: EdgeInsets.all(6),
                child: Align(
                  alignment: Alignment.bottomLeft,
                  child: Text(
                    'ARVELA · PROJECT DOCUMENTATION',
                    style: TextStyle(fontSize: 8, letterSpacing: 0.5),
                  ),
                ),
              ),
            ),
          ),
          SizedBox(
            width: 170,
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: onTap,
                child: DecoratedBox(
                  decoration: const BoxDecoration(
                    border: Border(
                      top: BorderSide(color: Color(0xFF111827)),
                      right: BorderSide(color: Color(0xFF111827)),
                      bottom: BorderSide(color: Color(0xFF111827)),
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                sheet.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 9,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const Text(
                                'Tahrirlash',
                                style: TextStyle(
                                  fontSize: 7,
                                  color: Color(0xFF2563EB),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          sheet.number,
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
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
  Size size,
) {
  final descriptor = mode.planarDescriptor;
  if (descriptor == null) {
    return RenderScenePlanCameraState(center: bounds.center, zoom: 1);
  }
  final width = math.max(descriptor.boundsWidth(bounds), 0.25);
  final height = math.max(descriptor.boundsHeight(bounds), 0.25);
  final usableWidth = math.max(size.width - 20, 1);
  final usableHeight = math.max(size.height - 20, 1);
  return RenderScenePlanCameraState(
    center: bounds.center,
    zoom: math.min(usableWidth / width, usableHeight / height),
  );
}
