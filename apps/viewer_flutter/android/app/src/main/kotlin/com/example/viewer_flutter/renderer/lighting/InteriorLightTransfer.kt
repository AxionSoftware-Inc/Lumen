package com.example.viewer_flutter.renderer.lighting

import com.example.viewer_flutter.renderer.contracts.WindowPortal
import java.util.PriorityQueue
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.sqrt

/** World-space daylight transfer. Only geometry changes rebuild the visibility matrix. */
internal class InteriorLightTransfer {
  data class Patch(
    val x: Float, val y: Float, val z: Float,
    val nx: Float, val ny: Float, val nz: Float,
    val area: Float, val r: Float, val g: Float, val b: Float,
  )

  // Precompute the barycentric gradients for two-sided segment tests.
  private class Blocker(
    val x: Float, val y: Float, val z: Float,
    ux: Float, uy: Float, uz: Float, vx: Float, vy: Float, vz: Float,
    val nx: Float, val ny: Float, val nz: Float, val size: Float,
  ) {
    val ax = (vy*nz - vz*ny) / size
    val ay = (vz*nx - vx*nz) / size
    val az = (vx*ny - vy*nx) / size
    val bx = (ny*uz - nz*uy) / size
    val by = (nz*ux - nx*uz) / size
    val bz = (nx*uy - ny*ux) / size

    fun intersects(ox: Float, oy: Float, oz: Float, dx: Float, dy: Float, dz: Float): Boolean {
      val d = nx*dx + ny*dy + nz*dz
      if (abs(d) < 1e-5f) return false
      val t = (nx*(x-ox) + ny*(y-oy) + nz*(z-oz)) / d
      if (t <= 0.001f || t >= 0.999f) return false
      val hx = ox + t*dx - x
      val hy = oy + t*dy - y
      val hz = oz + t*dz - z
      val a = ax*hx + ay*hy + az*hz
      val b = bx*hx + by*hy + bz*hz
      return a >= 0f && b >= 0f && a+b <= 1f
    }
  }

  private val blockers = PriorityQueue<Blocker>(compareBy { it.size })
  private val samples = PriorityQueue<Patch>(compareBy { it.area })
  var patches = emptyList<Patch>()
    private set
  private var weights = FloatArray(0)

  fun addBlockerOnly(
    x: Float, y: Float, z: Float, ux: Float, uy: Float, uz: Float,
    vx: Float, vy: Float, vz: Float, nx: Float, ny: Float, nz: Float,
    twiceArea: Float,
  ) {
    if (twiceArea > 0.16f && (blockers.size < 128 || twiceArea > blockers.peek().size)) {
      if (blockers.size == 128) blockers.poll()
      blockers.add(Blocker(x, y, z, ux, uy, uz, vx, vy, vz, nx, ny, nz, twiceArea))
    }
  }

  fun triangle(
    x: Float, y: Float, z: Float, ux: Float, uy: Float, uz: Float,
    vx: Float, vy: Float, vz: Float, nx: Float, ny: Float, nz: Float,
    twiceArea: Float, area: Float, r: Float, g: Float, b: Float, flip: Boolean = false,
  ) {
    if (twiceArea > 0.06f && (blockers.size < 128 || twiceArea > blockers.peek().size)) {
      if (blockers.size == 128) blockers.poll()
      blockers.add(Blocker(x,y,z,ux,uy,uz,vx,vy,vz,nx,ny,nz,twiceArea))
    }
    if (r + g + b <= 0f) return
    // Stratify large floor/wall triangles so sunlit zones inside huge halls receive dense surfels.
    val n = when {
      twiceArea > 400f -> 12
      twiceArea > 96f -> 8
      twiceArea > 12f -> 4
      twiceArea > 2f -> 2
      else -> 1
    }
    val sign = if (flip) -1f else 1f
    val part = area / (n*n)
    if (samples.size == 256 && part <= samples.peek().area) return
    fun add(u: Float, v: Float) {
      if (samples.size == 256) {
        if (part <= samples.peek().area) return
        samples.poll()
      }
      samples.add(Patch(x+ux*u+vx*v, y+uy*u+vy*v, z+uz*u+vz*v, nx*sign,ny*sign,nz*sign,part,r,g,b))
    }
    for (i in 0 until n) for (j in 0 until n-i) {
      add((i+1f/3f)/n, (j+1f/3f)/n)
      if (i+j+1 < n) add((i+2f/3f)/n, (j+2f/3f)/n)
    }
  }

