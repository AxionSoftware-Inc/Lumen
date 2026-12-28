package com.example.viewer_flutter.renderer.environment

import kotlin.math.cos
import kotlin.math.PI
import kotlin.math.sin
import kotlin.math.sqrt
import kotlin.random.Random

/** Selectable botanical tree families exposed in the Environment UI panel. */
internal enum class TreeFamily(val id: String) {
  MIXED("mixed"),
  OAK("oak"),
  PINE("pine"),
  CYPRESS("cypress"),
  BIRCH("birch"),
  MAPLE("maple"),
  SPRUCE("spruce"),
  CEDAR("cedar"),
  WILLOW("willow"),
  ACACIA("acacia"),
  PALM("palm");

  companion object {
    fun fromId(id: String?): TreeFamily =
      entries.firstOrNull { it.id == id?.trim()?.lowercase() } ?: MIXED
  }
}

internal enum class PlantForm(val family: TreeFamily) {
  OAK(TreeFamily.OAK),
  PINE(TreeFamily.PINE),
  CYPRESS(TreeFamily.CYPRESS),
  BIRCH(TreeFamily.BIRCH),
  MAPLE(TreeFamily.MAPLE),
  SPRUCE(TreeFamily.SPRUCE),
  CEDAR(TreeFamily.CEDAR),
  WILLOW(TreeFamily.WILLOW),
  ACACIA(TreeFamily.ACACIA),
  PALM(TreeFamily.PALM),
  SHRUB(TreeFamily.MIXED),
}

/**
 * Generates lush yet ultra-lightweight pure 3D botanical prototypes (~950–1,700 tris/tree):
 * tapered curved/forked trunks, secondary boughs, and sculpted 3D bowed leaf rosettes.
 *
 * Each tree species supports multiple structural [variant] seeds (plus optional twin-leader forks,
 * varied crown spread, and subtle color tone bias) so instanced groves never look repetitive.
 */
