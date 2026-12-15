package com.example.viewer_flutter.renderer.environment

import com.google.android.filament.Box
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.sin
import kotlin.math.sqrt
import kotlin.random.Random

/** Fast flat-array mesh builder for merged foliage batches (avoids GC churn). */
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
  // Pick orthogonal basis (u, v) around axis.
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

internal fun addCrossedLeafCluster(
  mesh: FoliageMeshAccumulator,
  cx: Float, cy: Float, cz: Float,
  radius: Float, height: Float,
  yaw: Float,
  u0: Float, v0: Float, u1: Float, v1: Float,
  cr: Float, cg: Float, cb: Float,
  windWeight: Float,
) {
  // 2 crossed vertical cards + 1 horizontal crown cap card for lush volumetric fullness from all angles.
  for (plane in 0..1) {
    val a = yaw + plane * (PI.toFloat() * 0.5f)
    val dx = cos(a) * radius
    val dz = sin(a) * radius
    val nx = -sin(a) * 0.45f
    val nz = cos(a) * 0.45f
    val halfH = height * 0.5f
    val vA = mesh.addVertex(cx - dx, cy - halfH, cz - dz, nx, 0.55f, nz, u0, v1, cr * 0.76f, cg * 0.78f, cb * 0.76f, windWeight * 0.6f)
    val vB = mesh.addVertex(cx + dx, cy - halfH, cz + dz, nx, 0.55f, nz, u1, v1, cr * 0.76f, cg * 0.78f, cb * 0.76f, windWeight * 0.6f)
    val vC = mesh.addVertex(cx + dx, cy + halfH, cz + dz, nx, 0.92f, nz, u1, v0, cr * 1.12f, cg * 1.12f, cb * 1.05f, windWeight)
    val vD = mesh.addVertex(cx - dx, cy + halfH, cz - dz, nx, 0.92f, nz, u0, v0, cr * 1.12f, cg * 1.12f, cb * 1.05f, windWeight)
    mesh.addQuad(vA, vB, vC, vD)
  }
  // Slightly tilted top-canopy card so aerial views look rich and leafy instead of thin X-crosses.
  val ca = cos(yaw + 0.4f) * radius * 0.92f
  val sa = sin(yaw + 0.4f) * radius * 0.92f
  val capY = cy + height * 0.16f
  val c0 = mesh.addVertex(cx - ca, capY, cz - sa, 0f, 1f, 0f, u0, v0, cr * 1.08f, cg * 1.08f, cb * 1.02f, windWeight)
  val c1 = mesh.addVertex(cx + sa, capY + height * 0.08f, cz - ca, 0f, 1f, 0f, u1, v0, cr * 1.14f, cg * 1.14f, cb * 1.06f, windWeight)
  val c2 = mesh.addVertex(cx + ca, capY, cz + sa, 0f, 1f, 0f, u1, v1, cr * 1.06f, cg * 1.06f, cb * 1.00f, windWeight)
  val c3 = mesh.addVertex(cx - sa, capY - height * 0.06f, cz + ca, 0f, 1f, 0f, u0, v1, cr * 0.98f, cg * 0.98f, cb * 0.95f, windWeight)
  mesh.addQuad(c0, c1, c2, c3)
}

internal fun addGrassClump(
  leaves: FoliageMeshAccumulator,
  x: Float, y: Float, z: Float,
  s: Float, yaw: Float, rng: Random,
) {
  val cr = 0.09f + rng.nextFloat() * 0.04f
  val cg = 0.21f + rng.nextFloat() * 0.07f
  val cb = 0.045f + rng.nextFloat() * 0.02f
  // Independent tapered blades sample the opaque centre of the atlas trunk.
  for (blade in 0 until 11) {
    val angle = yaw + blade * 2.4f
    val dx = cos(angle)
    val dz = sin(angle)
    val spread = rng.nextFloat() * .20f * s
    val bx = x + spread * dx
    val bz = z + spread * dz
    val width = .022f * s
    val height = (.12f + .21f * rng.nextFloat()) * s
    val left = leaves.addVertex(bx - dz * width, y, bz + dx * width, dx, 1f, dz,
      .25f, .96f, cr, cg, cb, 0f)
    val right = leaves.addVertex(bx + dz * width, y, bz - dx * width, dx, 1f, dz,
      .25f, .96f, cr, cg, cb, 0f)
    val tip = leaves.addVertex(bx + dx * height * .52f, y + height, bz + dz * height * .52f,
      dx, 1f, dz, .25f, .96f, cr * 2f, cg * 2f, cb * 2f, .4f)
    leaves.addTri(left, right, tip)
  }
}

/** Ultra-lightweight 4-triangle crossed-card tree impostor for horizon forest (atlas quadrant 1,1 or 0,1). */
internal fun addTreeImpostor(
  mesh: FoliageMeshAccumulator,
  x: Float, y: Float, z: Float,
  width: Float, height: Float,
  yaw: Float, isPine: Boolean, shade: Float,
) {
  val u0 = if (isPine) 0.02f else 0.52f
  val u1 = if (isPine) 0.48f else 0.98f
  val v0 = 0.52f
  val v1 = 0.98f
  val cr = (if (isPine) 0.075f else 0.115f) * shade
  val cg = (if (isPine) 0.185f else 0.235f) * shade
  val cb = (if (isPine) 0.068f else 0.060f) * shade
  val hw = width * 0.5f
  for (plane in 0..1) {
    val a = yaw + plane * (PI.toFloat() * 0.5f)
    val dx = cos(a) * hw
    val dz = sin(a) * hw
    // Outward-tilted spherical crown normals so sunlight shades one side and shadows the other!
    val nx = -sin(yaw) * 0.22f
    val nz = cos(yaw) * 0.22f
    val vA = mesh.addVertex(x - dx, y, z - dz, nx, 0.35f, nz, u0, v1, cr * 0.72f, cg * 0.75f, cb * 0.72f, 0f)
    val vB = mesh.addVertex(x + dx, y, z + dz, nx, 0.35f, nz, u1, v1, cr * 0.72f, cg * 0.75f, cb * 0.72f, 0f)
    val vC = mesh.addVertex(x + dx, y + height, z + dz, nx, 0.90f, nz, u1, v0, cr * 1.15f, cg * 1.15f, cb * 1.08f, 0.6f)
    val vD = mesh.addVertex(x - dx, y + height, z - dz, nx, 0.90f, nz, u0, v0, cr * 1.15f, cg * 1.15f, cb * 1.08f, 0.6f)
    mesh.addQuad(vA, vB, vC, vD)
  }
}
