package com.example.viewer_flutter.renderer.environment

import kotlin.math.cos
import kotlin.math.sin
import kotlin.math.sqrt
import kotlin.random.Random

internal enum class PlantForm { OAK, PINE, CYPRESS, SHRUB }

/** Both resolutions follow identical branch forks, so switching detail preserves the silhouette. */
internal class PlantGenerator(private val form: PlantForm) {
  val branches = FoliageMeshAccumulator()
  val foliage = FoliageMeshAccumulator()
  val sprays = FoliageMeshAccumulator()
  private val random = Random(728 + form.ordinal)
  private val shrub = form == PlantForm.SHRUB
  private val conifer = form == PlantForm.PINE || form == PlantForm.CYPRESS
  private val unit = if (shrub) .36f else if (form == PlantForm.CYPRESS) .62f else 1f

  private data class Node(val x: Float, val y: Float, val z: Float) {
    fun grow(angle: Float, reach: Float, rise: Float) =
      Node(x + cos(angle) * reach, y + rise, z + sin(angle) * reach)
  }

  private fun stem(a: Node, b: Node, radius: Float, end: Float, sides: Int) {
    addTaperedStem(branches, a.x, a.y, a.z, b.x, b.y, b.z, radius, end, sides,
      .125f, .075f, .042f)
  }

  fun generate() {
    val count = if (shrub) 8 else if (conifer) 24 else 13
    var trunk = Node(0f, 0f, 0f)
    for (i in 0 until count) {
      val t = i.toFloat() / count
      val angle = i * 2.399963f + random.nextFloat() * .36f
      val height = when (form) {
        PlantForm.SHRUB -> 0f
        PlantForm.OAK -> 1.7f + t * 3.3f
        PlantForm.PINE -> .85f + t * 5.3f
        PlantForm.CYPRESS -> .4f + t * 4.7f
      }
      if (!shrub) {
        val joint = Node(.14f * sin(t * 4f), height, .11f * sin(t * 6f))
        val base = if (conifer) .145f else .21f
        stem(trunk, joint, base * (1f - t) + .02f, base * (1f - t - 1f / count) + .02f, 10)
        trunk = joint
      }
      val reach = when (form) {
        PlantForm.OAK -> 1.2f * sqrt(1f - t)
        PlantForm.SHRUB -> .4f
        PlantForm.PINE -> 1.25f * (1f - t)
        PlantForm.CYPRESS -> .29f * sin(t * 3.14f)
      } * (.77f + random.nextFloat() * .38f)
      val rise = if (conifer) .08f else unit * (.65f + random.nextFloat() * .6f)
      val elbow = trunk.grow(angle, reach * .54f, rise * .6f)
      val tip = elbow.grow(angle + .22f, reach * .46f, rise * .4f)
      stem(trunk, elbow, .072f * unit, .047f * unit, 6)
      stem(elbow, tip, .048f * unit, .031f * unit, 5)
      fork(tip, angle, if (conifer) reach * .35f + .10f else .63f * unit, 2)
    }
  }

  private fun fork(base: Node, angle: Float, length: Float, depth: Int) {
    val forks = if (conifer && depth == 2) 2 else 3
    repeat(forks) { i ->
      val a = angle + (i - (forks - 1) * .5f) * 1.05f + random.nextFloat() * .48f - .24f
      val rise = if (conifer) .12f + random.nextFloat() * .22f else length * (.15f + random.nextFloat())
      val tip = base.grow(a, length * (.6f + random.nextFloat() * .55f), rise)
      stem(base, tip, .014f * depth * unit, .006f * depth * unit, 4)
      if (depth > 1) fork(tip, a, length * .65f, depth - 1)
      else spray(tip, a)
    }
  }

  private fun spray(base: Node, angle: Float) {
    val shade = .65f + .35f * random.nextFloat()
    val red = (if (conifer) .058f else .112f) * shade
    val green = (if (conifer) .135f else .225f) * shade
    val blue = .042f * shade
    val size = if (conifer) .65f * unit else unit
    addCrossedLeafCluster(sprays, base.x, base.y + .16f * size, base.z, .61f * size, .82f * size,
      angle, .02f, .02f, .48f, .48f, red, green, blue, .65f)
    repeat(4) { shoot ->
      val a = angle + shoot * 1.57f + random.nextFloat() * .4f
      val rise = (.06f + random.nextFloat() * .45f) * size
      val reach = (.23f + random.nextFloat() * .23f) * size
      val tip = base.grow(a, reach, rise)
      stem(base, tip, .007f * size, .002f * size, 3)
      repeat(12) { j ->
        val t = (j + 1) / 12f
        val root = base.grow(a, t * reach, t * rise)
        val rotation = a + (if (j % 2 == 0) 1f else -1f) * (.68f + random.nextFloat())
        val length = (.13f + random.nextFloat() * .12f) * size
        val width = length * if (conifer) .19f else .34f
        val bend = (random.nextFloat() - .45f) * length
        val mid = root.grow(rotation, length * .48f, bend * .5f + .14f * length)
        val light = (.72f + random.nextFloat() * .53f) * (.8f + .2f * t)
        fun vertex(p: Node, value: Float, side: Float) = foliage.addVertex(
          p.x, p.y, p.z, cos(rotation) * .48f - sin(rotation) * side, .82f,
          sin(rotation) * .48f + cos(rotation) * side, 0f, 0f,
          red * value * light, green * value * light, blue * value * light, 1f)
        val start = vertex(root, .61f, 0f)
        val ridge = vertex(mid, 1.2f, 0f)
        val end = vertex(root.grow(rotation, length, bend), 1f, 0f)
        val left = vertex(mid.grow(rotation + 1.57f, width, -width * .42f), .85f, .5f)
        val right = vertex(mid.grow(rotation - 1.57f, width, -width * .42f), .94f, -.5f)
        foliage.addTri(start, left, ridge)
        foliage.addTri(ridge, left, end)
        foliage.addTri(start, ridge, right)
        foliage.addTri(ridge, end, right)
      }
    }
  }
}
