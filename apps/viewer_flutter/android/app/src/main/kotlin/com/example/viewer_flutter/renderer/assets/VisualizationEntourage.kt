package com.example.viewer_flutter

import com.google.android.filament.Box
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin
import kotlin.math.sqrt
import kotlin.random.Random

internal data class SitePlacement(val x: Float, val z: Float, val scale: Float)

internal data class SiteMesh(val vertices: List<Float>, val indices: List<Short>) {
  fun bounds(): Box {
    val min = FloatArray(3) { Float.POSITIVE_INFINITY }
    val max = FloatArray(3) { Float.NEGATIVE_INFINITY }
    for (offset in vertices.indices step 11) {
      for (axis in 0..2) {
        val value = vertices[offset + axis]
        min[axis] = minOf(min[axis], value)
        max[axis] = maxOf(max[axis], value)
      }
    }
    return Box(
      (min[0] + max[0]) * 0.5f, (min[1] + max[1]) * 0.5f, (min[2] + max[2]) * 0.5f,
      (max[0] - min[0]) * 0.5f, (max[1] - min[1]) * 0.5f, (max[2] - min[2]) * 0.5f,
    )
  }
}

internal data class SiteBatch(
  val name: String,
  val mesh: SiteMesh,
  val placements: List<SitePlacement>,
  val roughness: Float,
)

internal fun visualizationEntourage(halfX: Float, halfZ: Float, roadEdge: Float): List<SiteBatch> {
  val random = Random(1967)
  val spread = (halfX * 0.7f).coerceIn(7f, 38f)
  val trees = List(16) { i ->
    val side = if (i % 2 == 0) -1f else 1f
    val row = i / 2
    val x = side * (halfX + 3.4f + row % 2 * 3.7f + random.nextFloat() * 1.5f)
    val z = -halfZ - 8f + row * ((halfZ * 2f + 8f) / 8f)
    SitePlacement(x, z, 0.78f + random.nextFloat() * 0.47f)
  } + List(8) { i ->
    SitePlacement((i - 3.5f) * spread / 2.6f, -halfZ - 4.2f - random.nextFloat() * 5f,
      0.78f + random.nextFloat() * 0.42f)
  } + List(44) { i ->
    val row = i / 22
    val x = (i % 22 / 21f * 2f - 1f) * (halfX + 42f) + random.nextFloat() * 2.4f
    val z = if (row == 0) -halfZ - 14f - random.nextFloat() * 5f else roadEdge + 12f + random.nextFloat() * 7f
    SitePlacement(x, z, 0.70f + random.nextFloat() * 0.58f)
  }
  val shrubs = List(18) { i ->
    val side = if (i % 2 == 0) -1f else 1f
    SitePlacement(
      side * (halfX + 1.75f + random.nextFloat()),
      -halfZ + i / 2 * ((halfZ * 2f + 1f) / 8f),
      0.65f + random.nextFloat() * 0.46f,
    )
  } + List(8) { i ->
    val x = (i + 1f) * spread / 7f + 1.1f
    SitePlacement(if (i % 2 == 0) x else -x, halfZ + 1.35f, 0.68f)
  } + List(52) { i ->
    val side = if (i % 2 == 0) -1 else 1
    val z = -halfZ - 5f + random.nextFloat() * (halfZ * 2f + 7f)
    SitePlacement(side * (halfX + 4f + random.nextFloat() * 7f), z, 0.48f + random.nextFloat() * 0.40f)
  }
  val cars = List(4) { i ->
    SitePlacement((i - 1.5f) * (spread / 2f + 4.1f), roadEdge + 1.45f, 1f)
  }
  val grass = List(170) { i ->
    val side = if (i % 2 == 0) -1 else 1
    val x = side * (halfX + 1.25f + random.nextFloat() * 5.8f)
    val z = -halfZ - 3.0f + random.nextFloat() * (halfZ * 2f + 5f)
    SitePlacement(x, z, 0.64f + random.nextFloat() * 0.95f)
  }
  val streetLights = List(18) { i ->
    val x = (i - 8.5f) * ((halfX + 30f) / 8.5f).coerceIn(6f, 22f)
    SitePlacement(x, roadEdge - 1.25f, 1f)
  }
  return listOf(
    SiteBatch("Tree", treeMesh(), trees, 0.88f),
    SiteBatch("Shrub", shrubMesh(), shrubs, 0.92f),
    SiteBatch("Grass", grassMesh(), grass, 0.88f),
    SiteBatch("StreetLamp", lampMesh(), streetLights, 0.33f),
    SiteBatch("Car", carMesh(), cars, 0.38f),
  )
}

