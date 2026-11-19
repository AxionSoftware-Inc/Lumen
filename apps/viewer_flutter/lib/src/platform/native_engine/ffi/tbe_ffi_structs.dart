part of 'tbe_ffi.dart';

final class TbeScheduleSummary extends ffi.Struct {
  @ffi.Size()
  external int wallRows;
  @ffi.Size()
  external int openingRows;
  @ffi.Size()
  external int roomRows;
  @ffi.Size()
  external int slabRows;
  @ffi.Size()
  external int roofRows;
  @ffi.Size()
  external int columnRows;
  @ffi.Size()
  external int beamRows;
  @ffi.Size()
  external int stairRows;
  @ffi.Size()
  external int floorRows;
  @ffi.Size()
  external int ceilingRows;
  @ffi.Size()
  external int materialTakeoffRows;
}

final class TbeValidationSummary extends ffi.Struct {
  @ffi.Int32()
  external int issueCount;
  @ffi.Int32()
  external int warningCount;
  @ffi.Int32()
  external int errorCount;
}

final class TbeBimCacheStats extends ffi.Struct {
  @ffi.Uint32()
  external int formatVersion;
  @ffi.Int32()
  external int sourceValid;
  @ffi.Uint64()
  external int sourceObjectCount;
  @ffi.Uint64()
  external int sourceTriangleCount;
  @ffi.Uint64()
  external int chunkCount;
  @ffi.Uint64()
  external int primitiveCount;
  @ffi.Uint64()
  external int bvhNodeCount;
  @ffi.Uint64()
  external int byteSize;
}

final class TbeVec2 extends ffi.Struct {
  @ffi.Double()
  external double x;
  @ffi.Double()
  external double y;
}

final class TbeVec3 extends ffi.Struct {
  @ffi.Double()
  external double x;
  @ffi.Double()
  external double y;
  @ffi.Double()
  external double z;
}

final class TbeRect2 extends ffi.Struct {
  @ffi.Double()
  external double minX;
  @ffi.Double()
  external double minY;
  @ffi.Double()
  external double maxX;
  @ffi.Double()
  external double maxY;
}

final class TbeElementIdListResult extends ffi.Struct {
  @ffi.Uint64()
  external int count;
  external ffi.Pointer<ffi.Uint64> elementIds;
}

final class TbeHitTestCandidate extends ffi.Struct {
  @ffi.Uint64()
  external int elementId;
  @ffi.Int32()
  external int elementKind;
  @ffi.Int32()
  external int hitKind;
  @ffi.Double()
  external double distanceMeters;
  @ffi.Int32()
  external int priority;
}

final class TbeHitTestCandidatesResult extends ffi.Struct {
  @ffi.Uint64()
  external int candidateCount;
  external ffi.Pointer<TbeHitTestCandidate> candidates;
}

