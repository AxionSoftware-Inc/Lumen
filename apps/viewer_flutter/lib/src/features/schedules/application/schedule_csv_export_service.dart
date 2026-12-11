import '../../../core/application/render_scene/render_scene_models.dart';
import '../domain/project_schedule_kind.dart';
import 'schedule_table_data.dart';

/// Platform-neutral boundary for exporting a generated schedule document.
///
/// The schedule feature owns the CSV content and use-case. File pickers,
/// Android document providers and desktop filesystem details stay below this
/// port in infrastructure.
abstract interface class ScheduleCsvExportPort {
  Future<String?> saveTextFile({
    required String suggestedName,
    required String contents,
  });
}

final class ScheduleCsvExportService {
  const ScheduleCsvExportService(this._exportPort);

  final ScheduleCsvExportPort _exportPort;

  Future<String?> exportTable(
    ScheduleTableData table, {
    required ProjectScheduleKind kind,
  }) {
    final lines = [table.headers, ...table.rows]
        .map((row) => row.map(_csvCell).join(','));
    return _exportPort.saveTextFile(
      suggestedName: switch (kind) {
        ProjectScheduleKind.rooms => 'room_schedule.csv',
        ProjectScheduleKind.quantities => 'quantity_takeoff.csv',
        ProjectScheduleKind.doors => 'door_schedule.csv',
        ProjectScheduleKind.windows => 'window_schedule.csv',
        ProjectScheduleKind.walls => 'wall_schedule.csv',
      },
      contents: '${lines.join('\r\n')}\r\n',
    );
  }

  Future<String?> export({
    required RenderScene scene,
    required ProjectScheduleKind kind,
    Set<int>? excludedElementIds,
    Set<int>? includedElementIds,
    int? filterLevelId,
  }) =>
      exportTable(
        resolveScheduleTableData(
          scene,
          kind,
          excludedElementIds: excludedElementIds,
          includedElementIds: includedElementIds,
          filterLevelId: filterLevelId,
        ),
        kind: kind,
      );
}

String _csvCell(String value) => '"${value.replaceAll('"', '""')}"';
