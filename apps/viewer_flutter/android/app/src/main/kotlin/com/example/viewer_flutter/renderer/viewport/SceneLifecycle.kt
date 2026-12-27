package com.example.viewer_flutter.renderer.viewport

import android.content.Context
import android.graphics.BitmapFactory
import android.util.Log
import com.example.viewer_flutter.renderer.environment.GroundLevelDetector
import com.example.viewer_flutter.renderer.geometry.TexturedGltfAsset
import com.example.viewer_flutter.renderer.library.VisualizationAssetLibrary
import com.example.viewer_flutter.renderer.lighting.SceneLightingDirector
import com.example.viewer_flutter.renderer.materials.LumenMaterialCache
import com.example.viewer_flutter.renderer.materials.ViewportMaterial
import com.example.viewer_flutter.renderer.materials.VisualizationAutoFacade
import com.example.viewer_flutter.renderer.materials.VisualizationOptics
import com.example.viewer_flutter.renderer.optimizer.VisualizationAutoOptimizer
import com.example.viewer_flutter.renderer.sky.VisualizationSky
import com.google.android.filament.Engine
import com.google.android.filament.Scene
import java.io.File
import java.io.FileOutputStream
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.channels.FileChannel

/**
 * Handles background shader prewarming, package materialization, GLB/lumenpkg
 * optimization, progressive scene loading, and initial scene wiring.
 */
