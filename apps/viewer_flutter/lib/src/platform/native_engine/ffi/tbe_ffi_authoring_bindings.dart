part of 'tbe_ffi.dart';

typedef _SetBeamColumnJoinNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Uint64,
  ffi.Uint64,
  ffi.Int32,
);
typedef _SetBeamColumnJoinDart = int Function(
  ffi.Pointer<ffi.Void>,
  int,
  int,
  int,
);
typedef _CreateBeamNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Uint64,
  TbeVec2,
  TbeVec2,
  ffi.Double,
  ffi.Double,
  ffi.Uint64,
  ffi.Double,
  ffi.Int32,
  ffi.Pointer<ffi.Uint64>,
);
typedef _CreateBeamDart = int Function(
  ffi.Pointer<ffi.Void>,
  int,
  TbeVec2,
  TbeVec2,
  double,
  double,
  int,
  double,
  int,
  ffi.Pointer<ffi.Uint64>,
);
typedef _UpdateColumnNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Uint64,
  ffi.Double,
  ffi.Double,
  ffi.Double,
  ffi.Uint64,
);
typedef _UpdateColumnDart = int Function(
  ffi.Pointer<ffi.Void>,
  int,
  double,
  double,
  double,
  int,
);
typedef _UpdateBeamNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Uint64,
  TbeVec2,
  TbeVec2,
  ffi.Double,
  ffi.Double,
  ffi.Double,
  ffi.Int32,
  ffi.Uint64,
);
typedef _UpdateBeamDart = int Function(
  ffi.Pointer<ffi.Void>,
  int,
  TbeVec2,
  TbeVec2,
  double,
  double,
  double,
  int,
  int,
);
typedef _SetBeamElevationOffsetNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Uint64,
  ffi.Double,
);
typedef _SetBeamElevationOffsetDart = int Function(
  ffi.Pointer<ffi.Void>,
  int,
  double,
);
typedef _SetBeamCutbacksNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Uint64,
  ffi.Double,
  ffi.Double,
);
typedef _SetBeamCutbacksDart = int Function(
  ffi.Pointer<ffi.Void>,
  int,
  double,
  double,
);
typedef _SetBeamVerticalJustificationNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Uint64,
  ffi.Int32,
);
typedef _SetBeamVerticalJustificationDart = int Function(
  ffi.Pointer<ffi.Void>,
  int,
  int,
);
typedef _CreateWallNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<Utf8>,
  ffi.Uint64,
  TbeVec2,
  TbeVec2,
  ffi.Double,
  ffi.Double,
  ffi.Pointer<ffi.Uint64>,
);
typedef _CreateWallDart = int Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<Utf8>,
  int,
  TbeVec2,
  TbeVec2,
  double,
  double,
  ffi.Pointer<ffi.Uint64>,
);
typedef _CreateCurvedWallNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<Utf8>,
  ffi.Uint64,
  TbeVec2,
  TbeVec2,
  TbeVec2,
  ffi.Double,
  ffi.Double,
  ffi.Double,
  ffi.Double,
  ffi.Double,
  ffi.Pointer<ffi.Uint64>,
);
typedef _CreateCurvedWallDart = int Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<Utf8>,
  int,
  TbeVec2,
  TbeVec2,
  TbeVec2,
  double,
  double,
  double,
  double,
  double,
  ffi.Pointer<ffi.Uint64>,
);
typedef _CreateStairNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Uint64,
  ffi.Uint64,
  TbeVec2,
  TbeVec2,
  ffi.Double,
  ffi.Double,
  ffi.Double,
  ffi.Int32,
  ffi.Int32,
  ffi.Pointer<ffi.Uint64>,
);
typedef _CreateStairDart = int Function(
  ffi.Pointer<ffi.Void>,
  int,
  int,
  TbeVec2,
  TbeVec2,
  double,
  double,
  double,
  int,
  int,
  ffi.Pointer<ffi.Uint64>,
);
typedef _CreateStairLayoutNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Uint64,
  ffi.Uint64,
  ffi.Pointer<TbeVec2>,
  ffi.Size,
  ffi.Double,
  ffi.Double,
  ffi.Int32,
  ffi.Int32,
  ffi.Double,
  ffi.Int32,
  ffi.Int32,
  ffi.Pointer<ffi.Uint64>,
);
typedef _CreateStairLayoutDart = int Function(
  ffi.Pointer<ffi.Void>,
  int,
  int,
  ffi.Pointer<TbeVec2>,
  int,
  double,
  double,
  int,
  int,
  double,
  int,
  int,
  ffi.Pointer<ffi.Uint64>,
);
typedef _UpdateStairLayoutNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Uint64,
  ffi.Pointer<TbeVec2>,
  ffi.Size,
  ffi.Double,
  ffi.Double,
  ffi.Int32,
  ffi.Int32,
);
typedef _UpdateStairLayoutDart = int Function(
  ffi.Pointer<ffi.Void>,
  int,
  ffi.Pointer<TbeVec2>,
  int,
  double,
  double,
  int,
  int,
);
typedef _CreateDoorNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<Utf8>,
  ffi.Uint64,
  ffi.Double,
  ffi.Double,
  ffi.Double,
  ffi.Pointer<ffi.Uint64>,
);
typedef _CreateDoorDart = int Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<Utf8>,
  int,
  double,
  double,
  double,
  ffi.Pointer<ffi.Uint64>,
);
typedef _CreateWindowNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<Utf8>,
  ffi.Uint64,
  ffi.Double,
  ffi.Double,
  ffi.Double,
  ffi.Double,
  ffi.Pointer<ffi.Uint64>,
);
typedef _CreateWindowDart = int Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<Utf8>,
  int,
  double,
  double,
  double,
  double,
  ffi.Pointer<ffi.Uint64>,
);
typedef _CreateColumnNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Uint64,
  TbeVec2,
  ffi.Double,
  ffi.Double,
  ffi.Double,
  ffi.Uint64,
  ffi.Pointer<ffi.Uint64>,
);
typedef _CreateColumnDart = int Function(
  ffi.Pointer<ffi.Void>,
  int,
  TbeVec2,
  double,
  double,
  double,
  int,
  ffi.Pointer<ffi.Uint64>,
);
typedef _CreateProxyNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<Utf8>,
  ffi.Uint64,
  TbeVec2,
  ffi.Double,
  ffi.Double,
  ffi.Double,
  ffi.Pointer<TbeVec3>,
  ffi.Size,
  ffi.Pointer<ffi.Uint32>,
  ffi.Size,
  ffi.Pointer<ffi.Uint64>,
);
typedef _CreateProxyDart = int Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<Utf8>,
  int,
  TbeVec2,
  double,
  double,
  double,
  ffi.Pointer<TbeVec3>,
  int,
  ffi.Pointer<ffi.Uint32>,
  int,
  ffi.Pointer<ffi.Uint64>,
);
typedef _SetOpeningLevelLockNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Uint64,
  ffi.Int32,
);
typedef _SetOpeningLevelLockDart = int Function(
  ffi.Pointer<ffi.Void>,
  int,
  int,
);
typedef _SetOpeningLevelNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Uint64,
  ffi.Uint64,
);
typedef _SetOpeningLevelDart = int Function(
  ffi.Pointer<ffi.Void>,
  int,
  int,
);
typedef _SetRoofLevelNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Uint64,
  ffi.Uint64,
);
typedef _SetRoofLevelDart = int Function(
  ffi.Pointer<ffi.Void>,
  int,
  int,
);
typedef _SetOpeningLevelConstraintNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Uint64,
  ffi.Uint64,
  ffi.Double,
);
typedef _SetOpeningLevelConstraintDart = int Function(
  ffi.Pointer<ffi.Void>,
  int,
  int,
  double,
);
typedef _MoveHostedOpeningNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Uint64,
  ffi.Double,
);
typedef _MoveHostedOpeningDart = int Function(
  ffi.Pointer<ffi.Void>,
  int,
  double,
);
typedef _ResizeDoorNative = ffi.Int32 Function(
    ffi.Pointer<ffi.Void>, ffi.Uint64, ffi.Double, ffi.Double);
