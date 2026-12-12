package com.example.viewer_flutter

import android.content.Context
import android.util.Log
import android.view.Choreographer
import android.view.MotionEvent
import android.view.ScaleGestureDetector
import android.view.Surface
import android.view.SurfaceView
import android.view.View as AndroidView
import android.widget.FrameLayout
import android.widget.TextView
import com.google.android.filament.Camera
import com.google.android.filament.ColorGrading
import com.google.android.filament.Engine
import com.google.android.filament.EntityManager
import com.google.android.filament.Filament
import com.google.android.filament.LightManager
import com.google.android.filament.SwapChain
import com.google.android.filament.View
import com.google.android.filament.Viewport
import com.google.android.filament.android.UiHelper
import com.google.android.filament.utils.KTX1Loader
import com.google.android.filament.utils.Utils
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.channels.FileChannel
import java.io.File
import java.io.RandomAccessFile
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.sin

internal class VisualizationSampleFactory : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
  override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
    val map = args as? Map<*, *>
    val sceneId = map?.get("scene") as? String ?: "interior"
    val assetPath = map?.get("assetPath") as? String
    val filePath = map?.get("filePath") as? String
    val isExterior = map?.get("isExterior") as? Boolean ?: false
    return VisualizationSampleView(
      context = context,
      sceneId = sceneId,
      assetPath = assetPath,
      filePath = filePath,
      isExterior = isExterior,
    )
  }
}

