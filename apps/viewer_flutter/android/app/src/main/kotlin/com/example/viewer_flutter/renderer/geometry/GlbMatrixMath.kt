package com.example.viewer_flutter.renderer.geometry

import org.json.JSONObject

/**
 * Column-major 4x4 node transform, 3x3 determinant, and cofactor inverse-transpose
 * normal matrix helpers for static glTF hierarchy flattening.
 */
internal object GlbMatrixMath {
  fun nodeMatrix(node: JSONObject): FloatArray {
    val mArr = node.optJSONArray("matrix")
    if (mArr != null && mArr.length() == 16) {
      return FloatArray(16) { mArr.getDouble(it).toFloat() }
    }
    val t = node.optJSONArray("translation")
    val r = node.optJSONArray("rotation")
    val s = node.optJSONArray("scale")
    val tx = t?.optDouble(0, 0.0)?.toFloat() ?: 0f
    val ty = t?.optDouble(1, 0.0)?.toFloat() ?: 0f
    val tz = t?.optDouble(2, 0.0)?.toFloat() ?: 0f
    val qx = r?.optDouble(0, 0.0)?.toFloat() ?: 0f
    val qy = r?.optDouble(1, 0.0)?.toFloat() ?: 0f
    val qz = r?.optDouble(2, 0.0)?.toFloat() ?: 0f
    val qw = r?.optDouble(3, 1.0)?.toFloat() ?: 1f
    val sx = s?.optDouble(0, 1.0)?.toFloat() ?: 1f
    val sy = s?.optDouble(1, 1.0)?.toFloat() ?: 1f
    val sz = s?.optDouble(2, 1.0)?.toFloat() ?: 1f

    val xx = qx * qx; val yy = qy * qy; val zz = qz * qz
    val xy = qx * qy; val xz = qx * qz; val yz = qy * qz
    val wx = qw * qx; val wy = qw * qy; val wz = qw * qz

    return floatArrayOf(
      (1f - 2f * (yy + zz)) * sx, (2f * (xy + wz)) * sx, (2f * (xz - wy)) * sx, 0f,
      (2f * (xy - wz)) * sy, (1f - 2f * (xx + zz)) * sy, (2f * (yz + wx)) * sy, 0f,
      (2f * (xz + wy)) * sz, (2f * (yz - wx)) * sz, (1f - 2f * (xx + yy)) * sz, 0f,
      tx, ty, tz, 1f,
    )
  }

  fun mulMat4(a: FloatArray, b: FloatArray): FloatArray {
    val out = FloatArray(16)
    for (col in 0 until 4) {
      val c4 = col * 4
      for (row in 0 until 4) {
        out[c4 + row] = a[row] * b[c4] +
          a[4 + row] * b[c4 + 1] +
          a[8 + row] * b[c4 + 2] +
          a[12 + row] * b[c4 + 3]
      }
    }
    return out
  }

  fun matrix3Det(m: FloatArray): Float {
    val a00 = m[0]; val a01 = m[4]; val a02 = m[8]
    val a10 = m[1]; val a11 = m[5]; val a12 = m[9]
    val a20 = m[2]; val a21 = m[6]; val a22 = m[10]
    return a00 * (a11 * a22 - a12 * a21) +
      a01 * (a12 * a20 - a10 * a22) +
      a02 * (a10 * a21 - a11 * a20)
  }

  fun normalMatrix3(m: FloatArray): FloatArray {
    val a00 = m[0]; val a01 = m[4]; val a02 = m[8]
    val a10 = m[1]; val a11 = m[5]; val a12 = m[9]
    val a20 = m[2]; val a21 = m[6]; val a22 = m[10]
    val c00 = a11 * a22 - a12 * a21
    val c01 = a12 * a20 - a10 * a22
    val c02 = a10 * a21 - a11 * a20
    val c10 = a02 * a21 - a01 * a22
    val c11 = a00 * a22 - a02 * a20
    val c12 = a01 * a20 - a00 * a21
    val c20 = a01 * a12 - a02 * a11
    val c21 = a02 * a10 - a00 * a12
    val c22 = a00 * a11 - a01 * a10
    val det = a00 * c00 + a01 * c01 + a02 * c02
    if (kotlin.math.abs(det) < 1e-10f) {
      return floatArrayOf(1f, 0f, 0f, 0f, 1f, 0f, 0f, 0f, 1f)
    }
    val invDet = 1f / det
    // Column-major inverse-transpose = transpose of cofactor * invDet
    return floatArrayOf(
      c00 * invDet, c01 * invDet, c02 * invDet,
      c10 * invDet, c11 * invDet, c12 * invDet,
      c20 * invDet, c21 * invDet, c22 * invDet,
    )
  }
}
