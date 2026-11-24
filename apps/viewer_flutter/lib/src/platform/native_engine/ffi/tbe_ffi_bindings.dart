part of 'tbe_ffi.dart';

typedef _EngineCreateNative = ffi.Pointer<ffi.Void> Function();
typedef _EngineCreateDart = ffi.Pointer<ffi.Void> Function();
typedef _EngineDestroyNative = ffi.Void Function(ffi.Pointer<ffi.Void>);
typedef _EngineDestroyDart = void Function(ffi.Pointer<ffi.Void>);
typedef _StringGetterNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<ffi.Pointer<Utf8>>,
);
typedef _StringGetterDart = int Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<ffi.Pointer<Utf8>>,
);
typedef _NearbyRenderSceneNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Uint64,
  ffi.Int32,
  ffi.Pointer<ffi.Pointer<Utf8>>,
);
typedef _NearbyRenderSceneDart = int Function(
  ffi.Pointer<ffi.Void>,
  int,
  int,
  ffi.Pointer<ffi.Pointer<Utf8>>,
);
typedef _PrimaryRenderSceneNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Uint64,
  ffi.Pointer<ffi.Pointer<Utf8>>,
);
typedef _PrimaryRenderSceneDart = int Function(
  ffi.Pointer<ffi.Void>,
  int,
  ffi.Pointer<ffi.Pointer<Utf8>>,
);
typedef _OpeningsRenderSceneNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Uint64,
  ffi.Pointer<ffi.Pointer<Utf8>>,
);
typedef _OpeningsRenderSceneDart = int Function(
  ffi.Pointer<ffi.Void>,
  int,
  ffi.Pointer<ffi.Pointer<Utf8>>,
);
typedef _BinaryGetterNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<ffi.Pointer<ffi.Uint8>>,
  ffi.Pointer<ffi.Uint64>,
);
typedef _BinaryGetterDart = int Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<ffi.Pointer<ffi.Uint8>>,
  ffi.Pointer<ffi.Uint64>,
);
typedef _LevelBinaryRenderSceneNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Uint64,
  ffi.Pointer<ffi.Pointer<ffi.Uint8>>,
  ffi.Pointer<ffi.Uint64>,
);
typedef _LevelBinaryRenderSceneDart = int Function(
  ffi.Pointer<ffi.Void>,
  int,
  ffi.Pointer<ffi.Pointer<ffi.Uint8>>,
  ffi.Pointer<ffi.Uint64>,
);
typedef _NearbyBinaryRenderSceneNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Uint64,
  ffi.Int32,
  ffi.Pointer<ffi.Pointer<ffi.Uint8>>,
  ffi.Pointer<ffi.Uint64>,
);
typedef _NearbyBinaryRenderSceneDart = int Function(
  ffi.Pointer<ffi.Void>,
  int,
  int,
  ffi.Pointer<ffi.Pointer<ffi.Uint8>>,
  ffi.Pointer<ffi.Uint64>,
);
typedef _SectionRenderSceneNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  TbeVec2,
  TbeVec2,
  ffi.Pointer<ffi.Pointer<Utf8>>,
);
typedef _SectionRenderSceneDart = int Function(
  ffi.Pointer<ffi.Void>,
  TbeVec2,
  TbeVec2,
  ffi.Pointer<ffi.Pointer<Utf8>>,
);
typedef _SetIntOptionNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Int32,
);
typedef _SetIntOptionDart = int Function(ffi.Pointer<ffi.Void>, int);
typedef _CreateResidentialTemplateNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Int32,
  ffi.Int32,
  ffi.Pointer<ffi.Uint64>,
);
typedef _CreateResidentialTemplateDart = int Function(
  ffi.Pointer<ffi.Void>,
  int,
  int,
  ffi.Pointer<ffi.Uint64>,
);
typedef _CreateShowcaseTemplateNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Int32,
  ffi.Pointer<ffi.Uint64>,
);
typedef _CreateShowcaseTemplateDart = int Function(
  ffi.Pointer<ffi.Void>,
  int,
  ffi.Pointer<ffi.Uint64>,
);
typedef _ProjectLoadJsonNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<Utf8>,
);
typedef _ProjectLoadJsonDart = int Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<Utf8>,
);
typedef _ProjectLoadBinaryNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<ffi.Uint8>,
  ffi.Size,
);
typedef _ProjectLoadBinaryDart = int Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<ffi.Uint8>,
  int,
);
typedef _ProjectSaveBinaryNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<ffi.Pointer<ffi.Uint8>>,
  ffi.Pointer<ffi.Size>,
);
typedef _ProjectSaveBinaryDart = int Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<ffi.Pointer<ffi.Uint8>>,
  ffi.Pointer<ffi.Size>,
);
typedef _FreeBinaryBufferNative = ffi.Void Function(
  ffi.Pointer<ffi.Uint8>,
);
typedef _FreeBinaryBufferDart = void Function(
  ffi.Pointer<ffi.Uint8>,
);
typedef _PrimaryLevelIdNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<ffi.Uint64>,
);
typedef _PrimaryLevelIdDart = int Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<ffi.Uint64>,
);
typedef _ProjectNewNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<Utf8>,
);
typedef _ProjectNewDart = int Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<Utf8>,
);
typedef _CreateLevelNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<Utf8>,
  ffi.Double,
  ffi.Double,
  ffi.Pointer<ffi.Uint64>,
);
typedef _CreateLevelDart = int Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<Utf8>,
  double,
  double,
  ffi.Pointer<ffi.Uint64>,
);
typedef _UpdateLevelNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Uint64,
  ffi.Pointer<Utf8>,
  ffi.Double,
  ffi.Double,
  ffi.Int32,
  ffi.Int32,
);
typedef _UpdateLevelDart = int Function(
  ffi.Pointer<ffi.Void>,
  int,
  ffi.Pointer<Utf8>,
  double,
  double,
  int,
  int,
);
typedef _MoveLevelElevationNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Uint64,
  ffi.Double,
);
typedef _MoveLevelElevationDart = int Function(
  ffi.Pointer<ffi.Void>,
  int,
  double,
);
typedef _CopyElementsToLevelsNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<ffi.Uint64>,
  ffi.Size,
  ffi.Pointer<ffi.Uint64>,
  ffi.Size,
  ffi.Pointer<TbeElementIdListResult>,
);
typedef _CopyElementsToLevelsDart = int Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<ffi.Uint64>,
  int,
  ffi.Pointer<ffi.Uint64>,
  int,
  ffi.Pointer<TbeElementIdListResult>,
);
typedef _CopyLevelElementsNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Uint64,
  ffi.Pointer<ffi.Uint64>,
  ffi.Size,
  ffi.Pointer<TbeElementIdListResult>,
);
typedef _CopyLevelElementsDart = int Function(
  ffi.Pointer<ffi.Void>,
  int,
  ffi.Pointer<ffi.Uint64>,
  int,
  ffi.Pointer<TbeElementIdListResult>,
);
typedef _SetWallTypeNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Uint64,
  ffi.Uint64,
);
typedef _SetWallTypeDart = int Function(
  ffi.Pointer<ffi.Void>,
  int,
  int,
);
typedef _CreateWallTypeNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Int32,
  ffi.Pointer<Utf8>,
  ffi.Pointer<ffi.Uint64>,
  ffi.Pointer<ffi.Double>,
  ffi.Pointer<ffi.Int32>,
  ffi.Pointer<ffi.Int32>,
  ffi.Pointer<ffi.Int32>,
  ffi.Pointer<ffi.Int32>,
  ffi.Pointer<ffi.Int32>,
  ffi.Pointer<ffi.Int32>,
  ffi.Size,
  ffi.Int32,
  ffi.Int32,
  ffi.Pointer<ffi.Uint64>,
);
typedef _CreateWallTypeDart = int Function(
  ffi.Pointer<ffi.Void>,
  int,
  ffi.Pointer<Utf8>,
  ffi.Pointer<ffi.Uint64>,
  ffi.Pointer<ffi.Double>,
  ffi.Pointer<ffi.Int32>,
  ffi.Pointer<ffi.Int32>,
  ffi.Pointer<ffi.Int32>,
  ffi.Pointer<ffi.Int32>,
  ffi.Pointer<ffi.Int32>,
  ffi.Pointer<ffi.Int32>,
  int,
  int,
  int,
  ffi.Pointer<ffi.Uint64>,
);
typedef _UpsertWallTypeForWallNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Uint64,
  ffi.Int32,
  ffi.Pointer<Utf8>,
  ffi.Pointer<ffi.Uint64>,
  ffi.Pointer<ffi.Double>,
  ffi.Pointer<ffi.Int32>,
  ffi.Pointer<ffi.Int32>,
  ffi.Pointer<ffi.Int32>,
  ffi.Pointer<ffi.Int32>,
  ffi.Pointer<ffi.Int32>,
  ffi.Pointer<ffi.Int32>,
  ffi.Size,
  ffi.Int32,
  ffi.Int32,
  ffi.Pointer<ffi.Uint64>,
);
typedef _UpsertWallTypeForWallDart = int Function(
  ffi.Pointer<ffi.Void>,
  int,
  int,
  ffi.Pointer<Utf8>,
  ffi.Pointer<ffi.Uint64>,
  ffi.Pointer<ffi.Double>,
  ffi.Pointer<ffi.Int32>,
  ffi.Pointer<ffi.Int32>,
  ffi.Pointer<ffi.Int32>,
  ffi.Pointer<ffi.Int32>,
  ffi.Pointer<ffi.Int32>,
  ffi.Pointer<ffi.Int32>,
  int,
  int,
  int,
  ffi.Pointer<ffi.Uint64>,
);
typedef _SetWallLevelConstraintsNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Uint64,
  ffi.Uint64,
  ffi.Uint64,
  ffi.Double,
  ffi.Double,
  ffi.Int32,
);
typedef _SetWallLevelConstraintsDart = int Function(
  ffi.Pointer<ffi.Void>,
  int,
  int,
  int,
  double,
  double,
  int,
);
typedef _SetWallAxisNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Uint64,
  TbeVec2,
  TbeVec2,
);
typedef _SetWallAxisDart = int Function(
  ffi.Pointer<ffi.Void>,
  int,
  TbeVec2,
  TbeVec2,
);
typedef _SetWallJoinAllowedNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Uint64,
  ffi.Int32,
  ffi.Int32,
);
typedef _SetWallJoinAllowedDart = int Function(
  ffi.Pointer<ffi.Void>,
  int,
  int,
  int,
);
typedef _FlipWallNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Uint64,
);
typedef _FlipWallDart = int Function(
  ffi.Pointer<ffi.Void>,
  int,
);
typedef _SetCurvedWallGeometryNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Uint64,
  TbeVec2,
  TbeVec2,
  TbeVec2,
  ffi.Double,
  ffi.Double,
  ffi.Double,
);
typedef _SetCurvedWallGeometryDart = int Function(
  ffi.Pointer<ffi.Void>,
  int,
  TbeVec2,
  TbeVec2,
  TbeVec2,
  double,
  double,
  double,
);
typedef _AutoJoinWallsNative = ffi.Int32 Function(ffi.Pointer<ffi.Void>);
typedef _AutoJoinWallsDart = int Function(ffi.Pointer<ffi.Void>);
typedef _TrimExtendWallsNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Uint64,
  ffi.Int32,
  ffi.Uint64,
  ffi.Int32,
);
typedef _TrimExtendWallsDart = int Function(
  ffi.Pointer<ffi.Void>,
  int,
  int,
  int,
  int,
);
typedef _SetElementAssemblyNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Uint64,
  ffi.Uint64,
);
typedef _SetElementAssemblyDart = int Function(
  ffi.Pointer<ffi.Void>,
  int,
  int,
);
typedef _ApplyMaterialToElementNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Uint64,
  ffi.Uint64,
);
typedef _ApplyMaterialToElementDart = int Function(
  ffi.Pointer<ffi.Void>,
  int,
  int,
);
typedef _SetElementFamilyReferenceNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Uint64,
  ffi.Pointer<Utf8>,
  ffi.Pointer<Utf8>,
  ffi.Pointer<Utf8>,
  ffi.Pointer<Utf8>,
  ffi.Pointer<Utf8>,
  ffi.Pointer<Utf8>,
  ffi.Pointer<Utf8>,
  ffi.Pointer<Utf8>,
  ffi.Pointer<Utf8>,
);
typedef _SetElementFamilyReferenceDart = int Function(
  ffi.Pointer<ffi.Void>,
  int,
  ffi.Pointer<Utf8>,
  ffi.Pointer<Utf8>,
  ffi.Pointer<Utf8>,
  ffi.Pointer<Utf8>,
  ffi.Pointer<Utf8>,
  ffi.Pointer<Utf8>,
  ffi.Pointer<Utf8>,
  ffi.Pointer<Utf8>,
  ffi.Pointer<Utf8>,
);
typedef _MoveElementNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Uint64,
  ffi.Double,
  ffi.Double,
);
typedef _MoveElementDart = int Function(
  ffi.Pointer<ffi.Void>,
  int,
  double,
  double,
);
typedef _RotateElementNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Uint64,
  ffi.Double,
  ffi.Double,
  ffi.Double,
);
typedef _RotateElementDart = int Function(
  ffi.Pointer<ffi.Void>,
  int,
  double,
  double,
  double,
);
typedef _UpdateFamilyInstanceNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Uint64,
  TbeVec2,
  ffi.Double,
  ffi.Double,
  ffi.Double,
  ffi.Pointer<TbeVec3>,
  ffi.Size,
  ffi.Pointer<ffi.Uint32>,
  ffi.Size,
);
typedef _UpdateFamilyInstanceDart = int Function(
  ffi.Pointer<ffi.Void>,
  int,
  TbeVec2,
  double,
  double,
  double,
  ffi.Pointer<TbeVec3>,
  int,
  ffi.Pointer<ffi.Uint32>,
  int,
);
typedef _UpdateRoofPropertiesNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Uint64,
  ffi.Int32,
  ffi.Int32,
  ffi.Double,
  ffi.Int32,
  ffi.Double,
);
typedef _UpdateRoofPropertiesDart = int Function(
  ffi.Pointer<ffi.Void>,
  int,
  int,
  int,
  double,
  int,
  double,
);
typedef _SetStructuralWallCutNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Uint64,
  ffi.Uint64,
  ffi.Int32,
  ffi.Double,
);
typedef _SetStructuralWallCutDart = int Function(
  ffi.Pointer<ffi.Void>,
  int,
  int,
  int,
  double,
);