internal class PlantGenerator(
  private val form: PlantForm,
  private val variant: Int = 0,
  private val lowDetail: Boolean = false,
) {
  companion object {
    const val VARIANTS_PER_TREE = 3
    const val VARIANTS_PER_SHRUB = 2
  }

  val branches = FoliageMeshAccumulator()
  val foliage = FoliageMeshAccumulator()
  private val random = Random(728 + form.ordinal * 97 + variant * 31)
  private val shrub = form == PlantForm.SHRUB
  private val conifer = form == PlantForm.PINE || form == PlantForm.CYPRESS ||
    form == PlantForm.SPRUCE || form == PlantForm.CEDAR
  private val birch = form == PlantForm.BIRCH
  private val maple = form == PlantForm.MAPLE
  private val willow = form == PlantForm.WILLOW
  private val acacia = form == PlantForm.ACACIA
  private val palm = form == PlantForm.PALM
  private val unit = when (form) {
    PlantForm.SHRUB -> .40f
    PlantForm.CYPRESS -> .70f
    PlantForm.BIRCH -> .88f
    PlantForm.SPRUCE -> .94f
    PlantForm.CEDAR -> 1.08f
    PlantForm.WILLOW -> .96f
    PlantForm.PALM -> 1.08f
    else -> 1f
  }
  private val barkColor = when (form) {
    PlantForm.OAK -> Triple(.155f, .098f, .054f)
    PlantForm.PINE -> Triple(.192f, .105f, .058f)
    PlantForm.CYPRESS -> Triple(.145f, .112f, .082f)
    PlantForm.BIRCH -> Triple(.720f, .705f, .675f)
    PlantForm.MAPLE -> Triple(.225f, .195f, .165f)
    PlantForm.SPRUCE -> Triple(.145f, .092f, .050f)
    PlantForm.CEDAR -> Triple(.205f, .135f, .075f)
    PlantForm.WILLOW -> Triple(.265f, .205f, .125f)
    PlantForm.ACACIA -> Triple(.185f, .112f, .052f)
    PlantForm.PALM -> Triple(.310f, .185f, .082f)
    PlantForm.SHRUB -> Triple(.145f, .098f, .056f)
  }

  private data class Node(val x: Float, val y: Float, val z: Float) {
    fun grow(angle: Float, reach: Float, rise: Float) =
      Node(x + cos(angle) * reach, y + rise, z + sin(angle) * reach)
  }

  private fun stem(a: Node, b: Node, radius: Float, end: Float, sides: Int) {
    addTaperedStem(
      branches, a.x, a.y, a.z, b.x, b.y, b.z, radius, end, sides,
      barkColor.first, barkColor.second, barkColor.third,
    )
  }

  fun generate() {
    // Outer grove instances are already distance-culled by placement.  Keep their silhouette
    // volumetric (crossed cards, not a single billboard) but reduce the prototype to ~30-45 tris
    // so a 2,000-tree meadow remains viable on mobile GPUs.  Hero rows keep the full botanical mesh.
    if (lowDetail) {
      generateLowDetail()
      return
    }
    val count = when (form) {
      PlantForm.SHRUB -> 6 + (variant % 2)
      PlantForm.OAK -> 9 + (variant % 3)
      PlantForm.PINE -> 13 + (variant % 3)
      PlantForm.CYPRESS -> 12 + (variant % 2)
      PlantForm.BIRCH -> 11 + (variant % 2)
      PlantForm.MAPLE -> 11 + (variant % 3)
      PlantForm.SPRUCE -> 14 + (variant % 3)
      PlantForm.CEDAR -> 12 + (variant % 3)
      PlantForm.WILLOW -> 10 + (variant % 3)
      PlantForm.ACACIA -> 10 + (variant % 3)
      PlantForm.PALM -> 9 + (variant % 2)
    }
    val swayPhase = variant * 1.85f
    val curveAmp = when (variant % 3) {
      1 -> 0.22f
      2 -> 0.16f
      else -> 0.11f
    }
    val spreadBias = when (variant % 3) {
      1 -> 0.88f
      2 -> 1.16f
      else -> 1.0f
    }
    var trunk = Node(0f, 0f, 0f)
    var splitNode: Node? = null

    for (i in 0 until count) {
      val t = i.toFloat() / count
      val angle = swayPhase + i * 2.399963f + (random.nextFloat() - .15f) * .42f
      val height = when (form) {
        PlantForm.SHRUB -> 0f
        PlantForm.OAK -> (1.35f + variant * .18f) + t * 3.55f
        PlantForm.PINE -> .82f + t * (5.10f + variant * .28f)
        PlantForm.CYPRESS -> .40f + t * (4.75f + variant * .22f)
        PlantForm.BIRCH -> 1.25f + t * (4.65f + variant * .24f)
        PlantForm.MAPLE -> 1.28f + t * (4.05f + variant * .20f)
        PlantForm.SPRUCE -> .72f + t * (5.15f + variant * .26f)
        PlantForm.CEDAR -> .90f + t * (5.35f + variant * .26f)
        PlantForm.WILLOW -> 1.10f + t * (4.25f + variant * .22f)
        PlantForm.ACACIA -> 1.20f + t * (4.15f + variant * .22f)
        PlantForm.PALM -> .55f + t * (5.35f + variant * .30f)
      }
      if (!shrub) {
        val joint = Node(
          curveAmp * sin(t * 3.8f + swayPhase),
          height,
          curveAmp * 0.85f * sin(t * 5.4f + swayPhase * 0.7f),
        )
        val base = when {
          birch -> .115f
          palm -> .19f
          conifer -> .145f
          willow -> .16f
          acacia -> .17f
          maple -> .185f
          else -> .22f
        }
        val overlapStart = if (i == 0) trunk else Node(trunk.x, trunk.y - 0.055f, trunk.z)
        // Four sides are still extremely cheap for distant instances, but remove the
        // obvious triangular trunk silhouette that reads as a low-poly placeholder.
        val trunkSides = if (lowDetail) 4 else 6
        stem(overlapStart, joint, base * (1f - t) + .020f, base * (1f - t - 1f / count) + .020f, trunkSides)
        trunk = joint
        if (!conifer && splitNode == null && variant > 0 && t in 0.34f..0.52f) {
          splitNode = joint
        }
      }
      val reach = when (form) {
        PlantForm.OAK -> 1.32f * sqrt(1f - t * 0.84f) * spreadBias
        PlantForm.SHRUB -> .45f * spreadBias
        PlantForm.PINE -> 1.36f * (1f - t * 0.82f) * spreadBias
        PlantForm.CYPRESS -> .36f * sin(t * 3.14f) + .08f
        PlantForm.BIRCH -> (0.98f * sqrt(1f - t * 0.80f) + 0.14f) * spreadBias
        PlantForm.MAPLE -> (1.18f * sin(0.28f + t * 2.55f) + 0.16f) * spreadBias
        PlantForm.SPRUCE -> 1.28f * (1f - t * 0.88f) * spreadBias
        PlantForm.CEDAR -> (1.12f * sqrt(1f - t * 0.78f) + .20f) * spreadBias
        PlantForm.WILLOW -> (1.24f * sqrt(1f - t * 0.68f) + .20f) * spreadBias
        PlantForm.ACACIA -> (1.14f * sqrt(1f - t * 0.82f) + .16f) * spreadBias
        PlantForm.PALM -> if (t < .70f) .045f else .55f * spreadBias
      } * (.80f + random.nextFloat() * .38f)

      val rise = when {
        conifer -> .08f + (if (form == PlantForm.CYPRESS) .22f else random.nextFloat() * .06f)
        birch -> unit * (.48f + random.nextFloat() * .42f) * (1f - t * .32f)
        willow -> unit * (.42f + random.nextFloat() * .44f) * (1f - t * .16f)
        palm -> .04f + random.nextFloat() * .045f
        else -> unit * (.58f + random.nextFloat() * .58f)
      }
      if (!palm || t > .70f) {
        val elbow = trunk.grow(angle, reach * .54f, rise * .58f)
        val droop = when {
          birch -> -reach * .08f
          willow -> -reach * (.12f + t * .10f)
          else -> rise * .42f
        }
        val tip = elbow.grow(angle + (.14f + variant * .05f), reach * .46f, droop)
        val branchAnchor = if (shrub) trunk else trunk.grow(angle, -0.025f, -0.02f)
        stem(branchAnchor, elbow, .068f * unit, .044f * unit, if (lowDetail) 3 else 4)
        stem(elbow, tip, .044f * unit, .024f * unit, 3)
        fork(tip, angle, if (conifer) reach * .38f + .16f else if (palm) .72f * unit else .62f * unit)
      }
    }

    // Secondary co-dominant leader fork on broadleaved variants 1 & 2 breaks single-axis symmetry.
    val forkOrigin = splitNode
    if (forkOrigin != null && !conifer && !shrub && !palm) {
      val forkAngle = swayPhase + 2.4f + variant * 1.1f
      var sec: Node = forkOrigin
      for (s in 0 until 4) {
        val ft = s / 4f
        val next = sec.grow(forkAngle + ft * 0.25f, 0.34f * spreadBias, 0.52f)
        stem(sec, next, .085f * (1f - ft * 0.65f), .055f * (1f - ft * 0.72f), 4)
        fork(next, forkAngle + s * 1.1f, .52f * unit)
        sec = next
      }
      leafRosette(sec, random.nextFloat() * 6.28f, unit * 0.96f)
    }

    if (!shrub) {
      // Top crown sprig so treetops stay full from high orbit.
      leafRosette(trunk, random.nextFloat() * 6.28f, unit * 1.15f)
    }
  }

  private fun generateLowDetail() {
    val height = when (form) {
      PlantForm.PINE -> 5.70f
      PlantForm.CYPRESS -> 5.35f
      PlantForm.BIRCH -> 5.25f
      PlantForm.SPRUCE -> 5.80f
      PlantForm.CEDAR -> 6.00f
      PlantForm.WILLOW -> 5.05f
      PlantForm.ACACIA -> 4.95f
      PlantForm.PALM -> 6.10f
      else -> 5.15f
    } * unit
    val canopyWidth = when {
      palm -> 1.25f * unit
      form == PlantForm.CYPRESS -> .72f * unit
      conifer -> 1.08f * unit
      else -> 1.55f * unit
    }
    val trunkTop = Node(
      (random.nextFloat() - .5f) * .10f * unit,
      height * .72f,
      (random.nextFloat() - .5f) * .10f * unit,
    )
    val crownTop = Node(trunkTop.x * .35f, height, trunkTop.z * .35f)
    val trunkRadius = when {
      palm -> .16f * unit
      conifer -> .13f * unit
      else -> .19f * unit
    }
    stem(Node(0f, 0f, 0f), trunkTop, trunkRadius, trunkRadius * .48f, 4)
    stem(trunkTop, crownTop, trunkRadius * .48f, trunkRadius * .18f, 4)

    val levels = when {
      palm -> 1
      conifer -> 3
      else -> 2
    }
    val cards = if (palm) 6 else if (conifer) 3 else 4
    repeat(levels) { level ->
      val t = if (levels == 1) .78f else level.toFloat() / (levels - 1).toFloat()
      val y = if (palm) height * .79f else height * (.46f + t * .25f)
      val taper = if (conifer) 1f - t * .34f else .84f + t * .16f
      val width = canopyWidth * taper
      val cardHeight = if (palm) height * .34f else height * (if (conifer) .31f else .38f)
      val lean = if (palm) height * .08f else height * (.018f + t * .035f)
      repeat(cards) { card ->
        val angle = card * (2f * PI.toFloat() / cards) + variant * .63f + level * .21f
        val cx = sin(angle + 0.7f) * width * .08f
        val cz = cos(angle + 0.7f) * width * .08f
        lowDetailLeafCard(
          cx = cx,
          y = y,
          cz = cz,
          angle = angle,
          width = width * (if (palm) .72f else .68f) * (.90f + random.nextFloat() * .18f),
          height = cardHeight * (.90f + random.nextFloat() * .16f),
          lean = lean * (.75f + random.nextFloat() * .45f),
        )
      }
    }
  }

  private fun lowDetailLeafCard(
    cx: Float,
    y: Float,
    cz: Float,
    angle: Float,
    width: Float,
    height: Float,
    lean: Float,
  ) {
    val palette = when (form) {
      PlantForm.PINE -> Triple(.058f, .156f, .051f)
      PlantForm.CYPRESS -> Triple(.048f, .142f, .056f)
      PlantForm.BIRCH -> Triple(.152f, .308f, .052f)
      PlantForm.MAPLE -> Triple(.134f, .276f, .042f)
      PlantForm.OAK -> Triple(.118f, .262f, .045f)
      PlantForm.SPRUCE -> Triple(.045f, .132f, .044f)
      PlantForm.CEDAR -> Triple(.070f, .180f, .060f)
      PlantForm.WILLOW -> Triple(.120f, .310f, .082f)
      PlantForm.ACACIA -> Triple(.170f, .330f, .048f)
      PlantForm.PALM -> Triple(.105f, .360f, .070f)
      PlantForm.SHRUB -> Triple(.115f, .258f, .044f)
    }
    val shade = (.82f + random.nextFloat() * .30f) * (0.95f + variant * .045f)
    val cr = palette.first * shade
    val cg = palette.second * shade
    val cb = palette.third * shade
    val dx = cos(angle)
    val dz = sin(angle)
    val px = -dz
    val pz = dx
    val baseY = y - height * .42f
    val topY = y + height * .54f
    val leanX = dx * lean
    val leanZ = dz * lean
    val nx = dx
    val nz = dz

    fun vertex(x: Float, yy: Float, z: Float, weight: Float): Int = foliage.addVertex(
      x, yy, z, nx, .82f, nz, 0f, 0f, cr, cg, cb, weight,
    )
    val bottom = vertex(cx, baseY, cz, .52f)
    val left = vertex(cx + px * width, y, cz + pz * width, .76f)
    val top = vertex(cx + leanX, topY, cz + leanZ, .98f)
    val right = vertex(cx - px * width, y, cz - pz * width, .76f)
    foliage.addTri(bottom, left, top)
    foliage.addTri(bottom, top, right)
  }

  private fun fork(base: Node, angle: Float, length: Float) {
    val forks = if (lowDetail) 2 else if (palm) 5 else if (conifer) 2 else 3
    repeat(forks) { i ->
      val a = angle + (i - (forks - 1) * .5f) * 1.05f + random.nextFloat() * .44f - .22f
      val rise = when {
        conifer -> .10f + random.nextFloat() * .20f
        birch -> length * (.02f + random.nextFloat() * .28f)
        willow -> length * (-.12f + random.nextFloat() * .25f)
        palm -> length * (.18f + random.nextFloat() * .26f)
        else -> length * (.18f + random.nextFloat() * .5f)
      }
      val tip = base.grow(a, length * (.66f + random.nextFloat() * .48f), rise)
      stem(base, tip, .020f * unit, .007f * unit, 3)
      leafRosette(
        tip,
        a,
        if (palm) 1.35f * unit else if (conifer) .84f * unit else if (birch) .98f * unit else 1.12f * unit,
      )
    }
  }

  /**
   * Volumetric 3D botanical sprig rosette: adaptive arched leaf blades arranged in a 3D dome
   * around the branch tip (zero flat billboard quads, lightweight lush silhouette).
   */
  private fun leafRosette(base: Node, baseAngle: Float, size: Float) {
    val shade = (.76f + .34f * random.nextFloat()) * (0.94f + (variant % 3) * 0.055f)
    val (baseR, baseG, baseB) = when (form) {
      PlantForm.PINE -> Triple(.058f, .156f, .051f)
      PlantForm.CYPRESS -> Triple(.048f, .142f, .056f)
      PlantForm.BIRCH -> Triple(.152f, .308f, .052f)
      PlantForm.MAPLE -> Triple(.134f, .276f, .042f)
      PlantForm.OAK -> Triple(.118f, .262f, .045f)
      PlantForm.SPRUCE -> Triple(.045f, .132f, .044f)
      PlantForm.CEDAR -> Triple(.070f, .180f, .060f)
      PlantForm.WILLOW -> Triple(.120f, .310f, .082f)
      PlantForm.ACACIA -> Triple(.170f, .330f, .048f)
      PlantForm.PALM -> Triple(.105f, .360f, .070f)
      PlantForm.SHRUB -> Triple(.115f, .258f, .044f)
    }
    val red = baseR * shade
    val green = baseG * shade
    val blue = baseB * shade
    val blades = when {
      // Outer trees use four blades instead of three: +33% leaf silhouette coverage,
      // while keeping the low-detail prototype comfortably below a heavy foliage pass.
      lowDetail -> 4
      shrub -> 4
      conifer -> 5
      palm -> 6
      else -> 7
    }
    repeat(blades) { b ->
      val rot = baseAngle + b * (6.283185f / blades) + (random.nextFloat() - .5f) * .45f
      val tiltUp = if (conifer || palm) {
        (.10f + random.nextFloat() * .32f) * size
      } else {
        (-.03f + random.nextFloat() * .34f) * size
      }
      val reach = (.10f + random.nextFloat() * .16f) * size
      val root = base.grow(rot, reach * 0.35f, (.04f + random.nextFloat() * .16f) * size)
      val len = if (palm) (.52f + random.nextFloat() * .26f) * size
      else (.34f + random.nextFloat() * .20f) * size
      val width = len * when {
        palm -> .16f
        conifer -> .28f
        birch -> .34f
        else -> .40f
      } * (.82f + random.nextFloat() * .30f)
      val drop = (.04f + random.nextFloat() * .12f) * size
      val twist = (random.nextFloat() - .5f) * .22f
      val mid = root.grow(rot + twist * .45f, len * .52f, tiltUp * .65f + .08f * len)
      val tip = root.grow(rot + twist, len, tiltUp - drop)
      val nx = cos(rot) * .46f
      val nz = sin(rot) * .46f
      val light = (.80f + random.nextFloat() * .42f) * (0.85f + 0.15f * b / blades)
      fun vertex(p: Node, value: Float, side: Float, w: Float) = foliage.addVertex(
        p.x, p.y, p.z, nx - sin(rot) * side, .84f, nz + cos(rot) * side,
        0f, 0f,
        red * value * light, green * value * light, blue * value * light, w,
      )
      val vRoot = vertex(root, .62f, 0f, .52f)
      val vMid = vertex(mid, 1.18f, 0f, .78f)
      val vTip = vertex(tip, 1.04f, 0f, .98f)
      val vLeft = vertex(mid.grow(rot + 1.57f, width, -width * .32f), .88f, .5f, .86f)
      val vRight = vertex(mid.grow(rot - 1.57f, width, -width * .32f), .96f, -.5f, .86f)
      foliage.addTri(vRoot, vLeft, vMid)
      foliage.addTri(vMid, vLeft, vTip)
      foliage.addTri(vRoot, vMid, vRight)
      foliage.addTri(vMid, vTip, vRight)
    }
  }
}
