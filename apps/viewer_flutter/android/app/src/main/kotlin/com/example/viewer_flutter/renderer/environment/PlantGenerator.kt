package com.example.viewer_flutter.renderer.environment

import kotlin.math.cos
import kotlin.math.sin
import kotlin.math.sqrt
import kotlin.random.Random

internal enum class PlantForm { OAK, PINE, CYPRESS, SHRUB }

/**
 * Generates pure 3D tapered-branch + sculpted curved-leaf botanical prototypes.
 * Zero flat billboard cards or alpha-cutout quads are generated.
 * Shared prototypes are hardware-instanced across the entire scene by Filament.
 */
internal class PlantGenerator(private val form: PlantForm) {
  val branches = FoliageMeshAccumulator()
  val foliage = FoliageMeshAccumulator()
  private val random = Random(728 + form.ordinal)
  private val shrub = form == PlantForm.SHRUB
  private val conifer = form == PlantForm.PINE || form == PlantForm.CYPRESS
  private val unit = if (shrub) .38f else if (form == PlantForm.CYPRESS) .66f else 1f

  private data class Node(val x: Float, val y: Float, val z: Float) {
    fun grow(angle: Float, reach: Float, rise: Float) =
      Node(x + cos(angle) * reach, y + rise, z + sin(angle) * reach)
  }

  private fun stem(a: Node, b: Node, radius: Float, end: Float, sides: Int) {
    addTaperedStem(branches, a.x, a.y, a.z, b.x, b.y, b.z, radius, end, sides,
      .145f, .092f, .052f)
  }

  fun generate() {
    val count = if (shrub) 7 else if (conifer) 18 else 11
    var trunk = Node(0f, 0f, 0f)
    for (i in 0 until count) {
      val t = i.toFloat() / count
      val angle = i * 2.399963f + random.nextFloat() * .36f
      val height = when (form) {
        PlantForm.SHRUB -> 0f
        PlantForm.OAK -> 1.6f + t * 3.4f
        PlantForm.PINE -> .85f + t * 5.2f
        PlantForm.CYPRESS -> .4f + t * 4.8f
      }
      if (!shrub) {
        val joint = Node(.14f * sin(t * 4f), height, .11f * sin(t * 6f))
        val base = if (conifer) .15f else .22f
        stem(trunk, joint, base * (1f - t) + .02f, base * (1f - t - 1f / count) + .02f, 8)
        trunk = joint
      }
      val reach = when (form) {
        PlantForm.OAK -> 1.25f * sqrt(1f - t)
        PlantForm.SHRUB -> .44f
        PlantForm.PINE -> 1.32f * (1f - t)
        PlantForm.CYPRESS -> .32f * sin(t * 3.14f)
      } * (.78f + random.nextFloat() * .38f)
      val rise = if (conifer) .08f else unit * (.68f + random.nextFloat() * .6f)
      val elbow = trunk.grow(angle, reach * .54f, rise * .6f)
      val tip = elbow.grow(angle + .22f, reach * .46f, rise * .4f)
      stem(trunk, elbow, .074f * unit, .048f * unit, 5)
      stem(elbow, tip, .048f * unit, .030f * unit, 4)
      fork(tip, angle, if (conifer) reach * .36f + .12f else .65f * unit, 2)
    }
  }

  private fun fork(base: Node, angle: Float, length: Float, depth: Int) {
    val forks = if (conifer && depth == 2) 2 else 3
    repeat(forks) { i ->
      val a = angle + (i - (forks - 1) * .5f) * 1.05f + random.nextFloat() * .48f - .24f
      val rise = if (conifer) .12f + random.nextFloat() * .22f else length * (.16f + random.nextFloat())
      val tip = base.grow(a, length * (.62f + random.nextFloat() * .55f), rise)
      stem(base, tip, .015f * depth * unit, .006f * depth * unit, 3)
      if (depth > 1) fork(tip, a, length * .65f, depth - 1)
      else leafCluster(tip, a)
    }
  }

  /** Sculpted 3D bent leaves arranged along twigs (rich sunlit greens, lean triangle budget). */
  private fun leafCluster(base: Node, angle: Float) {
    val shade = .74f + .36f * random.nextFloat()
    val red = (if (conifer) .065f else .118f) * shade
    val green = (if (conifer) .158f else .255f) * shade
    val blue = (if (conifer) .048f else .046f) * shade
    val size = if (conifer) .78f * unit else 1.15f * unit
    repeat(3) { shoot ->
      val a = angle + shoot * 2.094f + random.nextFloat() * .42f
      val rise = (.07f + random.nextFloat() * .44f) * size
      val reach = (.28f + random.nextFloat() * .26f) * size
      val tip = base.grow(a, reach, rise)
      stem(base, tip, .007f * size, .0025f * size, 3)
      repeat(7) { j ->
        val t = (j + 1) / 7f
        val root = base.grow(a, t * reach, t * rise)
        val rotation = a + (if (j % 2 == 0) 1f else -1f) * (.68f + random.nextFloat() * .85f)
        val length = (.20f + random.nextFloat() * .16f) * size
        val width = length * if (conifer) .24f else .40f
        val bend = (random.nextFloat() - .42f) * length
        val mid = root.grow(rotation, length * .48f, bend * .5f + .16f * length)
        val light = (.78f + random.nextFloat() * .46f) * (.82f + .22f * t)
        val nx = cos(rotation) * .48f
        val nz = sin(rotation) * .48f
        fun vertex(p: Node, value: Float, side: Float, w: Float) = foliage.addVertex(
          p.x, p.y, p.z, nx - sin(rotation) * side, .82f, nz + cos(rotation) * side,
          0f, 0f,
          red * value * light, green * value * light, blue * value * light, w,
        )
        val start = vertex(root, .64f, 0f, .55f)
        val ridge = vertex(mid, 1.24f, 0f, .82f)
        val end = vertex(root.grow(rotation, length, bend), 1.04f, 0f, 1.0f)
        val left = vertex(mid.grow(rotation + 1.57f, width, -width * .38f), .88f, .5f, .88f)
        val right = vertex(mid.grow(rotation - 1.57f, width, -width * .38f), .96f, -.5f, .88f)
        foliage.addTri(start, left, ridge)
        foliage.addTri(ridge, left, end)
        foliage.addTri(start, ridge, right)
        foliage.addTri(ridge, end, right)
      }
    }
  }
}