private fun grassMesh(): SiteMesh = MeshBuilder().apply {
  val random = Random(577)
  for (index in 0 until 12) {
    val a = random.nextFloat() * 2f * PI.toFloat()
    val x = (random.nextFloat() - .5f) * .44f
    val z = (random.nextFloat() - .5f) * .44f
    val width = .014f + random.nextFloat() * .024f
    val height = .11f + random.nextFloat() * .28f
    val dx = width * cos(a)
    val dz = width * sin(a)
    val tone = random.nextFloat()
    val color = Point(.057f + tone * .032f, .074f + tone * .036f, .029f + tone * .019f)
    val tip = Point(x + .10f * sin(a), height, z + .10f * cos(a))
    quad(Point(x - dx, 0f, z - dz), Point(x + dx, 0f, z + dz), tip, tip, color)
  }
}.mesh()

private fun lampMesh(): SiteMesh = MeshBuilder().apply {
  val steel = Point(.064f, .075f, .085f)
  val stemTop = Point(0f, 4.4f, 0f)
  val head = Point(0f, 4.62f, .62f)
  stem(Point(0f, 0f, 0f), stemTop, .083f, .047f, steel)
  stem(stemTop, head, .046f, .036f, steel)
  ellipsoid(head, Point(.22f, .088f, .32f), steel)
  ellipsoid(head + Point(0f, -.060f, .039f), Point(.165f, .033f, .25f),
    Point(.75f, .49f, .23f), emission = 1f)
}.mesh()

private fun treeMesh(): SiteMesh = MeshBuilder().apply {
  val bark = Point(0.16f, 0.088f, 0.043f)
  stem(Point(0f, 0f, 0f), Point(0.12f, 4.5f, -0.04f), 0.23f, 0.055f, bark)
  val branches = listOf(
    Point(-1.48f, 3.92f, 0.18f), Point(1.43f, 4.40f, 0.13f),
    Point(0.42f, 4.1f, -1.26f), Point(-0.48f, 4.56f, 1.12f),
    Point(-0.36f, 5.19f, -0.52f), Point(0.56f, 5.42f, 0.42f),
  )
  branches.forEachIndexed { index, point ->
    stem(Point(0.05f, 2.35f + index * 0.17f, 0f), point, 0.10f - index * 0.008f, 0.028f, bark)
    val color = Point(0.079f + index * 0.007f, 0.178f + index * 0.011f, 0.037f + index * 0.003f)
    ellipsoid(point, Point(1.20f, 1.00f + index * 0.075f, 1.10f), color, irregularity = 0.20f)
    ellipsoid(point + Point(0.25f, 0.45f, -0.25f), Point(0.79f, 0.72f, 0.76f), color * 1.17f, irregularity = 0.22f)
  }
}.mesh()

private fun shrubMesh(): SiteMesh = MeshBuilder().apply {
  val random = Random(78)
  repeat(9) {
    val x = (random.nextFloat() - 0.5f) * 1.5f
    val z = (random.nextFloat() - 0.5f) * 0.9f
    val height = 0.44f + random.nextFloat() * 0.31f
    val tint = 0.8f + random.nextFloat() * 0.4f
    ellipsoid(Point(x, height * 0.70f, z), Point(0.50f, height, 0.48f),
      Point(0.092f, 0.17f, 0.039f) * tint, irregularity = 0.22f)
  }
}.mesh()

private fun carMesh(): SiteMesh = MeshBuilder().apply {
  val paint = Point(0.12f, 0.19f, 0.25f)
  val glass = Point(0.035f, 0.055f, 0.069f)
  val rubber = Point(0.022f, 0.024f, 0.026f)
  val trim = Point(0.23f, 0.25f, 0.26f)
  val body = listOf(
    CarSection(-2.18f, 0.74f, 0.33f, 0.67f), CarSection(-1.9f, 0.88f, 0.25f, 0.81f),
    CarSection(-0.95f, 0.91f, 0.25f, 0.86f), CarSection(0.92f, 0.89f, 0.25f, 0.83f),
    CarSection(1.94f, 0.88f, 0.26f, 0.78f), CarSection(2.21f, 0.74f, 0.34f, 0.66f),
  )
  for ((a, b) in body.zipWithNext()) {
    for (side in 0..3) {
      val next = (side + 1) % 4
      quad(a.corners[side], a.corners[next], b.corners[next], b.corners[side], paint)
    }
  }
  val rear = body.first().corners
  val front = body.last().corners
  quad(rear[0], rear[3], rear[2], rear[1], paint)
  quad(front[0], front[1], front[2], front[3], paint)
  val cabinBottom = CarSection(-1.32f, 0.78f, 0.78f, 0.78f)
  val cabinBack = CarSection(-0.66f, 0.66f, 1.36f, 1.36f)
  val cabinFront = CarSection(0.40f, 0.66f, 1.36f, 1.36f)
  val bonnet = CarSection(1.18f, 0.76f, 0.81f, 0.81f)
  quad(cabinBack.corners[1], cabinBack.corners[2], cabinFront.corners[2], cabinFront.corners[1], paint)
  quad(cabinBottom.corners[1], cabinBottom.corners[2], cabinBack.corners[2], cabinBack.corners[1], glass)
  quad(cabinFront.corners[1], cabinFront.corners[2], bonnet.corners[2], bonnet.corners[1], glass)
  quad(cabinBottom.corners[1], cabinBack.corners[1], cabinFront.corners[1], bonnet.corners[1], glass)
  quad(bonnet.corners[2], cabinFront.corners[2], cabinBack.corners[2], cabinBottom.corners[2], glass)
  for (side in floatArrayOf(-1f, 1f)) {
    for (x in floatArrayOf(-1.33f, 1.31f)) {
      ellipsoid(Point(x, 0.328f, side * 0.86f), Point(0.34f, 0.328f, 0.15f), rubber)
      ellipsoid(Point(x, 0.328f, side * 0.997f), Point(0.213f, 0.213f, 0.023f), trim)
    }
    ellipsoid(Point(2.16f, 0.62f, side * 0.62f), Point(0.105f, 0.09f, 0.18f), Point(0.58f, 0.64f, 0.66f))
    ellipsoid(Point(-2.12f, 0.62f, side * 0.64f), Point(0.11f, 0.073f, 0.17f), Point(0.57f, 0.039f, 0.024f))
    ellipsoid(Point(0.70f, 0.99f, side * 0.82f), Point(0.16f, 0.083f, 0.14f), paint)
  }
}.mesh()