typedef _ResizeDoorDart = int Function(
    ffi.Pointer<ffi.Void>, int, double, double);
typedef _ResizeWindowNative = ffi.Int32 Function(
    ffi.Pointer<ffi.Void>, ffi.Uint64, ffi.Double, ffi.Double, ffi.Double);
typedef _ResizeWindowDart = int Function(
    ffi.Pointer<ffi.Void>, int, double, double, double);
typedef _UpdateHostedOpeningNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Uint64,
  ffi.Double,
  ffi.Double,
  ffi.Double,
  ffi.Double,
);
typedef _UpdateHostedOpeningDart = int Function(
  ffi.Pointer<ffi.Void>,
  int,
  double,
  double,
  double,
  double,
);
typedef _CreateProfileNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Int32,
  ffi.Int32,
  ffi.Uint64,
  ffi.Pointer<TbeVec2>,
  ffi.Size,
  ffi.Pointer<ffi.Uint64>,
  ffi.Size,
  ffi.Int32,
  ffi.Double,
  ffi.Double,
  ffi.Double,
  ffi.Uint64,
  ffi.Uint64,
  ffi.Int32,
  ffi.Pointer<ffi.Uint64>,
  ffi.Pointer<ffi.Uint64>,
);
typedef _CreateFloorSystemForRoomNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Uint64,
  ffi.Uint64,
  ffi.Pointer<ffi.Uint64>,
);
typedef _CreateFloorSystemForRoomDart = int Function(
  ffi.Pointer<ffi.Void>,
  int,
  int,
  ffi.Pointer<ffi.Uint64>,
);
typedef _CreateCeilingSystemForRoomNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Uint64,
  ffi.Uint64,
  ffi.Double,
  ffi.Pointer<ffi.Uint64>,
);
typedef _CreateCeilingSystemForRoomDart = int Function(
  ffi.Pointer<ffi.Void>,
  int,
  int,
  double,
  ffi.Pointer<ffi.Uint64>,
);
typedef _DetectRoomsNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<ffi.Uint64>,
);
typedef _DetectRoomsDart = int Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<ffi.Uint64>,
);
typedef _DeleteElementNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Uint64,
);
typedef _DeleteElementDart = int Function(
  ffi.Pointer<ffi.Void>,
  int,
);
typedef _VoidMutationNative = ffi.Int32 Function(ffi.Pointer<ffi.Void>);
typedef _VoidMutationDart = int Function(ffi.Pointer<ffi.Void>);
typedef _HistoryCountsNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<ffi.Uint64>,
  ffi.Pointer<ffi.Uint64>,
);
typedef _HistoryCountsDart = int Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<ffi.Uint64>,
  ffi.Pointer<ffi.Uint64>,
);
typedef _CreateProfileDart = int Function(
  ffi.Pointer<ffi.Void>,
  int,
  int,
  int,
  ffi.Pointer<TbeVec2>,
  int,
  ffi.Pointer<ffi.Uint64>,
  int,
  int,
  double,
  double,
  double,
  int,
  int,
  int,
  ffi.Pointer<ffi.Uint64>,
  ffi.Pointer<ffi.Uint64>,
);
typedef _ProjectExportPathNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<Utf8>,
);
typedef _ProjectExportPathDart = int Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<Utf8>,
);
typedef _ProjectImportPackageNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<Utf8>,
  ffi.Int32,
);
typedef _ProjectImportPackageDart = int Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<Utf8>,
  int,
);
typedef _BimCacheNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<Utf8>,
  ffi.Pointer<Utf8>,
  ffi.Pointer<TbeBimCacheStats>,
);
typedef _BimCacheDart = int Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<Utf8>,
  ffi.Pointer<Utf8>,
  ffi.Pointer<TbeBimCacheStats>,
);
typedef _ProjectUnitSettingsSetterNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<Utf8>,
  ffi.Pointer<Utf8>,
  ffi.Pointer<Utf8>,
);
typedef _ProjectUnitSettingsSetterDart = int Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<Utf8>,
  ffi.Pointer<Utf8>,
  ffi.Pointer<Utf8>,
);
typedef _ValidateNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<TbeValidationSummary>,
);
typedef _ValidateDart = int Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<TbeValidationSummary>,
);
typedef _ScheduleNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<TbeScheduleSummary>,
);
typedef _ScheduleDart = int Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<TbeScheduleSummary>,
);
typedef _HitTestCandidatesNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Uint64,
  TbeVec2,
  ffi.Double,
  ffi.Pointer<TbeHitTestCandidatesResult>,
);
typedef _HitTestCandidatesDart = int Function(
  ffi.Pointer<ffi.Void>,
  int,
  TbeVec2,
  double,
  ffi.Pointer<TbeHitTestCandidatesResult>,
);
typedef _QueryRectNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Uint64,
  TbeRect2,
  ffi.Pointer<TbeElementIdListResult>,
);
typedef _QueryRectDart = int Function(
  ffi.Pointer<ffi.Void>,
  int,
  TbeRect2,
  ffi.Pointer<TbeElementIdListResult>,
);
typedef _SchemaVersionNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<ffi.Int32>,
);
typedef _SchemaVersionDart = int Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<ffi.Int32>,
);
typedef _LastErrorNative = ffi.Pointer<Utf8> Function(ffi.Pointer<ffi.Void>);
typedef _LastErrorDart = ffi.Pointer<Utf8> Function(ffi.Pointer<ffi.Void>);
typedef _FreeStringNative = ffi.Void Function(ffi.Pointer<Utf8>);
typedef _FreeStringDart = void Function(ffi.Pointer<Utf8>);
typedef _FreeMemoryNative = ffi.Void Function(ffi.Pointer<ffi.Void>);
typedef _FreeMemoryDart = void Function(ffi.Pointer<ffi.Void>);
