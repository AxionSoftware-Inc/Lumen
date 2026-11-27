import 'package:flutter/material.dart';

import '../../../../core/application/render_scene/render_scene_models.dart';
import '../../application/render_scene_estimator.dart';
import '../../application/schedule_csv_export_service.dart';
import '../quantity_schedule_dialog.dart';

Future<void> exportProjectScheduleCsv(
  BuildContext context, {
  required RenderScene scene,
  required ProjectScheduleKind kind,
  required ScheduleCsvExportService service,
  Set<int>? excludedElementIds,
  Set<int>? includedElementIds,
  int? filterLevelId,
  RenderSceneEstimateCatalog? catalog,
}) async {
  try {
    final location = await service.export(
      scene: scene,
      kind: kind,
      excludedElementIds: excludedElementIds,
      includedElementIds: includedElementIds,
      filterLevelId: filterLevelId,
      catalog: catalog,
    );
    if (location == null) return;
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('CSV eksport muvaffaqiyatli saqlandi: $location'),
        ),
      );
    }
  } catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('CSV eksportida xatolik: $error')),
      );
    }
  }
}

class QuantityScheduleDialog extends StatelessWidget {
  const QuantityScheduleDialog({
    super.key,
    required this.scene,
    required this.kind,
    this.selectedElementIds = const <int>{},
  });

  final RenderScene scene;
  final ProjectScheduleKind kind;
  final Set<int> selectedElementIds;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: SizedBox(
          width: 960,
          height: 640,
          child: Column(
            children: <Widget>[
              Expanded(
                child: QuantityScheduleWorkspace(
                  scene: scene,
                  kind: kind,
                  selectedElementIds: selectedElementIds,
                  csvExportService: const ScheduleCsvExportService(
                    _DummyScheduleCsvExportPort(),
                  ),
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                color: Theme.of(context).colorScheme.surfaceContainerLow,
                alignment: Alignment.centerRight,
                child: FilledButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Yopish'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

final class _DummyScheduleCsvExportPort implements ScheduleCsvExportPort {
  const _DummyScheduleCsvExportPort();

  @override
  Future<String?> saveTextFile({
    required String suggestedName,
    required String contents,
  }) async {
    return suggestedName;
  }
}