private class CarSection(x: Float, width: Float, bottom: Float, top: Float) {
  val corners = listOf(
    Point(x, bottom, -width), Point(x, top, -width),
    Point(x, top, width), Point(x, bottom, width),
  )
}

private data class Point(val x: Float, val y: Float, val z: Float) {
  operator fun plus(other: Point) = Point(x + other.x, y + other.y, z + other.z)
  operator fun minus(other: Point) = Point(x - other.x, y - other.y, z - other.z)
  operator fun times(scale: Float) = Point(x * scale, y * scale, z * scale)
  fun cross(other: Point) = Point(y * other.z - z * other.y, z * other.x - x * other.z, x * other.y - y * other.x)
  fun normalized() = this * (1f / sqrt(x * x + y * y + z * z).coerceAtLeast(0.00001f))
}

private class MeshBuilder {
  private val vertices = mutableListOf<Float>()
  private val indices = mutableListOf<Short>()
  fun mesh() = SiteMesh(vertices, indices)

  private fun vertex(p: Point, normal: Point, color: Point, emission: Float = 0f): Short {
    val index = (vertices.size / 11).toShort()
    // Filament packs a tangent frame as a quaternion. The meshes only use the normal.
    val w = sqrt(((1f + normal.z) * 0.5f).coerceAtLeast(0f))
    val tx = if (w < 0.0001f) 1f else -normal.y / (2f * w)
    val ty = if (w < 0.0001f) 0f else normal.x / (2f * w)
    vertices.addAll(listOf(p.x, p.y, p.z, tx, ty, 0f, w, color.x, color.y, color.z, emission))
    return index
  }

  fun quad(a: Point, b: Point, c: Point, d: Point, color: Point) {
    val normal = (b - a).cross(c - a).normalized()
    face(vertex(a, normal, color), vertex(b, normal, color), vertex(c, normal, color), vertex(d, normal, color))
  }

  private fun face(a: Short, b: Short, c: Short, d: Short) {
    indices.addAll(listOf(a, b, c, a, c, d))
  }

  fun stem(base: Point, tip: Point, bottom: Float, top: Float, color: Point) {
    val axis = (tip - base).normalized()
    val u = axis.cross(Point(0f, 0f, 1f)).normalized()
    val v = axis.cross(u)
    val ring = (0..8).map { i ->
      val angle = i * PI / 4.0
      val normal = u * cos(angle).toFloat() + v * sin(angle).toFloat()
      vertex(base + normal * bottom, normal, color) to vertex(tip + normal * top, normal, color)
    }
    for ((a, b) in ring.zipWithNext()) face(a.first, b.first, b.second, a.second)
  }

  fun ellipsoid(center: Point, radius: Point, color: Point, irregularity: Float = 0f, emission: Float = 0f) {
    val longitude = 12
    val latitude = 8
    val start = vertices.size / 11
    for (row in 0..latitude) {
      val phi = row * PI / latitude
      for (col in 0..longitude) {
        val theta = (col % longitude) * 2.0 * PI / longitude
        val unit = Point((sin(phi) * cos(theta)).toFloat(), cos(phi).toFloat(), (sin(phi) * sin(theta)).toFloat())
        val variation = (sin(theta * 3.0 + phi * 5.0) * sin(phi)).toFloat()
        val offset = Point(unit.x * radius.x, unit.y * radius.y, unit.z * radius.z) * (1f + irregularity * variation)
        val normal = Point(unit.x / radius.x, unit.y / radius.y, unit.z / radius.z).normalized()
        vertex(center + offset, normal, color * (1f + irregularity * variation), emission)
      }
    }
    val ring = longitude + 1
    for (row in 0 until latitude) {
      for (col in 0 until longitude) {
        val a = start + row * ring + col
        face(a.toShort(), (a + 1).toShort(), (a + 1 + ring).toShort(), (a + ring).toShort())
      }
    }
  }
}
