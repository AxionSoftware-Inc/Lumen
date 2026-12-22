package com.example.viewer_flutter.renderer.environment

import com.google.android.filament.Box
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.sin
import kotlin.math.sqrt
import kotlin.random.Random

/** Fast flat-array mesh builder for shared 3D foliage prototypes and grass batches. */
internal class FoliageMeshAccumulator {
  var vertexFloats = FloatArray(4096 * 13)
  var floatSize = 0
  var indices = IntArray(6144)
  var indexCount = 0

  private var minX = Float.POSITIVE_INFINITY
  private var minY = Float.POSITIVE_INFINITY
  private var minZ = Float.POSITIVE_INFINITY
  private var maxX = Float.NEGATIVE_INFINITY
  private var maxY = Float.NEGATIVE_INFINITY
  private var maxZ = Float.NEGATIVE_INFINITY

  val vertexCount: Int get() = floatSize / 13

  fun addVertex(
    x: Float, y: Float, z: Float,
    nx: Float, ny: Float, nz: Float,
    u: Float, v: Float,
    r: Float, g: Float, b: Float, windWeight: Float,
  ): Int {
    if (floatSize + 13 > vertexFloats.size) {
      vertexFloats = vertexFloats.copyOf(vertexFloats.size * 2)
    }
    if (x < minX) minX = x; if (x > maxX) maxX = x
    if (y < minY) minY = y; if (y > maxY) maxY = y
    if (z < minZ) minZ = z; if (z > maxZ) maxZ = z

    // Pack normal into tangent-frame quaternion (Filament convention).
    val len = sqrt(nx * nx + ny * ny + nz * nz).coerceAtLeast(1e-5f)
    val nnx = nx / len; val nny = ny / len; val nnz = nz / len
    val w = sqrt(((1f + nnz) * 0.5f).coerceAtLeast(0f))
    val tx = if (w < 1e-4f) 1f else -nny / (2f * w)
    val ty = if (w < 1e-4f) 0f else nnx / (2f * w)

    val idx = vertexCount
    val o = floatSize
    vertexFloats[o] = x; vertexFloats[o + 1] = y; vertexFloats[o + 2] = z
    vertexFloats[o + 3] = tx; vertexFloats[o + 4] = ty; vertexFloats[o + 5] = 0f; vertexFloats[o + 6] = w
    vertexFloats[o + 7] = u; vertexFloats[o + 8] = v
    vertexFloats[o + 9] = r; vertexFloats[o + 10] = g; vertexFloats[o + 11] = b; vertexFloats[o + 12] = windWeight
    floatSize += 13
    return idx
  }

  fun addTri(a: Int, b: Int, c: Int) {
    if (indexCount + 3 > indices.size) {
      indices = indices.copyOf(indices.size * 2)
    }
    indices[indexCount++] = a
    indices[indexCount++] = b
    indices[indexCount++] = c
  }

  fun addQuad(a: Int, b: Int, c: Int, d: Int) {
    addTri(a, b, c)
    addTri(a, c, d)
  }

  fun bounds(): Box {
    if (vertexCount == 0) return Box(0f, 0f, 0f, 1f, 1f, 1f)
    return Box(
      (minX + maxX) * 0.5f, (minY + maxY) * 0.5f, (minZ + maxZ) * 0.5f,
      ((maxX - minX) * 0.5f).coerceAtLeast(0.5f),
      ((maxY - minY) * 0.5f).coerceAtLeast(0.5f),
      ((maxZ - minZ) * 0.5f).coerceAtLeast(0.5f),
    )
  }
}

internal fun addTaperedStem(
  mesh: FoliageMeshAccumulator,
  x0: Float, y0: Float, z0: Float,
  x1: Float, y1: Float, z1: Float,
  r0: Float, r1: Float,
  segments: Int,
  cr: Float, cg: Float, cb: Float,
) {
  val dx = x1 - x0; val dy = y1 - y0; val dz = z1 - z0
  val len = sqrt(dx * dx + dy * dy + dz * dz).coerceAtLeast(1e-4f)
  val ax = dx / len; val ay = dy / len; val az = dz / len
  val rx = if (abs(az) < 0.9f) 0f else 1f
  val ry = 0f
  val rz = if (abs(az) < 0.9f) 1f else 0f
  var ux = ay * rz - az * ry
  var uy = az * rx - ax * rz
  var uz = ax * ry - ay * rx
  val uLen = sqrt(ux * ux + uy * uy + uz * uz).coerceAtLeast(1e-4f)
  ux /= uLen; uy /= uLen; uz /= uLen
  val vx = ay * uz - az * uy
  val vy = az * ux - ax * uz
  val vz = ax * uy - ay * ux

  val bottom = IntArray(segments + 1)
  val top = IntArray(segments + 1)
  for (i in 0..segments) {
    val a = (i.toFloat() / segments) * (2f * PI.toFloat())
    val ca = cos(a); val sa = sin(a)
    val nx = ux * ca + vx * sa
    val ny = uy * ca + vy * sa
    val nz = uz * ca + vz * sa
    val u = i.toFloat() / segments
    bottom[i] = mesh.addVertex(x0 + nx * r0, y0 + ny * r0, z0 + nz * r0, nx, ny, nz, u, 0f, cr * 0.85f, cg * 0.85f, cb * 0.85f, 0f)
    top[i] = mesh.addVertex(x1 + nx * r1, y1 + ny * r1, z1 + nz * r1, nx, ny, nz, u, 1f, cr, cg, cb, 0f)
  }
  for (i in 0 until segments) {
    mesh.addQuad(bottom[i], bottom[i + 1], top[i + 1], top[i])
  }
}

/** Opaque 3D tapered grass blade clump pinned at root (windWeight = 0) and swaying at tip (0.45). */
internal fun addGrassClump(
  leaves: FoliageMeshAccumulator,
  x: Float, y: Float, z: Float,
  s: Float, yaw: Float, rng: Random,
) {
  val cr = 0.08f + rng.nextFloat() * 0.04f
  val cg = 0.21f + rng.nextFloat() * 0.08f
  val cb = 0.045f + rng.nextFloat() * 0.02f
  for (blade in 0 until 11) {
    val angle = yaw + blade * 2.4f
    val dx = cos(angle)
    val dz = sin(angle)
    val spread = rng.nextFloat() * .20f * s
    val bx = x + spread * dx
    val bz = z + spread * dz
    val width = .024f * s
    val height = (.14f + .22f * rng.nextFloat()) * s
    val left = leaves.addVertex(bx - dz * width, y, bz + dx * width, dx, 1f, dz,
      0f, 0f, cr, cg, cb, 0f)
    val right = leaves.addVertex(bx + dz * width, y, bz - dx * width, dx, 1f, dz,
      0f, 0f, cr, cg, cb, 0f)
    val tip = leaves.addVertex(bx + dx * height * .52f, y + height, bz + dz * height * .52f,
      dx, 1f, dz, 0f, 0f, cr * 1.9f, cg * 1.9f, cb * 1.8f, .45f)
    leaves.addTri(left, right, tip)
  }
}