internal class SceneLifecycle(
  private val context: Context,
  private val engine: Engine,
  private val scene: Scene,
  private val sceneId: String,
  private val assetPath: String?,
  private val filePath: String?,
  private val projectKey: String?,
  private val isExterior: Boolean,
  private val isCity: Boolean,
  private val postToUi: (Runnable) -> Unit,
  private val isDisposed: () -> Boolean,
  private val onBannerUpdate: (String, Int?) -> Unit,
  private val onBannerHide: () -> Unit,
  private val onSampleChanged: (TexturedGltfAsset?) -> Unit,
  private val lightingDirector: () -> SceneLightingDirector,
  private val cameraRig: () -> VisualizationCameraRig,
  private val environmentCoordinator: SceneEnvironmentCoordinator,
  private val modelTransformStore: ModelTransformStore,
  private val assetLibrary: () -> VisualizationAssetLibrary,
  private val frameScheduler: () -> ViewportFrameScheduler,
  private val applyModelTransform: (Float, Float, Float, Float, Boolean) -> Map<String, Any>,
  private val onLibraryStateReady: (Map<String, Any?>) -> Unit,
) {
  companion object {
    private const val TAG = "LumenSample"
  }

  fun startInitialLoad() {
    val sourceFile = filePath?.takeIf { it.isNotBlank() }?.let(::File)
      ?: assetPath?.takeIf { it.endsWith(".lumenpkg", ignoreCase = true) }
        ?.let(::materializeBundledPackage)
    val cacheIdentity = sourceFile?.let { file ->
      "${file.absolutePath}|${file.length()}|${file.lastModified()}"
    } ?: buildCacheIdentity()
    val featureLevel = engine.activeFeatureLevel
    Thread({
      try {
        val prewarmThread = Thread({
          if (!isDisposed() && !LumenMaterialCache.hasUrgentWaiter()) {
            VisualizationSky.prewarmShaders(featureLevel)
          }
          if (!isDisposed() && !LumenMaterialCache.hasUrgentWaiter()) {
            VisualizationOptics.prewarmShaders(featureLevel, includeWater = isExterior)
          }
          if (!isDisposed() && !LumenMaterialCache.hasUrgentWaiter()) {
            VisualizationTeleportMarker.prewarmShaders(featureLevel)
          }
          if (isExterior) {
            if (!isDisposed() && !LumenMaterialCache.hasUrgentWaiter()) {
              ViewportMaterial.prewarmShaders(featureLevel)
            }
            if (!isDisposed() && !LumenMaterialCache.hasUrgentWaiter()) {
              VisualizationAutoFacade.prewarmShaders(featureLevel)
            }
            if (!isDisposed() && !LumenMaterialCache.hasUrgentWaiter()) {
              ViewportMaterial.prewarmBundledEtc2(
                openAsset = { path -> context.assets.open("flutter_assets/$path") },
                presets = listOf(ViewportMaterial.ASPHALT, ViewportMaterial.CONCRETE, ViewportMaterial.LIMESTONE),
              )
            }
          }
        }, "lumen-mat-prewarm").apply {
          isDaemon = true
          start()
        }
        val opt = VisualizationAutoOptimizer.optimizeFromFile(
          context = context,
          cacheIdentity = cacheIdentity,
          sourceFile = sourceFile,
          openSourceBytes = ::openSceneBytes,
          isExterior = isExterior,
          enableStreamingSplit = isExterior && !isCity,
        ) { stage, fraction ->
          val pct = (fraction * 100f).toInt().coerceIn(0, 100)
          postToUi(Runnable {
            if (!isDisposed()) onBannerUpdate("$stage ($pct%)", pct)
          })
        }
        runCatching { prewarmThread.join(1_500L) }
        postToUi(Runnable {
          if (!isDisposed()) finishSceneInitialization(opt)
        })
      } catch (error: Throwable) {
        Log.e(TAG, "Could not prepare visualization sample", error)
        postToUi(Runnable {
          if (!isDisposed()) {
            onBannerUpdate("Sahnani ochib bo‘lmadi: ${error.message ?: "noma’lum xato"}", null)
          }
        })
      }
    }, "lumen-scene-opt").apply { isDaemon = true }.start()
  }

  private fun finishSceneInitialization(opt: VisualizationAutoOptimizer.OptimizedModel) {
    try {
      val director = lightingDirector()
      val rig = cameraRig()
      val library = assetLibrary()
      val scheduler = frameScheduler()

      val initialIblIntensity = director.loadInitialEnvironmentLight(::readAsset)
      val prefs = context.getSharedPreferences("visualization_materials", Context.MODE_PRIVATE)
      val materialScope = projectKey?.let { "lumen-project:$it" } ?: filePath ?: assetPath ?: sceneId
      val loadedAsset = TexturedGltfAsset.load(
        engine = engine,
        scene = scene,
        bytes = opt.buffer,
        materialPreferences = prefs,
        modelKey = materialScope,
        isExterior = isExterior,
        preOptimized = opt.preOptimized,
        precomputedFloorAnchors = opt.floorAnchors,
        context = context,
        shellTexBindings = opt.shellTexBindings,
        streamingChunks = opt.streamingChunks,
        hlodSectors = opt.hlodSectors,
        onStreamingChunkReady = { scheduler.requestRender() },
      ) { path -> context.assets.open("flutter_assets/$path") }
      onSampleChanged(loadedAsset)

      loadedAsset.bounds.let { rawBounds ->
        val bounds = director.computeRoomBoundsIfInterior(loadedAsset, rawBounds)
        director.configureAoForBounds(bounds.halfExtent)
        val groundPlacement = GroundLevelDetector.detect(
          engine = engine,
          asset = loadedAsset.filamentAsset,
          rawBounds = rawBounds,
          manifestLevels = opt.levels,
          glbBuffer = opt.buffer,
          isExterior = isExterior,
        )
        Log.i(
          TAG,
          "GroundLevelDetector: groundY=${groundPlacement.groundY} hasBasement=${groundPlacement.hasBasement} src=${groundPlacement.source} cutout=${groundPlacement.cutoutRect}",
        )
        environmentCoordinator.initUnifiedEnvironment(rawBounds, groundPlacement)
        director.setImportedInteriorLights(opt.lights)
        val windowAngle = if (!isExterior) {
          director.setupInteriorLighting(loadedAsset, bounds.center, bounds.halfExtent, initialIblIntensity)
        } else {
          null
        }
        val bookmarkKey = projectKey?.let { "lumen-project:$it" }
          ?: filePath?.let { path -> File(path).let { "$path:${it.length()}:${it.lastModified()}" } }
          ?: assetPath ?: sceneId
        rig.configureForScene(
          asset = loadedAsset,
          bounds = bounds,
          rawBounds = rawBounds,
          windowAngle = windowAngle,
          groundY = environmentCoordinator.exteriorEnvironment?.groundY,
          bookmarkKey = bookmarkKey,
          roomFloorY = if (!isExterior) director.resolvedInteriorFloorY else null,
          roomCeilingY = if (!isExterior) director.resolvedInteriorCeilingY else null,
          envelopeBounds = if (!isExterior) director.resolvedInteriorEnvelopeBounds else null,
        )
        modelTransformStore.configureRanges(rawBounds)
        modelTransformStore.restore { x, y, z, rotY ->
          applyModelTransform(x, y, z, rotY, false)
        }
        library.configureSceneStandardScale(
          isExterior = isExterior,
          roomFloorY = if (!isExterior) director.resolvedInteriorFloorY else null,
          roomCeilingY = if (!isExterior) director.resolvedInteriorCeilingY else null,
          rawHalfY = rawBounds.halfExtent[1],
        )
        val curPose = rig.currentPose()
        library.restoreSavedPlacements(curPose.x.toFloat(), curPose.y.toFloat(), curPose.z.toFloat())
        onLibraryStateReady(library.getStateSnapshot())
        director.createSun()
        director.setScreenSpaceReflections(true)
        Log.i(
          TAG,
          "Loaded $sceneId (exterior=$isExterior, cached=${opt.fromCache}) center=${bounds.center.contentToString()} half=${bounds.halfExtent.contentToString()} distance=${rig.orbit.distance}",
        )
      }
      environmentCoordinator.ensureSkyReady(::readAsset) {
        director.applyInitialLighting()
      }
      rig.markDirty()
      scheduler.requestRender()
    } catch (error: Throwable) {
      Log.e(TAG, "Could not load visualization sample", error)
      onBannerUpdate("Sahnani ochib bo‘lmadi: ${error.message ?: "noma’lum xato"}", null)
    }
  }

  fun stepAssetLoading(asset: TexturedGltfAsset) {
    if (!asset.isLoading) return
    val scheduler = frameScheduler()
    try {
      asset.update()
      if (asset.isLoading) {
        val pct = (asset.progress * 100).toInt().coerceIn(0, 100)
        onBannerUpdate("Sahna yuklanmoqda… $pct%", pct)
        scheduler.requestRender()
      } else {
        onBannerHide()
        if (isCity && asset.waterPlane != null) {
          runCatching {
            context.assets.open("envs/city/shore_distance.png").use { input ->
              BitmapFactory.decodeStream(input)?.let(asset::setCityShoreline)
            }
          }.onFailure { Log.w(TAG, "Unable to load the city shoreline", it) }
        }
        environmentCoordinator.updateWaterReflection(asset)
        lightingDirector().onAssetFinishedLoading(asset, scheduler.interactionResolution)
        scheduler.setSettleFrames(if (isExterior) 6 else 10)
        Log.i(TAG, "Finished loading $sceneId")
      }
    } catch (error: Throwable) {
      Log.e(TAG, "Could not finish loading visualization sample", error)
      asset.destroy()
      onSampleChanged(null)
      onBannerUpdate("Sahnani ochib bo‘lmadi: ${error.message ?: "noma’lum xato"}", null)
    }
  }

  private fun buildCacheIdentity(): String = when {
    !filePath.isNullOrBlank() -> File(filePath).let { f -> "$filePath|${f.length()}|${f.lastModified()}" }
    !assetPath.isNullOrBlank() -> "asset:$assetPath"
    else -> "scene:$sceneId"
  }

  /**
   * The package loader streams from a File so that the archive never has to be
   * copied into a large JVM byte array. Bundled packages start in the APK's
   * asset table, therefore materialize the asset once in app cache and reuse it
   * on subsequent opens.
   */
  private fun materializeBundledPackage(path: String): File {
    val name = path.substringAfterLast('/').ifBlank { "scene.lumenpkg" }
    val directory = File(context.cacheDir, "lumen_builtin_packages").apply { mkdirs() }
    val target = File(directory, name)
    if (target.isFile && target.length() > 0L) return target

    val temporary = File(directory, ".${name}.part")
    context.assets.open("flutter_assets/$path").use { input ->
      FileOutputStream(temporary).use { output ->
        input.copyTo(output, 64 * 1024)
        output.fd.sync()
      }
    }
    if (target.exists()) target.delete()
    check(temporary.renameTo(target)) { "Lumen paketini cache'ga yozib bo'lmadi: $path" }
    return target
  }

  private fun openSceneBytes(): ByteBuffer = when {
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
    else -> error("Model asset ko‘rsatilmagan: $sceneId")
  }

  private fun readAsset(path: String): ByteBuffer {
    val afd = runCatching { context.assets.openFd(path) }.getOrNull()
    if (afd != null) {
      afd.use { fd ->
        val size = fd.length.toInt()
        val buffer = ByteBuffer.allocateDirect(size).order(ByteOrder.nativeOrder())
        val chunk = ByteArray(64 * 1024)
        fd.createInputStream().use { input ->
          var remaining = size
          while (remaining > 0) {
            val read = input.read(chunk, 0, minOf(chunk.size, remaining))
            if (read <= 0) break
            buffer.put(chunk, 0, read)
            remaining -= read
          }
        }
        buffer.flip()
        return buffer
      }
    }
    val bytes = context.assets.open(path).use { it.readBytes() }
    return ByteBuffer.allocateDirect(bytes.size).order(ByteOrder.nativeOrder()).put(bytes).apply { flip() }
  }
}