  private var walls = emptyArray<Blocker>()
  private fun blockedSegment(ox: Float, oy: Float, oz: Float, dx: Float, dy: Float, dz: Float): Boolean {
    for (wall in walls) if (wall.intersects(ox, oy, oz, dx, dy, dz)) return true
    return false
  }
  private fun blocked(p: Patch, dx: Float, dy: Float, dz: Float): Boolean =
    blockedSegment(p.x, p.y, p.z, dx, dy, dz)

  fun prepare() {
    walls = blockers.sortedByDescending { it.size }.toTypedArray()
    patches = samples.sortedByDescending { it.area }
    val n = patches.size
    weights = FloatArray(n*n)
    for (i in patches.indices) for (j in 0 until i) {
      val p = patches[i]
      val q = patches[j]
      val x = q.x-p.x
      val y = q.y-p.y
      val z = q.z-p.z
      val a = x*p.nx + y*p.ny + z*p.nz
      val b = -(x*q.nx + y*q.ny + z*q.nz)
      if (a <= 0f || b <= 0f || blocked(p,x,y,z)) continue
      val d2 = max(0.001f, x*x + y*y + z*z)
      val kernel = a*b / (d2 * (3.141593f*d2 + max(p.area,q.area)))
      weights[i*n+j] = kernel*q.area
      weights[j*n+i] = kernel*p.area
    }
    // Limit total incident energy for overlapping or duplicated imported geometry.
    for (i in patches.indices) {
      var sum = 0f
      for (j in patches.indices) sum += weights[i*n+j]
      if (sum > 1f) for (j in patches.indices) weights[i*n+j] /= sum
    }
  }

  fun secondBounce(first: FloatArray): FloatArray {
    val result = FloatArray(first.size)
    for ((i,p) in patches.withIndex()) {
      for (j in patches.indices) {
        val w = weights[i*patches.size+j]
        if (w == 0f) continue
        result[i*3] += first[j*3]*w*p.r
        result[i*3+1] += first[j*3+1]*w*p.g
        result[i*3+2] += first[j*3+2]*w*p.b
      }
    }
    return result
  }

  /**
   * Tests sun visibility through [window]:
   * `0` = sunlit, `1` = outside portal aperture/angle, `2` = blocked inside room, `3` = blocked outside window.
   */
  fun sunCheckStatus(p: Patch, sx: Float, sy: Float, sz: Float, window: WindowPortal): Int {
    val n = window.inwardNormal
    val t: Float
    if (window.isSkylight) {
      val d = -(sy * n[1])
      if (d <= 0.0001f) return 1
      t = ((p.y - window.center[1]) * n[1]) / d
      if (t <= 0f) return 1
      if (abs(p.x + t * sx - window.center[0]) > window.width * 0.5f) return 1
      if (abs(p.z + t * sz - window.center[2]) > window.height * 0.5f) return 1
    } else {
      val d = -(sx*n[0]+sz*n[2])
      if (d <= 0.0001f) return 1
      val x = p.x-window.center[0]
      val z = p.z-window.center[2]
      t = (x*n[0]+z*n[2])/d
      if (t <= 0f || abs(p.y+t*sy-window.center[1]) > window.height*0.5f) return 1
      val u = window.tangentRight
      if (abs((x+t*sx)*u[0]+(z+t*sz)*u[2]) > window.width*0.5f) return 1
    }
    if (blocked(p, t*sx, t*sy, t*sz)) return 2
    // Also verify the exterior path past the opening so roofs, overhangs, and adjacent structures block sun accurately.
    val outOffset = t + 0.22f
    return if (blockedSegment(
        p.x + outOffset * sx,
        p.y + outOffset * sy,
        p.z + outOffset * sz,
        sx * 40f,
        sy * 40f,
        sz * 40f,
      )
    ) 3 else 0
  }

  fun sunVisible(p: Patch, sx: Float, sy: Float, sz: Float, window: WindowPortal): Boolean =
    sunCheckStatus(p, sx, sy, sz, window) == 0

  fun sky(p: Patch, window: WindowPortal): Float {
    var sum = 0f
    val area = window.area/6f
    for (i in -1..1) for (j in 0..1) {
      val offset = window.width*i/3f
      val x = window.center[0] + offset*window.tangentRight[0] - p.x
      val y = window.center[1] + (j-0.5f)*window.height*0.5f - p.y
      val z = window.center[2] + offset*window.tangentRight[2] - p.z
      val a = p.nx*x + p.ny*y + p.nz*z
      val b = -(window.inwardNormal[0]*x + window.inwardNormal[2]*z)
      if (a <= 0f || b <= 0f || blocked(p,x,y,z)) continue
      val d2 = max(0.01f,x*x+y*y+z*z)
      sum += area*a*b/(d2*(3.141593f*d2+area))
    }
    return sum.coerceAtMost(1f)
  }
}