/** A self-contained PBR preview. All Filament calls run on the UI/render thread. */
internal class VisualizationSampleView(
  private val context: Context,
  private val sceneId: String,
  private val assetPath: String? = null,
  private val filePath: String? = null,
  private val isExterior: Boolean = false,
) : PlatformView, UiHelper.RendererCallback, Choreographer.FrameCallback {
  private val container = FrameLayout(context)
  private val surface = SurfaceView(context)
  private val loadingLabel = TextView(context)
  private val ui = UiHelper(UiHelper.ContextErrorPolicy.DONT_CHECK)
  private val engine: Engine
  private val renderer: com.google.android.filament.Renderer
  private val scene: com.google.android.filament.Scene
  private val view: View
  private val camera: Camera
  private val colorGrading: ColorGrading
  private val cameraEntity: Int
  private val sun: Int
  private val interiorLights = mutableListOf<Int>()
  private var swapChain: SwapChain? = null
  private var sample: TexturedGltfAsset? = null
  private var ibl: com.google.android.filament.IndirectLight? = null
  private var iblTexture: com.google.android.filament.Texture? = null
  private var skybox: com.google.android.filament.Skybox? = null
  private var skyboxTexture: com.google.android.filament.Texture? = null
  private var disposed = false
  private var frameScheduled = false
  private var yaw = 0.0
  private var pitch = 0.0
  private var distance = 4.0
  private var maxDistance = 100.0
  private var center = floatArrayOf(0f, 0f, 0f)
  private var viewportWidth = 1
  private var viewportHeight = 1
  private var lastX = 0f
  private var lastY = 0f
  private var interactionResolution = false
  private var settleFrames = 0
  private val scale = ScaleGestureDetector(context, object : ScaleGestureDetector.SimpleOnScaleGestureListener() {
    override fun onScale(detector: ScaleGestureDetector): Boolean {
      distance = (distance / detector.scaleFactor).coerceIn(0.2, maxDistance)
      updateCamera()
      return true
    }
  })

  init {
    container.addView(surface, FrameLayout.LayoutParams(-1, -1))
    loadingLabel.apply {
      text = "Sahna yuklanmoqda…"
      textSize = 18f
      setTextColor(android.graphics.Color.DKGRAY)
      setPadding(32, 100, 32, 32)
    }
    container.addView(loadingLabel)
    Filament.init()
    Utils.init()
    engine = Engine.create(Engine.Backend.OPENGL)
    renderer = engine.createRenderer()
    scene = engine.createScene()
    view = engine.createView()
    cameraEntity = EntityManager.get().create()
    camera = engine.createCamera(cameraEntity)
    // Use outdoor daylight exposure (~EV 15) for multi-story exteriors and
    // indoor architectural exposure (~EV 12.6) for enclosed interiors.
    if (isExterior) {
      camera.setExposure(16f, 1f / 125f, 100f)
    } else {
      camera.setExposure(8f, 1f / 100f, 125f)
    }
    view.scene = scene
    view.camera = camera
    colorGrading = ColorGrading.Builder()
      .toneMapping(ColorGrading.ToneMapping.ACES)
      .contrast(1.12f)
      .saturation(1.10f)
      .build(engine)
    view.colorGrading = colorGrading
    view.dithering = View.Dithering.TEMPORAL
    view.renderQuality = View.RenderQuality().apply {
      hdrColorBuffer = View.QualityLevel.HIGH
    }
    view.bloomOptions = View.BloomOptions().apply {
      enabled = true
      threshold = true
      strength = if (isExterior) 0.06f else 0.09f
      resolution = 360
    }
    view.dynamicResolutionOptions = View.DynamicResolutionOptions().apply {
      enabled = false
    }
    // Native 4x MSAA keeps textures and architectural edges razor-sharp.
    view.antiAliasing = View.AntiAliasing.NONE
    view.multiSampleAntiAliasingOptions = View.MultiSampleAntiAliasingOptions().apply {
      enabled = true
      sampleCount = 4
    }
    view.ambientOcclusionOptions = View.AmbientOcclusionOptions().apply {
      enabled = true
      radius = 0.25f
      intensity = 0.95f
      quality = View.QualityLevel.HIGH
      upsampling = View.QualityLevel.HIGH
    }
    view.ambientOcclusion = View.AmbientOcclusion.SSAO
    view.setShadowingEnabled(true)
    setScreenSpaceReflections(true)
    sun = EntityManager.get().create()
    val shadowOptions = LightManager.ShadowOptions().apply {
      mapSize = if (isExterior) 2048 else 1024
      shadowCascades = if (isExterior) 3 else 1
    }
    val sunBuilder = LightManager.Builder(LightManager.Type.SUN)
      .color(1.0f, 0.95f, 0.86f)
      .castShadows(true)
      .shadowOptions(shadowOptions)
    if (isExterior) {
      sunBuilder.intensity(110000f).direction(-0.42f, -0.78f, -0.46f)
    } else if (sceneId == "apartment4k") {
      sunBuilder.intensity(90000f).direction(0.9f, -0.4f, 0.1f)
    } else {
      sunBuilder.intensity(65000f).direction(-0.45f, -0.8f, -0.35f)
    }
    sunBuilder.build(engine, sun)
    scene.addEntity(sun)
    try {
      val environment = KTX1Loader.createIndirectLight(engine, readAsset("envs/daylight/daylight_ibl.ktx"))
      ibl = environment.indirectLight
      iblTexture = environment.cubemap
      // Keep IBL moderate so directional sun and warm interior lights create
      // natural shadow contrast instead of flat grey ambient fill.
      ibl?.intensity = when {
        isExterior -> 55000f
        sceneId == "apartment4k" -> 45000f
        else -> 48000f
      }
      scene.indirectLight = ibl
      skyboxTexture = KTX1Loader.createTexture(engine, readAsset("envs/daylight/daylight_skybox.ktx"))
      skybox = com.google.android.filament.Skybox.Builder()
        .environment(skyboxTexture!!).build(engine)
      scene.skybox = skybox
      val bytes = when {
        !filePath.isNullOrBlank() -> {
          val file = File(filePath)
          require(file.isFile) { "Model qurilmada topilmadi: $filePath" }
          RandomAccessFile(file, "r").use { it.channel.map(FileChannel.MapMode.READ_ONLY, 0, it.length()) }
        }
        !assetPath.isNullOrBlank() -> readAsset("flutter_assets/$assetPath")
        sceneId == "apartment4k" -> {
          val file = File(context.getExternalFilesDir("models"), "modern-apartment-4k.glb")
          require(file.isFile) { "4K model qurilmada topilmadi" }
          RandomAccessFile(file, "r").use { it.channel.map(FileChannel.MapMode.READ_ONLY, 0, it.length()) }
        }
        else -> readAsset("flutter_assets/assets/visualization/modern_apartment_interior.glb")
      }
      sample = TexturedGltfAsset.load(engine, scene, bytes)
      sample?.bounds?.let { bounds ->
        center = bounds.center
        val half = bounds.halfExtent
        // The two assets use very different unit scales; keep contact shading
        // proportional to the room height instead of assuming meters.
        view.ambientOcclusionOptions = View.AmbientOcclusionOptions().apply {
          enabled = true
          radius = (half[1] * (if (isExterior) 0.08f else 0.16f)).coerceIn(0.01f, 2.0f)
          intensity = if (sceneId == "apartment4k") 1.05f else 0.95f
          quality = View.QualityLevel.HIGH
          upsampling = View.QualityLevel.HIGH
          resolution = 1.0f
        }
        if (!isExterior) {
          addInteriorLights(half)
          distance = (half[1] * 0.5).coerceAtLeast(0.2)
          maxDistance = max(100.0, distance * 4.0)
        } else {
          val maxExtent = max(half[0], max(half[1], half[2])).toDouble().coerceAtLeast(1.0)
          yaw = 0.72
          pitch = 0.28
          distance = maxExtent * 2.2
          maxDistance = max(250.0, maxExtent * 8.0)
        }
        Log.i("LumenSample", "Loaded $sceneId (exterior=$isExterior) center=${center.contentToString()} half=${half.contentToString()} distance=$distance")
      }
      updateCamera()
    } catch (error: Throwable) {
      Log.e("LumenSample", "Could not load visualization sample", error)
      loadingLabel.text = "Sahnani ochib bo‘lmadi: ${error.message ?: "noma’lum xato"}"
    }
    surface.setOnTouchListener { _, event ->
      scale.onTouchEvent(event)
      when (event.actionMasked) {
        MotionEvent.ACTION_DOWN -> {
          lastX = event.x; lastY = event.y
          setInteractionResolution(true)
        }
        MotionEvent.ACTION_MOVE -> {
          if (!scale.isInProgress && event.pointerCount == 1) {
            yaw += (event.x - lastX) * 0.006
            pitch = (pitch - (event.y - lastY) * 0.006).coerceIn(-0.15, 1.4)
            updateCamera()
          }
          lastX = event.x; lastY = event.y
        }
        MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> setInteractionResolution(false)
      }
      true
    }
    ui.renderCallback = this
    ui.attachTo(surface)
    requestRender()
  }

  private fun setInteractionResolution(active: Boolean) {
    if (interactionResolution == active) return
    interactionResolution = active
    setScreenSpaceReflections(!active)
    if (!active) settleFrames = 3
    requestRender()
  }

  private fun setScreenSpaceReflections(enabled: Boolean) {
    view.screenSpaceReflectionsOptions = View.ScreenSpaceReflectionsOptions().apply {
      this.enabled = enabled
      maxDistance = 3.0f
      stride = 2.0f
      thickness = 0.1f
    }
  }

  private fun addInteriorLights(half: FloatArray) {
    // Scale luminous power with room dimensions so both meter-scale and
    // centimeter-scale GLB assets receive natural warm interior fill.
    val roomScale = (half[1] / 1.5f).coerceIn(1.0f, 200.0f)
    val baseIntensity = if (sceneId == "apartment4k") 450.0f else 1100.0f
    val lumenIntensity = baseIntensity * roomScale * roomScale
    val yOffset = if (sceneId == "apartment4k") 0.04f else 0.35f
    for (offset in floatArrayOf(-0.35f, 0.35f)) {
      val entity = EntityManager.get().create()
      LightManager.Builder(LightManager.Type.POINT)
        .color(1.0f, 0.85f, 0.68f)
        .intensity(lumenIntensity)
        .position(center[0] + half[0] * offset, center[1] + half[1] * yOffset, center[2])
        .falloff(half[1] * 3.2f)
        .castShadows(false)
        .build(engine, entity)
      scene.addEntity(entity)
      interiorLights.add(entity)
    }
  }

  private fun readAsset(path: String): ByteBuffer {
    val bytes = context.assets.open(path).use { it.readBytes() }
    return ByteBuffer.allocateDirect(bytes.size).order(ByteOrder.nativeOrder()).put(bytes).apply { flip() }
  }

  private fun updateCamera() {
    updateProjection()
    val cp = cos(pitch)
    camera.lookAt(center[0] + distance * cp * cos(yaw), center[1] + distance * sin(pitch),
      center[2] + distance * cp * sin(yaw), center[0].toDouble(), center[1].toDouble(), center[2].toDouble(), 0.0, 1.0, 0.0)
    requestRender()
  }

  private fun updateProjection() {
    camera.setProjection(45.0, viewportWidth.toDouble() / viewportHeight.toDouble(),
      max(0.01, distance / 10000.0), max(500.0, distance * 14.0), Camera.Fov.VERTICAL)
  }

  private fun requestRender() {
    if (disposed || frameScheduled) return
    frameScheduled = true
    Choreographer.getInstance().postFrameCallback(this)
  }

  override fun getView(): AndroidView = container
  override fun onNativeWindowChanged(surface: Surface) {
    swapChain?.let { engine.destroySwapChain(it) }
    swapChain = engine.createSwapChain(surface)
    requestRender()
  }
  override fun onDetachedFromSurface() {
    swapChain?.let { engine.destroySwapChain(it); engine.flushAndWait() }
    swapChain = null
  }
  override fun onResized(width: Int, height: Int) {
    val w = width.coerceAtLeast(1); val h = height.coerceAtLeast(1)
    viewportWidth = w; viewportHeight = h
    view.viewport = Viewport(0, 0, w, h)
    updateProjection()
    requestRender()
  }
  override fun doFrame(frameTimeNanos: Long) {
    frameScheduled = false
    if (disposed) return
    val chain = swapChain ?: return
    val asset = sample
    if (asset != null && asset.isLoading) {
      try {
        asset.update()
        if (asset.isLoading) {
          loadingLabel.text = "Sahna yuklanmoqda… ${(asset.progress * 100).toInt().coerceIn(0, 100)}%"
          requestRender()
        } else {
          loadingLabel.visibility = AndroidView.GONE
          if (sceneId == "apartment4k") settleFrames = 3
          Log.i("LumenSample", "Finished loading $sceneId")
        }
      } catch (error: Throwable) {
        Log.e("LumenSample", "Could not finish loading visualization sample", error)
        asset.destroy()
        sample = null
        loadingLabel.text = "Sahnani ochib bo‘lmadi: ${error.message ?: "noma’lum xato"}"
      }
    }
    if (renderer.beginFrame(chain, frameTimeNanos)) {
      renderer.render(view)
      renderer.endFrame()
      if (settleFrames > 0 && !interactionResolution) {
        settleFrames--
        requestRender()
      }
    } else {
      requestRender()
    }
  }
  override fun dispose() {
    if (disposed) return
    disposed = true
    Choreographer.getInstance().removeFrameCallback(this)
    ui.detach()
    sample?.destroy()
    interiorLights.forEach { entity ->
      scene.removeEntity(entity)
      engine.destroyEntity(entity)
      EntityManager.get().destroy(entity)
    }
    scene.removeEntity(sun)
    engine.destroyEntity(sun); EntityManager.get().destroy(sun)
    scene.indirectLight = null
    ibl?.let { engine.destroyIndirectLight(it) }
    iblTexture?.let { engine.destroyTexture(it) }
    scene.skybox = null
    skybox?.let { engine.destroySkybox(it) }
    skyboxTexture?.let { engine.destroyTexture(it) }
    view.colorGrading = null
    engine.destroyColorGrading(colorGrading)
    engine.destroyView(view); engine.destroyScene(scene); engine.destroyRenderer(renderer)
    engine.destroyCameraComponent(cameraEntity); EntityManager.get().destroy(cameraEntity)
    engine.destroy()
  }
}
