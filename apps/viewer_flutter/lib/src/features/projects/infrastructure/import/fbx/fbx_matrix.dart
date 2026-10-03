import 'dart:math' as math;

class FbxPoint3 {
  const FbxPoint3(this.x, this.y, this.z);

  final double x;
  final double y;
  final double z;

  FbxPoint3 operator +(FbxPoint3 other) =>
      FbxPoint3(x + other.x, y + other.y, z + other.z);

  FbxPoint3 operator -(FbxPoint3 other) =>
      FbxPoint3(x - other.x, y - other.y, z - other.z);

  FbxPoint3 operator *(double scalar) =>
      FbxPoint3(x * scalar, y * scalar, z * scalar);

  @override
  String toString() => 'FbxPoint3($x, $y, $z)';
}

/// Row-major 4x4 transform matrix for FBX local and hierarchical world transforms.
class FbxMatrix4 {
  FbxMatrix4(List<double> values) {
    if (values.length != 16) {
      throw ArgumentError('FbxMatrix4 requires exactly 16 values');
    }
    _m = List<double>.unmodifiable(values);
  }

  late final List<double> _m;

  double get(int row, int col) => _m[row * 4 + col];

  static FbxMatrix4 identity() => FbxMatrix4(<double>[
        1, 0, 0, 0,
        0, 1, 0, 0,
        0, 0, 1, 0,
        0, 0, 0, 1,
      ]);

  static FbxMatrix4 translation(double tx, double ty, double tz) =>
      FbxMatrix4(<double>[
        1, 0, 0, tx,
        0, 1, 0, ty,
        0, 0, 1, tz,
        0, 0, 0, 1,
      ]);

  static FbxMatrix4 scale(double sx, double sy, double sz) =>
      FbxMatrix4(<double>[
        sx, 0,  0,  0,
        0,  sy, 0,  0,
        0,  0,  sz, 0,
        0,  0,  0,  1,
      ]);

  static FbxMatrix4 rotationX(double radians) {
    final c = math.cos(radians);
    final s = math.sin(radians);
    return FbxMatrix4(<double>[
      1, 0,  0, 0,
      0, c, -s, 0,
      0, s,  c, 0,
      0, 0,  0, 1,
    ]);
  }

  static FbxMatrix4 rotationY(double radians) {
    final c = math.cos(radians);
    final s = math.sin(radians);
    return FbxMatrix4(<double>[
       c, 0, s, 0,
       0, 1, 0, 0,
      -s, 0, c, 0,
       0, 0, 0, 1,
    ]);
  }

  static FbxMatrix4 rotationZ(double radians) {
    final c = math.cos(radians);
    final s = math.sin(radians);
    return FbxMatrix4(<double>[
      c, -s, 0, 0,
      s,  c, 0, 0,
      0,  0, 1, 0,
      0,  0, 0, 1,
    ]);
  }

  /// FBX default Euler rotation order is XYZ: R = Rz * Ry * Rx.
  static FbxMatrix4 rotationEulerXYZ(double degX, double degY, double degZ) {
    final rx = rotationX(degX * math.pi / 180.0);
    final ry = rotationY(degY * math.pi / 180.0);
    final rz = rotationZ(degZ * math.pi / 180.0);
    return rz.multiply(ry).multiply(rx);
  }

  FbxMatrix4 multiply(FbxMatrix4 other) {
    final result = List<double>.filled(16, 0.0);
    for (var r = 0; r < 4; r++) {
      for (var c = 0; c < 4; c++) {
        var sum = 0.0;
        for (var k = 0; k < 4; k++) {
          sum += get(r, k) * other.get(k, c);
        }
        result[r * 4 + c] = sum;
      }
    }
    return FbxMatrix4(result);
  }

  FbxPoint3 transformPoint(FbxPoint3 p) {
    final x = get(0, 0) * p.x + get(0, 1) * p.y + get(0, 2) * p.z + get(0, 3);
    final y = get(1, 0) * p.x + get(1, 1) * p.y + get(1, 2) * p.z + get(1, 3);
    final z = get(2, 0) * p.x + get(2, 1) * p.y + get(2, 2) * p.z + get(2, 3);
    final w = get(3, 0) * p.x + get(3, 1) * p.y + get(3, 2) * p.z + get(3, 3);
    if (w != 0.0 && w != 1.0) {
      return FbxPoint3(x / w, y / w, z / w);
    }
    return FbxPoint3(x, y, z);
  }
}
