package com.example.viewer_flutter.renderer.environment

import com.google.android.filament.Camera
import com.google.android.filament.Engine
import com.google.android.filament.EntityManager
import com.google.android.filament.RenderTarget
import com.google.android.filament.Renderer
import com.google.android.filament.Scene
import com.google.android.filament.Texture
import com.google.android.filament.View
import com.google.android.filament.Viewport
import kotlin.math.abs
import kotlin.math.roundToInt

internal const val WATER_LAYER = 2
internal const val PROCEDURAL_SKY_LAYER = 4

internal data class VisualizationWaterPlane(
  val height: Float,
  val minX: Float,
  val maxX: Float,
  val minZ: Float,
  val maxZ: Float,
) {
  val area get() = (maxX - minX) * (maxZ - minZ)
}

/** Reflects scene geometry in the dominant horizontal water surface. */
internal class VisualizationWaterReflection(
  private val engine: Engine,
  scene: Scene,
) {
  private val entity = EntityManager.get().create()
  private val camera = engine.createCamera(entity)
  private val view = engine.createView().apply {
    this.scene = scene
    this.camera = this@VisualizationWaterReflection.camera
    setVisibleLayers(WATER_LAYER or PROCEDURAL_SKY_LAYER, 0)
    setFrontFaceWindingInverted(true)
    setPostProcessingEnabled(false)
    setShadowingEnabled(false)
    renderQuality = View.RenderQuality().apply {
      hdrColorBuffer = View.QualityLevel.MEDIUM
    }
    antiAliasing = View.AntiAliasing.NONE
    dithering = View.Dithering.NONE
  }
  private val model = DoubleArray(16)
  private val viewMatrix = DoubleArray(16)
  private val projection = DoubleArray(16)
  private val cullingProjection = DoubleArray(16)
  private var color: Texture? = null
  private var depth: Texture? = null
  private var target: RenderTarget? = null
  private var width = 0
  private var height = 0
  private var lastFrame = 0L
  private var dirty = true

  fun invalidate() {
    dirty = true
  }

  fun render(
    renderer: Renderer,
    mainCamera: Camera,
    plane: VisualizationWaterPlane,
    viewportWidth: Int,
    viewportHeight: Int,
    frameTime: Long,
    bind: (Texture?) -> Unit,
    minIntervalNs: Long = 16_000_000L,
  ) {
    if (!dirty || frameTime - lastFrame < minIntervalNs) return
    val scale = minOf(0.25, 384.0 / maxOf(viewportWidth, viewportHeight))
    val w = (viewportWidth * scale).roundToInt().coerceAtLeast(1)
    val h = (viewportHeight * scale).roundToInt().coerceAtLeast(1)
    mainCamera.getModelMatrix(model)
    if (model[13] <= plane.height + 0.15) {
      bind(null)
      return
    }
    if (!isPlaneVisible(mainCamera, plane)) {
      dirty = false
      return
    }
    model[1] = -model[1]
    model[5] = -model[5]
    model[9] = -model[9]
    model[13] = 2.0 * plane.height - model[13]
    mainCamera.getProjectionMatrix(projection)
    mainCamera.getCullingProjectionMatrix(cullingProjection)
    if (!clipBelowWater(projection, plane.height)) {
      bind(null)
      return
    }
    if (w != width || h != height || target == null) {
      bind(null)
      releaseTarget()
      color = Texture.Builder().width(w).height(h).levels(1)
        .format(Texture.InternalFormat.RGBA16F)
        .usage(Texture.Usage.COLOR_ATTACHMENT or Texture.Usage.SAMPLEABLE).build(engine)
      depth = Texture.Builder().width(w).height(h).levels(1)
        .format(Texture.InternalFormat.DEPTH24).usage(Texture.Usage.DEPTH_ATTACHMENT).build(engine)
      target = RenderTarget.Builder()
        .texture(RenderTarget.AttachmentPoint.COLOR, color!!)
        .texture(RenderTarget.AttachmentPoint.DEPTH, depth!!).build(engine)
      view.renderTarget = target
      view.viewport = Viewport(0, 0, w, h)
      width = w
      height = h
    }
    camera.setModelMatrix(model)
    camera.setCustomProjection(projection, cullingProjection, mainCamera.near.toDouble(), mainCamera.cullingFar.toDouble())
    camera.setExposure(mainCamera.aperture, mainCamera.shutterSpeed, mainCamera.sensitivity)
    bind(null)
    renderer.renderStandaloneView(view)
    bind(color)
    dirty = false
    lastFrame = frameTime
  }

  private fun clipBelowWater(matrix: DoubleArray, waterHeight: Float): Boolean {
    // Replace the near plane in clip space with the water plane in camera space.
    val a = model[1]
    val b = model[5]
    val c = model[9]
    val d = model[13] - waterHeight - 0.03
    val x = (Math.copySign(1.0, a) + matrix[8]) / matrix[0]
    val y = (Math.copySign(1.0, b) + matrix[9]) / matrix[5]
    val w = (1.0 + matrix[10]) / matrix[14]
    val denominator = a * x + b * y - c + d * w
    if (abs(denominator) < 0.0001) return false
    val scale = 2.0 / denominator
    matrix[2] = a * scale - matrix[3]
    matrix[6] = b * scale - matrix[7]
    matrix[10] = c * scale - matrix[11]
    matrix[14] = d * scale - matrix[15]
    return true
  }

  private fun isPlaneVisible(mainCamera: Camera, plane: VisualizationWaterPlane): Boolean {
    mainCamera.getViewMatrix(viewMatrix)
    mainCamera.getCullingProjectionMatrix(cullingProjection)
    // Test the 4 corners of the horizontal water plane against the 6 clip planes.
    var outLeft = 0; var outRight = 0
    var outBottom = 0; var outTop = 0
    var outNear = 0; var outFar = 0
    val wy = plane.height.toDouble()
    for (ix in 0..1) {
      val wx = if (ix == 0) plane.minX.toDouble() else plane.maxX.toDouble()
      for (iz in 0..1) {
        val wz = if (iz == 0) plane.minZ.toDouble() else plane.maxZ.toDouble()
        val vx = viewMatrix[0] * wx + viewMatrix[4] * wy + viewMatrix[8] * wz + viewMatrix[12]
        val vy = viewMatrix[1] * wx + viewMatrix[5] * wy + viewMatrix[9] * wz + viewMatrix[13]
        val vz = viewMatrix[2] * wx + viewMatrix[6] * wy + viewMatrix[10] * wz + viewMatrix[14]
        val vw = viewMatrix[3] * wx + viewMatrix[7] * wy + viewMatrix[11] * wz + viewMatrix[15]
        val cx = cullingProjection[0] * vx + cullingProjection[4] * vy + cullingProjection[8] * vz + cullingProjection[12] * vw
        val cy = cullingProjection[1] * vx + cullingProjection[5] * vy + cullingProjection[9] * vz + cullingProjection[13] * vw
        val cz = cullingProjection[2] * vx + cullingProjection[6] * vy + cullingProjection[10] * vz + cullingProjection[14] * vw
        val cw = cullingProjection[3] * vx + cullingProjection[7] * vy + cullingProjection[11] * vz + cullingProjection[15] * vw
        if (cx < -cw) outLeft++
        if (cx > cw) outRight++
        if (cy < -cw) outBottom++
        if (cy > cw) outTop++
        if (cz < -cw) outNear++
        if (cz > cw) outFar++
      }
    }
    return !(outLeft == 4 || outRight == 4 || outBottom == 4 || outTop == 4 || outNear == 4 || outFar == 4)
  }

  private fun releaseTarget() {
    view.renderTarget = null
    target?.let(engine::destroyRenderTarget)
    target = null
    color?.let(engine::destroyTexture)
    color = null
    depth?.let(engine::destroyTexture)
    depth = null
  }

  fun destroy() {
    releaseTarget()
    engine.destroyView(view)
    engine.destroyCameraComponent(entity)
    EntityManager.get().destroy(entity)
  }
}
